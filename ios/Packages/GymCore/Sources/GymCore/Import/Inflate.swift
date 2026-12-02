import Foundation

/// A raw DEFLATE (RFC 1951) decoder, enough to read the members of an .xlsx file. Pure Swift so it runs (and is
/// tested) on every platform GymCore builds for; Apple's Compression framework is not available on Linux.
enum Inflate {
    enum Failure: Error, Equatable {
        case truncated
        case invalidBlockType
        case invalidStoredLength
        case invalidCode
        case invalidDistance
        case tooLarge
    }

    /// Decodes `input`, refusing output beyond `maxBytes` (a guard against zip bombs).
    static func decode(_ input: [UInt8], maxBytes: Int) throws(Failure) -> [UInt8] {
        var state = State(input: input, maxBytes: maxBytes)
        var last = false
        while !last {
            last = try state.bits(1) == 1
            switch try state.bits(2) {
            case 0: try state.stored()
            case 1: try state.codes(lengths: Self.fixedLengths, distances: Self.fixedDistances)
            case 2:
                let (lengths, distances) = try state.dynamicTables()
                try state.codes(lengths: lengths, distances: distances)
            default: throw .invalidBlockType
            }
        }
        return state.output
    }

    // MARK: Huffman tables

    /// Canonical Huffman decoding table: how many codes have each length, and the symbols in code order.
    struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]

        init(lengths: [Int]) throws(Failure) {
            symbols = [Int](repeating: 0, count: lengths.count)
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            // An over-subscribed set of lengths can't be a prefix code.
            var left = 1
            for length in 1..<16 {
                left <<= 1
                left -= counts[length]
                if left < 0 { throw .invalidCode }
            }
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }
    }

    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
                             131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025,
                               1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12,
                                12, 13, 13]
    /// Order in which a dynamic block lists its code-length code lengths.
    static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    // swiftlint:disable force_try
    static let fixedLengths: Huffman = {
        var lengths = [Int](repeating: 8, count: 288)
        for symbol in 144..<256 { lengths[symbol] = 9 }
        for symbol in 256..<280 { lengths[symbol] = 7 }
        return try! Huffman(lengths: lengths)
    }()

    static let fixedDistances: Huffman = try! Huffman(lengths: [Int](repeating: 5, count: 30))
    // swiftlint:enable force_try

    // MARK: Bit reader and decoder

    struct State {
        let input: [UInt8]
        let maxBytes: Int
        var position = 0
        var bitBuffer = 0
        var bitCount = 0
        var output: [UInt8] = []

        init(input: [UInt8], maxBytes: Int) {
            self.input = input
            self.maxBytes = maxBytes
            output.reserveCapacity(min(maxBytes, input.count * 4))
        }

        /// The next `count` bits, least significant first.
        mutating func bits(_ count: Int) throws(Failure) -> Int {
            while bitCount < count {
                guard position < input.count else { throw .truncated }
                bitBuffer |= Int(input[position]) << bitCount
                position += 1
                bitCount += 8
            }
            let value = bitBuffer & ((1 << count) - 1)
            bitBuffer >>= count
            bitCount -= count
            return value
        }

        /// A stored (uncompressed) block: byte-aligned length, its one's complement, then the bytes.
        mutating func stored() throws(Failure) {
            bitBuffer = 0
            bitCount = 0
            guard position + 4 <= input.count else { throw .truncated }
            let length = Int(input[position]) | Int(input[position + 1]) << 8
            let complement = Int(input[position + 2]) | Int(input[position + 3]) << 8
            position += 4
            guard length == ~complement & 0xFFFF else { throw .invalidStoredLength }
            guard position + length <= input.count else { throw .truncated }
            guard output.count + length <= maxBytes else { throw .tooLarge }
            output.append(contentsOf: input[position..<position + length])
            position += length
        }

        /// One symbol, read bit by bit against the canonical code.
        mutating func decode(_ table: Huffman) throws(Failure) -> Int {
            var code = 0
            var first = 0
            var index = 0
            for length in 1..<16 {
                code |= try bits(1)
                let count = table.counts[length]
                if code - count < first { return table.symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw .invalidCode
        }

        /// Literal/length and distance symbols until the end-of-block symbol.
        mutating func codes(lengths: Huffman, distances: Huffman) throws(Failure) {
            while true {
                let symbol = try decode(lengths)
                if symbol < 256 {
                    guard output.count < maxBytes else { throw .tooLarge }
                    output.append(UInt8(symbol))
                } else if symbol == 256 {
                    return
                } else {
                    let index = symbol - 257
                    guard index < Inflate.lengthBase.count else { throw .invalidCode }
                    let length = Inflate.lengthBase[index] + (try bits(Inflate.lengthExtra[index]))
                    let distanceSymbol = try decode(distances)
                    guard distanceSymbol < Inflate.distanceBase.count else { throw .invalidDistance }
                    let distance = Inflate.distanceBase[distanceSymbol]
                        + (try bits(Inflate.distanceExtra[distanceSymbol]))
                    guard distance <= output.count else { throw .invalidDistance }
                    guard output.count + length <= maxBytes else { throw .tooLarge }
                    let start = output.count - distance
                    // Byte by byte: a copy may overlap the bytes it is producing (distance < length).
                    for offset in 0..<length { output.append(output[start + offset]) }
                }
            }
        }

        /// A dynamic block's literal/length and distance tables, themselves sent as Huffman-coded lengths.
        mutating func dynamicTables() throws(Failure) -> (Huffman, Huffman) {
            let literalCount = try bits(5) + 257
            let distanceCount = try bits(5) + 1
            let codeLengthCount = try bits(4) + 4
            guard literalCount <= 286, distanceCount <= 30 else { throw .invalidCode }
            var codeLengths = [Int](repeating: 0, count: 19)
            for index in 0..<codeLengthCount { codeLengths[Inflate.codeLengthOrder[index]] = try bits(3) }
            let lengthCode = try Huffman(lengths: codeLengths)
            var lengths: [Int] = []
            lengths.reserveCapacity(literalCount + distanceCount)
            while lengths.count < literalCount + distanceCount {
                let symbol = try decode(lengthCode)
                switch symbol {
                case 0..<16:
                    lengths.append(symbol)
                case 16:
                    guard let previous = lengths.last else { throw .invalidCode }
                    lengths.append(contentsOf: repeatElement(previous, count: 3 + (try bits(2))))
                case 17:
                    lengths.append(contentsOf: repeatElement(0, count: 3 + (try bits(3))))
                default:
                    lengths.append(contentsOf: repeatElement(0, count: 11 + (try bits(7))))
                }
            }
            guard lengths.count == literalCount + distanceCount, lengths[256] != 0 else { throw .invalidCode }
            return (try Huffman(lengths: Array(lengths[0..<literalCount])),
                    try Huffman(lengths: Array(lengths[literalCount...])))
        }
    }
}
