import GlovebookCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - CSV import

struct CSVImportSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot

    @State private var preset: CSVImportPreset = .generic
    @State private var priceMode: CSVPriceColumnMode = .requireExplicit
    @State private var isPicking = false
    @State private var isImporting = false
    @State private var summary: CSVImportSummary?

    var body: some View {
        let units = vehicle.preset
        NavigationStack {
            Form {
                Section {
                    Picker("File format", selection: $preset) {
                        Text("Generic").tag(CSVImportPreset.generic)
                        Text("Fuelly").tag(CSVImportPreset.fuelly)
                        Text("Road Trip").tag(CSVImportPreset.roadTrip)
                    }
                    Picker("“Price” column means", selection: $priceMode) {
                        Text("Price per unit").tag(CSVPriceColumnMode.unitPrice)
                        Text("Total cost").tag(CSVPriceColumnMode.totalCost)
                        Text("Do not guess").tag(CSVPriceColumnMode.requireExplicit)
                    }
                } footer: {
                    Text("The price choice only matters when a column is named just “price”.")
                }
                Section {
                    Button("Choose CSV File") { isPicking = true }.buttonStyle(FilledButtonStyle()).disabled(isImporting)
                } footer: {
                    Text("""
                        Rows are added to \(vehicle.name). Numbers are read as \(units.distanceUnit.symbol) and \
                        \(units.quantityUnit.symbol), and are not converted.
                        """)
                }
                if isImporting { ProgressView("Importing…") }
                if let summary { results(summary) }
            }
            .navigationTitle("Import CSV")
            .inlineNavigationTitle()
            .formStyle(.grouped)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: preset) { priceMode = preset == .fuelly ? .unitPrice : .requireExplicit }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            isImporting = true
            Task {
                summary = await model.importCSV(from: result, into: vehicle, preset: preset, priceMode: priceMode)
                isImporting = false
            }
        }
    }

    @ViewBuilder private func results(_ summary: CSVImportSummary) -> some View {
        Section("Result") {
            if let failure = summary.failure { ProblemRow(text: String(localized: "Nothing was imported. \(failure)")) } else {
                LabeledContent("Imported", value: "\(summary.importedCount)")
                if summary.duplicateCount > 0 { LabeledContent("Duplicates skipped", value: "\(summary.duplicateCount)") }
                if !summary.rowErrors.isEmpty { LabeledContent("Skipped with errors", value: "\(summary.rowErrors.count)") }
            }
        }
        if summary.unresolvedReceiptCount > 0 {
            Section {
                LabeledContent("Receipt photos not found", value: "\(summary.unresolvedReceiptCount)")
            } footer: {
                Text("The file names these photos, but they are not on this device. The entries were imported without the pictures. Restore a backup that has them, or add them by hand.")
            }
        }
        if !summary.rowErrors.isEmpty {
            Section("Rows to Fix") {
                ForEach(Array(summary.rowErrors.enumerated()), id: \.offset) { _, error in
                    Text(Display.csvError(error)).font(.subheadline)
                }
            }
        }
    }
}
