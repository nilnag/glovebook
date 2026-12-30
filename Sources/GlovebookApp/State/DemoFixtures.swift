import CoreGraphics
import CoreText
import Foundation
import GlovebookCore
import GlovebookServices
import ImageIO
import UniformTypeIdentifiers

#if DEBUG
/// Sample data for screenshots. It only ever goes into an in-memory store.
enum DemoFixtures {
    static let outbackID = UUID()
    static let ioniqID = UUID()
    static let now = day(2026, 12, 20)
    private static let receiptName = "demo-receipt.jpg"

    static var isRequested: Bool { ProcessInfo.processInfo.environment["GLOVEBOOK_DEMO_MODE"] == "1" }
    static var screen: String? { ProcessInfo.processInfo.environment["GLOVEBOOK_DEMO_SCREEN"] }

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private static func money(_ cents: Int) -> Decimal { Decimal(cents) / 100 }

    static func payload() -> BackupPayload {
        let receipt = receiptJPEG()
        return BackupPayload(
            vehicles: vehicles, fuelEntries: fills + charges, serviceEntries: services(hasReceipt: receipt != nil),
            maintenanceRules: rules, receiptBlobs: receipt.map { [receiptName: $0] } ?? [:]
        )
    }

    private static var vehicles: [VehicleSnapshot] {
        [
            VehicleSnapshot(
                recordID: outbackID, name: "2022 Touring Wagon", year: 2022, make: "Sample", model: "Touring Wagon",
                unitPresetRaw: UnitPreset.usMPG.rawValue,
                specs: GloveboxSpecs(
                    oilViscosity: "0W-20", oilFilterCode: "SAMPLE-20", tirePSIFront: "33", tirePSIRear: "32",
                    wiperSizes: "26\" / 16\"", coolantNotes: "Blue, 50/50 premix", licensePlate: "SAMPLE1", vin: "SAMPLEVIN00000001"
                ),
                updatedAt: now
            ),
            VehicleSnapshot(
                recordID: ioniqID, name: "2025 Compact EV", year: 2025, make: "Sample", model: "Compact EV", isBEV: true,
                unitPresetRaw: UnitPreset.bevMiles.rawValue,
                specs: GloveboxSpecs(tirePSIFront: "36", tirePSIRear: "36", wiperSizes: "26\" / 16\""), updatedAt: now
            ),
        ]
    }

    private static var fills: [FuelEntrySnapshot] {
        let rows: [(month: Int, day: Int, odometer: Double, gallons: Double, cents: Int)] = [
            (5, 2, 35_310, 14.2, 4_814), (5, 17, 35_702, 13.6, 4_570), (6, 3, 36_118, 14.1, 4_864),
            (6, 22, 36_470, 12.3, 4_231), (7, 5, 36_889, 13.9, 4_712), (7, 20, 37_341, 14.6, 4_920),
            (8, 2, 37_702, 7.1, 2_364), (8, 10, 37_985, 13.8, 4_609), (8, 26, 38_402, 13.7, 4_535),
            (9, 12, 38_846, 14.9, 4_872), (9, 27, 39_268, 14.0, 4_508), (10, 14, 39_902, 14.3, 4_562),
            (10, 30, 40_331, 14.4, 4_550), (11, 14, 40_775, 15.2, 4_742), (11, 29, 41_254, 16.6, 5_146),
            (12, 8, 41_708, 16.0, 4_944), (12, 18, 42_180, 16.7, 5_127),
        ]
        return rows.map { row in
            let date = day(2026, row.month, row.day)
            return FuelEntrySnapshot(
                recordID: UUID(), vehicleID: outbackID, date: date, odometer: row.odometer, quantity: row.gallons,
                totalCost: money(row.cents), isFull: row.odometer != 37_702, missedPrevious: row.odometer == 39_902,
                createdAt: date, updatedAt: date
            )
        }
    }

    private static var charges: [FuelEntrySnapshot] {
        let rows: [(month: Int, day: Int, odometer: Double, kWh: Double, cents: Int, start: Double, end: Double)] = [
            (10, 24, 8_210, 41.0, 1_394, 28, 80), (11, 9, 8_402, 48.6, 1_652, 19, 80),
            (11, 23, 8_561, 47.5, 1_710, 30, 90), (12, 5, 8_742, 38.2, 1_299, 32, 81),
            (12, 17, 8_920, 45.4, 1_544, 23, 80),
        ]
        return rows.map { row in
            let date = day(2026, row.month, row.day)
            return FuelEntrySnapshot(
                recordID: UUID(), vehicleID: ioniqID, date: date, odometer: row.odometer, quantity: row.kWh,
                totalCost: money(row.cents), startSoCPercent: row.start, endSoCPercent: row.end,
                createdAt: date, updatedAt: date
            )
        }
    }

    private static func services(hasReceipt: Bool) -> [ServiceEntrySnapshot] {
        func entry(
            _ date: Date, _ odometer: Double, _ category: ServiceCategory, _ title: String, shop: String?,
            parts: Int, labor: Int, notes: String = "", receipt: String? = nil
        ) -> ServiceEntrySnapshot {
            ServiceEntrySnapshot(
                recordID: UUID(), vehicleID: outbackID, date: date, odometer: odometer, category: category,
                title: title, isDIY: shop == nil, shopName: shop, partsCost: money(parts), laborCost: money(labor),
                totalCost: money(parts + labor), notes: notes, receiptFilename: receipt, createdAt: date, updatedAt: date
            )
        }
        return [
            entry(day(2026, 7, 1), 36_560, .oilChange, "Oil & filter change", shop: "Corner Garage", parts: 4_850,
                  labor: 3_500, notes: "0W-20 synthetic, 5.1 qt", receipt: hasReceipt ? receiptName : nil),
            entry(day(2026, 8, 15), 38_110, .filters, "Cabin air filter", shop: nil, parts: 1_899, labor: 0),
            entry(day(2026, 10, 4), 39_500, .tires, "Tire rotation & balance", shop: "Corner Garage", parts: 0, labor: 4_500),
            entry(day(2026, 11, 21), 41_010, .brakes, "Front brake pads", shop: "Corner Garage", parts: 9_600, labor: 11_000),
            entry(day(2026, 12, 12), 41_900, .other, "Wiper blades", shop: nil, parts: 3_450, labor: 0),
        ]
    }

    private static var rules: [MaintenanceRuleSnapshot] {
        func rule(_ title: String, _ months: Int, _ miles: Double?, _ last: Date, _ odometer: Double?) -> MaintenanceRuleSnapshot {
            MaintenanceRuleSnapshot(
                recordID: UUID(), vehicleID: outbackID, title: title, intervalMonths: months, intervalDistance: miles,
                lastServiceDate: last, lastServiceOdometer: odometer, updatedAt: now
            )
        }
        return [
            rule("Oil & filter", 6, 6_000, day(2026, 7, 1), 36_560),
            rule("Annual inspection", 12, nil, day(2025, 12, 20), nil),
            rule("Tire rotation", 6, 6_000, day(2026, 10, 4), 39_500),
            rule("Engine air filter", 24, 30_000, day(2025, 9, 6), 26_400),
        ]
    }

    /// Drawn with CoreGraphics so it works on iPhone, iPad, and Mac. The app's own cleaner then removes metadata.
    private static func receiptJPEG() -> Data? {
        let (width, height) = (600, 800)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let text = "CORNER GARAGE\nSample receipt\n\nJul 1, 2026\n\nOil & filter change\n0W-20 synthetic\n\nThank you"
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: CTFontCreateWithName("Menlo-Bold" as CFString, 34, nil),
            kCTForegroundColorAttributeName: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
        ]
        guard let line = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary) else { return nil }
        let path = CGPath(rect: CGRect(x: 50, y: 40, width: 500, height: 700), transform: nil)
        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(line), CFRange(), path, nil)
        CTFrameDraw(frame, context)

        let output = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return try? ReceiptImageProcessor.sanitizeAndCompress(output as Data).jpegData
    }
}
#endif
