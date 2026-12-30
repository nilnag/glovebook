import GlovebookCore
import SwiftUI

// MARK: - Maintenance rule editor

struct RuleEditorSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot
    let rule: MaintenanceRuleSnapshot?

    @State private var title: String
    @State private var months: Int
    @State private var distance: NumberField<Double>
    @State private var hasLastDate: Bool
    @State private var lastDate: Date
    @State private var lastOdometer: NumberField<Double>
    @State private var problem: String?
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot, rule: MaintenanceRuleSnapshot?) {
        (self.vehicle, self.rule) = (vehicle, rule)
        _title = State(initialValue: rule?.title ?? "")
        _months = State(initialValue: rule == nil ? 6 : rule?.intervalMonths ?? 0)
        _distance = State(initialValue: NumberField(rule?.intervalDistance))
        _hasLastDate = State(initialValue: rule == nil || rule?.lastServiceDate != nil)
        _lastDate = State(initialValue: rule?.lastServiceDate ?? Date())
        _lastOdometer = State(initialValue: NumberField(rule?.lastServiceOdometer))
    }

    var body: some View {
        let unit = vehicle.preset.distanceUnit.symbol
        NavigationStack {
            Form {
                if let problem { ProblemRow(text: problem) }
                Section("Reminder") {
                    TextField("Name, such as Oil & filter", text: $title, axis: .vertical)
                    Stepper(value: $months, in: 0...MaintenanceReminderEvaluator.maximumIntervalMonths) {
                        LabeledContent("Every", value: months == 0 ? String(localized: "No time limit") : String(localized: "\(months) months"))
                    }
                    NumberRow("Or every", text: $distance.text, unit: unit)
                }
                Section("Last Done") {
                    Toggle("Date known", isOn: $hasLastDate)
                    if hasLastDate { DatePicker("Date", selection: $lastDate, displayedComponents: .date) }
                    NumberRow("Odometer", text: $lastOdometer.text, unit: unit)
                    Button("Mark Done Today") {
                        (hasLastDate, lastDate) = (true, model.now)
                        if let current = model.latestOdometer(vehicle.recordID) { lastOdometer.text = Display.exactField(current) }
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
        let interval = distance.value
        let odometer = lastOdometer.value
        if name.isEmpty { return problem = String(localized: "Enter a name for this reminder.") }
        if !distance.isEmpty && interval == nil { return problem = String(localized: "Enter the distance as a number.") }
        if !lastOdometer.isEmpty && odometer == nil { return problem = String(localized: "Enter the odometer as a number.") }
        if months == 0 && (interval ?? 0) <= 0 { return problem = String(localized: "Choose a time, a distance, or both.") }
        let snapshot = MaintenanceRuleSnapshot(
            recordID: rule?.recordID ?? UUID(), vehicleID: vehicle.recordID, title: name,
            intervalMonths: months == 0 ? nil : months, intervalDistance: interval == 0 ? nil : interval,
            lastServiceDate: hasLastDate ? lastDate : nil, lastServiceOdometer: odometer, updatedAt: Date()
        )
        Task { if await model.saveRule(snapshot, expectedBaseUpdatedAt: rule?.updatedAt) { dismiss() } }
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
                    TextField("Year", text: $year).wholeNumberKeyboard()
                    TextField("Make", text: $make)
                    TextField("Model", text: $modelName)
                }
                Section {
                    Picker("Units", selection: $preset) {
                        ForEach(UnitPreset.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .longListPickerStyle()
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
                    Text("The Resale Service Binder leaves both out unless you turn them on. Receipt photos can still show them.")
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

    private func specField(_ title: LocalizedStringResource, _ key: WritableKeyPath<GloveboxSpecs, String?>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(GarageTheme.muted).accessibilityHidden(true)
            TextField("Not set", text: Binding(get: { specs[keyPath: key] ?? "" }, set: { specs[keyPath: key] = $0.isEmpty ? nil : $0 }))
                .autocorrectionDisabled()
                .accessibilityLabel(Text(title))
        }
    }

    private func save() {
        func clean(_ text: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let fallback = [clean(year), clean(make), clean(modelName)].compactMap(\.self).joined(separator: " ")
        guard let finalName = clean(name) ?? clean(fallback) else { return problem = String(localized: "Enter a name for this vehicle.") }
        let yearNumber = clean(year).map { Int($0) ?? -1 }
        if let yearNumber, !(1880...2100).contains(yearNumber) { return problem = String(localized: "Enter the year as four digits.") }
        let snapshot = VehicleSnapshot(
            recordID: vehicle?.recordID ?? UUID(), name: finalName, year: yearNumber, make: clean(make),
            model: clean(modelName), isBEV: preset.isBEV, unitPresetRaw: preset.rawValue, specs: specs,
            odometerReading: vehicle?.odometerReading, odometerReadingDate: vehicle?.odometerReadingDate, updatedAt: Date()
        )
        Task { if await model.saveVehicle(snapshot, expectedBaseUpdatedAt: vehicle?.updatedAt) { dismiss() } }
    }

    private func delete() {
        guard let vehicle else { return }
        Task { if await model.deleteVehicle(vehicle.recordID) { dismiss() } }
    }
}

// MARK: - Odometer update

/// Records a reading on its own. It never creates a fill-up or a service.
struct OdometerSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot

    @FocusState private var isFocused: Bool
    @State private var reading = NumberField<Double>(nil)
    @State private var date: Date?
    @State private var problem: String?
    @State private var warning: String?

    var body: some View {
        let unit = vehicle.preset.distanceUnit
        NavigationStack {
            Form {
                if let problem { ProblemRow(text: problem) }
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        NumberRow("Odometer", text: $reading.text, unit: unit.symbol).focused($isFocused)
                        if let last = model.latestOdometer(vehicle.recordID) {
                            Text("Last: \(Display.distance(last, unit))").font(.footnote).foregroundStyle(GarageTheme.muted)
                        }
                    }
                    DatePicker("Date", selection: Binding(get: { date ?? model.now }, set: { date = $0 }), in: ...model.now)
                } footer: {
                    Text("This updates your distance reminders. It does not add a fill-up or a service.")
                }
            }
            .editorToolbar("Update Odometer", isBusy: model.isBusy, save: check)
            .task { isFocused = true }
            .alert(
                "Check the Odometer", isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } }),
                presenting: warning
            ) { _ in
                Button("Save Anyway", action: save)
                Button("Fix Reading", role: .cancel) { isFocused = true }
            } message: { Text($0) }
        }
    }

    private func check() {
        guard let value = reading.value else { return problem = String(localized: "Enter the odometer reading.") }
        problem = nil
        let unit = vehicle.preset.distanceUnit
        guard let last = model.latestOdometer(vehicle.recordID, upTo: date ?? model.now) else { return save() }
        if value < last {
            warning = String(localized: "\(Display.distance(value, unit)) is lower than the last reading, \(Display.distance(last, unit)).")
        } else if value - last > unit.largeJumpThreshold {
            warning = String(localized: "This is \(Display.distance(value - last, unit)) more than the last reading. Check for a typing mistake.")
        } else {
            save()
        }
    }

    private func save() {
        guard let value = reading.value else { return }
        Task { if await model.updateOdometer(vehicle.recordID, reading: value, date: date ?? model.now) { dismiss() } }
    }
}
