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
                    Text("Dashed line: weighted average \(Display.efficiency(average, vehicle.preset))")
                        .font(.caption.monospacedDigit()).foregroundStyle(GarageTheme.muted)
                }
                if vehicle.isBEV {
                    Text("Exact (matched SoC ±2%) assumes no unlogged intervening charging sessions.")
                        .font(.caption).foregroundStyle(GarageTheme.muted)
                }
                efficiencyChart(stats)
            }
        }
        // App Store screenshots come from demo runs and must not show any price.
        if !model.isDemo {
            if !stats.costPoints.isEmpty {
                TrendCard("\(vehicle.energyName) Cost per \(vehicle.preset.distanceUnit.symbol)") {
                    Text("Each point covers the measured distance since the point before it. Line breaks mark missed stops or odometer resets.")
                        .font(.caption).foregroundStyle(GarageTheme.muted)
                    if let averageCost = stats.costPerDistance {
                        Text(
                            "Dashed line: weighted average \(Display.costPerDistance(averageCost, currencyCode: model.currencyCode))/\(vehicle.preset.distanceUnit.symbol)"
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(GarageTheme.muted)
                    }
                    costChart(
                        stats.costPoints,
                        averageCost: stats.costPerDistance,
                        plottedAverageCost: stats.exactCostPerDistance ?? stats.costPerDistance
                    )
                }
            }
            spendCard("Spend by Category", stats.spendByCategory, showsSplit: false)
            spendCard("Spend by Year", stats.spendByYear, showsSplit: true)
        }
    }

    private func efficiencyChart(_ stats: VehicleStats) -> some View {
        let preset = vehicle.preset
        let selected = Self.nearest(stats.points, to: selectedEfficiencyDate, date: \.date)
        let showsLabels = stats.points.count <= Self.maximumPointLabels
        let kinds = vehicle.isBEV ? [Display.accuracy(.exactMatchedSoC), Display.accuracy(.approximateRolling)] : [""]
        return Chart {
            ForEach(stats.points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value(preset.efficiencyUnitSymbol, point.value),
                    series: .value("Chain", point.chainSegmentID)
                )
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(GarageTheme.chartEnergy)

                PointMark(x: .value("Date", point.date), y: .value(preset.efficiencyUnitSymbol, point.value))
                    .symbol(by: .value("Accuracy", point.kind.map(Display.accuracy) ?? ""))
                    .symbolSize(60)
                    .foregroundStyle(by: .value("Accuracy", point.kind.map(Display.accuracy) ?? ""))
                    // Low points are labeled underneath, where the line does not cross the text.
                    .annotation(position: point.value < (stats.average ?? 0) ? .bottom : .top, spacing: 2) {
                        if showsLabels, let kind = point.kind {
                            Text(Display.shortAccuracy(kind)).font(.caption2).foregroundStyle(GarageTheme.muted)
                        }
                    }
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(Self.text(for: point, preset))
            }
            if let average = stats.average {
                RuleMark(y: .value("Weighted average", average))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel("Weighted average")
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
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel()
                    .foregroundStyle(GarageTheme.muted)
            }
        }
        .chartXSelection(value: $selectedEfficiencyDate)
        .timeAxes(from: stats.points.first?.date, to: stats.points.last?.date)
        .frame(height: vehicle.isBEV ? 190 : 160)
        .accessibilityLabel("Efficiency over time")
        .accessibilityChartDescriptor(EfficiencyAudioGraphDescriptor(
            vehicleName: vehicle.name,
            preset: preset,
            points: stats.points,
            average: stats.average
        ))
    }

    private func costChart(_ points: [CostPoint], averageCost: Decimal?, plottedAverageCost: Decimal?) -> some View {
        let selected = Self.nearest(points, to: selectedCostDate, date: \.date)
        let unitSymbol = vehicle.preset.distanceUnit.symbol
        return Chart {
            ForEach(points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Cost", Self.plotted(point.value)),
                    series: .value("Chain", point.chainSegmentID)
                )
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(GarageTheme.chartEnergy)

                PointMark(x: .value("Date", point.date), y: .value("Cost", Self.plotted(point.value)))
                    .symbolSize(60)
                    .foregroundStyle(GarageTheme.chartEnergy)
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(costText(point))
            }
            if let plottedAverageCost {
                let displayAverage = averageCost ?? plottedAverageCost
                RuleMark(y: .value("Weighted average", Self.plotted(plottedAverageCost)))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel("Weighted average")
                    .accessibilityValue("\(Display.costPerDistance(displayAverage, currencyCode: model.currencyCode))/\(unitSymbol)")
            }
            if let selected { callout(selected.date, costText(selected)) }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(Display.costPerDistance(Decimal(amount), currencyCode: model.currencyCode))
                            .monospacedDigit()
                            .foregroundStyle(GarageTheme.muted)
                    }
                }
                .foregroundStyle(GarageTheme.muted)
            }
        }
        .chartXSelection(value: $selectedCostDate)
        .timeAxes(from: points.first?.date, to: points.last?.date)
        .frame(height: 160)
        .accessibilityLabel("Cost per distance over time")
        .accessibilityChartDescriptor(CostAudioGraphDescriptor(
            vehicleName: vehicle.name,
            energyName: vehicle.energyName,
            distanceUnit: vehicle.preset.distanceUnit,
            currencyCode: model.currencyCode,
            points: points,
            averageCost: averageCost
        ))
    }

    private func costText(_ point: CostPoint) -> String {
        "\(Display.costPerDistance(point.value, currencyCode: model.currencyCode))/\(vehicle.preset.distanceUnit.symbol)"
    }

    private func callout(_ date: Date, _ text: String) -> some ChartContent {
        RuleMark(x: .value("Date", date))
            .foregroundStyle(Color.secondary.opacity(0.5))
            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                Text("\(date.formatted(date: .abbreviated, time: .omitted)): \(text)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(6)
                    .background(GarageTheme.raisedBackground, in: .rect(cornerRadius: 8))
            }
    }

    @ViewBuilder private func spendCard(
        _ title: LocalizedStringResource, _ rows: [SpendRow], showsSplit: Bool
    ) -> some View {
        if !rows.isEmpty {
            TrendCard(title) {
                if typeSize.isAccessibilitySize {
                    ForEach(rows) { row in
                        TrendTableRow(row.label, model.money(row.total)).bold(showsSplit)
                        if showsSplit {
                            TrendTableRow(vehicle.energyName, model.money(row.energy))
                            TrendTableRow(String(localized: "Service"), model.money(row.service))
                        }
                    }
                } else {
                    if showsSplit {
                        Text("Tall left bar: \(vehicle.energyName) · Slim right bar: Service")
                            .font(.caption)
                            .foregroundStyle(GarageTheme.muted)
                    }
                    spendChart(rows).accessibilityLabel(Text(title))
                    if showsSplit {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(rows) { row in
                                Text("\(row.label): \(vehicle.energyName) \(model.money(row.energy)) · Service \(model.money(row.service))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(GarageTheme.muted)
                            }
                        }
                    }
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
            // Energy renders at full 16pt height while Service steps down to 10pt after a clear gap,
            // separating the two series by bar silhouette as well as luminance and hue.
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
                xStart: .value(
                    "Spend",
                    Self.plotted(row.energy)
                        + (row.energy > 0 && row.service > 0
                            ? min(longest * 0.02, Self.plotted(row.service) * 0.5)
                            : 0)
                ),
                xEnd: .value("Spend", Self.plotted(row.total)), y: .value("Name", row.label), height: .fixed(10)
            )
            .cornerRadius(3)
            .foregroundStyle(by: .value("Type", service))
            .annotation(position: .trailing) {
                Text(model.money(row.total)).font(.caption.monospacedDigit()).foregroundStyle(GarageTheme.muted)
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

    fileprivate static func plotted(_ amount: Decimal) -> Double { NSDecimalNumber(decimal: amount).doubleValue }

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
                        .foregroundStyle(GarageTheme.muted)
                }
            }
    }
}

// MARK: - VoiceOver Audio Graph Descriptors (AXChartDescriptorRepresentable)

private struct EfficiencyAudioGraphDescriptor: AXChartDescriptorRepresentable {
    let vehicleName: String
    let preset: UnitPreset
    let points: [EfficiencyPoint]
    let average: Double?

    func makeChartDescriptor() -> AXChartDescriptor {
        let timestamps = points.map(\.date.timeIntervalSince1970)
        let minTime = timestamps.min() ?? 0
        let maxTime = max(timestamps.max() ?? 0, minTime + 86_400)

        let values = points.map(\.value)
        let rawMinY = values.min() ?? 0
        let rawMaxY = values.max() ?? 1
        let yRange = rawMinY < rawMaxY ? (rawMinY...rawMaxY) : (max(0, rawMinY - 1)...(rawMaxY + 1))

        let xAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Date"),
            range: minTime...maxTime,
            gridlinePositions: []
        ) { seconds in
            Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .omitted)
        }

        let yAxis = AXNumericDataAxisDescriptor(
            title: preset.efficiencyUnitSymbol,
            range: yRange,
            gridlinePositions: []
        ) { value in
            Display.efficiency(value, preset)
        }

        let groupedSegments = Dictionary(grouping: points, by: \.chainSegmentID)
        let orderedSegmentIDs = groupedSegments.keys.sorted()
        let series: [AXDataSeriesDescriptor] = orderedSegmentIDs.enumerated().map { index, segmentID in
            let segmentPoints = groupedSegments[segmentID] ?? []
            let seriesName = orderedSegmentIDs.count > 1
                ? String(localized: "Measured chain \(index + 1)")
                : preset.efficiencyUnitSymbol
            return AXDataSeriesDescriptor(
                name: seriesName,
                isContinuous: segmentPoints.count > 1,
                dataPoints: segmentPoints.map { point in
                    AXDataPoint(
                        x: point.date.timeIntervalSince1970,
                        y: point.value,
                        label: point.kind.map(Display.accuracy)
                    )
                }
            )
        }

        let avgPart = average.map { String(localized: "Weighted average \(Display.efficiency($0, preset)).") } ?? ""
        let breakPart = orderedSegmentIDs.count > 1
            ? String(localized: "\(orderedSegmentIDs.count) separate measured chains due to missed stops or odometer resets.")
            : ""
        let summary = [
            String(localized: "\(points.count) efficiency spans for \(vehicleName)."),
            avgPart,
            breakPart,
        ].filter { !$0.isEmpty }.joined(separator: " ")

        return AXChartDescriptor(
            title: String(localized: "Efficiency (\(preset.efficiencyUnitSymbol))"),
            summary: summary,
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: series
        )
    }
}

private struct CostAudioGraphDescriptor: AXChartDescriptorRepresentable {
    let vehicleName: String
    let energyName: String
    let distanceUnit: DistanceUnit
    let currencyCode: String
    let points: [CostPoint]
    let averageCost: Decimal?

    func makeChartDescriptor() -> AXChartDescriptor {
        let timestamps = points.map(\.date.timeIntervalSince1970)
        let minTime = timestamps.min() ?? 0
        let maxTime = max(timestamps.max() ?? 0, minTime + 86_400)

        let values = points.map { TrendCharts.plotted($0.value) }
        let rawMinY = values.min() ?? 0
        let rawMaxY = values.max() ?? 1
        let yRange = rawMinY < rawMaxY ? (rawMinY...rawMaxY) : (max(0, rawMinY - 0.05)...(rawMaxY + 0.05))

        let xAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Date"),
            range: minTime...maxTime,
            gridlinePositions: []
        ) { seconds in
            Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .omitted)
        }

        let yAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Cost per \(distanceUnit.symbol)"),
            range: yRange,
            gridlinePositions: []
        ) { value in
            "\(Display.costPerDistance(Decimal(value), currencyCode: currencyCode))/\(distanceUnit.symbol)"
        }

        let groupedSegments = Dictionary(grouping: points, by: \.chainSegmentID)
        let orderedSegmentIDs = groupedSegments.keys.sorted()
        let series: [AXDataSeriesDescriptor] = orderedSegmentIDs.enumerated().map { index, segmentID in
            let segmentPoints = groupedSegments[segmentID] ?? []
            let seriesName = orderedSegmentIDs.count > 1
                ? String(localized: "Measured chain \(index + 1)")
                : String(localized: "\(energyName) cost per \(distanceUnit.symbol)")
            return AXDataSeriesDescriptor(
                name: seriesName,
                isContinuous: segmentPoints.count > 1,
                dataPoints: segmentPoints.map { point in
                    AXDataPoint(
                        x: point.date.timeIntervalSince1970,
                        y: TrendCharts.plotted(point.value)
                    )
                }
            )
        }

        let avgPart = averageCost.map {
            String(localized: "Weighted average \(Display.costPerDistance($0, currencyCode: currencyCode))/\(distanceUnit.symbol).")
        } ?? ""
        let breakPart = orderedSegmentIDs.count > 1
            ? String(localized: "\(orderedSegmentIDs.count) separate measured chains.")
            : ""
        let summary = [
            String(localized: "\(points.count) cost spans for \(vehicleName)."),
            avgPart,
            breakPart,
        ].filter { !$0.isEmpty }.joined(separator: " ")

        return AXChartDescriptor(
            title: String(localized: "\(energyName) Cost per \(distanceUnit.symbol)"),
            summary: summary,
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: series
        )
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
            if vehicle.isBEV {
                Text("Exact (matched SoC ±2%) assumes no unlogged intervening charging sessions.")
                    .font(.caption).foregroundStyle(GarageTheme.muted)
            }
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
