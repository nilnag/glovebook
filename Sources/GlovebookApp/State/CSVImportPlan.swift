import Foundation
import GlovebookCore

/// Decides which rows of a CSV file are new and surfaces sample parsed dates before any `SwiftData` mutation.
struct CSVImportPlan: Sendable, Equatable {
    let rows: [CSVFuelRow]
    let duplicateCount: Int
    let dateSamples: [CSVDateSample]
    let rowErrors: [CSVParseError]

    /// A date without a time means that day where the user is, so it is read in the device's time zone.
    init(
        text: String,
        preset: CSVImportPreset,
        priceMode: CSVPriceColumnMode,
        existing: [FuelEntrySnapshot],
        timeZone: TimeZone = .current,
        maxDateSamples: Int = 5
    ) throws {
        let staged = try CSVStagingEvaluation(
            text: text,
            preset: preset,
            priceMode: priceMode,
            existing: existing,
            timeZone: timeZone,
            maxDateSamples: maxDateSamples
        )
        rows = staged.validRows
        duplicateCount = staged.duplicateCount
        dateSamples = staged.dateSamples
        rowErrors = staged.rowErrors
    }

    /// Pure state-transition helper updating `(loadedSource, staged, failure)` atomically across CSV stage outcomes,
    /// clearing `loadedSource` whenever a failed file read produces `rawText == nil`.
    static func transition(
        loadedSource: LoadedCSVSource?,
        staged: StagedCSVImport?,
        failure: CSVStageFailure?,
        outcome: CSVStageOutcome
    ) -> (loadedSource: LoadedCSVSource?, staged: StagedCSVImport?, failure: CSVStageFailure?) {
        switch outcome {
        case .cancelled:
            return (loadedSource, staged, failure)
        case .staged(let plan):
            return (
                LoadedCSVSource.resolve(previous: loadedSource, rawText: plan.rawText, filename: plan.sourceFilename),
                plan,
                nil
            )
        case .failed(let rawText, let filename, let message, let diagnosticCode):
            return (
                LoadedCSVSource.resolve(previous: loadedSource, rawText: rawText, filename: filename),
                nil,
                CSVStageFailure(message: message, diagnosticCode: diagnosticCode)
            )
        }
    }
}

struct CSVStageFailure: Sendable, Equatable {
    let message: String
    let diagnosticCode: String
}
