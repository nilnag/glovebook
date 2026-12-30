import CoreGraphics
import Foundation
import GlovebookCore
import GlovebookServices

/// Text and number helpers that every screen shares.
enum Display {
    static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    static func distance(_ value: Double, _ unit: DistanceUnit) -> String { "\(number(value)) \(unit.symbol)" }

    static func efficiency(_ value: Double, _ preset: UnitPreset) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)))) \(preset.efficiencyUnitSymbol)"
    }

    /// Three places, because most cars cost cents per mile and two places would hide the trend.
    static func costPerDistance(_ value: Decimal, currencyCode: String) -> String {
        UnitConversions.roundCurrencyHalfUp(value, scale: 3).formatted(
            .currency(code: currencyCode).precision(.fractionLength(2...3)).locale(Locale(identifier: "en_US"))
        )
    }

    static func accuracy(_ kind: BEVEfficiencyKind) -> String {
        switch kind {
        case .exactMatchedSoC: String(localized: "Exact")
        case .approximateRolling: String(localized: "Approx")
        }
    }

    /// Looks up text that `GlovebookCore` returns in English. Unknown text is shown as it is.
    /// A plain lookup, because CSV messages repeat text from the file, where `%` must not act as a placeholder.
    static func localized(_ text: String) -> String { Bundle.main.localizedString(forKey: text, value: text, table: nil) }

    // MARK: Editable numbers

    /// Every digit of the value, with the local decimal mark and no grouping, so editing never rounds it.
    static func exactField(_ value: Decimal, minimumFractionDigits: Int = 0, locale: Locale = .current) -> String {
        // `Decimal` describes itself in full, with a point and without an exponent.
        let parts = value.description.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let fraction = (parts.count > 1 ? parts[1] : "").padding(
            toLength: max(minimumFractionDigits, parts.count > 1 ? parts[1].count : 0), withPad: "0", startingAt: 0
        )
        return fraction.isEmpty ? parts[0] : parts[0] + (locale.decimalSeparator ?? ".") + fraction
    }

    /// The shortest text that reads back as the same number.
    static func exactField(_ value: Double, locale: Locale = .current) -> String {
        guard let exact = Decimal(string: value.description, locale: Locale(identifier: "en_US_POSIX")) else {
            return value.description
        }
        return exactField(exact, locale: locale)
    }

    /// A rounded amount for a field that the app fills in, such as quantity times price.
    static func roundedField(_ value: Decimal, digits: ClosedRange<Int> = 2...2) -> String {
        exactField(
            UnitConversions.roundCurrencyHalfUp(value, scale: digits.upperBound), minimumFractionDigits: digits.lowerBound
        )
    }

    /// Reads typed text in the user's locale. Grouping marks must be in the right place, so `42,5` typed
    /// in a US locale is an error instead of `425`.
    static func parse(_ text: String, locale: Locale = .current) -> Decimal? {
        let mark = locale.decimalSeparator ?? "."
        let group = locale.groupingSeparator ?? ","
        let parts = text.filter { !$0.isWhitespace }.components(separatedBy: mark)
        guard parts.count <= 2, let whole = parts.first else { return nil }
        let groups = group.allSatisfy(\.isWhitespace) ? [whole] : whole.components(separatedBy: group)
        if groups.count > 1 {
            guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let digits = groups.joined()
        let fraction = parts.count == 2 ? parts[1] : ""
        // `wholeNumberValue` also reads the digits that Arabic and Hindi keypads type.
        let values = (digits + fraction).map(\.wholeNumberValue)
        // `Decimal` holds 38 digits exactly.
        guard !values.isEmpty, values.count <= 38, values.allSatisfy({ $0.map { $0 < 10 } ?? false }) else { return nil }
        let plain = values.compactMap { $0.map(String.init) }.joined()
        return Decimal(string: "\(plain)e-\(fraction.count)", locale: Locale(identifier: "en_US_POSIX"))
    }

    static func parseDouble(_ text: String) -> Double? { parse(text).flatMap { Double($0.description) } }

    // MARK: Messages

    static func error(_ error: any Error, vehicles: [VehicleSnapshot] = []) -> String {
        if let error = error as? CSVParseError { return csvError(error) }
        if case DataTransferError.staleRecord = error {
            return String(localized: "Something in your log changed while this form was open, so nothing was saved. Try again, or reopen the record if you were editing it.")
        }
        guard let error = error as? BackupValidationError else { return error.localizedDescription }
        switch error {
        case .incompatibleVehicleUnits(let id):
            let name = vehicles.first { $0.recordID == id }?.name ?? String(localized: "A vehicle")
            return String(localized: """
                \(name) uses different units in the backup and on this device. Merging would mix them, so nothing \
                changed. Match the units first, or replace your log with the backup.
                """)
        case .checksumMismatch(let path, _, _):
            return String(localized: "The backup is damaged: \(path) does not match its checksum. Nothing changed. Try another copy.")
        case .unsupportedFormatVersion:
            return String(localized: "A newer version of Glovebook made this backup. Update the app, then try again.")
        case .missingFile(let name), .missingReceiptBlob(let name):
            return String(localized: "The backup is incomplete: \(name) is missing. Nothing changed.")
        case .unexpectedFile(let name), .invalidPath(let name):
            return String(localized: "The backup contains a file that does not belong: \(name). Nothing changed.")
        case .countMismatch, .duplicateRecordID, .invalidValue, .decodingFailed:
            return String(localized: "The backup contains records that could not be read. Nothing changed. Try another copy.")
        }
    }

    static func csvError(_ error: CSVParseError) -> String {
        String(localized: "Line \(error.line): \(localized(error.message))")
    }
}

/// A number field in an edit form. It keeps the saved value until the user changes the text, so saving a note
/// cannot change a cost or a reading.
struct NumberField<Value: Sendable>: Sendable {
    var text: String
    private let initialText: String
    private let original: Value?

    private init(original: Value?, text: String) {
        (self.original, self.initialText, self.text) = (original, text, text)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { trimmed.isEmpty }

    /// The saved value if the text is unchanged. Otherwise the typed number, or nil if it cannot be read.
    private func value(parse: (String) -> Value?) -> Value? {
        trimmed == initialText ? original : parse(trimmed)
    }
}

extension NumberField where Value == Double {
    init(_ original: Double?) {
        self.init(original: original, text: original.map { Display.exactField($0) } ?? "")
    }

    var value: Double? { value(parse: Display.parseDouble) }
}

extension NumberField where Value == Decimal {
    /// Shows at least two decimal places. An optional part, such as labor, can leave zero blank.
    init(money original: Decimal?, blankWhenZero: Bool = false) {
        let isBlank = blankWhenZero && original == 0
        self.init(
            original: original,
            text: isBlank ? "" : original.map { Display.exactField($0, minimumFractionDigits: 2) } ?? ""
        )
    }

    var value: Decimal? { value { Display.parse($0) } }
}

extension ServiceCategory {
    var title: String {
        switch self {
        case .oilChange: String(localized: "Oil change")
        case .tires: String(localized: "Tires")
        case .brakes: String(localized: "Brakes")
        case .battery: String(localized: "Battery")
        case .filters: String(localized: "Filters")
        case .inspection: String(localized: "Inspection")
        case .fluids: String(localized: "Fluids")
        case .repair: String(localized: "Repair")
        case .other: String(localized: "Other")
        }
    }
}

enum ReceiptThumbnail {
    /// Decodes a small preview off the main thread. The size and pixel limits live in `ReceiptImageProcessor`.
    @MainActor static func decode(_ data: Data, maxPixels: Int = 900) async throws -> PlatformImage {
        let image = try await Task.detached {
            try ReceiptImageProcessor.decodePreviewImage(data, maxLongEdge: maxPixels)
        }.value
        return platformImage(cgImage: image)
    }
}
