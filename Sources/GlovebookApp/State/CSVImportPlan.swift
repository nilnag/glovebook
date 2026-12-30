import Foundation
import GlovebookCore

/// Decides which rows of a CSV file are new. It compares every field, so two purchases at one stop both import, but
/// the same row twice does not.
struct CSVImportPlan: Sendable {
    let rows: [CSVFuelRow]
    let duplicateCount: Int
    let rowErrors: [CSVParseError]

    /// A date without a time means that day where the user is, so it is read in the device's time zone.
    init(
        text: String, preset: CSVImportPreset, priceMode: CSVPriceColumnMode, existing: [FuelEntrySnapshot],
        timeZone: TimeZone = .current
    ) throws {
        let parsed = try CSVEngine.importFuelCSV(
            text, preset: preset, priceColumnMode: priceMode, defaultTimeZone: timeZone
        )
        var known = Set(existing.map(Key.init))
        rows = parsed.rows.filter { known.insert(Key($0)).inserted }
        duplicateCount = parsed.rows.count - rows.count
        rowErrors = parsed.rowErrors
    }

    private struct Key: Hashable {
        /// Whole seconds, because some apps drop fractions when they export.
        let second: Double
        let odometer, quantity: Double
        let cost: Decimal
        let isFull, missedPrevious: Bool
        let notes: String
        /// Lowercased, because the store treats `a.jpg` and `A.jpg` as one photo.
        let receipt: String?

        init(_ entry: FuelEntrySnapshot) {
            (second, odometer, quantity) = (Self.second(entry.date), entry.odometer, entry.quantity)
            (cost, isFull, missedPrevious) = (entry.totalCost, entry.isFull, entry.missedPrevious)
            (notes, receipt) = (Self.trimmed(entry.notes), entry.receiptFilename?.lowercased())
        }

        init(_ row: CSVFuelRow) {
            (second, odometer, quantity) = (Self.second(row.date), row.odometer, row.quantity)
            (cost, isFull, missedPrevious) = (row.totalCost, row.isFull, row.missedPrevious)
            (notes, receipt) = (Self.trimmed(row.notes), row.receiptFilename?.lowercased())
        }

        private static func second(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate.rounded() }
        private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}
