import Foundation

/// Energy source of a vehicle. Plug-in hybrids are out of scope for v1.
public enum VehiclePowertrain: String, Sendable, Codable, CaseIterable, Equatable {
    case gasDiesel
    case bev
}

public enum DistanceUnit: String, Sendable, Codable, CaseIterable, Equatable {
    case miles
    case kilometers

    public var symbol: String {
        switch self {
        case .miles: "mi"
        case .kilometers: "km"
        }
    }

    /// Distance between two readings above which the user is asked to confirm the odometer.
    public var largeJumpThreshold: Double {
        switch self {
        case .miles: 2_000.0
        case .kilometers: 3_200.0
        }
    }
}

public enum EnergyQuantityUnit: String, Sendable, Codable, CaseIterable, Equatable {
    case usGallons
    case liters
    case imperialGallons
    case kilowattHours

    public var symbol: String {
        switch self {
        case .usGallons: "gal"
        case .liters: "L"
        case .imperialGallons: "imp gal"
        case .kilowattHours: "kWh"
        }
    }
}

public enum UnitPreset: String, Sendable, Codable, CaseIterable, Equatable {
    case usMPG
    case metricLPer100km
    case metricKmPerLiter
    case ukImperialMPG
    case bevMiles
    case bevKilometers

    public var displayName: String {
        switch self {
        case .usMPG: "US (MPG)"
        case .metricLPer100km: "Metric (L/100km)"
        case .metricKmPerLiter: "Metric (km/L)"
        case .ukImperialMPG: "UK (Imperial MPG)"
        case .bevMiles: "Electric (mi/kWh)"
        case .bevKilometers: "Electric (kWh/100km)"
        }
    }

    public var efficiencyUnitSymbol: String {
        switch self {
        case .usMPG: "MPG"
        case .metricLPer100km: "L/100km"
        case .metricKmPerLiter: "km/L"
        case .ukImperialMPG: "Imp MPG"
        case .bevMiles: "mi/kWh"
        case .bevKilometers: "kWh/100km"
        }
    }

    public var distanceUnit: DistanceUnit {
        switch self {
        case .usMPG, .ukImperialMPG, .bevMiles: .miles
        case .metricLPer100km, .metricKmPerLiter, .bevKilometers: .kilometers
        }
    }

    /// Unit the user enters fuel or energy quantities in (`UK` buys in liters and displays `Imp MPG`).
    public var quantityUnit: EnergyQuantityUnit {
        switch self {
        case .usMPG: .usGallons
        case .metricLPer100km, .metricKmPerLiter, .ukImperialMPG: .liters
        case .bevMiles, .bevKilometers: .kilowattHours
        }
    }

    /// Converts an entered quantity into the unit expected by `FuelCalculator` / `BEVCalculator`.
    public func quantityInEfficiencyUnit(_ enteredQuantity: Double) -> Double {
        self == .ukImperialMPG ? UnitConversions.litersToImperialGallons(enteredQuantity) : enteredQuantity
    }

    public var isConsumptionPer100: Bool {
        self == .metricLPer100km || self == .bevKilometers
    }

    public var isBEV: Bool {
        fuelUnitSystem == nil
    }

    /// Matching `FuelCalculator` unit system, or `nil` for battery-electric presets.
    public var fuelUnitSystem: FuelUnitSystem? {
        switch self {
        case .usMPG: .usMPG
        case .metricLPer100km: .metricLPer100km
        case .metricKmPerLiter: .metricKmPerLiter
        case .ukImperialMPG: .ukImperialMPG
        case .bevMiles, .bevKilometers: nil
        }
    }
}

/// Single source of truth for exact unit conversions and currency rounding in Glovebook.
public enum UnitConversions: Sendable {
    public static let kilometersPerMile: Double = 1.609344
    public static let litersPerUSGallon: Double = 3.785411784
    public static let litersPerImperialGallon: Double = 4.54609

    public static func milesToKilometers(_ miles: Double) -> Double {
        miles * kilometersPerMile
    }

    public static func kilometersToMiles(_ km: Double) -> Double {
        km / kilometersPerMile
    }

    public static func usGallonsToLiters(_ gallons: Double) -> Double {
        gallons * litersPerUSGallon
    }

    public static func litersToUSGallons(_ liters: Double) -> Double {
        liters / litersPerUSGallon
    }

    public static func imperialGallonsToLiters(_ gallons: Double) -> Double {
        gallons * litersPerImperialGallon
    }

    public static func litersToImperialGallons(_ liters: Double) -> Double {
        liters / litersPerImperialGallon
    }

    // MARK: Efficiency

    public static func usMPGToLitersPer100Km(_ mpg: Double) -> Double? {
        positiveFinite(mpg) { 100.0 * litersPerUSGallon / (kilometersPerMile * $0) }
    }

    public static func litersPer100KmToUSMPG(_ litersPer100Km: Double) -> Double? {
        positiveFinite(litersPer100Km) { 100.0 * litersPerUSGallon / (kilometersPerMile * $0) }
    }

    public static func usMPGToImperialMPG(_ mpg: Double) -> Double? {
        positiveFinite(mpg) { $0 * litersPerImperialGallon / litersPerUSGallon }
    }

    public static func imperialMPGToUSMPG(_ mpg: Double) -> Double? {
        positiveFinite(mpg) { $0 * litersPerUSGallon / litersPerImperialGallon }
    }

    private static func positiveFinite(_ value: Double, _ convert: (Double) -> Double) -> Double? {
        guard value.isFinite, value > 0 else { return nil }
        let result = convert(value)
        return result.isFinite && result > 0 ? result : nil
    }

    // MARK: Currency

    /// Rounds a currency `Decimal` half-up (`NSDecimalRound` `.plain`, scale 2), avoiding `FormatStyle`'s default half-to-even rule.
    public static func roundCurrencyHalfUp(_ value: Decimal, scale: Int = 2) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }

    public static func isFiniteNonNegative(_ value: Decimal) -> Bool {
        !value.isNaN && value >= 0
    }

    /// `quantity × unitPrice` rounded half-up to 2 places; `nil` for `NaN`, negative, or overflowing input.
    public static func calculateTotalCost(quantity: Decimal, unitPrice: Decimal) -> Decimal? {
        guard isFiniteNonNegative(quantity), isFiniteNonNegative(unitPrice) else { return nil }
        return roundedOrNil(quantity * unitPrice)
    }

    /// `totalCost ÷ quantity` rounded half-up to `scale` places (default 2); `nil` when `quantity` is not positive.
    public static func calculateUnitPrice(totalCost: Decimal, quantity: Decimal, scale: Int = 2) -> Decimal? {
        roundedQuotient(totalCost, by: quantity, scale: scale)
    }

    /// `totalCost ÷ distance` rounded half-up to `scale` places (default 2); `nil` when `distance` is not positive.
    public static func calculateCostPerDistance(totalCost: Decimal, distance: Decimal, scale: Int = 2) -> Decimal? {
        roundedQuotient(totalCost, by: distance, scale: scale)
    }

    /// Locale-independent currency text (`$1,234.50`), always rounded half-up to 2 places.
    public static func formatCurrencyHalfUp(_ value: Decimal, currencyCode: String = "USD") -> String {
        guard !value.isNaN else { return "—" }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        // The POSIX currency pattern puts a space after the symbol and omits grouping.
        formatter.positiveFormat = "¤#,##0.00"
        formatter.negativeFormat = "-¤#,##0.00"
        let rounded = roundCurrencyHalfUp(value)
        return formatter.string(from: rounded as NSDecimalNumber) ?? "\(currencyCode) \(rounded)"
    }

    private static func roundedQuotient(_ dividend: Decimal, by divisor: Decimal, scale: Int = 2) -> Decimal? {
        guard isFiniteNonNegative(dividend), !divisor.isNaN, divisor > 0 else { return nil }
        return roundedOrNil(dividend / divisor, scale: scale)
    }

    private static func roundedOrNil(_ value: Decimal, scale: Int = 2) -> Decimal? {
        value.isNaN ? nil : roundCurrencyHalfUp(value, scale: scale)
    }

    /// Cost per distance for a `Double` odometer span. Goes through the shortest decimal text, not
    /// `Decimal(Double)`, and trims to 6 places so binary noise never reaches the currency math.
    static func costPerDistance(totalCost: Decimal, odometerSpan: Double, scale: Int = 2) -> Decimal? {
        guard odometerSpan.isFinite, odometerSpan > 0,
              let distance = Decimal(string: String(odometerSpan)) else { return nil }
        return calculateCostPerDistance(
            totalCost: totalCost,
            distance: roundCurrencyHalfUp(distance, scale: 6),
            scale: scale
        )
    }
}
