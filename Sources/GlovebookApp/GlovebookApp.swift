import SwiftUI
import UniformTypeIdentifiers

@main
struct GlovebookApp: App {
    @State private var model = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(GarageTheme.jade)
                .task { await model.bootstrap() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.refreshAfterActivation() } }
                }
        }
    }
}

extension View {
    /// Shows `model.notice` from whichever level is on top, so an alert never hides behind a sheet.
    func noticeAlert(_ model: AppViewModel, inSheet: Bool) -> some View {
        alert(
            model.notice?.title ?? "",
            isPresented: Binding(
                get: { model.notice != nil && (model.activeSheet != nil) == inSheet },
                set: { if !$0 { model.notice = nil } }
            ),
            presenting: model.notice
        ) { notice in
            if let code = notice.diagnosticCode {
                Button("Copy Diagnostic Code") { copyToPasteboard(code) }
            }
            Button("OK", role: .cancel) {}
        } message: { Text($0.alertBody) }
    }
}

// MARK: - Root

private struct RootView: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        content
            .sheet(item: $model.activeSheet) { sheet in
                SheetRouter(sheet: sheet)
                    .environment(model)
                    .tint(GarageTheme.jade)
                    .sheetSizing()
                    .noticeAlert(model, inSheet: true)
            }
            .noticeAlert(model, inSheet: false)
            .overlay(alignment: .bottom) { toast }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.toast)
            .sensoryFeedback(trigger: model.toast) { _, new in new == nil ? nil : .success }
            .background { FileTransferHost() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Opening your glovebook…")
        case .failed(let failure):
            ContentUnavailableView {
                Label("Your Log Could Not Be Opened", systemImage: "exclamationmark.triangle")
            } description: {
                VStack(spacing: 8) {
                    Text(failure.message)
                    Text("Diagnostic code: \(failure.diagnosticCode)")
                        .font(.footnote.monospaced())
                        .foregroundStyle(GarageTheme.muted)
                    Text("If this continues, email nilnag@stevenhay.com with the diagnostic code above.")
                        .font(.footnote)
                        .foregroundStyle(GarageTheme.muted)
                }
            } actions: {
                Button("Try Again") { Task { await model.bootstrap() } }
                    .buttonStyle(FilledButtonStyle())
                Button("Copy Diagnostic Code") {
                    copyToPasteboard(failure.diagnosticCode)
                    model.toast = String(localized: "Diagnostic code copied")
                }
                .frame(minHeight: 44)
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
                .background(GarageTheme.jadeButton, in: .rect(cornerRadius: 14))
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
        case .odometer(let vehicle): OdometerSheet(vehicle: vehicle)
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
        .alert(
            "Some Receipt Photos Are Missing", isPresented: presence($model.incompleteBackup), presenting: model.incompleteBackup
        ) { backup in
            Button("Save Without Them") { model.backupExport = backup.request }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("""
                \(backup.missingReceiptCount) receipt photos are not on this device, so this backup leaves them out. \
                Photos do not sync. To keep them, save a backup on the device that has them.
                """)
        }
    }

    private func presence<Value>(_ item: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
