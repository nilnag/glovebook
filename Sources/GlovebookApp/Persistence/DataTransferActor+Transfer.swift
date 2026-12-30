import Foundation
import GlovebookCore
import GlovebookServices
import SwiftData

/// Everything that moves records in or out of the app: CSV files, backups, and the resale binder.
extension DataTransferActor {
    // MARK: CSV

    /// The largest CSV file to open. Ten thousand fill-ups take about 1 MB.
    static let maximumCSVBytes = 16 * 1024 * 1024

    /// Reads UTF-8, UTF-16 with a byte order mark, or Windows text.
    public func readCSVText(at url: URL) throws -> String {
        let limit = Self.maximumCSVBytes
        let data = try coordinatedRead(at: url) { readableURL in
            let handle = try FileHandle(forReadingFrom: readableURL)
            defer { try? handle.close() }
            return try handle.read(upToCount: limit + 1) ?? Data()
        }
        guard data.count <= limit else {
            throw BackupDirectoryError.fileTooLarge(path: url.lastPathComponent, bytes: data.count, maximum: limit)
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) { return text }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    public func importFuelRows(_ rows: [CSVFuelRow], intoVehicleID vehicleID: UUID) throws -> Int {
        try importFuelRowsWithReport(rows, intoVehicleID: vehicleID).importedCount
    }

    /// Adds every row or none. Rows keep their receipt names even if the photos are not on this device yet.
    public func importFuelRowsWithReport(
        _ rows: [CSVFuelRow], intoVehicleID vehicleID: UUID
    ) throws -> CSVImportPersistenceResult {
        let owner = try vehicle(vehicleID)
        // `a.jpg` and `A.jpg` can be one file, and a backup refuses to hold both, so the first spelling wins.
        var spelling = Dictionary(try referencedReceipts().map { ($0.lowercased(), $0) }) { min($0, $1) }
        var names = Set<String>()
        let now = Date()
        let entries = rows.enumerated().map { index, row in
            let name = row.receiptFilename.map { written in
                let known = spelling[written.lowercased()] ?? written
                spelling[written.lowercased()] = known
                names.insert(known)
                return known
            }
            return FuelEntrySnapshot(
                recordID: UUID(), vehicleID: vehicleID, date: row.date, odometer: row.odometer, quantity: row.quantity,
                totalCost: row.totalCost, isFull: row.isFull, missedPrevious: row.missedPrevious, notes: row.notes,
                receiptFilename: name,
                // A tiny step keeps the file's order for rows that share a date and odometer.
                createdAt: now.addingTimeInterval(Double(index) / 1_000), updatedAt: now
            )
        }
        try validate(BackupPayload(vehicles: [owner], fuelEntries: entries))
        let unresolved = try names.filter { try receiptIfPresent($0) == nil }
        try modelContext.commit { try modelContext.upsertOwned(entries, as: FuelEntryRecord.self) }
        return CSVImportPersistenceResult(importedCount: entries.count, unresolvedReceiptCount: unresolved.count)
    }

    public func exportFuelCSV(vehicleID: UUID) throws -> String {
        _ = try vehicle(vehicleID)
        let rows = try readRecords().fuelEntries.filter { $0.vehicleID == vehicleID }.map {
            CSVFuelRow(
                date: $0.date, odometer: $0.odometer, quantity: $0.quantity, totalCost: $0.totalCost,
                isFull: $0.isFull, missedPrevious: $0.missedPrevious, notes: $0.notes, receiptFilename: $0.receiptFilename
            )
        }
        // The app imports dates without a time as local ones, so an entry at midnight UTC must keep its time.
        return CSVEngine.exportFuelCSV(rows, alwaysIncludesTime: true)
    }

    // MARK: Resale binder

    /// Pass the clock and thresholds that the rest of the app shows, so both agree on what is due.
    public func renderResaleBinderPDF(
        vehicleID: UUID, options: ResaleBinderOptions = ResaleBinderOptions(), generatedAt: Date = Date(),
        thresholds: ReminderThresholds = ReminderThresholds()
    ) throws -> Data {
        let vehicle = try vehicle(vehicleID)
        let records = try readRecords()
        let services = records.serviceEntries.filter { $0.vehicleID == vehicleID }
        var blobs: [String: Data] = [:]
        if options.includeReceiptThumbnails {
            for name in services.compactMap(\.receiptFilename) { blobs[name] = try receiptIfPresent(name) }
        }
        return try ResaleBinderPDFRenderer.render(
            input: ResaleBinderInput(
                vehicle: vehicle, fuelEntries: records.fuelEntries, serviceEntries: services,
                maintenanceRules: records.maintenanceRules, receiptBlobs: blobs, generatedAt: generatedAt,
                reminderThresholds: thresholds
            ),
            options: options
        )
    }

    // MARK: Backup export

    /// Photos do not sync, so one added on another device may be missing here. Its entry is exported without the
    /// photo, because a backup that names a missing file could not be restored.
    public func exportStoreToPayload() throws -> BackupPayload {
        try attachingReceipts(to: readRecords()).payload
    }

    public func exportBackupPackage(exportedAt: Date = Date()) throws -> SerializedBackupPackage {
        try exportBackupWithReport(exportedAt: exportedAt).package
    }

    /// Also counts the photos that had to be left out, so the owner can be told before saving the file.
    public func exportBackupWithReport(exportedAt: Date = Date()) throws -> ExportBackupResult {
        let (payload, missing) = try attachingReceipts(to: readRecords())
        return ExportBackupResult(
            package: try BackupPackageCodec.encode(payload: payload, exportedAt: exportedAt),
            missingReceiptCount: missing.count
        )
    }

    private func attachingReceipts(to records: BackupPayload) throws -> (payload: BackupPayload, missing: Set<String>) {
        var payload = records
        var blobs: [String: Data] = [:]
        var missing = Set<String>()
        func attach<Entry: ReceiptSnapshot>(_ entry: Entry) throws -> Entry {
            guard let name = entry.receiptFilename, blobs[name] == nil else { return entry }
            guard let data = try receiptIfPresent(name) else {
                missing.insert(name)
                // Not marked as removed, so merging this backup never deletes the photo somewhere else.
                return entry.withReceipt(nil, explicitlyRemoved: false)
            }
            blobs[name] = data
            return entry
        }
        payload.fuelEntries = try payload.fuelEntries.map(attach)
        payload.serviceEntries = try payload.serviceEntries.map(attach)
        payload.receiptBlobs = blobs
        return (payload, missing)
    }

    // MARK: Backup restore

    /// Reads and checks a backup without changing anything.
    public func inspectBackupPackage(at url: URL) throws -> BackupPreviewSummary {
        do {
            let (manifest, payload) = try coordinatedRead(at: url) { try BackupDirectoryStore.readPackage(from: $0) }
            return BackupPreviewSummary(manifest: manifest, payload: payload)
        } catch BackupDirectoryError.validation(let error) {
            throw error
        }
    }

    /// Checks every photo and the combined result first, then saves images, then records. Any failure puts both back.
    public func restoreBackup(incoming: BackupPayload, strategy: BackupMergeStrategy) throws -> StoreSnapshot {
        var incoming = incoming
        for (name, data) in incoming.receiptBlobs {
            // A checksum shows only that a photo is unchanged, not that its location was ever removed.
            incoming.receiptBlobs[name] = try autoreleasepool { try ReceiptImageProcessor.preparedForStorage(data) }
        }
        _ = try BackupPackageCodec.encode(payload: incoming)
        let all = try readAllRecords()
        let existing = strategy == .replaceAll ? all : try attachingReceipts(to: all).payload
        var merged = try BackupPackageCodec.applyRestore(existing: existing, incoming: incoming, strategy: strategy)
        _ = try BackupPackageCodec.encode(payload: visibleRecords(in: merged))

        var blobs = merged.receiptBlobs
        if strategy == .mergeByRecordID {
            merged.fuelEntries = merged.fuelEntries.keepingUnavailableReceipts(of: all.fuelEntries)
            merged.serviceEntries = merged.serviceEntries.keepingUnavailableReceipts(of: all.serviceEntries)
            // A kept entry may be missing its photo on this device. Use the backup's copy if it has one.
            for name in try referencedReceipts() where blobs[name] == nil {
                if try receiptIfPresent(name) == nil { blobs[name] = incoming.receiptBlobs[name] }
            }
        }
        var replaced: [(name: String, data: Data?)] = []
        do {
            for (name, data) in blobs.sorted(by: { $0.key < $1.key }) {
                let current = try receiptIfPresent(name)
                guard current != data else { continue }
                replaced.append((name, current))
                try changeReceipt(name, to: data)
            }
            try modelContext.commit {
                let isReplace = strategy == .replaceAll
                // Only changed records are written on merge, so unchanged records do not re-sync and hidden winners stay untouched.
                try modelContext.upsert(isReplace ? merged.vehicles : merged.vehicles.changed(since: all.vehicles), as: VehicleRecord.self)
                try modelContext.upsertOwned(isReplace ? merged.fuelEntries : merged.fuelEntries.changed(since: all.fuelEntries), as: FuelEntryRecord.self)
                try modelContext.upsertOwned(
                    isReplace ? merged.serviceEntries : merged.serviceEntries.changed(since: all.serviceEntries), as: ServiceEntryRecord.self
                )
                try modelContext.upsertOwned(
                    isReplace ? merged.maintenanceRules : merged.maintenanceRules.changed(since: all.maintenanceRules), as: MaintenanceRuleRecord.self
                )
                guard isReplace else { return }
                try modelContext.deleteAll(FuelEntryRecord.self, except: merged.fuelEntries)
                try modelContext.deleteAll(ServiceEntryRecord.self, except: merged.serviceEntries)
                try modelContext.deleteAll(MaintenanceRuleRecord.self, except: merged.maintenanceRules)
                try modelContext.deleteAll(VehicleRecord.self, except: merged.vehicles)
            }
        } catch {
            for (name, data) in replaced { putBackReceipt(name, data) }
            throw error
        }
        return try loadSnapshot()
    }

    /// Records whose vehicle is present, with only their receipts, for full backup validation.
    private func visibleRecords(in payload: BackupPayload) -> BackupPayload {
        let ids = Set(payload.vehicles.map(\.recordID))
        let fuel = payload.fuelEntries.filter { ids.contains($0.vehicleID) }
        let service = payload.serviceEntries.filter { ids.contains($0.vehicleID) }
        let rules = payload.maintenanceRules.filter { ids.contains($0.vehicleID) }
        let names = Set(fuel.compactMap(\.receiptFilename) + service.compactMap(\.receiptFilename))
        return BackupPayload(
            vehicles: payload.vehicles, fuelEntries: fuel, serviceEntries: service, maintenanceRules: rules,
            receiptBlobs: payload.receiptBlobs.filter { names.contains($0.key) }
        )
    }

    // MARK: File access

    /// Asks for access to a file outside the app. Coordinating makes iCloud Drive download it before it is read.
    private func coordinatedRead<Output>(at url: URL, _ read: (URL) throws -> Output) throws -> Output {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Output, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
            result = Result { try read(readableURL) }
        }
        guard let result else { throw coordinationError ?? CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
