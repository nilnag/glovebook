import CryptoKit
import Foundation

// MARK: - Errors

public enum BackupValidationError: Error, Sendable, Equatable {
    case unsupportedFormatVersion(Int)
    case missingFile(String)
    case unexpectedFile(String)
    case invalidPath(String)
    case checksumMismatch(path: String, expected: String, actual: String)
    case countMismatch(String)
    case duplicateRecordID(UUID)
    case invalidValue(String)
    case missingReceiptBlob(String)
    /// Merging would mix readings recorded in different units under this vehicle.
    case incompatibleVehicleUnits(UUID)
    case decodingFailed(String)
}

// MARK: - Snapshot records

/// Shared behavior the codec needs from every record type.
fileprivate protocol BackupRecord: Codable, Equatable, Sendable {
    var recordID: UUID { get }
    var updatedAt: Date { get }
    func validate() throws
}

fileprivate protocol ReceiptRecord: BackupRecord {
    var receiptFilename: String? { get set }
    var receiptExplicitlyRemoved: Bool { get }
}

extension KeyedDecodingContainer {
    fileprivate func value<T: Decodable>(_ key: Key) throws -> T { try decode(T.self, forKey: key) }
    fileprivate func optional<T: Decodable>(_ key: Key) throws -> T? { try decodeIfPresent(T.self, forKey: key) }
}

public struct GloveboxSpecs: Sendable, Equatable, Codable {
    public var oilViscosity, oilFilterCode, tirePSIFront, tirePSIRear: String?
    public var wiperSizes, coolantNotes, bulbNotes, licensePlate: String?
    public var vin, customNotes: String?

    public init(
        oilViscosity: String? = nil, oilFilterCode: String? = nil, tirePSIFront: String? = nil,
        tirePSIRear: String? = nil, wiperSizes: String? = nil, coolantNotes: String? = nil,
        bulbNotes: String? = nil, licensePlate: String? = nil, vin: String? = nil, customNotes: String? = nil
    ) {
        (self.oilViscosity, self.oilFilterCode, self.tirePSIFront) = (oilViscosity, oilFilterCode, tirePSIFront)
        (self.tirePSIRear, self.wiperSizes, self.coolantNotes) = (tirePSIRear, wiperSizes, coolantNotes)
        (self.bulbNotes, self.licensePlate, self.vin) = (bulbNotes, licensePlate, vin)
        self.customNotes = customNotes
    }
}

public enum ServiceCategory: String, Sendable, Equatable, Codable, CaseIterable {
    case oilChange, tires, brakes, battery, filters, inspection, fluids, repair, other
}

public struct VehicleSnapshot: Sendable, Equatable, Codable, BackupRecord {
    public let recordID: UUID
    public let name, unitPresetRaw: String
    public let year: Int?
    public let make, model: String?
    public let isBEV: Bool
    public let specs: GloveboxSpecs
    /// A reading typed in on its own, without a fill-up or service. Uses the vehicle's distance unit.
    public let odometerReading: Double?
    public let odometerReadingDate: Date?
    public let updatedAt: Date

    public init(
        recordID: UUID, name: String, year: Int? = nil, make: String? = nil, model: String? = nil,
        isBEV: Bool = false, unitPresetRaw: String, specs: GloveboxSpecs = GloveboxSpecs(),
        odometerReading: Double? = nil, odometerReadingDate: Date? = nil, updatedAt: Date
    ) {
        (self.recordID, self.name, self.year) = (recordID, name, year)
        (self.make, self.model, self.isBEV) = (make, model, isBEV)
        (self.unitPresetRaw, self.specs, self.updatedAt) = (unitPresetRaw, specs, updatedAt)
        (self.odometerReading, self.odometerReadingDate) = (odometerReading, odometerReadingDate)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            recordID: c.value(.recordID), name: c.value(.name), year: c.optional(.year),
            make: c.optional(.make), model: c.optional(.model), isBEV: c.value(.isBEV),
            unitPresetRaw: c.value(.unitPresetRaw), specs: c.value(.specs),
            odometerReading: c.optional(.odometerReading), odometerReadingDate: c.optional(.odometerReadingDate),
            updatedAt: c.value(.updatedAt)
        )
        try validate()
    }

    fileprivate func validate() throws {
        try BackupValueCheck.check(
            "vehicle", dates: ["odometerReadingDate": odometerReadingDate, "updatedAt": updatedAt],
            numbers: ["odometerReading": odometerReading]
        )
        if let odometerReading, odometerReading < 0 { throw BackupValidationError.invalidValue("vehicle.odometerReading") }
        guard try unitPreset().isBEV == isBEV else { throw BackupValidationError.invalidValue("vehicle.isBEV") }
    }

    fileprivate func unitPreset() throws -> UnitPreset {
        guard let preset = UnitPreset(rawValue: unitPresetRaw) else {
            throw BackupValidationError.invalidValue("vehicle.unitPresetRaw")
        }
        return preset
    }
}

public struct FuelEntrySnapshot: Sendable, Equatable, Codable, ReceiptRecord {
    public let recordID, vehicleID: UUID
    public let date, createdAt, updatedAt: Date
    public let odometer, quantity: Double
    public let totalCost: Decimal
    public let isFull, missedPrevious, rollbackApproved: Bool
    public let startSoCPercent, endSoCPercent: Double?
    public let notes: String
    public fileprivate(set) var receiptFilename: String?
    /// True after the owner removed the photo. A missing name alone may only mean the photo is on another device.
    public let receiptExplicitlyRemoved: Bool

    public init(
        recordID: UUID, vehicleID: UUID, date: Date, odometer: Double, quantity: Double, totalCost: Decimal,
        isFull: Bool = true, missedPrevious: Bool = false, rollbackApproved: Bool = false,
        startSoCPercent: Double? = nil, endSoCPercent: Double? = nil, notes: String = "",
        receiptFilename: String? = nil, receiptExplicitlyRemoved: Bool = false, createdAt: Date, updatedAt: Date
    ) {
        (self.recordID, self.vehicleID, self.date) = (recordID, vehicleID, date)
        (self.odometer, self.quantity, self.totalCost) = (odometer, quantity, totalCost)
        (self.isFull, self.missedPrevious, self.rollbackApproved) = (isFull, missedPrevious, rollbackApproved)
        (self.startSoCPercent, self.endSoCPercent, self.notes) = (startSoCPercent, endSoCPercent, notes)
        (self.receiptFilename, self.createdAt, self.updatedAt) = (receiptFilename, createdAt, updatedAt)
        self.receiptExplicitlyRemoved = receiptExplicitlyRemoved && receiptFilename == nil
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            recordID: c.value(.recordID), vehicleID: c.value(.vehicleID), date: c.value(.date),
            odometer: c.value(.odometer), quantity: c.value(.quantity), totalCost: c.value(.totalCost),
            isFull: c.value(.isFull), missedPrevious: c.value(.missedPrevious),
            rollbackApproved: c.value(.rollbackApproved), startSoCPercent: c.optional(.startSoCPercent),
            endSoCPercent: c.optional(.endSoCPercent), notes: c.value(.notes),
            receiptFilename: c.optional(.receiptFilename),
            receiptExplicitlyRemoved: c.optional(.receiptExplicitlyRemoved) ?? false,
            createdAt: c.value(.createdAt), updatedAt: c.value(.updatedAt)
        )
        try validate()
    }

    fileprivate func validate() throws {
        try BackupValueCheck.check(
            "fuelEntry",
            dates: ["date": date, "createdAt": createdAt, "updatedAt": updatedAt],
            numbers: [
                "odometer": odometer, "quantity": quantity,
                "startSoCPercent": startSoCPercent, "endSoCPercent": endSoCPercent,
            ],
            money: ["totalCost": totalCost],
            receipt: receiptFilename
        )
    }
}

public struct ServiceEntrySnapshot: Sendable, Equatable, Codable, ReceiptRecord {
    public let recordID, vehicleID: UUID
    public let date, createdAt, updatedAt: Date
    public let odometer: Double?
    public let category: ServiceCategory
    public let title, notes: String
    public let isDIY: Bool
    public let shopName: String?
    public fileprivate(set) var receiptFilename: String?
    /// True after the owner removed the photo. A missing name alone may only mean the photo is on another device.
    public let receiptExplicitlyRemoved: Bool
    public let partsCost, laborCost, totalCost: Decimal

    public init(
        recordID: UUID, vehicleID: UUID, date: Date, odometer: Double? = nil, category: ServiceCategory,
        title: String, isDIY: Bool = false, shopName: String? = nil, partsCost: Decimal = 0,
        laborCost: Decimal = 0, totalCost: Decimal, notes: String = "", receiptFilename: String? = nil,
        receiptExplicitlyRemoved: Bool = false, createdAt: Date, updatedAt: Date
    ) {
        (self.recordID, self.vehicleID, self.date) = (recordID, vehicleID, date)
        (self.odometer, self.category, self.title) = (odometer, category, title)
        (self.isDIY, self.shopName, self.partsCost) = (isDIY, shopName, partsCost)
        (self.laborCost, self.totalCost, self.notes) = (laborCost, totalCost, notes)
        (self.receiptFilename, self.createdAt, self.updatedAt) = (receiptFilename, createdAt, updatedAt)
        self.receiptExplicitlyRemoved = receiptExplicitlyRemoved && receiptFilename == nil
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            recordID: c.value(.recordID), vehicleID: c.value(.vehicleID), date: c.value(.date),
            odometer: c.optional(.odometer), category: c.value(.category), title: c.value(.title),
            isDIY: c.value(.isDIY), shopName: c.optional(.shopName), partsCost: c.value(.partsCost),
            laborCost: c.value(.laborCost), totalCost: c.value(.totalCost), notes: c.value(.notes),
            receiptFilename: c.optional(.receiptFilename),
            receiptExplicitlyRemoved: c.optional(.receiptExplicitlyRemoved) ?? false,
            createdAt: c.value(.createdAt), updatedAt: c.value(.updatedAt)
        )
        try validate()
    }

    fileprivate func validate() throws {
        try BackupValueCheck.check(
            "serviceEntry",
            dates: ["date": date, "createdAt": createdAt, "updatedAt": updatedAt],
            numbers: ["odometer": odometer],
            money: ["partsCost": partsCost, "laborCost": laborCost, "totalCost": totalCost],
            receipt: receiptFilename
        )
    }
}

public struct MaintenanceRuleSnapshot: Sendable, Equatable, Codable, BackupRecord {
    public let recordID, vehicleID: UUID
    public let title: String
    public let intervalMonths: Int?
    public let intervalDistance, lastServiceOdometer: Double?
    public let lastServiceDate: Date?
    public let updatedAt: Date

    public init(
        recordID: UUID, vehicleID: UUID, title: String, intervalMonths: Int? = nil,
        intervalDistance: Double? = nil, lastServiceDate: Date? = nil, lastServiceOdometer: Double? = nil,
        updatedAt: Date
    ) {
        (self.recordID, self.vehicleID, self.title) = (recordID, vehicleID, title)
        (self.intervalMonths, self.intervalDistance) = (intervalMonths, intervalDistance)
        self.lastServiceDate = lastServiceDate
        (self.lastServiceOdometer, self.updatedAt) = (lastServiceOdometer, updatedAt)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            recordID: c.value(.recordID), vehicleID: c.value(.vehicleID), title: c.value(.title),
            intervalMonths: c.optional(.intervalMonths), intervalDistance: c.optional(.intervalDistance),
            lastServiceDate: c.optional(.lastServiceDate),
            lastServiceOdometer: c.optional(.lastServiceOdometer), updatedAt: c.value(.updatedAt)
        )
        try validate()
    }

    fileprivate func validate() throws {
        try BackupValueCheck.check(
            "maintenanceRule",
            dates: ["lastServiceDate": lastServiceDate, "updatedAt": updatedAt],
            numbers: ["intervalDistance": intervalDistance, "lastServiceOdometer": lastServiceOdometer]
        )
    }
}

// MARK: - Package types

public struct BackupPayload: Sendable, Equatable, Codable {
    public var vehicles: [VehicleSnapshot]
    public var fuelEntries: [FuelEntrySnapshot]
    public var serviceEntries: [ServiceEntrySnapshot]
    public var maintenanceRules: [MaintenanceRuleSnapshot]
    /// JPEG bytes keyed by bare receipt filename (no `receipts/` prefix).
    public var receiptBlobs: [String: Data]

    public init(
        vehicles: [VehicleSnapshot] = [], fuelEntries: [FuelEntrySnapshot] = [],
        serviceEntries: [ServiceEntrySnapshot] = [], maintenanceRules: [MaintenanceRuleSnapshot] = [],
        receiptBlobs: [String: Data] = [:]
    ) {
        self.vehicles = vehicles
        self.fuelEntries = fuelEntries
        self.serviceEntries = serviceEntries
        self.maintenanceRules = maintenanceRules
        self.receiptBlobs = receiptBlobs
    }

    fileprivate var referencedReceipts: Set<String> {
        Set(fuelEntries.compactMap(\.receiptFilename) + serviceEntries.compactMap(\.receiptFilename))
    }
}

public struct BackupManifest: Sendable, Equatable, Codable {
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let exportedAt: Date
    public let vehicleCount, fuelEntryCount, serviceEntryCount, maintenanceRuleCount, receiptCount: Int
    public let sha256ByRelativePath: [String: String]
}

public struct SerializedBackupPackage: Sendable, Equatable {
    public let manifest: BackupManifest
    /// File contents keyed by path relative to the package root.
    public let files: [String: Data]
}

public enum BackupMergeStrategy: String, Sendable, Equatable {
    case mergeByRecordID, replaceAll
}

// MARK: - Codec

public enum BackupPackageCodec: Sendable {
    private static let manifestPath = "manifest.json"
    private static let vehiclesPath = "vehicles.json"
    private static let fuelPath = "fuel_entries.json"
    private static let servicePath = "service_entries.json"
    private static let rulesPath = "maintenance_rules.json"
    private static let csvPath = "records.csv"
    private static let receiptsPrefix = "receipts/"
    private static let requiredPaths = [vehiclesPath, fuelPath, servicePath, rulesPath, csvPath]

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Accepts only bare ASCII `[A-Za-z0-9._-]+.jpg` names: no path parts, no `..`, no leading dot.
    public static func isValidReceiptFilename(_ name: String) -> Bool {
        name.utf8.count <= 128 && !name.contains("..")
            && name.range(of: #"\A[A-Za-z0-9_-][A-Za-z0-9._-]*\.jpg\z"#, options: .regularExpression) != nil
    }

    public static func encode(payload: BackupPayload, exportedAt: Date = Date()) throws -> SerializedBackupPackage {
        try BackupValueCheck.date(exportedAt, "manifest.exportedAt")
        try validate(payload)

        let encoder = makeEncoder()
        var files: [String: Data] = [
            vehiclesPath: try encoder.encode(payload.vehicles),
            fuelPath: try encoder.encode(payload.fuelEntries),
            servicePath: try encoder.encode(payload.serviceEntries),
            rulesPath: try encoder.encode(payload.maintenanceRules),
            csvPath: makeRecordsCSV(payload),
        ]
        for (name, blob) in payload.receiptBlobs { files[receiptsPrefix + name] = blob }

        let manifest = BackupManifest(
            formatVersion: BackupManifest.currentFormatVersion, exportedAt: exportedAt,
            vehicleCount: payload.vehicles.count, fuelEntryCount: payload.fuelEntries.count,
            serviceEntryCount: payload.serviceEntries.count, maintenanceRuleCount: payload.maintenanceRules.count,
            receiptCount: payload.receiptBlobs.count,
            sha256ByRelativePath: files.mapValues(sha256Hex)
        )
        files[manifestPath] = try encoder.encode(manifest)
        return SerializedBackupPackage(manifest: manifest, files: files)
    }

    public static func decode(files: [String: Data]) throws -> (manifest: BackupManifest, payload: BackupPayload) {
        for path in files.keys.sorted() { try checkPath(path) }
        guard let manifestData = files[manifestPath] else { throw BackupValidationError.missingFile(manifestPath) }
        let manifest = try decodeManifest(manifestData)
        try verifyContents(of: files, against: manifest)

        var receiptBlobs: [String: Data] = [:]
        for (path, data) in files where path.hasPrefix(receiptsPrefix) {
            receiptBlobs[String(path.dropFirst(receiptsPrefix.count))] = data
        }
        try rejectCaseCollisions(in: receiptBlobs)
        let payload = BackupPayload(
            vehicles: try decodeRecords(vehiclesPath, in: files),
            fuelEntries: try decodeRecords(fuelPath, in: files),
            serviceEntries: try decodeRecords(servicePath, in: files),
            maintenanceRules: try decodeRecords(rulesPath, in: files),
            receiptBlobs: receiptBlobs
        )

        let counts = [
            ("vehicles", manifest.vehicleCount, payload.vehicles.count),
            ("fuelEntries", manifest.fuelEntryCount, payload.fuelEntries.count),
            ("serviceEntries", manifest.serviceEntryCount, payload.serviceEntries.count),
            ("maintenanceRules", manifest.maintenanceRuleCount, payload.maintenanceRules.count),
            ("receipts", manifest.receiptCount, payload.receiptBlobs.count),
        ]
        for (label, expected, actual) in counts where expected != actual {
            throw BackupValidationError.countMismatch("\(label): expected \(expected), found \(actual)")
        }
        try validate(payload)
        return (manifest, payload)
    }

    /// Reads the manifest on its own. It does not check the files that the manifest lists.
    public static func decodeManifest(_ data: Data) throws -> BackupManifest {
        // Read the version alone first, so a newer layout reports its version instead of a decoding error.
        let version = try decodeJSON(VersionProbe.self, from: data, path: manifestPath).formatVersion
        guard version == BackupManifest.currentFormatVersion else {
            throw BackupValidationError.unsupportedFormatVersion(version)
        }
        let manifest = try decodeJSON(BackupManifest.self, from: data, path: manifestPath)
        try BackupValueCheck.date(manifest.exportedAt, "manifest.exportedAt")
        return manifest
    }

    /// Both inputs should already be validated. Merging keeps the newer `updatedAt`; incoming wins ties.
    /// An incoming image that shares a name with a different kept image (or a reserved unavailable receipt name)
    /// is renamed case-insensitively, so neither is lost or aliased.
    /// A newer incoming entry without a photo keeps the existing photo, unless it was removed on purpose.
    /// Throws `incompatibleVehicleUnits` if a merge would mix readings in different units.
    public static func applyRestore(
        existing: BackupPayload,
        incoming: BackupPayload,
        strategy: BackupMergeStrategy,
        reservedReceiptNames: Set<String> = []
    ) throws -> BackupPayload {
        switch strategy {
        case .replaceAll:
            var result = incoming
            let referenced = incoming.referencedReceipts
            result.receiptBlobs = incoming.receiptBlobs.filter { referenced.contains($0.key) }
            return result

        case .mergeByRecordID:
            let vehicles = Merged(existing.vehicles, incoming.vehicles)
            var fuel = Merged(existing.fuelEntries, incoming.fuelEntries)
            var service = Merged(existing.serviceEntries, incoming.serviceEntries)
            let rules = Merged(existing.maintenanceRules, incoming.maintenanceRules)
            fuel.keepUnavailableReceipts(of: existing.fuelEntries)
            service.keepUnavailableReceipts(of: existing.serviceEntries)

            let incomingVehicles = Dictionary(incoming.vehicles.map { ($0.recordID, $0) }) { $1 }
            for old in existing.vehicles {
                guard let new = incomingVehicles[old.recordID] else { continue }
                let (oldUnits, newUnits) = (try old.unitPreset(), try new.unitPreset())
                // Odometers and service intervals depend only on the distance unit. Fuel also needs its quantity unit.
                let distanceChanged = oldUnits.distanceUnit != newUnits.distanceUnit
                let fuelUnitsChanged = distanceChanged || oldUnits.quantityUnit != newUnits.quantityUnit
                    || old.isBEV != new.isBEV
                let (id, losing) = (old.recordID, !vehicles.incomingIDs.contains(old.recordID))
                let mixesFuel = fuelUnitsChanged && fuel.contains(fromIncoming: losing) { $0.vehicleID == id }
                let mixesDistance = distanceChanged && (
                    service.contains(fromIncoming: losing) { $0.vehicleID == id && $0.odometer != nil }
                        || rules.contains(fromIncoming: losing) {
                            $0.vehicleID == id && ($0.intervalDistance ?? $0.lastServiceOdometer) != nil
                        }
                )
                if mixesFuel || mixesDistance { throw BackupValidationError.incompatibleVehicleUnits(id) }
            }

            // Existing records claim their names first, and any unavailable local/hidden receipt names
            // stay reserved case-insensitively so an incoming record can never replace or alias them.
            var linker = ReceiptLinker(reservedNames: reservedReceiptNames)
            for fromIncoming in [false, true] {
                let own = fromIncoming ? incoming.receiptBlobs : existing.receiptBlobs
                let other = fromIncoming ? existing.receiptBlobs : incoming.receiptBlobs
                linker.relink(&fuel, fromIncoming: fromIncoming) { own[$0] ?? other[$0] }
                linker.relink(&service, fromIncoming: fromIncoming) { own[$0] ?? other[$0] }
            }
            return BackupPayload(
                vehicles: vehicles.records, fuelEntries: fuel.records, serviceEntries: service.records,
                maintenanceRules: rules.records, receiptBlobs: linker.blobs
            )
        }
    }

    // MARK: Validation

    private static func checkPath(_ path: String) throws {
        if path == manifestPath || requiredPaths.contains(path) { return }
        if path.hasPrefix(receiptsPrefix), isValidReceiptFilename(String(path.dropFirst(receiptsPrefix.count))) {
            return
        }
        // Compare bytes, not Characters: a combining mark after "/" would hide it from a Character search.
        let unsafe = path.isEmpty || path.contains("..") || path.utf8.contains { byte in
            byte == UInt8(ascii: "/") || byte == UInt8(ascii: "\\") || byte == 0
        }
        throw unsafe ? BackupValidationError.invalidPath(path) : BackupValidationError.unexpectedFile(path)
    }

    private static func verifyContents(of files: [String: Data], against manifest: BackupManifest) throws {
        for path in requiredPaths where files[path] == nil { throw BackupValidationError.missingFile(path) }
        let checksums = manifest.sha256ByRelativePath
        for path in checksums.keys.sorted() {
            try checkPath(path)
            guard path != manifestPath else { throw BackupValidationError.invalidPath(path) }
            guard files[path] != nil else { throw BackupValidationError.missingFile(path) }
        }
        for (path, data) in files.sorted(by: { $0.key < $1.key }) where path != manifestPath {
            // A file the manifest does not list was added after export.
            guard let expected = checksums[path] else { throw BackupValidationError.unexpectedFile(path) }
            let actual = sha256Hex(data)
            guard actual == expected else {
                throw BackupValidationError.checksumMismatch(path: path, expected: expected, actual: actual)
            }
        }
    }

    private static func validate(_ payload: BackupPayload) throws {
        try validate(records: payload.vehicles)
        try validate(records: payload.fuelEntries)
        try validate(records: payload.serviceEntries)
        try validate(records: payload.maintenanceRules)
        let vehicleIDs = Set(payload.vehicles.map(\.recordID))
        for entry in payload.fuelEntries {
            guard vehicleIDs.contains(entry.vehicleID) else {
                throw BackupValidationError.invalidValue("fuelEntry references missing vehicle \(entry.vehicleID)")
            }
            guard entry.odometer >= 0, entry.quantity > 0, entry.totalCost >= 0 else {
                throw BackupValidationError.invalidValue("fuelEntry contains out-of-range numeric value")
            }
            if let s = entry.startSoCPercent, !(0...100).contains(s) {
                throw BackupValidationError.invalidValue("fuelEntry startSoCPercent out of 0...100")
            }
            if let e = entry.endSoCPercent, !(0...100).contains(e) {
                throw BackupValidationError.invalidValue("fuelEntry endSoCPercent out of 0...100")
            }
        }
        for entry in payload.serviceEntries {
            guard vehicleIDs.contains(entry.vehicleID) else {
                throw BackupValidationError.invalidValue("serviceEntry references missing vehicle \(entry.vehicleID)")
            }
            if let odo = entry.odometer, odo < 0 {
                throw BackupValidationError.invalidValue("serviceEntry odometer must be non-negative")
            }
            guard entry.partsCost >= 0, entry.laborCost >= 0, entry.totalCost >= 0 else {
                throw BackupValidationError.invalidValue("serviceEntry costs must be non-negative")
            }
        }
        for rule in payload.maintenanceRules {
            guard vehicleIDs.contains(rule.vehicleID) else {
                throw BackupValidationError.invalidValue("maintenanceRule references missing vehicle \(rule.vehicleID)")
            }
            let maximumMonths = MaintenanceReminderEvaluator.maximumIntervalMonths
            if let m = rule.intervalMonths, !(1...maximumMonths).contains(m) {
                throw BackupValidationError.invalidValue("maintenanceRule intervalMonths out of 1...\(maximumMonths)")
            }
            if let d = rule.intervalDistance, d <= 0 {
                throw BackupValidationError.invalidValue("maintenanceRule intervalDistance must be positive")
            }
            if let odo = rule.lastServiceOdometer, odo < 0 {
                throw BackupValidationError.invalidValue("maintenanceRule lastServiceOdometer must be non-negative")
            }
        }
        for name in payload.receiptBlobs.keys.sorted() { try BackupValueCheck.receiptFilename(name) }
        try rejectCaseCollisions(in: payload.receiptBlobs)
        for name in payload.referencedReceipts.sorted() where payload.receiptBlobs[name] == nil {
            throw BackupValidationError.missingReceiptBlob(name)
        }
    }

    /// `a.jpg` and `A.jpg` are one file on a default macOS volume, so one image would replace the other.
    private static func rejectCaseCollisions(in receiptBlobs: [String: Data]) throws {
        var seenLowercased = Set<String>()
        for name in receiptBlobs.keys.sorted() where !seenLowercased.insert(name.lowercased()).inserted {
            throw BackupValidationError.invalidPath(name)
        }
    }

    private static func validate<Record: BackupRecord>(records: [Record]) throws {
        var seen = Set<UUID>()
        for record in records {
            guard seen.insert(record.recordID).inserted else {
                throw BackupValidationError.duplicateRecordID(record.recordID)
            }
            try record.validate()
        }
    }

    // MARK: Merge

    private struct Merged<Record: BackupRecord> {
        var records: [Record] = []
        /// Records whose surviving copy came from the incoming payload.
        private(set) var incomingIDs = Set<UUID>()
        /// Incoming records that still use the existing copy's photo.
        private var keptReceiptIDs = Set<UUID>()

        init(_ existing: [Record], _ incoming: [Record]) {
            var indexByID: [UUID: Int] = [:]
            for (batch, isIncoming) in [(existing, false), (incoming, true)] {
                for record in batch {
                    if let index = indexByID[record.recordID] {
                        guard record.updatedAt >= records[index].updatedAt else { continue }
                        records[index] = record
                    } else {
                        indexByID[record.recordID] = records.count
                        records.append(record)
                    }
                    if isIncoming { incomingIDs.insert(record.recordID) }
                }
            }
        }

        mutating func keepUnavailableReceipts(of existing: [Record]) where Record: ReceiptRecord {
            let names = Dictionary(existing.map { ($0.recordID, $0.receiptFilename) }) { $1 }
            for (index, record) in records.enumerated() where incomingIDs.contains(record.recordID) {
                guard record.receiptFilename == nil, !record.receiptExplicitlyRemoved,
                      let name = names[record.recordID] ?? nil else { continue }
                records[index].receiptFilename = name
                keptReceiptIDs.insert(record.recordID)
            }
        }

        func takesIncomingReceipt(_ id: UUID) -> Bool { incomingIDs.contains(id) && !keptReceiptIDs.contains(id) }

        func contains(fromIncoming: Bool, where matches: (Record) -> Bool) -> Bool {
            records.contains { incomingIDs.contains($0.recordID) == fromIncoming && matches($0) }
        }
    }

    /// Gives each distinct receipt image its own filename, ignoring case. Identical images share one file,
    /// while reserved names from unavailable local/hidden records are never handed out to incoming blobs.
    private struct ReceiptLinker {
        private(set) var blobs: [String: Data] = [:]
        private var claimedNames: [String: String] = [:]
        private let reservedLowercased: Set<String>

        init(reservedNames: Set<String> = []) {
            self.reservedLowercased = Set(reservedNames.map { $0.lowercased() })
        }

        mutating func relink<Record: ReceiptRecord>(
            _ merged: inout Merged<Record>, fromIncoming: Bool, blob: (String) -> Data?
        ) {
            let order = merged.records.indices
                .filter { merged.takesIncomingReceipt(merged.records[$0].recordID) == fromIncoming }
                .sorted { merged.records[$0].recordID.uuidString < merged.records[$1].recordID.uuidString }
            for index in order {
                // Validated payloads always have the image; otherwise `encode` reports it as missing.
                guard let name = merged.records[index].receiptFilename, let data = blob(name) else { continue }
                merged.records[index].receiptFilename = claim(name, data)
            }
        }

        private mutating func claim(_ name: String, _ data: Data) -> String {
            var (candidate, attempt) = (name, 0)
            while true {
                let lower = candidate.lowercased()
                if let owner = claimedNames[lower] {
                    if blobs[owner] == data { return owner }
                } else if !reservedLowercased.contains(lower) {
                    claimedNames[lower] = candidate
                    blobs[candidate] = data
                    return candidate
                }
                attempt += 1
                candidate = Self.deterministicRenamedReceipt(original: name, blob: data, attempt: attempt)
            }
        }

        /// `scan.jpg` becomes `scan-<hash>.jpg`, then `scan-<hash>-2.jpg`, always within 128 bytes.
        private static func deterministicRenamedReceipt(original: String, blob: Data, attempt: Int) -> String {
            let suffix = "-\(sha256Hex(blob).prefix(8))" + (attempt > 1 ? "-\(attempt)" : "") + ".jpg"
            return original.dropLast(".jpg".count).prefix(128 - suffix.count) + suffix
        }
    }

    // MARK: JSON

    private struct VersionProbe: Decodable { let formatVersion: Int }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(BackupTimestamp.string(from: date))
        }
        return encoder
    }

    private static func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data, path: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let date = BackupTimestamp.date(from: try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date")
            }
            return date
        }
        do {
            return try decoder.decode(type, from: data)
        } catch let error as BackupValidationError {
            throw error
        } catch {
            throw BackupValidationError.decodingFailed(path)
        }
    }

    private static func decodeRecords<R: BackupRecord>(_ path: String, in files: [String: Data]) throws -> [R] {
        guard let data = files[path] else { throw BackupValidationError.missingFile(path) }
        return try decodeJSON([R].self, from: data, path: path)
    }

    // MARK: CSV

    /// Spreadsheet copy for people to read. Restore uses the JSON files, never this one.
    private static func makeRecordsCSV(_ payload: BackupPayload) -> Data {
        let columns = [
            "record_type", "record_id", "vehicle_id", "vehicle_name", "date", "odometer", "quantity",
            "total_cost", "full_fill", "missed_previous", "rollback_approved", "start_soc_percent",
            "end_soc_percent", "category", "title", "diy", "shop_name", "parts_cost", "labor_cost",
            "interval_months", "interval_distance", "year", "make", "model", "units", "notes", "receipt_filename",
        ]
        let names = Dictionary(payload.vehicles.map { ($0.recordID, $0.name) }, uniquingKeysWith: { first, _ in first })
        var rows: [[String: String]] = []
        func addRow(_ type: String, _ id: UUID, vehicle: UUID, _ values: [String: String?]) {
            var row = values.compactMapValues { $0 }
            row["record_type"] = type
            row["record_id"] = id.uuidString
            row["vehicle_id"] = vehicle.uuidString
            row["vehicle_name"] = names[vehicle]
            rows.append(row)
        }
        for v in payload.vehicles {
            addRow("vehicle", v.recordID, vehicle: v.recordID, [
                "year": v.year.map { String($0) }, "make": v.make, "model": v.model,
                "units": v.unitPresetRaw, "notes": v.specs.customNotes, "odometer": v.odometerReading.map(plain),
                "date": v.odometerReadingDate.map(BackupTimestamp.string(from:)),
            ])
        }
        for f in payload.fuelEntries {
            addRow("fuel", f.recordID, vehicle: f.vehicleID, [
                "date": BackupTimestamp.string(from: f.date), "odometer": plain(f.odometer),
                "quantity": plain(f.quantity), "total_cost": f.totalCost.description, "full_fill": String(f.isFull),
                "missed_previous": String(f.missedPrevious), "rollback_approved": String(f.rollbackApproved),
                "start_soc_percent": f.startSoCPercent.map(plain), "end_soc_percent": f.endSoCPercent.map(plain),
                "notes": f.notes, "receipt_filename": f.receiptFilename,
            ])
        }
        for s in payload.serviceEntries {
            addRow("service", s.recordID, vehicle: s.vehicleID, [
                "date": BackupTimestamp.string(from: s.date), "odometer": s.odometer.map(plain),
                "category": s.category.rawValue, "title": s.title, "diy": String(s.isDIY), "shop_name": s.shopName,
                "parts_cost": s.partsCost.description, "labor_cost": s.laborCost.description,
                "total_cost": s.totalCost.description, "notes": s.notes, "receipt_filename": s.receiptFilename,
            ])
        }
        for r in payload.maintenanceRules {
            addRow("maintenance_rule", r.recordID, vehicle: r.vehicleID, [
                "date": r.lastServiceDate.map(BackupTimestamp.string(from:)), "title": r.title,
                "odometer": r.lastServiceOdometer.map(plain), "interval_months": r.intervalMonths.map { String($0) },
                "interval_distance": r.intervalDistance.map(plain),
            ])
        }
        let matrix = rows.map { row in columns.map { row[$0] ?? "" } }
        return Data(CSVEngine.serialize(headers: columns, rows: matrix, neutralizeFormulas: true).utf8)
    }

    private static func plain(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}

// MARK: - Value helpers

private enum BackupValueCheck {
    static func check(
        _ record: String, dates: KeyValuePairs<String, Date?>, numbers: KeyValuePairs<String, Double?> = [:],
        money: KeyValuePairs<String, Decimal> = [:], receipt: String? = nil
    ) throws {
        for (field, value) in dates { try date(value, "\(record).\(field)") }
        for case let (field, value?) in numbers where !value.isFinite {
            throw BackupValidationError.invalidValue("\(record).\(field)")
        }
        for (field, value) in money where value.isNaN {
            throw BackupValidationError.invalidValue("\(record).\(field)")
        }
        try receiptFilename(receipt)
    }

    /// Also rejects dates ISO-8601's four-digit year cannot hold; NaN fails the range test too.
    static func date(_ value: Date?, _ label: String) throws {
        if let value, !BackupTimestamp.supportedRange.contains(value.timeIntervalSinceReferenceDate) {
            throw BackupValidationError.invalidValue(label)
        }
    }

    static func receiptFilename(_ name: String?) throws {
        if let name, !BackupPackageCodec.isValidReceiptFilename(name) { throw BackupValidationError.invalidPath(name) }
    }
}

/// ISO-8601 UTC with up to nine fraction digits. Foundation's own `.iso8601` strategy drops
/// fractions, which would lose edits made within one second when merging by `updatedAt`.
private enum BackupTimestamp {
    /// `Date.distantPast` up to, but not including, 10000-01-01T00:00:00Z.
    static let supportedRange = Date.distantPast.timeIntervalSinceReferenceDate..<252_423_993_600

    static func string(from date: Date) -> String {
        let interval = date.timeIntervalSinceReferenceDate
        var seconds = interval.rounded(.down)
        var nanoseconds = Int(((interval - seconds) * 1e9).rounded())
        if nanoseconds == 1_000_000_000 {
            seconds += 1
            nanoseconds = 0
        }
        let base = Date(timeIntervalSinceReferenceDate: seconds).formatted(.iso8601)
        return nanoseconds > 0 ? base.dropLast() + "." + String(format: "%09d", nanoseconds) + "Z" : base
    }

    static func date(from text: String) -> Date? {
        guard text.hasSuffix("Z") else { return nil }
        let parts = text.dropLast().split(separator: ".", omittingEmptySubsequences: false)
        guard let first = parts.first, parts.count <= 2 else { return nil }
        let base = first + "Z"
        // Formatting back must match, so lenient parses such as trailing text are refused.
        guard let whole = try? Date(String(base), strategy: .iso8601), whole.formatted(.iso8601) == base else {
            return nil
        }
        guard parts.count == 2 else { return whole }
        let digits = parts[1]
        guard (1...9).contains(digits.count), digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let nanoseconds = Double(digits + String(repeating: "0", count: 9 - digits.count))
        else { return nil }
        return Date(timeIntervalSinceReferenceDate: whole.timeIntervalSinceReferenceDate + nanoseconds / 1e9)
    }
}
