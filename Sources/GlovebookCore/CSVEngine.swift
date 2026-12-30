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

/// One fuel row. Odometer and quantity keep the units of the source file; CSV carries no unit data.
public struct CSVFuelRow: Sendable, Equatable {
    public let date: Date
    public let odometer: Double
    public let quantity: Double
    public let totalCost: Decimal
    public let isFull: Bool
    public let missedPrevious: Bool
    public let notes: String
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

public struct CSVImportResult: Sendable, Equatable {
    public let rows: [CSVFuelRow]
    /// At most one error (the first problem found) for each rejected row.
    public let rowErrors: [CSVParseError]

    public init(rows: [CSVFuelRow], rowErrors: [CSVParseError]) {
        self.rows = rows
        self.rowErrors = rowErrors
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
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// True for text such as `=A1` and also `'=A1`, so that `neutralized` can always be undone exactly.
    private static func startsLikeFormula(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first(where: { $0 != "'" }) else { return false }
        return ["=", "+", "-", "@", "\t", "\r"].contains(first)
    }

    private static func neutralized(_ value: String) -> String {
        guard startsLikeFormula(value), !isNumeric(value) else { return value }
        return "'" + value
    }

    private static func withoutFormulaPrefix(_ value: String) -> String {
        guard value.unicodeScalars.first == "'", startsLikeFormula(value) else { return value }
        return String(value.unicodeScalars.dropFirst())
    }

    // MARK: - Fuel import

    private struct ColumnAliases {
        let date: [String]
        let odometer: [String]
        let quantity: [String]
        let cost: [String]
        let full: [String]
        let partial: [String]
        let missed: [String]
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
                cost: ["total cost", "price"],
                full: [],
                partial: ["partial fuelup", "partial"],
                missed: ["missed fuelup", "missed"]
            )
        case .roadTrip:
            ColumnAliases(
                date: ["date"],
                odometer: ["odometer"],
                quantity: ["fill amount", "gallons", "liters", "litres"],
                cost: ["total cost", "total price", "cost"],
                full: [],
                partial: ["partial", "partial fill"],
                missed: ["missed", "missed fill"]
            )
        case .generic:
            ColumnAliases(
                date: ["date"],
                odometer: ["odometer"],
                quantity: ["quantity", "gallons", "liters", "litres", "kwh"],
                cost: ["total cost", "cost"],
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
        let cost: Int
        let full: Int?
        let partial: Int?
        let missed: Int?
        let notes: Int?
        let receipt: Int?

        init(header: Record, aliases: ColumnAliases) throws {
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
            cost = try require(aliases.cost, "total cost")
            full = find(aliases.full)
            partial = find(aliases.partial)
            missed = find(aliases.missed)
            notes = find(aliases.notes)
            receipt = find(aliases.receipt)
        }
    }

    /// Imports fuel rows. Throws for broken CSV or a missing required column; a bad row is reported in
    /// `rowErrors` and the rest still import. Rows with no content at all are skipped.
    public static func importFuelCSV(_ text: String, preset: CSVImportPreset) throws -> CSVImportResult {
        let records = try parseRecords(text)
        guard let header = records.first else {
            throw CSVParseError(line: 1, message: "The file has no header row.")
        }
        let columns = try ColumnMap(header: header, aliases: aliases(for: preset))

        var rows: [CSVFuelRow] = []
        var rowErrors: [CSVParseError] = []
        for record in records.dropFirst() where !record.fields.allSatisfy({ trimmed($0).isEmpty }) {
            do {
                rows.append(try fuelRow(
                    record, columns: columns, columnCount: header.fields.count, preset: preset
                ))
            } catch let error as CSVParseError {
                rowErrors.append(error)
            }
        }
        return CSVImportResult(rows: rows, rowErrors: rowErrors)
    }

    private static func fuelRow(
        _ record: Record,
        columns: ColumnMap,
        columnCount: Int,
        preset: CSVImportPreset
    ) throws -> CSVFuelRow {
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
            // Only our own exports (read as generic) carry the formula-safety prefix.
            preset == .generic ? withoutFormulaPrefix(cell(index)) : cell(index)
        }

        // Extra cells usually mean an unquoted comma, which would silently cut a note short.
        guard record.fields.dropFirst(columnCount).allSatisfy({ trimmed($0).isEmpty }) else {
            throw fail("Row has \(record.fields.count) fields but the header has \(columnCount).")
        }

        let dateText = try required(columns.date, "date")
        guard let date = parseDate(dateText) else { throw fail("Invalid date: \(dateText).") }

        let odometerText = try required(columns.odometer, "odometer")
        guard let odometer = parseDouble(odometerText, allowsGrouping: true), odometer >= 0 else {
            throw fail("Invalid odometer: \(odometerText).")
        }

        // "10,123" could be a decimal comma, so grouping is not accepted for quantities.
        let quantityText = try required(columns.quantity, "quantity")
        guard let quantity = parseDouble(quantityText, allowsGrouping: false), quantity > 0 else {
            throw fail("Invalid quantity: \(quantityText).")
        }

        let costText = try required(columns.cost, "total cost")
        guard let totalCost = parseCost(costText), totalCost >= 0 else {
            throw fail("Invalid total cost: \(costText).")
        }

        let full = try flag(columns.full, "full fill", yes: "full", no: "partial")
        let partial = try flag(columns.partial, "partial fill", yes: "partial", no: "full")
        let missed = try flag(columns.missed, "missed fill", yes: "missed", no: "")
        let receipt = text(columns.receipt)

        return CSVFuelRow(
            date: date,
            odometer: odometer,
            quantity: quantity,
            totalCost: totalCost,
            isFull: full ?? partial.map { !$0 } ?? true,
            missedPrevious: missed ?? false,
            notes: text(columns.notes),
            receiptFilename: trimmed(receipt).isEmpty ? nil : receipt
        )
    }

    // MARK: - Fuel export

    /// Writes rows that `importFuelCSV(_:preset: .generic)` reads back unchanged.
    public static func exportFuelCSV(_ rows: [CSVFuelRow]) -> String {
        serialize(
            headers: [
                "date", "odometer", "quantity", "total_cost",
                "is_full", "missed_previous", "notes", "receipt_filename",
            ],
            rows: rows.map { row in
                [
                    formatDate(row.date),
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

    private static func parseCost(_ value: String) -> Decimal? {
        let amount = value.hasPrefix("$") ? trimmed(String(value.dropFirst())) : value
        let plain = ungrouped(amount)
        guard isNumeric(plain),
              let cost = Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX")),
              cost.isFinite
        else { return nil }
        return cost
    }

    /// Shortest text that reads back as the same `Double`, without a trailing `.0`.
    private static func formatDouble(_ value: Double) -> String {
        Int64(exactly: value).map(String.init) ?? value.description
    }

    // MARK: - Dates

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = .gmt
        return calendar
    }

    /// Reads `yyyy-MM-dd` or `MM/dd/yyyy` (also Fuelly's `M/d/yy`), with an optional ISO-8601 time.
    /// Text without a UTC offset is read as UTC.
    private static func parseDate(_ value: String) -> Date? {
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

        var components = DateComponents(year: year, month: month, day: day, hour: 0, minute: 0, second: 0)
        var fraction = 0.0
        var offset = 0
        if let time {
            guard let match = time.wholeMatch(
                of: #/([0-9]{1,2}):([0-9]{2})(?::([0-9]{2})(?:\.([0-9]+))?)?\s*([Zz]|[+\-][0-9]{2}:?[0-9]{2})?/#
            ) else { return nil }
            components.hour = Int(match.1)
            components.minute = Int(match.2)
            components.second = match.3.flatMap { Int($0) } ?? 0
            fraction = match.4.flatMap { Double("0.\($0)") } ?? 0
            if let zone = match.5, zone.lowercased() != "z" {
                let digits = zone.filter(\.isNumber)
                guard let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)),
                      hours <= 14, minutes < 60 else { return nil }
                offset = (zone.hasPrefix("-") ? -1 : 1) * (hours * 3_600 + minutes * 60)
            }
        }

        // `isValidDate` rejects impossible values such as Feb 30 or 25:00 instead of rolling them over.
        let calendar = utcCalendar
        guard components.isValidDate(in: calendar), let base = calendar.date(from: components) else { return nil }
        return Date(timeIntervalSinceReferenceDate: base.timeIntervalSinceReferenceDate - Double(offset) + fraction)
    }

    /// Writes `yyyy-MM-dd` for midnight UTC, otherwise ISO-8601 in UTC with up to nine fraction digits,
    /// which is finer than `Date` can store for present-day values.
    private static func formatDate(_ date: Date) -> String {
        let interval = date.timeIntervalSinceReferenceDate
        guard interval.isFinite else { return "" }
        var wholeSeconds = interval.rounded(.down)
        var nanoseconds = Int(((interval - wholeSeconds) * 1_000_000_000).rounded())
        if nanoseconds == 1_000_000_000 {
            wholeSeconds += 1
            nanoseconds = 0
        }

        let parts = utcCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: Date(timeIntervalSinceReferenceDate: wholeSeconds)
        )
        func padded(_ value: Int?, _ width: Int) -> String {
            let digits = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let day = "\(padded(parts.year, 4))-\(padded(parts.month, 2))-\(padded(parts.day, 2))"
        if parts.hour == 0, parts.minute == 0, parts.second == 0, nanoseconds == 0 { return day }

        let fraction = nanoseconds == 0 ? "" : "." + padded(nanoseconds, 9)
        return "\(day)T\(padded(parts.hour, 2)):\(padded(parts.minute, 2)):\(padded(parts.second, 2))\(fraction)Z"
    }
}
