import Foundation
import GlovebookCore

extension VehicleSnapshot {
    var preset: UnitPreset { UnitPreset(rawValue: unitPresetRaw) ?? (isBEV ? .bevMiles : .usMPG) }
    var energyName: String { isBEV ? String(localized: "Charging") : String(localized: "Fuel") }
}

struct EfficiencyPoint: Identifiable {
    let id: UUID
    let date: Date
    let value: Double
    /// Set for electric cars only, where some figures are estimates.
    let kind: BEVEfficiencyKind?
}

struct CostPoint: Identifiable {
    let id: UUID
    let date: Date
    let value: Decimal
}

/// One bar: a category, or a year split into energy and service.
struct SpendRow: Identifiable {
    let label: String
    let energy, service: Decimal
    var total: Decimal { energy + service }
    var id: String { label }
}

struct EntryBadge { var text: String?; var kind: BEVEfficiencyKind?; var note: String? }

/// Figures for one vehicle. All math comes from `GlovebookCore`; this only gathers it for display.
struct VehicleStats {
    var points: [EfficiencyPoint] = []
    var costPoints: [CostPoint] = []
    var average: Double?
    var averageKind: BEVEfficiencyKind?
    var validDistance: Double = 0
    var costPerDistance: Decimal?
    var totalSpend: Decimal = 0
    var spendByCategory: [SpendRow] = []
    var spendByYear: [SpendRow] = []
    var badges: [UUID: EntryBadge] = [:]

    init() {}

    init(preset: UnitPreset, fuel: [FuelEntrySnapshot], services: [ServiceEntrySnapshot]) {
        let byID = Dictionary(fuel.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
        var costs = CostSpans()
        let energySpend: Decimal
        if let system = preset.fuelUnitSystem {
            let entries = fuel.map {
                FuelFillEntry(
                    id: $0.recordID, date: $0.date, odometer: $0.odometer,
                    quantity: preset.quantityInEfficiencyUnit($0.quantity), totalCost: $0.totalCost, isFull: $0.isFull,
                    missedPrevious: $0.missedPrevious, rollbackApproved: $0.rollbackApproved, createdAt: $0.createdAt
                )
            }
            let summary = FuelCalculator.calculate(entries: entries, unitSystem: system)
            let cost = FuelCalculator.calculateCostSummary(entries: entries)
            (average, validDistance) = (summary.weightedAverage, summary.totalValidDistance)
            (costPerDistance, energySpend) = (cost.costPerDistance, cost.totalSpend)
            for result in summary.results {
                guard let entry = byID[result.entryID] else { continue }
                add(entry, result.efficiency, preset, note: result.note.map(Self.text))
                switch result.note {
                case nil: costs.close(entry, distance: result.deltaDistance ?? 0)
                case .partialPending: costs.accumulate(entry)
                case .zeroDistance: costs.addToLast(entry)
                case .invalidQuantity: break
                case .initialBaseline, .missedBreak, .odometerRollback: costs.restart()
                }
            }
        } else {
            let sessions = fuel.map {
                BEVChargeSession(
                    id: $0.recordID, date: $0.date, odometer: $0.odometer, kWhAdded: $0.quantity,
                    totalCost: $0.totalCost, startSoCPercent: $0.startSoCPercent, endSoCPercent: $0.endSoCPercent,
                    rollbackApproved: $0.rollbackApproved, createdAt: $0.createdAt
                )
            }
            let summary = BEVCalculator.calculate(
                sessions: sessions, distanceUnit: preset.distanceUnit, consumptionPer100: preset.isConsumptionPer100
            )
            average = summary.exactEfficiency ?? summary.approximateEfficiency
            (averageKind, validDistance) = (summary.efficiencyKind, summary.totalValidDistance)
            (costPerDistance, energySpend) = (summary.costPerDistance, summary.totalChargingCost)
            // Exact efficiency can span several sessions, so cost is measured from one reading to the next.
            var previous: Double?
            for result in summary.results {
                guard let entry = byID[result.sessionID] else { continue }
                add(entry, result.efficiency, preset, kind: result.efficiencyKind, note: Self.text(result.note))
                switch result.note {
                case .invalidInput: continue
                case .initialBaseline, .odometerRollback: costs.restart()
                case .zeroDistance, .matchedSoCSpan, .openRollingOnly:
                    let distance = previous.map { entry.odometer - $0 } ?? 0
                    if distance > 0 { costs.close(entry, distance: distance) } else { costs.addToLast(entry) }
                }
                previous = entry.odometer
            }
        }
        costPoints = costs.points

        let categories = Dictionary(grouping: services, by: \.category).map { category, entries in
            SpendRow(label: category.title, energy: 0, service: entries.map(\.totalCost).reduce(0, +))
        }
        let energyLabel = preset.isBEV ? String(localized: "Charging") : String(localized: "Fuel")
        spendByCategory = (categories + [SpendRow(label: energyLabel, energy: energySpend, service: 0)])
            .filter { $0.total > 0 }
            .sorted { ($1.total, $0.label) < ($0.total, $1.label) }
        totalSpend = spendByCategory.map(\.total).reduce(0, +)
        spendByYear = Self.years(fuel: fuel, services: services)
    }

    private static func years(fuel: [FuelEntrySnapshot], services: [ServiceEntrySnapshot]) -> [SpendRow] {
        let calendar = Calendar.current
        func year(_ date: Date) -> Date { calendar.dateInterval(of: .year, for: date)?.start ?? date }
        let fuelYears = Dictionary(grouping: fuel) { year($0.date) }
        let serviceYears = Dictionary(grouping: services) { year($0.date) }
        return Set(fuelYears.keys).union(serviceYears.keys).sorted(by: >).map { start in
            SpendRow(
                label: start.formatted(.dateTime.year()),
                energy: (fuelYears[start] ?? []).map(\.totalCost).reduce(0, +),
                service: (serviceYears[start] ?? []).map(\.totalCost).reduce(0, +)
            )
        }
        .filter { $0.total > 0 }
    }

    private mutating func add(
        _ entry: FuelEntrySnapshot, _ value: Double?, _ preset: UnitPreset, kind: BEVEfficiencyKind? = nil, note: String?
    ) {
        badges[entry.recordID] = EntryBadge(text: value.map { Display.efficiency($0, preset) }, kind: kind, note: note)
        if let value { points.append(EfficiencyPoint(id: entry.recordID, date: entry.date, value: value, kind: kind)) }
    }

    /// Turns each measured stretch into one cost per distance. Partial fills count toward the next full one.
    private struct CostSpans {
        private var pending: Decimal = 0
        private var last: (entry: FuelEntrySnapshot, cost: Decimal, distance: Double)?
        private(set) var points: [CostPoint] = []

        mutating func restart() { (pending, last) = (0, nil) }
        mutating func accumulate(_ entry: FuelEntrySnapshot) { pending += entry.totalCost }

        mutating func close(_ entry: FuelEntrySnapshot, distance: Double) {
            last = (entry, pending + entry.totalCost, distance)
            pending = 0
            if let point = lastPoint { points.append(point) }
        }

        /// A second stop at the same reading paid for distance already driven, so it raises the last figure.
        mutating func addToLast(_ entry: FuelEntrySnapshot) {
            last?.cost += pending + entry.totalCost
            pending = 0
            if let point = lastPoint, points.last?.id == point.id { points[points.count - 1] = point }
        }

        private var lastPoint: CostPoint? {
            // Shortest decimal text, so binary noise never reaches the currency math.
            guard let last,
                  let distance = Decimal(string: last.distance.description, locale: Locale(identifier: "en_US_POSIX")),
                  let value = UnitConversions.calculateCostPerDistance(totalCost: last.cost, distance: distance, scale: 4)
            else { return nil }
            return CostPoint(id: last.entry.recordID, date: last.entry.date, value: value)
        }
    }

    private static func text(_ note: FuelSpanNote) -> String {
        switch note {
        case .invalidQuantity: String(localized: "Check this entry")
        case .initialBaseline: String(localized: "Starting point")
        case .partialPending: String(localized: "Counts at next full fill")
        case .missedBreak: String(localized: "Calculation restarted")
        case .zeroDistance: String(localized: "No distance yet")
        case .odometerRollback: String(localized: "Odometer went down")
        }
    }

    private static func text(_ note: BEVSessionNote) -> String? {
        switch note {
        case .invalidInput: String(localized: "Check this entry")
        case .initialBaseline: String(localized: "Starting point")
        case .zeroDistance: String(localized: "No distance yet")
        case .odometerRollback: String(localized: "Odometer went down")
        case .matchedSoCSpan, .openRollingOnly: nil
        }
    }
}

struct RuleStatus: Identifiable {
    let rule: MaintenanceRuleSnapshot
    let evaluation: ReminderEvaluation
    var id: UUID { rule.recordID }

    /// Most urgent first, then by how much of the interval is used up.
    var sortKey: (Int, Double, String) {
        let rank = switch evaluation.status {
        case .overdue: 0
        case .due: 1
        case .soon: 2
        case .ok: 3
        }
        return (rank, -progress, rule.title)
    }

    /// Used share of the interval, from whichever of time and distance is further along.
    var progress: Double {
        var shares: [Double] = []
        if let days = evaluation.dueInDays, let last = rule.lastServiceDate, let next = evaluation.nextDueDate {
            let total = next.timeIntervalSince(last) / 86_400
            if total > 0 { shares.append((total - Double(days)) / total) }
        }
        if let left = evaluation.dueInDistance, let interval = rule.intervalDistance, interval > 0 {
            shares.append((interval - left) / interval)
        }
        return min(1, max(0, shares.max() ?? 0))
    }

    func summary(_ unit: DistanceUnit) -> String {
        let days = evaluation.dueInDays
        let distance = evaluation.dueInDistance
        func dayText(_ count: Int) -> String { String(localized: "\(abs(count)) days") }
        if days == nil && distance == nil { return String(localized: "Add the last service to start tracking") }
        if (days ?? 1) > 0, (distance ?? 1) > 0 {
            let parts = [days.map(dayText), distance.map { Display.distance($0, unit) }].compactMap { $0 }
            return String(localized: "Due in \(parts.joined(separator: " · "))")
        }
        let dayPart = days.map { count in
            count < 0 ? String(localized: "\(dayText(count)) overdue")
                : count == 0 ? String(localized: "Due today") : String(localized: "\(dayText(count)) left")
        }
        let distancePart = distance.map { left in
            let amount = Display.distance(abs(left), unit)
            return left == 0 ? String(localized: "Due at this reading")
                : left < 0 ? String(localized: "\(amount) over") : String(localized: "\(amount) left")
        }
        return [dayPart, distancePart].compactMap { $0 }.joined(separator: " · ")
    }
}
