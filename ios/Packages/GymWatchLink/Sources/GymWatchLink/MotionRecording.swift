import Foundation

// Watch motion recordings (automatic rep counting, step 1): while its workout session runs, the watch records device
// motion (user acceleration, gravity, rotation rate) to a file, sends it to the phone, and the phone's export labels it
// with the sets done meanwhile (exercise, reps, weight, completion time), so a rep counter can be built and tested on
// the owner's own sets.
//
// File: "FNMO", a little-endian UInt32 header length, the header as JSON, then one 22-byte record per sample: a UInt32
// of milliseconds since the recording started and nine Int16s (acceleration x y z, gravity x y z, rotation x y z,
// each value × its scale). A file cut short (the app was stopped mid-write) reads up to its last whole record.

/// x, y, z in the watch's frame (CoreMotion's device axes).
public struct MotionVector: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = MotionVector(x: 0, y: 0, z: 0)

    public var magnitude: Double { (x * x + y * y + z * z).squareRoot() }
}

public struct MotionSample: Sendable, Equatable {
    /// Seconds since the recording started.
    public var time: Double
    /// In g, gravity removed.
    public var acceleration: MotionVector
    /// In g.
    public var gravity: MotionVector
    /// In rad/s.
    public var rotation: MotionVector

    public init(time: Double, acceleration: MotionVector, gravity: MotionVector, rotation: MotionVector) {
        self.time = time
        self.acceleration = acceleration
        self.gravity = gravity
        self.rotation = rotation
    }
}

public struct MotionRecordingHeader: Codable, Sendable, Equatable {
    public let version: Int
    public let recordingId: UUID
    /// The phone workout the session was for, when the watch knew it at the start (the export also matches by time).
    public let workoutId: UUID?
    public let startedAt: Date
    /// Samples per second asked of CoreMotion.
    public let sampleRate: Double
    /// "Watch5,1".
    public let device: String?
    /// "left" / "right": the wrist the watch is on, and the side of the crown.
    public let wrist: String?
    public let crown: String?
    /// What moved: nil for the watch itself, "airpods" for the head (AirPods connected to the watch, recorded next to
    /// the watch's own file with the same `workoutId` and `startedAt`; in the headphones' axes).
    public let source: String?

    public static let airPodsSource = "airpods"

    public init(version: Int = MotionRecordingFormat.version, recordingId: UUID = UUID(), workoutId: UUID?,
                startedAt: Date, sampleRate: Double = MotionRecordingFormat.sampleRate, device: String? = nil,
                wrist: String? = nil, crown: String? = nil, source: String? = nil) {
        self.version = version
        self.recordingId = recordingId
        self.workoutId = workoutId
        self.startedAt = startedAt
        self.sampleRate = sampleRate
        self.device = device
        self.wrist = wrist
        self.crown = crown
        self.source = source
    }

    /// The recording's file name: "<recordingId>.fnmo".
    public var fileName: String { "\(recordingId.uuidString).\(MotionRecordingFormat.fileExtension)" }
}

public struct MotionRecording: Sendable, Equatable {
    public let header: MotionRecordingHeader
    public let samples: [MotionSample]

    public init(header: MotionRecordingHeader, samples: [MotionSample]) {
        self.header = header
        self.samples = samples
    }

    /// Seconds from the start to the last sample.
    public var duration: Double { samples.last?.time ?? 0 }
    public var endedAt: Date { header.startedAt.addingTimeInterval(duration) }
}

public enum MotionRecordingFormat {
    public static let version = 1
    public static let fileExtension = "fnmo"
    /// 50 Hz: enough for reps (at most ~2 per second) and light on a Series 5's battery and storage (~1.1 kB/s).
    public static let sampleRate: Double = 50
    /// Int16 = value × scale: acceleration ±16 g, gravity ±2 g, rotation ±32.7 rad/s.
    public static let accelerationScale: Double = 2_048
    public static let gravityScale: Double = 16_384
    public static let rotationScale: Double = 1_000
    public static let recordSize = 4 + 9 * 2
    /// A recording stops growing after this long (a session left running), about 12 MB.
    public static let maxDuration: TimeInterval = 3 * 60 * 60
    static let magic: [UInt8] = Array("FNMO".utf8)

    /// Whether `name` is a recording's file name ("<UUID>.fnmo"), so a received file can be stored under it.
    public static func isFileName(_ name: String) -> Bool {
        let suffix = "." + fileExtension
        guard name.hasSuffix(suffix) else { return false }
        return UUID(uuidString: String(name.dropLast(suffix.count))) != nil
    }
}

public enum MotionRecordingCodec {
    public enum DecodingError: Error, Equatable {
        case notARecording
        case unsupportedVersion(Int)
        case malformedHeader
    }

    /// The start of a file: magic, header length, header.
    public static func encode(header: MotionRecordingHeader) throws -> Data {
        let json = try encoder.encode(header)
        var data = Data(MotionRecordingFormat.magic)
        append(UInt32(json.count), to: &data)
        data.append(json)
        return data
    }

    /// Records to append after the header.
    public static func encode(_ samples: [MotionSample]) -> Data {
        var data = Data(capacity: samples.count * MotionRecordingFormat.recordSize)
        for sample in samples {
            let ms = (max(0, sample.time) * 1_000).rounded()
            append(ms >= Double(UInt32.max) ? UInt32.max : UInt32(ms), to: &data)
            for (vector, scale) in [(sample.acceleration, MotionRecordingFormat.accelerationScale),
                                    (sample.gravity, MotionRecordingFormat.gravityScale),
                                    (sample.rotation, MotionRecordingFormat.rotationScale)] {
                append(quantize(vector.x, scale), to: &data)
                append(quantize(vector.y, scale), to: &data)
                append(quantize(vector.z, scale), to: &data)
            }
        }
        return data
    }

    public static func decodeHeader(_ data: Data) throws -> (header: MotionRecordingHeader, samplesOffset: Int) {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<4]) == MotionRecordingFormat.magic else { throw DecodingError.notARecording }
        let length = Int(readUInt32(bytes, at: 4))
        guard bytes.count >= 8 + length else { throw DecodingError.malformedHeader }
        let header: MotionRecordingHeader
        do {
            header = try decoder.decode(MotionRecordingHeader.self, from: Data(bytes[8..<(8 + length)]))
        } catch {
            throw DecodingError.malformedHeader
        }
        guard header.version <= MotionRecordingFormat.version else {
            throw DecodingError.unsupportedVersion(header.version)
        }
        return (header, 8 + length)
    }

    /// The whole recording; a partial last record (a file cut short) is left out.
    public static func decode(_ data: Data) throws -> MotionRecording {
        let (header, offset) = try decodeHeader(data)
        let bytes = [UInt8](data)
        let size = MotionRecordingFormat.recordSize
        let count = (bytes.count - offset) / size
        var samples: [MotionSample] = []
        samples.reserveCapacity(count)
        for index in 0..<count {
            let at = offset + index * size
            func value(_ n: Int, _ scale: Double) -> Double { Double(readInt16(bytes, at: at + 4 + n * 2)) / scale }
            samples.append(MotionSample(
                time: Double(readUInt32(bytes, at: at)) / 1_000,
                acceleration: MotionVector(x: value(0, MotionRecordingFormat.accelerationScale),
                                           y: value(1, MotionRecordingFormat.accelerationScale),
                                           z: value(2, MotionRecordingFormat.accelerationScale)),
                gravity: MotionVector(x: value(3, MotionRecordingFormat.gravityScale),
                                      y: value(4, MotionRecordingFormat.gravityScale),
                                      z: value(5, MotionRecordingFormat.gravityScale)),
                rotation: MotionVector(x: value(6, MotionRecordingFormat.rotationScale),
                                       y: value(7, MotionRecordingFormat.rotationScale),
                                       z: value(8, MotionRecordingFormat.rotationScale))))
        }
        return MotionRecording(header: header, samples: samples)
    }

    // MARK: Private

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    private static func quantize(_ value: Double, _ scale: Double) -> Int16 {
        guard value.isFinite else { return 0 }
        let scaled = (value * scale).rounded()
        return Int16(min(max(scaled, Double(Int16.min)), Double(Int16.max)))
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private static func append(_ value: Int16, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private static func readUInt32(_ bytes: [UInt8], at index: Int) -> UInt32 {
        UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16
            | UInt32(bytes[index + 3]) << 24
    }

    private static func readInt16(_ bytes: [UInt8], at index: Int) -> Int16 {
        Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)
    }
}
