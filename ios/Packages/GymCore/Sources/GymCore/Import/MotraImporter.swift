import Foundation

/// Motra's "Export Data" file, an .xlsx with one sheet of workout blocks:
///
///     <workout title>
///     Workout Start | 2025-12-02 17:34:09
///     Workout End | 2025-12-02 18:11:01
///     Total Duration (seconds) | … , Total Sets, Burned Calories, Total TVL (kgs), Effort
///     Heart Rate Zones / Zone 1 … Zone 5 / their times
///     All Sets
///     Exercise | Weight (kgs) | Reps | Time (seconds) | Distance (m) | Rest Time (seconds) | Effort |
///         Primary Muscle Groups | Note
///     <one row per set>
///     <blank row>
///
/// `MotraWorkbook` flattens those blocks into one CSV row per set (`MotraImporter.expectedHeader`), which the
/// importer then reads like any other export. Times are local wall-clock. Motra's export has no warm-up flag and no
/// RIR; its per-set Effort column is not read. "Time (seconds)" is how long a weighted set took, so it is kept only
/// for sets without reps (holds, carries). A pull-up's weight is the weight added to the body.
public enum MotraImporter: WorkoutImporter {
    public static let source = ImportSource.motra
    public static let expectedHeader = ["Motra Workout", "Workout Start", "Workout End", "Exercise", "Weight (kgs)",
                                        "Reps", "Time (seconds)", "Distance (m)", "Note"]
    private static let required = ["motra workout", "workout start", "exercise", "reps"]

    public static func recognizes(header: [String]) -> Bool {
        let keys = ImportTable.keys(header)
        return keys.isSuperset(of: required) && (keys.contains("weight (kgs)") || keys.contains("weight (lbs)"))
    }

    private struct Columns {
        let title, start, end, exercise, weight, reps, seconds, distance, note: Int?
        let weightUnit: WeightUnit
        let distanceUnit: DistanceUnit
        let count: Int

        init(_ t: ImportTable) {
            count = t.header.count
            title = t.column("Motra Workout"); start = t.column("Workout Start"); end = t.column("Workout End")
            exercise = t.column("Exercise"); reps = t.column("Reps"); seconds = t.column("Time (seconds)")
            note = t.column("Note")
            let kgs = t.column("Weight (kgs)")
            weight = kgs ?? t.column("Weight (lbs)")
            weightUnit = kgs == nil ? .lb : .kg
            let meters = t.column("Distance (m)")
            let kilometers = t.column("Distance (km)")
            distance = meters ?? kilometers ?? t.column("Distance (mi)")
            distanceUnit = meters != nil ? .meters : kilometers != nil ? .kilometers : .miles
        }
    }

    static let dateFormats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss"]

    public static func parse(_ text: String, options: ImportOptions) throws -> WorkoutImportResult {
        let table = try ImportTable(text)
        guard recognizes(header: table.header) else { throw WorkoutImportError.unrecognizedHeader(table.header) }
        let columns = Columns(table)
        let dates = ImportDateParser(formats: dateFormats, timeZone: options.timeZone)
        let outcomes = table.rows.map { parseRow($0, columns: columns, dates: dates) }
        return ImportAssembler.result(outcomes, source: source) { key, _, _ in ImportID.make([source.rawValue, key]) }
    }

    private static func parseRow(_ record: CSVParser.CSVRecord, columns c: Columns,
                                 dates: ImportDateParser) -> ImportRowOutcome {
        let line = record.line
        if let error = record.missingColumns(expected: c.count) { return .failure(error) }
        let startText = record.value(c.start)
        guard let start = dates.date(startText) else {
            return .failure(ImportRowError(line: line, message: "Unreadable date '\(startText)'"))
        }
        let exercise = record.value(c.exercise)
        guard !exercise.isEmpty else { return .failure(ImportRowError(line: line, message: "Missing exercise name")) }
        var cells = ImportSetCells()
        cells.weight = record.value(c.weight)
        cells.weightUnit = c.weightUnit
        cells.reps = record.value(c.reps)
        // A weighted set's time is how long it took, not a target: only a set without reps is timed.
        if case .number(let reps) = ImportNumber.parse(cells.reps), reps > 0 {
            cells.seconds = ""
        } else {
            cells.seconds = record.value(c.seconds)
        }
        cells.distance = record.value(c.distance)
        cells.distanceUnit = c.distanceUnit
        cells.note = record.value(c.note).nonEmpty
        switch cells.build(line: line) {
        case .failure(let error): return .failure(error)
        case .success(nil): return .ignored
        case .success(let set?):
            let title = record.value(c.title).nonEmpty
            let end = dates.date(record.value(c.end)).flatMap { $0 > start ? $0 : nil }
            return .row(ImportRow(workoutKey: startText + "|" + (title ?? ""), startedAt: start, exercise: exercise,
                                  set: set, workoutName: title, endedAt: end))
        }
    }
}

/// Turns Motra's .xlsx export into the flat CSV `MotraImporter` reads.
public enum MotraWorkbook {
    public enum Failure: Error, Equatable {
        /// Not an .xlsx file, or one that can't be read.
        case unreadable
        /// A spreadsheet, but no Motra workout blocks in it.
        case notMotra
    }

    /// True when `data` is a ZIP archive (an .xlsx file), rather than text.
    public static func isSpreadsheet(_ data: Data) -> Bool { ZipReader.isZip(data) }

    /// The export's sets as `MotraImporter.expectedHeader` CSV text.
    public static func csv(fromXLSX data: Data) throws(Failure) -> String {
        let rows: [[String]]
        do {
            rows = try XLSXReader.rows(data)
        } catch {
            throw .unreadable
        }
        return try csv(fromRows: rows)
    }

    /// The flattening itself, on the sheet's rows (testable without a spreadsheet file).
    public static func csv(fromRows rows: [[String]]) throws(Failure) -> String {
        var weightHeader = "Weight (kgs)"
        var distanceHeader = "Distance (m)"
        var lines: [[String]] = []
        var lastTitle = ""
        var title = ""
        var start = ""
        var end = ""
        var setColumns: [String: Int]?
        var sawWorkout = false

        for raw in rows {
            let row = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let first = row.first ?? ""
            let filled = row.filter { !$0.isEmpty }.count
            if let columns = setColumns {
                // The set table ends at the first blank row.
                guard filled > 0 else {
                    setColumns = nil
                    continue
                }
                func cell(_ name: String) -> String {
                    guard let index = columns[name], row.indices.contains(index) else { return "" }
                    return row[index]
                }
                lines.append([title, start, end, cell("exercise"), cell("weight"), cell("reps"), cell("time"),
                              cell("distance"), cell("note")])
                continue
            }
            switch first {
            case "Workout Start":
                sawWorkout = true
                title = lastTitle
                start = row.count > 1 ? row[1] : ""
                end = ""
            case "Workout End":
                end = row.count > 1 ? row[1] : ""
            case "Exercise" where row.count > 2 && row[1].lowercased().hasPrefix("weight"):
                var columns: [String: Int] = [:]
                for (index, name) in row.enumerated() {
                    let key = name.lowercased()
                    if key == "exercise" { columns["exercise"] = index }
                    if key.hasPrefix("weight") {
                        columns["weight"] = index
                        weightHeader = key.contains("lb") ? "Weight (lbs)" : "Weight (kgs)"
                    }
                    if key == "reps" { columns["reps"] = index }
                    if key.hasPrefix("time") { columns["time"] = index }
                    if key.hasPrefix("distance") {
                        columns["distance"] = index
                        distanceHeader = key.contains("(km)") ? "Distance (km)"
                            : key.contains("(mi)") ? "Distance (mi)" : "Distance (m)"
                    }
                    if key == "note" || key == "notes" { columns["note"] = index }
                }
                setColumns = columns
            default:
                // A row with only its first cell is a block title (or a section label such as "All Sets").
                if filled == 1, !first.isEmpty { lastTitle = first }
            }
        }
        guard sawWorkout else { throw .notMotra }
        let header = ["Motra Workout", "Workout Start", "Workout End", "Exercise", weightHeader, "Reps",
                      "Time (seconds)", distanceHeader, "Note"]
        return ([header] + lines).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    /// A CSV field, quoted when it holds a comma, quote or line break.
    private static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
