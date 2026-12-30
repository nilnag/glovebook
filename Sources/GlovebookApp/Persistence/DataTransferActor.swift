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
/// This spells out what `@ModelActor` generates, because the macro cannot set up `receiptsDirectory`.
public actor DataTransferActor: ModelActor {
    public nonisolated let modelContainer: ModelContainer
    public nonisolated let modelExecutor: any ModelExecutor
    let receiptsDirectory: URL
    /// Receipts written by this actor. A temporary store may only clean up these.
    private var ownReceipts: Set<String> = []
    /// Lowercased names of files that were here before a temporary store opened. It must never delete them.
    private let preexistingFiles: Set<String>

    public init(modelContainer: ModelContainer, receiptsDirectory: URL) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false // Every change is saved, or undone, as one step.
        self.modelContainer = modelContainer
        modelExecutor = DefaultSerialModelExecutor(modelContext: context)
        self.receiptsDirectory = receiptsDirectory
        let isTemporary = modelContainer.configurations.contains(where: \.isStoredInMemoryOnly)
        let files = isTemporary ? try? FileManager.default.contentsOfDirectory(atPath: receiptsDirectory.path) : nil
        preexistingFiles = Set((files ?? []).map { $0.lowercased() })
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
        try ReceiptFileStore.loadReceipt(filename: filename, in: receiptsDirectory)
    }

    // MARK: Saving

    public func saveVehicle(_ vehicle: VehicleSnapshot) throws {
        try validate(BackupPayload(vehicles: [vehicle]))
        try modelContext.rejectStale([vehicle], as: VehicleRecord.self)
        try modelContext.commit { try modelContext.upsert([vehicle], as: VehicleRecord.self) }
    }

    public func saveMaintenanceRule(_ rule: MaintenanceRuleSnapshot) throws {
        try validate(BackupPayload(vehicles: [vehicle(rule.vehicleID)], maintenanceRules: [rule]))
        try modelContext.rejectStale([rule], as: MaintenanceRuleRecord.self)
        try modelContext.commit { try modelContext.upsertOwned([rule], as: MaintenanceRuleRecord.self) }
    }

    /// Returns the name of the entry's receipt, if it has one.
    @discardableResult
    public func saveFuelEntry(
        _ entry: FuelEntrySnapshot, newReceiptRawData: Data? = nil, removeReceipt: Bool = false
    ) throws -> String? {
        try saveFuelEntries([entry], primaryNewReceiptRawData: newReceiptRawData, primaryRemoveReceipt: removeReceipt)
    }

    /// Saves every entry or none, such as an edit together with the next entry whose rollback it approves.
    /// The receipt arguments apply to the first entry. Returns the name of that entry's receipt, if it has one.
    @discardableResult
    public func saveFuelEntries(
        _ entries: [FuelEntrySnapshot], primaryNewReceiptRawData: Data? = nil, primaryRemoveReceipt: Bool = false
    ) throws -> String? {
        try saveEntries(
            entries, as: FuelEntryRecord.self, photo: primaryNewReceiptRawData, removeReceipt: primaryRemoveReceipt
        ) { BackupPayload(vehicles: $0, fuelEntries: $1) }
    }

    /// Returns the name of the entry's receipt, if it has one.
    @discardableResult
    public func saveServiceEntry(
        _ entry: ServiceEntrySnapshot, newReceiptRawData: Data? = nil, removeReceipt: Bool = false
    ) throws -> String? {
        try saveEntries([entry], as: ServiceEntryRecord.self, photo: newReceiptRawData, removeReceipt: removeReceipt) {
            BackupPayload(vehicles: $0, serviceEntries: $1)
        }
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

    func vehicle(_ id: UUID) throws -> VehicleSnapshot {
        guard let vehicle = try modelContext.newest(VehicleRecord.self, where: { $0.recordID == id }).first else {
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

    private func saveEntries<Record: VehicleOwnedRecord>(
        _ entries: [Record.Snapshot], as type: Record.Type, photo: Data?, removeReceipt: Bool,
        payload: ([VehicleSnapshot], [Record.Snapshot]) -> BackupPayload
    ) throws -> String? where Record.Snapshot: ReceiptSnapshot {
        guard let primary = entries.first else { return nil }
        let owners = try Set(entries.map(\.vehicleID)).map(vehicle)
        // Checked before any file is written, so a refused edit changes nothing.
        try modelContext.rejectStale(entries, as: type)

        let ids = Set(entries.map(\.recordID))
        let saved = Dictionary(
            try modelContext.newest(type) { ids.contains($0.recordID) }.map { ($0.recordID, $0) }
        ) { first, _ in first }
        let jpeg = try photo.map { try ReceiptImageProcessor.sanitizeAndCompress($0).jpegData }
        let newName = jpeg == nil ? nil : "\(UUID().uuidString).jpg"
        var final = entries.map { entry in
            // Only `removeReceipt` removes a photo. An entry that arrives without one keeps the saved one.
            let old = saved[entry.recordID]
            return entry.withReceipt(
                entry.receiptFilename ?? old?.receiptFilename,
                explicitlyRemoved: entry.receiptExplicitlyRemoved || old?.receiptExplicitlyRemoved ?? false
            )
        }
        if newName != nil || removeReceipt {
            final[0] = primary.withReceipt(newName, explicitlyRemoved: newName == nil)
        }
        try validate(payload(owners, final))

        if let jpeg, let newName {
            try ReceiptFileStore.saveReceipt(jpegData: jpeg, filename: newName, in: receiptsDirectory)
            ownReceipts.insert(newName)
        }
        do {
            try modelContext.commit { try modelContext.upsertOwned(final, as: type) }
        } catch {
            if let newName { putBackReceipt(newName, nil) }
            throw error
        }
        pruneOrphanReceipts()
        return final[0].receiptFilename
    }

    /// Nil if the photo is not on this device.
    func receiptIfPresent(_ filename: String) throws -> Data? {
        do {
            return try ReceiptFileStore.loadReceipt(filename: filename, in: receiptsDirectory)
        } catch ReceiptFileError.missingFile, ReceiptFileError.invalidFilename {
            return nil
        }
    }

    func putBackReceipt(_ filename: String, _ data: Data?) {
        if let data {
            try? ReceiptFileStore.saveReceipt(jpegData: data, filename: filename, in: receiptsDirectory)
        } else {
            try? ReceiptFileStore.deleteReceipt(filename: filename, in: receiptsDirectory)
        }
    }

    /// Lets a temporary store clean up these files later, unless they were here before it opened.
    func claimReceipts(_ names: [String]) {
        ownReceipts.formUnion(names.filter { !preexistingFiles.contains($0.lowercased()) })
    }

    /// Every copy counts, including entries still waiting for their vehicle.
    func referencedReceipts() throws -> Set<String> {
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
