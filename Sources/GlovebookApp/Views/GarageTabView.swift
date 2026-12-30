import GlovebookCore
import SwiftUI

struct GarageTabView: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isVINRevealed = false

    var body: some View {
        NavigationStack {
            Group {
                if let vehicle = model.activeVehicle {
                    ScrollView {
                        VStack(spacing: 14) {
                            vehicleSwitcher
                            specsCard(vehicle)
                            quickActions(vehicle)
                            maintenanceCard(vehicle)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .background(GarageTheme.screenBackground)
                } else {
                    emptyState
                }
            }
            .navigationTitle("Garage")
            .inlineNavigationTitle()
            .toolbar {
                if model.activeVehicle != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add Vehicle", systemImage: "plus") { model.activeSheet = .vehicle(nil) }
                    }
                }
            }
        }
        .onChange(of: model.activeVehicleID) { isVINRevealed = false }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Vehicles Yet", systemImage: "car.fill")
        } description: {
            VStack(spacing: 12) {
                Text("Add your car to track fuel, charging, service, and maintenance.")
                Text("Glovebook never tracks your drives in the background. Distance reminders update whenever you log gas, charging, or an odometer reading.")
                Text(
                    model.iCloudSyncEnabled ? "Private Sync is on, so your records also go to your private iCloud storage."
                        : "Everything stays on this device."
                )
            }
        } actions: {
            Button("Add First Vehicle") { model.activeSheet = .vehicle(nil) }.buttonStyle(FilledButtonStyle())
            Button("Restore a Backup") { model.isPickingBackup = true }.frame(minHeight: 44)
        }
    }

    // MARK: Vehicle switcher

    /// Scrolls sideways, or stacks at the largest text sizes so long names wrap instead of clipping.
    @ViewBuilder private var vehicleSwitcher: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 10) { vehicleButtons }
        } else {
            ScrollView(.horizontal) { HStack(spacing: 10) { vehicleButtons } }.scrollIndicators(.hidden)
        }
    }

    private var vehicleButtons: some View {
        ForEach(model.vehicles, id: \.recordID) { vehicle in
            let isActive = vehicle.recordID == model.activeVehicleID
            Button { model.activeVehicleID = vehicle.recordID } label: {
                HStack(spacing: 8) {
                    Image(systemName: vehicle.isBEV ? "bolt.car.fill" : "car.fill").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(vehicle.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                        Text(vehicle.preset.efficiencyUnitSymbol).font(.caption)
                    }
                }
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44, alignment: .leading)
                .background(
                    isActive ? GarageTheme.navyButton : GarageTheme.cardBackground,
                    in: .rect(cornerRadius: 14)
                )
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    // MARK: Glovebox specs

    private func specsCard(_ vehicle: VehicleSnapshot) -> some View {
        let specs = vehicle.specs
        let pressures = [specs.tirePSIFront, specs.tirePSIRear].compactMap(\.self)
        let items: [(String, String?)] = [
            (String(localized: "Oil"), specs.oilViscosity), (String(localized: "Oil filter"), specs.oilFilterCode),
            (
                pressures.count == 2 ? String(localized: "Tire PSI (front / rear)") : String(localized: "Tire PSI"),
                pressures.isEmpty ? nil : pressures.joined(separator: " / ")
            ),
            (String(localized: "Wipers"), specs.wiperSizes), (String(localized: "Coolant"), specs.coolantNotes),
            (String(localized: "Bulbs"), specs.bulbNotes), (String(localized: "License plate"), specs.licensePlate),
            (String(localized: "Notes"), specs.customNotes),
        ]
        let filled = items.compactMap { title, value in value.map { (title: title, value: $0) } }
        let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Glovebox Quick-Specs").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Edit") { model.activeSheet = .vehicle(vehicle) }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Edit \(vehicle.name)")
            }
            if filled.isEmpty && specs.vin == nil {
                Text("Add oil type, tire pressure, and wiper sizes to have them ready at the parts store.")
                    .font(.subheadline).foregroundStyle(GarageTheme.muted)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(filled, id: \.title) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.caption).foregroundStyle(GarageTheme.muted)
                        Text(item.value).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let vin = specs.vin { vinRow(vin) }
        }
        .garageCard()
    }

    private func vinRow(_ vin: String) -> some View {
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 1) {
                Text("VIN").font(.caption).foregroundStyle(GarageTheme.muted)
                Text(isVINRevealed ? vin : String(localized: "•••• hidden")).font(.body.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(isVINRevealed ? "Hide VIN" : "Show VIN") { isVINRevealed.toggle() }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    // MARK: Quick actions

    private func quickActions(_ vehicle: VehicleSnapshot) -> some View {
        VStack(spacing: 10) {
            Button { model.activeSheet = .odometer(vehicle) } label: {
                Label("Update Odometer", systemImage: "gauge.with.needle")
            }
            .buttonStyle(FilledButtonStyle(fill: GarageTheme.brassButton))
            transferButtons(vehicle)
        }
    }

    private func transferButtons(_ vehicle: VehicleSnapshot) -> some View {
        AdaptiveRow {
            Button { model.activeSheet = .csvImport(vehicle) } label: {
                Label("Import CSV", systemImage: "square.and.arrow.down")
            }
            Button { Task { await model.exportBackup() } } label: {
                Label("Backup", systemImage: "externaldrive.fill")
            }
            .accessibilityHint("Saves a .glovebookbackup file")
            .disabled(model.isBusy)
        }
        .buttonStyle(FilledButtonStyle())
    }

    // MARK: Maintenance

    private func maintenanceCard(_ vehicle: VehicleSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Maintenance Due").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Add") { model.activeSheet = .rule(vehicle, nil) }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Add maintenance reminder")
            }
            if model.ruleStatuses.isEmpty {
                Text("Add a reminder by time, distance, or both. The one that comes first counts.")
                    .font(.subheadline).foregroundStyle(GarageTheme.muted)
            }
            ForEach(model.ruleStatuses) { status in
                if status.id != model.ruleStatuses.first?.id { Divider() }
                Button { model.activeSheet = .rule(vehicle, status.rule) } label: {
                    RuleRow(status: status, unit: vehicle.preset.distanceUnit)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens this reminder to edit or delete")
            }
        }
        .garageCard()
    }
}

private struct RuleRow: View {
    let status: RuleStatus
    let unit: DistanceUnit

    private var badge: (text: String, icon: String) {
        switch status.evaluation.status {
        case .ok: (String(localized: "OK"), "checkmark")
        case .soon: (String(localized: "Soon"), "clock")
        case .due: (String(localized: "Due"), "bell.fill")
        case .overdue: (String(localized: "Overdue"), "exclamationmark.triangle.fill")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow {
                Text(status.rule.title).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                SolidPill(text: badge.text, systemImage: badge.icon, fill: GarageTheme.fill(for: status.evaluation.status))
            }
            ProgressView(value: status.progress)
                .tint(GarageTheme.accent(for: status.evaluation.status))
                .accessibilityHidden(true)
            Text(status.summary(unit)).font(.footnote).foregroundStyle(GarageTheme.muted)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
