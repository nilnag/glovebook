import GlovebookCore
import ImageIO
import SwiftUI
import UIKit

struct SettingsTrustView: View {
    @Environment(AppViewModel.self) private var model
    @State private var pendingPreset: UnitPreset?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    unitsSection
                    Section {
                        thresholdStepper("Days", value: $model.soonDays, range: 0...180, step: 5, unit: "days")
                        thresholdStepper("Miles", value: $model.soonMiles, range: 0...5_000, step: 100, unit: "mi")
                        thresholdStepper("Kilometers", value: $model.soonKilometers, range: 0...8_000, step: 100, unit: "km")
                        Toggle("Date reminders", isOn: Binding(
                            get: { model.localRemindersEnabled },
                            set: { enabled in Task { await model.setLocalReminders(enabled) } }
                        ))
                    } header: {
                        Text("Show Maintenance as “Soon”")
                    } footer: {
                        Text("Date reminders are sent by this device. Glovebook never asks for your location. Distance updates when you log an entry.")
                    }
                    syncSection
                    trustSection
                    moreAppsSection
                    linksSection
                }
                .navigationTitle("Settings & Trust")
                .task { scrollForDemo(proxy) }
            }
        }
        .confirmationDialog(
            "Change units without converting?", isPresented: Binding(
                get: { pendingPreset != nil }, set: { if !$0 { pendingPreset = nil } }
            ), titleVisibility: .visible, presenting: pendingPreset
        ) { preset in
            Button("Change to \(preset.displayName)", role: .destructive) { apply(preset) }
            Button("Keep Current Units", role: .cancel) {}
        } message: { preset in
            Text(
                "Saved numbers stay the same and are not converted. For example, 100 \(model.activePreset.distanceUnit.symbol) "
                    + "would read as 100 \(preset.distanceUnit.symbol), and \(model.activePreset.quantityUnit.symbol) as \(preset.quantityUnit.symbol)."
            )
        }
    }

    // MARK: Units

    private var unitsSection: some View {
        @Bindable var model = model
        return Section {
            if let vehicle = model.activeVehicle {
                Picker("Units for \(vehicle.name)", selection: Binding(get: { vehicle.preset }, set: choose)) {
                    ForEach(UnitPreset.allCases.filter { $0.isBEV == vehicle.isBEV }, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.navigationLink)
            }
            Picker("Currency", selection: $model.currencyCode) {
                ForEach(Locale.commonISOCurrencyCodes, id: \.self) { code in
                    Text("\(code) – \(Locale.current.localizedString(forCurrencyCode: code) ?? code)").tag(code)
                }
            }
            .pickerStyle(.navigationLink)
        } header: {
            Text("Units")
        } footer: {
            if let vehicle = model.activeVehicle, model.hasReadings(vehicle.recordID) {
                Text("\(vehicle.name) already has readings. Changing its units does not convert them.")
            }
        }
    }

    private func choose(_ preset: UnitPreset) {
        guard let vehicle = model.activeVehicle, preset != vehicle.preset else { return }
        let changesMeaning = preset.distanceUnit != vehicle.preset.distanceUnit
            || preset.quantityUnit != vehicle.preset.quantityUnit
        if changesMeaning && model.hasReadings(vehicle.recordID) { pendingPreset = preset } else { apply(preset) }
    }

    private func apply(_ preset: UnitPreset) {
        guard let old = model.activeVehicle else { return }
        let updated = VehicleSnapshot(
            recordID: old.recordID, name: old.name, year: old.year, make: old.make, model: old.model,
            isBEV: preset.isBEV, unitPresetRaw: preset.rawValue, specs: old.specs, updatedAt: Date()
        )
        Task { _ = await model.saveVehicle(updated) }
    }

    private func thresholdStepper(
        _ title: LocalizedStringKey, value: Binding<Int>, range: ClosedRange<Int>, step: Int, unit: String
    ) -> some View {
        Stepper(value: value, in: range, step: step) {
            LabeledContent(title) { Text("\(value.wrappedValue) \(unit)").monospacedDigit() }
        }
        .accessibilityValue("\(value.wrappedValue) \(unit)")
    }

    // MARK: Sync and trust

    private var syncSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.iCloudSyncEnabled }, set: { enabled in Task { await model.setICloudSync(enabled) } }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Private Sync")
                    SolidPill(
                        text: model.iCloudSyncEnabled ? "On" : model.isICloudBuildEnabled ? "Off" : "Not in this build",
                        fill: model.iCloudSyncEnabled ? GarageTheme.pineButton : GarageTheme.navyButton
                    )
                }
            }
            .disabled(!model.isICloudBuildEnabled || model.isBusy)
        } footer: {
            Text(
                model.isICloudBuildEnabled
                    ? "Optional, and off by default. Data stays in your private Apple storage — Nil Nag has zero server access."
                    : "Personal and open-source builds leave sync out, so all data stays on this device. "
                        + "With sync, data stays in your private Apple storage — Nil Nag has zero server access."
            )
        }
        .id(Anchor.sync)
    }

    private var trustSection: some View {
        Section("Privacy & Trust") {
            Text("No Ads. No GPS. Open Source.")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            trustRow("No Ads", detail: "No trackers or analytics", icon: "hand.raised.fill")
            trustRow("No GPS / Location", detail: "Never requested", icon: "location.slash.fill")
            trustRow("Data Not Collected", detail: "Your log stays yours", icon: "lock.shield.fill")
            trustRow("No developer servers", detail: "No account needed", icon: "server.rack")
            trustRow("GNU AGPL-3.0 Source", detail: "Read and build the code", icon: "chevron.left.forwardslash.chevron.right")
            trustRow("CC BY-NC-ND 4.0 Brand Art", detail: "Icon and screenshots", icon: "paintpalette.fill")
        }
    }

    private func trustRow(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(GarageTheme.muted)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(GarageTheme.pine)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
        .accessibilityElement(children: .combine)
    }

    private var moreAppsSection: some View {
        Section("More Apps by Nil Nag") {
            link("https://nilnag.github.io/shrinkroll/") {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Shrinkroll").font(.subheadline.weight(.semibold))
                        Text("Shrink photos and videos on your device").font(.caption).foregroundStyle(GarageTheme.muted)
                    }
                } icon: { Image(systemName: "film.stack") }
            }
        }
    }

    private var linksSection: some View {
        Section("Help") {
            link("https://nilnag.github.io/glovebook/support.html") { Label("Support", systemImage: "questionmark.circle") }
            link("https://nilnag.github.io/glovebook/privacy.html") { Label("Privacy Policy", systemImage: "hand.raised") }
            link("https://github.com/nilnag/glovebook") { Label("Source Code", systemImage: "curlybraces") }
            link("mailto:nilnag@stevenhay.com") { Label("nilnag@stevenhay.com", systemImage: "envelope") }
            // The App Store gives the app its ID at first submission. Until then this opens the store itself.
            link("https://apps.apple.com") { Label("Rate on the App Store", systemImage: "star") }
        }
    }

    @ViewBuilder private func link(_ address: String, @ViewBuilder label: () -> some View) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) { label().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
        }
    }

    private enum Anchor { case sync }

    private func scrollForDemo(_ proxy: ScrollViewProxy) {
        #if DEBUG
        if DemoFixtures.isRequested, DemoFixtures.screen == "trust" { proxy.scrollTo(Anchor.sync, anchor: .top) }
        #endif
    }
}

// MARK: - Restore preview

struct RestorePreviewSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let preview: BackupPreviewSummary
    @State private var isConfirmingReplace = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Backup Contents") {
                    LabeledContent("Saved", value: preview.exportedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Vehicles", value: "\(preview.vehicleCount)")
                    LabeledContent("Fill-ups and charges", value: "\(preview.fuelEntryCount)")
                    LabeledContent("Services", value: "\(preview.serviceEntryCount)")
                    LabeledContent("Reminders", value: "\(preview.maintenanceRuleCount)")
                    LabeledContent("Receipts", value: "\(preview.receiptCount)")
                }
                Section {
                    Button("Merge with My Log") { restore(.mergeByRecordID) }.buttonStyle(FilledButtonStyle())
                } footer: {
                    Text("Keeps everything on this device and adds the backup. If a record is in both, the newer one stays.")
                }
                Section {
                    Button("Replace My Log") { isConfirmingReplace = true }
                        .buttonStyle(FilledButtonStyle(fill: GarageTheme.crimsonButton))
                } footer: {
                    Text("Deletes everything on this device first, then loads the backup.")
                }
            }
            .disabled(model.isBusy)
            .navigationTitle("Restore Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog("Replace your whole log?", isPresented: $isConfirmingReplace, titleVisibility: .visible) {
                Button("Replace My Log", role: .destructive) { restore(.replaceAll) }
            } message: {
                Text("This deletes every vehicle and record on this device. You cannot undo it.")
            }
        }
    }

    private func restore(_ strategy: BackupMergeStrategy) {
        Task { if await model.restore(preview, strategy: strategy) { dismiss() } }
    }
}

// MARK: - Display text

/// Text and number helpers that every screen shares.
enum Display {
    static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    static func distance(_ value: Double, _ unit: DistanceUnit) -> String { "\(number(value)) \(unit.symbol)" }

    static func efficiency(_ value: Double, _ preset: UnitPreset) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)))) \(preset.efficiencyUnitSymbol)"
    }

    /// Text for an editable field: local decimal mark, no grouping.
    static func field(_ value: Double?) -> String {
        value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) } ?? ""
    }

    static func field(_ value: Decimal, digits: ClosedRange<Int> = 2...2) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(digits)))
    }

    /// Reads typed text in the user's locale. Grouping marks must be in the right place, so `42,5` typed
    /// in a US locale is an error instead of `425`.
    static func parse(_ text: String, locale: Locale = .current) -> Decimal? {
        let mark = locale.decimalSeparator ?? "."
        let group = locale.groupingSeparator ?? ","
        let parts = text.filter { !$0.isWhitespace }.components(separatedBy: mark)
        guard parts.count <= 2, let whole = parts.first else { return nil }
        let groups = group.allSatisfy(\.isWhitespace) ? [whole] : whole.components(separatedBy: group)
        if groups.count > 1 {
            guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let digits = groups.joined()
        let fraction = parts.count == 2 ? parts[1] : ""
        // `wholeNumberValue` also reads the digits that Arabic and Hindi keypads type.
        let values = (digits + fraction).map(\.wholeNumberValue)
        guard !values.isEmpty, values.count <= 18, values.allSatisfy({ $0.map { $0 < 10 } ?? false }) else { return nil }
        let plain = values.compactMap { $0.map(String.init) }.joined()
        return Decimal(string: "\(plain)e-\(fraction.count)", locale: Locale(identifier: "en_US_POSIX"))
    }

    static func parseDouble(_ text: String) -> Double? { parse(text).flatMap { Double($0.description) } }

    static func warning(_ warning: OdometerWarning, unit: DistanceUnit) -> String {
        switch warning {
        case .odometerDecreased(let previous, let current):
            "\(distance(current, unit)) is lower than the last reading, \(distance(previous, unit)). "
                + "If the odometer was replaced or reset, save to restart the efficiency calculation here."
        case .largeOdometerJump(let delta, _):
            "This is \(distance(delta, unit)) more than the last reading. Check for a typing mistake."
        }
    }

    static func error(_ error: any Error, vehicles: [VehicleSnapshot] = []) -> String {
        if let error = error as? CSVParseError { return "Line \(error.line): \(error.message)" }
        guard let error = error as? BackupValidationError else { return error.localizedDescription }
        switch error {
        case .incompatibleVehicleUnits(let id):
            let name = vehicles.first { $0.recordID == id }?.name ?? "A vehicle"
            return "\(name) uses different units in the backup and on this device. Merging would mix them, so nothing changed. "
                + "Match the units first, or replace your log with the backup."
        case .checksumMismatch(let path, _, _):
            return "The backup is damaged: \(path) does not match its checksum. Nothing changed. Try another copy."
        case .unsupportedFormatVersion:
            return "A newer version of Glovebook made this backup. Update the app, then try again."
        case .missingFile(let name), .missingReceiptBlob(let name):
            return "The backup is incomplete: \(name) is missing. Nothing changed."
        case .unexpectedFile(let name), .invalidPath(let name):
            return "The backup contains a file that does not belong: \(name). Nothing changed."
        case .countMismatch, .duplicateRecordID, .invalidValue, .decodingFailed:
            return "The backup contains records that could not be read. Nothing changed. Try another copy."
        }
    }
}

extension ServiceCategory {
    var title: String {
        switch self {
        case .oilChange: "Oil change"
        case .tires: "Tires"
        case .brakes: "Brakes"
        case .battery: "Battery"
        case .filters: "Filters"
        case .inspection: "Inspection"
        case .fluids: "Fluids"
        case .repair: "Repair"
        case .other: "Other"
        }
    }
}

enum ReceiptThumbnail {
    /// Decodes a small preview off the main thread.
    static func decode(_ data: Data, maxPixels: Int = 900) async throws -> UIImage {
        try await Task.detached {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            return UIImage(cgImage: image)
        }.value
    }
}

// MARK: - Demo fixtures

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

    @MainActor static func payload() -> BackupPayload {
        let receipt = receiptJPEG()
        return BackupPayload(
            vehicles: vehicles, fuelEntries: fills + charges, serviceEntries: services(hasReceipt: receipt != nil),
            maintenanceRules: rules, receiptBlobs: receipt.map { [receiptName: $0] } ?? [:]
        )
    }

    private static var vehicles: [VehicleSnapshot] {
        [
            VehicleSnapshot(
                recordID: outbackID, name: "2022 Outback", year: 2022, make: "Subaru", model: "Outback",
                unitPresetRaw: UnitPreset.usMPG.rawValue,
                specs: GloveboxSpecs(
                    oilViscosity: "0W-20", oilFilterCode: "15208AA170", tirePSIFront: "33", tirePSIRear: "32",
                    wiperSizes: "26\" / 16\"", coolantNotes: "Blue, 50/50 premix", licensePlate: "SAMPLE1", vin: "SAMPLEVIN00000001"
                ),
                updatedAt: now
            ),
            VehicleSnapshot(
                recordID: ioniqID, name: "2025 Ioniq 5", year: 2025, make: "Hyundai", model: "Ioniq 5", isBEV: true,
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

    @MainActor private static func receiptJPEG() -> Data? {
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let text = "CORNER GARAGE\nSample receipt\n\nJul 1, 2026\n\nOil & filter change\n0W-20 synthetic\n\nThank you"
            (text as NSString).draw(
                in: CGRect(x: 50, y: 60, width: 500, height: 700),
                withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 34, weight: .medium), .foregroundColor: UIColor.black]
            )
        }.jpegData(compressionQuality: 0.8)
    }
}
#endif
