import GlovebookCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Staged CSV import (Parse -> Preview -> Confirm / Cancel)

struct CSVImportSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let vehicle: VehicleSnapshot

    @State private var preset: CSVImportPreset = .generic
    @State private var priceMode: CSVPriceColumnMode = .requireExplicit
    @State private var isPicking = false
    @State private var isWorking = false
    @State private var loadedSource: LoadedCSVSource?
    @State private var staged: StagedCSVImport?
    @State private var failure: CSVStageFailure?

    var body: some View {
        let units = vehicle.preset
        NavigationStack {
            Form {
                VehicleContextHeader(vehicle: vehicle)

                Section {
                    Picker("File format", selection: $preset) {
                        Text("Generic").tag(CSVImportPreset.generic)
                        Text("Fuelly").tag(CSVImportPreset.fuelly)
                        Text("Road Trip").tag(CSVImportPreset.roadTrip)
                    }
                    .disabled(isWorking)
                    Picker("“Price” column means", selection: $priceMode) {
                        Text("Price per unit").tag(CSVPriceColumnMode.unitPrice)
                        Text("Total cost").tag(CSVPriceColumnMode.totalCost)
                        Text("Do not guess").tag(CSVPriceColumnMode.requireExplicit)
                    }
                    .disabled(isWorking)
                } footer: {
                    Text("The price choice only matters when a column is named just “price”.")
                        .foregroundStyle(GarageTheme.muted)
                }

                Section {
                    Button(staged == nil && loadedSource == nil ? "Choose CSV File" : "Choose Another CSV File") {
                        isPicking = true
                    }
                    .buttonStyle(FilledButtonStyle(fill: staged == nil ? GarageTheme.jadeButton : GarageTheme.ironButton))
                    .disabled(isWorking)
                } footer: {
                    Text("""
                        Target vehicle: \(vehicle.name). Numbers are read as \(units.distanceUnit.symbol) and \
                        \(units.quantityUnit.symbol), and are not converted. Nothing is saved until you tap Import Valid Rows.
                        """)
                    .foregroundStyle(GarageTheme.muted)
                }

                if isWorking {
                    Section {
                        ProgressView("Checking CSV file…")
                    }
                }

                if let failure {
                    Section {
                        ProblemRow(text: String(localized: "Nothing was imported. \(failure.message)"))
                        DiagnosticCodeRow(code: failure.diagnosticCode)
                    } header: {
                        Text("Could Not Read CSV")
                            .foregroundStyle(GarageTheme.muted)
                    }
                }

                if let staged {
                    previewSections(staged)
                }
            }
            .navigationTitle("Import CSV")
            .inlineNavigationTitle()
            .formStyle(.grouped)
            .interactiveDismissDisabled(isWorking)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
        }
        .onChange(of: preset) {
            let nextPriceMode: CSVPriceColumnMode = preset == .fuelly ? .unitPrice : .requireExplicit
            if priceMode != nextPriceMode {
                priceMode = nextPriceMode
            } else {
                restageIfLoaded()
            }
        }
        .onChange(of: priceMode) {
            restageIfLoaded()
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            isWorking = true
            Task {
                let outcome = await model.stageCSV(from: result, into: vehicle, preset: preset, priceMode: priceMode)
                applyOutcome(outcome)
                isWorking = false
            }
        }
    }

    private func restageIfLoaded() {
        guard let source = loadedSource else { return }
        isWorking = true
        Task {
            let outcome = await model.restageCSV(
                text: source.text, filename: source.filename, into: vehicle, preset: preset, priceMode: priceMode
            )
            applyOutcome(outcome)
            isWorking = false
        }
    }

    private func applyOutcome(_ outcome: CSVStageOutcome) {
        let next = CSVImportPlan.transition(
            loadedSource: loadedSource,
            staged: staged,
            failure: failure,
            outcome: outcome
        )
        loadedSource = next.loadedSource
        staged = next.staged
        failure = next.failure
    }

    @ViewBuilder private func previewSections(_ staged: StagedCSVImport) -> some View {
        let units = vehicle.preset
        Section {
            LabeledContent("File") {
                Text(staged.sourceFilename).foregroundStyle(GarageTheme.muted)
            }
            LabeledContent("Target vehicle") {
                Text(staged.vehicleName).foregroundStyle(GarageTheme.muted)
            }
            LabeledContent("Units (not converted)") {
                Text("\(units.distanceUnit.symbol), \(units.quantityUnit.symbol)")
                    .foregroundStyle(GarageTheme.muted)
            }
            LabeledContent("Valid rows ready") {
                Text("\(staged.validRows.count)")
                    .monospacedDigit()
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }
            LabeledContent("Duplicates skipped") {
                Text("\(staged.duplicateCount)")
                    .monospacedDigit()
                    .foregroundStyle(GarageTheme.muted)
            }
            LabeledContent("Rejected rows") {
                Text("\(staged.rowErrors.count)")
                    .monospacedDigit()
                    .foregroundStyle(GarageTheme.muted)
            }
        } header: {
            Text("Staged Preview")
                .foregroundStyle(GarageTheme.muted)
        } footer: {
            Group {
                if staged.validRows.isEmpty {
                    Text("No new valid rows to import. Your current log has not changed.")
                } else {
                    Text("Your log has not changed yet. Review the sample dates below, then tap Import Valid Rows to save.")
                }
            }
            .foregroundStyle(GarageTheme.muted)
        }

        if !staged.dateSamples.isEmpty {
            Section {
                ForEach(staged.dateSamples, id: \.line) { sample in
                    let formattedDate = sample.parsedDate.formatted(date: .abbreviated, time: .omitted)
                    AdaptiveRow {
                        Text("Line \(sample.line): “\(sample.rawText)”")
                            .font(.subheadline.monospacedDigit())
                        Spacer(minLength: 0)
                        if sample.isAmbiguousSlashDate {
                            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                                Text(formattedDate)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(GarageTheme.rust)
                                SolidPill(
                                    text: String(localized: "Day/month?"),
                                    systemImage: "exclamationmark.triangle.fill",
                                    fill: GarageTheme.rustButton
                                )
                            }
                        } else {
                            Text(formattedDate)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "Line \(sample.line): “\(sample.rawText)”"))
                    .accessibilityValue(
                        sample.isAmbiguousSlashDate
                            ? String(localized: "Read as \(formattedDate). Ambiguous slash date, check month and day order.")
                            : String(localized: "Read as \(formattedDate)")
                    )
                }
            } header: {
                Text("Sample Parsed Dates")
                    .foregroundStyle(GarageTheme.muted)
            } footer: {
                Text("Dates with slashes are read as month/day/year. Cancel if your file uses day/month/year.")
                    .foregroundStyle(GarageTheme.muted)
            }
        }

        if staged.unresolvedReceiptCount > 0 {
            Section {
                LabeledContent("Receipt photos not on device") {
                    Text("\(staged.unresolvedReceiptCount)")
                        .monospacedDigit()
                        .foregroundStyle(GarageTheme.muted)
                }
            } footer: {
                Text("The CSV names these photos, which are not on this device. Valid rows will keep the photo names so a backup can supply them later.")
                    .foregroundStyle(GarageTheme.muted)
            }
        }

        if !staged.rowErrors.isEmpty {
            Section {
                ForEach(Array(staged.rowErrors.enumerated()), id: \.offset) { _, error in
                    Text(Display.csvError(error))
                        .font(.subheadline.monospacedDigit())
                }
                if let firstError = staged.rowErrors.first {
                    DiagnosticCodeRow(code: Display.diagnosticCode(for: firstError))
                }
            } header: {
                Text("Rows to Fix")
                    .foregroundStyle(GarageTheme.muted)
            }
        }

        Section {
            Button("Import Valid Rows") {
                commit(staged)
            }
            .buttonStyle(FilledButtonStyle(fill: GarageTheme.jadeButton))
            .disabled(staged.validRows.isEmpty || isWorking || model.isBusy)
        }
    }

    private func commit(_ staged: StagedCSVImport) {
        isWorking = true
        Task {
            let saved = await model.commitCSV(staged)
            isWorking = false
            if saved { dismiss() }
        }
    }
}
