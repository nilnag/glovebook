import GlovebookCore
import PhotosUI
import SwiftUI

struct LogTabView: View {
    @Environment(AppViewModel.self) private var model

    private enum Item: Identifiable {
        case fuel(FuelEntrySnapshot)
        case service(ServiceEntrySnapshot)

        var id: UUID {
            switch self {
            case .fuel(let entry): entry.recordID
            case .service(let entry): entry.recordID
            }
        }

        var date: Date {
            switch self {
            case .fuel(let entry): entry.date
            case .service(let entry): entry.date
            }
        }
    }

    private var months: [(start: Date, items: [Item])] {
        let items = model.activeFuel.map(Item.fuel) + model.activeServices.map(Item.service)
        let calendar = Calendar.current
        return Dictionary(grouping: items) { calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }
            .map { ($0.key, $0.value.sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }) }
            .sorted { $0.start > $1.start }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let vehicle = model.activeVehicle { history(vehicle) } else {
                    ContentUnavailableView {
                        Label("No Vehicle Selected", systemImage: "fuelpump.fill")
                    } description: {
                        Text("Add a vehicle first. Then you can log fill-ups, charging, and service.")
                    } actions: {
                        Button("Add First Vehicle") { model.activeSheet = .vehicle(nil) }.buttonStyle(FilledButtonStyle())
                    }
                }
            }
            .navigationTitle("Log")
        }
    }

    private func history(_ vehicle: VehicleSnapshot) -> some View {
        List {
            // In the header, because a list row would clip the button corners.
            Section {} header: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(vehicle.name)
                    AdaptiveRow {
                        Button { model.activeSheet = .fuel(vehicle, nil) } label: {
                            Label(vehicle.isBEV ? "Log Charge" : "Log Fill-Up", systemImage: vehicle.isBEV ? "bolt.fill" : "fuelpump.fill")
                        }
                        .buttonStyle(FilledButtonStyle())
                        Button { model.activeSheet = .service(vehicle, nil) } label: {
                            Label("Log Service", systemImage: "wrench.and.screwdriver.fill")
                        }
                        .buttonStyle(FilledButtonStyle(fill: GarageTheme.brassButton))
                    }
                }
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            if months.isEmpty {
                Text(vehicle.isBEV ? "Your charging and service history will show here." : "Your fill-ups and service history will show here.")
                    .foregroundStyle(GarageTheme.muted)
            }
            ForEach(months, id: \.start) { month in
                Section(month.start.formatted(.dateTime.month(.wide).year())) {
                    ForEach(month.items) { item in row(item, vehicle) }
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: Item, _ vehicle: VehicleSnapshot) -> some View {
        switch item {
        case .fuel(let entry):
            Button { model.activeSheet = .fuel(vehicle, entry) } label: {
                FuelRow(entry: entry, badge: model.stats.badges[entry.recordID], preset: vehicle.preset, cost: model.money(entry.totalCost))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this entry to edit")
            .swipeActions { deleteButton { await model.deleteFuel(entry.recordID) } }
        case .service(let entry):
            Button { model.activeSheet = .service(vehicle, entry) } label: {
                ServiceRow(entry: entry, unit: vehicle.preset.distanceUnit, cost: model.money(entry.totalCost))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this service to edit")
            .swipeActions { deleteButton { await model.deleteService(entry.recordID) } }
        }
    }

    // A full swipe never deletes: the user must tap the button.
    private func deleteButton(_ action: @escaping () async -> Bool) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { Task { _ = await action() } }
            .tint(GarageTheme.crimsonButton)
    }
}

private struct LogRowLayout<Pills: View>: View {
    let icon: String
    let title: String
    let detail: String
    let cost: String
    let hasReceipt: Bool
    @ViewBuilder let pills: Pills

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow {
                Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Text(cost).font(.subheadline.monospacedDigit())
            }
            Text(detail).font(.footnote).foregroundStyle(GarageTheme.muted)
            AdaptiveRow(spacing: 6) {
                pills
                if hasReceipt { Label("Receipt", systemImage: "paperclip").font(.caption).foregroundStyle(GarageTheme.muted) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct FuelRow: View {
    let entry: FuelEntrySnapshot
    let badge: EntryBadge?
    let preset: UnitPreset
    let cost: String

    var body: some View {
        LogRowLayout(
            icon: preset.isBEV ? "bolt.fill" : "fuelpump.fill", title: Display.distance(entry.odometer, preset.distanceUnit),
            detail: "\(entry.date.formatted(date: .abbreviated, time: .omitted)) · \(Display.number(entry.quantity, digits: 3)) \(preset.quantityUnit.symbol)",
            cost: cost, hasReceipt: entry.receiptFilename != nil
        ) {
            if let text = badge?.text {
                let suffix = switch badge?.kind {
                case .exactMatchedSoC: " Exact"
                case .approximateRolling: " Approx"
                case nil: ""
                }
                SolidPill(text: text + suffix, fill: GarageTheme.pineButton)
            }
            if !preset.isBEV && !entry.isFull { SolidPill(text: "Partial", fill: GarageTheme.brassButton) }
            if entry.missedPrevious { SolidPill(text: "Missed fill", fill: GarageTheme.rustButton) }
            if let note = badge?.note { Text(note).font(.caption).foregroundStyle(GarageTheme.muted) }
        }
    }
}

private struct ServiceRow: View {
    let entry: ServiceEntrySnapshot
    let unit: DistanceUnit
    let cost: String

    var body: some View {
        LogRowLayout(
            icon: "wrench.and.screwdriver.fill", title: entry.title,
            detail: [
                entry.date.formatted(date: .abbreviated, time: .omitted), entry.odometer.map { Display.distance($0, unit) }, entry.category.title,
            ].compactMap(\.self).joined(separator: " · "),
            cost: cost, hasReceipt: entry.receiptFilename != nil
        ) {
            SolidPill(text: entry.isDIY ? "DIY" : entry.shopName ?? "Shop")
        }
    }
}

// MARK: - Fill-up and charge sheet

struct FuelEntrySheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot
    let entry: FuelEntrySnapshot?

    private enum Field { case odometer, quantity, unitPrice, total, startSoC, endSoC, notes }

    @FocusState private var focus: Field?
    @State private var odometer: String
    @State private var quantity: String
    @State private var unitPrice: String
    @State private var total: String
    @State private var isTotalDerived = false
    @State private var isFull: Bool
    @State private var missedPrevious: Bool
    @State private var startSoC: String
    @State private var endSoC: String
    @State private var date: Date?
    @State private var notes: String
    @State private var receipt = ReceiptEdit()
    @State private var problem: String?
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot, entry: FuelEntrySnapshot?) {
        (self.vehicle, self.entry) = (vehicle, entry)
        _odometer = State(initialValue: Display.field(entry?.odometer))
        _quantity = State(initialValue: Display.field(entry?.quantity))
        _total = State(initialValue: entry.map { Display.field($0.totalCost) } ?? "")
        _unitPrice = State(initialValue: entry.map { Self.unitPrice(total: $0.totalCost, quantity: Display.field($0.quantity)) } ?? "")
        _isFull = State(initialValue: entry?.isFull ?? true)
        _missedPrevious = State(initialValue: entry?.missedPrevious ?? false)
        _startSoC = State(initialValue: Display.field(entry?.startSoCPercent))
        _endSoC = State(initialValue: Display.field(entry?.endSoCPercent))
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
                        NumberRow("Odometer", text: $odometer, unit: preset.distanceUnit.symbol).focused($focus, equals: .odometer)
                        if let last = model.latestOdometer(vehicle.recordID, upTo: entry?.date ?? .distantFuture, excluding: entry?.recordID) {
                            Text("Last: \(Display.distance(last, preset.distanceUnit))").font(.footnote).foregroundStyle(GarageTheme.muted)
                        }
                    }
                    NumberRow(vehicle.isBEV ? "Energy added" : "Quantity", text: $quantity, unit: preset.quantityUnit.symbol)
                        .focused($focus, equals: .quantity)
                    NumberRow("Unit price", text: $unitPrice, unit: "\(model.currencyCode)/\(preset.quantityUnit.symbol)")
                        .focused($focus, equals: .unitPrice)
                    NumberRow("Total cost", text: $total, unit: model.currencyCode).focused($focus, equals: .total)
                }
                Section {
                    if vehicle.isBEV {
                        NumberRow("Start charge", text: $startSoC, unit: "%").focused($focus, equals: .startSoC)
                        NumberRow("End charge", text: $endSoC, unit: "%").focused($focus, equals: .endSoC)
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
                ReceiptSection(filename: entry?.receiptFilename, edit: $receipt)
                if entry != nil { DeleteRow(title: "Delete Entry", isConfirming: $isConfirmingDelete, action: delete) }
            }
            .editorToolbar(
                entry != nil ? "Edit Entry" : vehicle.isBEV ? "Log Charge" : "Log Fill-Up", isBusy: model.isBusy, save: save
            )
            .onChange(of: unitPrice) { if focus == .unitPrice { isTotalDerived = true; updatePrices() } }
            .onChange(of: total) { if focus == .total { isTotalDerived = false; updatePrices() } }
            .onChange(of: quantity) { if focus == .quantity { updatePrices() } }
            .task { if entry == nil { focus = .odometer } }
            .alert(
                "Check the Odometer",
                isPresented: Binding(get: { model.pendingFuel != nil }, set: { if !$0 { model.pendingFuel = nil } }),
                presenting: model.pendingFuel
            ) { pending in
                // A large jump keeps the chain, so its button must not claim to break it.
                Button(pending.isRollback ? "Save & Break Chain" : "Save Anyway") {
                    Task { if await model.confirm(pending) { dismiss() } }
                }
                Button("Fix Reading", role: .cancel) { focus = .odometer }
            } message: { Text($0.message) }
        }
    }

    /// Fills in whichever price the user did not type last.
    private func updatePrices() {
        if isTotalDerived {
            guard let amount = Display.parse(quantity), let price = Display.parse(unitPrice),
                  let cost = UnitConversions.calculateTotalCost(quantity: amount, unitPrice: price)
            else { return total = "" }
            total = Display.field(cost)
        } else {
            unitPrice = Display.parse(total).map { Self.unitPrice(total: $0, quantity: quantity) } ?? ""
        }
    }

    private static func unitPrice(total: Decimal, quantity: String) -> String {
        Display.parse(quantity)
            .flatMap { UnitConversions.calculateUnitPrice(totalCost: total, quantity: $0, scale: 3) }
            .map { Display.field($0, digits: 2...3) } ?? ""
    }

    private func save() {
        guard let reading = Display.parseDouble(odometer) else { return problem = "Enter the odometer reading." }
        guard let amount = Display.parseDouble(quantity) else { return problem = "Enter the quantity." }
        guard let cost = Display.parse(total) else { return problem = "Enter the total cost, or 0 if it was free." }
        let (start, end) = (Display.parseDouble(startSoC), Display.parseDouble(endSoC))
        let isBadLevel = [(startSoC, start), (endSoC, end)].contains { text, value in
            !text.isEmpty && !(value.map { (0...100).contains($0) } ?? false)
        }
        if isBadLevel { return problem = "Enter charge levels from 0 to 100." }
        if let start, let end, end < start { return problem = "End charge must be at or above start charge." }
        problem = nil
        let when = date ?? model.now
        let snapshot = FuelEntrySnapshot(
            recordID: entry?.recordID ?? UUID(), vehicleID: vehicle.recordID, date: when, odometer: reading,
            quantity: amount, totalCost: cost, isFull: isFull, missedPrevious: missedPrevious, startSoCPercent: start,
            endSoCPercent: end, notes: notes, receiptFilename: entry?.receiptFilename,
            createdAt: entry?.createdAt ?? Date(), updatedAt: Date()
        )
        Task {
            switch await model.submitFuel(snapshot, receipt: receipt) {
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
    @State private var odometer: String
    @State private var category: ServiceCategory
    @State private var title: String
    @State private var isDIY: Bool
    @State private var shopName: String
    @State private var parts: String
    @State private var labor: String
    @State private var total: String
    @State private var notes: String
    @State private var receipt = ReceiptEdit()
    @State private var problem: String?
    @State private var isConfirmingDelete = false

    init(vehicle: VehicleSnapshot, entry: ServiceEntrySnapshot?) {
        (self.vehicle, self.entry) = (vehicle, entry)
        func amount(_ value: Decimal?) -> String { value.map { $0 == 0 ? "" : Display.field($0) } ?? "" }
        _date = State(initialValue: entry?.date)
        _odometer = State(initialValue: Display.field(entry?.odometer))
        _category = State(initialValue: entry?.category ?? .oilChange)
        _title = State(initialValue: entry?.title ?? "")
        _isDIY = State(initialValue: entry?.isDIY ?? false)
        _shopName = State(initialValue: entry?.shopName ?? "")
        _parts = State(initialValue: amount(entry?.partsCost))
        _labor = State(initialValue: amount(entry?.laborCost))
        _total = State(initialValue: entry.map { Display.field($0.totalCost) } ?? "")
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
                    NumberRow("Odometer (optional)", text: $odometer, unit: vehicle.preset.distanceUnit.symbol)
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
                    NumberRow("Parts", text: $parts, unit: model.currencyCode).focused($focus, equals: .parts)
                    NumberRow("Labor", text: $labor, unit: model.currencyCode).focused($focus, equals: .labor)
                    NumberRow("Total", text: $total, unit: model.currencyCode)
                }
                Section("Notes") { TextField("Notes (optional)", text: $notes, axis: .vertical) }
                ReceiptSection(filename: entry?.receiptFilename, edit: $receipt)
                if entry != nil { DeleteRow(title: "Delete Service", isConfirming: $isConfirmingDelete, action: delete) }
            }
            .editorToolbar(entry == nil ? "Log Service" : "Edit Service", isBusy: model.isBusy, save: save)
            .onChange(of: parts) { if focus == .parts { sum() } }
            .onChange(of: labor) { if focus == .labor { sum() } }
        }
    }

    private func sum() {
        let amounts = [parts, labor].filter { !$0.isEmpty }.map { Display.parse($0) }
        guard !amounts.isEmpty, !amounts.contains(nil) else { return total = "" }
        total = Display.field(UnitConversions.roundCurrencyHalfUp(amounts.compactMap(\.self).reduce(0, +)))
    }

    private func save() {
        func amount(_ text: String) -> Decimal? { text.isEmpty ? 0 : Display.parse(text) }
        guard let partsCost = amount(parts), let laborCost = amount(labor), let totalCost = Display.parse(total) else {
            return problem = "Enter costs as numbers. Use 0 for the total if it was free."
        }
        let reading = Display.parseDouble(odometer)
        if !odometer.isEmpty && reading == nil { return problem = "Enter the odometer as a number, or leave it empty." }
        problem = nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let shop = shopName.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = ServiceEntrySnapshot(
            recordID: entry?.recordID ?? UUID(), vehicleID: vehicle.recordID, date: date ?? model.now, odometer: reading,
            category: category, title: name.isEmpty ? category.title : name, isDIY: isDIY,
            shopName: isDIY || shop.isEmpty ? nil : shop, partsCost: partsCost, laborCost: laborCost, totalCost: totalCost,
            notes: notes, receiptFilename: entry?.receiptFilename, createdAt: entry?.createdAt ?? Date(), updatedAt: Date()
        )
        Task { if await model.saveService(snapshot, receipt: receipt) { dismiss() } }
    }

    private func delete() {
        guard let entry else { return }
        Task { if await model.deleteService(entry.recordID) { dismiss() } }
    }
}

// MARK: - Receipt photo

private struct ReceiptSection: View {
    @Environment(AppViewModel.self) private var model
    let filename: String?
    @Binding var edit: ReceiptEdit
    @State private var selection: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var problem: String?

    private var hasReceipt: Bool { edit.newData != nil || (filename != nil && !edit.remove) }

    var body: some View {
        // Read here because the picker label builds outside the main actor.
        let replaces = hasReceipt
        Section {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 220)
                    .frame(maxWidth: .infinity).accessibilityLabel("Receipt photo")
            }
            if let problem { ProblemRow(text: problem) }
            PhotosPicker(selection: $selection, matching: .images) {
                Label(replaces ? "Replace Receipt Photo" : "Add Receipt Photo", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            if hasReceipt {
                Button("Remove Receipt", systemImage: "trash", role: .destructive) {
                    edit = ReceiptEdit(newData: nil, remove: filename != nil)
                    (selection, preview, problem) = (nil, nil, nil)
                }
                .frame(minHeight: 44)
            }
        } header: {
            Text("Receipt")
        } footer: {
            Text("GPS & camera EXIF stripped automatically")
        }
        .task {
            guard let filename, preview == nil, edit.newData == nil else { return }
            do { preview = try await model.receiptImage(filename) } catch { problem = "The saved receipt photo could not be opened." }
        }
        .task(id: selection) {
            guard let selection else { return }
            do {
                guard let data = try await selection.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                let image = try await ReceiptThumbnail.decode(data)
                guard !Task.isCancelled else { return }
                (edit, preview, problem) = (ReceiptEdit(newData: data), image, nil)
            } catch is CancellationError {
                return
            } catch {
                problem = "That photo could not be opened. Your entry has not changed. Try another photo."
            }
        }
    }
}
