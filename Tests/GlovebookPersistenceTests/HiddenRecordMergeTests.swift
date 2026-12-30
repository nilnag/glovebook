import CoreGraphics
import Foundation
import GlovebookCore
import GlovebookServices
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import GlovebookPersistence

/// Covers `.mergeByRecordID` and `.replaceAll` when newer records wait for an unsynced vehicle.
final class HiddenRecordMergeTests: XCTestCase {
    private let t = Date(timeIntervalSinceReferenceDate: 819_000_000)
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HiddenRecordMergeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testMergeKeepsNewerHiddenRecordsWaitingForTheirVehicleAndTheirReceipts() async throws {
        let fuelPhoto = try cleanPhoto(width: 60), servicePhoto = try cleanPhoto(width: 70)
        for preset in [UnitPreset.usMPG, .bevMiles] {
            let s = try seedStoreWithHiddenNewerRecords(
                "merge-\(preset.rawValue)", preset: preset, fuelPhoto: fuelPhoto, servicePhoto: servicePhoto
            )
            let before = try await s.actor.loadSnapshot()
            XCTAssertEqual(before.fuelEntries, [], "\(preset)")
            XCTAssertEqual(before.serviceEntries, [], "\(preset)")
            XCTAssertEqual(before.maintenanceRules, [], "\(preset)")
            XCTAssertEqual(before.orphanReceiptsPruned, 0, "\(preset)")
            XCTAssertEqual(try s.files(), ["svc.jpg", "theirs.jpg"], "\(preset)")

            let merged = try await s.actor.restoreBackup(incoming: s.oldBackup, strategy: .mergeByRecordID)
            XCTAssertEqual(merged.fuelEntries, [], "\(preset)")
            XCTAssertEqual(merged.serviceEntries, [], "\(preset)")
            XCTAssertEqual(merged.maintenanceRules, [], "\(preset)")
            XCTAssertEqual(merged.orphanReceiptsPruned, 0, "\(preset)")
            XCTAssertEqual(try s.files(), ["svc.jpg", "theirs.jpg"], "\(preset)")
            XCTAssertEqual(try s.bytes("theirs.jpg"), fuelPhoto, "\(preset)")
            XCTAssertEqual(try s.bytes("svc.jpg"), servicePhoto, "\(preset)")

            let context = ModelContext(s.container)
            XCTAssertEqual(try context.fetchAll(FuelEntryRecord.self).count, 2, "\(preset)")
            XCTAssertEqual(try context.fetchAll(ServiceEntryRecord.self).count, 2, "\(preset)")
            XCTAssertEqual(try context.fetchAll(MaintenanceRuleRecord.self).count, 2, "\(preset)")
            XCTAssertEqual(try context.fetchAll(FuelEntryRecord.self).first { $0.vehicleID == s.vehicleB.recordID }?.toSnapshot(), s.newerFuel, "\(preset)")
            XCTAssertEqual(try context.fetchAll(ServiceEntryRecord.self).first { $0.vehicleID == s.vehicleB.recordID }?.toSnapshot(), s.newerService, "\(preset)")
            XCTAssertEqual(try context.fetchAll(MaintenanceRuleRecord.self).first { $0.vehicleID == s.vehicleB.recordID }?.toSnapshot(), s.newerRule, "\(preset)")

            try await s.actor.saveVehicle(s.vehicleB)
            let afterB = try await s.actor.loadSnapshot()
            XCTAssertEqual(afterB.fuelEntries, [s.newerFuel], "\(preset)")
            XCTAssertEqual(afterB.serviceEntries, [s.newerService], "\(preset)")
            XCTAssertEqual(afterB.maintenanceRules, [s.newerRule], "\(preset)")
            let loadedFuel = try await s.actor.loadReceiptImageData(filename: "theirs.jpg")
            let loadedSvc = try await s.actor.loadReceiptImageData(filename: "svc.jpg")
            XCTAssertEqual(loadedFuel, fuelPhoto, "\(preset)")
            XCTAssertEqual(loadedSvc, servicePhoto, "\(preset)")
        }
    }

    func testMergeRenamesIncomingReceiptCollidingWithHiddenRecordPhoto() async throws {
        let theirsPhoto = try cleanPhoto(width: 60), incomingPhoto = try cleanPhoto(width: 80)
        let s = try makeDiskStore("collision")
        let carA = vehicle(id: UUID(), name: "A", preset: .usMPG)
        let carB = vehicle(id: UUID(), name: "B", preset: .usMPG)
        try await s.actor.saveVehicle(carA)
        try ReceiptFileStore.saveReceipt(jpegData: theirsPhoto, filename: "theirs.jpg", in: s.folder)
        let hiddenFuel = fuel(id: UUID(), vehicleID: carB.recordID, odometer: 500, notes: "hidden", receipt: "theirs.jpg", updatedAt: t + 60)
        let writer = ModelContext(s.container)
        writer.insert(FuelEntryRecord(snapshot: hiddenFuel))
        try writer.save()

        let incomingFuel = fuel(id: UUID(), vehicleID: carA.recordID, odometer: 200, notes: "incoming", receipt: "THEIRS.jpg", updatedAt: t)
        let incoming = BackupPayload(vehicles: [carA], fuelEntries: [incomingFuel], receiptBlobs: ["THEIRS.jpg": incomingPhoto])
        let merged = try await s.actor.restoreBackup(incoming: incoming, strategy: .mergeByRecordID)

        XCTAssertEqual(merged.orphanReceiptsPruned, 0)
        XCTAssertEqual(merged.fuelEntries.count, 1)
        let renamed = try XCTUnwrap(merged.fuelEntries.first?.receiptFilename)
        XCTAssertNotEqual(renamed.lowercased(), "theirs.jpg")
        XCTAssertEqual(try s.bytes("theirs.jpg"), theirsPhoto)
        XCTAssertEqual(try s.bytes(renamed), incomingPhoto)

        try await s.actor.saveVehicle(carB)
        let afterB = try await s.actor.loadSnapshot()
        let savedB = try XCTUnwrap(afterB.fuelEntries.first { $0.recordID == hiddenFuel.recordID })
        XCTAssertEqual(savedB.receiptFilename, "theirs.jpg")
        let loadedB = try await s.actor.loadReceiptImageData(filename: "theirs.jpg")
        XCTAssertEqual(loadedB, theirsPhoto)
    }

    func testMergeWithNewerIncomingWinsOverHiddenRecordAndKeepsItsReceipt() async throws {
        let theirsPhoto = try cleanPhoto(width: 60)
        let s = try makeDiskStore("newer-incoming")
        let carA = vehicle(id: UUID(), name: "A", preset: .usMPG)
        let carBID = UUID(), entryID = UUID()
        try await s.actor.saveVehicle(carA)
        try ReceiptFileStore.saveReceipt(jpegData: theirsPhoto, filename: "theirs.jpg", in: s.folder)
        let hiddenFuel = fuel(id: entryID, vehicleID: carBID, odometer: 100, notes: "hidden", receipt: "theirs.jpg", updatedAt: t + 60)
        let writer = ModelContext(s.container)
        writer.insert(FuelEntryRecord(snapshot: hiddenFuel))
        try writer.save()

        let evenNewer = fuel(id: entryID, vehicleID: carA.recordID, odometer: 100, notes: "even newer", receipt: nil, updatedAt: t + 120)
        let incoming = BackupPayload(vehicles: [carA], fuelEntries: [evenNewer])
        let merged = try await s.actor.restoreBackup(incoming: incoming, strategy: .mergeByRecordID)

        XCTAssertEqual(merged.orphanReceiptsPruned, 0)
        XCTAssertEqual(merged.fuelEntries, [evenNewer.withReceipt("theirs.jpg", explicitlyRemoved: false)])
        XCTAssertEqual(try s.files(), ["theirs.jpg"])
        XCTAssertEqual(try s.bytes("theirs.jpg"), theirsPhoto)
    }

    func testReplaceAllReplacesHiddenNewerRecordsAndPrunesTheirReceipts() async throws {
        let fuelPhoto = try cleanPhoto(width: 60), servicePhoto = try cleanPhoto(width: 70)
        for preset in [UnitPreset.usMPG, .bevMiles] {
            let s = try seedStoreWithHiddenNewerRecords(
                "replace-\(preset.rawValue)", preset: preset, fuelPhoto: fuelPhoto, servicePhoto: servicePhoto
            )
            let replaced = try await s.actor.restoreBackup(incoming: s.oldBackup, strategy: .replaceAll)
            XCTAssertEqual(replaced.fuelEntries, s.oldBackup.fuelEntries, "\(preset)")
            XCTAssertEqual(replaced.serviceEntries, s.oldBackup.serviceEntries, "\(preset)")
            XCTAssertEqual(replaced.maintenanceRules, s.oldBackup.maintenanceRules, "\(preset)")
            XCTAssertEqual(try s.files(), [], "\(preset)")

            try await s.actor.saveVehicle(s.vehicleB)
            let afterB = try await s.actor.loadSnapshot()
            XCTAssertEqual(afterB.fuelEntries, s.oldBackup.fuelEntries, "\(preset)")
            XCTAssertEqual(afterB.serviceEntries, s.oldBackup.serviceEntries, "\(preset)")
            XCTAssertEqual(afterB.maintenanceRules, s.oldBackup.maintenanceRules, "\(preset)")
        }
    }
}

// MARK: - Fixtures

extension HiddenRecordMergeTests {
    private struct DiskStore {
        let container: ModelContainer
        let actor: DataTransferActor
        let folder: URL

        func files() throws -> [String] {
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        }
        func bytes(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
    }

    private struct SeededStore {
        let container: ModelContainer
        let actor: DataTransferActor
        let folder: URL
        let vehicleB: VehicleSnapshot
        let oldBackup: BackupPayload
        let newerFuel: FuelEntrySnapshot
        let newerService: ServiceEntrySnapshot
        let newerRule: MaintenanceRuleSnapshot

        func files() throws -> [String] {
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        }
        func bytes(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
    }

    private func makeDiskStore(_ name: String) throws -> DiskStore {
        let folder = root.appendingPathComponent("\(name)-receipts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let schema = Schema([VehicleRecord.self, FuelEntryRecord.self, ServiceEntryRecord.self, MaintenanceRuleRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            name, schema: schema, url: root.appendingPathComponent("\(name).store"), cloudKitDatabase: .none
        )])
        return DiskStore(container: container, actor: DataTransferActor(modelContainer: container, receiptsDirectory: folder), folder: folder)
    }

    private func seedStoreWithHiddenNewerRecords(
        _ name: String, preset: UnitPreset, fuelPhoto: Data, servicePhoto: Data
    ) throws -> SeededStore {
        let store = try makeDiskStore(name)
        let carA = vehicle(id: UUID(), name: "A", preset: preset)
        let carB = vehicle(id: UUID(), name: "B", preset: preset)
        let fuelID = UUID(), serviceID = UUID(), ruleID = UUID()
        let oldFuel = fuel(id: fuelID, vehicleID: carA.recordID, odometer: 100, qty: 10, cost: 35, notes: "original", receipt: nil, updatedAt: t)
        let oldService = ServiceEntrySnapshot(
            recordID: serviceID, vehicleID: carA.recordID, date: t, category: .oilChange, title: "Oil",
            totalCost: 50, notes: "original service", receiptFilename: nil, createdAt: t, updatedAt: t
        )
        let oldRule = MaintenanceRuleSnapshot(
            recordID: ruleID, vehicleID: carA.recordID, title: "Old Rule", intervalMonths: 12, lastServiceDate: t, updatedAt: t
        )
        let oldBackup = BackupPayload(vehicles: [carA], fuelEntries: [oldFuel], serviceEntries: [oldService], maintenanceRules: [oldRule])

        let writer = ModelContext(store.container)
        writer.insert(VehicleRecord(snapshot: carA))
        writer.insert(FuelEntryRecord(snapshot: oldFuel))
        writer.insert(ServiceEntryRecord(snapshot: oldService))
        writer.insert(MaintenanceRuleRecord(snapshot: oldRule))
        try writer.save()

        let exported = try BackupPackageCodec.decode(files: try BackupPackageCodec.encode(payload: oldBackup).files).payload
        try ReceiptFileStore.saveReceipt(jpegData: fuelPhoto, filename: "theirs.jpg", in: store.folder)
        try ReceiptFileStore.saveReceipt(jpegData: servicePhoto, filename: "svc.jpg", in: store.folder)

        let newerFuel = fuel(
            id: fuelID, vehicleID: carB.recordID, odometer: 100, qty: 12, cost: 52, notes: "new duplicate",
            receipt: "theirs.jpg", updatedAt: t + 60
        )
        let newerService = ServiceEntrySnapshot(
            recordID: serviceID, vehicleID: carB.recordID, date: t, category: .brakes, title: "Brakes",
            totalCost: 120, notes: "new service", receiptFilename: "svc.jpg", createdAt: t, updatedAt: t + 60
        )
        let newerRule = MaintenanceRuleSnapshot(
            recordID: ruleID, vehicleID: carB.recordID, title: "New Rule", intervalMonths: 6, lastServiceDate: t, updatedAt: t + 60
        )
        writer.insert(FuelEntryRecord(snapshot: newerFuel))
        writer.insert(ServiceEntryRecord(snapshot: newerService))
        writer.insert(MaintenanceRuleRecord(snapshot: newerRule))
        try writer.save()

        return SeededStore(
            container: store.container, actor: store.actor, folder: store.folder, vehicleB: carB,
            oldBackup: exported, newerFuel: newerFuel, newerService: newerService, newerRule: newerRule
        )
    }

    private func vehicle(id: UUID, name: String, preset: UnitPreset) -> VehicleSnapshot {
        VehicleSnapshot(recordID: id, name: name, isBEV: preset.isBEV, unitPresetRaw: preset.rawValue, updatedAt: t)
    }

    private func fuel(
        id: UUID, vehicleID: UUID, odometer: Double, qty: Double = 10, cost: Decimal = 35,
        notes: String, receipt: String?, updatedAt: Date
    ) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: id, vehicleID: vehicleID, date: t, odometer: odometer, quantity: qty, totalCost: cost,
            notes: notes, receiptFilename: receipt, createdAt: t, updatedAt: updatedAt
        )
    }

    private func cleanPhoto(width: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return try ReceiptImageProcessor.sanitizeAndCompress(output as Data).jpegData
    }
}
