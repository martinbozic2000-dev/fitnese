import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reads the first worksheet of an .xlsx file as rows of cell text. Shared strings, inline strings and numbers come
/// back as the text the file stores (`2212`, `41.84596514701843`); formulas as their cached value. Cells are placed by
/// their `r` reference, so a skipped cell or row reads as empty text.
enum XLSXReader {
    enum Failure: Error, Equatable {
        case notASpreadsheet
        case unreadable(String)
    }

    static func rows(_ data: Data) throws(Failure) -> [[String]] {
        let zip: ZipReader
        do {
            zip = try ZipReader(data)
        } catch {
            throw .notASpreadsheet
        }
        do {
            let sheet = try firstSheetPath(zip)
            let strings = zip.contains("xl/sharedStrings.xml") ? try sharedStrings(zip.data("xl/sharedStrings.xml")) : []
            return try sheetRows(zip.data(sheet), strings: strings)
        } catch let failure as Failure {
            throw failure
        } catch ZipReader.Failure.missingMember(let name) {
            throw .unreadable("missing \(name)")
        } catch {
            throw .unreadable("\(error)")
        }
    }

    /// The first `<sheet>` in `xl/workbook.xml`, resolved through its relationship; `sheet1.xml` when that fails.
    private static func firstSheetPath(_ zip: ZipReader) throws -> String {
        let fallback = "xl/worksheets/sheet1.xml"
        guard zip.contains("xl/workbook.xml"), zip.contains("xl/_rels/workbook.xml.rels") else {
            guard zip.contains(fallback) else { throw Failure.notASpreadsheet }
            return fallback
        }
        let workbook = ElementCollector(wanted: ["sheet"])
        try workbook.parse(zip.data("xl/workbook.xml"))
        let relations = ElementCollector(wanted: ["Relationship"])
        try relations.parse(zip.data("xl/_rels/workbook.xml.rels"))
        guard let relationId = workbook.elements.first?["r:id"] ?? workbook.elements.first?["id"],
              let target = relations.elements.first(where: { $0["Id"] == relationId })?["Target"] else {
            guard zip.contains(fallback) else { throw Failure.notASpreadsheet }
            return fallback
        }
        let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
        guard zip.contains(path) else { throw Failure.unreadable("missing \(path)") }
        return path
    }

    private static func sharedStrings(_ data: Data) throws -> [String] {
        let reader = SharedStringsParser()
        try reader.parse(data)
        return reader.strings
    }

    private static func sheetRows(_ data: Data, strings: [String]) throws -> [[String]] {
        let reader = SheetParser(strings: strings)
        try reader.parse(data)
        return reader.rows
    }

    /// Zero-based column of a cell reference (`A1` → 0, `AB12` → 27), nil when it has no letters.
    static func column(of reference: String) -> Int? {
        var column = 0
        var sawLetter = false
        for scalar in reference.unicodeScalars {
            guard (65...90).contains(scalar.value) || (97...122).contains(scalar.value) else { break }
            column = column * 26 + Int((scalar.value & 0xDF) - 64)
            sawLetter = true
            guard column <= maxColumns else { return nil }
        }
        return sawLetter ? column - 1 : nil
    }

    /// Spreadsheet limits (Excel's), so a corrupt reference can't ask for an enormous row.
    static let maxColumns = 16_384
    static let maxRows = 1_048_576
}

// MARK: XML parsing

/// Runs `XMLParser` over `data` with `delegate` and turns a failure into an error. Each reader conforms to
/// `XMLParserDelegate` itself (no shared base class): on Linux the delegate methods are protocol witnesses, which a
/// subclass's methods wouldn't replace.
private func parseXML(_ data: Data, delegate: XMLParserDelegate) throws {
    let parser = XMLParser(data: data)
    parser.delegate = delegate
    parser.shouldProcessNamespaces = false
    guard parser.parse() else {
        throw XLSXReader.Failure.unreadable(parser.parserError.map { "\($0)" } ?? "XML")
    }
}

/// Element name without its namespace prefix (`x:row` → `row`).
private func localName(_ name: String) -> String {
    name.split(separator: ":").last.map(String.init) ?? name
}

/// Attributes of every element with one of the wanted local names.
private final class ElementCollector: NSObject, XMLParserDelegate {
    private let wanted: Set<String>
    private(set) var elements: [[String: String]] = []

    init(wanted: Set<String>) {
        self.wanted = wanted
    }

    func parse(_ data: Data) throws { try parseXML(data, delegate: self) }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        if wanted.contains(localName(elementName)) { elements.append(attributes) }
    }
}

/// `xl/sharedStrings.xml`: each `<si>` is one string, the concatenation of its `<t>` runs (phonetic `<rPh>` skipped).
private final class SharedStringsParser: NSObject, XMLParserDelegate {
    private(set) var strings: [String] = []
    private var current: String?
    private var inText = false
    private var phoneticDepth = 0

    func parse(_ data: Data) throws { try parseXML(data, delegate: self) }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        switch localName(elementName) {
        case "si": current = ""
        case "rPh": phoneticDepth += 1
        case "t": inText = phoneticDepth == 0 && current != nil
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch localName(elementName) {
        case "si":
            strings.append(current ?? "")
            current = nil
        case "rPh": phoneticDepth -= 1
        case "t": inText = false
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current?.append(string) }
    }
}

/// A worksheet's `<sheetData>`: rows of cells by reference.
private final class SheetParser: NSObject, XMLParserDelegate {
    private let strings: [String]
    private(set) var rows: [[String]] = []

    private var rowIndex: Int?
    private var cells: [Int: String] = [:]
    private var cellColumn: Int?
    private var cellType = ""
    private var value = ""
    private var inValue = false
    private var inInlineText = false
    private var nextColumn = 0

    init(strings: [String]) {
        self.strings = strings
    }

    func parse(_ data: Data) throws { try parseXML(data, delegate: self) }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        switch localName(elementName) {
        case "row":
            let number = attributes["r"].flatMap(Int.init)
            rowIndex = number.map { $0 - 1 } ?? rows.count
            cells = [:]
            nextColumn = 0
        case "c":
            cellColumn = attributes["r"].flatMap(XLSXReader.column(of:)) ?? nextColumn
            cellType = attributes["t"] ?? "n"
            value = ""
        case "v": inValue = true
        case "t": inInlineText = cellType == "inlineStr"
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch localName(elementName) {
        case "v": inValue = false
        case "t": inInlineText = false
        case "c":
            if let column = cellColumn {
                cells[column] = text()
                nextColumn = column + 1
            }
            cellColumn = nil
        case "row":
            store()
            rowIndex = nil
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue || inInlineText { value.append(string) }
    }

    /// The cell's text by its type: shared string index, boolean, or the stored text (numbers, `str`, inline).
    private func text() -> String {
        switch cellType {
        case "s":
            guard let index = Int(value.trimmingCharacters(in: .whitespaces)), strings.indices.contains(index) else {
                return ""
            }
            return strings[index]
        case "b": return value == "1" ? "TRUE" : "FALSE"
        default: return value
        }
    }

    private func store() {
        guard let rowIndex, rowIndex >= 0, rowIndex < XLSXReader.maxRows else { return }
        let width = (cells.keys.max() ?? -1) + 1
        var row = [String](repeating: "", count: width)
        for (column, text) in cells where column < width { row[column] = text }
        // Rows missing from the file (never written) read as empty rows.
        while rows.count < rowIndex { rows.append([]) }
        if rows.count == rowIndex { rows.append(row) } else if rowIndex < rows.count { rows[rowIndex] = row }
    }
}
