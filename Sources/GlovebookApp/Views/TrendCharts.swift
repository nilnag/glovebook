import Charts
import GlovebookCore
import SwiftUI

// MARK: - Charts

struct TrendCharts: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let vehicle: VehicleSnapshot
    @State private var selectedEfficiencyDate: Date?
    @State private var selectedCostDate: Date?

    /// More labels than this would run into each other. The legend and the callout still name every point.
    private static let maximumPointLabels = 8

    var body: some View {
        let stats = model.stats
        TrendCard("Efficiency (\(vehicle.preset.efficiencyUnitSymbol))") {
            if stats.points.isEmpty {
                Text(vehicle.isBEV ? "Log two charges to see efficiency." : "Log two full fill-ups to see efficiency.")
                    .font(.subheadline).foregroundStyle(GarageTheme.muted)
            } else {
                if let average = stats.average {
                    Text("Dashed line: average \(Display.efficiency(average, vehicle.preset))")
                        .font(.caption).foregroundStyle(GarageTheme.muted)
                }
                efficiencyChart(stats)
            }
        }
        // App Store screenshots come from demo runs and must not show any price.
        if !model.isDemo {
            if !stats.costPoints.isEmpty {
                TrendCard("\(vehicle.energyName) Cost per \(vehicle.preset.distanceUnit.symbol)") {
                    Text("Each point covers the distance since the point before it.").font(.caption).foregroundStyle(GarageTheme.muted)
                    costChart(stats.costPoints)
                }
            }
            spendCard("Spend by Category", stats.spendByCategory)
            spendCard("Spend by Year", stats.spendByYear)
        }
    }

    private func efficiencyChart(_ stats: VehicleStats) -> some View {
        let preset = vehicle.preset
        let selected = Self.nearest(stats.points, to: selectedEfficiencyDate, date: \.date)
        let showsLabels = stats.points.count <= Self.maximumPointLabels
        let kinds = vehicle.isBEV ? [Display.accuracy(.exactMatchedSoC), Display.accuracy(.approximateRolling)] : [""]
        return Chart {
            ForEach(stats.points) { point in
                LineMark(x: .value("Date", point.date), y: .value(preset.efficiencyUnitSymbol, point.value))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .foregroundStyle(GarageTheme.chartEnergy)
                PointMark(x: .value("Date", point.date), y: .value(preset.efficiencyUnitSymbol, point.value))
                    .symbol(by: .value("Accuracy", point.kind.map(Display.accuracy) ?? ""))
                    .symbolSize(60)
                    .foregroundStyle(by: .value("Accuracy", point.kind.map(Display.accuracy) ?? ""))
                    // Low points are labeled underneath, where the line does not cross the text.
                    .annotation(position: point.value < (stats.average ?? 0) ? .bottom : .top, spacing: 2) {
                        if showsLabels, let kind = point.kind {
                            Text(Display.accuracy(kind)).font(.caption2).foregroundStyle(GarageTheme.muted)
                        }
                    }
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(Self.text(for: point, preset))
            }
            if let average = stats.average {
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel("Average")
                    .accessibilityValue(Display.efficiency(average, preset))
            }
            if let selected { callout(selected.date, Self.text(for: selected, preset)) }
        }
        // Shape, not color, tells a measured figure from an estimate.
        .chartSymbolScale(
            domain: kinds,
            range: vehicle.isBEV ? [BasicChartSymbolShape.circle, .diamond.strokeBorder(lineWidth: 2)] : [.circle]
        )
        .chartForegroundStyleScale(domain: kinds, range: kinds.map { _ in GarageTheme.chartEnergy })
        .chartLegend(vehicle.isBEV ? .visible : .hidden)
        .chartXSelection(value: $selectedEfficiencyDate)
        .timeAxes(from: stats.points.first?.date, to: stats.points.last?.date)
        .frame(height: vehicle.isBEV ? 180 : 150)
        .accessibilityLabel("Efficiency over time")
    }

    private func costChart(_ points: [CostPoint]) -> some View {
        let selected = Self.nearest(points, to: selectedCostDate, date: \.date)
        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Date", point.date), y: .value("Cost", Self.plotted(point.value)))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Date", point.date), y: .value("Cost", Self.plotted(point.value)))
                    .symbolSize(60)
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(costText(point))
            }
            .foregroundStyle(GarageTheme.chartEnergy)
            if let selected { callout(selected.date, costText(selected)) }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(Display.costPerDistance(Decimal(amount), currencyCode: model.currencyCode))
                    }
                }
            }
        }
        .chartXSelection(value: $selectedCostDate)
        .timeAxes(from: points.first?.date, to: points.last?.date)
        .frame(height: 150)
        .accessibilityLabel("Cost per distance over time")
    }

    private func costText(_ point: CostPoint) -> String {
        "\(Display.costPerDistance(point.value, currencyCode: model.currencyCode))/\(vehicle.preset.distanceUnit.symbol)"
    }

    private func callout(_ date: Date, _ text: String) -> some ChartContent {
        RuleMark(x: .value("Date", date))
            .foregroundStyle(Color.secondary.opacity(0.5))
            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                Text("\(date.formatted(date: .abbreviated, time: .omitted)): \(text)")
                    .font(.caption.weight(.semibold))
                    .padding(6)
                    .background(GarageTheme.raisedBackground, in: .rect(cornerRadius: 8))
            }
    }

    @ViewBuilder private func spendCard(_ title: LocalizedStringResource, _ rows: [SpendRow]) -> some View {
        if !rows.isEmpty {
            TrendCard(title) {
                if typeSize.isAccessibilitySize {
                    ForEach(rows) { TrendTableRow($0.label, model.money($0.total)) }
                } else {
                    spendChart(rows).accessibilityLabel(Text(title))
                }
            }
        }
    }

    private func spendChart(_ rows: [SpendRow]) -> some View {
        let (energy, service) = (vehicle.energyName, String(localized: "Service"))
        // Leaves room for names on the left and amounts on the right.
        let longest = Self.plotted(rows.map(\.total).max() ?? 1)
        return Chart(rows) { row in
            // An empty bar at zero holds the name, so it stays in place whichever part comes first.
            BarMark(xStart: .value("Spend", 0), xEnd: .value("Spend", 0), y: .value("Name", row.label), height: .fixed(16))
                .annotation(position: .leading) { Text(row.label).font(.caption).foregroundStyle(GarageTheme.muted) }
                .accessibilityHidden(true)
            // The energy part stops slightly short of the service part, so touching colors stay apart.
            BarMark(
                xStart: .value("Spend", 0), xEnd: .value("Spend", Self.plotted(row.energy)),
                y: .value("Name", row.label), height: .fixed(16)
            )
            .cornerRadius(4)
            .foregroundStyle(by: .value("Type", energy))
            .accessibilityLabel("\(row.label), \(energy)")
            .accessibilityValue(model.money(row.energy))
            .accessibilityHidden(row.energy == 0)
            BarMark(
                xStart: .value("Spend", Self.plotted(row.energy) + (row.energy > 0 && row.service > 0 ? longest * 0.01 : 0)),
                xEnd: .value("Spend", Self.plotted(row.total)), y: .value("Name", row.label), height: .fixed(16)
            )
            .cornerRadius(4)
            .foregroundStyle(by: .value("Type", service))
            .annotation(position: .trailing) {
                Text(model.money(row.total)).font(.caption).foregroundStyle(GarageTheme.muted)
            }
            .accessibilityLabel("\(row.label), \(service)")
            .accessibilityValue(model.money(row.service))
            .accessibilityHidden(row.service == 0)
        }
        .chartForegroundStyleScale([energy: GarageTheme.chartEnergy, service: GarageTheme.chartService])
        .chartXScale(domain: -longest * 0.55...longest * 1.4)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: CGFloat(rows.count) * 24 + 32)
    }

    fileprivate static func text(for point: EfficiencyPoint, _ preset: UnitPreset) -> String {
        [Display.efficiency(point.value, preset), point.kind.map(Display.accuracy)].compactMap(\.self).joined(separator: " · ")
    }

    private static func plotted(_ amount: Decimal) -> Double { NSDecimalNumber(decimal: amount).doubleValue }

    private static func nearest<Point>(_ points: [Point], to date: Date?, date key: KeyPath<Point, Date>) -> Point? {
        date.flatMap { date in
            points.min { abs($0[keyPath: key].timeIntervalSince(date)) < abs($1[keyPath: key].timeIntervalSince(date)) }
        }
    }
}

extension View {
    /// Months repeat on a short time span, so short spans show days instead.
    fileprivate func timeAxes(from first: Date?, to last: Date?) -> some View {
        let days = (last ?? .now).timeIntervalSince(first ?? .now) / 86_400
        let format: Date.FormatStyle = days < 120
            ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).year()
        return chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: format)
                }
            }
    }
}

// MARK: - Tables

/// The same figures as the charts, as text that VoiceOver reads row by row.
struct TrendTables: View {
    @Environment(AppViewModel.self) private var model
    let vehicle: VehicleSnapshot

    var body: some View {
        let stats = model.stats
        TrendCard("Efficiency") {
            if stats.points.isEmpty { Text("Not enough entries yet").foregroundStyle(GarageTheme.muted) }
            ForEach(stats.points.reversed()) { point in
                TrendTableRow(
                    point.date.formatted(date: .abbreviated, time: .omitted), TrendCharts.text(for: point, vehicle.preset)
                )
            }
        }
        if !model.isDemo {
            TrendCard("\(vehicle.energyName) Cost per \(vehicle.preset.distanceUnit.symbol)") {
                if stats.costPoints.isEmpty { Text("Not enough entries yet").foregroundStyle(GarageTheme.muted) }
                ForEach(stats.costPoints.reversed()) { point in
                    TrendTableRow(
                        point.date.formatted(date: .abbreviated, time: .omitted),
                        Display.costPerDistance(point.value, currencyCode: model.currencyCode)
                    )
                }
            }
            TrendCard("Spend by Category") {
                ForEach(stats.spendByCategory) { TrendTableRow($0.label, model.money($0.total)) }
                TrendTableRow(String(localized: "Total"), model.money(stats.totalSpend)).bold()
            }
            TrendCard("Spend by Year") {
                ForEach(stats.spendByYear) { row in
                    TrendTableRow(row.label, model.money(row.total)).bold()
                    TrendTableRow(vehicle.energyName, model.money(row.energy))
                    TrendTableRow(String(localized: "Service"), model.money(row.service))
                }
            }
        }
    }
}

private struct TrendCard<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) {
        (self.title, self.content) = (title, content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content
        }
        .garageCard()
    }
}

private struct TrendTableRow: View {
    let label, value: String

    init(_ label: String, _ value: String) { (self.label, self.value) = (label, value) }

    var body: some View {
        AdaptiveRow {
            Text(label)
            Spacer(minLength: 0)
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
