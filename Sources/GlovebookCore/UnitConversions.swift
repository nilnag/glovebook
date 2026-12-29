import Foundation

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

    /// Rounds a currency `Decimal` half-up (`NSDecimalRound` `.plain`, scale 2), avoiding `FormatStyle`'s default half-to-even rule.
    public static func roundCurrencyHalfUp(_ value: Decimal, scale: Int = 2) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }
}
