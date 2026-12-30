import Foundation
import GlovebookCore
import SwiftData

// Rules for every stored property, so that private iCloud sync can work later without a migration:
// each one is optional or has a default, none is unique, and every relationship is optional with an inverse.
// Money is stored as decimal text, so amounts never pass through floating point in the database or in iCloud.

/// What the store needs from every plain snapshot.
protocol RecordSnapshot: Codable, Equatable, Sendable {
    var recordID: UUID { get }
    var updatedAt: Date { get }
    func with(updatedAt: Date) -> Self
}

extension Date {
    /// The time for an edit of a version saved at this time. It is always later, even if this device's clock is behind.
    func nextVersion() -> Date { max(Date(), addingTimeInterval(0.001)) }
}

protocol VehicleOwnedSnapshot: RecordSnapshot {
    var vehicleID: UUID { get }
}

protocol ReceiptSnapshot: VehicleOwnedSnapshot {
    var receiptFilename: String? { get }
    var receiptExplicitlyRemoved: Bool { get }
    /// Without `explicitlyRemoved`, a nil name means the photo is only unavailable here.
    func withReceipt(_ filename: String?, explicitlyRemoved: Bool) -> Self
}

extension Array where Element: RecordSnapshot {
    /// Records that are new here or differ from the ones in `existing`.
    func changed(since existing: [Element]) -> [Element] {
        let old = Dictionary(existing.map { ($0.recordID, $0) }) { first, _ in first }
        return filter { old[$0.recordID] != $0 }
    }
}

extension Array where Element: ReceiptSnapshot {
    /// Puts back the names of photos that are on another device. Photos removed on purpose stay removed.
    func keepingUnavailableReceipts(of saved: [Element]) -> [Element] {
        let names = Dictionary(saved.map { ($0.recordID, $0.receiptFilename) }) { first, _ in first }
        return map { entry in
            guard entry.receiptFilename == nil, !entry.receiptExplicitlyRemoved,
                  let name = names[entry.recordID] ?? nil else { return entry }
            return entry.withReceipt(name, explicitlyRemoved: false)
        }
    }
}

/// A stored record that can be read as, and updated from, one plain snapshot.
protocol SnapshotRecord: PersistentModel {
    associatedtype Snapshot: RecordSnapshot
    var recordID: UUID { get }
    init(snapshot: Snapshot)
    /// Copies everything except `recordID`, which never changes.
    func apply(_ snapshot: Snapshot)
    func toSnapshot() -> Snapshot
}

/// A record that belongs to one vehicle. `vehicleID` is kept as well as the link, because iCloud can deliver
/// a record before its vehicle.
protocol VehicleOwnedRecord: SnapshotRecord where Snapshot: VehicleOwnedSnapshot {
    var vehicleID: UUID { get }
    var vehicle: VehicleRecord? { get set }
}

@Model
public final class VehicleRecord {
    public private(set) var recordID: UUID = UUID()
    public var name: String = ""
    public var year: Int?
    public var make: String?
    public var modelName: String?
    public var unitPresetRaw: String = "usMPG"
    public var oilViscosity: String?
    public var oilFilterCode: String?
    public var tirePSIFront: String?
    public var tirePSIRear: String?
    public var wiperSizes: String?
    public var coolantNotes: String?
    public var bulbNotes: String?
    public var licensePlate: String?
    public var vin: String?
    public var customNotes: String?
    public var odometerReading: Double?
    public var odometerReadingDate: Date?
    public var updatedAt: Date = Date.distantPast

    @Relationship(deleteRule: .cascade, inverse: \FuelEntryRecord.vehicle)
    public var fuelEntries: [FuelEntryRecord]?
    @Relationship(deleteRule: .cascade, inverse: \ServiceEntryRecord.vehicle)
    public var serviceEntries: [ServiceEntryRecord]?
    @Relationship(deleteRule: .cascade, inverse: \MaintenanceRuleRecord.vehicle)
    public var maintenanceRules: [MaintenanceRuleRecord]?

    public init(snapshot: VehicleSnapshot) {
        recordID = snapshot.recordID
        apply(snapshot)
    }

    public func apply(_ snapshot: VehicleSnapshot) {
        name = snapshot.name
        year = snapshot.year
        make = snapshot.make
        modelName = snapshot.model
        unitPresetRaw = snapshot.unitPresetRaw
        oilViscosity = snapshot.specs.oilViscosity
        oilFilterCode = snapshot.specs.oilFilterCode
        tirePSIFront = snapshot.specs.tirePSIFront
        tirePSIRear = snapshot.specs.tirePSIRear
        wiperSizes = snapshot.specs.wiperSizes
        coolantNotes = snapshot.specs.coolantNotes
        bulbNotes = snapshot.specs.bulbNotes
        licensePlate = snapshot.specs.licensePlate
        vin = snapshot.specs.vin
        customNotes = snapshot.specs.customNotes
        odometerReading = snapshot.odometerReading
        odometerReadingDate = snapshot.odometerReadingDate
        updatedAt = snapshot.updatedAt
    }

    /// An unknown unit preset, such as one from a newer app version, reads as US units.
    public func toSnapshot() -> VehicleSnapshot {
        let units = UnitPreset(rawValue: unitPresetRaw) ?? .usMPG
        return VehicleSnapshot(
            recordID: recordID, name: name, year: year, make: make, model: modelName, isBEV: units.isBEV,
            unitPresetRaw: units.rawValue,
            specs: GloveboxSpecs(
                oilViscosity: oilViscosity, oilFilterCode: oilFilterCode, tirePSIFront: tirePSIFront,
                tirePSIRear: tirePSIRear, wiperSizes: wiperSizes, coolantNotes: coolantNotes, bulbNotes: bulbNotes,
                licensePlate: licensePlate, vin: vin, customNotes: customNotes
            ),
            odometerReading: odometerReading, odometerReadingDate: odometerReadingDate, updatedAt: updatedAt
        )
    }
}

@Model
public final class FuelEntryRecord {
    public private(set) var recordID: UUID = UUID()
    public var vehicleID: UUID = UUID()
    public var vehicle: VehicleRecord?
    public var date: Date = Date.distantPast
    public var odometer: Double = 0
    public var quantity: Double = 0
    public var totalCostText: String = "0"
    public var isFull: Bool = true
    public var missedPrevious: Bool = false
    public var rollbackApproved: Bool = false
    public var startSoCPercent: Double?
    public var endSoCPercent: Double?
    public var notes: String = ""
    public var receiptFilename: String?
    public var receiptExplicitlyRemoved: Bool = false
    public var createdAt: Date = Date.distantPast
    public var updatedAt: Date = Date.distantPast

    public init(snapshot: FuelEntrySnapshot) {
        recordID = snapshot.recordID
        apply(snapshot)
    }

    public func apply(_ snapshot: FuelEntrySnapshot) {
        vehicleID = snapshot.vehicleID
        date = snapshot.date
        odometer = snapshot.odometer
        quantity = snapshot.quantity
        totalCostText = StoredMoney.text(snapshot.totalCost)
        isFull = snapshot.isFull
        missedPrevious = snapshot.missedPrevious
        rollbackApproved = snapshot.rollbackApproved
        startSoCPercent = snapshot.startSoCPercent
        endSoCPercent = snapshot.endSoCPercent
        notes = snapshot.notes
        receiptFilename = snapshot.receiptFilename
        receiptExplicitlyRemoved = snapshot.receiptExplicitlyRemoved
        createdAt = snapshot.createdAt
        updatedAt = snapshot.updatedAt
    }

    public func toSnapshot() -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer, quantity: quantity,
            totalCost: StoredMoney.value(totalCostText), isFull: isFull, missedPrevious: missedPrevious,
            rollbackApproved: rollbackApproved, startSoCPercent: startSoCPercent, endSoCPercent: endSoCPercent,
            notes: notes, receiptFilename: receiptFilename, receiptExplicitlyRemoved: receiptExplicitlyRemoved,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}

@Model
public final class ServiceEntryRecord {
    public private(set) var recordID: UUID = UUID()
    public var vehicleID: UUID = UUID()
    public var vehicle: VehicleRecord?
    public var date: Date = Date.distantPast
    public var odometer: Double?
    public var categoryRaw: String = "other"
    public var title: String = ""
    public var isDIY: Bool = false
    public var shopName: String?
    public var partsCostText: String = "0"
    public var laborCostText: String = "0"
    public var totalCostText: String = "0"
    public var notes: String = ""
    public var receiptFilename: String?
    public var receiptExplicitlyRemoved: Bool = false
    public var createdAt: Date = Date.distantPast
    public var updatedAt: Date = Date.distantPast

    public init(snapshot: ServiceEntrySnapshot) {
        recordID = snapshot.recordID
        apply(snapshot)
    }

    public func apply(_ snapshot: ServiceEntrySnapshot) {
        vehicleID = snapshot.vehicleID
        date = snapshot.date
        odometer = snapshot.odometer
        categoryRaw = snapshot.category.rawValue
        title = snapshot.title
        isDIY = snapshot.isDIY
        shopName = snapshot.shopName
        partsCostText = StoredMoney.text(snapshot.partsCost)
        laborCostText = StoredMoney.text(snapshot.laborCost)
        totalCostText = StoredMoney.text(snapshot.totalCost)
        notes = snapshot.notes
        receiptFilename = snapshot.receiptFilename
        receiptExplicitlyRemoved = snapshot.receiptExplicitlyRemoved
        createdAt = snapshot.createdAt
        updatedAt = snapshot.updatedAt
    }

    /// An unknown category, such as one from a newer app version, reads as `other`.
    public func toSnapshot() -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer,
            category: ServiceCategory(rawValue: categoryRaw) ?? .other, title: title, isDIY: isDIY,
            shopName: shopName, partsCost: StoredMoney.value(partsCostText),
            laborCost: StoredMoney.value(laborCostText), totalCost: StoredMoney.value(totalCostText), notes: notes,
            receiptFilename: receiptFilename, receiptExplicitlyRemoved: receiptExplicitlyRemoved,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}

@Model
public final class MaintenanceRuleRecord {
    public private(set) var recordID: UUID = UUID()
    public var vehicleID: UUID = UUID()
    public var vehicle: VehicleRecord?
    public var title: String = ""
    public var intervalMonths: Int?
    public var intervalDistance: Double?
    public var lastServiceDate: Date?
    public var lastServiceOdometer: Double?
    public var updatedAt: Date = Date.distantPast

    public init(snapshot: MaintenanceRuleSnapshot) {
        recordID = snapshot.recordID
        apply(snapshot)
    }

    public func apply(_ snapshot: MaintenanceRuleSnapshot) {
        vehicleID = snapshot.vehicleID
        title = snapshot.title
        intervalMonths = snapshot.intervalMonths
        intervalDistance = snapshot.intervalDistance
        lastServiceDate = snapshot.lastServiceDate
        lastServiceOdometer = snapshot.lastServiceOdometer
        updatedAt = snapshot.updatedAt
    }

    public func toSnapshot() -> MaintenanceRuleSnapshot {
        MaintenanceRuleSnapshot(
            recordID: recordID, vehicleID: vehicleID, title: title, intervalMonths: intervalMonths,
            intervalDistance: intervalDistance, lastServiceDate: lastServiceDate,
            lastServiceOdometer: lastServiceOdometer, updatedAt: updatedAt
        )
    }
}

extension VehicleRecord: SnapshotRecord {}
extension FuelEntryRecord: VehicleOwnedRecord {}
extension ServiceEntryRecord: VehicleOwnedRecord {}
extension MaintenanceRuleRecord: VehicleOwnedRecord {}

extension VehicleSnapshot: RecordSnapshot {
    func with(updatedAt: Date) -> VehicleSnapshot {
        VehicleSnapshot(
            recordID: recordID, name: name, year: year, make: make, model: model, isBEV: isBEV, unitPresetRaw: unitPresetRaw,
            specs: specs, odometerReading: odometerReading, odometerReadingDate: odometerReadingDate, updatedAt: updatedAt
        )
    }
}

extension MaintenanceRuleSnapshot: VehicleOwnedSnapshot {
    func with(updatedAt: Date) -> MaintenanceRuleSnapshot {
        MaintenanceRuleSnapshot(
            recordID: recordID, vehicleID: vehicleID, title: title, intervalMonths: intervalMonths,
            intervalDistance: intervalDistance, lastServiceDate: lastServiceDate,
            lastServiceOdometer: lastServiceOdometer, updatedAt: updatedAt
        )
    }
}

extension FuelEntrySnapshot: ReceiptSnapshot {
    /// The same order the calculators use: date, odometer, creation time, then ID.
    static func isBefore(_ left: FuelEntrySnapshot, _ right: FuelEntrySnapshot) -> Bool {
        (left.date, left.odometer, left.createdAt, left.recordID.uuidString)
            < (right.date, right.odometer, right.createdAt, right.recordID.uuidString)
    }

    func with(updatedAt: Date) -> FuelEntrySnapshot { with(rollbackApproved: rollbackApproved, updatedAt: updatedAt) }

    func with(rollbackApproved: Bool, updatedAt: Date) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer, quantity: quantity,
            totalCost: totalCost, isFull: isFull, missedPrevious: missedPrevious, rollbackApproved: rollbackApproved,
            startSoCPercent: startSoCPercent, endSoCPercent: endSoCPercent, notes: notes, receiptFilename: receiptFilename,
            receiptExplicitlyRemoved: receiptExplicitlyRemoved, createdAt: createdAt, updatedAt: updatedAt
        )
    }

    func withReceipt(_ filename: String?, explicitlyRemoved: Bool) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer, quantity: quantity,
            totalCost: totalCost, isFull: isFull, missedPrevious: missedPrevious, rollbackApproved: rollbackApproved,
            startSoCPercent: startSoCPercent, endSoCPercent: endSoCPercent, notes: notes, receiptFilename: filename,
            receiptExplicitlyRemoved: explicitlyRemoved, createdAt: createdAt, updatedAt: updatedAt
        )
    }
}

extension ServiceEntrySnapshot: ReceiptSnapshot {
    func with(updatedAt: Date) -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer, category: category, title: title,
            isDIY: isDIY, shopName: shopName, partsCost: partsCost, laborCost: laborCost, totalCost: totalCost,
            notes: notes, receiptFilename: receiptFilename, receiptExplicitlyRemoved: receiptExplicitlyRemoved,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }

    func withReceipt(_ filename: String?, explicitlyRemoved: Bool) -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer, category: category, title: title,
            isDIY: isDIY, shopName: shopName, partsCost: partsCost, laborCost: laborCost, totalCost: totalCost,
            notes: notes, receiptFilename: filename, receiptExplicitlyRemoved: explicitlyRemoved,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}

/// Reading and writing records that may exist in more than one copy. See `DataTransferActor`.
extension ModelContext {
    /// Saves every change, or undoes them all.
    func commit(_ changes: () throws -> Void) throws {
        do {
            try changes()
            try save()
        } catch {
            rollback()
            throw error
        }
    }

    /// Global winning copy per `recordID`. Filter only after calling this, so a stale copy cannot shadow a newer one.
    func newest<Record: SnapshotRecord>(_ type: Record.Type) throws -> [Record.Snapshot] {
        newest(from: try fetchAll(type))
    }

    /// Global winning copy for one `recordID`. Filtering by `recordID` first is safe because winners are keyed by it.
    func newest<Record: SnapshotRecord>(_ type: Record.Type, id: UUID) throws -> Record.Snapshot? {
        newest(from: try fetchAll(type).filter { $0.recordID == id }).first
    }

    /// Copies with the same time are compared by content, so every device picks the same one.
    private func newest<Record: SnapshotRecord>(from records: [Record]) -> [Record.Snapshot] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func content(_ snapshot: Record.Snapshot) -> String {
            (try? encoder.encode(snapshot)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        var best: [UUID: Record.Snapshot] = [:]
        for snapshot in records.map({ $0.toSnapshot() }) {
            if let current = best[snapshot.recordID] {
                let isNewer = snapshot.updatedAt == current.updatedAt
                    ? content(snapshot) > content(current) : snapshot.updatedAt > current.updatedAt
                guard isNewer else { continue }
            }
            best[snapshot.recordID] = snapshot
        }
        return Array(best.values)
    }

    /// Returns the edit as it should be saved, and the saved version it replaces. Throws if saving would undo a change
    /// the user has not seen, because saving writes to every copy.
    /// - Parameter expected: The version the edit started from. The saved one must still be exactly that one, and only
    ///   then is the edit given a later time. Without it, the edit must be at least as new as the saved one.
    func checkVersion<Record: SnapshotRecord>(
        of edit: Record.Snapshot, as type: Record.Type, expected: Date?
    ) throws -> (edit: Record.Snapshot, saved: Record.Snapshot?) {
        let saved = try newest(type, id: edit.recordID)
        guard let expected else {
            if let saved, edit.updatedAt < saved.updatedAt { throw DataTransferError.staleRecord(edit.recordID) }
            return (edit, saved)
        }
        // A missing record was deleted. Saving the edit would bring it back.
        guard let saved, saved.updatedAt == expected else { throw DataTransferError.staleRecord(edit.recordID) }
        return (edit.with(updatedAt: saved.updatedAt.nextVersion()), saved)
    }

    func fetchAll<Record: PersistentModel>(_ type: Record.Type) throws -> [Record] {
        try fetch(FetchDescriptor<Record>())
    }

    func upsert<Record: SnapshotRecord>(
        _ snapshots: [Record.Snapshot], as type: Record.Type, link: (Record, Record.Snapshot) -> Void = { _, _ in }
    ) throws {
        guard !snapshots.isEmpty else { return }
        let saved = Dictionary(grouping: try fetchAll(type), by: \.recordID)
        for snapshot in snapshots {
            var copies = saved[snapshot.recordID] ?? []
            copies.forEach { $0.apply(snapshot) }
            if copies.isEmpty {
                copies = [Record(snapshot: snapshot)]
                copies.forEach { insert($0) }
            }
            copies.forEach { link($0, snapshot) }
        }
    }

    func upsertOwned<Record: VehicleOwnedRecord>(
        _ snapshots: [Record.Snapshot], as type: Record.Type
    ) throws {
        let vehicles = Dictionary(try fetchAll(VehicleRecord.self).map { ($0.recordID, $0) }) { first, _ in first }
        try upsert(snapshots, as: type) { record, snapshot in
            if record.vehicle?.recordID != snapshot.vehicleID { record.vehicle = vehicles[snapshot.vehicleID] }
        }
    }

    func deleteAll<Record: PersistentModel>(_ type: Record.Type, where matches: (Record) -> Bool) throws {
        try fetchAll(type).filter(matches).forEach { delete($0) }
    }

    func deleteAll<Record: SnapshotRecord>(_ type: Record.Type, except kept: [Record.Snapshot]) throws {
        let ids = Set(kept.map(\.recordID))
        try deleteAll(type) { !ids.contains($0.recordID) }
    }
}

/// Exact decimal text with a period, whatever the device's region.
private enum StoredMoney {
    static let locale = Locale(identifier: "en_US_POSIX")

    static func text(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).description(withLocale: locale) }
    static func value(_ text: String) -> Decimal { Decimal(string: text, locale: locale) ?? 0 }
}

public enum GlovebookModelContainerFactory {
    /// Personal and open-source builds leave iCloud out, because it needs a paid developer account.
    public static var isICloudBuildEnabled: Bool {
        #if ENABLE_ICLOUD
        true
        #else
        false
        #endif
    }

    /// Both sync settings open the same local file, so turning sync on or off keeps every record.
    /// The database is always chosen here, because SwiftData would otherwise turn sync on by itself.
    public static func makeContainer(
        iCloudEnabled: Bool, bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "local.nilnag.glovebook.app",
        inMemory: Bool = false
    ) throws -> ModelContainer {
        #if ENABLE_ICLOUD
        let syncs = iCloudEnabled && !inMemory
        let database: ModelConfiguration.CloudKitDatabase = syncs ? .private("iCloud.\(bundleIdentifier)") : .none
        #else
        let database = ModelConfiguration.CloudKitDatabase.none
        #endif
        let schema = Schema([
            VehicleRecord.self, FuelEntryRecord.self, ServiceEntryRecord.self, MaintenanceRuleRecord.self,
        ])
        let configuration = ModelConfiguration(
            "Glovebook", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: database
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
