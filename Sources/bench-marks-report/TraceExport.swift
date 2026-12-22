import Foundation

/// One value of an exported table: its element's name, which names its type, its own text and the
/// values nested in it, in order.
struct TraceValue: Hashable, Sendable {
    let type: String
    let text: String
    let nested: [TraceValue]

    /// Its text, or with values nested in it their content joined in order: a message, a narrative.
    var content: String {
        nested.isEmpty ? text : nested.map(\.content).joined()
    }

    /// The first value of `type` nested in it.
    func nested(_ type: String) -> TraceValue? {
        nested.first { $0.type == type }
    }
}

/// One row of an export: its number in the file, from 1, and the values of the columns read; a column
/// whose cell is a sentinel has none.
struct TraceRow: Sendable {
    let table: String
    let number: Int
    let values: [String: TraceValue]

    func value(_ column: String) -> TraceValue? {
        values[column]
    }

    /// The value of `column`; a sentinel is a missing value.
    func require(_ column: String) throws(Limitation) -> TraceValue {
        guard let value = values[column] else { throw .missingValue(table: table, column: column, row: number) }
        return value
    }

    /// The value of `column` as a decimal integer read from its text, never its `fmt` label.
    func integer(_ column: String) throws(Limitation) -> Int64 {
        guard let integer = Int64(try require(column).text) else {
            throw .invalidValue(table: table, column: column, row: number)
        }
        return integer
    }
}

/// Reads what `xctrace export --xpath` wrote of one table: under each `<node>` the rows of a matching
/// table, the first node led by a `<schema>` whose `<col>`s name the columns in row order. A schema or
/// row outside every node is no table's, so the export cannot be read. A value first seen carries
/// `id`; a later use is an empty element of the same type with `ref` to it, and ids hold for the whole
/// file, across nodes. `<sentinel/>` takes one column's place and means missing.
struct TraceExport {
    /// The file's name, as diagnostics give it.
    let file: String
    /// The schema the export must hold.
    let table: String
    /// The columns to read, by mnemonic.
    let columns: [String]

    /// Calls `row` with each row of `data` in order, holding the columns asked for. Ids are registered
    /// from every value of every row, whether or not its column is read.
    func read(_ data: Data, row: @escaping (TraceRow) throws(Limitation) -> Void) throws(Limitation) {
        let reader = Reader(export: self, row: row)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let parsed = parser.parse()
        if let failure = reader.failure {
            throw failure
        }
        guard parsed else { throw .invalidXML(file: file) }
        guard reader.layout != nil else { throw .missingTable(table: table) }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let export: TraceExport
        let handle: (TraceRow) throws(Limitation) -> Void
        var failure: Limitation?
        /// Every column's mnemonic in row order, once the schema is read.
        var layout: [String]?
        var schemaName: String?
        var schemaColumns: [String]?
        var mnemonic: String?
        /// How many `<node>` elements are open around the element being read.
        var openNodes = 0
        /// The row being read, its cells so far, and the values open inside it, innermost last.
        var rowNumber = 0
        var cells: [TraceValue?]?
        var open: [Builder] = []
        var ids: [String: TraceValue] = [:]

        struct Builder {
            let type: String
            let id: String?
            let ref: String?
            var text = ""
            var nested: [TraceValue] = []
        }

        init(export: TraceExport, row: @escaping (TraceRow) throws(Limitation) -> Void) {
            self.export = export
            self.handle = row
        }

        func fail(_ limitation: Limitation, _ parser: XMLParser) {
            if failure == nil {
                failure = limitation
            }
            parser.abortParsing()
        }

        func parser(
            _ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            guard failure == nil else { return }
            if cells != nil {
                open.append(Builder(type: element, id: attributes["id"], ref: attributes["ref"]))
                return
            }
            switch element {
            case "node":
                openNodes += 1
            case "schema" where openNodes == 0, "row" where openNodes == 0:
                return fail(.outsideNode(file: export.file), parser)
            case "schema":
                schemaName = attributes["name"]
                schemaColumns = []
            case "mnemonic" where schemaColumns != nil:
                mnemonic = ""
            case "row":
                guard layout != nil else { return fail(.missingTable(table: export.table), parser) }
                rowNumber += 1
                cells = []
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard failure == nil else { return }
            if cells != nil, !open.isEmpty {
                open[open.count - 1].text += string
            } else if mnemonic != nil {
                mnemonic! += string
            }
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            guard failure == nil else { return }
            if let builder = open.popLast() {
                let value: TraceValue?
                do {
                    value = try finish(builder)
                } catch {
                    return fail(error, parser)
                }
                if open.isEmpty {
                    cells!.append(value)
                } else if let value {
                    open[open.count - 1].nested.append(value)
                }
                return
            }
            switch element {
            case "node":
                openNodes -= 1
            case "mnemonic" where mnemonic != nil:
                schemaColumns!.append(mnemonic!)
                mnemonic = nil
            case "schema":
                guard schemaName == export.table, let columns = schemaColumns else {
                    return fail(.missingTable(table: export.table), parser)
                }
                if let layout {
                    // A later node repeats the schema of the first: the rows keep one layout.
                    guard layout == columns else { return fail(.invalidXML(file: export.file), parser) }
                } else {
                    if let absent = export.columns.first(where: { !columns.contains($0) }) {
                        return fail(.missingColumn(table: export.table, column: absent), parser)
                    }
                    // A column read by name must have one place in the row.
                    if let repeated = export.columns.first(where: { column in columns.filter { $0 == column }.count > 1 }) {
                        return fail(.duplicateColumn(table: export.table, column: repeated), parser)
                    }
                    layout = columns
                }
                schemaColumns = nil
            case "row":
                guard let row = cells, let layout else { return }
                cells = nil
                guard row.count == layout.count else {
                    return fail(.invalidRow(table: export.table, row: rowNumber), parser)
                }
                var values: [String: TraceValue] = [:]
                for (column, value) in zip(layout, row) where export.columns.contains(column) {
                    values[column] = value
                }
                do {
                    try handle(TraceRow(table: export.table, number: rowNumber, values: values))
                } catch {
                    fail(error, parser)
                }
            default:
                break
            }
        }

        /// The value `builder` read, a reference resolved; nil for a sentinel.
        func finish(_ builder: Builder) throws(Limitation) -> TraceValue? {
            if builder.type == "sentinel" {
                return nil
            }
            if let ref = builder.ref {
                guard builder.id == nil, builder.nested.isEmpty,
                    builder.text.allSatisfy(\.isWhitespace)
                else { throw .invalidXML(file: export.file) }
                guard let earlier = ids[ref] else { throw .unresolvedRef(id: ref, file: export.file) }
                guard earlier.type == builder.type else { throw .incompatibleRef(id: ref, file: export.file) }
                return earlier
            }
            let value = TraceValue(type: builder.type, text: builder.text, nested: builder.nested)
            if let id = builder.id {
                guard ids[id] == nil else { throw .duplicateID(id: id, file: export.file) }
                ids[id] = value
            }
            return value
        }

        func parser(_ parser: XMLParser, parseErrorOccurred error: any Error) {
            if failure == nil {
                failure = .invalidXML(file: export.file)
            }
        }
    }
}
