import GlovebookCore
import SwiftUI

struct LogTabView: View {
    @Environment(AppViewModel.self) private var model
    @State private var pendingDelete: Item?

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

        var hasReceipt: Bool {
            switch self {
            case .fuel(let entry): entry.receiptFilename != nil
            case .service(let entry): entry.receiptFilename != nil
            }
        }

        var deleteTitle: LocalizedStringKey {
            switch self {
            case .fuel: "Delete Entry"
            case .service: "Delete Service"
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
            .quickLogToolbar()
        }
        .confirmationDialog(
            pendingDelete?.deleteTitle ?? "Delete", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), titleVisibility: .visible, presenting: pendingDelete
        ) { item in
            Button(item.deleteTitle, role: .destructive) { delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.hasReceipt ? "This also deletes its receipt photo. You cannot undo this." : "You cannot undo this.")
        }
    }

    private func delete(_ item: Item) {
        Task {
            switch item {
            case .fuel(let entry): _ = await model.deleteFuel(entry.recordID)
            case .service(let entry): _ = await model.deleteService(entry.recordID)
            }
        }
    }

    private func history(_ vehicle: VehicleSnapshot) -> some View {
        List {
            // In the header, because a list row would clip the button corners.
            Section {} header: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(vehicle.name)
                        .foregroundStyle(GarageTheme.muted)
                    AdaptiveRow {
                        Button { model.activeSheet = .fuel(vehicle, nil) } label: {
                            Label(vehicle.isBEV ? "Log Charge" : "Log Fill-Up", systemImage: vehicle.isBEV ? "bolt.fill" : "fuelpump.fill")
                        }
                        .buttonStyle(FilledButtonStyle(fill: GarageTheme.jadeButton))
                        Button { model.activeSheet = .service(vehicle, nil) } label: {
                            Label("Log Service", systemImage: "wrench.and.screwdriver.fill")
                        }
                        .buttonStyle(FilledButtonStyle(fill: GarageTheme.ironButton))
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
                Section {
                    ForEach(month.items) { item in row(item, vehicle) }
                } header: {
                    Text(month.start.formatted(.dateTime.month(.wide).year()))
                        .foregroundStyle(GarageTheme.muted)
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: Item, _ vehicle: VehicleSnapshot) -> some View {
        switch item {
        case .fuel(let entry):
            Button { model.activeSheet = .fuel(vehicle, entry) } label: {
                FuelRow(entry: entry, badge: model.stats.badges[entry.recordID], preset: vehicle.preset, cost: model.visibleMoney(entry.totalCost))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this entry to edit")
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { deleteButton(item) }
        case .service(let entry):
            Button { model.activeSheet = .service(vehicle, entry) } label: {
                ServiceRow(entry: entry, unit: vehicle.preset.distanceUnit, cost: model.visibleMoney(entry.totalCost))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this service to edit")
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { deleteButton(item) }
        }
    }

    /// Asks first. It has no destructive role, because that role hides the row before the user confirms.
    private func deleteButton(_ item: Item) -> some View {
        Button("Delete", systemImage: "trash") { pendingDelete = item }.tint(GarageTheme.crimsonButton)
    }
}

private struct LogRowLayout<Pills: View>: View {
    let icon: String
    let title: String
    let detail: String
    let cost: String?
    let hasReceipt: Bool
    @ViewBuilder let pills: Pills

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow {
                Label(title, systemImage: icon).font(.subheadline.weight(.semibold).monospacedDigit())
                Spacer(minLength: 0)
                if let cost { Text(cost).font(.subheadline.monospacedDigit()) }
            }
            Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(GarageTheme.muted)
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
    let cost: String?

    var body: some View {
        LogRowLayout(
            icon: preset.isBEV ? "bolt.fill" : "fuelpump.fill", title: Display.distance(entry.odometer, preset.distanceUnit),
            detail: "\(entry.date.formatted(date: .abbreviated, time: .omitted)) · \(Display.number(entry.quantity, digits: 3)) \(preset.quantityUnit.symbol)",
            cost: cost, hasReceipt: entry.receiptFilename != nil
        ) {
            if let text = badge?.text {
                SolidPill(
                    text: [text, badge?.kind.map(Display.shortAccuracy)].compactMap(\.self).joined(separator: " "),
                    fill: GarageTheme.jadeButton
                )
            }
            if !preset.isBEV && !entry.isFull { SolidPill(text: String(localized: "Partial"), fill: GarageTheme.brassButton) }
            if entry.missedPrevious {
                SolidPill(
                    text: preset.isBEV ? String(localized: "Missed charge") : String(localized: "Missed fill"),
                    fill: GarageTheme.rustButton
                )
            }
            if let note = badge?.note { Text(note).font(.caption).foregroundStyle(GarageTheme.muted) }
        }
    }
}

private struct ServiceRow: View {
    let entry: ServiceEntrySnapshot
    let unit: DistanceUnit
    let cost: String?

    var body: some View {
        LogRowLayout(
            icon: "wrench.and.screwdriver.fill", title: entry.title,
            detail: [
                entry.date.formatted(date: .abbreviated, time: .omitted), entry.odometer.map { Display.distance($0, unit) }, entry.category.title,
            ].compactMap(\.self).joined(separator: " · "),
            cost: cost, hasReceipt: entry.receiptFilename != nil
        ) {
            SolidPill(text: entry.isDIY ? String(localized: "DIY") : entry.shopName ?? String(localized: "Shop"))
        }
    }
}
