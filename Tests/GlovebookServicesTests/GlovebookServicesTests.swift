import CoreGraphics
import Foundation
import GlovebookCore
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import GlovebookServices

final class GlovebookServicesTests: XCTestCase {
    private let baseDate = Date(timeIntervalSinceReferenceDate: 819_000_000)
    private let vehicleID = UUID()
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlovebookServicesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Receipt images

    func testSanitizerRemovesPrivateMetadataAndShrinksLargePhotos() throws {
        let photo = try makePhoto(width: 3_000, height: 2_000, noisy: true, metadata: privateMetadata)
        XCTAssertNotNil(try properties(of: photo)["{GPS}"], "The test photo must start with a location")
        XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(photo))

        let receipt = try ReceiptImageProcessor.sanitizeAndCompress(photo)
        XCTAssertLessThanOrEqual(max(receipt.pixelWidth, receipt.pixelHeight), 1_600)
        XCTAssertLessThanOrEqual(receipt.jpegData.count, ReceiptImageProcessor.defaultTargetMaxBytes)
        XCTAssertEqual(Double(receipt.pixelWidth) / Double(receipt.pixelHeight), 1.5, accuracy: 0.01)
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(receipt.jpegData))

        let cleaned = try properties(of: receipt.jpegData)
        for name in ["{GPS}", "{Exif}", "{ExifAux}", "{TIFF}", "{IPTC}", "{MakerApple}"] {
            XCTAssertNil(cleaned[name], name)
        }
        for secret in ["SecretCam", "Jane Owner", "Exif", "http://ns.adobe.com/xap"] {
            XCTAssertNil(receipt.jpegData.range(of: Data(secret.utf8)), secret)
        }
    }

    func testEachKindOfPrivateMetadataIsDetectedAndRemovedOnItsOwn() throws {
        for (name, value) in privateMetadata {
            let photo = try makePhoto(width: 80, height: 60, metadata: [name: value])
            XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(photo), name)
            let receipt = try ReceiptImageProcessor.sanitizeAndCompress(photo)
            XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(receipt.jpegData), name)
        }
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(try makePhoto(width: 80, height: 60)))
    }

    func testJPEGCommentIsDetectedAndRemoved() throws {
        let text = Data("plate NNAG-2026".utf8)
        var photo = try makePhoto(width: 80, height: 60)
        photo.insert(contentsOf: [0xFF, 0xFE, 0, UInt8(text.count + 2)] + text, at: 2)
        XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(photo))
        let receipt = try ReceiptImageProcessor.sanitizeAndCompress(photo)
        XCTAssertNil(receipt.jpegData.range(of: text))
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(receipt.jpegData))
    }

    func testSmallPhotosKeepTheirSizeAndRotationIsApplied() throws {
        let small = try ReceiptImageProcessor.sanitizeAndCompress(try makePhoto(width: 200, height: 100))
        XCTAssertEqual([small.pixelWidth, small.pixelHeight], [200, 100])

        let sideways = try makePhoto(
            width: 200, height: 100, metadata: [kCGImagePropertyOrientation as String: 6]
        )
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(sideways), "Rotation is not private")
        let upright = try ReceiptImageProcessor.sanitizeAndCompress(sideways)
        XCTAssertEqual([upright.pixelWidth, upright.pixelHeight], [100, 200])
    }

    func testTransparentPNGAndHEICPhotosAreAccepted() throws {
        for type in [UTType.png, .heic] {
            let photo = try makePhoto(width: 300, height: 200, metadata: privateMetadata, type: type)
            XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(photo), type.identifier)
            let receipt = try ReceiptImageProcessor.sanitizeAndCompress(photo)
            XCTAssertEqual([receipt.pixelWidth, receipt.pixelHeight], [300, 200], type.identifier)
            XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(receipt.jpegData), type.identifier)
        }
    }

    func testDamagedEmptyAndOversizedPhotosAreRejected() throws {
        XCTAssertThrowsError(try ReceiptImageProcessor.sanitizeAndCompress(Data())) {
            XCTAssertEqual($0 as? ReceiptImageError, .emptyInput)
        }
        XCTAssertThrowsError(try ReceiptImageProcessor.sanitizeAndCompress(Data("not a photo".utf8))) {
            XCTAssertEqual($0 as? ReceiptImageError, .unreadableImage)
        }
        XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(Data("not a photo".utf8)))

        let limit = ReceiptImageProcessor.maximumInputBytes
        XCTAssertThrowsError(try ReceiptImageProcessor.sanitizeAndCompress(Data(count: limit + 1))) {
            XCTAssertEqual($0 as? ReceiptImageError, .inputTooLarge(bytes: limit + 1, maximum: limit))
        }
        let photo = try makePhoto(width: 200, height: 100, noisy: true)
        XCTAssertThrowsError(try ReceiptImageProcessor.sanitizeAndCompress(photo.prefix(photo.count / 2))) {
            XCTAssertEqual($0 as? ReceiptImageError, .unreadableImage, "A cut-off photo would lose part of a receipt")
        }
        XCTAssertThrowsError(try ReceiptImageProcessor.sanitizeAndCompress(photo, targetMaxBytes: 10)) {
            XCTAssertEqual($0 as? ReceiptImageError, .encodingFailed)
        }
    }

    // MARK: Resale binder

    func testBinderSpansPagesAndHidesVINAndPlateUntilAsked() throws {
        let input = try binderInput()
        let hidden = try ResaleBinderPDFRenderer.render(input: input)
        let text = try pdfText(hidden, minimumPages: 2)
        for secret in ["1HGCM82633A004352", "1HGCM 82633", "NNAG-2026", "nnag 2026"] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains(secret), secret)
            XCTAssertNil(hidden.range(of: Data(secret.utf8)), secret)
        }
        for expected in [
            "Family Wagon", "0W-20", "Service 0", "Service 29", "Oil change", "Tire rotation", "30 MPG", "[hidden]",
            "Page 2",
        ] {
            XCTAssertTrue(text.contains(expected), "Missing: \(expected)")
        }
        XCTAssertFalse(text.contains("Other car"), "Records of another vehicle must stay out")
        let attributes = try XCTUnwrap(PDFDocument(data: hidden)?.documentAttributes)
        XCTAssertFalse("\(attributes)".contains("Wagon"))

        let vinOnly = try pdfText(
            ResaleBinderPDFRenderer.render(input: input, options: ResaleBinderOptions(includeVIN: true))
        )
        XCTAssertTrue(vinOnly.contains("1HGCM82633A004352"))
        XCTAssertFalse(vinOnly.contains("NNAG-2026"))

        let both = ResaleBinderOptions(includeVIN: true, includeLicensePlate: true)
        let shown = try pdfText(ResaleBinderPDFRenderer.render(input: input, options: both))
        XCTAssertTrue(shown.contains("1HGCM82633A004352"))
        XCTAssertTrue(shown.contains("NNAG-2026"))
    }

    func testBinderEmbedsCleanThumbnailsOnlyWhenAsked() throws {
        let input = try binderInput()
        let with = try ResaleBinderPDFRenderer.render(input: input)
        let without = try ResaleBinderPDFRenderer.render(
            input: input, options: ResaleBinderOptions(includeReceiptThumbnails: false)
        )
        XCTAssertGreaterThan(with.count, without.count)
        XCTAssertNotNil(with.range(of: Data("/Subtype /Image".utf8)))
        XCTAssertNil(without.range(of: Data("/Subtype /Image".utf8)))
        XCTAssertNil(with.range(of: Data("SecretCam".utf8)))
        XCTAssertTrue(try pdfText(with).contains("Receipt image not available."), "A missing photo is reported")
    }

    func testBinderKeepsEveryWordOfAVeryLongNote() throws {
        let words = (0..<3_000).map { "word\($0)" }
        let entry = ServiceEntrySnapshot(
            recordID: UUID(), vehicleID: vehicleID, date: baseDate, category: .repair, title: "Rebuild",
            totalCost: 1, notes: words.joined(separator: " "), createdAt: baseDate, updatedAt: baseDate
        )
        let input = ResaleBinderInput(vehicle: vehicle(), serviceEntries: [entry], generatedAt: baseDate)
        let found = Set(try pdfText(ResaleBinderPDFRenderer.render(input: input), minimumPages: 3)
            .split(whereSeparator: \.isWhitespace).map(String.init))
        XCTAssertEqual(words.filter { !found.contains($0) }, [])
    }

    func testBinderHandlesElectricAndEmptyVehiclesAndRejectsUnknownUnits() throws {
        let sessions = (0..<3).map { index in
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: vehicleID, date: baseDate + Double(index) * 86_400,
                odometer: 1_000 + Double(index) * 200, quantity: 50, totalCost: 12, endSoCPercent: 80,
                createdAt: baseDate, updatedAt: baseDate
            )
        }
        let electric = vehicle(units: "bevMiles")
        let text = try pdfText(
            ResaleBinderPDFRenderer.render(input: ResaleBinderInput(vehicle: electric, fuelEntries: sessions))
        )
        XCTAssertTrue(text.contains("Charging summary"))
        XCTAssertTrue(text.contains("4 mi/kWh"))
        let empty = try pdfText(ResaleBinderPDFRenderer.render(input: ResaleBinderInput(vehicle: vehicle())))
        XCTAssertTrue(empty.contains("No service records yet."))

        let unknown = ResaleBinderInput(vehicle: vehicle(units: "furlongs"))
        XCTAssertThrowsError(try ResaleBinderPDFRenderer.render(input: unknown)) {
            XCTAssertEqual($0 as? ResaleBinderError, .unsupportedUnits("furlongs"))
        }
    }

    // MARK: Backup folders

    func testBackupFolderRoundTripIgnoresFinderFilesAndCanBeReplaced() throws {
        let payload = try backupPayload()
        let package = try BackupPackageCodec.encode(payload: payload, exportedAt: baseDate)
        let url = backupURL
        for _ in 0..<2 { // The second pass replaces the first backup.
            try BackupDirectoryStore.writePackage(package, to: url)
            try Data("finder".utf8).write(to: url.appendingPathComponent(".DS_Store"))
            try Data("finder".utf8).write(to: url.appendingPathComponent("receipts/.DS_Store"))
            let (manifest, restored) = try BackupDirectoryStore.readPackage(from: url)
            XCTAssertEqual(manifest, package.manifest)
            XCTAssertEqual(restored, payload)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
    }

    func testChangedMissingLinkedAndExtraFilesAreRejected() throws {
        let manager = FileManager.default
        let vehicles = backupURL.appendingPathComponent("vehicles.json")
        let extra = backupURL.appendingPathComponent("extra.txt")

        try writeBackup()
        try (Data(contentsOf: vehicles) + Data(" ".utf8)).write(to: vehicles)
        assertReadFails { if case .validation(.checksumMismatch("vehicles.json", _, _)) = $0 { true } else { false } }

        try manager.removeItem(at: vehicles)
        assertReadFails { $0 == .missingFile("vehicles.json") }

        let outside = folder.appendingPathComponent("outside.json")
        try Data("[]".utf8).write(to: outside)
        try manager.createSymbolicLink(at: vehicles, withDestinationURL: outside)
        assertReadFails { $0 == .symbolicLinkRejected("vehicles.json") }

        try writeBackup()
        try Data("hi".utf8).write(to: extra)
        assertReadFails { $0 == .validation(.unexpectedFile("extra.txt")) }
        try manager.removeItem(at: extra)
        try manager.createSymbolicLink(
            at: backupURL.appendingPathComponent("receipts/.DS_Store"), withDestinationURL: outside
        )
        assertReadFails { $0 == .symbolicLinkRejected("receipts/.DS_Store") }

        let link = folder.appendingPathComponent("link.glovebookbackup")
        try manager.createSymbolicLink(at: link, withDestinationURL: backupURL)
        XCTAssertThrowsError(try BackupDirectoryStore.readPackage(from: link)) {
            XCTAssertEqual($0 as? BackupDirectoryError, .symbolicLinkRejected("link.glovebookbackup"))
        }
    }

    func testOversizedFilesAreRejectedBeforeLoading() throws {
        try writeBackup()
        let limit = BackupDirectoryStore.maximumFileBytes
        let handle = try FileHandle(forWritingTo: backupURL.appendingPathComponent("records.csv"))
        try handle.truncate(atOffset: UInt64(limit + 1))
        try handle.close()
        let expected = BackupDirectoryError.fileTooLarge(path: "records.csv", bytes: limit + 1, maximum: limit)
        assertReadFails { $0 == expected }
        XCTAssertThrowsError(try BackupDirectoryStore.readFileWrapper(FileWrapper(url: backupURL))) {
            XCTAssertEqual($0 as? BackupDirectoryError, expected)
        }
    }

    func testWritingNeverReplacesUnrelatedFolders() throws {
        let package = try BackupPackageCodec.encode(payload: try backupPayload(), exportedAt: baseDate)
        let photos = folder.appendingPathComponent("Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: false)
        let keep = photos.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: keep)
        XCTAssertThrowsError(try BackupDirectoryStore.writePackage(package, to: photos)) {
            XCTAssertEqual($0 as? BackupDirectoryError, .invalidDirectory("Photos"))
        }
        XCTAssertEqual(try Data(contentsOf: keep), Data("keep".utf8))
    }

    func testFileWrapperRoundTripInMemoryAndFromDisk() throws {
        let payload = try backupPayload()
        let package = try BackupPackageCodec.encode(payload: payload, exportedAt: baseDate)
        let wrapper = try BackupDirectoryStore.makeFileWrapper(for: package)
        wrapper.addRegularFile(withContents: Data("finder".utf8), preferredFilename: ".DS_Store")
        XCTAssertEqual(try BackupDirectoryStore.readFileWrapper(wrapper).payload, payload)

        try wrapper.write(to: backupURL, originalContentsURL: nil)
        XCTAssertEqual(try BackupDirectoryStore.readFileWrapper(FileWrapper(url: backupURL)).payload, payload)
        XCTAssertEqual(try BackupDirectoryStore.readPackage(from: backupURL).payload, payload)

        wrapper.addFileWrapper(link(named: "link.json"))
        XCTAssertThrowsError(try BackupDirectoryStore.readFileWrapper(wrapper)) {
            XCTAssertEqual($0 as? BackupDirectoryError, .symbolicLinkRejected("link.json"))
        }
    }

    // MARK: Receipt files

    func testReceiptFilesSaveLoadDeleteAndStayInsideTheFolder() throws {
        let receipts = folder.appendingPathComponent("Receipts", isDirectory: true)
        let bytes = Data([1, 2, 3])
        try ReceiptFileStore.saveReceipt(jpegData: bytes, filename: "a.jpg", in: receipts)
        XCTAssertEqual(try ReceiptFileStore.loadReceipt(filename: "a.jpg", in: receipts), bytes)
        try ReceiptFileStore.deleteReceipt(filename: "a.jpg", in: receipts)
        try ReceiptFileStore.deleteReceipt(filename: "a.jpg", in: receipts)
        XCTAssertThrowsError(try ReceiptFileStore.loadReceipt(filename: "a.jpg", in: receipts)) {
            XCTAssertEqual($0 as? ReceiptFileError, .missingFile("a.jpg"))
        }

        for name in ["../evil.jpg", "/tmp/evil.jpg", "x/evil.jpg", "..", "", ".jpg", "evil.png", "evil.jpg\n"] {
            let expected = ReceiptFileError.invalidFilename(name)
            XCTAssertThrowsError(try ReceiptFileStore.saveReceipt(jpegData: bytes, filename: name, in: receipts)) {
                XCTAssertEqual($0 as? ReceiptFileError, expected)
            }
            XCTAssertThrowsError(try ReceiptFileStore.loadReceipt(filename: name, in: receipts))
            XCTAssertThrowsError(try ReceiptFileStore.deleteReceipt(filename: name, in: receipts))
        }

        let outside = folder.appendingPathComponent("outside.jpg")
        try bytes.write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: receipts.appendingPathComponent("link.jpg"), withDestinationURL: outside
        )
        let rejected = ReceiptFileError.symbolicLinkRejected("link.jpg")
        XCTAssertThrowsError(try ReceiptFileStore.loadReceipt(filename: "link.jpg", in: receipts)) {
            XCTAssertEqual($0 as? ReceiptFileError, rejected)
        }
        XCTAssertThrowsError(try ReceiptFileStore.saveReceipt(jpegData: Data(), filename: "link.jpg", in: receipts))
        XCTAssertEqual(try ReceiptFileStore.pruneOrphanReceipts(referencedFilenames: [], in: receipts), [])
        XCTAssertEqual(try Data(contentsOf: outside), bytes)
    }

    func testPruningIgnoresCaseAndLeavesOtherFilesAlone() throws {
        XCTAssertEqual(try ReceiptFileStore.pruneOrphanReceipts(
            referencedFilenames: [], in: folder.appendingPathComponent("Missing")
        ), [])
        for name in ["Keep.jpg", "drop-2.jpg", "drop-1.JPG.jpg"] {
            try ReceiptFileStore.saveReceipt(jpegData: Data([1]), filename: name, in: folder)
        }
        try Data([1]).write(to: folder.appendingPathComponent("notes.txt"))
        XCTAssertEqual(
            try ReceiptFileStore.pruneOrphanReceipts(referencedFilenames: ["kEEP.jpg"], in: folder),
            ["drop-1.JPG.jpg", "drop-2.jpg"]
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Keep.jpg", "notes.txt"])
    }
}

// MARK: - Fixtures

extension GlovebookServicesTests {
    private var privateMetadata: [String: Any] {
        [
            "{GPS}": ["Latitude": 37.33, "LatitudeRef": "N", "Longitude": 122.01, "LongitudeRef": "W"],
            "{Exif}": ["DateTimeOriginal": "2026:12:29 10:00:00", "UserComment": "Jane Owner"],
            "{TIFF}": ["Make": "SecretCam", "Model": "SecretCam 9", "Artist": "Jane Owner"],
            "{IPTC}": ["City": "Cupertino", "Byline": ["Jane Owner"]],
        ]
    }

    private func makePhoto(
        width: Int, height: Int, noisy: Bool = false, metadata: [String: Any] = [:], type: UTType = .jpeg
    ) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        if noisy { // Random pixels are the hardest case for the size limit.
            let pixels = try XCTUnwrap(context.data).bindMemory(to: UInt32.self, capacity: width * height)
            var state: UInt32 = 1
            for index in 0..<(width * height) {
                state = state &* 1_664_525 &+ 1_013_904_223
                pixels[index] = (state >> 8) | 0xFF00_0000
            }
        } else {
            context.setFillColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func properties(of image: Data) throws -> [String: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(image as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    private func vehicle(units: String = "usMPG") -> VehicleSnapshot {
        VehicleSnapshot(
            recordID: vehicleID, name: "Family Wagon", year: 2003, make: "Honda", model: "Accord",
            isBEV: units.hasPrefix("bev"), unitPresetRaw: units,
            specs: GloveboxSpecs(
                oilViscosity: "0W-20", licensePlate: "NNAG-2026", vin: "1HGCM82633A004352",
                customNotes: "Sticker says 1hgcm 82633 a004352, plate nnag 2026"
            ),
            updatedAt: baseDate
        )
    }

    private func service(_ index: Int, vehicle: UUID, title: String, receipt: String? = nil) -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: UUID(), vehicleID: vehicle, date: baseDate + Double(index) * 86_400,
            odometer: 10_000 + Double(index) * 100, category: .oilChange, title: title, shopName: "Corner Garage",
            partsCost: 20, laborCost: 30, totalCost: 50, notes: "Checked VIN 1HGCM82633A004352",
            receiptFilename: receipt, createdAt: baseDate, updatedAt: baseDate
        )
    }

    private func fills() -> [FuelEntrySnapshot] {
        (0..<2).map { index in
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: vehicleID, date: baseDate + Double(index) * 86_400,
                odometer: 10_000 + Double(index) * 300, quantity: 10, totalCost: 35,
                receiptFilename: "fuel-\(index).jpg", createdAt: baseDate, updatedAt: baseDate
            )
        }
    }

    private func binderInput() throws -> ResaleBinderInput {
        let photo = try makePhoto(width: 600, height: 800, metadata: privateMetadata)
        return ResaleBinderInput(
            vehicle: vehicle(), fuelEntries: fills(),
            serviceEntries: (0..<30).map {
                service($0, vehicle: vehicleID, title: "Service \($0)", receipt: $0 < 7 ? "r\($0).jpg" : nil)
            } + [service(1, vehicle: UUID(), title: "Other car")],
            maintenanceRules: [MaintenanceRuleSnapshot(
                recordID: UUID(), vehicleID: vehicleID, title: "Tire rotation", intervalMonths: 6,
                intervalDistance: 5_000, lastServiceDate: baseDate, lastServiceOdometer: 10_000, updatedAt: baseDate
            )],
            receiptBlobs: Dictionary(uniqueKeysWithValues: (0..<6).map { ("r\($0).jpg", photo) }),
            generatedAt: baseDate + 40 * 86_400
        )
    }

    private func pdfText(_ data: Data, minimumPages: Int = 1) throws -> String {
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThanOrEqual(document.pageCount, minimumPages)
        return try XCTUnwrap(document.string)
    }

    private var backupURL: URL { folder.appendingPathComponent("Garage.glovebookbackup", isDirectory: true) }

    private func backupPayload() throws -> BackupPayload {
        let photo = try makePhoto(width: 40, height: 30)
        return BackupPayload(
            vehicles: [vehicle()], fuelEntries: fills(),
            serviceEntries: [service(0, vehicle: vehicleID, title: "Oil", receipt: "Oil_1.jpg")],
            receiptBlobs: ["fuel-0.jpg": photo, "fuel-1.jpg": photo + Data([0]), "Oil_1.jpg": photo]
        )
    }

    private func writeBackup() throws {
        try? FileManager.default.removeItem(at: backupURL)
        let package = try BackupPackageCodec.encode(payload: try backupPayload(), exportedAt: baseDate)
        try BackupDirectoryStore.writePackage(package, to: backupURL)
    }

    private func assertReadFails(line: UInt = #line, _ matches: (BackupDirectoryError) -> Bool) {
        XCTAssertThrowsError(try BackupDirectoryStore.readPackage(from: backupURL), line: line) { error in
            XCTAssertTrue((error as? BackupDirectoryError).map(matches) ?? false, "\(error)", line: line)
        }
    }

    private func link(named name: String) -> FileWrapper {
        let link = FileWrapper(symbolicLinkWithDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        link.preferredFilename = name
        return link
    }
}
