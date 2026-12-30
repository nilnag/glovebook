import Foundation
import GlovebookCore
import GlovebookServices

enum AppTab: Hashable { case garage, log, trends, settings }

struct StoreFailure: Equatable {
    let message: String
    let diagnosticCode: String
}

enum StorePhase: Equatable {
    case loading, ready
    case failed(StoreFailure)
}

enum ActiveSheet: Identifiable {
    case fuel(VehicleSnapshot, FuelEntrySnapshot?)
    case service(VehicleSnapshot, ServiceEntrySnapshot?)
    case vehicle(VehicleSnapshot?)
    case odometer(VehicleSnapshot)
    case rule(VehicleSnapshot, MaintenanceRuleSnapshot?)
    case csvImport(VehicleSnapshot)
    case binder(VehicleSnapshot)
    case restore(BackupPreviewSummary)

    var id: String {
        switch self {
        case .fuel(let vehicle, let entry): "fuel-\(entry?.recordID ?? vehicle.recordID)"
        case .service(let vehicle, let entry): "service-\(entry?.recordID ?? vehicle.recordID)"
        case .vehicle(let vehicle): "vehicle-\(vehicle?.recordID.uuidString ?? "new")"
        case .odometer(let vehicle): "odometer-\(vehicle.recordID)"
        case .rule(let vehicle, let rule): "rule-\(rule?.recordID ?? vehicle.recordID)"
        case .csvImport(let vehicle): "csv-\(vehicle.recordID)"
        case .binder(let vehicle): "binder-\(vehicle.recordID)"
        case .restore: "restore"
        }
    }
}

struct AppNotice: Equatable {
    let title, message: String
    let diagnosticCode: String?

    init(title: LocalizedStringResource, message: String, diagnosticCode: String? = nil) {
        (self.title, self.message, self.diagnosticCode) = (String(localized: title), message, diagnosticCode)
    }

    var alertBody: String {
        guard let diagnosticCode else { return message }
        return "\(message)\n\n\(String(localized: "Diagnostic code: \(diagnosticCode)"))"
    }
}

struct StoreNotOpenError: LocalizedError {
    var errorDescription: String? { String(localized: "Your log is not open yet. Try again in a moment.") }
}

/// A receipt change made in a form: a new photo, a removal, or neither.
struct ReceiptEdit {
    var newData: Data?
    var remove = false

    /// Remembers a removal across later edits, so a merge does not bring back a photo the user took off.
    func isExplicitlyRemoved(before: Bool) -> Bool { newData == nil && (remove || before) }
}

/// An entry held back until the user confirms its odometer reading.
struct PendingFuelSave {
    let entry: FuelEntrySnapshot
    /// The version that the form opened. Nil for a new entry.
    let expectedBaseUpdatedAt: Date?
    let receipt: ReceiptEdit
    let message: String
    /// The entry itself reads lower than the one before it.
    let approveCurrentRollback: Bool
    /// The next entry reads lower than this one, so the approval belongs on that record.
    let approveFollowing: RollbackApprovalTarget?

    var breaksChain: Bool { approveCurrentRollback || approveFollowing != nil }
}

/// `failed(nil)` means `AppViewModel.notice` already explains the problem.
enum FuelSaveOutcome { case saved, needsConfirmation, failed(String?) }

struct ExportRequest<Document> { let document: Document; let filename: String }

/// A finished backup that lacks some photos. The user decides whether to save it.
struct IncompleteBackup {
    let request: ExportRequest<GlovebookBackupDocument>
    let missingReceiptCount: Int
}

/// Everything that can identify the seller starts off.
struct BinderToggles: Equatable {
    var vin = false, licensePlate = false, receipts = false

    func options(currencyCode: String, includeCosts: Bool = true) -> ResaleBinderOptions {
        ResaleBinderOptions(
            includeVIN: vin, includeLicensePlate: licensePlate, includeReceiptThumbnails: receipts,
            currencyCode: currencyCode, includeCosts: includeCosts
        )
    }
}
