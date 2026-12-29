import Foundation

public enum FuelUnitSystem: String, Sendable, CaseIterable, Equatable {
    case usMPG
    case metricLPer100km
    case metricKmPerLiter
    case ukImperialMPG

    public var isConsumptionPer100: Bool {
        self == .metricLPer100km
    }
}

public struct FuelFillEntry: Sendable, Equatable {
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

/// Deterministic gas/diesel efficiency engine handling canonical sorting, partial fills, missed fills,
/// zero-distance stops, odometer rollbacks, and weighted overall averages.
public enum FuelCalculator: Sendable {
    public static func calculate(
        entries: [FuelFillEntry],
        unitSystem: FuelUnitSystem
    ) -> FuelSummary {
        let sorted = entries.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            if lhs.odometer != rhs.odometer { return lhs.odometer < rhs.odometer }
            return lhs.createdAt < rhs.createdAt
        }

        var results: [FuelSpanResult] = []
        results.reserveCapacity(sorted.count)

        var lastFullOdo: Double?
        var previousOdo: Double?
        var partialAccumulator: Double = 0
        var totalValidDistance: Double = 0
        var totalValidQuantity: Double = 0

        for entry in sorted {
            guard entry.quantity > 0, entry.quantity.isFinite, entry.odometer.isFinite else {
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

            let efficiency = unitSystem.isConsumptionPer100
                ? (100.0 * spanQty / delta)
                : (delta / spanQty)
            totalValidDistance += delta
            totalValidQuantity += spanQty
            results.append(FuelSpanResult(entryID: entry.id, efficiency: efficiency, deltaDistance: delta, spanQuantity: spanQty, note: nil))
        }

        let weightedAverage: Double?
        if totalValidDistance > 0 && totalValidQuantity > 0 {
            weightedAverage = unitSystem.isConsumptionPer100
                ? (100.0 * totalValidQuantity / totalValidDistance)
                : (totalValidDistance / totalValidQuantity)
        } else {
            weightedAverage = nil
        }

        return FuelSummary(
            results: results,
            totalValidDistance: totalValidDistance,
            totalValidQuantity: totalValidQuantity,
            weightedAverage: weightedAverage
        )
    }
}
