import GlovebookCore
import SwiftUI

struct TrendsBinderTabView: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showsTable = false

    private var usesTwoColumnFooterCards: Bool {
        horizontalSizeClass == .regular && !typeSize.isAccessibilitySize
    }

    var body: some View {
        NavigationStack {
            Group {
                if let vehicle = model.activeVehicle {
                    ScrollView {
                        VStack(spacing: 14) {
                            summary(vehicle)
                            if showsTable { TrendTables(vehicle: vehicle) } else { TrendCharts(vehicle: vehicle) }
                            if usesTwoColumnFooterCards {
                                HStack(alignment: .top, spacing: 14) {
                                    binderCard(vehicle)
                                    transferCard(vehicle)
                                }
                            } else {
                                binderCard(vehicle)
                                transferCard(vehicle)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                        .readableContentWidth()
                    }
                    .background(GarageTheme.screenBackground)
                } else {
                    ContentUnavailableView {
                        Label("No Trends Yet", systemImage: "chart.line.uptrend.xyaxis")
                    } description: {
                        Text("Add a vehicle and log a few entries to see efficiency and spending.")
                    } actions: {
                        Button("Add First Vehicle") { model.activeSheet = .vehicle(nil) }.buttonStyle(FilledButtonStyle())
                    }
                }
            }
            .navigationTitle("Trends & Binder")
            .inlineNavigationTitle()
            .quickLogToolbar()
        }
    }

    // MARK: Summary

    private func summary(_ vehicle: VehicleSnapshot) -> some View {
        let stats = model.stats
        let unit = vehicle.preset.distanceUnit
        let averageTitle: LocalizedStringResource = switch stats.averageKind {
        case .exactMatchedSoC: "Weighted average (exact)"
        case .approximateRolling: "Weighted average (approximate)"
        case nil: "Weighted average"
        }
        let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow {
                Text(vehicle.name).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(showsTable ? "Show Charts" : "Show as Table") { showsTable.toggle() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                tile(averageTitle, stats.average.map { Display.efficiency($0, vehicle.preset) })
                tile("Measured distance", stats.validDistance > 0 ? Display.distance(stats.validDistance, unit) : nil)
                if model.isDemo {
                    // App Store screenshots must not show any price.
                    tile(vehicle.isBEV ? "Charges logged" : "Fill-ups logged", "\(model.activeFuel.count)")
                    tile("Cost tracking", String(localized: "Ready"))
                } else {
                    tile("\(vehicle.energyName) cost per \(unit.symbol)", stats.costPerDistance.map(model.money))
                    tile("Total spend", model.money(stats.totalSpend))
                }
            }
        }
        .garageCard()
    }

    private func tile(_ title: LocalizedStringResource, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value ?? "—").font(.title2.bold().monospacedDigit())
            Text(title).font(.caption).foregroundStyle(GarageTheme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(value ?? String(localized: "Not enough entries yet"))
    }

    // MARK: Binder and transfer cards

    private func binderCard(_ vehicle: VehicleSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Resale Service Binder").font(.headline).accessibilityAddTraits(.isHeader)
            Text("A PDF of this car’s service history for a buyer. The VIN, license plate, and receipt photos are left out unless you add them. Photos are not redacted.")
                .font(.subheadline).foregroundStyle(GarageTheme.muted)
            Button { model.activeSheet = .binder(vehicle) } label: { Label("Preview Binder", systemImage: "doc.richtext") }
                .buttonStyle(FilledButtonStyle(fill: GarageTheme.jadeButton))
        }
        .garageCard()
    }

    private func transferCard(_ vehicle: VehicleSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CSV Import & Export").font(.headline).accessibilityAddTraits(.isHeader)
            Text("CSV files hold fill-ups and charges. Use a backup to keep everything.")
                .font(.subheadline).foregroundStyle(GarageTheme.muted)
            AdaptiveRow {
                Button("Import CSV") { model.activeSheet = .csvImport(vehicle) }
                Button("Export CSV") { Task { await model.exportCSV() } }.disabled(model.activeFuel.isEmpty || model.isBusy)
            }
            Divider()
            Text("Backup & Restore").font(.headline).accessibilityAddTraits(.isHeader)
            Text("A .glovebookbackup file holds every vehicle, entry, reminder, and receipt photo on this device.")
                .font(.subheadline).foregroundStyle(GarageTheme.muted)
            AdaptiveRow {
                Button("Save Backup") { Task { await model.exportBackup() } }
                Button("Restore Backup") { model.isPickingBackup = true }
            }
            .disabled(model.isBusy)
        }
        .buttonStyle(FilledButtonStyle(fill: GarageTheme.ironButton))
        .garageCard()
    }
}
