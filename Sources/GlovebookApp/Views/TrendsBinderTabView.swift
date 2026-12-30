import Charts
import CoreGraphics
import GlovebookCore
import SwiftUI
import UniformTypeIdentifiers

struct TrendsBinderTabView: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsTable = false
    @State private var selectedDate: Date?

    var body: some View {
        NavigationStack {
            Group {
                if let vehicle = model.activeVehicle {
                    ScrollView {
                        VStack(spacing: 14) {
                            summary(vehicle)
                            if showsTable { tables(vehicle) } else { charts(vehicle) }
                            binderCard(vehicle)
                            transferCard(vehicle)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                } else {
                    ContentUnavailableView {
                        Label("No Trends Yet", systemImage: "chart.line.uptrend.xyaxis")
                    } description: {
                        Text("Add a vehicle and log a few entries to see efficiency and spending.")
                    } actions: {
                        Button("Add First Vehicle") { model.activeSheet = .vehicle(nil) }.buttonStyle(FilledButtonStyle())
                    }
                }
            }
            .navigationTitle("Trends & Binder")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: Summary

    private func summary(_ vehicle: VehicleSnapshot) -> some View {
        let stats = model.stats
        let unit = vehicle.preset.distanceUnit
        let kind = switch stats.averageKind {
        case .exactMatchedSoC: " (exact)"
        case .approximateRolling: " (approximate)"
        case nil: ""
        }
        let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow {
                Text(vehicle.name).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(showsTable ? "Show Charts" : "Show as Table") { showsTable.toggle() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                tile("Weighted average\(kind)", stats.average.map { Display.efficiency($0, vehicle.preset) })
                tile("\(vehicle.energyName) cost per \(unit.symbol)", stats.costPerDistance.map(model.money))
                tile("Measured distance", stats.validDistance > 0 ? Display.distance(stats.validDistance, unit) : nil)
                tile("Total spend", model.money(stats.totalSpend))
            }
        }
        .garageCard()
    }

    private func tile(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value ?? "—").font(.title2.bold())
            Text(title).font(.caption).foregroundStyle(GarageTheme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "Not enough entries yet")
    }

    // MARK: Charts

    @ViewBuilder private func charts(_ vehicle: VehicleSnapshot) -> some View {
        let stats = model.stats
        VStack(alignment: .leading, spacing: 8) {
            Text("Efficiency (\(vehicle.preset.efficiencyUnitSymbol))").font(.headline).accessibilityAddTraits(.isHeader)
            if stats.points.isEmpty {
                Text(vehicle.isBEV ? "Log two charges to see efficiency." : "Log two full fill-ups to see efficiency.")
                    .font(.subheadline).foregroundStyle(GarageTheme.muted)
            } else {
                if let average = stats.average {
                    Text("Dashed line: average \(Display.efficiency(average, vehicle.preset))").font(.caption).foregroundStyle(GarageTheme.muted)
                }
                efficiencyChart(stats, vehicle.preset)
            }
        }
        .garageCard()
        if !stats.spend.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Spend by Category").font(.headline).accessibilityAddTraits(.isHeader)
                if typeSize.isAccessibilitySize { spendRows(stats) } else { spendChart(stats, energyName: vehicle.energyName) }
            }
            .garageCard()
        }
    }

    private func efficiencyChart(_ stats: VehicleStats, _ preset: UnitPreset) -> some View {
        let selected = selectedDate.flatMap { date in
            stats.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        // Months repeat on a short time span, so show days there instead.
        let days = (stats.points.last?.date ?? .now).timeIntervalSince(stats.points.first?.date ?? .now) / 86_400
        let dateFormat: Date.FormatStyle = days < 120
            ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).year()
        return Chart {
            ForEach(stats.points) { point in
                LineMark(x: .value("Date", point.date), y: .value(preset.efficiencyUnitSymbol, point.value))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Date", point.date), y: .value(preset.efficiencyUnitSymbol, point.value))
                    .symbolSize(50)
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(Display.efficiency(point.value, preset))
            }
            .foregroundStyle(GarageTheme.chartEnergy)
            if let average = stats.average {
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel("Average")
                    .accessibilityValue(Display.efficiency(average, preset))
            }
            if let selected {
                RuleMark(x: .value("Date", selected.date))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("\(selected.date.formatted(date: .abbreviated, time: .omitted)): \(Display.efficiency(selected.value, preset))")
                            .font(.caption.weight(.semibold))
                            .padding(6)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: .rect(cornerRadius: 8))
                    }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: dateFormat)
            }
        }
        .chartXSelection(value: $selectedDate)
        .frame(height: 150)
        .accessibilityLabel("Efficiency over time")
    }

    private func spendChart(_ stats: VehicleStats, energyName: String) -> some View {
        func plotted(_ amount: Decimal) -> Double { NSDecimalNumber(decimal: amount).doubleValue }
        // Leaves room for category names on the left and amounts on the right.
        let longest = plotted(stats.spend.map(\.amount).max() ?? 1)
        return Chart(stats.spend) { slice in
            BarMark(
                x: .value("Spend", plotted(slice.amount)), y: .value("Category", slice.label), height: .fixed(16)
            )
            .cornerRadius(4)
            .foregroundStyle(by: .value("Type", slice.isEnergy ? energyName : "Service"))
            .annotation(position: .leading) {
                Text(slice.label).font(.caption).foregroundStyle(GarageTheme.muted)
            }
            .annotation(position: .trailing) {
                Text(model.money(slice.amount)).font(.caption).foregroundStyle(GarageTheme.muted)
            }
            .accessibilityLabel(slice.label)
            .accessibilityValue(model.money(slice.amount))
        }
        .chartForegroundStyleScale([energyName: GarageTheme.chartEnergy, "Service": GarageTheme.chartService])
        .chartXScale(domain: -longest * 0.55...longest * 1.4)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: CGFloat(stats.spend.count) * 24 + 32)
        .accessibilityLabel("Spend by category")
    }

    @ViewBuilder private func tables(_ vehicle: VehicleSnapshot) -> some View {
        let stats = model.stats
        VStack(alignment: .leading, spacing: 8) {
            Text("Efficiency").font(.headline).accessibilityAddTraits(.isHeader)
            if stats.points.isEmpty { Text("Not enough entries yet").foregroundStyle(GarageTheme.muted) }
            ForEach(stats.points.reversed()) { point in
                tableRow(point.date.formatted(date: .abbreviated, time: .omitted), Display.efficiency(point.value, vehicle.preset))
            }
        }
        .garageCard()
        VStack(alignment: .leading, spacing: 8) {
            Text("Spend by Category").font(.headline).accessibilityAddTraits(.isHeader)
            spendRows(stats)
            tableRow("Total", model.money(stats.totalSpend)).bold()
        }
        .garageCard()
    }

    private func spendRows(_ stats: VehicleStats) -> some View {
        ForEach(stats.spend) { tableRow($0.label, model.money($0.amount)) }
    }

    private func tableRow(_ label: String, _ value: String) -> some View {
        AdaptiveRow {
            Text(label)
            Spacer(minLength: 0)
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    // MARK: Binder and transfer cards

    private func binderCard(_ vehicle: VehicleSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Resale Service Binder").font(.headline).accessibilityAddTraits(.isHeader)
            Text("A PDF of this car’s service history for a buyer. The VIN and license plate are left out unless you add them.")
                .font(.subheadline).foregroundStyle(GarageTheme.muted)
            Button { model.activeSheet = .binder(vehicle) } label: { Label("Preview Binder", systemImage: "doc.richtext") }
                .buttonStyle(FilledButtonStyle())
        }
        .garageCard()
    }

    private func transferCard(_ vehicle: VehicleSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CSV Import & Export").font(.headline).accessibilityAddTraits(.isHeader)
            Text("CSV files hold fill-ups and charges. Use a backup to keep everything.")
                .font(.subheadline).foregroundStyle(GarageTheme.muted)
            AdaptiveRow {
                Button("Import CSV") { model.activeSheet = .csvImport(vehicle) }
                Button("Export CSV") { model.exportCSV() }.disabled(model.activeFuel.isEmpty)
            }
            Divider()
            Text("Backup & Restore").font(.headline).accessibilityAddTraits(.isHeader)
            Text("A .glovebookbackup file holds every vehicle, entry, reminder, and receipt.")
                .font(.subheadline).foregroundStyle(GarageTheme.muted)
            AdaptiveRow {
                Button("Save Backup") { Task { await model.exportBackup() } }
                Button("Restore Backup") { model.isPickingBackup = true }
            }
            .disabled(model.isBusy)
        }
        .buttonStyle(FilledButtonStyle())
        .garageCard()
    }
}

// MARK: - Binder preview

struct BinderPreviewSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot

    /// Keeps the PDF with the choices it was made from, so a PDF that still shows a VIN can never be
    /// exported after the user turns the VIN off.
    private struct Rendered { let toggles: BinderToggles; let data: Data; let pageCount: Int }

    @State private var toggles = BinderToggles()
    @State private var rendered: Rendered?
    @State private var problem: String?
    @State private var isExporting = false
    @State private var showsLargePages = false

    private var current: Rendered? { rendered?.toggles == toggles ? rendered : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Include VIN", isOn: $toggles.vin).frame(minHeight: 44)
                        Toggle("Include License Plate", isOn: $toggles.licensePlate).frame(minHeight: 44)
                        Text("Omitted by default when sharing with buyers.").font(.footnote).foregroundStyle(GarageTheme.muted)
                        Toggle("Include receipt photos", isOn: $toggles.receipts).frame(minHeight: 44)
                    }
                    .garageCard()
                    pages
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Resale Service Binder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button { isExporting = true } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }
                    .buttonStyle(FilledButtonStyle())
                    .disabled(current == nil)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
        .task(id: toggles) { await render() }
        .fileExporter(
            isPresented: $isExporting, document: current.map { PDFExportDocument(pdfData: $0.data) },
            contentType: .pdf, defaultFilename: "\(vehicle.name) Service Binder"
        ) { result in
            if case .success = result { model.binderExported() }
            model.finishExport(result, message: "Binder saved")
        }
    }

    @ViewBuilder private var pages: some View {
        if let current {
            HStack {
                Text(current.pageCount == 1 ? "1 page" : "\(current.pageCount) pages").font(.subheadline.weight(.semibold))
                Spacer()
                Button(showsLargePages ? "Smaller Pages" : "Larger Pages") { showsLargePages.toggle() }.frame(minHeight: 44)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: showsLargePages ? 1 : 2), spacing: 12) {
                ForEach(1...max(1, current.pageCount), id: \.self) { page in
                    PDFPageImage(data: current.data, page: page, pageCount: current.pageCount)
                }
            }
        } else if let problem {
            ProblemRow(text: problem)
            Button("Try Again") { Task { await render() } }.buttonStyle(FilledButtonStyle())
        } else {
            ProgressView("Making your binder…").frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func render() async {
        let requested = toggles
        problem = nil
        do {
            let data = try await model.renderBinder(vehicle.recordID, toggles: requested)
            let pageCount = await Task.detached { PDFPageImage.document(data)?.numberOfPages ?? 0 }.value
            guard !Task.isCancelled, requested == toggles else { return }
            guard pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
            rendered = Rendered(toggles: requested, data: data, pageCount: pageCount)
        } catch {
            guard !Task.isCancelled else { return }
            problem = "The binder could not be made. \(Display.error(error))"
        }
    }
}

/// Draws one PDF page with CoreGraphics when it scrolls into view.
private struct PDFPageImage: View {
    let data: Data
    let page: Int
    let pageCount: Int
    @State private var image: UIImage?

    private struct Request: Equatable { let data: Data; let page: Int }

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else {
                Color.white.aspectRatio(8.5 / 11, contentMode: .fit)
            }
        }
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(uiColor: .separator)) }
        .accessibilityElement()
        .accessibilityLabel("Page \(page) of \(pageCount)")
        .accessibilityAddTraits(.isImage)
        .task(id: Request(data: data, page: page)) {
            let (data, page) = (data, page)
            let drawn = await Task.detached { Self.draw(data, page: page) }.value
            if !Task.isCancelled { image = drawn }
        }
    }

    nonisolated static func document(_ data: Data) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }
    }

    private nonisolated static func draw(_ data: Data, page: Int, width: CGFloat = 1_100) -> UIImage? {
        guard let page = document(data)?.page(at: page) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = width / box.width
        let size = CGSize(width: width, height: (box.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage().map { UIImage(cgImage: $0) }
    }
}

// MARK: - CSV import

struct CSVImportSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot

    @State private var preset: CSVImportPreset = .generic
    @State private var priceMode: CSVPriceColumnMode = .requireExplicit
    @State private var isPicking = false
    @State private var isImporting = false
    @State private var summary: CSVImportSummary?

    var body: some View {
        let units = vehicle.preset
        NavigationStack {
            Form {
                Section {
                    Picker("File format", selection: $preset) {
                        Text("Generic").tag(CSVImportPreset.generic)
                        Text("Fuelly").tag(CSVImportPreset.fuelly)
                        Text("Road Trip").tag(CSVImportPreset.roadTrip)
                    }
                    Picker("“Price” column means", selection: $priceMode) {
                        Text("Price per unit").tag(CSVPriceColumnMode.unitPrice)
                        Text("Total cost").tag(CSVPriceColumnMode.totalCost)
                        Text("Do not guess").tag(CSVPriceColumnMode.requireExplicit)
                    }
                } footer: {
                    Text("The price choice only matters when a column is named just “price”.")
                }
                Section {
                    Button("Choose CSV File") { isPicking = true }.buttonStyle(FilledButtonStyle()).disabled(isImporting)
                } footer: {
                    Text(
                        "Rows are added to \(vehicle.name). Numbers are read as \(units.distanceUnit.symbol) and "
                            + "\(units.quantityUnit.symbol), and are not converted."
                    )
                }
                if isImporting { ProgressView("Importing…") }
                if let summary { results(summary) }
            }
            .navigationTitle("Import CSV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: preset) { priceMode = preset == .fuelly ? .unitPrice : .requireExplicit }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            isImporting = true
            Task {
                summary = await model.importCSV(from: result, into: vehicle, preset: preset, priceMode: priceMode)
                isImporting = false
            }
        }
    }

    @ViewBuilder private func results(_ summary: CSVImportSummary) -> some View {
        Section("Result") {
            if let failure = summary.failure { ProblemRow(text: "Nothing was imported. \(failure)") } else {
                LabeledContent("Imported", value: "\(summary.importedCount)")
                if summary.duplicateCount > 0 { LabeledContent("Already in your log", value: "\(summary.duplicateCount)") }
                if !summary.rowErrors.isEmpty { LabeledContent("Skipped with errors", value: "\(summary.rowErrors.count)") }
            }
        }
        if !summary.rowErrors.isEmpty {
            Section("Rows to Fix") {
                ForEach(Array(summary.rowErrors.enumerated()), id: \.offset) { _, error in
                    Text("Line \(error.line): \(error.message)").font(.subheadline)
                }
            }
        }
    }
}
