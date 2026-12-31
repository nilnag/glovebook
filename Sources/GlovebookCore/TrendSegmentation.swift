import Foundation

public struct SegmentedEfficiencyPoint: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let value: Double
    /// Set for electric cars only, where some figures are estimates.
    public let kind: BEVEfficiencyKind?
    /// Contiguous measured chain identifier. Increments across missed fills/charges and odometer rollbacks
    /// so charts break connecting lines instead of interpolating across unmeasured travel.
    public let chainSegmentID: Int

    public init(id: UUID, date: Date, value: Double, kind: BEVEfficiencyKind?, chainSegmentID: Int) {
        self.id = id
        self.date = date
        self.value = value
        self.kind = kind
        self.chainSegmentID = chainSegmentID
    }
}

public struct SegmentedCostPoint: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let value: Decimal
    /// Contiguous measured chain identifier matching `SegmentedEfficiencyPoint.chainSegmentID`.
    public let chainSegmentID: Int

    public init(id: UUID, date: Date, value: Decimal, chainSegmentID: Int) {
        self.id = id
        self.date = date
        self.value = value
        self.chainSegmentID = chainSegmentID
    }
}

public struct SegmentedEntryEfficiency: Sendable, Equatable {
    public let value: Double
    public let kind: BEVEfficiencyKind?
}

public struct SegmentedTrendEvaluation: Sendable, Equatable {
    public let efficiencyPoints: [SegmentedEfficiencyPoint]
    public let costPoints: [SegmentedCostPoint]
    public let averageEfficiency: Double?
    public let averageKind: BEVEfficiencyKind?
    public let validDistance: Double
    public let costPerDistance: Decimal?
    public let exactCostPerDistance: Decimal?
    public let energySpend: Decimal
    public let fuelNotesByID: [UUID: FuelSpanNote]
    public let bevNotesByID: [UUID: BEVSessionNote]
    public let efficiencyByID: [UUID: SegmentedEntryEfficiency]
}

/// Deterministic contiguous-chain series builder shared by `VehicleStats` and offline unit tests.
public enum TrendSeriesBuilder: Sendable {
    public static func evaluate(preset: UnitPreset, fuel: [FuelEntrySnapshot]) -> SegmentedTrendEvaluation {
        let byID = Dictionary(fuel.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
        var efficiencyPoints: [SegmentedEfficiencyPoint] = []
        var costs = CostSpans()
        var segmentID = 0
        var hasStartedChain = false
        var fuelNotesByID: [UUID: FuelSpanNote] = [:]
        var bevNotesByID: [UUID: BEVSessionNote] = [:]
        var efficiencyByID: [UUID: SegmentedEntryEfficiency] = [:]

        func advanceSegment() {
            if hasStartedChain {
                segmentID += 1
            }
            hasStartedChain = true
        }

        func breakSegment(baselineOdometer: Double? = nil) {
            advanceSegment()
            costs.restart(segmentID: segmentID, baselineOdometer: baselineOdometer)
        }

        if let system = preset.fuelUnitSystem {
            let entries = fuel.map {
                FuelFillEntry(
                    id: $0.recordID, date: $0.date, odometer: $0.odometer,
                    quantity: preset.quantityInEfficiencyUnit($0.quantity), totalCost: $0.totalCost, isFull: $0.isFull,
                    missedPrevious: $0.missedPrevious, rollbackApproved: $0.rollbackApproved, createdAt: $0.createdAt
                )
            }
            let summary = FuelCalculator.calculate(entries: entries, unitSystem: system)
            let costSummary = FuelCalculator.calculateCostSummary(entries: entries)

            for result in summary.results {
                guard let entry = byID[result.entryID] else { continue }
                if let note = result.note { fuelNotesByID[entry.recordID] = note }
                switch result.note {
                case .initialBaseline:
                    breakSegment(baselineOdometer: entry.odometer)
                case .missedBreak:
                    breakSegment(baselineOdometer: entry.isFull ? entry.odometer : nil)
                case .odometerRollback:
                    breakSegment(baselineOdometer: (entry.rollbackApproved && entry.isFull) ? entry.odometer : nil)
                case .invalidQuantity:
                    advanceSegment()
                case .partialPending:
                    hasStartedChain = true
                    costs.accumulate(entry)
                case .zeroDistance:
                    hasStartedChain = true
                    costs.addToLast(entry)
                case nil:
                    hasStartedChain = true
                    if let eff = result.efficiency {
                        efficiencyByID[entry.recordID] = SegmentedEntryEfficiency(value: eff, kind: nil)
                        efficiencyPoints.append(SegmentedEfficiencyPoint(
                            id: entry.recordID, date: entry.date, value: eff, kind: nil, chainSegmentID: segmentID
                        ))
                    }
                    costs.close(entry, distance: result.deltaDistance ?? 0, segmentID: segmentID)
                }
            }

            return SegmentedTrendEvaluation(
                efficiencyPoints: efficiencyPoints,
                costPoints: costs.points,
                averageEfficiency: summary.weightedAverage,
                averageKind: nil,
                validDistance: summary.totalValidDistance,
                costPerDistance: costSummary.costPerDistance,
                exactCostPerDistance: costSummary.exactCostPerDistance,
                energySpend: costSummary.totalSpend,
                fuelNotesByID: fuelNotesByID,
                bevNotesByID: [:],
                efficiencyByID: efficiencyByID
            )
        } else {
            let sessions = fuel.map {
                BEVChargeSession(
                    id: $0.recordID, date: $0.date, odometer: $0.odometer, kWhAdded: $0.quantity,
                    totalCost: $0.totalCost, startSoCPercent: $0.startSoCPercent, endSoCPercent: $0.endSoCPercent,
                    missedPrevious: $0.missedPrevious, rollbackApproved: $0.rollbackApproved, createdAt: $0.createdAt
                )
            }
            let summary = BEVCalculator.calculate(
                sessions: sessions, distanceUnit: preset.distanceUnit, consumptionPer100: preset.isConsumptionPer100
            )
            var previousOdometer: Double?
            for result in summary.results {
                guard let entry = byID[result.sessionID] else { continue }
                bevNotesByID[entry.recordID] = result.note
                switch result.note {
                case .invalidInput:
                    breakSegment()
                    previousOdometer = nil
                    continue
                case .initialBaseline, .missedBreak, .odometerRollback:
                    breakSegment()
                case .zeroDistance, .matchedSoCSpan, .openRollingOnly:
                    hasStartedChain = true
                    if let eff = result.efficiency {
                        efficiencyByID[entry.recordID] = SegmentedEntryEfficiency(value: eff, kind: result.efficiencyKind)
                        efficiencyPoints.append(SegmentedEfficiencyPoint(
                            id: entry.recordID, date: entry.date, value: eff,
                            kind: result.efficiencyKind, chainSegmentID: segmentID
                        ))
                    }
                    let distance = previousOdometer.map { entry.odometer - $0 } ?? 0
                    if distance > 0 {
                        costs.close(entry, distance: distance, segmentID: segmentID)
                    } else {
                        costs.addToLast(entry)
                    }
                }
                previousOdometer = entry.odometer
            }

            return SegmentedTrendEvaluation(
                efficiencyPoints: efficiencyPoints,
                costPoints: costs.points,
                averageEfficiency: summary.exactEfficiency ?? summary.approximateEfficiency,
                averageKind: summary.efficiencyKind,
                validDistance: summary.totalValidDistance,
                costPerDistance: summary.costPerDistance,
                exactCostPerDistance: summary.exactCostPerDistance,
                energySpend: summary.totalChargingCost,
                fuelNotesByID: [:],
                bevNotesByID: bevNotesByID,
                efficiencyByID: efficiencyByID
            )
        }
    }

    /// Turns each measured stretch into one cost per distance. Partial fills count toward the next full one.
    private struct CostSpans {
        private var pending: Decimal = 0
        private var baselineOdometer: Double?
        private var currentSegmentID: Int = 0
        private var last: (entry: FuelEntrySnapshot, cost: Decimal, distance: Double, segmentID: Int)?
        private(set) var points: [SegmentedCostPoint] = []

        private static func cleanCost(_ cost: Decimal) -> Decimal {
            UnitConversions.isFiniteNonNegative(cost) ? cost : 0
        }

        mutating func restart(segmentID: Int, baselineOdometer: Double? = nil) {
            pending = 0
            self.baselineOdometer = baselineOdometer
            last = nil
            currentSegmentID = segmentID
        }

        mutating func accumulate(_ entry: FuelEntrySnapshot) {
            guard let baseline = baselineOdometer, entry.odometer > baseline || last != nil else { return }
            pending += Self.cleanCost(entry.totalCost)
        }

        mutating func close(_ entry: FuelEntrySnapshot, distance: Double, segmentID: Int) {
            currentSegmentID = segmentID
            baselineOdometer = entry.odometer
            last = (entry, pending + Self.cleanCost(entry.totalCost), distance, segmentID)
            pending = 0
            if let point = lastPoint { points.append(point) }
        }

        /// A second stop at the same reading paid for distance already driven, so it raises the last figure.
        mutating func addToLast(_ entry: FuelEntrySnapshot) {
            guard last != nil else {
                pending = 0
                return
            }
            last?.cost += pending + Self.cleanCost(entry.totalCost)
            pending = 0
            if let point = lastPoint, points.last?.id == point.id {
                points[points.count - 1] = point
            }
        }

        private var lastPoint: SegmentedCostPoint? {
            guard let last,
                  let value = UnitConversions.costPerDistance(totalCost: last.cost, odometerSpan: last.distance, scale: 4)
            else { return nil }
            return SegmentedCostPoint(
                id: last.entry.recordID, date: last.entry.date, value: value, chainSegmentID: last.segmentID
            )
        }
    }
}
