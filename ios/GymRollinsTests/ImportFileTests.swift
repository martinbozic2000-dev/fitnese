import Foundation
import GymCore
import Testing
@testable import GymRollins

/// Security: CSV import refuses files over 25 MB before reading them.
@Suite struct ImportFileTests {
    private func tempFile(bytes: Int? = nil, text: String? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "import-\(UUID()).csv")
        try Data((text ?? "").utf8).write(to: url)
        if let bytes {
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(bytes)) // sparse: no real 26 MB write
            try handle.close()
        }
        return url
    }

    @Test func oversizedFileIsRefused() throws {
        let url = try tempFile(bytes: ImportFile.maxBytes + 1)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: ImportFile.Failure.tooLarge) { try ImportFile.readText(at: url) }
        #expect(ImportFile.Failure.tooLarge.message.contains("25 MB"))
    }

    @Test func fileAtTheCapAndSmallFilesAreRead() throws {
        let small = try tempFile(text: "Date,Exercise\n")
        defer { try? FileManager.default.removeItem(at: small) }
        #expect(try ImportFile.readText(at: small) == "Date,Exercise\n")
        let atCap = try tempFile(text: "abcd")
        defer { try? FileManager.default.removeItem(at: atCap) }
        #expect(try ImportFile.readText(at: atCap, maxBytes: 4) == "abcd")
        #expect(throws: ImportFile.Failure.tooLarge) { try ImportFile.readText(at: atCap, maxBytes: 3) }
    }

    @Test func missingOrNonUTF8FilesAreUnreadable() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID()).csv")
        #expect(throws: ImportFile.Failure.unreadable) { try ImportFile.readText(at: missing) }
        let binary = FileManager.default.temporaryDirectory.appending(path: "bin-\(UUID()).csv")
        try Data([0xFF, 0xFE, 0xFD]).write(to: binary)
        defer { try? FileManager.default.removeItem(at: binary) }
        #expect(throws: ImportFile.Failure.unreadable) { try ImportFile.readText(at: binary) }
    }

    private final class Token {}

    private func fixture(_ name: String) throws -> URL {
        try #require(Bundle(for: Token.self).url(forResource: name, withExtension: "xlsx"))
    }

    /// Motra's export is an .xlsx: it comes back as the CSV `MotraImporter` reads.
    @Test func motraSpreadsheetBecomesCSV() throws {
        let text = try ImportFile.readText(at: fixture("motra-sample"))
        #expect(text.hasPrefix("Motra Workout,Workout Start,Workout End,Exercise,Weight (kgs),"))
        #expect(WorkoutImporters.detect(text) == .motra)
    }

    @Test func otherSpreadsheetsAreRefusedWithAMessage() throws {
        #expect(throws: ImportFile.Failure.unsupportedSpreadsheet) { try ImportFile.readText(at: fixture("not-motra")) }
        #expect(ImportFile.Failure.unsupportedSpreadsheet.message.contains("Motra"))
        let broken = FileManager.default.temporaryDirectory.appending(path: "broken-\(UUID()).xlsx")
        try Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x01, 0x02]).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        #expect(throws: ImportFile.Failure.unreadable) { try ImportFile.readText(at: broken) }
    }
}
