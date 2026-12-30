import Foundation
import GlovebookCore

extension VehicleSnapshot {
    var preset: UnitPreset { UnitPreset(rawValue: unitPresetRaw) ?? (isBEV ? .bevMiles : .usMPG) }
    var energyName: String { isBEV ? String(localized: "Charging") : String(localized: "Fuel") }
}

/// Shared contract for quantitative time-series points segmented across contiguous odometer chains.
protocol TrendPoint: Identifiable, Sendable {
    var id: UUID { get }
    var date: Date { get }
    var chainSegmentID: Int { get }
}

struct EfficiencyPoint: TrendPoint, Equatable {
    let id: UUID
    let date: Date
    let value: Double
    /// Set for electric cars only, where some figures are estimates.
    let kind: BEVEfficiencyKind?
    let chainSegmentID: Int

    init(_ segmented: SegmentedEfficiencyPoint) {
        self.id = segmented.id
        self.date = segmented.date
        self.value = segmented.value
        self.kind = segmented.kind
        self.chainSegmentID = segmented.chainSegmentID
    }
}

struct CostPoint: TrendPoint, Equatable {
    let id: UUID
    let date: Date
    let value: Decimal
    let chainSegmentID: Int

    init(_ segmented: SegmentedCostPoint) {
        self.id = segmented.id
        self.date = segmented.date
        self.value = segmented.value
        self.chainSegmentID = segmented.chainSegmentID
    }
}

/// One bar: a category, or a year split into energy and service.
struct SpendRow: Identifiable, Sendable {
    let label: String
    let energy, service: Decimal
    var total: Decimal { energy + service }
    var id: String { label }
}

struct EntryBadge: Sendable { var text: String?; var kind: BEVEfficiencyKind?; var note: String? }

/// Figures for one vehicle. All math and chain segmentation come from `GlovebookCore`; this gathers them for display.
struct VehicleStats: Sendable {
    var points: [EfficiencyPoint] = []
    var costPoints: [CostPoint] = []
    var average: Double?
    var averageKind: BEVEfficiencyKind?
    var validDistance: Double = 0
    var costPerDistance: Decimal?
    var exactCostPerDistance: Decimal?
    var totalSpend: Decimal = 0
    var spendByCategory: [SpendRow] = []
    var spendByYear: [SpendRow] = []
    var badges: [UUID: EntryBadge] = [:]

    init() {}

    init(preset: UnitPreset, fuel: [FuelEntrySnapshot], services: [ServiceEntrySnapshot]) {
        let evaluated = TrendSeriesBuilder.evaluate(preset: preset, fuel: fuel)
        points = evaluated.efficiencyPoints.map(EfficiencyPoint.init)
        costPoints = evaluated.costPoints.map(CostPoint.init)
        average = evaluated.averageEfficiency
        averageKind = evaluated.averageKind
        validDistance = evaluated.validDistance
        costPerDistance = evaluated.costPerDistance
        exactCostPerDistance = evaluated.exactCostPerDistance

        for entry in fuel {
            let eff = evaluated.efficiencyByID[entry.recordID]
            let note: String? = if preset.isBEV {
                evaluated.bevNotesByID[entry.recordID].flatMap(Self.text)
            } else {
                evaluated.fuelNotesByID[entry.recordID].map(Self.text)
            }
            badges[entry.recordID] = EntryBadge(
                text: eff.map { Display.efficiency($0.value, preset) },
                kind: eff?.kind,
                note: note
            )
        }

        let categories = Dictionary(grouping: services, by: \.category).map { category, entries in
            SpendRow(label: category.title, energy: 0, service: entries.map(\.totalCost).reduce(0, +))
        }
        let energyLabel = preset.isBEV ? String(localized: "Charging") : String(localized: "Fuel")
        spendByCategory = (categories + [SpendRow(label: energyLabel, energy: evaluated.energySpend, service: 0)])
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
        case .missedBreak: String(localized: "Calculation restarted")
        case .zeroDistance: String(localized: "No distance yet")
        case .odometerRollback: String(localized: "Odometer went down")
        case .matchedSoCSpan, .openRollingOnly: nil
        }
    }
}

struct RuleStatus: Identifiable, Sendable {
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
