import Foundation

/// One charging session. Electric cars rarely charge to 100%, so there is no "full" flag; matching
/// ending charge levels (state of charge, SoC) mark exact spans instead.
public struct BEVChargeSession: Sendable, Equatable, Codable {
    public let id: UUID
    public let date: Date
    public let odometer: Double
    public let kWhAdded: Double
    public let totalCost: Decimal
    public let startSoCPercent: Double?
    public let endSoCPercent: Double?
    public let missedPrevious: Bool
    public let rollbackApproved: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        date: Date,
        odometer: Double,
        kWhAdded: Double,
        totalCost: Decimal = 0,
        startSoCPercent: Double? = nil,
        endSoCPercent: Double? = nil,
        missedPrevious: Bool = false,
        rollbackApproved: Bool = false,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.date = date
        self.odometer = odometer
        self.kWhAdded = kWhAdded
        self.totalCost = totalCost
        self.startSoCPercent = startSoCPercent
        self.endSoCPercent = endSoCPercent
        self.missedPrevious = missedPrevious
        self.rollbackApproved = rollbackApproved
        self.createdAt = createdAt ?? date
    }

    /// Rejects values that would poison later sorting or math, such as a damaged backup.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        func decodeSoC(_ key: CodingKeys) throws -> Double? {
            let value = try container.decodeIfPresent(Double.self, forKey: key)
            guard Self.isValidSoC(value) else { throw container.invalidValue(key, "must be within 0...100") }
            return value
        }

        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decodeFiniteDate(forKey: .date)
        odometer = try container.decodeFiniteDouble(forKey: .odometer)
        kWhAdded = try container.decodeFiniteDouble(forKey: .kWhAdded)
        totalCost = try container.decodeNonNaNDecimal(forKey: .totalCost)
        startSoCPercent = try decodeSoC(.startSoCPercent)
        endSoCPercent = try decodeSoC(.endSoCPercent)
        missedPrevious = try container.decodeIfPresent(Bool.self, forKey: .missedPrevious) ?? false
        rollbackApproved = try container.decode(Bool.self, forKey: .rollbackApproved)
        createdAt = try container.decodeFiniteDate(forKey: .createdAt)
    }

    /// A missing level is valid; `NaN` and infinity fail the range check.
    fileprivate static func isValidSoC(_ value: Double?) -> Bool {
        value.map { (0.0...100.0).contains($0) } ?? true
    }

    fileprivate var isCalculable: Bool {
        kWhAdded.isFinite && kWhAdded > 0
            && odometer.isFinite && odometer >= 0
            && date.timeIntervalSinceReferenceDate.isFinite
            && UnitConversions.isFiniteNonNegative(totalCost)
            && Self.isValidSoC(startSoCPercent)
            && Self.isValidSoC(endSoCPercent)
    }
}

public enum BEVEfficiencyKind: String, Sendable, Equatable {
    case exactMatchedSoC
    case approximateRolling
}

public enum BEVSessionNote: String, Sendable, Equatable {
    case invalidInput
    case initialBaseline
    case missedBreak
    case zeroDistance
    case odometerRollback
    case matchedSoCSpan
    case openRollingOnly
}

public struct BEVSessionResult: Sendable, Equatable {
    public let sessionID: UUID
    /// Distance behind `efficiency`: since the matched anchor for `.matchedSoCSpan`, otherwise since the
    /// previous session. These can overlap, so use `BEVSummary.totalValidDistance` for totals.
    public let deltaDistance: Double?
    public let efficiency: Double?
    public let efficiencyKind: BEVEfficiencyKind?
    public let note: BEVSessionNote
}

public struct BEVSummary: Sendable, Equatable {
    /// One result per session, in canonical `(date, odometer, createdAt, id)` order.
    public let results: [BEVSessionResult]
    /// Cost and energy of every valid session, including baseline and chain-break sessions.
    public let totalChargingCost: Decimal
    public let totalKWh: Double
    public let totalValidDistance: Double
    /// Measured charging cost ÷ `totalValidDistance`, rounded half-up to 2 places, or `nil` without a
    /// positive measured distance. Excludes initial and post-break baseline stops, `missedPrevious` breaks,
    /// and odometer rollbacks whose prior travel was unmeasured.
    public let costPerDistance: Decimal?
    /// Measured charging cost ÷ `totalValidDistance`, rounded half-up to 4 places so chart `RuleMark`
    /// averages align with 4-decimal plotted span points without whole-cent rounding drift.
    public let exactCostPerDistance: Decimal?
    public let exactMatchedDistance: Double
    public let exactMatchedKWh: Double
    public let exactEfficiency: Double?
    /// Rolling estimate over all valid distance. Leaves out energy added before that distance was driven.
    public let approximateEfficiency: Double?
    /// The best figure available: exact when any matched span exists, `nil` without any valid span.
    public let efficiencyKind: BEVEfficiencyKind?
}

/// Deterministic battery-electric efficiency and cost engine.
public enum BEVCalculator: Sendable {
    /// A session that a later one can match, with the running energy total just after it.
    private struct Anchor {
        let odometer: Double
        let endSoC: Double
        let cumulativeKWh: Double
    }

    /// - Parameters:
    ///   - distanceUnit: Unit of every odometer reading. Results stay in this unit; nothing is converted.
    ///   - consumptionPer100: `true` gives kWh per 100 `distanceUnit`; `false` gives distance per kWh.
    ///   - socMatchTolerancePercent: Largest gap, in percentage points, between matching ending levels.
    public static func calculate(
        sessions: [BEVChargeSession],
        distanceUnit: DistanceUnit = .miles,
        consumptionPer100: Bool = false,
        socMatchTolerancePercent: Double = 2.0
    ) -> BEVSummary {
        let sorted = sessions.sorted {
            CanonicalSortKey(date: $0.date, odometer: $0.odometer, createdAt: $0.createdAt, id: $0.id)
                < CanonicalSortKey(date: $1.date, odometer: $1.odometer, createdAt: $1.createdAt, id: $1.id)
        }

        func efficiency(_ distance: Double, _ kWh: Double) -> Double? {
            FuelCalculator.efficiency(distance: distance, quantity: kWh, consumptionPer100: consumptionPer100)
        }

        var results: [BEVSessionResult] = []
        results.reserveCapacity(sorted.count)

        var chain = OdometerChain()
        var anchors: [Anchor] = []
        var hasTravelledSinceBaseline = false
        var totalCost = Decimal(0)
        var measuredCost = Decimal(0)
        var totalKWh: Double = 0
        var totalDistance: Double = 0
        var rollingKWh: Double = 0
        var exactDistance: Double = 0
        var exactKWh: Double = 0

        /// Matches `anchor` to the earliest anchor at a lower odometer, which gives the longest span, and adds
        /// that span to the exact totals. Matching clears older anchors, so spans never overlap.
        func closeMatchedSpan(at anchor: Anchor) -> (distance: Double, kWh: Double)? {
            guard let start = anchors.first(where: {
                $0.odometer < anchor.odometer
                    && abs($0.endSoC - anchor.endSoC) <= socMatchTolerancePercent + 1e-9
            }) else { return nil }
            let span = (
                distance: anchor.odometer - start.odometer,
                kWh: anchor.cumulativeKWh - start.cumulativeKWh
            )
            exactDistance += span.distance
            exactKWh += span.kWh
            anchors = [anchor]
            return span
        }

        for session in sorted {
            func record(
                _ note: BEVSessionNote,
                distance: Double? = nil,
                efficiency: Double? = nil,
                kind: BEVEfficiencyKind? = nil
            ) {
                results.append(BEVSessionResult(
                    sessionID: session.id,
                    deltaDistance: distance,
                    efficiency: efficiency,
                    efficiencyKind: efficiency == nil ? nil : kind,
                    note: note
                ))
            }

            func recordMatch(_ span: (distance: Double, kWh: Double)) {
                record(
                    .matchedSoCSpan,
                    distance: span.distance,
                    efficiency: efficiency(span.distance, span.kWh),
                    kind: .exactMatchedSoC
                )
            }

            guard session.isCalculable else {
                // Its energy is unknown, so no span across it can be called exact.
                anchors.removeAll()
                record(.invalidInput)
                continue
            }

            totalCost += session.totalCost
            totalKWh += session.kWhAdded
            let anchor = session.endSoCPercent.map {
                Anchor(odometer: session.odometer, endSoC: $0, cumulativeKWh: totalKWh)
            }

            let step = chain.advance(to: session.odometer, rollbackApproved: session.rollbackApproved)
            if step == .rollback {
                hasTravelledSinceBaseline = false
                anchors = session.rollbackApproved ? [anchor].compactMap { $0 } : []
                record(.odometerRollback)
                continue
            }

            if session.missedPrevious {
                // An unlogged charge occurred before this session: clear all prior SoC anchors,
                // break the rolling span, and establish a fresh baseline at this odometer reading.
                chain.breakChain(at: session.odometer, establishBaseline: true)
                hasTravelledSinceBaseline = false
                anchors = [anchor].compactMap { $0 }
                record(.missedBreak)
                continue
            }

            switch step {
            case .rollback:
                break // Handled above.

            case .baseline:
                hasTravelledSinceBaseline = false
                anchors = [anchor].compactMap { $0 }
                record(.initialBaseline)

            case .zeroDistance:
                // Part of the same stop. Its energy and cost count only if this chain has distance to set them against.
                if hasTravelledSinceBaseline {
                    rollingKWh += session.kWhAdded
                    measuredCost += session.totalCost
                }
                // It can also top the battery back up to a matching level and close an earlier span.
                if let span = anchor.flatMap(closeMatchedSpan) {
                    recordMatch(span)
                } else {
                    if let anchor { anchors.append(anchor) }
                    record(.zeroDistance, distance: 0)
                }

            case .travelled(let delta):
                hasTravelledSinceBaseline = true
                totalDistance += delta
                rollingKWh += session.kWhAdded
                measuredCost += session.totalCost

                if let span = anchor.flatMap(closeMatchedSpan) {
                    recordMatch(span)
                } else {
                    if let anchor { anchors.append(anchor) }
                    record(
                        .openRollingOnly,
                        distance: delta,
                        efficiency: efficiency(delta, session.kWhAdded),
                        kind: .approximateRolling
                    )
                }
            }
        }

        let exactEfficiency = efficiency(exactDistance, exactKWh)
        let approximateEfficiency = efficiency(totalDistance, rollingKWh)
        let kind: BEVEfficiencyKind? = if exactEfficiency != nil {
            .exactMatchedSoC
        } else if approximateEfficiency != nil {
            .approximateRolling
        } else {
            nil
        }

        return BEVSummary(
            results: results,
            totalChargingCost: totalCost,
            totalKWh: totalKWh,
            totalValidDistance: totalDistance,
            costPerDistance: UnitConversions.costPerDistance(totalCost: measuredCost, odometerSpan: totalDistance, scale: 2),
            exactCostPerDistance: UnitConversions.costPerDistance(totalCost: measuredCost, odometerSpan: totalDistance, scale: 4),
            exactMatchedDistance: exactDistance,
            exactMatchedKWh: exactKWh,
            exactEfficiency: exactEfficiency,
            approximateEfficiency: approximateEfficiency,
            efficiencyKind: kind
        )
    }
}
