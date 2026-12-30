import CoreGraphics
import Foundation
import GlovebookCore
import GlovebookServices
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import GlovebookPersistence

/// Runs the real store offline: temporary folders, no iCloud, and never the app's own database.
final class GlovebookPersistenceTests: XCTestCase {
    private let t = Date(timeIntervalSinceReferenceDate: 819_000_000)
    private let vehicleID = UUID()
    private var root = URL(fileURLWithPath: "/")
    private var receipts: URL { root.appendingPathComponent("receipts", isDirectory: true) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlovebookPersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: receipts, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    // MARK: Merging backups

    func testMergeKeepsAPhotoTheOtherDeviceDidNotHave() async throws {
        let photo = try cleanPhoto()
        for offset in [0.0, 60] { // The other device's copy is equally new, or has a newer edit.
            let store = try makeStore("keep-\(offset)")
            _ = try await store.actor.restoreBackup(incoming: payload(
                fuel: [fuel(receipt: "a.jpg")], services: [service(receipt: "b.jpg")], blobs: ["a.jpg": photo, "b.jpg": photo]
            ), strategy: .replaceAll)
            let incoming = payload(
                fuel: [fuel(notes: "edited", updatedAt: t + offset)],
                services: [service(notes: "edited", updatedAt: t + offset)]
            )
            let merged = try await store.actor.restoreBackup(incoming: incoming, strategy: .mergeByRecordID)
            XCTAssertEqual(merged.fuelEntries.map(\.notes) + merged.serviceEntries.map(\.notes), ["edited", "edited"])
            XCTAssertEqual(merged.fuelEntries.map(\.updatedAt), [t + offset])
            for name in [merged.fuelEntries.first?.receiptFilename, merged.serviceEntries.first?.receiptFilename] {
                XCTAssertEqual(try store.bytes(XCTUnwrap(name)), photo)
            }
        }
    }

    func testMergeDeletesAPhotoOnlyWhenANewEnoughEditRemovedIt() async throws {
        let photo = try cleanPhoto()
        for (offset, remaining) in [(60.0, [String]()), (0, []), (-60, ["a.jpg"])] {
            let store = try makeStore("remove-\(offset)")
            _ = try await store.actor.restoreBackup(
                incoming: payload(fuel: [fuel(receipt: "a.jpg")], blobs: ["a.jpg": photo]), strategy: .replaceAll
            )
            let removal = payload(fuel: [fuel(removed: true, updatedAt: t + offset)])
            let merged = try await store.actor.restoreBackup(incoming: removal, strategy: .mergeByRecordID)
            XCTAssertEqual(merged.fuelEntries.compactMap(\.receiptFilename), remaining, "\(offset)")
            XCTAssertEqual(merged.fuelEntries.map(\.receiptExplicitlyRemoved), [offset >= 0], "\(offset)")
            XCTAssertEqual(try store.files(), remaining, "\(offset)")
        }
    }

    func testKeptPhotoIsNotMixedUpWithAnotherIncomingPhotoOfTheSameName() async throws {
        let (mine, theirs) = (try cleanPhoto(), try cleanPhoto(width: 50))
        let store = try makeStore()
        _ = try await store.actor.restoreBackup(
            incoming: payload(fuel: [fuel(receipt: "scan.jpg")], blobs: ["scan.jpg": mine]), strategy: .replaceAll
        )
        let other = fuel(id: UUID(), odometer: 2_000, receipt: "scan.jpg", updatedAt: t + 60)
        let merged = try await store.actor.restoreBackup(
            incoming: payload(fuel: [fuel(updatedAt: t + 60), other], blobs: ["scan.jpg": theirs]),
            strategy: .mergeByRecordID
        )
        XCTAssertEqual(merged.fuelEntries.first?.receiptFilename, "scan.jpg")
        XCTAssertEqual(try store.bytes("scan.jpg"), mine)
        XCTAssertEqual(try store.bytes(XCTUnwrap(merged.fuelEntries.last?.receiptFilename)), theirs)
    }

    func testBackupFromADeviceWithoutPhotosIsCountedAndSafeToMergeBack() async throws {
        let photo = try cleanPhoto()
        let first = try makeStore("first"), second = try makeStore("second")
        let original = payload(
            fuel: [fuel(receipt: "a.jpg")], services: [service(receipt: "a.jpg")], blobs: ["a.jpg": photo]
        )
        _ = try await first.actor.restoreBackup(incoming: original, strategy: .replaceAll)
        _ = try await second.actor.restoreBackup(incoming: original, strategy: .replaceAll)
        // iCloud brings records to a second device, but not photos.
        try FileManager.default.removeItem(at: second.folder.appendingPathComponent("a.jpg"))
        try await second.actor.saveFuelEntry(fuel(notes: "edited", updatedAt: t + 60))

        let report = try await second.actor.exportBackupWithReport(exportedAt: t)
        XCTAssertEqual(report.missingReceiptCount, 1, "Two entries share the one missing photo")
        XCTAssertEqual(report.package.manifest.receiptCount, 0)
        let decoded = try BackupPackageCodec.decode(files: report.package.files).payload
        XCTAssertEqual(decoded.fuelEntries.map(\.receiptExplicitlyRemoved), [false])

        let merged = try await first.actor.restoreBackup(incoming: decoded, strategy: .mergeByRecordID)
        XCTAssertEqual(merged.fuelEntries.map(\.notes), ["edited"])
        XCTAssertEqual(merged.fuelEntries.map(\.receiptFilename), ["a.jpg"])
        XCTAssertEqual(try first.bytes("a.jpg"), photo)

        // Merging where the photo is missing keeps the name, so the photo can still arrive later.
        let again = try await second.actor.restoreBackup(incoming: decoded, strategy: .mergeByRecordID)
        XCTAssertEqual(again.fuelEntries.map(\.receiptFilename), ["a.jpg"])
        let healed = try await second.actor.restoreBackup(incoming: original, strategy: .mergeByRecordID)
        XCTAssertEqual(healed.fuelEntries.map(\.notes), ["edited"])
        XCTAssertEqual(try second.bytes("a.jpg"), photo)
    }

    // MARK: Photos in backups

    func testRestoreCleansPrivatePhotosAndKeepsCleanOnesIdentical() async throws {
        let clean = try cleanPhoto()
        let tagged = try photo(metadata: ["{GPS}": ["Latitude": 37.33, "LatitudeRef": "N"], "{TIFF}": ["Artist": "Jane"]])
        XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(tagged))
        for strategy in [BackupMergeStrategy.mergeByRecordID, .replaceAll] {
            let store = try makeStore(strategy.rawValue)
            let package = try BackupPackageCodec.encode(payload: payload(
                fuel: [fuel(receipt: "tagged.jpg")], services: [service(receipt: "clean.jpg")],
                blobs: ["tagged.jpg": tagged, "clean.jpg": clean]
            ))
            let incoming = try BackupPackageCodec.decode(files: package.files).payload
            for _ in 0..<2 { // Restoring the same backup again must not add copies.
                let restored = try await store.actor.restoreBackup(incoming: incoming, strategy: strategy)
                XCTAssertEqual(restored.fuelEntries.map(\.receiptFilename), ["tagged.jpg"])
                XCTAssertEqual(try store.files(), ["clean.jpg", "tagged.jpg"])
            }
            XCTAssertEqual(try store.bytes("clean.jpg"), clean)
            let cleaned = try store.bytes("tagged.jpg")
            XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(cleaned))
            XCTAssertNil(cleaned.range(of: Data("Jane".utf8)))
            let exported = try await store.actor.exportBackupPackage()
            XCTAssertEqual(exported.files["receipts/tagged.jpg"], cleaned)
        }
    }

    func testRestoreRefusesDamagedPhotosBeforeChangingAnything() async throws {
        let clean = try cleanPhoto()
        let store = try makeStore()
        let original = payload(fuel: [fuel(receipt: "a.jpg")], blobs: ["a.jpg": clean])
        let before = try await store.actor.restoreBackup(incoming: original, strategy: .replaceAll)
        let tooLarge = clean + Data(count: BackupDirectoryStore.maximumFileBytes)
        for bad in [Data("not a photo".utf8), Data(), clean.prefix(clean.count / 2), tooLarge] {
            for strategy in [BackupMergeStrategy.mergeByRecordID, .replaceAll] {
                // `0.jpg` is fine and comes first, so writing before checking everything would leave it behind.
                let incoming = payload(
                    fuel: [fuel(receipt: "0.jpg", updatedAt: t + 60)], services: [service(receipt: "z.jpg")],
                    blobs: ["0.jpg": clean, "z.jpg": bad]
                )
                await assertThrows(ReceiptImageError.self) {
                    _ = try await store.actor.restoreBackup(incoming: incoming, strategy: strategy)
                }
                let after = try await store.actor.loadSnapshot()
                XCTAssertEqual(after, before)
                XCTAssertEqual(try store.files(), ["a.jpg"])
            }
        }
    }

    // MARK: Saving

    func testSavingAnOlderCopyIsRefusedBeforeFilesChange() async throws {
        let store = try makeStore()
        let context = ModelContext(store.container)
        // iCloud can leave two copies of each record.
        for offset in [-5.0, 5] {
            context.insert(VehicleRecord(snapshot: vehicle(name: "at \(offset)", updatedAt: t + offset)))
            context.insert(FuelEntryRecord(snapshot: fuel(notes: "at \(offset)", updatedAt: t + offset)))
            context.insert(ServiceEntryRecord(snapshot: service(notes: "at \(offset)", updatedAt: t + offset)))
            context.insert(MaintenanceRuleRecord(snapshot: rule(title: "at \(offset)", updatedAt: t + offset)))
        }
        try context.save()

        let photo = try cleanPhoto(), car = vehicle(), entry = fuel(), work = service(), reminder = rule()
        let another = fuel(id: UUID())
        await assertThrows(DataTransferError.staleRecord(vehicleID)) { try await store.actor.saveVehicle(car) }
        await assertThrows(DataTransferError.staleRecord(entry.recordID)) {
            try await store.actor.saveFuelEntry(entry, newReceiptRawData: photo)
        }
        await assertThrows(DataTransferError.staleRecord(entry.recordID)) {
            try await store.actor.saveFuelEntries([another, entry], primaryNewReceiptRawData: photo)
        }
        await assertThrows(DataTransferError.staleRecord(work.recordID)) {
            try await store.actor.saveServiceEntry(work, newReceiptRawData: photo)
        }
        await assertThrows(DataTransferError.staleRecord(reminder.recordID)) {
            try await store.actor.saveMaintenanceRule(reminder)
        }
        XCTAssertEqual(try store.files(), [])
        let snapshot = try await store.actor.loadSnapshot()
        XCTAssertEqual(snapshot.vehicles.map(\.name) + snapshot.maintenanceRules.map(\.title), ["at 5.0", "at 5.0"])
        XCTAssertEqual(snapshot.fuelEntries.map(\.notes) + snapshot.serviceEntries.map(\.notes), ["at 5.0", "at 5.0"])

        // An edit that is as new as the saved copy, or newer, goes through and updates both copies.
        try await store.actor.saveVehicle(vehicle(name: "same time", updatedAt: t + 5))
        try await store.actor.saveVehicle(vehicle(name: "newer", updatedAt: t + 6))
        let names = try ModelContext(store.container).fetchAll(VehicleRecord.self).map(\.name)
        XCTAssertEqual(names, ["newer", "newer"])

        // Restoring everything on purpose may still go back to an older backup.
        let restored = try await store.actor.restoreBackup(incoming: payload(), strategy: .replaceAll)
        XCTAssertEqual(restored.vehicles.map(\.updatedAt), [t])
    }

    func testSaveFuelEntriesSavesEverythingOrNothing() async throws {
        let store = try makeStore()
        let photo = try cleanPhoto()
        try await store.actor.saveVehicle(vehicle())
        let edited = fuel(odometer: 1_200), next = fuel(id: UUID(), odometer: 100, date: t + 86_400)
        try await store.actor.saveFuelEntry(next)

        let invalid = fuel(id: next.recordID, odometer: -1, date: t + 86_400, updatedAt: t + 1)
        await assertThrows(DataTransferError.self) {
            _ = try await store.actor.saveFuelEntries([edited, invalid], primaryNewReceiptRawData: photo)
        }
        var snapshot = try await store.actor.loadSnapshot()
        XCTAssertEqual(snapshot.fuelEntries, [next])
        XCTAssertEqual(try store.files(), [])

        let approved = fuel(id: next.recordID, odometer: 100, date: t + 86_400, approved: true, updatedAt: t + 1)
        let name = try await store.actor.saveFuelEntries([edited, approved], primaryNewReceiptRawData: photo)
        snapshot = try await store.actor.loadSnapshot()
        XCTAssertEqual(snapshot.fuelEntries.map(\.rollbackApproved), [false, true])
        XCTAssertEqual(snapshot.fuelEntries.map(\.receiptFilename), [name, nil])
        XCTAssertEqual(try store.files(), [try XCTUnwrap(name)])
        let nothing = try await store.actor.saveFuelEntries([])
        XCTAssertNil(nothing)
    }

    func testReceiptRemovalIsRememberedUntilANewPhotoIsAdded() async throws {
        let store = try makeStore()
        let photo = try cleanPhoto()
        try await store.actor.saveVehicle(vehicle())
        let first = try await store.actor.saveServiceEntry(service(), newReceiptRawData: photo)
        let kept = try await store.actor.saveServiceEntry(service(notes: "edited", updatedAt: t + 1))
        XCTAssertNotNil(first)
        XCTAssertEqual(kept, first, "An entry that arrives without a photo keeps the saved one")

        let removed = try await store.actor.saveServiceEntry(service(updatedAt: t + 2), removeReceipt: true)
        XCTAssertNil(removed)
        XCTAssertEqual(try store.files(), [])
        try await store.actor.saveServiceEntry(service(notes: "later edit", updatedAt: t + 3))
        var saved = try await store.actor.loadSnapshot().serviceEntries
        XCTAssertEqual(saved.map(\.receiptExplicitlyRemoved), [true])

        try await store.actor.saveServiceEntry(service(updatedAt: t + 4), newReceiptRawData: photo)
        saved = try await store.actor.loadSnapshot().serviceEntries
        XCTAssertEqual(saved.map(\.receiptExplicitlyRemoved), [false])
        XCTAssertNotNil(saved.first?.receiptFilename)
    }

    func testOdometerReadingIsSavedAndBackedUp() async throws {
        let store = try makeStore()
        let car = VehicleSnapshot(
            recordID: vehicleID, name: "Wagon", unitPresetRaw: "usMPG", odometerReading: 12_345.6,
            odometerReadingDate: t, updatedAt: t
        )
        try await store.actor.saveVehicle(car)
        let package = try await store.actor.exportBackupPackage()
        XCTAssertEqual(try BackupPackageCodec.decode(files: package.files).payload.vehicles, [car])
        for reading in [-1, Double.nan, .infinity] {
            let invalid = VehicleSnapshot(
                recordID: UUID(), name: "Bad", unitPresetRaw: "usMPG", odometerReading: reading, updatedAt: t
            )
            await assertThrows(DataTransferError.invalidRecord(.invalidValue("vehicle.odometerReading"))) {
                try await store.actor.saveVehicle(invalid)
            }
        }
    }

    /// Backups made before the odometer and photo-removal fields existed must still open.
    func testBackupsWithoutTheNewFieldsStillDecode() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        func removing<Record: Codable>(_ keys: [String], from record: Record) throws -> Record {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(record)) as? [String: Any])
            for key in keys { json[key] = nil }
            return try decoder.decode(Record.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let car = try removing(["odometerReading", "odometerReadingDate"], from: vehicle())
        XCTAssertEqual(car, vehicle())
        XCTAssertFalse(try removing(["receiptExplicitlyRemoved"], from: fuel(removed: true)).receiptExplicitlyRemoved)
        XCTAssertFalse(try removing(["receiptExplicitlyRemoved"], from: service()).receiptExplicitlyRemoved)
    }

    // MARK: Photo cleanup

    func testTemporaryStoreNeverDeletesFilesItDidNotCreate() async throws {
        let (old, new) = (try cleanPhoto(), try cleanPhoto(width: 50))
        for name in ["mine.jpg", "other.jpg"] { try old.write(to: receipts.appendingPathComponent(name)) }
        let store = try makeStore(folder: receipts)
        let entries = [fuel(receipt: "mine.jpg"), fuel(id: UUID(), odometer: 2_000, receipt: "new.jpg")]
        _ = try await store.actor.restoreBackup(
            incoming: payload(fuel: entries, blobs: ["mine.jpg": new, "new.jpg": new]), strategy: .replaceAll
        )
        for entry in entries { try await store.actor.deleteFuelEntry(recordID: entry.recordID) }
        XCTAssertEqual(try store.files(), ["mine.jpg", "other.jpg"], "Only its own photo is cleaned up")
        XCTAssertEqual(try store.bytes("other.jpg"), old)
    }

    func testStoredDatabasePrunesOnlyWhenAsked() async throws {
        let store = try makeStore(inMemory: false)
        try cleanPhoto().write(to: store.folder.appendingPathComponent("unused.jpg"))
        let first = try await store.actor.loadSnapshot(pruneOrphans: false)
        XCTAssertEqual(first.orphanReceiptsPruned, 0)
        XCTAssertEqual(try store.files(), ["unused.jpg"])
        let second = try await store.actor.loadSnapshot()
        XCTAssertEqual(second.orphanReceiptsPruned, 1)
        XCTAssertEqual(try store.files(), [])
    }

    // MARK: CSV and the binder

    func testImportKeepsReceiptNamesWithoutPhotosAndCountsThem() async throws {
        let store = try makeStore()
        _ = try await store.actor.restoreBackup(
            incoming: payload(fuel: [fuel(receipt: "here.jpg")], blobs: ["here.jpg": try cleanPhoto()]), strategy: .replaceAll
        )
        let rows = ["HERE.jpg", "later.jpg", "Later.jpg", "gone.jpg", nil].enumerated().map { index, name in
            CSVFuelRow(
                date: t + Double(index + 1) * 86_400, odometer: 2_000 + Double(index), quantity: 1, totalCost: 1,
                receiptFilename: name
            )
        }
        let result = try await store.actor.importFuelRowsWithReport(rows, intoVehicleID: vehicleID)
        XCTAssertEqual(result, CSVImportPersistenceResult(importedCount: 5, unresolvedReceiptCount: 2))
        let snapshot = try await store.actor.loadSnapshot()
        XCTAssertEqual(
            snapshot.fuelEntries.map(\.receiptFilename), ["here.jpg", "here.jpg", "later.jpg", "later.jpg", "gone.jpg", nil]
        )
        let report = try await store.actor.exportBackupWithReport()
        XCTAssertEqual(report.missingReceiptCount, 2)
        XCTAssertNoThrow(try BackupPackageCodec.decode(files: report.package.files))
    }

    func testExportedCSVReadsBackOnTheSameInstants() async throws {
        let store = try makeStore()
        // Midnight UTC is the evening before in New York.
        let midnight = Date(timeIntervalSince1970: 1_767_225_600)
        let entries = [fuel(date: midnight, receipt: "a.jpg"), fuel(id: UUID(), date: midnight + 1)]
        _ = try await store.actor.restoreBackup(
            incoming: payload(fuel: entries, blobs: ["a.jpg": try cleanPhoto()]), strategy: .replaceAll
        )
        let csv = try await store.actor.exportFuelCSV(vehicleID: vehicleID)
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let parsed = try CSVEngine.importFuelCSV(csv, preset: .generic, defaultTimeZone: newYork)
        XCTAssertEqual(parsed.rows.map(\.date), entries.map(\.date))
        XCTAssertEqual(parsed.rows.map(\.receiptFilename), ["a.jpg", nil])
        let unknown = UUID()
        await assertThrows(DataTransferError.vehicleNotFound(unknown)) {
            _ = try await store.actor.exportFuelCSV(vehicleID: unknown)
        }
    }

    func testCSVReaderAcceptsCommonEncodingsAndRefusesHugeFiles() async throws {
        let store = try makeStore()
        let file = root.appendingPathComponent("log.csv")
        let text = "date,notes\n2026-01-01,café\n"
        for encoding in [String.Encoding.utf8, .utf16, .windowsCP1252] {
            try XCTUnwrap(text.data(using: encoding)).write(to: file)
            let read = try await store.actor.readCSVText(at: file)
            XCTAssertEqual(read, text)
        }
        let limit = 16 * 1024 * 1024
        for (size, isAllowed) in [(limit, true), (limit + 1, false), (limit * 64, false)] {
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 0)
            try handle.truncate(atOffset: UInt64(size)) // A sparse file, so nothing large is written.
            try handle.close()
            if isAllowed {
                let read = try await store.actor.readCSVText(at: file)
                XCTAssertEqual(read.utf8.count, limit)
            } else {
                await assertThrows(BackupDirectoryError.fileTooLarge(path: "log.csv", bytes: limit + 1, maximum: limit)) {
                    _ = try await store.actor.readCSVText(at: file)
                }
            }
        }
    }
}

// MARK: - Fixtures

extension GlovebookPersistenceTests {
    private struct Store {
        let container: ModelContainer
        let actor: DataTransferActor
        let folder: URL

        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
        func bytes(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
    }

    private func makeStore(_ name: String = "store", folder: URL? = nil, inMemory: Bool = true) throws -> Store {
        let folder = folder ?? receipts.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let container: ModelContainer
        if inMemory {
            container = try GlovebookModelContainerFactory.makeContainer(iCloudEnabled: false, inMemory: true)
        } else { // The factory would open the real app database.
            let schema = Schema([
                VehicleRecord.self, FuelEntryRecord.self, ServiceEntryRecord.self, MaintenanceRuleRecord.self,
            ])
            container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
                "Test", schema: schema, url: root.appendingPathComponent("test.store"), cloudKitDatabase: .none
            )])
        }
        return Store(
            container: container, actor: DataTransferActor(modelContainer: container, receiptsDirectory: folder),
            folder: folder
        )
    }

    private static let fuelID = UUID(), serviceID = UUID(), ruleID = UUID()

    private func vehicle(name: String = "Wagon", updatedAt: Date? = nil) -> VehicleSnapshot {
        VehicleSnapshot(recordID: vehicleID, name: name, unitPresetRaw: "usMPG", updatedAt: updatedAt ?? t)
    }

    private func fuel(
        id: UUID = fuelID, odometer: Double = 1_000, date: Date? = nil, approved: Bool = false, notes: String = "",
        receipt: String? = nil, removed: Bool = false, updatedAt: Date? = nil
    ) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: id, vehicleID: vehicleID, date: date ?? t, odometer: odometer, quantity: 10, totalCost: 35,
            rollbackApproved: approved, notes: notes, receiptFilename: receipt, receiptExplicitlyRemoved: removed,
            createdAt: t, updatedAt: updatedAt ?? t
        )
    }

    private func service(notes: String = "", receipt: String? = nil, updatedAt: Date? = nil) -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: Self.serviceID, vehicleID: vehicleID, date: t, category: .oilChange, title: "Oil", totalCost: 50,
            notes: notes, receiptFilename: receipt, createdAt: t, updatedAt: updatedAt ?? t
        )
    }

    private func rule(title: String = "Inspection", updatedAt: Date? = nil) -> MaintenanceRuleSnapshot {
        MaintenanceRuleSnapshot(
            recordID: Self.ruleID, vehicleID: vehicleID, title: title, intervalMonths: 12, lastServiceDate: t,
            updatedAt: updatedAt ?? t
        )
    }

    private func payload(
        fuel: [FuelEntrySnapshot] = [], services: [ServiceEntrySnapshot] = [], blobs: [String: Data] = [:]
    ) -> BackupPayload {
        BackupPayload(vehicles: [vehicle()], fuelEntries: fuel, serviceEntries: services, receiptBlobs: blobs)
    }

    private func cleanPhoto(width: Int = 40) throws -> Data {
        try ReceiptImageProcessor.sanitizeAndCompress(photo(width: width)).jpegData
    }

    private func photo(width: Int = 40, metadata: [String: Any] = [:]) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func assertThrows<Failure: Error & Equatable>(
        _ expected: Failure, line: UInt = #line, _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? Failure, expected, "\(error)", line: line)
        }
    }

    private func assertThrows<Failure: Error>(
        _ type: Failure.Type, line: UInt = #line, _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected \(type)", line: line)
        } catch {
            XCTAssertTrue(error is Failure, "\(error)", line: line)
        }
    }
}
