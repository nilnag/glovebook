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
                            quickTransfer(vehicle)
                            maintenanceCard(vehicle)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                } else {
                    emptyState
                }
            }
            .navigationTitle("Garage")
            .navigationBarTitleDisplayMode(.inline)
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
            Text("Add your car to track fuel, charging, service, and maintenance. Everything stays on this device.")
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
                    isActive ? GarageTheme.navyButton : Color(uiColor: .secondarySystemGroupedBackground),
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
            ("Oil", specs.oilViscosity), ("Oil filter", specs.oilFilterCode),
            (pressures.count == 2 ? "Tire PSI (front / rear)" : "Tire PSI", pressures.isEmpty ? nil : pressures.joined(separator: " / ")),
            ("Wipers", specs.wiperSizes), ("Coolant", specs.coolantNotes), ("Bulbs", specs.bulbNotes),
            ("License plate", specs.licensePlate), ("Notes", specs.customNotes),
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
                Text(isVINRevealed ? vin : "•••• hidden").font(.body.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(isVINRevealed ? "Hide VIN" : "Show VIN") { isVINRevealed.toggle() }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    // MARK: Quick transfer

    private func quickTransfer(_ vehicle: VehicleSnapshot) -> some View {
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
        case .ok: ("OK", "checkmark")
        case .soon: ("Soon", "clock")
        case .due: ("Due", "bell.fill")
        case .overdue: ("Overdue", "exclamationmark.triangle.fill")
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

// MARK: - Maintenance rule editor

struct RuleEditorSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot
    let rule: MaintenanceRuleSnapshot?

    @State private var title: String
    @State private var months: Int
    @State private var distance: String
    @State private var hasLastDate: Bool
    @State private var lastDate: Date
    @State private var lastOdometer: String
    @State private var problem: String?
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot, rule: MaintenanceRuleSnapshot?) {
        (self.vehicle, self.rule) = (vehicle, rule)
        _title = State(initialValue: rule?.title ?? "")
        _months = State(initialValue: rule == nil ? 6 : rule?.intervalMonths ?? 0)
        _distance = State(initialValue: Display.field(rule?.intervalDistance))
        _hasLastDate = State(initialValue: rule == nil || rule?.lastServiceDate != nil)
        _lastDate = State(initialValue: rule?.lastServiceDate ?? Date())
        _lastOdometer = State(initialValue: Display.field(rule?.lastServiceOdometer))
    }

    var body: some View {
        let unit = vehicle.preset.distanceUnit.symbol
        NavigationStack {
            Form {
                if let problem { ProblemRow(text: problem) }
                Section("Reminder") {
                    TextField("Name, such as Oil & filter", text: $title, axis: .vertical)
                    Stepper(value: $months, in: 0...MaintenanceReminderEvaluator.maximumIntervalMonths) {
                        LabeledContent("Every", value: months == 0 ? "No time limit" : months == 1 ? "1 month" : "\(months) months")
                    }
                    NumberRow("Or every", text: $distance, unit: unit)
                }
                Section("Last Done") {
                    Toggle("Date known", isOn: $hasLastDate)
                    if hasLastDate { DatePicker("Date", selection: $lastDate, displayedComponents: .date) }
                    NumberRow("Odometer", text: $lastOdometer, unit: unit)
                    Button("Mark Done Today") {
                        (hasLastDate, lastDate) = (true, model.now)
                        if let current = model.latestOdometer(vehicle.recordID) { lastOdometer = Display.field(current) }
                    }
                    .frame(minHeight: 44)
                }
                if rule != nil { DeleteRow(title: "Delete Reminder", isConfirming: $isConfirmingDelete, action: delete) }
            }
            .editorToolbar(rule == nil ? "New Reminder" : "Edit Reminder", isBusy: model.isBusy, save: save)
        }
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let interval = Display.parseDouble(distance)
        let odometer = Display.parseDouble(lastOdometer)
        if name.isEmpty { return problem = "Enter a name for this reminder." }
        if !distance.isEmpty && interval == nil { return problem = "Enter the distance as a number." }
        if !lastOdometer.isEmpty && odometer == nil { return problem = "Enter the odometer as a number." }
        if months == 0 && (interval ?? 0) <= 0 { return problem = "Choose a time, a distance, or both." }
        let snapshot = MaintenanceRuleSnapshot(
            recordID: rule?.recordID ?? UUID(), vehicleID: vehicle.recordID, title: name,
            intervalMonths: months == 0 ? nil : months, intervalDistance: interval == 0 ? nil : interval,
            lastServiceDate: hasLastDate ? lastDate : nil, lastServiceOdometer: odometer, updatedAt: Date()
        )
        Task { if await model.saveRule(snapshot) { dismiss() } }
    }

    private func delete() {
        guard let rule else { return }
        Task { if await model.deleteRule(rule.recordID) { dismiss() } }
    }
}

// MARK: - Vehicle editor

struct VehicleEditorSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot?

    @State private var name: String
    @State private var year: String
    @State private var make: String
    @State private var modelName: String
    @State private var preset: UnitPreset
    @State private var specs: GloveboxSpecs
    @State private var problem: String?
    @State private var isVINShown: Bool
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot?) {
        self.vehicle = vehicle
        _name = State(initialValue: vehicle?.name ?? "")
        _year = State(initialValue: vehicle?.year.map { String($0) } ?? "")
        _make = State(initialValue: vehicle?.make ?? "")
        _modelName = State(initialValue: vehicle?.model ?? "")
        _preset = State(initialValue: vehicle?.preset ?? (Locale.current.measurementSystem == .metric ? .metricLPer100km
            : Locale.current.measurementSystem == .uk ? .ukImperialMPG : .usMPG))
        _specs = State(initialValue: vehicle?.specs ?? GloveboxSpecs())
        _isVINShown = State(initialValue: vehicle?.specs.vin == nil)
    }

    var body: some View {
        let hasReadings = vehicle.map { model.hasReadings($0.recordID) } ?? false
        NavigationStack {
            Form {
                if let problem { ProblemRow(text: problem) }
                Section("Vehicle") {
                    TextField("Name, such as Family car", text: $name)
                    TextField("Year", text: $year).keyboardType(.numberPad)
                    TextField("Make", text: $make)
                    TextField("Model", text: $modelName)
                }
                Section {
                    Picker("Units", selection: $preset) {
                        ForEach(UnitPreset.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    .disabled(hasReadings)
                } footer: {
                    Text(
                        hasReadings ? "This vehicle has readings, so change its units in Settings."
                            : "Choose an Electric option for a battery-electric car. Plug-in hybrids are not supported yet."
                    )
                }
                Section("Glovebox Quick-Specs") {
                    specField("Oil viscosity", \.oilViscosity)
                    specField("Oil filter code", \.oilFilterCode)
                    specField("Front tire PSI", \.tirePSIFront)
                    specField("Rear tire PSI", \.tirePSIRear)
                    specField("Wiper sizes", \.wiperSizes)
                    specField("Coolant", \.coolantNotes)
                    specField("Bulbs", \.bulbNotes)
                    specField("Other notes", \.customNotes)
                }
                Section {
                    specField("License plate", \.licensePlate)
                    if isVINShown {
                        specField("VIN (optional)", \.vin)
                    } else {
                        Button("Show and Edit VIN") { isVINShown = true }.frame(minHeight: 44)
                    }
                } footer: {
                    Text("Both stay out of the Resale Service Binder unless you turn them on.")
                }
                if vehicle != nil {
                    DeleteRow(
                        title: "Delete Vehicle", isConfirming: $isConfirmingDelete,
                        warning: "This also deletes its fill-ups, services, receipts, and reminders.", action: delete
                    )
                }
            }
            .editorToolbar(vehicle == nil ? "New Vehicle" : "Edit Vehicle", isBusy: model.isBusy, save: save)
        }
    }

    private func specField(_ title: String, _ key: WritableKeyPath<GloveboxSpecs, String?>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(GarageTheme.muted).accessibilityHidden(true)
            TextField("Not set", text: Binding(get: { specs[keyPath: key] ?? "" }, set: { specs[keyPath: key] = $0.isEmpty ? nil : $0 }))
                .autocorrectionDisabled()
                .accessibilityLabel(title)
        }
    }

    private func save() {
        func clean(_ text: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let fallback = [clean(year), clean(make), clean(modelName)].compactMap(\.self).joined(separator: " ")
        guard let finalName = clean(name) ?? clean(fallback) else { return problem = "Enter a name for this vehicle." }
        let yearNumber = clean(year).map { Int($0) ?? -1 }
        if let yearNumber, !(1880...2100).contains(yearNumber) { return problem = "Enter the year as four digits." }
        let snapshot = VehicleSnapshot(
            recordID: vehicle?.recordID ?? UUID(), name: finalName, year: yearNumber, make: clean(make),
            model: clean(modelName), isBEV: preset.isBEV, unitPresetRaw: preset.rawValue, specs: specs, updatedAt: Date()
        )
        Task { if await model.saveVehicle(snapshot) { dismiss() } }
    }

    private func delete() {
        guard let vehicle else { return }
        Task { if await model.deleteVehicle(vehicle.recordID) { dismiss() } }
    }
}

// MARK: - Form parts shared by every editor

struct ProblemRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(GarageTheme.crimson)
            .onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// A labeled decimal field with its unit. The label stacks above the field at large text sizes.
struct NumberRow: View {
    let title: String
    @Binding var text: String
    let unit: String

    init(_ title: String, text: Binding<String>, unit: String) {
        (self.title, self._text, self.unit) = (title, text, unit)
    }

    var body: some View {
        AdaptiveRow {
            Text(title).accessibilityHidden(true)
            HStack(spacing: 6) {
                TextField("0", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .accessibilityLabel("\(title), \(unit)")
                Text(unit).foregroundStyle(GarageTheme.muted).accessibilityHidden(true)
            }
        }
    }
}

struct DeleteRow: View {
    let title: LocalizedStringKey
    @Binding var isConfirming: Bool
    var warning: LocalizedStringKey = "You cannot undo this."
    let action: () -> Void

    var body: some View {
        Button(title, role: .destructive) { isConfirming = true }
            .frame(minHeight: 44)
            .confirmationDialog(title, isPresented: $isConfirming, titleVisibility: .visible) {
                Button(title, role: .destructive, action: action)
            } message: { Text(warning) }
    }
}

private struct EditorToolbar: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    let isBusy: Bool
    let save: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(isBusy) }
            }
    }
}

extension View {
    func editorToolbar(_ title: LocalizedStringKey, isBusy: Bool, save: @escaping () -> Void) -> some View {
        modifier(EditorToolbar(title: title, isBusy: isBusy, save: save))
    }
}
