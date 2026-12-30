import Foundation
import GlovebookCore
import GlovebookServices
import Observation
import StoreKit
import SwiftData
#if os(iOS)
import UIKit
#endif

@MainActor @Observable
final class AppViewModel {
    // MARK: State

    var activeTab: AppTab = .garage
    var activeSheet: ActiveSheet?
    var notice: AppNotice?
    var toast: String?
    var pendingFuel: PendingFuelSave?
    var backupExport: ExportRequest<GlovebookBackupDocument>?
    var incompleteBackup: IncompleteBackup?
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
    @ObservationIgnored private(set) var store: DataTransferActor?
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

    var reminderThresholds: ReminderThresholds {
        ReminderThresholds(soonDays: soonDays, soonMiles: Double(soonMiles), soonKilometers: Double(soonKilometers))
    }

    func money(_ value: Decimal) -> String {
        UnitConversions.formatCurrencyHalfUp(value, currencyCode: currencyCode)
    }

    /// Nil in demo runs, because App Store screenshots must not show any price.
    func visibleMoney(_ value: Decimal) -> String? { isDemo ? nil : money(value) }

    /// True when stored numbers would change meaning if this vehicle switched units.
    func hasReadings(_ vehicleID: UUID) -> Bool {
        vehicles.contains { $0.recordID == vehicleID && $0.odometerReading != nil }
            || fuelEntries.contains { $0.vehicleID == vehicleID }
            || serviceEntries.contains { $0.vehicleID == vehicleID && $0.odometer != nil }
            || maintenanceRules.contains { $0.vehicleID == vehicleID && ($0.intervalDistance ?? $0.lastServiceOdometer) != nil }
    }

    /// The binder uses the same rule. `excluding` is the fill-up or charge being edited.
    func latestOdometer(_ vehicleID: UUID, upTo date: Date = .distantFuture, excluding fuelID: UUID? = nil) -> Double? {
        vehicles.first { $0.recordID == vehicleID }.flatMap {
            LatestOdometer.reading(vehicle: $0, fuel: fuelEntries, services: serviceEntries, upTo: date, excludingFuelID: fuelID)
        }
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
            thresholds: reminderThresholds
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
                    message: String(localized: "Sync could not start, so Glovebook opened the records on this device. \(Display.error(error))"),
                    diagnosticCode: Display.diagnosticCode(for: error)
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
            phase = .failed(StoreFailure(
                message: String(localized: "Nothing was deleted. \(Display.error(error))"),
                diagnosticCode: Display.diagnosticCode(for: error)
            ))
        }
    }

    /// Skip pruning while a sync change is still under way, when the store may not hold every record yet.
    private func connect(iCloud: Bool, pruneOrphans: Bool = true) async throws {
        let inMemory = isDemo
        // Created off the main actor, so SwiftData work also runs off the main thread.
        let opened = try await Task.detached {
            let base = inMemory ? URL.temporaryDirectory.appending(path: "GlovebookDemo") : URL.applicationSupportDirectory
            let receipts = base.appending(path: "Glovebook/receipts", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: receipts, withIntermediateDirectories: true)
            let container = try GlovebookModelContainerFactory.makeContainer(iCloudEnabled: iCloud, inMemory: inMemory)
            return DataTransferActor(modelContainer: container, receiptsDirectory: receipts)
        }.value
        apply(try await opened.loadSnapshot(pruneOrphans: pruneOrphans))
        store = opened
    }

    func apply(_ snapshot: StoreSnapshot) {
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

    /// Runs one store operation while the forms are locked.
    func withStore<Value>(_ work: @MainActor (DataTransferActor) async throws -> Value) async throws -> Value {
        guard let store else { throw StoreNotOpenError() }
        isBusy = true
        defer { isBusy = false }
        let value = try await work(store)
        syncReminders()
        return value
    }

    /// Runs one store operation and shows any failure. Returns whether it worked.
    @discardableResult
    func perform(
        _ failureTitle: LocalizedStringResource, _ work: @MainActor (DataTransferActor) async throws -> Void
    ) async -> Bool {
        do {
            try await withStore(work)
            return true
        } catch {
            notice = AppNotice(
                title: failureTitle,
                message: Display.error(error, vehicles: vehicles),
                diagnosticCode: Display.diagnosticCode(for: error)
            )
            return false
        }
    }

    private func change(
        _ title: LocalizedStringResource, done: LocalizedStringResource,
        _ work: @MainActor (DataTransferActor) async throws -> Void
    ) async -> Bool {
        let worked = await perform(title) { store in
            do {
                try await work(store)
            } catch DataTransferError.staleRecord(let id) {
                // Show what is really saved before the notice asks the user to look again, without deleting waiting photos.
                if let current = try? await store.loadSnapshot(pruneOrphans: false) {
                    self.apply(current)
                    self.syncReminders()
                }
                throw DataTransferError.staleRecord(id)
            }
            self.apply(try await store.loadSnapshot())
        }
        if worked { toast = String(localized: done) }
        return worked
    }

    // MARK: Fuel and charging

    // Every edit names the version that its form opened, so the store can refuse it if the record changed since.

    func submitFuel(
        _ entry: FuelEntrySnapshot, expectedBaseUpdatedAt: Date?, receipt: ReceiptEdit
    ) async -> FuelSaveOutcome {
        guard let vehicle = vehicles.first(where: { $0.recordID == entry.vehicleID }) else {
            return .failed(String(localized: "This vehicle no longer exists."))
        }
        let check = FuelChainCheck(
            entry: entry,
            others: fuelEntries.filter { $0.vehicleID == entry.vehicleID && $0.recordID != entry.recordID },
            latestReading: latestOdometer(entry.vehicleID, upTo: entry.date, excluding: entry.recordID),
            unit: vehicle.preset.distanceUnit
        )
        if let problem = check.hardError { return .failed(problem) }
        let pending = PendingFuelSave(
            entry: entry, expectedBaseUpdatedAt: expectedBaseUpdatedAt, receipt: receipt,
            message: check.messages.joined(separator: "\n\n"),
            approveCurrentRollback: check.approveCurrentRollback, approveFollowing: check.approveFollowing
        )
        guard check.messages.isEmpty else {
            pendingFuel = pending
            return .needsConfirmation
        }
        return await confirm(pending) ? .saved : .failed(nil)
    }

    /// Saves the entry, and any approval that belongs on the next entry, as one step. Takes the entry as an
    /// argument, because the alert clears `pendingFuel` when it closes.
    func confirm(_ pending: PendingFuelSave) async -> Bool {
        pendingFuel = nil
        let final = pending.entry.readyToSave(rollbackApproved: pending.approveCurrentRollback, receipt: pending.receipt)
        let saved = await change("Entry Not Saved", done: "Entry saved") {
            _ = try await $0.saveFuelEntry(
                final, expectedBaseUpdatedAt: pending.expectedBaseUpdatedAt, approveFollowing: pending.approveFollowing,
                newReceiptRawData: pending.receipt.newData, removeReceipt: pending.receipt.remove
            )
        }
        if saved && pending.expectedBaseUpdatedAt == nil { scheduleReviewCheck() }
        return saved
    }

    func deleteFuel(_ id: UUID) async -> Bool {
        await change("Entry Not Deleted", done: "Entry deleted") { try await $0.deleteFuelEntry(recordID: id) }
    }

    // MARK: Service, rules, and vehicles

    func saveService(_ entry: ServiceEntrySnapshot, expectedBaseUpdatedAt: Date?, receipt: ReceiptEdit) async -> Bool {
        let saved = await change("Service Not Saved", done: "Service saved") {
            _ = try await $0.saveServiceEntry(
                entry, expectedBaseUpdatedAt: expectedBaseUpdatedAt, newReceiptRawData: receipt.newData,
                removeReceipt: receipt.remove
            )
        }
        if saved && expectedBaseUpdatedAt == nil { scheduleReviewCheck() }
        return saved
    }

    func deleteService(_ id: UUID) async -> Bool {
        await change("Service Not Deleted", done: "Service deleted") { try await $0.deleteServiceEntry(recordID: id) }
    }

    func saveRule(_ rule: MaintenanceRuleSnapshot, expectedBaseUpdatedAt: Date?) async -> Bool {
        await change("Reminder Not Saved", done: "Reminder saved") {
            try await $0.saveMaintenanceRule(rule, expectedBaseUpdatedAt: expectedBaseUpdatedAt)
        }
    }

    func deleteRule(_ id: UUID) async -> Bool {
        await change("Reminder Not Deleted", done: "Reminder deleted") { try await $0.deleteMaintenanceRule(recordID: id) }
    }

    func saveVehicle(_ vehicle: VehicleSnapshot, expectedBaseUpdatedAt: Date?) async -> Bool {
        let saved = await change("Vehicle Not Saved", done: "Vehicle saved") {
            try await $0.saveVehicle(vehicle, expectedBaseUpdatedAt: expectedBaseUpdatedAt)
        }
        if saved { activeVehicleID = vehicle.recordID }
        return saved
    }

    func deleteVehicle(_ id: UUID) async -> Bool {
        await change("Vehicle Not Deleted", done: "Vehicle deleted") { try await $0.deleteVehicle(recordID: id) }
    }

    /// Saves a reading on its own, so distance reminders stay right without a made-up fill-up or service.
    func updateOdometer(_ vehicle: VehicleSnapshot, reading: Double, date: Date) async -> Bool {
        await change("Odometer Not Saved", done: "Odometer updated") {
            try await $0.saveVehicle(
                vehicle.with(odometerReading: reading, on: date), expectedBaseUpdatedAt: vehicle.updatedAt
            )
        }
    }

    /// Applies a confirmed unit change only if the same vehicle is still active, checking its opening version.
    func changeVehicleUnits(_ vehicle: VehicleSnapshot, to preset: UnitPreset) async -> Bool {
        guard activeVehicle?.recordID == vehicle.recordID else { return false }
        return await saveVehicle(vehicle.with(preset: preset), expectedBaseUpdatedAt: vehicle.updatedAt)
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
            notice = AppNotice(
                title: "Private Sync Not Changed",
                message: Display.error(error, vehicles: vehicles),
                diagnosticCode: Display.diagnosticCode(for: error)
            )
            return
        }
        do {
            try await reopen(iCloud: enabled, keeping: payload)
            iCloudSyncEnabled = enabled
            toast = enabled ? String(localized: "Private Sync is on") : String(localized: "Private Sync is off")
        } catch {
            let reason = Display.error(error, vehicles: vehicles)
            let code = Display.diagnosticCode(for: error)
            do {
                try await reopen(iCloud: previous, keeping: payload)
                notice = AppNotice(
                    title: "Private Sync Not Changed",
                    message: String(localized: "Your records are unchanged. \(reason)"),
                    diagnosticCode: code
                )
            } catch {
                let problem = Display.error(error, vehicles: vehicles)
                phase = .failed(StoreFailure(
                    message: String(localized: "Private Sync could not change, and the log did not reopen. \(problem)"),
                    diagnosticCode: Display.diagnosticCode(for: error)
                ))
            }
        }
        syncReminders()
    }

    private func reopen(iCloud: Bool, keeping payload: BackupPayload) async throws {
        store = nil
        try await connect(iCloud: iCloud, pruneOrphans: false)
        guard let store else { throw CocoaError(.fileReadUnknown) }
        apply(try await store.restoreBackup(incoming: payload, strategy: .mergeByRecordID))
    }

    func setLocalReminders(_ enabled: Bool) async {
        // A demo run must never ask for a real permission.
        if isDemo { return localRemindersEnabled = enabled }
        if enabled, !(await ReminderNotificationScheduler.requestAuthorization()) {
            notice = AppNotice(
                title: "Notifications Are Off",
                message: String(localized: "Allow notifications for Glovebook in the Settings app, then turn this on again.")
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
        #if os(iOS)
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
        #endif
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
