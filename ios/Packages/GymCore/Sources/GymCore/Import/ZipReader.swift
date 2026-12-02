import Foundation

/// Reads named members of a ZIP archive (an .xlsx file is one): the central directory, then each member's stored or
/// DEFLATE-compressed bytes. No ZIP64, encryption or multi-disk archives, which spreadsheet exports don't use.
struct ZipReader {
    enum Failure: Error, Equatable {
        case notAZip
        case unsupported(String)
        case missingMember(String)
        case corrupt(String)
    }

    /// Largest member this reader expands. A 25 MB export holds far less; this stops a "zip bomb".
    static let maxMemberBytes = 128 * 1024 * 1024

    private struct Entry {
        let method: Int
        let compressedSize: Int
        let size: Int
        let localHeaderOffset: Int
    }

    private let bytes: [UInt8]
    private let entries: [String: Entry]

    /// Member names, as the archive lists them.
    var names: [String] { Array(entries.keys) }

    static func isZip(_ data: Data) -> Bool { data.starts(with: [0x50, 0x4B, 0x03, 0x04]) }

    init(_ data: Data) throws(Failure) {
        bytes = [UInt8](data)
        guard bytes.count >= 22, bytes.starts(with: [0x50, 0x4B]) else { throw .notAZip }
        // The end-of-central-directory record sits in the last 22 + 65,535 (comment) bytes.
        let lowest = max(0, bytes.count - 22 - 0xFFFF)
        var end: Int?
        var index = bytes.count - 22
        while index >= lowest {
            if Self.uint32(bytes, index) == 0x0605_4B50 {
                end = index
                break
            }
            index -= 1
        }
        guard let end else { throw .notAZip }
        let count = Self.uint16(bytes, end + 10)
        let directorySize = Self.uint32(bytes, end + 12)
        let directoryOffset = Self.uint32(bytes, end + 16)
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF else { throw .unsupported("ZIP64") }
        guard directoryOffset + directorySize <= end else { throw .corrupt("central directory") }
        var found: [String: Entry] = [:]
        var position = directoryOffset
        for _ in 0..<count {
            guard position + 46 <= end, Self.uint32(bytes, position) == 0x0201_4B50 else {
                throw .corrupt("central directory entry")
            }
            let flags = Self.uint16(bytes, position + 8)
            let nameLength = Self.uint16(bytes, position + 28)
            let extraLength = Self.uint16(bytes, position + 30)
            let commentLength = Self.uint16(bytes, position + 32)
            guard position + 46 + nameLength <= end else { throw .corrupt("member name") }
            let name = String(decoding: bytes[(position + 46)..<(position + 46 + nameLength)], as: UTF8.self)
            guard flags & 0x1 == 0 else { throw .unsupported("encrypted member \(name)") }
            found[name] = Entry(method: Self.uint16(bytes, position + 10),
                                compressedSize: Self.uint32(bytes, position + 20),
                                size: Self.uint32(bytes, position + 24),
                                localHeaderOffset: Self.uint32(bytes, position + 42))
            position += 46 + nameLength + extraLength + commentLength
        }
        entries = found
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    /// The member's uncompressed bytes.
    func data(_ name: String) throws(Failure) -> Data {
        guard let entry = entries[name] else { throw .missingMember(name) }
        guard entry.size <= Self.maxMemberBytes else { throw .unsupported("member \(name) is too large") }
        let header = entry.localHeaderOffset
        guard header + 30 <= bytes.count, Self.uint32(bytes, header) == 0x0403_4B50 else {
            throw .corrupt("local header of \(name)")
        }
        // The local header's own name and extra lengths, which may differ from the central directory's.
        let start = header + 30 + Self.uint16(bytes, header + 26) + Self.uint16(bytes, header + 28)
        guard start + entry.compressedSize <= bytes.count else { throw .corrupt("data of \(name)") }
        let raw = Array(bytes[start..<(start + entry.compressedSize)])
        switch entry.method {
        case 0:
            return Data(raw)
        case 8:
            do {
                let expanded = try Inflate.decode(raw, maxBytes: Self.maxMemberBytes)
                guard expanded.count == entry.size else { throw Failure.corrupt("size of \(name)") }
                return Data(expanded)
            } catch let failure as Failure {
                throw failure
            } catch {
                throw .corrupt("compressed data of \(name)")
            }
        default:
            throw .unsupported("compression method \(entry.method)")
        }
    }

    private static func uint16(_ bytes: [UInt8], _ offset: Int) -> Int {
        guard offset + 2 <= bytes.count else { return 0 }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    private static func uint32(_ bytes: [UInt8], _ offset: Int) -> Int {
        guard offset + 4 <= bytes.count else { return 0 }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16
            | Int(bytes[offset + 3]) << 24
    }
}
