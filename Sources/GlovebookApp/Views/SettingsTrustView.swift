import GlovebookCore
import SwiftUI

struct SettingsTrustView: View {
    private struct PendingUnitChange: Equatable {
        let vehicle: VehicleSnapshot
        let preset: UnitPreset
    }

    @Environment(AppViewModel.self) private var model
    @State private var pendingUnitChange: PendingUnitChange?
    @State private var isConfirmingEnableSync = false

    var body: some View {
        NavigationStack {
            Form {
                if isTrustScreenshot {
                    syncSection
                    trustSection
                } else {
                    unitsSection
                    soonSection
                    syncSection
                    trustSection
                    portabilitySection
                    openSourceSupportSection
                    ratingSection
                    moreAppsSection
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings & Trust")
            .inlineNavigationTitle()
        }
        .confirmationDialog(
            "Change units without converting?", isPresented: Binding(
                get: { pendingUnitChange != nil }, set: { if !$0 { pendingUnitChange = nil } }
            ), titleVisibility: .visible, presenting: pendingUnitChange
        ) { change in
            Button("Change to \(change.preset.displayName)", role: .destructive) { apply(change) }
            Button("Keep Current Units", role: .cancel) {}
        } message: { change in
            let old = change.vehicle.preset
            Text("""
                Saved numbers stay the same and are not converted. For example, 100 \(old.distanceUnit.symbol) would read as \
                100 \(change.preset.distanceUnit.symbol), and \(old.quantityUnit.symbol) as \(change.preset.quantityUnit.symbol).
                """)
        }
        .confirmationDialog(
            "Turn on Private iCloud Sync?",
            isPresented: $isConfirmingEnableSync,
            titleVisibility: .visible
        ) {
            Button("Turn On Private Sync") {
                Task { await model.setICloudSync(true) }
            }
            Button("Keep Local Only", role: .cancel) {}
        } message: {
            Text("""
                Text records (vehicles, fill-ups, charges, services, and reminders) sync to your private Apple iCloud \
                storage, which Nil Nag cannot access. Receipt photos stay on this device and do not sync.
                """)
        }
    }

    /// The Trust screenshot shows only the sync and privacy sections, so no row sits under the bars.
    private var isTrustScreenshot: Bool {
        #if DEBUG
        DemoFixtures.isRequested && DemoFixtures.screen == "trust"
        #else
        false
        #endif
    }

    // MARK: Units and reminders

    private var unitsSection: some View {
        @Bindable var model = model
        return Section {
            if let vehicle = model.activeVehicle {
                Picker("Units for \(vehicle.name)", selection: Binding(get: { vehicle.preset }, set: choose)) {
                    ForEach(UnitPreset.allCases.filter { $0.isBEV == vehicle.isBEV }, id: \.self) { Text($0.displayName).tag($0) }
                }
                .longListPickerStyle()
            }
            Picker("Currency", selection: $model.currencyCode) {
                ForEach(Locale.commonISOCurrencyCodes, id: \.self) { code in
                    Text("\(code) – \(Locale.current.localizedString(forCurrencyCode: code) ?? code)").tag(code)
                }
            }
            .longListPickerStyle()
        } header: {
            Text("Units")
                .foregroundStyle(GarageTheme.muted)
        } footer: {
            if let vehicle = model.activeVehicle, model.hasReadings(vehicle.recordID) {
                Text("\(vehicle.name) already has readings. Changing its units does not convert them.")
                    .foregroundStyle(GarageTheme.muted)
            }
        }
    }

    private func choose(_ preset: UnitPreset) {
        guard let vehicle = model.activeVehicle, preset != vehicle.preset else { return }
        let changesMeaning = preset.distanceUnit != vehicle.preset.distanceUnit
            || preset.quantityUnit != vehicle.preset.quantityUnit
        let change = PendingUnitChange(vehicle: vehicle, preset: preset)
        if changesMeaning && model.hasReadings(vehicle.recordID) { pendingUnitChange = change } else { apply(change) }
    }

    private func apply(_ change: PendingUnitChange) {
        pendingUnitChange = nil
        Task { _ = await model.changeVehicleUnits(change.vehicle, to: change.preset) }
    }

    private var soonSection: some View {
        @Bindable var model = model
        return Section {
            thresholdStepper("Days", value: $model.soonDays, range: 0...180, step: 5) { String(localized: "\($0) days") }
            thresholdStepper("Miles", value: $model.soonMiles, range: 0...5_000, step: 100) { "\($0) mi" }
            thresholdStepper("Kilometers", value: $model.soonKilometers, range: 0...8_000, step: 100) { "\($0) km" }
            Toggle("Date reminders", isOn: Binding(
                get: { model.localRemindersEnabled },
                set: { enabled in Task { await model.setLocalReminders(enabled) } }
            ))
        } header: {
            Text("Show Maintenance as “Soon”")
                .foregroundStyle(GarageTheme.muted)
        } footer: {
            Text("Date reminders are sent by this device. Glovebook never asks for your location. Distance updates when you log an entry.")
                .foregroundStyle(GarageTheme.muted)
        }
    }

    private func thresholdStepper(
        _ title: LocalizedStringKey, value: Binding<Int>, range: ClosedRange<Int>, step: Int, text: (Int) -> String
    ) -> some View {
        let amount = text(value.wrappedValue)
        return Stepper(value: value, in: range, step: step) {
            LabeledContent(title) {
                Text(amount)
                    .monospacedDigit()
                    .foregroundStyle(GarageTheme.muted)
            }
        }
        .accessibilityValue(amount)
    }

    // MARK: 1. Data storage & sync status

    private var syncSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.iCloudSyncEnabled },
                set: { enabled in
                    if enabled && !model.iCloudSyncEnabled {
                        isConfirmingEnableSync = true
                    } else if !enabled && model.iCloudSyncEnabled {
                        Task { await model.setICloudSync(false) }
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Private Sync")
                    SolidPill(
                        text: model.iCloudSyncEnabled ? String(localized: "On")
                            : model.isICloudBuildEnabled ? String(localized: "Off") : String(localized: "Not in this build"),
                        fill: model.iCloudSyncEnabled ? GarageTheme.jadeButton : GarageTheme.ironButton
                    )
                }
            }
            .disabled(!model.isICloudBuildEnabled || model.isBusy)
        } footer: {
            Group {
                if model.isICloudBuildEnabled {
                    Text("Optional, and off by default. Text records stay in your private cloud storage — Nil Nag has zero server access. Receipt photos stay on this device.")
                } else {
                    Text("""
                        Default open-source builds leave sync out, so all data stays on this device. With sync, text records \
                        stay in your private cloud storage — Nil Nag has zero server access — and receipt photos stay on this device.
                        """)
                }
            }
            .foregroundStyle(GarageTheme.muted)
        }
    }

    // MARK: 2. Privacy summary (Data Not Collected)

    private var trustSection: some View {
        Section {
            Text("No Ads. No GPS. Open Source.")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            trustRow("No Ads", detail: "No trackers or analytics", icon: "hand.raised.fill")
            trustRow("No GPS / Location", detail: "Never requested", icon: "location.slash.fill")
            trustRow("Data Not Collected", detail: "Your log stays yours", icon: "lock.shield.fill")
            trustRow("No developer servers", detail: "No account needed", icon: "server.rack")
            trustRow("GNU AGPL-3.0 Source", detail: "Read and build the code", icon: "chevron.left.forwardslash.chevron.right")
            trustRow("CC BY-NC-ND 4.0 Brand Art", detail: "Icon and screenshots", icon: "paintpalette.fill")
        } header: {
            Text("Privacy & Trust")
                .foregroundStyle(GarageTheme.muted)
        }
    }

    private func trustRow(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(GarageTheme.muted)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(GarageTheme.jade)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
        .accessibilityElement(children: .combine)
    }

    // MARK: 3. Open source & support

    private var openSourceSupportSection: some View {
        Section {
            link("https://github.com/nilnag/glovebook") { Label("Source Code (GNU AGPL-3.0)", systemImage: "curlybraces") }
            link("https://github.com/nilnag/glovebook/issues") { Label("GitHub Issues", systemImage: "exclamationmark.bubble") }
            link("https://github.com/nilnag/glovebook/security") {
                Label("Private Vulnerability Reporting", systemImage: "exclamationmark.shield")
            }
            link("https://nilnag.github.io/glovebook/support.html") { Label("Support & FAQ", systemImage: "questionmark.circle") }
            link("https://nilnag.github.io/glovebook/privacy.html") { Label("Privacy Policy", systemImage: "hand.raised") }
            link("mailto:nilnag@stevenhay.com") { Label("nilnag@stevenhay.com", systemImage: "envelope") }
        } header: {
            Text("Open Source & Support")
                .foregroundStyle(GarageTheme.muted)
        }
    }

    // MARK: 4. Data export & portability

    private var portabilitySection: some View {
        Section {
            if let vehicle = model.activeVehicle {
                Button {
                    model.activeSheet = .csvImport(vehicle)
                } label: {
                    Label("Import CSV for \(vehicle.name)", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(model.isBusy)

                Button {
                    Task { await model.exportCSV() }
                } label: {
                    Label("Export CSV for \(vehicle.name)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(model.activeFuel.isEmpty || model.isBusy)
            }

            Button {
                Task { await model.exportBackup() }
            } label: {
                Label("Save Backup (.glovebookbackup)", systemImage: "externaldrive.fill")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(model.isBusy)

            Button {
                model.isPickingBackup = true
            } label: {
                Label("Restore Backup", systemImage: "arrow.uturn.backward.circle")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(model.isBusy)
        } header: {
            Text("Data Export & Portability")
                .foregroundStyle(GarageTheme.muted)
        } footer: {
            Text("Open RFC-4180 CSV import and export for fill-ups and charges, plus SHA-256 verified .glovebookbackup archives containing every vehicle, entry, reminder, and local receipt photo with no account or paywall.")
                .foregroundStyle(GarageTheme.muted)
        }
    }

    // MARK: 5. Quiet rating row

    private var ratingSection: some View {
        Section {
            // The App Store gives the app its ID at first submission. Until then this opens the store itself.
            link("https://apps.apple.com") { Label("Rate on the App Store", systemImage: "star") }
        }
    }

    // MARK: 6. Quiet studio shelf

    private var moreAppsSection: some View {
        Section {
            link("https://nilnag.github.io/shrinkroll/") {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Shrinkroll").font(.subheadline.weight(.semibold))
                        Text("Shrink photos and videos on your device").font(.caption).foregroundStyle(GarageTheme.muted)
                    }
                } icon: { Image(systemName: "film.stack") }
            }
            link("https://nilnag.github.io/") {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Nil Nag Studio").font(.subheadline.weight(.semibold))
                        Text("Honest apps. $0.99. Open source.").font(.caption).foregroundStyle(GarageTheme.muted)
                    }
                } icon: { Image(systemName: "seal") }
            }
        } header: {
            Text("More Apps by Nil Nag")
                .foregroundStyle(GarageTheme.muted)
        }
    }

    @ViewBuilder private func link(_ address: String, @ViewBuilder label: () -> some View) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) { label().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
        }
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
                Section {
                    LabeledContent("Saved") {
                        Text(preview.exportedAt.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(GarageTheme.muted)
                    }
                    LabeledContent("Vehicles") {
                        Text("\(preview.vehicleCount)").monospacedDigit().foregroundStyle(GarageTheme.muted)
                    }
                    LabeledContent("Fill-ups and charges") {
                        Text("\(preview.fuelEntryCount)").monospacedDigit().foregroundStyle(GarageTheme.muted)
                    }
                    LabeledContent("Services") {
                        Text("\(preview.serviceEntryCount)").monospacedDigit().foregroundStyle(GarageTheme.muted)
                    }
                    LabeledContent("Reminders") {
                        Text("\(preview.maintenanceRuleCount)").monospacedDigit().foregroundStyle(GarageTheme.muted)
                    }
                    LabeledContent("Receipts") {
                        Text("\(preview.receiptCount)").monospacedDigit().foregroundStyle(GarageTheme.muted)
                    }
                } header: {
                    Text("Backup Contents")
                        .foregroundStyle(GarageTheme.muted)
                }
                Section {
                    Button("Merge with My Log") { restore(.mergeByRecordID) }
                        .buttonStyle(FilledButtonStyle(fill: GarageTheme.jadeButton))
                } footer: {
                    Text("Keeps everything on this device and adds the backup. If a record is in both, the newer one stays.")
                        .foregroundStyle(GarageTheme.muted)
                }
                Section {
                    Button("Replace My Log") { isConfirmingReplace = true }
                        .buttonStyle(FilledButtonStyle(fill: GarageTheme.crimsonButton))
                } footer: {
                    Text(
                        model.iCloudSyncEnabled
                            ? "Private Sync is on. This deletes everything on this device and on every device that syncs with it, then loads the backup."
                            : "Deletes everything on this device first, then loads the backup."
                    )
                    .foregroundStyle(GarageTheme.muted)
                }
            }
            .disabled(model.isBusy)
            .navigationTitle("Restore Backup")
            .inlineNavigationTitle()
            .formStyle(.grouped)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog("Replace your whole log?", isPresented: $isConfirmingReplace, titleVisibility: .visible) {
                Button("Replace My Log", role: .destructive) { restore(.replaceAll) }
            } message: {
                Text(
                    model.iCloudSyncEnabled
                        ? "Private Sync is on, so this deletes every vehicle and record on this device and on all your synced devices. You cannot undo it."
                        : "This deletes every vehicle and record on this device. You cannot undo it."
                )
            }
        }
    }

    private func restore(_ strategy: BackupMergeStrategy) {
        Task { if await model.restore(preview, strategy: strategy) { dismiss() } }
    }
}
