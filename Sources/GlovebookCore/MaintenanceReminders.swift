import Foundation

/// Urgency of a maintenance rule, ordered `ok < soon < due < overdue`.
public enum ReminderStatus: String, Sendable, Equatable, Codable {
    case ok
    case soon
    case due
    case overdue

    private var rank: Int {
        switch self {
        case .ok: 0
        case .soon: 1
        case .due: 2
        case .overdue: 3
        }
    }
}

extension ReminderStatus: Comparable {
    public static func < (lhs: ReminderStatus, rhs: ReminderStatus) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// User-configurable "soon" thresholds. Negative values are treated as `0` when evaluated.
public struct ReminderThresholds: Sendable, Equatable, Codable {
    public let soonDays: Int
    public let soonMiles: Double
    public let soonKilometers: Double

    public init(soonDays: Int = 30, soonMiles: Double = 500, soonKilometers: Double = 800) {
        self.soonDays = soonDays
        self.soonMiles = soonMiles
        self.soonKilometers = soonKilometers
    }

    /// The distance threshold in the vehicle's unit, clamped to a finite value of at least `0`.
    public func soonDistance(usesKilometers: Bool) -> Double {
        let value = usesKilometers ? soonKilometers : soonMiles
        return value.isFinite ? max(0, value) : 0
    }
}

/// One maintenance rule. Distances and odometer readings use the vehicle's own unit (mi or km).
public struct MaintenanceRuleInput: Sendable, Equatable, Codable {
    public let id: UUID
    public let title: String
    public let intervalMonths: Int?
    public let intervalDistance: Double?
    public let lastServiceDate: Date?
    public let lastServiceOdometer: Double?

    public init(
        id: UUID = UUID(),
        title: String,
        intervalMonths: Int? = nil,
        intervalDistance: Double? = nil,
        lastServiceDate: Date? = nil,
        lastServiceOdometer: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.intervalMonths = intervalMonths
        self.intervalDistance = intervalDistance
        self.lastServiceDate = lastServiceDate
        self.lastServiceOdometer = lastServiceOdometer
    }
}

public struct ReminderEvaluation: Sendable, Equatable {
    public let ruleID: UUID
    public let dueInDays: Int?
    public let dueInDistance: Double?
    public let nextDueDate: Date?
    public let nextDueOdometer: Double?
    public let status: ReminderStatus

    public init(
        ruleID: UUID,
        dueInDays: Int?,
        dueInDistance: Double?,
        nextDueDate: Date?,
        nextDueOdometer: Double?,
        status: ReminderStatus
    ) {
        self.ruleID = ruleID
        self.dueInDays = dueInDays
        self.dueInDistance = dueInDistance
        self.nextDueDate = nextDueDate
        self.nextDueOdometer = nextDueOdometer
        self.status = status
    }
}

/// Combines time and distance intervals; whichever is more urgent sets the status.
public enum MaintenanceReminderEvaluator: Sendable {
    /// Longest accepted time interval (100 years). Longer values are treated as invalid input.
    public static let maximumIntervalMonths = 1_200

    /// A part of the rule that is missing or invalid is ignored. With no usable part, status is `.ok`.
    public static func evaluate(
        _ rule: MaintenanceRuleInput,
        currentDate: Date,
        currentOdometer: Double?,
        usesKilometers: Bool,
        thresholds: ReminderThresholds = ReminderThresholds(),
        calendar: Calendar = .current
    ) -> ReminderEvaluation {
        let nextDate = nextDueDate(for: rule, calendar: calendar)
        let dueInDays = nextDate.flatMap { next in
            calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: currentDate),
                to: calendar.startOfDay(for: next)
            ).day
        }

        let nextOdometer = nextDueOdometer(for: rule)
        let dueInDistance = nextOdometer.flatMap { next in
            finite(currentOdometer).flatMap { finite(withoutFloatNoise(next - $0)) }
        }

        let dateStatus = dueInDays.map {
            status(remaining: $0, threshold: max(0, thresholds.soonDays))
        } ?? .ok
        let distanceStatus = dueInDistance.map {
            status(remaining: $0, threshold: thresholds.soonDistance(usesKilometers: usesKilometers))
        } ?? .ok

        return ReminderEvaluation(
            ruleID: rule.id,
            dueInDays: dueInDays,
            dueInDistance: dueInDistance,
            nextDueDate: nextDate,
            nextDueOdometer: nextOdometer,
            status: max(dateStatus, distanceStatus)
        )
    }

    /// Calendar month addition clamps month ends (Jan 31 + 1 month is Feb 28, or Feb 29 in a leap year).
    private static func nextDueDate(for rule: MaintenanceRuleInput, calendar: Calendar) -> Date? {
        guard let months = rule.intervalMonths, (1...maximumIntervalMonths).contains(months),
              let last = rule.lastServiceDate, last.timeIntervalSinceReferenceDate.isFinite
        else { return nil }
        return calendar.date(byAdding: .month, value: months, to: last)
    }

    private static func nextDueOdometer(for rule: MaintenanceRuleInput) -> Double? {
        guard let interval = finite(rule.intervalDistance), interval > 0,
              let last = finite(rule.lastServiceOdometer)
        else { return nil }
        return finite(last + interval)
    }

    private static func status<Value: Comparable & Numeric>(remaining: Value, threshold: Value) -> ReminderStatus {
        if remaining < .zero { return .overdue }
        if remaining == .zero { return .due }
        return remaining <= threshold ? .soon : .ok
    }

    private static func finite(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite ? $0 : nil }
    }

    /// Rounds to a millionth of a unit so binary noise (`0.1 + 0.2 - 0.3`) cannot shift an exact boundary.
    private static func withoutFloatNoise(_ value: Double) -> Double {
        let scaled = value * 1_000_000
        return scaled.isFinite ? scaled.rounded() / 1_000_000 : value
    }
}

/// The one rule for a vehicle's latest odometer reading. The Garage and the resale binder both use it, so they always
/// agree on what is due.
public enum LatestOdometer: Sendable {
    /// Compares fill-ups, charges, services, and the vehicle's own reading by date, odometer, creation time, then ID.
    /// Records of other vehicles are ignored. A vehicle reading without a date counts from its last edit.
    /// - Parameters:
    ///   - limit: Readings after this time do not count.
    ///   - excludingFuelID: An entry to leave out, such as the one being edited.
    public static func reading(
        vehicle: VehicleSnapshot, fuel: [FuelEntrySnapshot], services: [ServiceEntrySnapshot],
        upTo limit: Date = .distantFuture, excludingFuelID: UUID? = nil
    ) -> Double? {
        typealias Reading = (date: Date, odometer: Double, createdAt: Date, id: String)
        var readings: [Reading] = fuel
            .filter { $0.vehicleID == vehicle.recordID && $0.recordID != excludingFuelID }
            .map { ($0.date, $0.odometer, $0.createdAt, $0.recordID.uuidString) }
        for entry in services where entry.vehicleID == vehicle.recordID {
            if let odometer = entry.odometer {
                readings.append((entry.date, odometer, entry.createdAt, entry.recordID.uuidString))
            }
        }
        if let odometer = vehicle.odometerReading {
            let date = vehicle.odometerReadingDate ?? vehicle.updatedAt
            readings.append((date, odometer, vehicle.updatedAt, vehicle.recordID.uuidString))
        }
        return readings.filter { $0.date <= limit }.max { $0 < $1 }?.odometer
    }
}
