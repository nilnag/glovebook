import Foundation
import GlovebookCore
import GlovebookServices
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

extension UTType {
    public static let glovebookBackup = UTType(exportedAs: "local.nilnag.glovebook.backup", conformingTo: .package)
}

// MARK: - Documents

public struct GlovebookBackupDocument: FileDocument, Sendable {
    public static var readableContentTypes: [UTType] { [.glovebookBackup] }
    public let package: SerializedBackupPackage

    public init(package: SerializedBackupPackage) { self.package = package }

    public init(configuration: ReadConfiguration) throws {
        let (manifest, payload) = try BackupDirectoryStore.readFileWrapper(configuration.file)
        package = try BackupPackageCodec.encode(payload: payload, exportedAt: manifest.exportedAt)
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try BackupDirectoryStore.makeFileWrapper(for: package)
    }
}

public struct CSVExportDocument: FileDocument, Sendable {
    public static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    public let csvText: String

    public init(csvText: String) { self.csvText = csvText }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        csvText = text
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(csvText.utf8))
    }
}

public struct PDFExportDocument: FileDocument, Sendable {
    public static var readableContentTypes: [UTType] { [.pdf] }
    public let pdfData: Data

    public init(pdfData: Data) { self.pdfData = pdfData }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        pdfData = data
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: pdfData)
    }
}

// MARK: - Results

public struct BackupPreviewSummary: Sendable, Equatable {
    public let exportedAt: Date
    public let vehicleCount, fuelEntryCount, serviceEntryCount, maintenanceRuleCount, receiptCount: Int
    public let payload: BackupPayload
    public let manifest: BackupManifest

    public init(manifest: BackupManifest, payload: BackupPayload) {
        (self.manifest, self.payload, exportedAt) = (manifest, payload, manifest.exportedAt)
        (vehicleCount, fuelEntryCount) = (manifest.vehicleCount, manifest.fuelEntryCount)
        (serviceEntryCount, maintenanceRuleCount) = (manifest.serviceEntryCount, manifest.maintenanceRuleCount)
        receiptCount = manifest.receiptCount
    }
}

/// Everything on screen. Vehicles are sorted by name, entries from oldest to newest, and rules by title.
public struct StoreSnapshot: Sendable, Equatable {
    public let vehicles: [VehicleSnapshot]
    public let fuelEntries: [FuelEntrySnapshot]
    public let serviceEntries: [ServiceEntrySnapshot]
    public let maintenanceRules: [MaintenanceRuleSnapshot]
    public let orphanReceiptsPruned: Int
}

public enum DataTransferError: Error, LocalizedError, Sendable, Equatable {
    case vehicleNotFound(UUID)
    case invalidRecord(BackupValidationError)

    public var errorDescription: String? {
        switch self {
        case .vehicleNotFound: "This vehicle no longer exists."
        case .invalidRecord: "One of the values is out of range. Check the numbers and dates, then try again."
        }
    }
}

// MARK: - Reminders

/// Local date reminders. Distance reminders appear in the app only, because Glovebook never tracks location.
public enum ReminderNotificationScheduler: Sendable {
    private static let prefix = "glovebook.reminder."
    /// iOS keeps at most 64 waiting notifications per app and silently drops the rest.
    private static let maximumPending = 60
    private static let deliveryHour = 9

    public static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every waiting reminder with one at 9 a.m. on each due date that is still ahead.
    public static func syncDateReminders(
        vehicles: [VehicleSnapshot], rules: [MaintenanceRuleSnapshot], evaluations: [ReminderEvaluation],
        enabled: Bool, calendar: Calendar = .current
    ) async {
        let center = UNUserNotificationCenter.current()
        let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: waiting)
        let status = await center.notificationSettings().authorizationStatus
        guard enabled, status != .denied, status != .notDetermined else { return }

        let names = Dictionary(vehicles.map { ($0.recordID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let rulesByID = Dictionary(rules.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
        let upcoming = evaluations.compactMap { evaluation -> (rule: MaintenanceRuleSnapshot, date: Date)? in
            guard let rule = rulesByID[evaluation.ruleID], let due = evaluation.nextDueDate,
                  let date = calendar.date(bySettingHour: deliveryHour, minute: 0, second: 0, of: due), date > Date()
            else { return nil }
            return (rule, date)
        }
        for (rule, date) in upcoming.sorted(by: { $0.date < $1.date }).prefix(maximumPending) {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Maintenance due")
            content.body = names[rule.vehicleID].map { "\($0): \(rule.title)" } ?? rule.title
            content.sound = .default
            var when = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            when.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            try? await center.add(UNNotificationRequest(
                identifier: prefix + rule.recordID.uuidString, content: content, trigger: trigger
            ))
        }
    }
}

// MARK: - Store

/// The only code that reads or writes the database and the receipt folder.
///
/// iCloud can create two copies of one record on different devices. Reading uses the newest copy, and writing
/// updates every copy. Copies are never deleted one at a time: two devices could each delete a different one,
/// and the record would be lost.
///
/// This spells out what `@ModelActor` generates, because the macro cannot set up `receiptsDirectory`.
public actor DataTransferActor: ModelActor {
    public nonisolated let modelContainer: ModelContainer
    public nonisolated let modelExecutor: any ModelExecutor
    private let receiptsDirectory: URL
    /// Receipts written by this actor. A temporary store may only clean up these.
    private var ownReceipts: Set<String> = []

    public init(modelContainer: ModelContainer, receiptsDirectory: URL) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false // Every change is saved, or undone, as one step.
        self.modelContainer = modelContainer
        modelExecutor = DefaultSerialModelExecutor(modelContext: context)
        self.receiptsDirectory = receiptsDirectory
    }

    // MARK: Reading

    public func loadSnapshot() throws -> StoreSnapshot {
        let records = try readRecords()
        return StoreSnapshot(
            vehicles: records.vehicles, fuelEntries: records.fuelEntries, serviceEntries: records.serviceEntries,
            maintenanceRules: records.maintenanceRules, orphanReceiptsPruned: pruneOrphanReceipts()
        )
    }

    public func loadReceiptImageData(filename: String) throws -> Data {
        try ReceiptFileStore.loadReceipt(filename: filename, in: receiptsDirectory)
    }

    /// Photos do not sync, so one added on another device may be missing here. Its entry is exported without the
    /// photo, because a backup that names a missing file could not be restored.
    public func exportStoreToPayload() throws -> BackupPayload {
        var payload = try readRecords()
        var blobs: [String: Data] = [:]
        func attach<Entry: ReceiptSnapshot>(_ entry: Entry) throws -> Entry {
            guard let name = entry.receiptFilename, blobs[name] == nil else { return entry }
            guard let data = try receiptIfPresent(name) else { return entry.withReceipt(nil) }
            blobs[name] = data
            return entry
        }
        payload.fuelEntries = try payload.fuelEntries.map(attach)
        payload.serviceEntries = try payload.serviceEntries.map(attach)
        payload.receiptBlobs = blobs
        return payload
    }

    public func exportBackupPackage(exportedAt: Date = Date()) throws -> SerializedBackupPackage {
        try BackupPackageCodec.encode(payload: exportStoreToPayload(), exportedAt: exportedAt)
    }

    public func renderResaleBinderPDF(
        vehicleID: UUID, options: ResaleBinderOptions = ResaleBinderOptions()
    ) throws -> Data {
        let records = try readRecords()
        guard let vehicle = records.vehicles.first(where: { $0.recordID == vehicleID }) else {
            throw DataTransferError.vehicleNotFound(vehicleID)
        }
        let services = records.serviceEntries.filter { $0.vehicleID == vehicleID }
        var blobs: [String: Data] = [:]
        if options.includeReceiptThumbnails {
            for name in services.compactMap(\.receiptFilename) { blobs[name] = try receiptIfPresent(name) }
        }
        return try ResaleBinderPDFRenderer.render(
            input: ResaleBinderInput(
                vehicle: vehicle, fuelEntries: records.fuelEntries, serviceEntries: services,
                maintenanceRules: records.maintenanceRules, receiptBlobs: blobs, generatedAt: Date()
            ),
            options: options
        )
    }

    // MARK: Saving

    public func saveVehicle(_ vehicle: VehicleSnapshot) throws {
        try validate(BackupPayload(vehicles: [vehicle]))
        try modelContext.commit { try modelContext.upsert([vehicle], as: VehicleRecord.self) }
    }

    public func saveMaintenanceRule(_ rule: MaintenanceRuleSnapshot) throws {
        try validate(BackupPayload(vehicles: [vehicle(rule.vehicleID)], maintenanceRules: [rule]))
        try modelContext.commit { try modelContext.upsertOwned([rule], as: MaintenanceRuleRecord.self) }
    }

    /// Returns the name of the entry's receipt, if it has one.
    @discardableResult
    public func saveFuelEntry(
        _ entry: FuelEntrySnapshot, newReceiptRawData: Data? = nil, removeReceipt: Bool = false
    ) throws -> String? {
        try saveEntry(entry, as: FuelEntryRecord.self, photo: newReceiptRawData, removeReceipt: removeReceipt) {
            BackupPayload(vehicles: [$0], fuelEntries: [$1])
        }
    }

    /// Returns the name of the entry's receipt, if it has one.
    @discardableResult
    public func saveServiceEntry(
        _ entry: ServiceEntrySnapshot, newReceiptRawData: Data? = nil, removeReceipt: Bool = false
    ) throws -> String? {
        try saveEntry(entry, as: ServiceEntryRecord.self, photo: newReceiptRawData, removeReceipt: removeReceipt) {
            BackupPayload(vehicles: [$0], serviceEntries: [$1])
        }
    }

    /// Adds every row or none. A receipt name is kept only if another entry on this device already uses that photo.
    public func importFuelRows(_ rows: [CSVFuelRow], intoVehicleID vehicleID: UUID) throws -> Int {
        let owner = try vehicle(vehicleID)
        let (knownReceipts, now) = (try referencedReceipts(), Date())
        let entries = rows.enumerated().map { index, row in
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: vehicleID, date: row.date, odometer: row.odometer, quantity: row.quantity,
                totalCost: row.totalCost, isFull: row.isFull, missedPrevious: row.missedPrevious, notes: row.notes,
                receiptFilename: row.receiptFilename.flatMap { knownReceipts.contains($0) ? $0 : nil },
                // A tiny step keeps the file's order for rows that share a date and odometer.
                createdAt: now.addingTimeInterval(Double(index) / 1_000), updatedAt: now
            )
        }
        try validate(BackupPayload(vehicles: [owner], fuelEntries: entries))
        try modelContext.commit { try modelContext.upsertOwned(entries, as: FuelEntryRecord.self) }
        return entries.count
    }

    // MARK: Deleting

    public func deleteVehicle(recordID: UUID) throws {
        try modelContext.commit {
            // Entries that synced before their vehicle have no link, so the cascade alone would miss them.
            try modelContext.deleteAll(FuelEntryRecord.self) { $0.vehicleID == recordID }
            try modelContext.deleteAll(ServiceEntryRecord.self) { $0.vehicleID == recordID }
            try modelContext.deleteAll(MaintenanceRuleRecord.self) { $0.vehicleID == recordID }
            try modelContext.deleteAll(VehicleRecord.self) { $0.recordID == recordID }
        }
        pruneOrphanReceipts()
    }

    public func deleteFuelEntry(recordID: UUID) throws {
        try modelContext.commit { try modelContext.deleteAll(FuelEntryRecord.self) { $0.recordID == recordID } }
        pruneOrphanReceipts()
    }

    public func deleteServiceEntry(recordID: UUID) throws {
        try modelContext.commit { try modelContext.deleteAll(ServiceEntryRecord.self) { $0.recordID == recordID } }
        pruneOrphanReceipts()
    }

    public func deleteMaintenanceRule(recordID: UUID) throws {
        try modelContext.commit { try modelContext.deleteAll(MaintenanceRuleRecord.self) { $0.recordID == recordID } }
    }

    // MARK: Backups

    /// Reads and checks a backup without changing anything.
    public func inspectBackupPackage(at url: URL) throws -> BackupPreviewSummary {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<BackupPreviewSummary, any Error>?
        // Coordinating makes iCloud Drive download the whole package before it is read.
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
            result = Result {
                let (manifest, payload) = try BackupDirectoryStore.readPackage(from: readableURL)
                return BackupPreviewSummary(manifest: manifest, payload: payload)
            }
        }
        do {
            if let result { return try result.get() }
            throw coordinationError ?? CocoaError(.fileReadUnknown)
        } catch BackupDirectoryError.validation(let error) {
            throw error
        }
    }

    /// Checks the combined result first, then saves images, then records. Any failure puts both back.
    public func restoreBackup(incoming: BackupPayload, strategy: BackupMergeStrategy) throws -> StoreSnapshot {
        let existing = try strategy == .replaceAll ? readRecords() : exportStoreToPayload()
        let source = try strategy == .replaceAll ? incoming : keepingLocalReceipts(in: incoming)
        let merged = try BackupPackageCodec.applyRestore(existing: existing, incoming: source, strategy: strategy)
        _ = try BackupPackageCodec.encode(payload: merged)

        var blobs = merged.receiptBlobs
        // A kept entry may be missing its photo on this device. Use the backup's copy if it has one.
        for name in strategy == .replaceAll ? [] : try referencedReceipts() where blobs[name] == nil {
            blobs[name] = try receiptIfPresent(name) ?? incoming.receiptBlobs[name]
        }
        var replaced: [(name: String, data: Data?)] = []
        do {
            for (name, data) in blobs.sorted(by: { $0.key < $1.key }) {
                let current = try receiptIfPresent(name)
                guard current != data else { continue }
                replaced.append((name, current))
                try ReceiptFileStore.saveReceipt(jpegData: data, filename: name, in: receiptsDirectory)
            }
            try modelContext.commit {
                // Unchanged records are skipped, so a merge never clears a link to a photo on another device.
                let vehicles = merged.vehicles.changed(since: existing.vehicles)
                let fuel = merged.fuelEntries.changed(since: existing.fuelEntries)
                let services = merged.serviceEntries.changed(since: existing.serviceEntries)
                let rules = merged.maintenanceRules.changed(since: existing.maintenanceRules)
                try modelContext.upsert(vehicles, as: VehicleRecord.self)
                try modelContext.upsertOwned(fuel, as: FuelEntryRecord.self)
                try modelContext.upsertOwned(services, as: ServiceEntryRecord.self)
                try modelContext.upsertOwned(rules, as: MaintenanceRuleRecord.self)
                guard strategy == .replaceAll else { return }
                try modelContext.deleteAll(FuelEntryRecord.self, except: merged.fuelEntries)
                try modelContext.deleteAll(ServiceEntryRecord.self, except: merged.serviceEntries)
                try modelContext.deleteAll(MaintenanceRuleRecord.self, except: merged.maintenanceRules)
                try modelContext.deleteAll(VehicleRecord.self, except: merged.vehicles)
            }
        } catch {
            for (name, data) in replaced { putBackReceipt(name, data) }
            throw error
        }
        ownReceipts.formUnion(replaced.map(\.name))
        return try loadSnapshot()
    }
}

// MARK: - Store helpers

extension DataTransferActor {
    /// The newest copy of every record, without photos. Entries whose vehicle has not synced yet are left out.
    private func readRecords() throws -> BackupPayload {
        let vehicles = try modelContext.newest(VehicleRecord.self)
        let ids = Set(vehicles.map(\.recordID))
        func owned<Record: VehicleOwnedRecord>(_ type: Record.Type) throws -> [Record.Snapshot] {
            try modelContext.newest(type) { ids.contains($0.vehicleID) }
        }
        return BackupPayload(
            vehicles: vehicles.sorted { ($0.name, $0.recordID.uuidString) < ($1.name, $1.recordID.uuidString) },
            fuelEntries: try owned(FuelEntryRecord.self).sorted {
                ($0.date, $0.odometer, $0.createdAt, $0.recordID.uuidString)
                    < ($1.date, $1.odometer, $1.createdAt, $1.recordID.uuidString)
            },
            serviceEntries: try owned(ServiceEntryRecord.self).sorted {
                ($0.date, $0.createdAt, $0.recordID.uuidString) < ($1.date, $1.createdAt, $1.recordID.uuidString)
            },
            maintenanceRules: try owned(MaintenanceRuleRecord.self).sorted {
                ($0.title, $0.recordID.uuidString) < ($1.title, $1.recordID.uuidString)
            }
        )
    }

    private func vehicle(_ id: UUID) throws -> VehicleSnapshot {
        guard let vehicle = try modelContext.newest(VehicleRecord.self, where: { $0.recordID == id }).first else {
            throw DataTransferError.vehicleNotFound(id)
        }
        return vehicle
    }

    /// Runs the backup checks on new records, so nothing is saved that a backup would later refuse.
    private func validate(_ payload: BackupPayload) throws {
        var payload = payload
        let entries: [any ReceiptSnapshot] = payload.fuelEntries + payload.serviceEntries
        for name in entries.compactMap(\.receiptFilename) { payload.receiptBlobs[name] = Data() }
        do {
            _ = try BackupPackageCodec.encode(payload: payload)
        } catch let error as BackupValidationError {
            throw DataTransferError.invalidRecord(error)
        }
    }

    private func saveEntry<Record: VehicleOwnedRecord>(
        _ entry: Record.Snapshot, as type: Record.Type, photo: Data?, removeReceipt: Bool,
        payload: (VehicleSnapshot, Record.Snapshot) -> BackupPayload
    ) throws -> String? where Record.Snapshot: ReceiptSnapshot {
        let owner = try vehicle(entry.vehicleID)
        let saved = try modelContext.newest(type) { $0.recordID == entry.recordID }.first
        let jpeg = try photo.map { try ReceiptImageProcessor.sanitizeAndCompress($0).jpegData }
        // Only `removeReceipt` removes a photo. An entry that arrives without one keeps the saved one.
        let keptName = removeReceipt ? nil : entry.receiptFilename ?? saved?.receiptFilename
        let filename = jpeg == nil ? keptName : "\(UUID().uuidString).jpg"
        let final = entry.withReceipt(filename)
        try validate(payload(owner, final))

        if let jpeg, let filename {
            try ReceiptFileStore.saveReceipt(jpegData: jpeg, filename: filename, in: receiptsDirectory)
            ownReceipts.insert(filename)
        }
        do {
            try modelContext.commit { try modelContext.upsertOwned([final], as: type) }
        } catch {
            if jpeg != nil, let filename { putBackReceipt(filename, nil) }
            throw error
        }
        pruneOrphanReceipts()
        return filename
    }

    /// A backup made on a device without the photos lists the same entries without receipts. Those entries are
    /// skipped when they are otherwise no newer, so merging such a backup cannot remove photos from this device.
    private func keepingLocalReceipts(in incoming: BackupPayload) throws -> BackupPayload {
        func keep<Record: VehicleOwnedRecord>(
            _ entries: [Record.Snapshot], over type: Record.Type
        ) throws -> [Record.Snapshot] where Record.Snapshot: ReceiptSnapshot {
            let saved = Dictionary(try modelContext.newest(type).map { ($0.recordID, $0) }) { first, _ in first }
            return entries.filter { entry in
                guard entry.receiptFilename == nil, let local = saved[entry.recordID] else { return true }
                return local.receiptFilename == nil || local.updatedAt != entry.updatedAt
            }
        }
        var result = incoming
        result.fuelEntries = try keep(incoming.fuelEntries, over: FuelEntryRecord.self)
        result.serviceEntries = try keep(incoming.serviceEntries, over: ServiceEntryRecord.self)
        return result
    }

    /// Nil if the photo is not on this device.
    private func receiptIfPresent(_ filename: String) throws -> Data? {
        do {
            return try ReceiptFileStore.loadReceipt(filename: filename, in: receiptsDirectory)
        } catch ReceiptFileError.missingFile, ReceiptFileError.invalidFilename {
            return nil
        }
    }

    private func putBackReceipt(_ filename: String, _ data: Data?) {
        if let data {
            try? ReceiptFileStore.saveReceipt(jpegData: data, filename: filename, in: receiptsDirectory)
        } else {
            try? ReceiptFileStore.deleteReceipt(filename: filename, in: receiptsDirectory)
        }
    }

    /// Every copy counts, including entries still waiting for their vehicle.
    private func referencedReceipts() throws -> Set<String> {
        Set(try modelContext.fetchAll(FuelEntryRecord.self).compactMap(\.receiptFilename)
            + modelContext.fetchAll(ServiceEntryRecord.self).compactMap(\.receiptFilename))
    }

    /// Returns how many photos were deleted. A failure only leaves files behind, and the next call tries again.
    @discardableResult
    private func pruneOrphanReceipts() -> Int {
        guard let referenced = try? referencedReceipts() else { return 0 }
        // A temporary store starts empty, so by its records alone every photo in the folder would look unused.
        guard !modelContainer.configurations.contains(where: \.isStoredInMemoryOnly) else {
            let unused = ownReceipts.subtracting(referenced)
            unused.forEach { putBackReceipt($0, nil) }
            ownReceipts.subtract(unused)
            return unused.count
        }
        return (try? ReceiptFileStore.pruneOrphanReceipts(referencedFilenames: referenced, in: receiptsDirectory))?.count ?? 0
    }
}
