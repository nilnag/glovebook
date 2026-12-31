import Foundation

public enum FuelUnitSystem: String, Sendable, Codable, CaseIterable, Equatable {
    case usMPG
    case metricLPer100km
    case metricKmPerLiter
    case ukImperialMPG

    public var isConsumptionPer100: Bool {
        self == .metricLPer100km
    }
}

public struct FuelFillEntry: Sendable, Equatable, Codable {
    public let id: UUID
    public let date: Date
    public let odometer: Double
    public let quantity: Double
    public let totalCost: Decimal
    public let isFull: Bool
    public let missedPrevious: Bool
    public let rollbackApproved: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        date: Date,
        odometer: Double,
        quantity: Double,
        totalCost: Decimal = 0,
        isFull: Bool = true,
        missedPrevious: Bool = false,
        rollbackApproved: Bool = false,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.date = date
        self.odometer = odometer
        self.quantity = quantity
        self.totalCost = totalCost
        self.isFull = isFull
        self.missedPrevious = missedPrevious
        self.rollbackApproved = rollbackApproved
        self.createdAt = createdAt ?? date
    }

    /// Rejects values that would poison later sorting or math, such as a damaged backup.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decodeFiniteDate(forKey: .date)
        odometer = try container.decodeFiniteDouble(forKey: .odometer)
        quantity = try container.decodeFiniteDouble(forKey: .quantity)
        totalCost = try container.decodeNonNaNDecimal(forKey: .totalCost)
        isFull = try container.decode(Bool.self, forKey: .isFull)
        missedPrevious = try container.decode(Bool.self, forKey: .missedPrevious)
        rollbackApproved = try container.decode(Bool.self, forKey: .rollbackApproved)
        createdAt = try container.decodeFiniteDate(forKey: .createdAt)
    }
}

extension KeyedDecodingContainer {
    func decodeFiniteDouble(forKey key: Key) throws -> Double {
        let value = try decode(Double.self, forKey: key)
        guard value.isFinite else { throw invalidValue(key, "must be finite") }
        return value
    }

    func decodeFiniteDate(forKey key: Key) throws -> Date {
        let value = try decode(Date.self, forKey: key)
        guard value.timeIntervalSince1970.isFinite else { throw invalidValue(key, "must be a finite date") }
        return value
    }

    func decodeNonNaNDecimal(forKey key: Key) throws -> Decimal {
        let value = try decode(Decimal.self, forKey: key)
        guard !value.isNaN else { throw invalidValue(key, "must be a number") }
        return value
    }

    func invalidValue(_ key: Key, _ problem: String) -> DecodingError {
        .dataCorruptedError(forKey: key, in: self, debugDescription: "\(key.stringValue) \(problem)")
    }
}

public enum FuelSpanNote: String, Sendable, Equatable {
    case invalidQuantity
    case initialBaseline
    case partialPending
    case missedBreak
    case zeroDistance
    case odometerRollback
}

public struct FuelSpanResult: Sendable, Equatable {
    public let entryID: UUID
    public let efficiency: Double?
    public let deltaDistance: Double?
    public let spanQuantity: Double?
    public let note: FuelSpanNote?
}

public struct FuelSummary: Sendable, Equatable {
    public let results: [FuelSpanResult]
    public let totalValidDistance: Double
    public let totalValidQuantity: Double
    public let weightedAverage: Double?
}

/// Soft warnings the user can confirm and save anyway.
public enum OdometerWarning: Sendable, Equatable {
    case odometerDecreased(previous: Double, current: Double)
    case largeOdometerJump(delta: Double, threshold: Double)
}

public enum EntryValidationResult: Sendable, Equatable {
    case valid
    case softWarning([OdometerWarning])
    case hardError(String)
}

public struct CostSummary: Sendable, Equatable {
    /// Spend over every valid entry, including baseline-only stops.
    public let totalSpend: Decimal
    public let validDistance: Double
    /// Spend across measured spans ÷ `validDistance`, rounded half-up to 2 places, or `nil` without a
    /// positive distance. The numerator is not `totalSpend`: it leaves out baseline-only stops, whose
    /// fuel was bought before any measured distance.
    public let costPerDistance: Decimal?
    /// Spend across measured spans ÷ `validDistance`, rounded half-up to 4 places so chart `RuleMark`
    /// averages align with 4-decimal plotted span points without whole-cent rounding drift.
    public let exactCostPerDistance: Decimal?

    public init(
        totalSpend: Decimal,
        validDistance: Double,
        costPerDistance: Decimal?,
        exactCostPerDistance: Decimal? = nil
    ) {
        self.totalSpend = totalSpend
        self.validDistance = validDistance
        self.costPerDistance = costPerDistance
        self.exactCostPerDistance = exactCostPerDistance ?? costPerDistance
    }
}

/// Walks sorted odometer readings and separates real travel from resets and typos.
struct OdometerChain {
    enum Step: Equatable {
        case baseline
        case rollback
        case zeroDistance
        case travelled(Double)
    }

    private var previous: Double?
    private var baseline: Double?

    /// An unapproved rollback leaves no baseline, so the next reading starts a new one. Otherwise a
    /// typo such as 10,000 → 1,040 → 10,400 would count thousands of phantom miles.
    mutating func advance(to odometer: Double, rollbackApproved: Bool) -> Step {
        defer { previous = odometer }
        if let previous, odometer < previous {
            baseline = rollbackApproved ? odometer : nil
            return .rollback
        }
        guard let start = baseline else {
            baseline = odometer
            return .baseline
        }
        baseline = odometer
        return odometer > start ? .travelled(odometer - start) : .zeroDistance
    }

    mutating func breakChain(at odometer: Double, establishBaseline: Bool) {
        previous = odometer
        baseline = establishBaseline ? odometer : nil
    }
}

/// Canonical `(date, odometer, createdAt, id)` order. The `id` makes full ties independent of input order.
/// Non-finite keys sort last, because comparing against `NaN` would otherwise scramble the valid records
/// around it.
struct CanonicalSortKey: Comparable {
    let date: Double
    let odometer: Double
    let createdAt: Double
    let id: String

    init(date: Date, odometer: Double, createdAt: Date, id: UUID) {
        func finiteOrLast(_ value: Double) -> Double { value.isFinite ? value : .infinity }
        self.date = finiteOrLast(date.timeIntervalSinceReferenceDate)
        self.odometer = finiteOrLast(odometer)
        self.createdAt = finiteOrLast(createdAt.timeIntervalSinceReferenceDate)
        self.id = id.uuidString
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.date, lhs.odometer, lhs.createdAt, lhs.id) < (rhs.date, rhs.odometer, rhs.createdAt, rhs.id)
    }
}

/// Deterministic gas/diesel efficiency engine handling canonical sorting, partial fills, missed fills,
/// zero-distance stops, odometer rollbacks, and weighted overall averages.
public enum FuelCalculator: Sendable {
    public static func calculate(
        entries: [FuelFillEntry],
        unitSystem: FuelUnitSystem
    ) -> FuelSummary {
        let sorted = canonicallySorted(entries)

        var results: [FuelSpanResult] = []
        results.reserveCapacity(sorted.count)

        var lastFullOdo: Double?
        var previousOdo: Double?
        var partialAccumulator: Double = 0
        var totalValidDistance: Double = 0
        var totalValidQuantity: Double = 0

        for entry in sorted {
            guard isCalculable(entry) else {
                results.append(FuelSpanResult(entryID: entry.id, efficiency: nil, deltaDistance: nil, spanQuantity: nil, note: .invalidQuantity))
                continue
            }

            if let prev = previousOdo, entry.odometer < prev {
                // Rollback or cluster replacement always breaks the chain cleanly (never negative efficiency).
                partialAccumulator = 0
                lastFullOdo = (entry.rollbackApproved && entry.isFull) ? entry.odometer : nil
                previousOdo = entry.odometer
                results.append(FuelSpanResult(entryID: entry.id, efficiency: nil, deltaDistance: nil, spanQuantity: nil, note: .odometerRollback))
                continue
            }

            previousOdo = entry.odometer

            if entry.missedPrevious {
                partialAccumulator = 0
                // Only a FULL fill establishes a new baseline after a missed entry.
                lastFullOdo = entry.isFull ? entry.odometer : nil
                results.append(FuelSpanResult(entryID: entry.id, efficiency: nil, deltaDistance: nil, spanQuantity: nil, note: .missedBreak))
                continue
            }

            if !entry.isFull {
                if lastFullOdo != nil {
                    partialAccumulator += entry.quantity
                }
                results.append(FuelSpanResult(entryID: entry.id, efficiency: nil, deltaDistance: nil, spanQuantity: nil, note: .partialPending))
                continue
            }

            guard let baseline = lastFullOdo else {
                lastFullOdo = entry.odometer
                partialAccumulator = 0
                results.append(FuelSpanResult(entryID: entry.id, efficiency: nil, deltaDistance: nil, spanQuantity: nil, note: .initialBaseline))
                continue
            }

            let delta = entry.odometer - baseline
            let spanQty = entry.quantity + partialAccumulator
            partialAccumulator = 0
            lastFullOdo = entry.odometer

            guard delta > 0 else {
                results.append(FuelSpanResult(entryID: entry.id, efficiency: nil, deltaDistance: 0, spanQuantity: spanQty, note: .zeroDistance))
                continue
            }

            let efficiency = Self.efficiency(distance: delta, quantity: spanQty, consumptionPer100: unitSystem.isConsumptionPer100)
            totalValidDistance += delta
            totalValidQuantity += spanQty
            results.append(FuelSpanResult(entryID: entry.id, efficiency: efficiency, deltaDistance: delta, spanQuantity: spanQty, note: nil))
        }

        return FuelSummary(
            results: results,
            totalValidDistance: totalValidDistance,
            totalValidQuantity: totalValidQuantity,
            weightedAverage: efficiency(
                distance: totalValidDistance,
                quantity: totalValidQuantity,
                consumptionPer100: unitSystem.isConsumptionPer100
            )
        )
    }

    /// Checks one entry before saving. `previousOdometer` is the reading just before it, if any.
    public static func validateEntry(
        odometer: Double,
        quantity: Double,
        totalCost: Decimal,
        previousOdometer: Double?,
        distanceUnit: DistanceUnit
    ) -> EntryValidationResult {
        guard odometer.isFinite, odometer >= 0 else {
            return .hardError("Odometer must be zero or more.")
        }
        guard quantity.isFinite, quantity > 0 else {
            return .hardError("Quantity must be more than zero.")
        }
        guard UnitConversions.isFiniteNonNegative(totalCost) else {
            return .hardError("Total cost must be zero or more.")
        }
        guard let previousOdometer, previousOdometer.isFinite else { return .valid }

        if odometer < previousOdometer {
            return .softWarning([.odometerDecreased(previous: previousOdometer, current: odometer)])
        }
        let delta = odometer - previousOdometer
        let threshold = distanceUnit.largeJumpThreshold
        return delta > threshold ? .softWarning([.largeOdometerJump(delta: delta, threshold: threshold)]) : .valid
    }

    /// Total spend over all valid entries, plus `costPerDistance` computed strictly from spend and
    /// distance across closed full-to-full measured spans (holding partial fills pending until the next
    /// full fill and dropping pending partial spend/distance across missed fills or odometer rollbacks).
    public static func calculateCostSummary(entries: [FuelFillEntry]) -> CostSummary {
        let validEntries = canonicallySorted(entries).filter(isCalculable)
        let totalSpend = validEntries
            .map(\.totalCost)
            .filter(UnitConversions.isFiniteNonNegative)
            .reduce(Decimal(0), +)

        var lastFullOdo: Double?
        var previousOdo: Double?
        var validDistance: Double = 0
        var measuredSpend: Decimal = 0
        var pendingDistance: Double = 0
        var pendingSpend: Decimal = 0
        var hasClosedSpanInChain = false

        for entry in validEntries {
            let entryCost = UnitConversions.isFiniteNonNegative(entry.totalCost) ? entry.totalCost : 0

            // Rollback wins over `missedPrevious`, as in `calculate`: an unapproved one never sets a baseline.
            if let prev = previousOdo, entry.odometer < prev {
                pendingDistance = 0
                pendingSpend = 0
                hasClosedSpanInChain = false
                lastFullOdo = (entry.rollbackApproved && entry.isFull) ? entry.odometer : nil
                previousOdo = entry.odometer
                continue
            }

            previousOdo = entry.odometer

            if entry.missedPrevious {
                // Missed fill breaks the cost-per-distance chain and drops any unclosed partial spend/distance.
                pendingDistance = 0
                pendingSpend = 0
                hasClosedSpanInChain = false
                lastFullOdo = entry.isFull ? entry.odometer : nil
                continue
            }

            if !entry.isFull {
                if let baseline = lastFullOdo, entry.odometer > baseline || hasClosedSpanInChain {
                    pendingDistance = entry.odometer - baseline
                    pendingSpend += entryCost
                }
                continue
            }

            guard let baseline = lastFullOdo else {
                lastFullOdo = entry.odometer
                pendingDistance = 0
                pendingSpend = 0
                hasClosedSpanInChain = false
                continue
            }

            let delta = entry.odometer - baseline
            lastFullOdo = entry.odometer

            if delta > 0 {
                pendingDistance = delta
                validDistance += pendingDistance
                measuredSpend += pendingSpend + entryCost
                pendingDistance = 0
                pendingSpend = 0
                hasClosedSpanInChain = true
            } else if hasClosedSpanInChain {
                // Part of the same stop: counts only if this chain already has closed measured distance.
                measuredSpend += pendingSpend + entryCost
                pendingDistance = 0
                pendingSpend = 0
            } else {
                pendingDistance = 0
                pendingSpend = 0
            }
        }

        return CostSummary(
            totalSpend: totalSpend,
            validDistance: validDistance,
            costPerDistance: UnitConversions.costPerDistance(totalCost: measuredSpend, odometerSpan: validDistance, scale: 2),
            exactCostPerDistance: UnitConversions.costPerDistance(totalCost: measuredSpend, odometerSpan: validDistance, scale: 4)
        )
    }

    /// `distance ÷ quantity`, or `100 × quantity ÷ distance`. `nil` instead of zero, negative, `NaN`, or infinity.
    static func efficiency(distance: Double, quantity: Double, consumptionPer100: Bool) -> Double? {
        guard distance > 0, quantity > 0 else { return nil }
        let value = consumptionPer100 ? (100.0 * quantity / distance) : (distance / quantity)
        return value.isFinite && value > 0 ? value : nil
    }

    private static func canonicallySorted(_ entries: [FuelFillEntry]) -> [FuelFillEntry] {
        entries.sorted {
            CanonicalSortKey(date: $0.date, odometer: $0.odometer, createdAt: $0.createdAt, id: $0.id)
                < CanonicalSortKey(date: $1.date, odometer: $1.odometer, createdAt: $1.createdAt, id: $1.id)
        }
    }

    private static func isCalculable(_ entry: FuelFillEntry) -> Bool {
        entry.quantity.isFinite && entry.quantity > 0
            && entry.odometer.isFinite && entry.odometer >= 0
            && entry.date.timeIntervalSinceReferenceDate.isFinite
    }
}
