import Foundation

public struct CSVParseError: Error, Sendable, Equatable {
    /// 1-indexed physical line in the source text.
    public let line: Int
    public let message: String

    public init(line: Int, message: String) {
        self.line = line
        self.message = message
    }
}

public struct CSVDocument: Sendable, Equatable {
    public let headers: [String]
    public let rows: [[String]]
    /// The 1-indexed physical line on which each row starts (parallel to `rows`).
    public let rowLineNumbers: [Int]

    public init(headers: [String], rows: [[String]], rowLineNumbers: [Int]) {
        self.headers = headers
        self.rows = rows
        self.rowLineNumbers = rowLineNumbers
    }
}

public enum CSVImportPreset: String, Sendable, CaseIterable, Equatable {
    case fuelly
    case roadTrip
    case generic
}

/// How to read a column named only `price`, which can hold a unit price or a total.
public enum CSVPriceColumnMode: String, Sendable, CaseIterable, Equatable {
    case unitPrice
    case totalCost
    /// Refuses to guess: the import throws unless the file has an explicit cost or unit-price column.
    case requireExplicit
}

/// One fuel row. Odometer and quantity keep the units of the source file; CSV carries no unit data.
public struct CSVFuelRow: Sendable, Equatable {
    public let date: Date
    public let odometer: Double
    public let quantity: Double
    public let totalCost: Decimal
    public let isFull: Bool
    public let missedPrevious: Bool
    public let notes: String
    /// `importFuelCSV` checks this with `BackupPackageCodec.isValidReceiptFilename`. The initializer does
    /// not, so code that builds rows directly must validate the name before using it for file access.
    public let receiptFilename: String?

    public init(
        date: Date,
        odometer: Double,
        quantity: Double,
        totalCost: Decimal,
        isFull: Bool = true,
        missedPrevious: Bool = false,
        notes: String = "",
        receiptFilename: String? = nil
    ) {
        self.date = date
        self.odometer = odometer
        self.quantity = quantity
        self.totalCost = totalCost
        self.isFull = isFull
        self.missedPrevious = missedPrevious
        self.notes = notes
        self.receiptFilename = receiptFilename
    }
}

public struct CSVDateSample: Sendable, Equatable {
    /// 1-indexed physical line in the source CSV text.
    public let line: Int
    /// Raw date cell value before parsing (for example, `"03/04/2026"`).
    public let rawText: String
    /// Parsed timestamp in the target time zone.
    public let parsedDate: Date
    /// True when written with slashes and both month and day components are in `1...12` (`MM/dd` vs. `dd/MM` ambiguity).
    public let isAmbiguousSlashDate: Bool

    public init(line: Int, rawText: String, parsedDate: Date, isAmbiguousSlashDate: Bool = false) {
        self.line = line
        self.rawText = rawText
        self.parsedDate = parsedDate
        self.isAmbiguousSlashDate = isAmbiguousSlashDate
    }
}

public struct CSVImportResult: Sendable, Equatable {
    public let rows: [CSVFuelRow]
    /// At most one error (the first problem found) for each rejected row.
    public let rowErrors: [CSVParseError]
    /// Parsed date provenance parallel to `rows` (1-to-1 with `rows`).
    public let rowDateSamples: [CSVDateSample]

    public init(rows: [CSVFuelRow], rowErrors: [CSVParseError], rowDateSamples: [CSVDateSample] = []) {
        self.rows = rows
        self.rowErrors = rowErrors
        self.rowDateSamples = rowDateSamples
    }
}

/// Pure staged CSV deduplication and sample-date selection plan (zero persistence side effects).
public struct CSVStagingEvaluation: Sendable, Equatable {
    public let validRows: [CSVFuelRow]
    public let duplicateCount: Int
    public let dateSamples: [CSVDateSample]
    public let rowErrors: [CSVParseError]

    public init(
        text: String,
        preset: CSVImportPreset,
        priceMode: CSVPriceColumnMode,
        existing: [FuelEntrySnapshot],
        timeZone: TimeZone = .current,
        maxDateSamples: Int = 5
    ) throws {
        let parsed = try CSVEngine.importFuelCSV(
            text, preset: preset, priceColumnMode: priceMode, defaultTimeZone: timeZone
        )
        var known = Set(existing.map(DedupeKey.init))
        var keptRows: [CSVFuelRow] = []
        var keptSamples: [CSVDateSample] = []
        for (index, row) in parsed.rows.enumerated() {
            if known.insert(DedupeKey(row)).inserted {
                keptRows.append(row)
                if index < parsed.rowDateSamples.count {
                    keptSamples.append(parsed.rowDateSamples[index])
                }
            }
        }
        validRows = keptRows
        duplicateCount = parsed.rows.count - keptRows.count
        rowErrors = parsed.rowErrors

        // Choose up to `maxDateSamples` dates from valid rows (or all parsed rows when all rows are duplicates),
        // prioritizing ambiguous `MM/dd` slash dates first so users catch day/month swaps before importing.
        let pool = keptSamples.isEmpty ? parsed.rowDateSamples : keptSamples
        let limit = max(0, maxDateSamples)
        if pool.count <= limit {
            dateSamples = pool
        } else {
            var chosenIndices = Set<Int>()
            for (idx, sample) in pool.enumerated() where sample.isAmbiguousSlashDate && chosenIndices.count < limit {
                chosenIndices.insert(idx)
            }
            if chosenIndices.count < limit, !pool.isEmpty {
                chosenIndices.insert(0)
            }
            if chosenIndices.count < limit, pool.count > 1 {
                chosenIndices.insert(pool.count - 1)
            }
            for idx in pool.indices where chosenIndices.count < limit {
                chosenIndices.insert(idx)
            }
            dateSamples = chosenIndices.sorted().map { pool[$0] }
        }
    }

    private struct DedupeKey: Hashable {
        let time: Double
        let odometer, quantity: Double
        let cost: Decimal
        let isFull, missedPrevious: Bool
        let notes: String
        let receipt: String?

        init(_ entry: FuelEntrySnapshot) {
            (time, odometer, quantity) = (entry.date.timeIntervalSinceReferenceDate, entry.odometer, entry.quantity)
            (cost, isFull, missedPrevious) = (entry.totalCost, entry.isFull, entry.missedPrevious)
            (notes, receipt) = (Self.trimmed(entry.notes), entry.receiptFilename?.lowercased())
        }

        init(_ row: CSVFuelRow) {
            (time, odometer, quantity) = (row.date.timeIntervalSinceReferenceDate, row.odometer, row.quantity)
            (cost, isFull, missedPrevious) = (row.totalCost, row.isFull, row.missedPrevious)
            (notes, receipt) = (Self.trimmed(row.notes), row.receiptFilename?.lowercased())
        }

        private static func trimmed(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Pure RFC-4180 parser and serializer, plus fuel-log import presets.
public enum CSVEngine: Sendable {

    // MARK: - Parse

    /// Parses CSV text. The first non-blank record is the header row.
    ///
    /// Accepts CRLF, LF, or bare CR line endings and strips a leading UTF-8 BOM. Fully blank lines are
    /// skipped but still counted in line numbers. An unclosed quote reports the line where it opened.
    public static func parse(_ text: String) throws -> CSVDocument {
        let records = try parseRecords(text)
        let rows = records.dropFirst()
        return CSVDocument(
            headers: records.first?.fields ?? [],
            rows: rows.map(\.fields),
            rowLineNumbers: rows.map(\.line)
        )
    }

    private struct Record {
        let line: Int
        let fields: [String]
    }

    private enum FieldState {
        case start
        case unquoted
        case quoted
        case afterClosingQuote
    }

    /// Works on UTF-8 bytes because Swift treats "\r\n" as one `Character`.
    private static func parseRecords(_ text: String) throws -> [Record] {
        let quote = UInt8(ascii: "\""), comma = UInt8(ascii: ",")
        let cr = UInt8(ascii: "\r"), lf = UInt8(ascii: "\n")
        let bytes = Array(text.utf8)

        var records: [Record] = []
        var fields: [String] = []
        var field: [UInt8] = []
        var state = FieldState.start
        var line = 1
        var recordLine = 1
        var quoteLine = 1
        var index = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0

        func endField() {
            fields.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            state = .start
        }
        func endRecord() {
            let isBlankLine = fields.isEmpty && state == .start
            if !isBlankLine {
                endField()
                records.append(Record(line: recordLine, fields: fields))
                fields.removeAll(keepingCapacity: true)
            }
        }

        while index < bytes.count {
            let byte = bytes[index]
            let isNewline = byte == cr || byte == lf
            let isCRLF = byte == cr && index + 1 < bytes.count && bytes[index + 1] == lf

            if state == .quoted {
                if byte == quote {
                    if index + 1 < bytes.count, bytes[index + 1] == quote {
                        field.append(quote)
                        index += 1
                    } else {
                        state = .afterClosingQuote
                    }
                } else {
                    field.append(byte)
                    if isCRLF {
                        field.append(lf)
                        index += 1
                    }
                    if isNewline { line += 1 }
                }
            } else if isNewline {
                endRecord()
                if isCRLF { index += 1 }
                line += 1
                recordLine = line
            } else if byte == comma {
                endField()
            } else if state == .afterClosingQuote {
                throw CSVParseError(line: line, message: "Unexpected text after a closing quote.")
            } else if byte == quote {
                guard state == .start else {
                    throw CSVParseError(line: line, message: "Unexpected quote inside an unquoted field.")
                }
                state = .quoted
                quoteLine = line
            } else {
                field.append(byte)
                state = .unquoted
            }
            index += 1
        }

        if state == .quoted {
            throw CSVParseError(line: quoteLine, message: "Quoted field is never closed.")
        }
        endRecord()
        return records
    }

    // MARK: - Serialize

    /// Writes RFC-4180 CSV with CRLF line endings.
    ///
    /// With `neutralizeFormulas`, text that a spreadsheet could run as a formula gets a leading `'`.
    /// Real numbers such as `-12.50` are left alone.
    public static func serialize(
        headers: [String],
        rows: [[String]],
        neutralizeFormulas: Bool = true
    ) -> String {
        let records = headers.isEmpty ? rows : [headers] + rows
        return records.map { record in
            // A lone empty field is quoted so that it does not read back as a blank line.
            if record == [""] { return "\"\"\r\n" }
            return record.map { value in
                quoted(neutralizeFormulas ? neutralized(value) : value)
            }.joined(separator: ",") + "\r\n"
        }.joined()
    }

    private static func quoted(_ value: String) -> String {
        let needsQuotes = value.utf8.contains { byte in
            byte == UInt8(ascii: ",") || byte == UInt8(ascii: "\"")
                || byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "\n")
        }
        guard needsQuotes else { return value }
        // Works on scalars because a quote plus a combining mark is one `Character`, which a string search skips.
        var escaped = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            if scalar == "\"" { escaped.append(scalar) }
            escaped.append(scalar)
        }
        return "\"" + String(escaped) + "\""
    }

    /// True for text such as `=A1` and also `'=A1`, so that `neutralized` can always be undone exactly.
    /// Looks past leading spaces, control characters, and byte order marks, which spreadsheets may drop.
    private static func startsLikeFormula(_ value: String) -> Bool {
        let body = value.unicodeScalars.drop { $0 == "'" }
        guard let first = body.first else { return false }
        if ["\t", "\r", "\n"].contains(first) { return true }
        let visible = body.first { $0 != "\u{FEFF}" && $0.value > 0x20 && !$0.properties.isWhitespace }
        return visible.map { ["=", "+", "-", "@"].contains($0) } ?? false
    }

    private static func neutralized(_ value: String) -> String {
        guard startsLikeFormula(value), !isNumeric(value) else { return value }
        return "'" + value
    }

    /// Exact inverse of `neutralized`.
    private static func withoutFormulaPrefix(_ value: String) -> String {
        guard value.unicodeScalars.first == "'" else { return value }
        let stripped = String(value.unicodeScalars.dropFirst())
        return startsLikeFormula(stripped) && !isNumeric(stripped) ? stripped : value
    }

    // MARK: - Fuel import

    private static let glovebookExportHeaders = [
        "date", "odometer", "quantity", "total_cost", "is_full", "missed_previous", "notes", "receipt_filename",
    ]

    private struct ColumnAliases {
        let date: [String]
        let odometer: [String]
        let quantity: [String]
        /// Could be a unit price or a total, so `CSVPriceColumnMode` decides.
        var ambiguousPrice: [String] = []
        let full: [String]
        let partial: [String]
        let missed: [String]
        let totalCost = ["total cost", "total price", "cost"]
        let unitPrice = ["price per unit", "price per gallon", "price per liter", "price per litre", "unit price"]
        let notes = ["notes", "note"]
        let receipt = ["receipt filename", "receipt"]
    }

    /// Aliases are in priority order and already in `normalizedHeader` form.
    private static func aliases(for preset: CSVImportPreset) -> ColumnAliases {
        switch preset {
        case .fuelly:
            // `miles`/`km` can be trip distance, so `odometer` wins when both exist.
            // `city_percentage` is a driving-mix percentage and is never read as money.
            ColumnAliases(
                date: ["fuelup date", "date"],
                odometer: ["odometer", "miles", "km"],
                quantity: ["gallons", "liters", "litres", "quantity"],
                ambiguousPrice: ["price"],
                full: [],
                partial: ["partial fuelup", "partial"],
                missed: ["missed fuelup", "missed"]
            )
        case .roadTrip:
            ColumnAliases(
                date: ["date"],
                odometer: ["odometer"],
                quantity: ["fill amount", "gallons", "liters", "litres"],
                full: ["full tank", "is full", "full"],
                partial: ["partial tank", "partial fill", "partial"],
                missed: ["reset", "missed fill", "missed", "missed fuelup"]
            )
        case .generic:
            ColumnAliases(
                date: ["date"],
                odometer: ["odometer"],
                quantity: ["quantity", "gallons", "liters", "litres", "kwh"],
                full: ["is full", "full"],
                partial: ["partial"],
                missed: ["missed previous", "missed"]
            )
        }
    }

    private struct ColumnMap {
        let date: Int
        let odometer: Int
        let quantity: Int
        let totalCost: Int?
        let unitPrice: Int?
        let ambiguousPrice: Int?
        let full: Int?
        let partial: Int?
        let missed: Int?
        let notes: Int?
        let receipt: Int?

        init(header: Record, aliases: ColumnAliases, priceColumnMode: CSVPriceColumnMode) throws {
            let names = header.fields.map(CSVEngine.normalizedHeader)
            func find(_ candidates: [String]) -> Int? {
                candidates.lazy.compactMap { names.firstIndex(of: $0) }.first
            }
            func require(_ candidates: [String], _ label: String) throws -> Int {
                guard let index = find(candidates) else {
                    throw CSVParseError(line: header.line, message: "Missing required column: \(label).")
                }
                return index
            }
            date = try require(aliases.date, "date")
            odometer = try require(aliases.odometer, "odometer")
            quantity = try require(aliases.quantity, "quantity")
            totalCost = find(aliases.totalCost)
            unitPrice = find(aliases.unitPrice)
            ambiguousPrice = find(aliases.ambiguousPrice)
            if totalCost == nil, unitPrice == nil {
                guard ambiguousPrice != nil else {
                    throw CSVParseError(line: header.line, message: "Missing required column: total cost.")
                }
                guard priceColumnMode != .requireExplicit else {
                    throw CSVParseError(
                        line: header.line,
                        message: "Ambiguous 'price' column: specify priceColumnMode (.unitPrice or .totalCost) "
                            + "or include a 'total_cost' column."
                    )
                }
            }
            full = find(aliases.full)
            partial = find(aliases.partial)
            missed = find(aliases.missed)
            notes = find(aliases.notes)
            receipt = find(aliases.receipt)
        }
    }

    /// Imports fuel rows. Throws for broken CSV or a missing required column; a bad row is reported in
    /// `rowErrors` and the rest still import. Rows with no content at all are skipped.
    ///
    /// - Parameters:
    ///   - priceColumnMode: Meaning of a bare `price` column. Explicit total and unit-price columns win over it.
    ///   - stripFormulaPrefix: Whether to remove the `'` that `serialize` adds to formula-like text. By default
    ///     only a file with Glovebook's own export header is treated that way, so other files keep their text.
    ///   - defaultTimeZone: Where dates and times without a UTC offset were written. A date alone becomes noon
    ///     there, so it stays on the same calendar day. In GMT it stays midnight, as in Glovebook's own exports.
    public static func importFuelCSV(
        _ text: String,
        preset: CSVImportPreset,
        priceColumnMode: CSVPriceColumnMode = .requireExplicit,
        stripFormulaPrefix: Bool? = nil,
        defaultTimeZone: TimeZone = .gmt
    ) throws -> CSVImportResult {
        let records = try parseRecords(text)
        guard let header = records.first else {
            throw CSVParseError(line: 1, message: "The file has no header row.")
        }
        let columns = try ColumnMap(header: header, aliases: aliases(for: preset), priceColumnMode: priceColumnMode)
        let shouldStripFormulaPrefix = stripFormulaPrefix
            ?? (preset == .generic && header.fields == glovebookExportHeaders)

        var rows: [CSVFuelRow] = []
        var rowSamples: [CSVDateSample] = []
        var rowErrors: [CSVParseError] = []
        for record in records.dropFirst() where !record.fields.allSatisfy({ trimmed($0).isEmpty }) {
            do {
                let (parsedRow, sample) = try fuelRow(
                    record, columns: columns, columnCount: header.fields.count,
                    priceColumnMode: priceColumnMode, stripsFormulaPrefix: shouldStripFormulaPrefix,
                    timeZone: defaultTimeZone
                )
                rows.append(parsedRow)
                rowSamples.append(sample)
            } catch let error as CSVParseError {
                rowErrors.append(error)
            }
        }
        return CSVImportResult(rows: rows, rowErrors: rowErrors, rowDateSamples: rowSamples)
    }

    private static func fuelRow(
        _ record: Record,
        columns: ColumnMap,
        columnCount: Int,
        priceColumnMode: CSVPriceColumnMode,
        stripsFormulaPrefix: Bool,
        timeZone: TimeZone
    ) throws -> (CSVFuelRow, CSVDateSample) {
        func fail(_ message: String) -> CSVParseError {
            CSVParseError(line: record.line, message: message)
        }
        func cell(_ index: Int?) -> String {
            guard let index, index < record.fields.count else { return "" }
            return record.fields[index]
        }
        func required(_ index: Int, _ label: String) throws -> String {
            let value = trimmed(cell(index))
            guard !value.isEmpty else { throw fail("Missing \(label).") }
            return value
        }
        func flag(_ index: Int?, _ label: String, yes: String, no: String) throws -> Bool? {
            let value = trimmed(cell(index)).lowercased()
            if value.isEmpty { return nil }
            if ["1", "true", "yes", "y", "t", "x", yes].contains(value) { return true }
            if ["0", "false", "no", "n", "f", no].contains(value) { return false }
            throw fail("Invalid \(label) value: \(value).")
        }
        func text(_ index: Int?) -> String {
            stripsFormulaPrefix ? withoutFormulaPrefix(cell(index)) : cell(index)
        }
        func totalCost(_ text: String) throws -> Decimal {
            guard let cost = parseMoney(text, allowsGrouping: true), cost >= 0 else {
                throw fail("Invalid total cost: \(text).")
            }
            return cost
        }
        // Uses the exact decimal quantity text, so no binary rounding reaches the money math.
        func totalCost(unitPriceText: String, quantityText: String) throws -> Decimal {
            // "3,499" could be a decimal comma, so grouping is not accepted for unit prices.
            guard let unitPrice = parseMoney(unitPriceText, allowsGrouping: false), unitPrice >= 0 else {
                throw fail("Invalid unit price: \(unitPriceText).")
            }
            guard let quantity = parseDecimal(quantityText, allowsGrouping: false),
                  let cost = UnitConversions.calculateTotalCost(quantity: quantity, unitPrice: unitPrice) else {
                throw fail("Cannot calculate total cost from \(quantityText) × \(unitPriceText).")
            }
            return cost
        }
        func resolveTotalCost(quantityText: String) throws -> Decimal {
            let total = trimmed(cell(columns.totalCost))
            if !total.isEmpty { return try totalCost(total) }
            let unitPrice = trimmed(cell(columns.unitPrice))
            if !unitPrice.isEmpty { return try totalCost(unitPriceText: unitPrice, quantityText: quantityText) }
            let price = trimmed(cell(columns.ambiguousPrice))
            if !price.isEmpty {
                switch priceColumnMode {
                case .unitPrice: return try totalCost(unitPriceText: price, quantityText: quantityText)
                case .totalCost: return try totalCost(price)
                case .requireExplicit: break
                }
            }
            throw fail("Missing total cost.")
        }

        // Extra cells usually mean an unquoted comma, which would silently cut a note short.
        guard record.fields.dropFirst(columnCount).allSatisfy({ trimmed($0).isEmpty }) else {
            throw fail("Row has \(record.fields.count) fields but the header has \(columnCount).")
        }

        let dateText = try required(columns.date, "date")
        guard let date = parseDate(dateText, in: timeZone) else { throw fail("Invalid date: \(dateText).") }

        let odometerText = try required(columns.odometer, "odometer")
        guard let odometer = parseDouble(odometerText, allowsGrouping: true), odometer >= 0 else {
            throw fail("Invalid odometer: \(odometerText).")
        }

        // "10,123" could be a decimal comma, so grouping is not accepted for quantities.
        let quantityText = try required(columns.quantity, "quantity")
        guard let quantity = parseDouble(quantityText, allowsGrouping: false), quantity > 0 else {
            throw fail("Invalid quantity: \(quantityText).")
        }

        let cost = try resolveTotalCost(quantityText: quantityText)

        let full = try flag(columns.full, "full fill", yes: "full", no: "partial")
        let partial = try flag(columns.partial, "partial fill", yes: "partial", no: "full")
        if let full, let partial, full == partial {
            throw fail("Conflicting full and partial fill values.")
        }
        let missed = try flag(columns.missed, "missed fill", yes: "missed", no: "")

        let receipt = trimmed(text(columns.receipt))
        guard receipt.isEmpty || BackupPackageCodec.isValidReceiptFilename(receipt) else {
            throw fail("Invalid receipt filename: \(receipt).")
        }

        let row = CSVFuelRow(
            date: date,
            odometer: odometer,
            quantity: quantity,
            totalCost: cost,
            isFull: full ?? partial.map { !$0 } ?? true,
            missedPrevious: missed ?? false,
            notes: text(columns.notes),
            receiptFilename: receipt.isEmpty ? nil : receipt
        )
        let sample = CSVDateSample(
            line: record.line,
            rawText: dateText,
            parsedDate: date,
            isAmbiguousSlashDate: isAmbiguousSlashDate(dateText)
        )
        return (row, sample)
    }

    private static func isAmbiguousSlashDate(_ rawText: String) -> Bool {
        guard let match = rawText.wholeMatch(
            of: #/([0-9]{1,2})\/([0-9]{1,2})\/([0-9]{4}|[0-9]{2})(?:[T ].+)?/#
        ), let first = Int(match.1), let second = Int(match.2) else {
            return false
        }
        return (1...12).contains(first) && (1...12).contains(second) && first != second
    }

    // MARK: - Fuel export

    /// Writes rows that `importFuelCSV(_:preset: .generic)` reads back unchanged, given valid receipt names.
    ///
    /// Midnight UTC is written as a date alone, which reads back exactly only in GMT. Set `alwaysIncludesTime`
    /// for a file that may be imported with a local `defaultTimeZone`.
    public static func exportFuelCSV(_ rows: [CSVFuelRow], alwaysIncludesTime: Bool = false) -> String {
        serialize(
            headers: glovebookExportHeaders,
            rows: rows.map { row in
                [
                    formatDate(row.date, alwaysIncludesTime: alwaysIncludesTime),
                    formatDouble(row.odometer),
                    formatDouble(row.quantity),
                    row.totalCost.description,
                    row.isFull ? "true" : "false",
                    row.missedPrevious ? "true" : "false",
                    row.notes,
                    row.receiptFilename ?? "",
                ]
            }
        )
    }

    // MARK: - Text and numbers

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `"Fuelup_Date"` becomes `"fuelup date"`, and `"Odometer (mi)"` becomes `"odometer"`.
    private static func normalizedHeader(_ raw: String) -> String {
        raw.lowercased()
            .replacing(#/\([^)]*\)\s*$/#, with: "")
            .split { $0 == "_" || $0 == "-" || $0.isWhitespace }
            .joined(separator: " ")
    }

    /// Accepts plain ASCII numbers only, so `nan`, `inf`, `0x10`, and `12abc` are all rejected.
    private static func isNumeric(_ value: String) -> Bool {
        value.wholeMatch(of: #/[+\-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+\-]?[0-9]+)?/#) != nil
    }

    /// Removes thousands separators from correctly grouped numbers such as `12,345.6`.
    private static func ungrouped(_ value: String) -> String {
        guard value.wholeMatch(of: #/[+\-]?[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]*)?/#) != nil else { return value }
        return value.replacingOccurrences(of: ",", with: "")
    }

    private static func parseDouble(_ value: String, allowsGrouping: Bool) -> Double? {
        let plain = allowsGrouping ? ungrouped(value) : value
        guard isNumeric(plain), let number = Double(plain), number.isFinite else { return nil }
        return number
    }

    private static func parseDecimal(_ value: String, allowsGrouping: Bool) -> Decimal? {
        let plain = allowsGrouping ? ungrouped(value) : value
        guard isNumeric(plain),
              let number = Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX")),
              number.isFinite
        else { return nil }
        return number
    }

    /// A decimal amount with an optional leading `$`.
    private static func parseMoney(_ value: String, allowsGrouping: Bool) -> Decimal? {
        let amount = value.hasPrefix("$") ? trimmed(String(value.dropFirst())) : value
        return parseDecimal(amount, allowsGrouping: allowsGrouping)
    }

    /// Shortest text that reads back as the same `Double`, without a trailing `.0`.
    private static func formatDouble(_ value: Double) -> String {
        Int64(exactly: value).map(String.init) ?? value.description
    }

    // MARK: - Dates

    private static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }

    /// Reads `yyyy-MM-dd` or `MM/dd/yyyy` (also Fuelly's `M/d/yy`), with an optional ISO-8601 time.
    /// Text without a UTC offset is read in `timeZone`.
    private static func parseDate(_ value: String, in timeZone: TimeZone) -> Date? {
        let year: Int?, month: Int?, day: Int?
        let time: Substring?
        if let match = value.wholeMatch(of: #/([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})(?:[T ](.+))?/#) {
            (year, month, day, time) = (Int(match.1), Int(match.2), Int(match.3), match.4)
        } else if let match = value.wholeMatch(
            of: #/([0-9]{1,2})\/([0-9]{1,2})\/([0-9]{4}|[0-9]{2})(?:[T ](.+))?/#
        ) {
            let written = Int(match.3) ?? 0
            let century = match.3.count == 4 ? 0 : (written < 70 ? 2000 : 1900)
            (year, month, day, time) = (written + century, Int(match.1), Int(match.2), match.4)
        } else {
            return nil
        }
        guard let year, year >= 1900 else { return nil }

        // Noon keeps a date alone on its own day, even if the device later moves a few time zones away.
        let defaultHour = timeZone == .gmt ? 0 : 12
        var components = DateComponents(year: year, month: month, day: day, hour: defaultHour, minute: 0, second: 0)
        var fraction = 0.0
        var offset: Int?
        if let time {
            guard let match = time.wholeMatch(
                of: #/([0-9]{1,2}):([0-9]{2})(?::([0-9]{2})(?:\.([0-9]+))?)?\s*([Zz]|[+\-][0-9]{2}:?[0-9]{2})?/#
            ) else { return nil }
            components.hour = Int(match.1)
            components.minute = Int(match.2)
            components.second = match.3.flatMap { Int($0) } ?? 0
            fraction = match.4.flatMap { Double("0.\($0)") } ?? 0
            if match.5?.lowercased() == "z" {
                offset = 0
            } else if let zone = match.5 {
                let digits = zone.filter(\.isNumber)
                guard let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)),
                      hours <= 14, minutes < 60 else { return nil }
                offset = (zone.hasPrefix("-") ? -1 : 1) * (hours * 3_600 + minutes * 60)
            }
        }

        // `isValidDate` rejects impossible values such as Feb 30 or 25:00 instead of rolling them over.
        // Checked in UTC, because a real local time can fall in the hour that daylight saving skips.
        guard components.isValidDate(in: calendar(in: .gmt)),
              let base = calendar(in: offset == nil ? timeZone : .gmt).date(from: components) else { return nil }
        return Date(
            timeIntervalSinceReferenceDate: base.timeIntervalSinceReferenceDate - Double(offset ?? 0) + fraction
        )
    }

    /// Writes `yyyy-MM-dd` for midnight UTC unless asked not to, otherwise ISO-8601 in UTC with up to nine fraction digits,
    /// which is finer than `Date` can store for present-day values.
    private static func formatDate(_ date: Date, alwaysIncludesTime: Bool) -> String {
        let interval = date.timeIntervalSinceReferenceDate
        guard interval.isFinite else { return "" }
        var wholeSeconds = interval.rounded(.down)
        var nanoseconds = Int(((interval - wholeSeconds) * 1_000_000_000).rounded())
        if nanoseconds == 1_000_000_000 {
            wholeSeconds += 1
            nanoseconds = 0
        }

        let parts = calendar(in: .gmt).dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: Date(timeIntervalSinceReferenceDate: wholeSeconds)
        )
        func padded(_ value: Int?, _ width: Int) -> String {
            let digits = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let day = "\(padded(parts.year, 4))-\(padded(parts.month, 2))-\(padded(parts.day, 2))"
        if !alwaysIncludesTime, parts.hour == 0, parts.minute == 0, parts.second == 0, nanoseconds == 0 { return day }

        let fraction = nanoseconds == 0 ? "" : "." + padded(nanoseconds, 9)
        return "\(day)T\(padded(parts.hour, 2)):\(padded(parts.minute, 2)):\(padded(parts.second, 2))\(fraction)Z"
    }
}

/// Atomic pair of loaded CSV text and its originating filename so re-staging can never mix
/// one file's rows with another file's name after an unreadable or oversized file pick.
public struct LoadedCSVSource: Sendable, Equatable {
    public let text: String
    public let filename: String

    public init(text: String, filename: String) {
        self.text = text
        self.filename = filename
    }

    /// Resolves the next atomic loaded CSV source after a file-pick or re-stage attempt.
    /// - Parameters:
    ///   - previous: Previously loaded source, preserved only when the user cancelled the file picker.
    ///   - cancelled: `true` when the file picker was cancelled without selecting a new file.
    ///   - rawText: Newly read CSV text when file reading succeeded, or `nil` when reading failed (e.g. unreadable or >16 MB).
    ///   - filename: Originating filename associated with `rawText`.
    /// - Returns: Updated `LoadedCSVSource` when both `rawText` and `filename` exist, `previous` on cancel,
    ///   or `nil` whenever a non-cancelled attempt failed before producing `rawText`.
    public static func resolve(
        previous: LoadedCSVSource?,
        cancelled: Bool = false,
        rawText: String?,
        filename: String?
    ) -> LoadedCSVSource? {
        if cancelled { return previous }
        guard let rawText, let filename else { return nil }
        return LoadedCSVSource(text: rawText, filename: filename)
    }
}
