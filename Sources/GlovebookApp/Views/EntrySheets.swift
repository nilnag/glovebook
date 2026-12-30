import GlovebookCore
import SwiftUI

// MARK: - Fill-up and charge sheet

struct FuelEntrySheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot
    let entry: FuelEntrySnapshot?

    private enum Field { case odometer, quantity, unitPrice, total, startSoC, endSoC, notes }

    @FocusState private var focus: Field?
    @State private var odometer: NumberField<Double>
    @State private var quantity: NumberField<Double>
    @State private var unitPrice: String
    @State private var total: NumberField<Decimal>
    @State private var isTotalDerived = false
    @State private var isFull: Bool
    @State private var missedPrevious: Bool
    @State private var startSoC: NumberField<Double>
    @State private var endSoC: NumberField<Double>
    @State private var date: Date?
    @State private var notes: String
    @State private var receipt = ReceiptEdit()
    @State private var isLoadingPhoto = false
    @State private var problem: String?
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot, entry: FuelEntrySnapshot?) {
        (self.vehicle, self.entry) = (vehicle, entry)
        _odometer = State(initialValue: NumberField(entry?.odometer))
        _quantity = State(initialValue: NumberField(entry?.quantity))
        _total = State(initialValue: NumberField(money: entry?.totalCost))
        _unitPrice = State(initialValue: entry.map {
            Self.unitPrice(total: $0.totalCost, quantity: Display.exactField($0.quantity))
        } ?? "")
        _isFull = State(initialValue: entry?.isFull ?? true)
        _missedPrevious = State(initialValue: entry?.missedPrevious ?? false)
        _startSoC = State(initialValue: NumberField(entry?.startSoCPercent))
        _endSoC = State(initialValue: NumberField(entry?.endSoCPercent))
        _date = State(initialValue: entry?.date)
        _notes = State(initialValue: entry?.notes ?? "")
    }

    var body: some View {
        let preset = vehicle.preset
        NavigationStack {
            Form {
                if let problem { ProblemRow(text: problem) }
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        NumberRow("Odometer", text: $odometer.text, unit: preset.distanceUnit.symbol).focused($focus, equals: .odometer)
                        if let last = model.latestOdometer(vehicle.recordID, upTo: entry?.date ?? .distantFuture, excluding: entry?.recordID) {
                            Text("Last: \(Display.distance(last, preset.distanceUnit))").font(.footnote).foregroundStyle(GarageTheme.muted)
                        }
                    }
                    NumberRow(vehicle.isBEV ? "Energy added" : "Quantity", text: $quantity.text, unit: preset.quantityUnit.symbol)
                        .focused($focus, equals: .quantity)
                    NumberRow("Unit price", text: $unitPrice, unit: priceUnits.perQuantity)
                        .focused($focus, equals: .unitPrice)
                    NumberRow("Total cost", text: $total.text, unit: priceUnits.total).focused($focus, equals: .total)
                }
                Section {
                    if vehicle.isBEV {
                        NumberRow("Start charge", text: $startSoC.text, unit: "%").focused($focus, equals: .startSoC)
                        NumberRow("End charge", text: $endSoC.text, unit: "%").focused($focus, equals: .endSoC)
                    } else {
                        Toggle("Partial Fill", isOn: Binding(get: { !isFull }, set: { isFull = !$0 }))
                        Toggle("Missed Previous Fill", isOn: $missedPrevious)
                    }
                } footer: {
                    Text(
                        vehicle.isBEV ? "Optional. Ending near the same charge level each time gives an exact efficiency."
                            : "Leave both off for a full tank. Partial fills count at the next full fill."
                    )
                }
                Section {
                    DatePicker("Date", selection: Binding(get: { date ?? model.now }, set: { date = $0 }))
                    TextField("Notes (optional)", text: $notes, axis: .vertical).focused($focus, equals: .notes)
                }
                ReceiptSection(filename: entry?.receiptFilename, edit: $receipt, isLoadingPhoto: $isLoadingPhoto)
                if entry != nil { DeleteRow(title: "Delete Entry", isConfirming: $isConfirmingDelete, action: delete) }
            }
            .editorToolbar(
                entry != nil ? "Edit Entry" : vehicle.isBEV ? "Log Charge" : "Log Fill-Up",
                isBusy: model.isBusy || isLoadingPhoto, save: save
            )
            .onChange(of: unitPrice) { if focus == .unitPrice { isTotalDerived = true; updatePrices() } }
            .onChange(of: total.text) { if focus == .total { isTotalDerived = false; updatePrices() } }
            .onChange(of: quantity.text) { if focus == .quantity { updatePrices() } }
            .task { if entry == nil { focus = .odometer } }
            .alert(
                "Check the Odometer",
                isPresented: Binding(get: { model.pendingFuel != nil }, set: { if !$0 { model.pendingFuel = nil } }),
                presenting: model.pendingFuel
            ) { pending in
                // A large jump keeps the chain, so its button must not claim to break it.
                Button(pending.breaksChain ? "Save & Break Chain" : "Save Anyway") {
                    Task { if await model.confirm(pending) { dismiss() } }
                }
                Button("Fix Reading", role: .cancel) { focus = .odometer }
            } message: { Text($0.message) }
        }
    }

    private var priceUnits: (perQuantity: String, total: String) {
        let quantityUnit = vehicle.preset.quantityUnit.symbol
        #if DEBUG
        // App Store screenshots must not show a currency.
        if model.isDemo { return ("per \(quantityUnit)", "") }
        #endif
        return ("\(model.currencyCode)/\(quantityUnit)", model.currencyCode)
    }

    /// Fills in whichever price the user did not type last.
    private func updatePrices() {
        if isTotalDerived {
            guard let amount = Display.parse(quantity.text), let price = Display.parse(unitPrice),
                  let cost = UnitConversions.calculateTotalCost(quantity: amount, unitPrice: price)
            else { return total.text = "" }
            total.text = Display.roundedField(cost)
        } else {
            unitPrice = total.value.map { Self.unitPrice(total: $0, quantity: quantity.text) } ?? ""
        }
    }

    private static func unitPrice(total: Decimal, quantity: String) -> String {
        Display.parse(quantity)
            .flatMap { UnitConversions.calculateUnitPrice(totalCost: total, quantity: $0, scale: 3) }
            .map { Display.roundedField($0, digits: 2...3) } ?? ""
    }

    private func save() {
        guard let reading = odometer.value else { return problem = String(localized: "Enter the odometer reading.") }
        guard let amount = quantity.value else { return problem = String(localized: "Enter the quantity.") }
        guard let cost = total.value else { return problem = String(localized: "Enter the total cost, or 0 if it was free.") }
        let (start, end) = (startSoC.value, endSoC.value)
        let isBadLevel = [startSoC, endSoC].contains { level in
            !level.isEmpty && !(level.value.map { (0...100).contains($0) } ?? false)
        }
        if isBadLevel { return problem = String(localized: "Enter charge levels from 0 to 100.") }
        if let start, let end, end < start {
            return problem = String(localized: "End charge must be at or above start charge.")
        }
        problem = nil
        let when = date ?? model.now
        let snapshot = FuelEntrySnapshot(
            recordID: entry?.recordID ?? UUID(), vehicleID: vehicle.recordID, date: when, odometer: reading,
            quantity: amount, totalCost: cost, isFull: isFull, missedPrevious: missedPrevious, startSoCPercent: start,
            endSoCPercent: end, notes: notes, receiptFilename: entry?.receiptFilename,
            receiptExplicitlyRemoved: entry?.receiptExplicitlyRemoved ?? false,
            createdAt: entry?.createdAt ?? Date(), updatedAt: Date()
        )
        Task {
            switch await model.submitFuel(snapshot, expectedBaseUpdatedAt: entry?.updatedAt, receipt: receipt) {
            case .saved: dismiss()
            case .needsConfirmation: break
            case .failed(let message): problem = message
            }
        }
    }

    private func delete() {
        guard let entry else { return }
        Task { if await model.deleteFuel(entry.recordID) { dismiss() } }
    }
}

// MARK: - Service sheet

struct ServiceEntrySheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot
    let entry: ServiceEntrySnapshot?

    private enum Field { case parts, labor }

    @FocusState private var focus: Field?
    @State private var date: Date?
    @State private var odometer: NumberField<Double>
    @State private var category: ServiceCategory
    @State private var title: String
    @State private var isDIY: Bool
    @State private var shopName: String
    @State private var parts: NumberField<Decimal>
    @State private var labor: NumberField<Decimal>
    @State private var total: NumberField<Decimal>
    @State private var notes: String
    @State private var receipt = ReceiptEdit()
    @State private var isLoadingPhoto = false
    @State private var problem: String?
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot, entry: ServiceEntrySnapshot?) {
        (self.vehicle, self.entry) = (vehicle, entry)
        _date = State(initialValue: entry?.date)
        _odometer = State(initialValue: NumberField(entry?.odometer))
        _category = State(initialValue: entry?.category ?? .oilChange)
        _title = State(initialValue: entry?.title ?? "")
        _isDIY = State(initialValue: entry?.isDIY ?? false)
        _shopName = State(initialValue: entry?.shopName ?? "")
        _parts = State(initialValue: NumberField(money: entry?.partsCost, blankWhenZero: true))
        _labor = State(initialValue: NumberField(money: entry?.laborCost, blankWhenZero: true))
        _total = State(initialValue: NumberField(money: entry?.totalCost))
        _notes = State(initialValue: entry?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { ProblemRow(text: problem) }
                Section("Service") {
                    Picker("Category", selection: $category) {
                        ForEach(ServiceCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("Title, such as \(category.title)", text: $title)
                    DatePicker("Date", selection: Binding(get: { date ?? model.now }, set: { date = $0 }), displayedComponents: .date)
                    NumberRow("Odometer (optional)", text: $odometer.text, unit: vehicle.preset.distanceUnit.symbol)
                }
                Section("Who Did the Work") {
                    Picker("Who did the work", selection: $isDIY) {
                        Text("Shop").tag(false)
                        Text("DIY").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if !isDIY { TextField("Shop name (optional)", text: $shopName) }
                }
                Section("Cost") {
                    NumberRow("Parts", text: $parts.text, unit: model.currencyCode).focused($focus, equals: .parts)
                    NumberRow("Labor", text: $labor.text, unit: model.currencyCode).focused($focus, equals: .labor)
                    NumberRow("Total", text: $total.text, unit: model.currencyCode)
                }
                Section("Notes") { TextField("Notes (optional)", text: $notes, axis: .vertical) }
                ReceiptSection(filename: entry?.receiptFilename, edit: $receipt, isLoadingPhoto: $isLoadingPhoto)
                if entry != nil { DeleteRow(title: "Delete Service", isConfirming: $isConfirmingDelete, action: delete) }
            }
            .editorToolbar(entry == nil ? "Log Service" : "Edit Service", isBusy: model.isBusy || isLoadingPhoto, save: save)
            .onChange(of: parts.text) { if focus == .parts { sum() } }
            .onChange(of: labor.text) { if focus == .labor { sum() } }
        }
    }

    private func sum() {
        let filled = [parts, labor].filter { !$0.isEmpty }
        let amounts = filled.compactMap(\.value)
        guard !filled.isEmpty, amounts.count == filled.count else { return total.text = "" }
        total.text = Display.roundedField(amounts.reduce(0, +))
    }

    private func save() {
        func amount(_ field: NumberField<Decimal>) -> Decimal? { field.isEmpty ? 0 : field.value }
        guard let partsCost = amount(parts), let laborCost = amount(labor), let totalCost = total.value else {
            return problem = String(localized: "Enter costs as numbers. Use 0 for the total if it was free.")
        }
        let reading = odometer.value
        if !odometer.isEmpty && reading == nil {
            return problem = String(localized: "Enter the odometer as a number, or leave it empty.")
        }
        problem = nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let shop = shopName.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = ServiceEntrySnapshot(
            recordID: entry?.recordID ?? UUID(), vehicleID: vehicle.recordID, date: date ?? model.now, odometer: reading,
            category: category, title: name.isEmpty ? category.title : name, isDIY: isDIY,
            shopName: isDIY || shop.isEmpty ? nil : shop, partsCost: partsCost, laborCost: laborCost, totalCost: totalCost,
            notes: notes, receiptFilename: receipt.remove ? nil : entry?.receiptFilename,
            receiptExplicitlyRemoved: receipt.isExplicitlyRemoved(before: entry?.receiptExplicitlyRemoved ?? false),
            createdAt: entry?.createdAt ?? Date(), updatedAt: Date()
        )
        Task {
            if await model.saveService(snapshot, expectedBaseUpdatedAt: entry?.updatedAt, receipt: receipt) { dismiss() }
        }
    }

    private func delete() {
        guard let entry else { return }
        Task { if await model.deleteService(entry.recordID) { dismiss() } }
    }
}
