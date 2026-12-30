import Foundation
import XCTest
@testable import GlovebookCore

final class BackupPackageTests: XCTestCase {
    private typealias Codec = BackupPackageCodec
    private let exportedAt = Date(timeIntervalSinceReferenceDate: 820_000_000.123456)
    private let baseDate = Date(timeIntervalSinceReferenceDate: 819_000_000)

    // MARK: Round trip

    func testExportWipeRestoreReturnsIdenticalRecordsAndReceiptBytes() throws {
        let original = samplePayload()
        let package = try Codec.encode(payload: original, exportedAt: exportedAt)

        XCTAssertEqual(Set(package.files.keys), [
            "manifest.json", "vehicles.json", "fuel_entries.json", "service_entries.json",
            "maintenance_rules.json", "records.csv", "receipts/fuel-1.jpg", "receipts/service_1.jpg",
        ])
        XCTAssertEqual(
            Set(package.manifest.sha256ByRelativePath.keys),
            Set(package.files.keys).subtracting(["manifest.json"])
        )
        for (path, checksum) in package.manifest.sha256ByRelativePath {
            XCTAssertEqual(checksum, Codec.sha256Hex(try XCTUnwrap(package.files[path])), path)
        }

        let (manifest, decoded) = try Codec.decode(files: package.files)
        XCTAssertEqual(manifest, package.manifest)
        XCTAssertEqual(manifest.formatVersion, 1)
        XCTAssertEqual(manifest.exportedAt, exportedAt)

        let restored = try Codec.applyRestore(existing: BackupPayload(), incoming: decoded, strategy: .mergeByRecordID)
        XCTAssertEqual(restored.vehicles, original.vehicles)
        XCTAssertEqual(restored.fuelEntries, original.fuelEntries)
        XCTAssertEqual(restored.serviceEntries, original.serviceEntries)
        XCTAssertEqual(restored.maintenanceRules, original.maintenanceRules)
        XCTAssertEqual(restored.receiptBlobs, original.receiptBlobs)
    }

    func testEmptyPayloadRoundTrips() throws {
        let package = try Codec.encode(payload: BackupPayload(), exportedAt: exportedAt)
        XCTAssertEqual(try Codec.decode(files: package.files).payload, BackupPayload())
    }

    func testEncodingIsDeterministic() throws {
        let first = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        let second = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        XCTAssertEqual(first, second)
    }

    func testSHA256HexMatchesKnownVectors() {
        XCTAssertEqual(
            Codec.sha256Hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            Codec.sha256Hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testDatesAndDecimalsRoundTripExactly() throws {
        let intervals: [TimeInterval] = [
            0, 0.5, -0.25, 820_000_000.999_999_9, 819_123_456.000_000_1, 1_234_567_890.123_456_7, -978_307_200.75,
            Date.distantPast.timeIntervalSinceReferenceDate, Date.distantFuture.timeIntervalSinceReferenceDate,
            252_423_993_599,
        ]
        let costs = ["0", "0.01", "43.194255", "12345678901234567890.123456789", "5.10"]
        let fuel = intervals.enumerated().map { index, interval in
            makeFuel(
                id(100 + index), cost: Decimal(string: costs[index % costs.count])!,
                date: Date(timeIntervalSinceReferenceDate: interval),
                updatedAt: Date(timeIntervalSinceReferenceDate: interval)
            )
        }
        let package = try Codec.encode(
            payload: BackupPayload(vehicles: [makeVehicle(id(1))], fuelEntries: fuel),
            exportedAt: exportedAt
        )
        XCTAssertEqual(try Codec.decode(files: package.files).payload.fuelEntries, fuel)
    }

    func testDatesUseISO8601Text() throws {
        let vehicle = makeVehicle(id(1), updatedAt: Date(timeIntervalSinceReferenceDate: 0))
        let package = try Codec.encode(payload: BackupPayload(vehicles: [vehicle]), exportedAt: exportedAt)
        XCTAssertTrue(text(package.files["vehicles.json"]).contains("\"updatedAt\":\"2001-01-01T00:00:00Z\""))
    }

    // MARK: Checksums and file list

    func testSingleFlippedByteInAnyFileIsRejected() throws {
        let package = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        for path in package.files.keys where path != "manifest.json" {
            var files = package.files
            var bytes = [UInt8](try XCTUnwrap(files[path]))
            bytes[bytes.count / 2] ^= 0x01
            files[path] = Data(bytes)
            let expected = try XCTUnwrap(package.manifest.sha256ByRelativePath[path])
            assertDecode(
                files, throws: .checksumMismatch(path: path, expected: expected, actual: Codec.sha256Hex(Data(bytes)))
            )
        }
    }

    func testMissingFilesAreRejected() throws {
        let package = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        for path in package.files.keys {
            var files = package.files
            files[path] = nil
            assertDecode(files, throws: .missingFile(path))
        }
    }

    func testUntrustedExtraFilesAreRejected() throws {
        let package = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        // The first name is never allowed. The second is a valid receipt path the manifest does not list.
        for path in ["payload.sh", "receipts/extra.jpg"] {
            var files = package.files
            files[path] = Data("extra".utf8)
            assertDecode(files, throws: .unexpectedFile(path))
        }
        // Listing an unknown file in the manifest does not make it acceptable.
        var listed = package.files
        listed["payload.sh"] = Data("extra".utf8)
        try editManifest(&listed) { manifest in
            var checksums = manifest["sha256ByRelativePath"] as? [String: String] ?? [:]
            checksums["payload.sh"] = Codec.sha256Hex(Data("extra".utf8))
            manifest["sha256ByRelativePath"] = checksums
        }
        assertDecode(listed, throws: .unexpectedFile("payload.sh"))
    }

    func testUnsafePackagePathsAreRejected() throws {
        let package = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        let paths = [
            "", "../evil.jpg", "/etc/passwd", "sub/a.jpg", "sub\\a.jpg", "a\0.jpg", "receipts/", "receipts/../evil.jpg",
            "receipts/sub/a.jpg", "receipts/a.png", "receipts/a\0.jpg", "receipts\\a.jpg", "receipts/\u{301}a.jpg",
        ]
        for path in paths {
            var files = package.files
            files[path] = Data([1])
            assertDecode(files, throws: .invalidPath(path))

            var listed = package.files
            try editManifest(&listed) { manifest in
                var checksums = manifest["sha256ByRelativePath"] as? [String: String] ?? [:]
                checksums[path] = "00"
                manifest["sha256ByRelativePath"] = checksums
            }
            assertDecode(listed, throws: .invalidPath(path))
        }
    }

    // MARK: Receipt filenames

    func testReceiptFilenameRules() {
        let valid = [
            "a.jpg", "9F1C2D3E-0000-4000-8000-0123456789AB.jpg", "fuel_1-b.v2.jpg",
            String(repeating: "a", count: 124) + ".jpg",
        ]
        for name in valid { XCTAssertTrue(Codec.isValidReceiptFilename(name), name) }
        for name in invalidReceiptNames { XCTAssertFalse(Codec.isValidReceiptFilename(name), name.debugDescription) }
    }

    func testInvalidReceiptFilenamesAreRejectedEverywhere() throws {
        for name in invalidReceiptNames {
            let fuel = BackupPayload(fuelEntries: [makeFuel(id(1), receipt: name)], receiptBlobs: [name: Data([1])])
            assertEncode(fuel, throws: .invalidPath(name))
            let service = BackupPayload(serviceEntries: [makeService(id(1), receipt: name)], receiptBlobs: [name: Data([1])])
            assertEncode(service, throws: .invalidPath(name))
            assertEncode(BackupPayload(receiptBlobs: [name: Data([1])]), throws: .invalidPath(name))

            let json = try JSONEncoder().encode(makeFuel(id(1), receipt: name))
            assertThrows(.invalidPath(name)) { try JSONDecoder().decode(FuelEntrySnapshot.self, from: json) }
        }
    }

    func testMissingReceiptBlobIsRejectedOnEncodeAndDecode() throws {
        var payload = samplePayload()
        payload.receiptBlobs["fuel-1.jpg"] = nil
        assertEncode(payload, throws: .missingReceiptBlob("fuel-1.jpg"))

        // A package whose manifest consistently omits the receipt still fails.
        var files = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt).files
        files["receipts/fuel-1.jpg"] = nil
        try editManifest(&files) { manifest in
            var checksums = manifest["sha256ByRelativePath"] as? [String: String] ?? [:]
            checksums["receipts/fuel-1.jpg"] = nil
            manifest["sha256ByRelativePath"] = checksums
            manifest["receiptCount"] = 1
        }
        assertDecode(files, throws: .missingReceiptBlob("fuel-1.jpg"))
    }

    // MARK: Manifest and record validation

    func testUnsupportedFormatVersionIsRejectedEvenWhenLayoutChanged() throws {
        let package = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        for version in [0, 2, 99] {
            var files = package.files
            try editManifest(&files) { $0["formatVersion"] = version }
            assertDecode(files, throws: .unsupportedFormatVersion(version))
            files["manifest.json"] = Data("{\"formatVersion\":\(version)}".utf8)
            assertDecode(files, throws: .unsupportedFormatVersion(version))
        }
    }

    func testCountMismatchesAreRejected() throws {
        let package = try Codec.encode(payload: samplePayload(), exportedAt: exportedAt)
        let keys = ["vehicleCount", "fuelEntryCount", "serviceEntryCount", "maintenanceRuleCount", "receiptCount"]
        for key in keys {
            var files = package.files
            try editManifest(&files) { $0[key] = 7 }
            XCTAssertThrowsError(try Codec.decode(files: files), key) { error in
                guard case .countMismatch = error as? BackupValidationError else {
                    return XCTFail("\(key): expected countMismatch, got \(error)")
                }
            }
        }
    }

    func testDuplicateRecordIDsAreRejectedOnEncodeAndDecode() throws {
        let sample = samplePayload()
        var payloads = [BackupPayload](repeating: sample, count: 4)
        payloads[0].vehicles.append(sample.vehicles[0])
        payloads[1].fuelEntries.append(sample.fuelEntries[0])
        payloads[2].serviceEntries.append(sample.serviceEntries[0])
        payloads[3].maintenanceRules.append(sample.maintenanceRules[0])
        let duplicates = [
            sample.vehicles[0].recordID, sample.fuelEntries[0].recordID,
            sample.serviceEntries[0].recordID, sample.maintenanceRules[0].recordID,
        ]
        for (payload, duplicate) in zip(payloads, duplicates) {
            assertEncode(payload, throws: .duplicateRecordID(duplicate))
        }

        var files = try Codec.encode(payload: sample, exportedAt: exportedAt).files
        let array = text(files["vehicles.json"])
        let object = String(array.dropFirst().dropLast())
        try replace("vehicles.json", with: "[\(object),\(object)]", in: &files) { $0["vehicleCount"] = 2 }
        assertDecode(files, throws: .duplicateRecordID(duplicates[0]))
    }

    func testNonFiniteValuesAreRejectedOnEncode() {
        let nan = Date(timeIntervalSinceReferenceDate: .nan)
        let infinite = Date(timeIntervalSinceReferenceDate: .infinity)
        let cases: [(BackupPayload, String)] = [
            (BackupPayload(vehicles: [makeVehicle(id(1), updatedAt: nan)]), "vehicle.updatedAt"),
            (BackupPayload(fuelEntries: [makeFuel(id(1), odometer: .nan)]), "fuelEntry.odometer"),
            (BackupPayload(fuelEntries: [makeFuel(id(1), quantity: .infinity)]), "fuelEntry.quantity"),
            (BackupPayload(fuelEntries: [makeFuel(id(1), endSoC: -.infinity)]), "fuelEntry.endSoCPercent"),
            (BackupPayload(fuelEntries: [makeFuel(id(1), cost: .nan)]), "fuelEntry.totalCost"),
            (BackupPayload(fuelEntries: [makeFuel(id(1), date: infinite)]), "fuelEntry.date"),
            (BackupPayload(serviceEntries: [makeService(id(1), odometer: .nan)]), "serviceEntry.odometer"),
            (BackupPayload(serviceEntries: [makeService(id(1), partsCost: .nan)]), "serviceEntry.partsCost"),
            (BackupPayload(maintenanceRules: [makeRule(id(1), distance: .nan)]), "maintenanceRule.intervalDistance"),
            (BackupPayload(maintenanceRules: [makeRule(id(1), lastDate: nan)]), "maintenanceRule.lastServiceDate"),
        ]
        for (payload, field) in cases {
            assertEncode(payload, throws: .invalidValue(field))
        }
        assertThrows(.invalidValue("manifest.exportedAt")) {
            try Codec.encode(payload: BackupPayload(), exportedAt: nan)
        }
    }

    func testSnapshotDecodersRejectNonFiniteValues() throws {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"
        )
        let fuel = text(try JSONEncoder().encode(makeFuel(id(1), odometer: 4321)))
        for token in ["\"nan\"", "\"inf\"", "\"-inf\""] {
            let json = Data(fuel.replacingOccurrences(of: "4321", with: token).utf8)
            assertThrows(.invalidValue("fuelEntry.odometer")) {
                try decoder.decode(FuelEntrySnapshot.self, from: json)
            }
        }
        // JSON has no Decimal NaN, but property lists can carry one.
        let plist = try PropertyListEncoder().encode([makeFuel(id(1), cost: .nan)])
        assertThrows(.invalidValue("fuelEntry.totalCost")) {
            try PropertyListDecoder().decode([FuelEntrySnapshot].self, from: plist)
        }
    }

    func testPackageWithNonFiniteOrMalformedJSONIsRejected() throws {
        let package = try Codec.encode(
            payload: BackupPayload(vehicles: [makeVehicle(id(1))], fuelEntries: [makeFuel(id(1), odometer: 4321)]),
            exportedAt: exportedAt
        )
        let json = text(package.files["fuel_entries.json"])
        let edits = [("4321", "NaN"), ("4321", "Infinity"), ("4321", "1e999"), ("4321", "\"nan\""), ("4321", "null")]
        for (old, new) in edits {
            var files = package.files
            try replace("fuel_entries.json", with: json.replacingOccurrences(of: old, with: new), in: &files)
            assertDecode(files, throws: .decodingFailed("fuel_entries.json"))
        }
        for badDate in ["yesterday", "2026-01-01T00:00:00Zjunk", "2026-01-01T00:00:00.Z", "2026-13-01T00:00:00Z"] {
            var files = package.files
            let good = "\"createdAt\":\"2026-12-15T04:00:00Z\""
            XCTAssertTrue(json.contains(good), json)
            let edited = json.replacingOccurrences(of: good, with: "\"createdAt\":\"\(badDate)\"")
            try replace("fuel_entries.json", with: edited, in: &files)
            assertDecode(files, throws: .decodingFailed("fuel_entries.json"))
        }
        var files = package.files
        files["manifest.json"] = Data("not json".utf8)
        assertDecode(files, throws: .decodingFailed("manifest.json"))
    }

    // MARK: CSV

    func testRecordsCSVUsesRFC4180Quoting() throws {
        let payload = BackupPayload(
            vehicles: [makeVehicle(id(1))],
            fuelEntries: [makeFuel(id(2), notes: "Say \"hi\", then\r\nleave")]
        )
        let csv = text(try Codec.encode(payload: payload, exportedAt: exportedAt).files["records.csv"])
        XCTAssertTrue(csv.hasPrefix("record_type,record_id,vehicle_id,vehicle_name,date,odometer,"))
        XCTAssertTrue(csv.contains(",\"Say \"\"hi\"\", then\r\nleave\","), csv)
        XCTAssertTrue(csv.utf8.suffix(2).elementsEqual([13, 10]))
        XCTAssertTrue(csv.contains("fuel,\(id(2).uuidString),\(id(1).uuidString),Daily,"))
    }

    func testRecordsCSVNeutralizesFormulasButJSONKeepsOriginalText() throws {
        for formula in ["=1+1", "+cmd", "-cmd", "@SUM(A1)", " =1+1", "\n+cmd", "\u{FEFF}=1+1"] {
            let payload = BackupPayload(
                vehicles: [VehicleSnapshot(
                    recordID: id(1), name: formula, year: -5, make: formula, model: formula, unitPresetRaw: "usMPG",
                    specs: GloveboxSpecs(customNotes: formula), updatedAt: baseDate
                )],
                fuelEntries: [makeFuel(id(2), notes: formula)],
                serviceEntries: [ServiceEntrySnapshot(
                    recordID: id(3), vehicleID: id(1), date: baseDate, category: .other, title: formula,
                    shopName: formula, totalCost: 30, notes: formula, createdAt: baseDate, updatedAt: baseDate
                )],
                maintenanceRules: [makeRule(id(4), title: formula)]
            )
            let files = try Codec.encode(payload: payload, exportedAt: exportedAt).files
            let csv = try CSVEngine.parse(text(files["records.csv"]))
            let rows = csv.rows.map { Dictionary(uniqueKeysWithValues: zip(csv.headers, $0)) }
            let columns = [["make", "model", "notes"], ["notes"], ["title", "shop_name", "notes"], ["title"]]
            for (row, names) in zip(rows, columns) {
                for name in names + ["vehicle_name"] { XCTAssertEqual(row[name], "'" + formula, name) }
            }
            XCTAssertEqual([rows[0]["year"], rows[1]["odometer"], rows[1]["total_cost"]], ["-5", "12345", "40"])
            XCTAssertEqual(try Codec.decode(files: files).payload, payload)
        }
    }

    // MARK: Restore

    func testMergeKeepsNewerRecordAndIncomingWinsTies() throws {
        let older = baseDate, newer = baseDate.addingTimeInterval(0.001)
        let existing = BackupPayload(
            vehicles: [
                makeVehicle(id(1), name: "existing newer", updatedAt: newer),
                makeVehicle(id(2), name: "existing older", updatedAt: older),
                makeVehicle(id(3), name: "existing tie", updatedAt: older),
                makeVehicle(id(4), name: "existing only", updatedAt: older),
            ],
            serviceEntries: [makeService(id(20), title: "old", updatedAt: older)],
            maintenanceRules: [makeRule(id(30), title: "keep", updatedAt: newer)]
        )
        let incoming = BackupPayload(
            vehicles: [
                makeVehicle(id(5), name: "incoming only", updatedAt: older),
                makeVehicle(id(3), name: "incoming tie", updatedAt: older),
                makeVehicle(id(2), name: "incoming newer", updatedAt: newer),
                makeVehicle(id(1), name: "incoming older", updatedAt: older),
            ],
            serviceEntries: [makeService(id(20), title: "new", updatedAt: newer)],
            maintenanceRules: [makeRule(id(30), title: "ignore", updatedAt: older)]
        )
        let merged = try Codec.applyRestore(existing: existing, incoming: incoming, strategy: .mergeByRecordID)
        XCTAssertEqual(
            merged.vehicles.map(\.name),
            ["existing newer", "incoming newer", "incoming tie", "existing only", "incoming only"]
        )
        XCTAssertEqual(merged.serviceEntries.map(\.title), ["new"])
        XCTAssertEqual(merged.maintenanceRules.map(\.title), ["keep"])
        XCTAssertEqual(try Codec.applyRestore(existing: merged, incoming: incoming, strategy: .mergeByRecordID), merged)
    }

    func testMergePrunesOrphanReceiptsAndPicksBlobFromWinningSide() throws {
        let older = baseDate, newer = baseDate.addingTimeInterval(60)
        let existing = BackupPayload(
            fuelEntries: [
                makeFuel(id(1), receipt: "replaced.jpg", updatedAt: older),
                makeFuel(id(2), receipt: "kept.jpg", updatedAt: newer),
            ],
            serviceEntries: [makeService(id(3), receipt: "shared.jpg", updatedAt: older)],
            receiptBlobs: [
                "replaced.jpg": Data([1]), "kept.jpg": Data([2]), "shared.jpg": Data([3]), "orphan-a.jpg": Data([4]),
            ]
        )
        let incoming = BackupPayload(
            fuelEntries: [
                makeFuel(id(1), receipt: "new.jpg", updatedAt: newer),
                makeFuel(id(2), receipt: "kept.jpg", updatedAt: older),
            ],
            serviceEntries: [makeService(id(3), receipt: "shared.jpg", updatedAt: newer)],
            receiptBlobs: [
                "new.jpg": Data([5]), "kept.jpg": Data([6]), "shared.jpg": Data([7]), "orphan-b.jpg": Data([8]),
            ]
        )
        let merged = try Codec.applyRestore(existing: existing, incoming: incoming, strategy: .mergeByRecordID)
        XCTAssertEqual(
            merged.receiptBlobs, ["new.jpg": Data([5]), "kept.jpg": Data([2]), "shared.jpg": Data([7])]
        )
    }

    func testReplaceAllDropsOldRecordsAndOrphanReceipts() throws {
        let existing = samplePayload()
        var incoming = BackupPayload(
            vehicles: [makeVehicle(id(50))], fuelEntries: [makeFuel(id(51), receipt: "new.jpg")],
            receiptBlobs: ["new.jpg": Data([1]), "orphan.jpg": Data([2])]
        )
        let restored = try Codec.applyRestore(existing: existing, incoming: incoming, strategy: .replaceAll)
        incoming.receiptBlobs["orphan.jpg"] = nil
        XCTAssertEqual(restored, incoming)
    }

    // MARK: Merge receipt collisions

    func testMergeKeepsBothImagesWhenDistinctRecordsShareAReceiptName() throws {
        let fuel = makeFuel(id(3), receipt: "scan.jpg"), service = makeService(id(3), receipt: "scan.jpg")
        let vehicles = [makeVehicle(id(1))]
        let existing = BackupPayload(
            vehicles: vehicles, fuelEntries: [makeFuel(id(2), receipt: "scan.jpg")], receiptBlobs: ["scan.jpg": Data([1])]
        )
        let renamed = "scan-\(Codec.sha256Hex(Data([2])).prefix(8)).jpg"
        for incoming in [
            BackupPayload(vehicles: vehicles, fuelEntries: [fuel], receiptBlobs: ["scan.jpg": Data([2])]),
            BackupPayload(vehicles: vehicles, serviceEntries: [service], receiptBlobs: ["scan.jpg": Data([2])]),
        ] {
            let merged = try mergeTwice(existing, incoming)
            XCTAssertEqual(merged.receiptBlobs, ["scan.jpg": Data([1]), renamed: Data([2])])
            XCTAssertEqual(merged.fuelEntries[0], existing.fuelEntries[0])
            let relinked = merged.serviceEntries.last?.receiptFilename ?? merged.fuelEntries.last?.receiptFilename
            XCTAssertEqual(relinked, renamed)
        }
    }

    func testMergeRenamesAreValidUniqueAndStable() throws {
        let long = String(repeating: "a", count: 124) + ".jpg", hash = Codec.sha256Hex(Data([2])).prefix(8)
        let first = String(repeating: "a", count: 115) + "-\(hash).jpg"
        let second = String(repeating: "a", count: 113) + "-\(hash)-2.jpg"
        // The first rename is already taken by another image, in a different case.
        let taken = first.replacingOccurrences(of: "a-", with: "A-")
        let existing = BackupPayload(
            vehicles: [makeVehicle(id(1))],
            fuelEntries: [makeFuel(id(2), receipt: long), makeFuel(id(3), receipt: taken)],
            receiptBlobs: [long: Data([1]), taken: Data([3])]
        )
        let incoming = BackupPayload(
            vehicles: [makeVehicle(id(1))], fuelEntries: [makeFuel(id(4), receipt: long)], receiptBlobs: [long: Data([2])]
        )
        let merged = try mergeTwice(existing, incoming)
        XCTAssertEqual(merged.fuelEntries.last?.receiptFilename, second)
        XCTAssertEqual(second.utf8.count, 128)
        XCTAssertEqual(merged.receiptBlobs.count, 3)
        XCTAssertEqual(merged.receiptBlobs[second], Data([2]))
    }

    func testMergeSharesIdenticalImagesIgnoringNameCase() throws {
        for name in ["scan.jpg", "SCAN.jpg"] {
            let merged = try mergeTwice(
                BackupPayload(
                    vehicles: [makeVehicle(id(1))], fuelEntries: [makeFuel(id(2), receipt: "scan.jpg")],
                    receiptBlobs: ["scan.jpg": Data([1])]
                ),
                BackupPayload(
                    vehicles: [makeVehicle(id(1))], serviceEntries: [makeService(id(3), receipt: name)],
                    receiptBlobs: [name: Data([1])]
                )
            )
            XCTAssertEqual(merged.receiptBlobs, ["scan.jpg": Data([1])])
            XCTAssertEqual(merged.serviceEntries[0].receiptFilename, "scan.jpg")
        }
    }

    func testIncomingRecordCannotOverwriteANewerRecordsReceipt() throws {
        let kept = makeFuel(id(2), receipt: "kept.jpg", updatedAt: baseDate.addingTimeInterval(60))
        let merged = try mergeTwice(
            BackupPayload(vehicles: [makeVehicle(id(1))], fuelEntries: [kept], receiptBlobs: ["kept.jpg": Data([1])]),
            BackupPayload(
                vehicles: [makeVehicle(id(1))],
                fuelEntries: [makeFuel(id(2), receipt: "kept.jpg"), makeFuel(id(3), receipt: "KEPT.jpg")],
                receiptBlobs: ["kept.jpg": Data([8]), "KEPT.jpg": Data([9])]
            )
        )
        XCTAssertEqual(merged.fuelEntries[0], kept)
        XCTAssertEqual(merged.receiptBlobs["kept.jpg"], Data([1]))
        XCTAssertEqual(merged.receiptBlobs[merged.fuelEntries[1].receiptFilename ?? ""], Data([9]))
        XCTAssertEqual(merged.receiptBlobs.count, 2)
    }

    func testCaseInsensitiveDuplicateReceiptsAreRejected() throws {
        assertEncode(
            BackupPayload(receiptBlobs: ["a.jpg": Data([1]), "A.jpg": Data([1])]), throws: .invalidPath("a.jpg")
        )
        var files = try Codec.encode(payload: BackupPayload(receiptBlobs: ["a.jpg": Data([1])]), exportedAt: exportedAt).files
        files["receipts/A.jpg"] = Data([2])
        try editManifest(&files) { manifest in
            var checksums = manifest["sha256ByRelativePath"] as? [String: String] ?? [:]
            checksums["receipts/A.jpg"] = Codec.sha256Hex(Data([2]))
            manifest["sha256ByRelativePath"] = checksums
            manifest["receiptCount"] = 2
        }
        assertDecode(files, throws: .invalidPath("a.jpg"))
    }

    // MARK: Vehicle units

    func testVehicleUnitsAndRuleMonthsAreValidated() throws {
        for (isBEV, preset, field) in [
            (false, "us", "vehicle.unitPresetRaw"), (false, "unknown", "vehicle.unitPresetRaw"),
            (true, "usMPG", "vehicle.isBEV"), (false, "bevMiles", "vehicle.isBEV"),
        ] {
            let vehicle = makeVehicle(id(1), isBEV: isBEV, preset: preset)
            assertEncode(BackupPayload(vehicles: [vehicle]), throws: .invalidValue(field))
            let json = try JSONEncoder().encode(vehicle)
            assertThrows(.invalidValue(field)) { try JSONDecoder().decode(VehicleSnapshot.self, from: json) }
        }
        func payload(months: Int) -> BackupPayload {
            BackupPayload(
                vehicles: [makeVehicle(id(1), isBEV: true, preset: "bevMiles")],
                maintenanceRules: [
                    MaintenanceRuleSnapshot(
                        recordID: id(2), vehicleID: id(1), title: "Oil", intervalMonths: months, updatedAt: baseDate
                    ),
                ]
            )
        }
        XCTAssertNoThrow(try Codec.encode(payload: payload(months: 1_200), exportedAt: exportedAt))
        assertEncode(payload(months: 1_201), throws: .invalidValue("maintenanceRule intervalMonths out of 1...1200"))
    }

    func testMergeRefusesToMixReadingsInDifferentUnits() throws {
        func vehicle(_ preset: UnitPreset, newer: Bool = false) -> BackupPayload {
            BackupPayload(vehicles: [
                makeVehicle(id(1), preset: preset.rawValue, updatedAt: baseDate.addingTimeInterval(newer ? 60 : 0)),
            ])
        }
        var readings = [BackupPayload](repeating: vehicle(.usMPG), count: 3)
        readings[0].fuelEntries = [makeFuel(id(2))]
        readings[1].serviceEntries = [makeService(id(3), odometer: 100)]
        readings[2].maintenanceRules = [makeRule(id(4), distance: 5_000)]
        let metric = vehicle(.metricLPer100km, newer: true)
        for old in readings {
            // The losing side can be either the existing or the incoming payload.
            for (existing, incoming) in [(old, metric), (metric, old)] {
                assertThrows(.incompatibleVehicleUnits(id(1))) {
                    try Codec.applyRestore(existing: existing, incoming: incoming, strategy: .mergeByRecordID)
                }
                XCTAssertEqual(
                    try Codec.applyRestore(existing: existing, incoming: incoming, strategy: .replaceAll), incoming
                )
            }
        }
        // Records without a distance or quantity are safe, and so are presets that share units.
        var unitless = vehicle(.usMPG)
        unitless.serviceEntries = [makeService(id(3))]
        unitless.maintenanceRules = [makeRule(id(4))]
        XCTAssertEqual(try mergeTwice(unitless, metric).vehicles, metric.vehicles)
        var compatible = vehicle(.metricKmPerLiter)
        compatible.fuelEntries = [makeFuel(id(2))]
        XCTAssertEqual(try mergeTwice(compatible, metric).fuelEntries, compatible.fuelEntries)
    }

    func testMergeChecksOnlyTheUnitsEachRecordUses() throws {
        // Both presets use miles, but one buys US gallons and the other liters.
        let presets: [(UnitPreset, UnitPreset)] = [(.usMPG, .ukImperialMPG), (.ukImperialMPG, .usMPG)]
        for (oldPreset, newPreset) in presets {
            let newer = BackupPayload(vehicles: [
                makeVehicle(id(1), preset: newPreset.rawValue, updatedAt: baseDate.addingTimeInterval(60)),
            ])
            var old = BackupPayload(vehicles: [makeVehicle(id(1), preset: oldPreset.rawValue)])
            old.serviceEntries = [makeService(id(3), odometer: 123)]
            old.maintenanceRules = [
                makeRule(id(4), distance: 5_000),
                MaintenanceRuleSnapshot(
                    recordID: id(5), vehicleID: id(1), title: "Tires", lastServiceOdometer: 123, updatedAt: baseDate
                ),
            ]
            var withFuel = old
            withFuel.fuelEntries = [makeFuel(id(2))]
            for oldIsExisting in [true, false] {
                func merge(_ old: BackupPayload) throws -> BackupPayload {
                    try Codec.applyRestore(
                        existing: oldIsExisting ? old : newer, incoming: oldIsExisting ? newer : old,
                        strategy: .mergeByRecordID
                    )
                }
                let merged = try merge(old)
                XCTAssertEqual(merged.vehicles, newer.vehicles)
                XCTAssertEqual(merged.serviceEntries, old.serviceEntries)
                XCTAssertEqual(merged.maintenanceRules, old.maintenanceRules)
                assertThrows(.incompatibleVehicleUnits(id(1))) { try merge(withFuel) }
            }
        }
    }

    // MARK: Fixtures

    private let invalidReceiptNames = [
        "", ".jpg", ".hidden.jpg", "../evil.jpg", "sub/a.jpg", "sub\\a.jpg", "a.png", "a.JPG", "a\0.jpg", "a..b.jpg",
        "a b.jpg", "a.jpg\n", "\ta.jpg", "é.jpg", "a.jpg.exe", String(repeating: "a", count: 125) + ".jpg",
    ]

    private func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", number))!
    }

    private func samplePayload() -> BackupPayload {
        BackupPayload(
            vehicles: [
                VehicleSnapshot(
                    recordID: id(1), name: "Daily, \"Blue\" 🚙", year: 2019, make: "Honda", model: "Fit",
                    unitPresetRaw: UnitPreset.usMPG.rawValue,
                    specs: GloveboxSpecs(oilViscosity: "0W-20", tirePSIFront: "33", licensePlate: "ABC123", vin: "VIN1"),
                    updatedAt: exportedAt
                ),
            ],
            fuelEntries: [
                makeFuel(id(2), cost: Decimal(string: "43.194255")!, notes: "Line 1\nLine 2", receipt: "fuel-1.jpg"),
                makeFuel(id(3), odometer: 12_650.4, quantity: 9.876, endSoC: 80.5),
            ],
            serviceEntries: [makeService(id(4), odometer: 12_700, partsCost: 31.5, receipt: "service_1.jpg")],
            maintenanceRules: [makeRule(id(5), distance: 5_000, lastDate: baseDate)],
            receiptBlobs: [
                "fuel-1.jpg": Data((0...255).map { UInt8($0) }), "service_1.jpg": Data([0xFF, 0xD8, 0xFF, 0x00, 0xD9]),
            ]
        )
    }

    private func makeVehicle(
        _ id: UUID, name: String = "Daily", isBEV: Bool = false, preset: String = UnitPreset.usMPG.rawValue,
        updatedAt: Date? = nil
    ) -> VehicleSnapshot {
        VehicleSnapshot(recordID: id, name: name, isBEV: isBEV, unitPresetRaw: preset, updatedAt: updatedAt ?? baseDate)
    }

    private func makeFuel(
        _ recordID: UUID, odometer: Double = 12_345, quantity: Double = 10.5, cost: Decimal = 40, endSoC: Double? = nil,
        notes: String = "", receipt: String? = nil, date: Date? = nil, updatedAt: Date? = nil
    ) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: recordID, vehicleID: id(1), date: date ?? baseDate, odometer: odometer, quantity: quantity,
            totalCost: cost, endSoCPercent: endSoC, notes: notes, receiptFilename: receipt,
            createdAt: baseDate, updatedAt: updatedAt ?? baseDate
        )
    }

    private func makeService(
        _ recordID: UUID, title: String = "Oil change", odometer: Double? = nil, partsCost: Decimal = 30,
        receipt: String? = nil, updatedAt: Date? = nil
    ) -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: recordID, vehicleID: id(1), date: baseDate, odometer: odometer, category: .oilChange,
            title: title, isDIY: true, partsCost: partsCost, totalCost: 30, receiptFilename: receipt,
            createdAt: baseDate, updatedAt: updatedAt ?? baseDate
        )
    }

    private func makeRule(
        _ recordID: UUID, title: String = "Oil", distance: Double? = nil, lastDate: Date? = nil, updatedAt: Date? = nil
    ) -> MaintenanceRuleSnapshot {
        MaintenanceRuleSnapshot(
            recordID: recordID, vehicleID: id(1), title: title, intervalMonths: 6, intervalDistance: distance,
            lastServiceDate: lastDate, updatedAt: updatedAt ?? baseDate
        )
    }

    func testSemanticValidationRejectsOutOfRangeAndDanglingVehicle() throws {
        let missingVehicle = id(99)
        let badPayloads: [(String, BackupPayload)] = [
            ("negative quantity", BackupPayload(
                vehicles: [makeVehicle(id(1))],
                fuelEntries: [FuelEntrySnapshot(
                    recordID: id(10), vehicleID: id(1), date: baseDate, odometer: 100, quantity: -2,
                    totalCost: 10, isFull: true, missedPrevious: false, rollbackApproved: false,
                    createdAt: baseDate, updatedAt: baseDate
                )]
            )),
            ("soc out of range", BackupPayload(
                vehicles: [makeVehicle(id(1))],
                fuelEntries: [FuelEntrySnapshot(
                    recordID: id(11), vehicleID: id(1), date: baseDate, odometer: 100, quantity: 10,
                    totalCost: 5, isFull: true, missedPrevious: false, rollbackApproved: false,
                    startSoCPercent: 10, endSoCPercent: 105, createdAt: baseDate, updatedAt: baseDate
                )]
            )),
            ("negative service cost", BackupPayload(
                vehicles: [makeVehicle(id(1))],
                serviceEntries: [ServiceEntrySnapshot(
                    recordID: id(12), vehicleID: id(1), date: baseDate, odometer: 100, category: .oilChange,
                    title: "Oil", isDIY: true, shopName: nil, partsCost: -1, laborCost: 0, totalCost: 0,
                    notes: "", receiptFilename: nil, createdAt: baseDate, updatedAt: baseDate
                )]
            )),
            ("invalid rule interval", BackupPayload(
                vehicles: [makeVehicle(id(1))],
                maintenanceRules: [MaintenanceRuleSnapshot(
                    recordID: id(13), vehicleID: id(1), title: "Oil", intervalMonths: 0,
                    intervalDistance: 5_000, lastServiceDate: baseDate, lastServiceOdometer: 100, updatedAt: baseDate
                )]
            )),
            ("dangling vehicle", BackupPayload(
                vehicles: [makeVehicle(id(1))],
                fuelEntries: [FuelEntrySnapshot(
                    recordID: id(14), vehicleID: missingVehicle, date: baseDate, odometer: 100, quantity: 10,
                    totalCost: 30, isFull: true, missedPrevious: false, rollbackApproved: false,
                    createdAt: baseDate, updatedAt: baseDate
                )]
            )),
        ]
        for (label, payload) in badPayloads {
            XCTAssertThrowsError(try Codec.encode(payload: payload, exportedAt: exportedAt), label) { error in
                guard case BackupValidationError.invalidValue = error else {
                    return XCTFail("\(label): expected invalidValue, got \(error)")
                }
            }
        }
    }

    // MARK: Helpers

    /// Merges, then checks that the result survives a package round trip and that merging again changes nothing.
    private func mergeTwice(_ existing: BackupPayload, _ incoming: BackupPayload) throws -> BackupPayload {
        let merged = try Codec.applyRestore(existing: existing, incoming: incoming, strategy: .mergeByRecordID)
        let package = try Codec.encode(payload: merged, exportedAt: exportedAt)
        XCTAssertEqual(try Codec.decode(files: package.files).payload, merged)
        XCTAssertEqual(try Codec.applyRestore(existing: merged, incoming: incoming, strategy: .mergeByRecordID), merged)
        return merged
    }

    private func text(_ data: Data?) -> String { String(decoding: data ?? Data(), as: UTF8.self) }

    /// Edits the manifest JSON directly, as someone tampering with a package would.
    private func editManifest(_ files: inout [String: Data], _ edit: (inout [String: Any]) -> Void) throws {
        let data = try XCTUnwrap(files["manifest.json"])
        var manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        edit(&manifest)
        files["manifest.json"] = try JSONSerialization.data(withJSONObject: manifest)
    }

    /// Replaces a file and its checksum, so later validation steps are reached.
    private func replace(
        _ path: String, with json: String, in files: inout [String: Data],
        alsoEdit: (inout [String: Any]) -> Void = { _ in }
    ) throws {
        let data = Data(json.utf8)
        files[path] = data
        try editManifest(&files) { manifest in
            var checksums = manifest["sha256ByRelativePath"] as? [String: String] ?? [:]
            checksums[path] = Codec.sha256Hex(data)
            manifest["sha256ByRelativePath"] = checksums
            alsoEdit(&manifest)
        }
    }

    private func assertThrows<T>(
        _ expected: BackupValidationError, line: UInt = #line, _ body: () throws -> T
    ) {
        XCTAssertThrowsError(try body(), "expected \(expected)", line: line) { error in
            XCTAssertEqual(error as? BackupValidationError, expected, "got \(error)", line: line)
        }
    }

    private func assertDecode(_ files: [String: Data], throws expected: BackupValidationError, line: UInt = #line) {
        assertThrows(expected, line: line) { try Codec.decode(files: files) }
    }

    private func assertEncode(_ payload: BackupPayload, throws expected: BackupValidationError, line: UInt = #line) {
        assertThrows(expected, line: line) { try Codec.encode(payload: payload, exportedAt: exportedAt) }
    }
}
