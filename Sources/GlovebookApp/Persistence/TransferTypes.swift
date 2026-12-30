import Foundation
import GlovebookCore
import GlovebookServices
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    public static let glovebookBackup = UTType(exportedAs: "local.nilnag.glovebook.backup", conformingTo: .package)
}

// MARK: - Documents

public struct GlovebookBackupDocument: FileDocument, Sendable {
    public static var readableContentTypes: [UTType] { [.glovebookBackup] }
    public let package: SerializedBackupPackage

    public init(package: SerializedBackupPackage) { self.package = package }

    public init(configuration: ReadConfiguration) throws {
        let (manifest, payload) = try BackupDirectoryStore.readFileWrapper(configuration.file)
        package = try BackupPackageCodec.encode(payload: payload, exportedAt: manifest.exportedAt)
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try BackupDirectoryStore.makeFileWrapper(for: package)
    }
}

public struct CSVExportDocument: FileDocument, Sendable {
    public static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    public let csvText: String

    public init(csvText: String) { self.csvText = csvText }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        csvText = text
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(csvText.utf8))
    }
}

public struct PDFExportDocument: FileDocument, Sendable {
    public static var readableContentTypes: [UTType] { [.pdf] }
    public let pdfData: Data

    public init(pdfData: Data) { self.pdfData = pdfData }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        pdfData = data
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: pdfData)
    }
}

// MARK: - Results

public struct BackupPreviewSummary: Sendable, Equatable {
    public let exportedAt: Date
    public let vehicleCount, fuelEntryCount, serviceEntryCount, maintenanceRuleCount, receiptCount: Int
    public let payload: BackupPayload
    public let manifest: BackupManifest

    public init(manifest: BackupManifest, payload: BackupPayload) {
        (self.manifest, self.payload, exportedAt) = (manifest, payload, manifest.exportedAt)
        (vehicleCount, fuelEntryCount) = (manifest.vehicleCount, manifest.fuelEntryCount)
        (serviceEntryCount, maintenanceRuleCount) = (manifest.serviceEntryCount, manifest.maintenanceRuleCount)
        receiptCount = manifest.receiptCount
    }
}

/// Everything on screen. Vehicles are sorted by name, entries from oldest to newest, and rules by title.
public struct StoreSnapshot: Sendable, Equatable {
    public let vehicles: [VehicleSnapshot]
    public let fuelEntries: [FuelEntrySnapshot]
    public let serviceEntries: [ServiceEntrySnapshot]
    public let maintenanceRules: [MaintenanceRuleSnapshot]
    public let orphanReceiptsPruned: Int
}

public struct ExportBackupResult: Sendable, Equatable {
    public let package: SerializedBackupPackage
    /// Photos that entries name but this device does not have. The package leaves them out.
    public let missingReceiptCount: Int
}

public struct CSVImportPersistenceResult: Sendable, Equatable {
    public let importedCount: Int
    /// Photos that the rows name but this device does not have yet. The entries keep the names.
    public let unresolvedReceiptCount: Int
}

public enum DataTransferError: Error, LocalizedError, Sendable, Equatable {
    case vehicleNotFound(UUID)
    case invalidRecord(BackupValidationError)
    /// A newer version of this record is already saved.
    case staleRecord(UUID)

    public var errorDescription: String? {
        switch self {
        case .vehicleNotFound: "This vehicle no longer exists."
        case .invalidRecord: "One of the values is out of range. Check the numbers and dates, then try again."
        case .staleRecord: "This record was changed somewhere else while you were editing it. Open it again, then make your change."
        }
    }
}
