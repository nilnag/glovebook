import Foundation
import GlovebookCore
import GlovebookServices
import Observation
import StoreKit
import SwiftData
import UIKit

@MainActor @Observable
final class AppViewModel {
    // MARK: State

    var activeTab: AppTab = .garage
    var activeSheet: ActiveSheet?
    var notice: AppNotice?
    var toast: String?
    var pendingFuel: PendingFuelSave?
    var backupExport: ExportRequest<GlovebookBackupDocument>?
    var csvExport: ExportRequest<CSVExportDocument>?
    var isPickingBackup = false

    private(set) var phase: StorePhase = .loading
    private(set) var isBusy = false
    private(set) var vehicles: [VehicleSnapshot] = []
    private(set) var fuelEntries: [FuelEntrySnapshot] = []
    private(set) var serviceEntries: [ServiceEntrySnapshot] = []
    private(set) var maintenanceRules: [MaintenanceRuleSnapshot] = []
    private(set) var stats = VehicleStats()
    private(set) var ruleStatuses: [RuleStatus] = []

    // MARK: Preferences (UserDefaults, reason CA92.1)

    var activeVehicleID: UUID? { didSet { save(activeVehicleID?.uuidString, "activeVehicleID"); recompute() } }
    var soonDays: Int { didSet { save(soonDays, "soonDays"); recompute(); syncReminders() } }
    var soonMiles: Int { didSet { save(soonMiles, "soonMiles"); recompute(); syncReminders() } }
    var soonKilometers: Int { didSet { save(soonKilometers, "soonKilometers"); recompute(); syncReminders() } }
    var currencyCode: String { didSet { save(currencyCode, "currencyCode") } }
    private(set) var iCloudSyncEnabled: Bool { didSet { save(iCloudSyncEnabled, "iCloudSyncEnabled") } }
    private(set) var localRemindersEnabled: Bool { didSet { save(localRemindersEnabled, "localRemindersEnabled") } }
    private var hasPromptedForReview: Bool { didSet { save(hasPromptedForReview, "hasPromptedForReview") } }
    private var exportedBinderCount: Int { didSet { save(exportedBinderCount, "exportedBinderCount") } }

    let isDemo: Bool
    let isICloudBuildEnabled = GlovebookModelContainerFactory.isICloudBuildEnabled
    @ObservationIgnored private var store: DataTransferActor?
    @ObservationIgnored private var reminderTask: Task<Void, Never>?

    init() {
        #if DEBUG
        isDemo = DemoFixtures.isRequested
        #else
        isDemo = false
        #endif
        // Demo runs start from defaults and never write preferences.
        let saved: UserDefaults? = isDemo ? nil : .standard
        activeVehicleID = saved?.string(forKey: "activeVehicleID").flatMap(UUID.init(uuidString:))
        soonDays = saved?.object(forKey: "soonDays") as? Int ?? 30
        soonMiles = saved?.object(forKey: "soonMiles") as? Int ?? 500
        soonKilometers = saved?.object(forKey: "soonKilometers") as? Int ?? 800
        currencyCode = saved?.string(forKey: "currencyCode") ?? "USD"
        iCloudSyncEnabled = saved?.bool(forKey: "iCloudSyncEnabled") ?? false
        localRemindersEnabled = saved?.bool(forKey: "localRemindersEnabled") ?? false
        hasPromptedForReview = saved?.bool(forKey: "hasPromptedForReview") ?? false
        exportedBinderCount = saved?.integer(forKey: "exportedBinderCount") ?? 0
    }

    private func save(_ value: Any?, _ key: String) {
        if !isDemo { UserDefaults.standard.set(value, forKey: key) }
    }

    // MARK: Derived values

    var now: Date {
        #if DEBUG
        if isDemo { return DemoFixtures.now }
        #endif
        return Date()
    }

    var activeVehicle: VehicleSnapshot? { vehicles.first { $0.recordID == activeVehicleID } }
    var activePreset: UnitPreset { activeVehicle?.preset ?? .usMPG }
    var activeFuel: [FuelEntrySnapshot] { fuelEntries.filter { $0.vehicleID == activeVehicleID } }
    var activeServices: [ServiceEntrySnapshot] { serviceEntries.filter { $0.vehicleID == activeVehicleID } }

    func money(_ value: Decimal) -> String {
        UnitConversions.formatCurrencyHalfUp(value, currencyCode: currencyCode)
    }

    /// True when stored numbers would change meaning if this vehicle switched units.
    func hasReadings(_ vehicleID: UUID) -> Bool {
        fuelEntries.contains { $0.vehicleID == vehicleID }
            || serviceEntries.contains { $0.vehicleID == vehicleID && $0.odometer != nil }
            || maintenanceRules.contains { $0.vehicleID == vehicleID && ($0.intervalDistance ?? $0.lastServiceOdometer) != nil }
    }

    /// Latest reading from a fill-up, charge, or service at or before `date`.
    func latestOdometer(_ vehicleID: UUID, upTo date: Date = .distantFuture, excluding recordID: UUID? = nil) -> Double? {
        let fuel = fuelEntries.lazy
            .filter { $0.vehicleID == vehicleID && $0.recordID != recordID && $0.date <= date }
            .map { ($0.date, $0.odometer) }
        let service = serviceEntries.lazy
            .filter { $0.vehicleID == vehicleID && $0.recordID != recordID && $0.date <= date }
            .compactMap { entry in entry.odometer.map { (entry.date, $0) } }
        return (Array(fuel) + Array(service)).max { $0 < $1 }?.1
    }

    private func evaluate(_ rule: MaintenanceRuleSnapshot, for vehicle: VehicleSnapshot) -> ReminderEvaluation {
        MaintenanceReminderEvaluator.evaluate(
            MaintenanceRuleInput(
                id: rule.recordID, title: rule.title, intervalMonths: rule.intervalMonths,
                intervalDistance: rule.intervalDistance, lastServiceDate: rule.lastServiceDate,
                lastServiceOdometer: rule.lastServiceOdometer
            ),
            currentDate: now, currentOdometer: latestOdometer(vehicle.recordID),
            usesKilometers: vehicle.preset.distanceUnit == .kilometers,
            thresholds: ReminderThresholds(
                soonDays: soonDays, soonMiles: Double(soonMiles), soonKilometers: Double(soonKilometers)
            )
        )
    }

    private func recompute() {
        guard let vehicle = activeVehicle else {
            stats = VehicleStats()
            ruleStatuses = []
            return
        }
        stats = VehicleStats(preset: vehicle.preset, fuel: activeFuel, services: activeServices)
        ruleStatuses = maintenanceRules
            .filter { $0.vehicleID == vehicle.recordID }
            .map { RuleStatus(rule: $0, evaluation: evaluate($0, for: vehicle)) }
            .sorted { $0.sortKey < $1.sortKey }
    }

    // MARK: Store lifecycle

    func bootstrap() async {
        guard phase != .ready, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        phase = .loading
        if iCloudSyncEnabled && !isICloudBuildEnabled { iCloudSyncEnabled = false }
        do {
            do {
                try await connect(iCloud: iCloudSyncEnabled)
            } catch where iCloudSyncEnabled {
                try await connect(iCloud: false)
                iCloudSyncEnabled = false
                notice = AppNotice(
                    title: "Private Sync Is Off",
                    message: "Sync could not start, so Glovebook opened the records on this device. \(Display.error(error))"
                )
            }
            #if DEBUG
            if isDemo, let store {
                apply(try await store.restoreBackup(incoming: DemoFixtures.payload(), strategy: .replaceAll))
                activeVehicleID = DemoFixtures.outbackID
                openDemoScreen()
            }
            #endif
            phase = .ready
            syncReminders()
        } catch {
            store = nil
            phase = .failed("Nothing was deleted. \(Display.error(error))")
        }
    }

    private func connect(iCloud: Bool) async throws {
        let inMemory = isDemo
        // Created off the main actor, so SwiftData work also runs off the main thread.
        let opened = try await Task.detached {
            let base = inMemory ? URL.temporaryDirectory.appending(path: "GlovebookDemo") : URL.applicationSupportDirectory
            let receipts = base.appending(path: "Glovebook/receipts", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: receipts, withIntermediateDirectories: true)
            let container = try GlovebookModelContainerFactory.makeContainer(iCloudEnabled: iCloud, inMemory: inMemory)
            return DataTransferActor(modelContainer: container, receiptsDirectory: receipts)
        }.value
        apply(try await opened.loadSnapshot())
        store = opened
    }

    private func apply(_ snapshot: StoreSnapshot) {
        vehicles = snapshot.vehicles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        fuelEntries = snapshot.fuelEntries
        serviceEntries = snapshot.serviceEntries
        maintenanceRules = snapshot.maintenanceRules
        if activeVehicle == nil { activeVehicleID = vehicles.first?.recordID } else { recompute() }
    }

    /// Picks up synced changes and a new calendar day when the app returns to the foreground.
    func refreshAfterActivation() async {
        guard phase == .ready, !isBusy, !isDemo else { return }
        await perform("Could Not Refresh") { self.apply(try await $0.loadSnapshot()) }
    }

    /// Runs one store operation and shows any failure. Returns whether it worked.
    @discardableResult
    private func perform(
        _ failureTitle: String, _ work: @MainActor (DataTransferActor) async throws -> Void
    ) async -> Bool {
        guard let store else {
            notice = AppNotice(title: failureTitle, message: "Your log is not open yet. Try again in a moment.")
            return false
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await work(store)
            syncReminders()
            return true
        } catch {
            notice = AppNotice(title: failureTitle, message: Display.error(error, vehicles: vehicles))
            return false
        }
    }

    private func change(_ title: String, done: String?, _ work: @MainActor (DataTransferActor) async throws -> Void) async -> Bool {
        let worked = await perform(title) { store in
            try await work(store)
            self.apply(try await store.loadSnapshot())
        }
        if worked, let done { toast = done }
        return worked
    }

    // MARK: Fuel and charging

    func submitFuel(_ entry: FuelEntrySnapshot, receipt: ReceiptEdit) async -> FuelSaveOutcome {
        guard let vehicle = vehicles.first(where: { $0.recordID == entry.vehicleID }) else {
            return .failed("This vehicle no longer exists.")
        }
        let unit = vehicle.preset.distanceUnit
        let others = fuelEntries.filter { $0.vehicleID == entry.vehicleID && $0.recordID != entry.recordID }
        let before = others.filter { $0.date <= entry.date }.max { ($0.date, $0.odometer) < ($1.date, $1.odometer) }
        let after = others.filter { $0.date > entry.date }.min { ($0.date, $0.odometer) < ($1.date, $1.odometer) }
        // The fuel chain decides efficiency; a service reading can still reveal a typo.
        let readings = [before?.odometer, latestOdometer(entry.vehicleID, upTo: entry.date, excluding: entry.recordID)]

        var message: String?
        var isRollback = false
        for previous in readings where message == nil {
            let result = FuelCalculator.validateEntry(
                odometer: entry.odometer, quantity: entry.quantity, totalCost: entry.totalCost,
                previousOdometer: previous, distanceUnit: unit
            )
            switch result {
            case .valid: break
            case .hardError(let text): return .failed(text)
            case .softWarning(let warnings):
                isRollback = warnings.contains { if case .odometerDecreased = $0 { true } else { false } }
                message = warnings.map { Display.warning($0, unit: unit) }.joined(separator: "\n")
            }
        }
        if message == nil, let after, !after.rollbackApproved, after.odometer < entry.odometer {
            isRollback = true
            message = "Your next entry (\(after.date.formatted(date: .abbreviated, time: .omitted))) has a lower reading: "
                + "\(Display.distance(after.odometer, unit)). Saving restarts the efficiency calculation there."
        }
        if let message {
            pendingFuel = PendingFuelSave(entry: entry, receipt: receipt, message: message, isRollback: isRollback)
            return .needsConfirmation
        }
        return await store(entry, receipt: receipt, rollbackApproved: false) ? .saved : .failed(nil)
    }

    /// Takes the entry as an argument, because the alert clears `pendingFuel` when it closes.
    func confirm(_ pending: PendingFuelSave) async -> Bool {
        pendingFuel = nil
        return await store(pending.entry, receipt: pending.receipt, rollbackApproved: pending.isRollback)
    }

    private func store(_ entry: FuelEntrySnapshot, receipt: ReceiptEdit, rollbackApproved: Bool) async -> Bool {
        let isNew = !fuelEntries.contains { $0.recordID == entry.recordID }
        let final = FuelEntrySnapshot(
            recordID: entry.recordID, vehicleID: entry.vehicleID, date: entry.date, odometer: entry.odometer,
            quantity: entry.quantity, totalCost: entry.totalCost, isFull: entry.isFull,
            missedPrevious: entry.missedPrevious, rollbackApproved: rollbackApproved,
            startSoCPercent: entry.startSoCPercent, endSoCPercent: entry.endSoCPercent, notes: entry.notes,
            receiptFilename: entry.receiptFilename, createdAt: entry.createdAt, updatedAt: Date()
        )
        let saved = await change("Entry Not Saved", done: "Entry saved") {
            _ = try await $0.saveFuelEntry(final, newReceiptRawData: receipt.newData, removeReceipt: receipt.remove)
        }
        if saved && isNew { scheduleReviewCheck() }
        return saved
    }

    func deleteFuel(_ id: UUID) async -> Bool {
        await change("Entry Not Deleted", done: "Entry deleted") { try await $0.deleteFuelEntry(recordID: id) }
    }

    // MARK: Service, rules, and vehicles

    func saveService(_ entry: ServiceEntrySnapshot, receipt: ReceiptEdit) async -> Bool {
        let isNew = !serviceEntries.contains { $0.recordID == entry.recordID }
        let saved = await change("Service Not Saved", done: "Service saved") {
            _ = try await $0.saveServiceEntry(entry, newReceiptRawData: receipt.newData, removeReceipt: receipt.remove)
        }
        if saved && isNew { scheduleReviewCheck() }
        return saved
    }

    func deleteService(_ id: UUID) async -> Bool {
        await change("Service Not Deleted", done: "Service deleted") { try await $0.deleteServiceEntry(recordID: id) }
    }

    func saveRule(_ rule: MaintenanceRuleSnapshot) async -> Bool {
        await change("Reminder Not Saved", done: "Reminder saved") { try await $0.saveMaintenanceRule(rule) }
    }

    func deleteRule(_ id: UUID) async -> Bool {
        await change("Reminder Not Deleted", done: "Reminder deleted") { try await $0.deleteMaintenanceRule(recordID: id) }
    }

    func saveVehicle(_ vehicle: VehicleSnapshot) async -> Bool {
        let saved = await change("Vehicle Not Saved", done: "Vehicle saved") { try await $0.saveVehicle(vehicle) }
        if saved { activeVehicleID = vehicle.recordID }
        return saved
    }

    func deleteVehicle(_ id: UUID) async -> Bool {
        await change("Vehicle Not Deleted", done: "Vehicle deleted") { try await $0.deleteVehicle(recordID: id) }
    }

    func receiptImage(_ filename: String) async throws -> UIImage {
        guard let store else { throw CocoaError(.fileReadUnknown) }
        return try await ReceiptThumbnail.decode(try await store.loadReceiptImageData(filename: filename))
    }

    // MARK: CSV

    func importCSV(
        from result: Result<URL, any Error>, into vehicle: VehicleSnapshot, preset: CSVImportPreset, priceMode: CSVPriceColumnMode
    ) async -> CSVImportSummary {
        var summary = CSVImportSummary()
        do {
            let url = try result.get()
            let parsed = try await Task.detached {
                try CSVEngine.importFuelCSV(Self.readText(url), preset: preset, priceColumnMode: priceMode)
            }.value
            summary.rowErrors = parsed.rowErrors
            let known = Set(fuelEntries.filter { $0.vehicleID == vehicle.recordID }.map {
                ImportKey(date: $0.date, odometer: $0.odometer, quantity: $0.quantity, cost: $0.totalCost)
            })
            let rows = parsed.rows.filter {
                !known.contains(ImportKey(date: $0.date, odometer: $0.odometer, quantity: $0.quantity, cost: $0.totalCost))
            }
            summary.duplicateCount = parsed.rows.count - rows.count
            guard !rows.isEmpty else { return summary }
            guard let store else { throw CocoaError(.fileWriteUnknown) }
            isBusy = true
            defer { isBusy = false }
            summary.importedCount = try await store.importFuelRows(rows, intoVehicleID: vehicle.recordID)
            apply(try await store.loadSnapshot())
            syncReminders()
        } catch CocoaError.userCancelled {
            return summary
        } catch {
            summary.failure = Display.error(error, vehicles: vehicles)
        }
        return summary
    }

    private struct ImportKey: Hashable {
        let day: Date
        let odometer, quantity: Double
        let cost: Decimal

        init(date: Date, odometer: Double, quantity: Double, cost: Decimal) {
            (self.day, self.odometer) = (Calendar.current.startOfDay(for: date), odometer)
            (self.quantity, self.cost) = (quantity, cost)
        }
    }

    private nonisolated static func readText(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]),
           let text = String(data: data, encoding: .utf16) { return text }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    func exportCSV() {
        guard let vehicle = activeVehicle else { return }
        let rows = activeFuel.sorted { ($0.date, $0.odometer) < ($1.date, $1.odometer) }.map {
            CSVFuelRow(
                date: $0.date, odometer: $0.odometer, quantity: $0.quantity, totalCost: $0.totalCost,
                isFull: $0.isFull, missedPrevious: $0.missedPrevious, notes: $0.notes, receiptFilename: $0.receiptFilename
            )
        }
        csvExport = ExportRequest(
            document: CSVExportDocument(csvText: CSVEngine.exportFuelCSV(rows)), filename: "Glovebook \(vehicle.name)"
        )
    }

    // MARK: Backup

    func exportBackup() async {
        await perform("Backup Not Created") {
            let package = try await $0.exportBackupPackage()
            let day = self.now.formatted(.iso8601.year().month().day())
            self.backupExport = ExportRequest(document: GlovebookBackupDocument(package: package), filename: "Glovebook \(day)")
        }
    }

    func finishExport(_ result: Result<URL, any Error>, message: String) {
        switch result {
        case .success: toast = message
        case .failure(CocoaError.userCancelled): break
        case .failure(let error): notice = AppNotice(title: "File Not Saved", message: Display.error(error, vehicles: vehicles))
        }
    }

    func previewBackup(_ result: Result<URL, any Error>) async {
        if case .failure(CocoaError.userCancelled) = result { return }
        await perform("Backup Could Not Be Opened") { store in
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            self.activeSheet = .restore(try await store.inspectBackupPackage(at: url))
        }
    }

    func restore(_ preview: BackupPreviewSummary, strategy: BackupMergeStrategy) async -> Bool {
        let restored = await perform("Backup Not Restored") {
            self.apply(try await $0.restoreBackup(incoming: preview.payload, strategy: strategy))
        }
        if restored { toast = strategy == .replaceAll ? "Log replaced from backup" : "Backup merged" }
        return restored
    }

    // MARK: Resale binder

    func renderBinder(_ vehicleID: UUID, toggles: BinderToggles) async throws -> Data {
        guard let store else { throw CocoaError(.fileReadUnknown) }
        return try await store.renderResaleBinderPDF(vehicleID: vehicleID, options: ResaleBinderOptions(
            includeVIN: toggles.vin, includeLicensePlate: toggles.licensePlate,
            includeReceiptThumbnails: toggles.receipts, currencyCode: currencyCode
        ))
    }

    func binderExported() {
        exportedBinderCount += 1
        scheduleReviewCheck()
    }

    // MARK: Sync and reminders

    func setICloudSync(_ enabled: Bool) async {
        guard isICloudBuildEnabled, !isDemo, !isBusy, enabled != iCloudSyncEnabled, let current = store else { return }
        isBusy = true
        defer { isBusy = false }
        let previous = iCloudSyncEnabled
        let payload: BackupPayload
        do {
            payload = try await current.exportStoreToPayload()
        } catch {
            notice = AppNotice(title: "Private Sync Not Changed", message: Display.error(error, vehicles: vehicles))
            return
        }
        do {
            try await reopen(iCloud: enabled, keeping: payload)
            iCloudSyncEnabled = enabled
            toast = enabled ? "Private Sync is on" : "Private Sync is off"
        } catch {
            let reason = Display.error(error, vehicles: vehicles)
            do {
                try await reopen(iCloud: previous, keeping: payload)
                notice = AppNotice(title: "Private Sync Not Changed", message: "Your records are unchanged. \(reason)")
            } catch {
                phase = .failed("Private Sync could not change, and the log did not reopen. \(Display.error(error, vehicles: vehicles))")
            }
        }
        syncReminders()
    }

    private func reopen(iCloud: Bool, keeping payload: BackupPayload) async throws {
        store = nil
        try await connect(iCloud: iCloud)
        guard let store else { throw CocoaError(.fileReadUnknown) }
        apply(try await store.restoreBackup(incoming: payload, strategy: .mergeByRecordID))
    }

    func setLocalReminders(_ enabled: Bool) async {
        if enabled, !(await ReminderNotificationScheduler.requestAuthorization()) {
            notice = AppNotice(
                title: "Notifications Are Off", message: "Allow notifications for Glovebook in the Settings app, then turn this on again."
            )
            return
        }
        localRemindersEnabled = enabled
        syncReminders()
    }

    /// Runs one sync at a time, so an older schedule can never overwrite a newer one.
    private func syncReminders() {
        guard !isDemo, phase == .ready else { return }
        let byID = Dictionary(vehicles.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
        let evaluations = maintenanceRules.compactMap { rule in byID[rule.vehicleID].map { evaluate(rule, for: $0) } }
        let (vehicles, rules, enabled) = (vehicles, maintenanceRules, localRemindersEnabled)
        reminderTask = Task { [previous = reminderTask] in
            await previous?.value
            await ReminderNotificationScheduler.syncDateReminders(
                vehicles: vehicles, rules: rules, evaluations: evaluations, enabled: enabled
            )
        }
    }

    // MARK: Review prompt

    private func scheduleReviewCheck() {
        Task {
            // Lets the sheet close first.
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            await requestReviewIfEligible()
        }
    }

    private func requestReviewIfEligible() async {
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        func decision(isTestFlight: Bool) -> ReviewPromptDecision {
            ReviewPromptPolicy.evaluate(ReviewPromptContext(
                loggedEntryCount: fuelEntries.count + serviceEntries.count, exportedBinderCount: exportedBinderCount,
                isDebugBuild: isDebug, isTestFlightOrProvisioned: isTestFlight,
                hasPromptedBefore: hasPromptedForReview, justCompletedWithoutError: notice == nil
            ))
        }
        // Checked first so debug builds never contact the App Store.
        guard decision(isTestFlight: false) == .requestReview else { return }
        var isProduction = false
        if case .verified(let transaction)? = try? await AppTransaction.shared {
            isProduction = transaction.environment == .production
        }
        guard decision(isTestFlight: !isProduction) == .requestReview,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        else { return }
        AppStore.requestReview(in: scene)
        hasPromptedForReview = true
    }

    #if DEBUG
    private func openDemoScreen() {
        guard let vehicle = activeVehicle else { return }
        switch DemoFixtures.screen {
        case "pump": (activeTab, activeSheet) = (.log, .fuel(vehicle, nil))
        case "binder": (activeTab, activeSheet) = (.trends, .binder(vehicle))
        case "trust": activeTab = .settings
        case "trends": activeTab = .trends
        default: activeTab = .garage
        }
    }
    #endif
}
