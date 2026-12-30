import GlovebookCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct GlovebookApp: App {
    @State private var model = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(GarageTheme.navy)
                .task { await model.bootstrap() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.refreshAfterActivation() } }
                }
        }
    }
}

// MARK: - Theme

/// Adaptive "Garage" palette. Text colors adapt to Dark Mode; `*Button` fills stay dark so white text
/// keeps at least 4.5:1 contrast in both modes.
enum GarageTheme {
    static let navy = adaptive(light: 0x1b3448, dark: 0x78a9cc)
    static let brass = adaptive(light: 0x8a5314, dark: 0xe3a857)
    static let pine = adaptive(light: 0x205a42, dark: 0x7ac4a1)
    static let rust = adaptive(light: 0x9a3412, dark: 0xf2a07b)
    static let crimson = adaptive(light: 0x991b1b, dark: 0xf49a9a)

    /// Small supporting text. The system secondary color falls below 4.5:1 on white.
    static let muted = adaptive(light: 0x565b63, dark: 0xaeb3bb)

    static let navyButton = fixed(0x1b3448)
    static let brassButton = fixed(0x7d4910)
    static let pineButton = fixed(0x1e533d)
    static let rustButton = fixed(0x9a3412)
    static let crimsonButton = fixed(0x991b1b)

    /// Chart marks. This pair passes the color-blind separation and 3:1 surface checks in both modes.
    static let chartEnergy = adaptive(light: 0x1f6aa5, dark: 0x4a8fc0)
    static let chartService = adaptive(light: 0xb06a1c, dark: 0xc98a34)

    static func accent(for status: ReminderStatus) -> Color {
        switch status {
        case .ok: pine
        case .soon: brass
        case .due: rust
        case .overdue: crimson
        }
    }

    static func fill(for status: ReminderStatus) -> Color {
        switch status {
        case .ok: pineButton
        case .soon: brassButton
        case .due: rustButton
        case .overdue: crimsonButton
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? uiColor(dark) : uiColor(light) })
    }

    private static func fixed(_ hex: UInt32) -> Color { Color(uiColor: uiColor(hex)) }

    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1
        )
    }
}

// MARK: - Shared components

/// White text on a dark fill, at least 44 pt tall. Labels wrap instead of truncating.
struct FilledButtonStyle: ButtonStyle {
    var fill: Color = GarageTheme.navyButton
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isEnabled ? fill : Color(uiColor: .systemGray), in: .rect(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

struct SolidPill: View {
    let text: String
    var systemImage: String?
    var fill: Color = GarageTheme.navyButton

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(fill, in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

/// Lays items out in a row, or in a column when they do not fit or text is very large.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

extension View {
    func garageCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    /// Shows `model.notice` from whichever level is on top, so an alert never hides behind a sheet.
    func noticeAlert(_ model: AppViewModel, inSheet: Bool) -> some View {
        alert(
            model.notice?.title ?? "",
            isPresented: Binding(
                get: { model.notice != nil && (model.activeSheet != nil) == inSheet },
                set: { if !$0 { model.notice = nil } }
            ),
            presenting: model.notice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0.message) }
    }
}

// MARK: - Root

private struct RootView: View {
    @Environment(AppViewModel.self) private var model

    var body: some View {
        @Bindable var model = model
        content
            .sheet(item: $model.activeSheet) { sheet in
                SheetRouter(sheet: sheet)
                    .environment(model)
                    .tint(GarageTheme.navy)
                    .noticeAlert(model, inSheet: true)
            }
            .noticeAlert(model, inSheet: false)
            .overlay(alignment: .bottom) { toast }
            .animation(.easeOut(duration: 0.2), value: model.toast)
            .sensoryFeedback(trigger: model.toast) { _, new in new == nil ? nil : .success }
            .background { FileTransferHost() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Opening your glovebook…")
        case .failed(let message):
            ContentUnavailableView {
                Label("Your Log Could Not Be Opened", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.bootstrap() } }
                    .buttonStyle(FilledButtonStyle())
            }
        case .ready:
            tabs
        }
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.activeTab) {
            GarageTabView().tabItem { Label("Garage", systemImage: "car.fill") }.tag(AppTab.garage)
            LogTabView().tabItem { Label("Log", systemImage: "fuelpump.fill") }.tag(AppTab.log)
            TrendsBinderTabView()
                .tabItem { Label("Trends", systemImage: "chart.line.uptrend.xyaxis") }.tag(AppTab.trends)
            SettingsTrustView().tabItem { Label("Settings", systemImage: "shield.checkered") }.tag(AppTab.settings)
        }
    }

    @ViewBuilder private var toast: some View {
        if let message = model.toast {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(GarageTheme.pineButton, in: .rect(cornerRadius: 14))
                .padding(.horizontal, 20)
                .padding(.bottom, 64)
                .transition(.opacity)
                .task(id: message) {
                    AccessibilityNotification.Announcement(message).post()
                    // A cancelled sleep means a newer message replaced this one.
                    guard (try? await Task.sleep(for: .seconds(3))) != nil else { return }
                    model.toast = nil
                }
        }
    }
}

private struct SheetRouter: View {
    let sheet: ActiveSheet

    var body: some View {
        switch sheet {
        case .fuel(let vehicle, let entry): FuelEntrySheet(vehicle: vehicle, entry: entry)
        case .service(let vehicle, let entry): ServiceEntrySheet(vehicle: vehicle, entry: entry)
        case .vehicle(let vehicle): VehicleEditorSheet(vehicle: vehicle)
        case .rule(let vehicle, let rule): RuleEditorSheet(vehicle: vehicle, rule: rule)
        case .csvImport(let vehicle): CSVImportSheet(vehicle: vehicle)
        case .binder(let vehicle): BinderPreviewSheet(vehicle: vehicle)
        case .restore(let preview): RestorePreviewSheet(preview: preview)
        }
    }
}

/// Holds the system file panels that more than one tab opens. Each has its own host view, because
/// SwiftUI keeps only one file panel modifier per view.
private struct FileTransferHost: View {
    @Environment(AppViewModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            Color.clear.fileExporter(
                isPresented: presence($model.backupExport), document: model.backupExport?.document,
                contentType: .glovebookBackup, defaultFilename: model.backupExport?.filename
            ) { model.finishExport($0, message: "Backup saved") }
            Color.clear.fileExporter(
                isPresented: presence($model.csvExport), document: model.csvExport?.document,
                contentType: .commaSeparatedText, defaultFilename: model.csvExport?.filename
            ) { model.finishExport($0, message: "CSV saved") }
            Color.clear.fileImporter(
                isPresented: $model.isPickingBackup, allowedContentTypes: [.glovebookBackup]
            ) { result in
                Task { await model.previewBackup(result) }
            }
        }
        .accessibilityHidden(true)
    }

    private func presence<Value>(_ item: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

// MARK: - App model types

enum AppTab: Hashable { case garage, log, trends, settings }

enum StorePhase: Equatable {
    case loading, ready
    case failed(String)
}

enum ActiveSheet: Identifiable {
    case fuel(VehicleSnapshot, FuelEntrySnapshot?)
    case service(VehicleSnapshot, ServiceEntrySnapshot?)
    case vehicle(VehicleSnapshot?)
    case rule(VehicleSnapshot, MaintenanceRuleSnapshot?)
    case csvImport(VehicleSnapshot)
    case binder(VehicleSnapshot)
    case restore(BackupPreviewSummary)

    var id: String {
        switch self {
        case .fuel(let vehicle, let entry): "fuel-\(entry?.recordID ?? vehicle.recordID)"
        case .service(let vehicle, let entry): "service-\(entry?.recordID ?? vehicle.recordID)"
        case .vehicle(let vehicle): "vehicle-\(vehicle?.recordID.uuidString ?? "new")"
        case .rule(let vehicle, let rule): "rule-\(rule?.recordID ?? vehicle.recordID)"
        case .csvImport: "csv"
        case .binder: "binder"
        case .restore: "restore"
        }
    }
}

struct AppNotice: Equatable { let title, message: String }

/// A receipt change made in a form: a new photo, a removal, or neither.
struct ReceiptEdit { var newData: Data?; var remove = false }

/// An entry held back until the user confirms its odometer reading.
struct PendingFuelSave {
    let entry: FuelEntrySnapshot
    let receipt: ReceiptEdit
    let message: String
    let isRollback: Bool
}

/// `failed(nil)` means `AppViewModel.notice` already explains the problem.
enum FuelSaveOutcome { case saved, needsConfirmation, failed(String?) }

struct CSVImportSummary {
    var importedCount = 0
    var duplicateCount = 0
    var rowErrors: [CSVParseError] = []
    var failure: String?
}

struct ExportRequest<Document> { let document: Document; let filename: String }

struct BinderToggles: Equatable { var vin = false, licensePlate = false, receipts = true }

// MARK: - Derived figures

extension VehicleSnapshot {
    var preset: UnitPreset { UnitPreset(rawValue: unitPresetRaw) ?? (isBEV ? .bevMiles : .usMPG) }
    var energyName: String { isBEV ? "Charging" : "Fuel" }
}

struct EfficiencyPoint: Identifiable {
    let id: UUID
    let date: Date
    let value: Double
}

struct SpendSlice: Identifiable {
    let label: String
    let isEnergy: Bool
    let amount: Decimal
    var id: String { label }
}

struct EntryBadge { var text: String?; var kind: BEVEfficiencyKind?; var note: String? }

/// Figures for one vehicle. All math comes from `GlovebookCore`; this only gathers it for display.
struct VehicleStats {
    var points: [EfficiencyPoint] = []
    var average: Double?
    var averageKind: BEVEfficiencyKind?
    var validDistance: Double = 0
    var costPerDistance: Decimal?
    var totalSpend: Decimal = 0
    var spend: [SpendSlice] = []
    var badges: [UUID: EntryBadge] = [:]

    init() {}

    init(preset: UnitPreset, fuel: [FuelEntrySnapshot], services: [ServiceEntrySnapshot]) {
        let dates = Dictionary(fuel.map { ($0.recordID, $0.date) }, uniquingKeysWith: { first, _ in first })
        var energySpend: Decimal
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
                add(result.entryID, dates[result.entryID], result.efficiency, preset, note: result.note.map(Self.text))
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
            for result in summary.results {
                add(
                    result.sessionID, dates[result.sessionID], result.efficiency, preset,
                    kind: result.efficiencyKind, note: Self.text(result.note)
                )
            }
        }
        var slices = Dictionary(grouping: services, by: \.category).map { category, entries in
            SpendSlice(label: category.title, isEnergy: false, amount: entries.map(\.totalCost).reduce(0, +))
        }
        slices.append(SpendSlice(label: preset.isBEV ? "Charging" : "Fuel", isEnergy: true, amount: energySpend))
        spend = slices.filter { $0.amount > 0 }.sorted { ($1.amount, $0.label) < ($0.amount, $1.label) }
        totalSpend = slices.map(\.amount).reduce(0, +)
    }

    private mutating func add(
        _ id: UUID, _ date: Date?, _ value: Double?, _ preset: UnitPreset, kind: BEVEfficiencyKind? = nil, note: String?
    ) {
        badges[id] = EntryBadge(text: value.map { Display.efficiency($0, preset) }, kind: kind, note: note)
        if let value, let date { points.append(EfficiencyPoint(id: id, date: date, value: value)) }
    }

    private static func text(_ note: FuelSpanNote) -> String {
        switch note {
        case .invalidQuantity: "Check this entry"
        case .initialBaseline: "Starting point"
        case .partialPending: "Counts at next full fill"
        case .missedBreak: "Calculation restarted"
        case .zeroDistance: "No distance yet"
        case .odometerRollback: "Odometer went down"
        }
    }

    private static func text(_ note: BEVSessionNote) -> String? {
        switch note {
        case .invalidInput: "Check this entry"
        case .initialBaseline: "Starting point"
        case .zeroDistance: "No distance yet"
        case .odometerRollback: "Odometer went down"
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
        func dayText(_ count: Int) -> String { abs(count) == 1 ? "1 day" : "\(abs(count)) days" }
        if days == nil && distance == nil { return "Add the last service to start tracking" }
        if (days ?? 1) > 0, (distance ?? 1) > 0 {
            return "Due in " + [days.map(dayText), distance.map { Display.distance($0, unit) }].compactMap { $0 }.joined(separator: " · ")
        }
        let dayPart = days.map { $0 < 0 ? "\(dayText($0)) overdue" : $0 == 0 ? "Due today" : "\(dayText($0)) left" }
        let distancePart = distance.map {
            $0 == 0 ? "Due at this reading" : "\(Display.distance(abs($0), unit)) \($0 < 0 ? "over" : "left")"
        }
        return [dayPart, distancePart].compactMap { $0 }.joined(separator: " · ")
    }
}
