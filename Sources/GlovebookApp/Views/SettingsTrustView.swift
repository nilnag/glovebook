import GlovebookCore
import SwiftUI

struct SettingsTrustView: View {
    private struct PendingUnitChange: Equatable {
        let vehicle: VehicleSnapshot
        let preset: UnitPreset
    }

    @Environment(AppViewModel.self) private var model
    @State private var pendingUnitChange: PendingUnitChange?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    unitsSection
                    Section {
                        thresholdStepper("Days", value: $model.soonDays, range: 0...180, step: 5) { String(localized: "\($0) days") }
                        thresholdStepper("Miles", value: $model.soonMiles, range: 0...5_000, step: 100) { "\($0) mi" }
                        thresholdStepper("Kilometers", value: $model.soonKilometers, range: 0...8_000, step: 100) { "\($0) km" }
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
                .formStyle(.grouped)
                .navigationTitle("Settings & Trust")
                .task { scrollForDemo(proxy) }
            }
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
    }

    // MARK: Units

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
        let change = PendingUnitChange(vehicle: vehicle, preset: preset)
        if changesMeaning && model.hasReadings(vehicle.recordID) { pendingUnitChange = change } else { apply(change) }
    }

    private func apply(_ change: PendingUnitChange) {
        pendingUnitChange = nil
        Task { _ = await model.changeVehicleUnits(change.vehicle, to: change.preset) }
    }

    private func thresholdStepper(
        _ title: LocalizedStringKey, value: Binding<Int>, range: ClosedRange<Int>, step: Int, text: (Int) -> String
    ) -> some View {
        let amount = text(value.wrappedValue)
        return Stepper(value: value, in: range, step: step) {
            LabeledContent(title) { Text(amount).monospacedDigit() }
        }
        .accessibilityValue(amount)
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
                        text: model.iCloudSyncEnabled ? String(localized: "On")
                            : model.isICloudBuildEnabled ? String(localized: "Off") : String(localized: "Not in this build"),
                        fill: model.iCloudSyncEnabled ? GarageTheme.pineButton : GarageTheme.navyButton
                    )
                }
            }
            .disabled(!model.isICloudBuildEnabled || model.isBusy)
        } footer: {
            if model.isICloudBuildEnabled {
                Text("Optional, and off by default. Data stays in your private Apple storage — Nil Nag has zero server access.")
            } else {
                Text("""
                    Personal and open-source builds leave sync out, so all data stays on this device. With sync, data stays in \
                    your private Apple storage — Nil Nag has zero server access.
                    """)
            }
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
                    Text(
                        model.iCloudSyncEnabled
                            ? "Private Sync is on. This deletes everything on this device and on every device that syncs with it, then loads the backup."
                            : "Deletes everything on this device first, then loads the backup."
                    )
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
