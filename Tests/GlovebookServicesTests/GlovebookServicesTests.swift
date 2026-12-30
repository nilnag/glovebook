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
    }

    func testPrivateDataAnywhereInAJPEGIsDetectedAndRemoved() throws {
        let clean = try ReceiptImageProcessor.sanitizeAndCompress(makePhoto(width: 80, height: 60, noisy: true)).jpegData
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(clean))
        let text = Data("plate NNAG-2026".utf8)
        let comment = Data([0xFF, 0xFE, 0, UInt8(text.count + 2)]) + text
        let exif = Data([0xFF, 0xE1, 0, 8]) + Data("Exif\0\0".utf8)
        let end = clean.count - 2 // The end marker takes two bytes.
        let dirty: [(String, Data)] = [
            ("comment after the end", clean + comment),
            ("one extra byte", clean + Data([0])),
            ("second image", clean + clean),
            ("comment after the scan", clean.prefix(end) + comment + clean.suffix(2)),
            ("Exif after the scan", clean.prefix(end) + exif + clean.suffix(2)),
            ("comment between scans", clean.prefix(end) + comment + scan(of: clean) + clean.suffix(2)),
            ("empty Exif in the header", clean.prefix(2) + exif + clean.dropFirst(2)),
            ("unknown segment", clean.prefix(2) + Data([0xFF, 0xF0, 0, 4, 1, 2]) + clean.dropFirst(2)),
            ("no end marker", clean.prefix(end)),
        ]
        for (name, photo) in dirty {
            XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(photo), name)
            guard name != "no end marker" else { continue }
            let cleaned = try ReceiptImageProcessor.preparedForStorage(photo)
            XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(cleaned), name)
            XCTAssertNil(cleaned.range(of: text), name)
        }
        // Several scans, stuffed bytes, and restart markers are normal parts of a picture.
        let pixels = Data([0x12, 0xFF, 0x00, 0xFE, 0xFF, 0xD0, 0x34, 0xFF, 0xD7])
        let progressive = clean.prefix(end) + scan(of: clean) + pixels + clean.suffix(2)
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(progressive))
    }

    func testGIFCommentsAndExtraBytesAreDetected() throws {
        let clean = try makePhoto(width: 40, height: 30, type: .gif)
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(clean))
        let comment = Data([0x21, 0xFE, 5]) + Data("plate".utf8) + Data([0])
        let xmp = Data([0x21, 0xFF, 11]) + Data("XMP DataXMP".utf8) + Data([1, 65, 0])
        let loop = Data([0x21, 0xFF, 11]) + Data("NETSCAPE2.0".utf8) + Data([3, 1, 0, 0, 0])
        for (name, extra, isSensitive) in [("comment", comment, true), ("XMP", xmp, true), ("loop", loop, false)] {
            let photo = clean.dropLast() + extra + clean.suffix(1)
            XCTAssertEqual(ReceiptImageProcessor.containsSensitiveMetadata(photo), isSensitive, name)
        }
        XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(clean + Data("plate".utf8)))
        XCTAssertTrue(ReceiptImageProcessor.containsSensitiveMetadata(clean.dropLast()))
        let stored = try ReceiptImageProcessor.preparedForStorage(clean.dropLast() + comment + clean.suffix(1))
        XCTAssertTrue(stored.starts(with: [0xFF, 0xD8]))
        XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(stored))
    }

    func testPhotosFromBackupsStayIdenticalOnlyWhenCleanAndReadable() throws {
        let clean = try ReceiptImageProcessor.sanitizeAndCompress(makePhoto(width: 80, height: 60)).jpegData
        XCTAssertEqual(try ReceiptImageProcessor.preparedForStorage(clean), clean)
        for photo in try [makePhoto(width: 80, height: 60, metadata: privateMetadata), makePhoto(width: 8, height: 8, type: .png)] {
            let stored = try ReceiptImageProcessor.preparedForStorage(photo)
            XCTAssertTrue(stored.starts(with: [0xFF, 0xD8]))
            XCTAssertFalse(ReceiptImageProcessor.containsSensitiveMetadata(stored))
        }
        let limit = BackupDirectoryStore.maximumFileBytes
        XCTAssertThrowsError(try ReceiptImageProcessor.preparedForStorage(Data(count: limit + 1))) {
            XCTAssertEqual($0 as? ReceiptImageError, .inputTooLarge(bytes: limit + 1, maximum: limit))
        }
        for damaged in [Data(), Data("not a photo".utf8), clean.dropLast(2), try pixelBomb()] {
            XCTAssertThrowsError(try ReceiptImageProcessor.preparedForStorage(damaged))
        }
    }

    func testPreviewImagesHaveTheSameLimits() throws {
        let sideways = try makePhoto(width: 2_000, height: 1_000, metadata: [kCGImagePropertyOrientation as String: 6])
        let preview = try ReceiptImageProcessor.decodePreviewImage(sideways)
        XCTAssertEqual([preview.width, preview.height], [450, 900])
        let small = try ReceiptImageProcessor.decodePreviewImage(sideways, maxLongEdge: 100)
        XCTAssertEqual([small.width, small.height], [50, 100])

        let limit = ReceiptImageProcessor.maximumInputBytes
        let photo = try makePhoto(width: 200, height: 100, noisy: true)
        for (data, expected) in [
            (Data(), ReceiptImageError.emptyInput), (Data("not a photo".utf8), .unreadableImage),
            (Data(count: limit + 1), .inputTooLarge(bytes: limit + 1, maximum: limit)),
            (photo.prefix(photo.count / 2), .unreadableImage),
            (try pixelBomb(), .tooManyPixels(width: 16_000, height: 16_000)),
        ] {
            XCTAssertThrowsError(try ReceiptImageProcessor.decodePreviewImage(data)) {
                XCTAssertEqual($0 as? ReceiptImageError, expected)
            }
        }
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
        let with = try ResaleBinderPDFRenderer.render(
            input: input, options: ResaleBinderOptions(includeReceiptThumbnails: true)
        )
        // Printed invoices can show the VIN, plate, and address, so photos are off unless the owner adds them.
        XCTAssertFalse(ResaleBinderOptions().includeReceiptThumbnails)
        let without = try ResaleBinderPDFRenderer.render(input: input)
        XCTAssertGreaterThan(with.count, without.count)
        XCTAssertNotNil(with.range(of: Data("/Subtype /Image".utf8)))
        XCTAssertNil(without.range(of: Data("/Subtype /Image".utf8)))
        XCTAssertNil(with.range(of: Data("SecretCam".utf8)))
        XCTAssertTrue(try pdfText(with).contains("Receipt image not available."), "A missing photo is reported")
    }

    func testBinderHidesIdentifiersHoweverTheyAreTyped() throws {
        let notes = [
            "Plate NNAG    2026 seen", "plate n.n.a.g / 2 0 2 6", "NNAG -- (2026)", "N\u{200B}NAG_2026",
            "VIN ends 3A004352", "last eight: 3a00-4352.", "1HGCM826     33A004352",
        ]
        let entries = notes.map { note in
            ServiceEntrySnapshot(
                recordID: UUID(), vehicleID: vehicleID, date: baseDate, category: .repair, title: "Repair",
                totalCost: 1, notes: note + " part X3A0043529", createdAt: baseDate, updatedAt: baseDate
            )
        }
        let input = ResaleBinderInput(vehicle: vehicle(), serviceEntries: entries, generatedAt: baseDate)
        func plain(_ options: ResaleBinderOptions) throws -> String {
            try pdfText(ResaleBinderPDFRenderer.render(input: input, options: options)).uppercased()
                .filter { $0.isLetter || $0.isNumber }.replacingOccurrences(of: "X3A0043529", with: "")
        }
        let hidden = try plain(ResaleBinderOptions())
        XCTAssertFalse(hidden.contains("NNAG2026"))
        XCTAssertFalse(hidden.contains("3A004352"))
        let raw = try pdfText(ResaleBinderPDFRenderer.render(input: input))
        XCTAssertTrue(raw.contains("X3A0043529"), "A longer part number is not the VIN")
        XCTAssertTrue(raw.contains("Plate [hidden] seen"))
        let shown = try plain(ResaleBinderOptions(includeVIN: true, includeLicensePlate: true))
        XCTAssertTrue(shown.contains("NNAG2026") && shown.contains("ENDS3A004352"))
    }

    func testBinderLeavesOutEveryCostOnlyWhenAsked() throws {
        XCTAssertTrue(ResaleBinderOptions().includeCosts)
        let labels = ["Total service cost", "cost per", "Parts $20.00", "Labor $30.00", "Cost", "$50.00"]
        for (units, energyTotal) in [("usMPG", "Total fuel cost"), ("bevMiles", "Total charging cost")] {
            let input = ResaleBinderInput(
                vehicle: vehicle(units: units), fuelEntries: fills(),
                serviceEntries: [service(0, vehicle: vehicleID, title: "Oil service")], generatedAt: baseDate
            )
            let shown = try pdfText(ResaleBinderPDFRenderer.render(input: input))
            for label in labels + [energyTotal] { XCTAssertTrue(shown.contains(label), "\(units) lost \(label)") }

            let hidden = try pdfText(
                ResaleBinderPDFRenderer.render(input: input, options: ResaleBinderOptions(includeCosts: false))
            )
            for kept in ["Oil service", "Corner Garage", "Average efficiency", "Service records"] {
                XCTAssertTrue(hidden.contains(kept), "\(units) lost \(kept)")
            }
            for pattern in [#"\p{Sc}"#, "USD", "(?i)cost", #"\bParts\b"#, #"\bLabor\b"#, #"\d[.,]\d{2}\b"#] {
                XCTAssertNil(hidden.range(of: pattern, options: .regularExpression), "\(units) still shows \(pattern)")
            }
        }
    }

    func testBinderFilenameNeverRevealsAHiddenIdentifier() {
        func filename(_ name: String, vin: Bool, plate: Bool) -> String {
            ResaleBinderPDFRenderer.safeFilename(
                for: VehicleSnapshot(recordID: vehicleID, name: name, unitPresetRaw: "usMPG", updatedAt: baseDate),
                options: ResaleBinderOptions(includeVIN: vin, includeLicensePlate: plate)
            )
        }
        for (vin, plate) in [(false, false), (true, false), (false, true)] {
            XCTAssertEqual(filename("Outback (AB12)", vin: vin, plate: plate), "Vehicle Service Binder")
        }
        for (name, expected) in [
            ("Outback (AB12)", "Outback (AB12) Service Binder"), ("a/b:c\\d\ne", "a b c d e Service Binder"),
            ("../..", "Vehicle Service Binder"), (" \t", "Vehicle Service Binder"), (".hidden", "hidden Service Binder"),
        ] {
            XCTAssertEqual(filename(name, vin: true, plate: true), expected)
        }
        XCTAssertLessThan(filename(String(repeating: "🚙", count: 200), vin: true, plate: true).utf8.count, 250)
    }

    func testBinderUsesTheGivenThresholdsAndNewestReading() throws {
        let rule = MaintenanceRuleSnapshot(
            recordID: UUID(), vehicleID: vehicleID, title: "Tires", intervalDistance: 5_000, lastServiceOdometer: 10_000,
            updatedAt: baseDate
        )
        func text(reading: Double?, on date: Date?, thresholds: ReminderThresholds = ReminderThresholds()) throws -> String {
            let car = VehicleSnapshot(
                recordID: vehicleID, name: "Wagon", unitPresetRaw: "usMPG", odometerReading: reading,
                odometerReadingDate: date, updatedAt: baseDate
            )
            return try pdfText(ResaleBinderPDFRenderer.render(input: ResaleBinderInput(
                vehicle: car, fuelEntries: fills(), maintenanceRules: [rule], generatedAt: baseDate,
                reminderThresholds: thresholds
            )))
        }
        let later = baseDate + 30 * 86_400
        XCTAssertTrue(try text(reading: nil, on: nil).contains("10,300 mi"))
        XCTAssertTrue(try text(reading: 14_000, on: later).contains("14,000 mi"))
        XCTAssertTrue(try text(reading: 14_000, on: baseDate - 1).contains("10,300 mi"), "An older reading does not count")
        // At the same time, the higher odometer is the latest one, whichever record was made last.
        XCTAssertTrue(try text(reading: 10_200, on: baseDate + 86_400).contains("10,300 mi"))
        XCTAssertFalse(try text(reading: 14_000, on: later).contains("Due soon"))
        let wide = ReminderThresholds(soonMiles: 1_000)
        XCTAssertTrue(try text(reading: 14_000, on: later, thresholds: wide).contains("Due soon"))
        XCTAssertTrue(try text(reading: 15_001, on: later).contains("Overdue"))
    }

    /// A backup may hold a vehicle reading without a date. The Garage evaluates the same helper's result.
    func testBinderAndGarageAgreeOnAnUndatedVehicleReading() throws {
        let car = VehicleSnapshot(
            recordID: vehicleID, name: "Wagon", unitPresetRaw: "usMPG", odometerReading: 15_001, updatedAt: baseDate + 60
        )
        let fill = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: vehicleID, date: baseDate, odometer: 12_000, quantity: 10, totalCost: 35,
            createdAt: baseDate, updatedAt: baseDate
        )
        let latest = LatestOdometer.reading(vehicle: car, fuel: [fill], services: [])
        XCTAssertEqual(latest, 15_001)
        let rule = MaintenanceRuleInput(title: "Tires", intervalDistance: 5_000, lastServiceOdometer: 10_000)
        let garage = MaintenanceReminderEvaluator.evaluate(
            rule, currentDate: baseDate + 120, currentOdometer: latest, usesKilometers: false
        )
        XCTAssertEqual(garage.status, .overdue)
        let text = try pdfText(ResaleBinderPDFRenderer.render(input: ResaleBinderInput(
            vehicle: car, fuelEntries: [fill], maintenanceRules: [MaintenanceRuleSnapshot(
                recordID: rule.id, vehicleID: vehicleID, title: rule.title, intervalDistance: rule.intervalDistance,
                lastServiceOdometer: rule.lastServiceOdometer, updatedAt: baseDate
            )], generatedAt: baseDate + 120
        )))
        XCTAssertTrue(text.contains("15,001 mi") && text.contains("Overdue"), text)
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

    func testOnlyRealBackupsAndEmptyFoldersAreReplaced() throws {
        let manager = FileManager.default
        let package = try BackupPackageCodec.encode(payload: try backupPayload(), exportedAt: baseDate)
        let outside = folder.appendingPathComponent("outside")
        try Data("outside".utf8).write(to: outside)
        func add(_ name: String, _ text: String = "keep") throws {
            try Data(text.utf8).write(to: backupURL.appendingPathComponent(name))
        }
        func link(_ name: String) throws {
            try? manager.removeItem(at: backupURL.appendingPathComponent(name))
            try manager.createSymbolicLink(at: backupURL.appendingPathComponent(name), withDestinationURL: outside)
        }
        func makeFolder(_ name: String) throws {
            try manager.createDirectory(at: backupURL.appendingPathComponent(name), withIntermediateDirectories: false)
        }
        let extensionManifest = #"{"manifest_version": 3, "name": "My Extension"}"#
        let refused: [(name: String, startsAsBackup: Bool, change: () throws -> Void)] = [
            ("text named manifest", false, { try add("manifest.json"); try add("keep.txt") }),
            ("browser extension", false, { try add("manifest.json", extensionManifest); try add("background.js") }),
            ("only another app's manifest", false, { try add("manifest.json", extensionManifest) }),
            ("version without contents", false, { try add("manifest.json", #"{"formatVersion": 1}"#) }),
            ("data without a manifest", false, { try add("vehicles.json") }),
            ("empty receipts folder", false, { try makeFolder("receipts") }),
            (".DS_Store folder", false, { try makeFolder(".DS_Store"); try add(".DS_Store/keep.txt") }),
            (".DS_Store link", false, { try link(".DS_Store") }),
            ("backup with an extra file", true, { try add("keep.txt") }),
            ("backup with an extra folder", true, { try makeFolder("Photos") }),
            ("backup with an extra photo", true, { try add("receipts/holiday.jpg") }),
            ("backup with a linked manifest", true, { try link("manifest.json") }),
            ("backup with a linked photo", true, { try link("receipts/Oil_1.jpg") }),
            ("backup with a .DS_Store folder", true, { try makeFolder("receipts/.DS_Store") }),
        ]
        for (name, startsAsBackup, change) in refused {
            if startsAsBackup { try writeBackup() } else {
                try? manager.removeItem(at: backupURL)
                try manager.createDirectory(at: backupURL, withIntermediateDirectories: false)
            }
            try change()
            let before = try contents(of: backupURL)
            XCTAssertThrowsError(try BackupDirectoryStore.writePackage(package, to: backupURL), name) {
                XCTAssertEqual($0 as? BackupDirectoryError, .invalidDirectory("Garage.glovebookbackup"), name)
            }
            XCTAssertEqual(try contents(of: backupURL), before, name)
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("outside".utf8))

        // A damaged backup can be replaced, and so can a folder that Finder has only opened.
        try writeBackup()
        try add("vehicles.json", "damaged")
        try manager.removeItem(at: backupURL.appendingPathComponent("records.csv"))
        try BackupDirectoryStore.writePackage(package, to: backupURL)
        XCTAssertNoThrow(try BackupDirectoryStore.readPackage(from: backupURL))
        try manager.removeItem(at: backupURL)
        try manager.createDirectory(at: backupURL, withIntermediateDirectories: false)
        try add(".DS_Store", "finder")
        try BackupDirectoryStore.writePackage(package, to: backupURL)
        XCTAssertNoThrow(try BackupDirectoryStore.readPackage(from: backupURL))
    }

    func testFalseFileSizesAreRejectedBeforeLoading() throws {
        let limit = BackupDirectoryStore.maximumFileBytes
        for (size, expected) in [
            (NSNumber(value: -1), BackupDirectoryError.unreadableFile("records.csv")),
            (NSNumber(value: Int64.min), .unreadableFile("records.csv")),
            (NSNumber(value: UInt64.max), .fileTooLarge(path: "records.csv", bytes: .max, maximum: limit)),
        ] {
            let package = try BackupPackageCodec.encode(payload: try backupPayload(), exportedAt: baseDate)
            let wrapper = try BackupDirectoryStore.makeFileWrapper(for: package)
            wrapper.fileWrappers?["records.csv"]?.fileAttributes[FileAttributeKey.size.rawValue] = size
            XCTAssertThrowsError(try BackupDirectoryStore.readFileWrapper(wrapper)) {
                XCTAssertEqual($0 as? BackupDirectoryError, expected)
            }
        }
    }

    func testPipesAreRefusedWithoutWaiting() throws {
        try writeBackup()
        let name = "Oil_1.jpg", receipts = backupURL.appendingPathComponent("receipts")
        let pipe = receipts.appendingPathComponent(name)
        try FileManager.default.removeItem(at: pipe)
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        assertReadFails { $0 == .validation(.unexpectedFile("receipts/Oil_1.jpg")) }
        XCTAssertThrowsError(try ReceiptFileStore.loadReceipt(filename: name, in: receipts)) {
            XCTAssertEqual($0 as? ReceiptFileError, .unexpectedItem(name))
        }
        // Even a pipe or link that appears after the check cannot be read.
        let descriptor = try PinnedFile.openFolder(receipts.path)
        defer { close(descriptor) }
        XCTAssertThrowsError(try PinnedFile.read(name, in: descriptor, maximumBytes: 10)) {
            XCTAssertEqual($0 as? PinnedFile.Failure, .unexpectedType)
        }
        XCTAssertThrowsError(try PinnedFile.read("fuel-0.jpg", in: descriptor, maximumBytes: 10)) {
            guard case .tooLarge? = $0 as? PinnedFile.Failure else { return XCTFail("\($0)") }
        }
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
        let huge = receipts.appendingPathComponent("huge.jpg")
        try Data().write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(BackupDirectoryStore.maximumFileBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try ReceiptFileStore.loadReceipt(filename: "huge.jpg", in: receipts)) {
            XCTAssertEqual($0 as? ReceiptFileError, .fileTooLarge("huge.jpg"))
        }
        try FileManager.default.removeItem(at: huge)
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

    /// The scan header and compressed pixels of a JPEG with a single scan.
    private func scan(of jpeg: Data) -> Data {
        guard let start = jpeg.range(of: Data([0xFF, 0xDA]))?.lowerBound else { return Data() }
        return jpeg[start..<(jpeg.count - 2)]
    }

    /// A valid 256-megapixel PNG in about 32 KB: one black bit per pixel compresses very well.
    private func pixelBomb() throws -> Data {
        let side = 16_000
        let rows = Data(count: side * (side / 8 + 1))
        func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        func chunk(_ type: String, _ body: Data) -> Data {
            let content = Data(type.utf8) + body
            let checksum = content.reduce(UInt32.max) { crc, byte in
                (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value >> 1 ^ (value & 1 == 1 ? 0xEDB8_8320 : 0) }
            }
            return bytes(UInt32(body.count)) + content + bytes(~checksum)
        }
        let deflated = try (rows as NSData).compressed(using: .zlib) as Data
        let pixels = Data([0x78, 0x9C]) + deflated + bytes(UInt32(rows.count % 65_521) << 16 | 1)
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            + chunk("IHDR", bytes(UInt32(side)) + bytes(UInt32(side)) + Data([1, 0, 0, 0, 0]))
            + chunk("IDAT", pixels) + chunk("IEND", Data())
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

    /// Every item below a folder, with the bytes of plain files. Links are named but not followed.
    private func contents(of url: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: url.path) {
            let item = url.appendingPathComponent(path)
            let isFile = try FileManager.default.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType == .typeRegular
            result[path] = isFile ? try Data(contentsOf: item) : Data()
        }
        return result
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
