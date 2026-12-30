import Foundation
import GlovebookCore
import GlovebookServices

/// Everything that reads or writes a file: receipts, CSV, backups, and the binder.
extension AppViewModel {
    func receiptImage(_ filename: String) async throws -> PlatformImage {
        guard let store else { throw StoreNotOpenError() }
        return try await ReceiptThumbnail.decode(try await store.loadReceiptImageData(filename: filename))
    }

    // MARK: CSV

    func importCSV(
        from result: Result<URL, any Error>, into vehicle: VehicleSnapshot, preset: CSVImportPreset, priceMode: CSVPriceColumnMode
    ) async -> CSVImportSummary {
        var summary = CSVImportSummary()
        do {
            let url = try result.get()
            let existing = fuelEntries.filter { $0.vehicleID == vehicle.recordID }
            summary = try await withStore { store in
                let text = try await store.readCSVText(at: url)
                let plan = try await Task.detached {
                    try CSVImportPlan(text: text, preset: preset, priceMode: priceMode, existing: existing)
                }.value
                var summary = CSVImportSummary(duplicateCount: plan.duplicateCount, rowErrors: plan.rowErrors)
                guard !plan.rows.isEmpty else { return summary }
                let saved = try await store.importFuelRowsWithReport(plan.rows, intoVehicleID: vehicle.recordID)
                (summary.importedCount, summary.unresolvedReceiptCount) = (saved.importedCount, saved.unresolvedReceiptCount)
                self.apply(try await store.loadSnapshot())
                return summary
            }
        } catch CocoaError.userCancelled {
            return summary
        } catch {
            summary.failure = Display.error(error, vehicles: vehicles)
        }
        return summary
    }

    func exportCSV() async {
        guard let vehicle = activeVehicle else { return }
        await perform("CSV Not Created") {
            let text = try await $0.exportFuelCSV(vehicleID: vehicle.recordID)
            self.csvExport = ExportRequest(document: CSVExportDocument(csvText: text), filename: "Glovebook \(vehicle.name)")
        }
    }

    // MARK: Backup

    func exportBackup() async {
        await perform("Backup Not Created") {
            let report = try await $0.exportBackupWithReport()
            let day = self.now.formatted(.iso8601.year().month().day())
            let request = ExportRequest(document: GlovebookBackupDocument(package: report.package), filename: "Glovebook \(day)")
            // Tell the user before they save, so an incomplete backup never passes for a full one.
            if report.missingReceiptCount > 0 {
                self.incompleteBackup = IncompleteBackup(request: request, missingReceiptCount: report.missingReceiptCount)
            } else {
                self.backupExport = request
            }
        }
    }

    func finishExport(_ result: Result<URL, any Error>, message: LocalizedStringResource) {
        switch result {
        case .success: toast = String(localized: message)
        case .failure(CocoaError.userCancelled): break
        case .failure(let error): notice = AppNotice(title: "File Not Saved", message: Display.error(error, vehicles: vehicles))
        }
    }

    func previewBackup(_ result: Result<URL, any Error>) async {
        if case .failure(CocoaError.userCancelled) = result { return }
        await perform("Backup Could Not Be Opened") { store in
            self.activeSheet = .restore(try await store.inspectBackupPackage(at: try result.get()))
        }
    }

    func restore(_ preview: BackupPreviewSummary, strategy: BackupMergeStrategy) async -> Bool {
        let restored = await perform("Backup Not Restored") {
            self.apply(try await $0.restoreBackup(incoming: preview.payload, strategy: strategy))
        }
        if restored {
            toast = strategy == .replaceAll ? String(localized: "Log replaced from backup") : String(localized: "Backup merged")
        }
        return restored
    }

    // MARK: Resale binder

    /// Uses the Garage's clock and thresholds, so both show the same due status.
    func renderBinder(_ vehicleID: UUID, toggles: BinderToggles) async throws -> Data {
        guard let store else { throw StoreNotOpenError() }
        // Demo runs leave costs out, because App Store screenshots must not show any price.
        return try await store.renderResaleBinderPDF(
            vehicleID: vehicleID, options: toggles.options(currencyCode: currencyCode, includeCosts: !isDemo),
            generatedAt: now, thresholds: reminderThresholds
        )
    }
}

// MARK: - Changed copies of a record

extension VehicleSnapshot {
    func with(odometerReading: Double, on date: Date) -> VehicleSnapshot {
        VehicleSnapshot(
            recordID: recordID, name: name, year: year, make: make, model: model, isBEV: isBEV, unitPresetRaw: unitPresetRaw,
            specs: specs, odometerReading: odometerReading, odometerReadingDate: date, updatedAt: Date()
        )
    }

    func with(preset: UnitPreset) -> VehicleSnapshot {
        VehicleSnapshot(
            recordID: recordID, name: name, year: year, make: make, model: model, isBEV: preset.isBEV,
            unitPresetRaw: preset.rawValue, specs: specs, odometerReading: odometerReading,
            odometerReadingDate: odometerReadingDate, updatedAt: Date()
        )
    }
}

extension FuelEntrySnapshot {
    func readyToSave(rollbackApproved: Bool, receipt: ReceiptEdit) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: recordID, vehicleID: vehicleID, date: date, odometer: odometer, quantity: quantity,
            totalCost: totalCost, isFull: isFull, missedPrevious: missedPrevious, rollbackApproved: rollbackApproved,
            startSoCPercent: startSoCPercent, endSoCPercent: endSoCPercent, notes: notes,
            receiptFilename: receipt.remove ? nil : receiptFilename,
            receiptExplicitlyRemoved: receipt.isExplicitlyRemoved(before: receiptExplicitlyRemoved),
            createdAt: createdAt, updatedAt: Date()
        )
    }
}
