import Foundation
import GlovebookCore
import GlovebookServices
import SwiftData

/// The only code that reads or writes the database and the receipt folder.
///
/// iCloud can create two copies of one record on different devices. Reading uses the newest copy, and writing
/// updates every copy. Copies are never deleted one at a time: two devices could each delete a different one,
/// and the record would be lost.
///
/// This spells out what `@ModelActor` generates, because the macro cannot set up the receipt folders.
public actor DataTransferActor: ModelActor {
    public nonisolated let modelContainer: ModelContainer
    public nonisolated let modelExecutor: any ModelExecutor
    /// The only folder this store ever changes. A temporary store gets a private one, deleted when it closes.
    nonisolated let writableReceipts: URL
    /// The folder a temporary store was opened with. It may belong to a real log, so it is only ever read.
    private let readOnlyReceipts: URL?
    /// Lowercased names this store has written or deleted. It no longer looks for them in `readOnlyReceipts`.
    private var changedReceipts: Set<String> = []

    public init(modelContainer: ModelContainer, receiptsDirectory: URL) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false // Every change is saved, or undone, as one step.
        self.modelContainer = modelContainer
        modelExecutor = DefaultSerialModelExecutor(modelContext: context)
        let isTemporary = modelContainer.configurations.contains(where: \.isStoredInMemoryOnly)
        readOnlyReceipts = isTemporary ? receiptsDirectory : nil
        writableReceipts = isTemporary
            ? FileManager.default.temporaryDirectory
                .appendingPathComponent("glovebook-inmem-\(UUID().uuidString)", isDirectory: true)
            : receiptsDirectory
    }

    deinit {
        if readOnlyReceipts != nil { try? FileManager.default.removeItem(at: writableReceipts) }
    }

    // MARK: Reading

    /// Pass false for `pruneOrphans` while records are still arriving, so photos that look unused are kept.
    public func loadSnapshot(pruneOrphans: Bool = true) throws -> StoreSnapshot {
        let records = try readRecords()
        return StoreSnapshot(
            vehicles: records.vehicles, fuelEntries: records.fuelEntries, serviceEntries: records.serviceEntries,
            maintenanceRules: records.maintenanceRules, orphanReceiptsPruned: pruneOrphans ? pruneOrphanReceipts() : 0
        )
    }

    public func loadReceiptImageData(filename: String) throws -> Data {
        var folder = writableReceipts
        if let readOnlyReceipts, !changedReceipts.contains(filename.lowercased()) { folder = readOnlyReceipts }
        return try ReceiptFileStore.loadReceipt(filename: filename, in: folder)
    }

    // MARK: Saving

    // Every edit passes `expectedBaseUpdatedAt`, the `updatedAt` of the version it started from. If the saved record
    // is no longer that version, the save throws `staleRecord` and changes nothing. A new record passes nil.

    public func saveVehicle(_ vehicle: VehicleSnapshot, expectedBaseUpdatedAt: Date? = nil) throws {
        try validate(BackupPayload(vehicles: [vehicle]))
        let edit = try modelContext.checkVersion(of: vehicle, as: VehicleRecord.self, expected: expectedBaseUpdatedAt).edit
        try modelContext.commit { try modelContext.upsert([edit], as: VehicleRecord.self) }
    }

    public func saveMaintenanceRule(_ rule: MaintenanceRuleSnapshot, expectedBaseUpdatedAt: Date? = nil) throws {
        try validate(BackupPayload(vehicles: [vehicle(rule.vehicleID)], maintenanceRules: [rule]))
        let edit = try modelContext.checkVersion(
            of: rule, as: MaintenanceRuleRecord.self, expected: expectedBaseUpdatedAt
        ).edit
        try modelContext.commit { try modelContext.upsertOwned([edit], as: MaintenanceRuleRecord.self) }
    }

    /// Saves the entry and, in the same step, the approval of a lower reading right after it.
    /// Only the approval changes on that next entry. If it changed or moved since the user saw it, nothing is saved.
    /// Returns the name of the entry's receipt, if it has one.
    @discardableResult
    public func saveFuelEntry(
        _ entry: FuelEntrySnapshot, expectedBaseUpdatedAt: Date? = nil, approveFollowing: RollbackApprovalTarget? = nil,
        newReceiptRawData: Data? = nil, removeReceipt: Bool = false
    ) throws -> String? {
        try saveEntry(
            entry, as: FuelEntryRecord.self, expected: expectedBaseUpdatedAt, photo: newReceiptRawData,
            removeReceipt: removeReceipt, payload: { BackupPayload(vehicles: [$0], fuelEntries: [$1]) },
            alongside: { final in try approveFollowing.map { [try approvedNeighbor($0, after: final)] } ?? [] }
        )
    }

    /// Returns the name of the entry's receipt, if it has one.
    @discardableResult
    public func saveServiceEntry(
        _ entry: ServiceEntrySnapshot, expectedBaseUpdatedAt: Date? = nil, newReceiptRawData: Data? = nil,
        removeReceipt: Bool = false
    ) throws -> String? {
        try saveEntry(
            entry, as: ServiceEntryRecord.self, expected: expectedBaseUpdatedAt, photo: newReceiptRawData,
            removeReceipt: removeReceipt, payload: { BackupPayload(vehicles: [$0], serviceEntries: [$1]) }
        )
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
}

// MARK: - Store helpers

extension DataTransferActor {
    /// The newest copy of every record, without photos. Entries whose vehicle has not synced yet are left out.
    func readRecords() throws -> BackupPayload {
        let all = try readAllRecords()
        let ids = Set(all.vehicles.map(\.recordID))
        return BackupPayload(
            vehicles: all.vehicles,
            fuelEntries: all.fuelEntries.filter { ids.contains($0.vehicleID) },
            serviceEntries: all.serviceEntries.filter { ids.contains($0.vehicleID) },
            maintenanceRules: all.maintenanceRules.filter { ids.contains($0.vehicleID) }
        )
    }

    /// The newest copy of every record, including entries whose vehicle has not synced yet.
    func readAllRecords() throws -> BackupPayload {
        BackupPayload(
            vehicles: try modelContext.newest(VehicleRecord.self)
                .sorted { ($0.name, $0.recordID.uuidString) < ($1.name, $1.recordID.uuidString) },
            fuelEntries: try modelContext.newest(FuelEntryRecord.self).sorted(by: FuelEntrySnapshot.isBefore),
            serviceEntries: try modelContext.newest(ServiceEntryRecord.self).sorted {
                ($0.date, $0.createdAt, $0.recordID.uuidString) < ($1.date, $1.createdAt, $1.recordID.uuidString)
            },
            maintenanceRules: try modelContext.newest(MaintenanceRuleRecord.self).sorted {
                ($0.title, $0.recordID.uuidString) < ($1.title, $1.recordID.uuidString)
            }
        )
    }

    func vehicle(_ id: UUID) throws -> VehicleSnapshot {
        guard let vehicle = try modelContext.newest(VehicleRecord.self, id: id) else {
            throw DataTransferError.vehicleNotFound(id)
        }
        return vehicle
    }

    /// Runs the backup checks on new records, so nothing is saved that a backup would later refuse.
    func validate(_ payload: BackupPayload) throws {
        var payload = payload
        let entries: [any ReceiptSnapshot] = payload.fuelEntries + payload.serviceEntries
        for name in entries.compactMap(\.receiptFilename) { payload.receiptBlobs[name] = Data() }
        do {
            _ = try BackupPackageCodec.encode(payload: payload)
        } catch let error as BackupValidationError {
            throw DataTransferError.invalidRecord(error)
        }
    }

    /// - Parameter alongside: Other records that this entry changes. It gets the entry as it will be saved.
    private func saveEntry<Record: VehicleOwnedRecord>(
        _ entry: Record.Snapshot, as type: Record.Type, expected: Date?, photo: Data?, removeReceipt: Bool,
        payload: (VehicleSnapshot, Record.Snapshot) -> BackupPayload,
        alongside: (Record.Snapshot) throws -> [Record.Snapshot] = { _ in [] }
    ) throws -> String? where Record.Snapshot: ReceiptSnapshot {
        let owner = try vehicle(entry.vehicleID)
        let jpeg = try photo.map { try ReceiptImageProcessor.sanitizeAndCompress($0).jpegData }
        let newName = jpeg == nil ? nil : "\(UUID().uuidString).jpg"

        // Everything is checked before any file is written, so a refused edit changes nothing.
        let (edit, saved) = try modelContext.checkVersion(of: entry, as: type, expected: expected)
        let final = if newName != nil || removeReceipt {
            edit.withReceipt(newName, explicitlyRemoved: newName == nil)
        } else {
            // Only `removeReceipt` removes a photo. An entry that arrives without one keeps the saved one.
            edit.withReceipt(
                edit.receiptFilename ?? saved?.receiptFilename,
                explicitlyRemoved: edit.receiptExplicitlyRemoved || saved?.receiptExplicitlyRemoved ?? false
            )
        }
        try validate(payload(owner, final))
        let changes = [final] + (try alongside(final))

        if let jpeg, let newName { try changeReceipt(newName, to: jpeg) }
        do {
            try modelContext.commit { try modelContext.upsertOwned(changes, as: type) }
        } catch {
            if let newName { putBackReceipt(newName, nil) }
            throw error
        }
        pruneOrphanReceipts()
        return final.receiptFilename
    }

    /// The saved entry right after `entry`, with only its lower reading approved.
    private func approvedNeighbor(_ target: RollbackApprovalTarget, after entry: FuelEntrySnapshot) throws -> FuelEntrySnapshot {
        let others = try modelContext.newest(FuelEntryRecord.self)
            .filter { $0.vehicleID == entry.vehicleID && $0.recordID != entry.recordID }
        // The first of the later entries is the one right after this one.
        guard let next = others.filter({ FuelEntrySnapshot.isBefore(entry, $0) }).min(by: FuelEntrySnapshot.isBefore),
              next.recordID == target.recordID, next.updatedAt == target.expectedUpdatedAt, next.odometer < entry.odometer
        else { throw DataTransferError.staleRecord(target.recordID) }
        return next.with(rollbackApproved: true, updatedAt: next.updatedAt.nextVersion())
    }

    /// Nil if the photo is not on this device.
    func receiptIfPresent(_ filename: String) throws -> Data? {
        do {
            return try loadReceiptImageData(filename: filename)
        } catch ReceiptFileError.missingFile, ReceiptFileError.invalidFilename {
            return nil
        }
    }

    /// The only way this store writes or deletes one photo. Nil deletes it.
    func changeReceipt(_ filename: String, to data: Data?) throws {
        if let data {
            try ReceiptFileStore.saveReceipt(jpegData: data, filename: filename, in: writableReceipts)
        } else {
            try ReceiptFileStore.deleteReceipt(filename: filename, in: writableReceipts)
        }
        changedReceipts.insert(filename.lowercased())
    }

    func putBackReceipt(_ filename: String, _ data: Data?) { try? changeReceipt(filename, to: data) }

    /// Every copy counts, including entries still waiting for their vehicle.
    func referencedReceipts() throws -> Set<String> {
        Set(try modelContext.fetchAll(FuelEntryRecord.self).compactMap(\.receiptFilename)
            + modelContext.fetchAll(ServiceEntryRecord.self).compactMap(\.receiptFilename))
    }

    /// Returns how many photos were deleted. A failure only leaves files behind, and the next call tries again.
    /// A temporary store's folder holds only its own photos, so this never reaches anyone else's.
    @discardableResult
    private func pruneOrphanReceipts() -> Int {
        guard let referenced = try? referencedReceipts() else { return 0 }
        return (try? ReceiptFileStore.pruneOrphanReceipts(referencedFilenames: referenced, in: writableReceipts))?.count ?? 0
    }
}
