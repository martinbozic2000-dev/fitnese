import Foundation
import Testing
@testable import GymCore

@Suite struct MotraImporterTests {
    static let utc = TimeZone(identifier: "UTC")!

    /// `scripts/make-motra-fixture.py`'s made-up export: "Monday Evening Push, Heavy" (bench, pull-ups with and
    /// without added weight, a timed wall sit, a farmer's walk by distance, an empty ab-crunch row), a run with no sets,
    /// and "Friday Morning Legs". Regenerate with `python3 scripts/make-motra-fixture.py /tmp/m.xlsx --base64`.
    static let xlsxBase64 = [
        "UEsDBBQAAAAAAAAAIVym5wqgtgIAALYCAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbDw/eG1sIHZlcnNpb249IjEuMCIgZW5jb2Rpbmc9IlVURi04",
        "IiBzdGFuZGFsb25lPSJ5ZXMiPz4KPFR5cGVzIHhtbG5zPSJodHRwOi8vc2NoZW1hcy5vcGVueG1sZm9ybWF0cy5vcmcvcGFja2FnZS8yMDA2L2Nv",
        "bnRlbnQtdHlwZXMiPjxEZWZhdWx0IEV4dGVuc2lvbj0icmVscyIgQ29udGVudFR5cGU9ImFwcGxpY2F0aW9uL3ZuZC5vcGVueG1sZm9ybWF0cy1w",
        "YWNrYWdlLnJlbGF0aW9uc2hpcHMreG1sIi8+PERlZmF1bHQgRXh0ZW5zaW9uPSJ4bWwiIENvbnRlbnRUeXBlPSJhcHBsaWNhdGlvbi94bWwiLz48",
        "T3ZlcnJpZGUgUGFydE5hbWU9Ii94bC93b3JrYm9vay54bWwiIENvbnRlbnRUeXBlPSJhcHBsaWNhdGlvbi92bmQub3BlbnhtbGZvcm1hdHMtb2Zm",
        "aWNlZG9jdW1lbnQuc3ByZWFkc2hlZXRtbC5zaGVldC5tYWluK3htbCIvPjxPdmVycmlkZSBQYXJ0TmFtZT0iL3hsL3dvcmtzaGVldHMvc2hlZXQx",
        "LnhtbCIgQ29udGVudFR5cGU9ImFwcGxpY2F0aW9uL3ZuZC5vcGVueG1sZm9ybWF0cy1vZmZpY2Vkb2N1bWVudC5zcHJlYWRzaGVldG1sLndvcmtz",
        "aGVldCt4bWwiLz48T3ZlcnJpZGUgUGFydE5hbWU9Ii94bC9zaGFyZWRTdHJpbmdzLnhtbCIgQ29udGVudFR5cGU9ImFwcGxpY2F0aW9uL3ZuZC5v",
        "cGVueG1sZm9ybWF0cy1vZmZpY2Vkb2N1bWVudC5zcHJlYWRzaGVldG1sLnNoYXJlZFN0cmluZ3MreG1sIi8+PC9UeXBlcz5QSwMEFAAAAAAAAAAh",
        "XAZZx4IoAQAAKAEAAAsAAABfcmVscy8ucmVsczw/eG1sIHZlcnNpb249IjEuMCIgZW5jb2Rpbmc9IlVURi04IiBzdGFuZGFsb25lPSJ5ZXMiPz4K",
        "PFJlbGF0aW9uc2hpcHMgeG1sbnM9Imh0dHA6Ly9zY2hlbWFzLm9wZW54bWxmb3JtYXRzLm9yZy9wYWNrYWdlLzIwMDYvcmVsYXRpb25zaGlwcyI+",
        "PFJlbGF0aW9uc2hpcCBJZD0icklkMSIgVHlwZT0iaHR0cDovL3NjaGVtYXMub3BlbnhtbGZvcm1hdHMub3JnL29mZmljZURvY3VtZW50LzIwMDYv",
        "cmVsYXRpb25zaGlwcy9vZmZpY2VEb2N1bWVudCIgVGFyZ2V0PSJ4bC93b3JrYm9vay54bWwiLz48L1JlbGF0aW9uc2hpcHM+UEsDBBQAAAAIAAAA",
        "IVz3kfmlvwAAAB4BAAAPAAAAeGwvd29ya2Jvb2sueG1sjY+xasQwEET7fIXYPpadIgRj+ZojcH1CasVan4W1u2ZXlzh/H7jL9akGHswbZjjsVNwX",
        "qmXhAF3TgkOeJGU+B3h/e318AWc1copFGAP8oMFhfBi+RddPkdXtVNgCLLVuvfc2LUjRGtmQdyqzKMVqjejZ26YYky2IlYp/attnTzEz3Ay9/sch",
        "85wnPMp0IeR6kyiWWLOwLXkzGIfrgv2l40gY4EN0lUs1cFd6SgE6cNrnFEBPqQM/Dv5e9Pdv4y9QSwMEFAAAAAgAAAAhXPrE8SLNAAAAtgEAABoA",
        "AAB4bC9fcmVscy93b3JrYm9vay54bWwucmVsc62QvWrEMBCE+zyF2D6WfUUI4eRrjsC1ifMAQlrL4qRdoVUS39sHAvkxXJEi1cAU33zM/rDmpN6w",
        "SmQyMHQ9KCTHPlIw8DI93t6DkmbJ28SEBi4ocBhv9k+YbItMssQias2JxMDSWnnQWtyC2UrHBWnNaeaabZOOa9DFurMNqHd9f6frbwaMG6Y6eQP1",
        "5AdQ06XgX9g8z9Hhkd1rRmpXJvQ717MsiA3UZGvAZuC7Ev0ZQ7fmBPq6zO4/ZWSxFf1zq5GC/Aht6i8Zvbl7/ABQSwMEFAAAAAgAAAAhXIqjUp9C",
        "AgAABwoAABQAAAB4bC9zaGFyZWRTdHJpbmdzLnhtbJ2WW0/bQBCF3/srRn4plRJ8IYFgJUFcAkglVcSlSH0b7Im9Yi9mZzdK/n0VqiKeqnFfre/4",
        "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",
        "eG1sUEsFBgAAAAAGAAYAhwEAAJQNAAAAAA=="
    ].joined()

    static var xlsx: Data { Data(base64Encoded: xlsxBase64)! }

    /// What `MotraWorkbook` makes of a Motra export (auto-detect works on it like on any CSV).
    static let flat = """
    Motra Workout,Workout Start,Workout End,Exercise,Weight (kgs),Reps,Time (seconds),Distance (m),Note
    Legs,2026-01-09 07:30:00,2026-01-09 08:25:00,Machine Pendulum Squat,100,10,40.2,0,
    """

    private func parse(_ text: String) throws -> WorkoutImportResult {
        try MotraImporter.parse(text, options: ImportOptions(timeZone: Self.utc))
    }

    @Test func flattensTheWorkbookIntoOneRowPerSet() throws {
        let csv = try MotraWorkbook.csv(fromXLSX: Self.xlsx)
        let lines = csv.split(separator: "\n").map(String.init)
        #expect(lines.first == MotraImporter.expectedHeader.joined(separator: ","))
        #expect(lines.count == 1 + 9)
        #expect(lines[1] == "\"Monday Evening Push, Heavy\",2026-01-05 18:00:00,2026-01-05 19:10:00,"
            + "Barbell Bench Press,60,10,31.877690076828003,0,")
        #expect(lines[2].hasSuffix(",\"Paused, 1s\""))
        #expect(lines.last?.hasPrefix("Friday Morning Legs,2026-01-09 07:30:00,") == true)
        #expect(WorkoutImporters.detect(csv) == .motra)
    }

    @Test func importsWorkoutsWithTitlesAndTimes() throws {
        let result = try parse(MotraWorkbook.csv(fromXLSX: Self.xlsx))
        #expect(result.source == .motra)
        #expect(result.rowErrors.isEmpty)
        // The run has no sets, so it brings no workout; the empty ab-crunch row is skipped.
        #expect(result.workouts.map(\.name) == ["Monday Evening Push, Heavy", "Friday Morning Legs"])
        #expect(result.ignoredRowCount == 1)
        let push = result.workouts[0]
        #expect(push.startedAt == Date(timeIntervalSince1970: 1_767_636_000)) // 2026-01-05 18:00 UTC
        #expect(push.endedAt == push.startedAt.addingTimeInterval(70 * 60))
        #expect(push.entries.map(\.exerciseName)
            == ["Barbell Bench Press", "Pull-Up", "Wall Sit", "Kettlebell Farmer's Walk"])
    }

    @Test func setsKeepWeightRepsHoldsAndDistances() throws {
        let push = try parse(MotraWorkbook.csv(fromXLSX: Self.xlsx)).workouts[0]
        let bench = push.entries[0].sets
        #expect(bench.map(\.weightKg) == [60, 80])
        #expect(bench.map(\.reps) == [10, 8])
        // How long a weighted set took is not kept: it isn't a timed set.
        #expect(bench.allSatisfy { $0.durationSec == nil })
        #expect(bench[1].note == "Paused, 1s")
        #expect(bench.allSatisfy { !$0.warmup && $0.rpe == nil })
        // A pull-up's weight is what was added to the body.
        #expect(push.entries[1].sets.map(\.weightKg) == [10, 0])
        let wallSit = push.entries[2].sets[0]
        #expect(wallSit.reps == 0 && wallSit.durationSec == 45)
        let walk = push.entries[3].sets[0]
        #expect(walk.weightKg == 24 && walk.reps == 0 && walk.distanceM == 30)
    }

    @Test func reimportingGivesTheSameIds() throws {
        let csv = try MotraWorkbook.csv(fromXLSX: Self.xlsx)
        #expect(try parse(csv).workouts.map(\.id) == parse(csv).workouts.map(\.id))
    }

    @Test func poundsAndBadRows() throws {
        let csv = """
        Motra Workout,Workout Start,Workout End,Exercise,Weight (lbs),Reps,Time (seconds),Distance (m),Note
        Upper,2026-01-05 18:00:00,2026-01-05 19:00:00,Dumbbell Shrug,100,12,20,0,
        Upper,2026-01-05 18:00:00,2026-01-05 19:00:00,Dumbbell Shrug,100,x,20,0,
        Upper,sometime,2026-01-05 19:00:00,Dumbbell Shrug,100,12,20,0,
        """
        let result = try parse(csv)
        #expect(result.workouts.count == 1)
        #expect(abs((result.workouts[0].entries[0].sets[0].weightKg) - 45.359237) < 0.0001)
        #expect(result.rowErrors.map(\.line) == [3, 4])
    }

    @Test func aSpreadsheetWithoutWorkoutsIsNotMotra() {
        #expect(throws: MotraWorkbook.Failure.notMotra) {
            try MotraWorkbook.csv(fromRows: [["Date", "Lift"], ["2026-01-05", "Bench"]])
        }
        #expect(throws: MotraWorkbook.Failure.unreadable) {
            try MotraWorkbook.csv(fromXLSX: Data("Date,Lift\n".utf8))
        }
        #expect(MotraWorkbook.isSpreadsheet(Self.xlsx))
        #expect(!MotraWorkbook.isSpreadsheet(Data("Motra Workout,Workout Start".utf8)))
    }

    @Test func pastedRowsWithBlankCellsAndAnEndingTable() throws {
        // A table that runs to the end of the sheet (no blank row after it) still counts.
        let rows: [[String]] = [
            ["Legs"], ["Workout Start", "2026-01-09 07:30:00"], ["Workout End", "2026-01-09 08:25:00"],
            ["All Sets"],
            ["Exercise", "Weight (kgs)", "Reps", "Time (seconds)", "Distance (m)", "Rest Time (seconds)", "Effort",
             "Primary Muscle Groups", "Note"],
            ["Machine Leg Extension", "50", "12", "", "", "", "", "quads"],
        ]
        let result = try parse(MotraWorkbook.csv(fromRows: rows))
        #expect(result.workouts.map(\.name) == ["Legs"])
        #expect(result.workouts[0].entries[0].sets.map(\.reps) == [12])
    }
}

@Suite struct XLSXReaderTests {
    @Test func readsSharedInlineAndNumberCellsInPlace() throws {
        let rows = try XLSXReader.rows(MotraImporterTests.xlsx)
        #expect(rows[0] == ["Monday Evening Push, Heavy"])
        #expect(rows[1] == ["Workout Start", "2026-01-05 18:00:00"])
        #expect(rows[3] == ["Total Duration (seconds)", "4200"])
        #expect(rows[7] == ["Effort", "N/A"]) // an inline string
        #expect(rows[8] == ["   "])
        #expect(rows[15] == ["Barbell Bench Press", "60", "10", "31.877690076828003", "0", "0", "", "chest", ""])
    }

    @Test func columnReferences() {
        #expect(XLSXReader.column(of: "A1") == 0)
        #expect(XLSXReader.column(of: "I7404") == 8)
        #expect(XLSXReader.column(of: "AB12") == 27)
        #expect(XLSXReader.column(of: "12") == nil)
        #expect(XLSXReader.column(of: "ZZZZZ1") == nil)
    }

    @Test func notAZipIsNotASpreadsheet() {
        #expect(throws: XLSXReader.Failure.notASpreadsheet) { try XLSXReader.rows(Data("hello".utf8)) }
    }
}

@Suite struct InflateTests {
    private static let text = Array("Barbell Bench Press".utf8)

    @Test func storedAndFixedBlocks() throws {
        // zlib's raw deflate of the text: level 0 (one stored block) and Z_FIXED (fixed Huffman codes).
        let stored = try #require(Data(base64Encoded: "ARMA7P9CYXJiZWxsIEJlbmNoIFByZXNz"))
        let fixed = try #require(Data(base64Encoded: "c0osSkrNyVFwSs1LzlAIKEotLgYA"))
        #expect(try Inflate.decode([UInt8](stored), maxBytes: 100) == Self.text)
        #expect(try Inflate.decode([UInt8](fixed), maxBytes: 100) == Self.text)
    }

    @Test func refusesTruncatedOversizedAndInvalidInput() throws {
        let fixed = [UInt8](try #require(Data(base64Encoded: "c0osSkrNyVFwSs1LzlAIKEotLgYA")))
        #expect(throws: Inflate.Failure.truncated) { try Inflate.decode(Array(fixed.prefix(5)), maxBytes: 100) }
        #expect(throws: Inflate.Failure.tooLarge) { try Inflate.decode(fixed, maxBytes: 5) }
        #expect(throws: Inflate.Failure.invalidBlockType) { try Inflate.decode([0x07], maxBytes: 100) }
        #expect(throws: Inflate.Failure.invalidStoredLength) {
            try Inflate.decode([0x01, 0x02, 0x00, 0x00, 0x00, 0x41, 0x42], maxBytes: 100)
        }
    }
}
