import PhotosUI
import SwiftUI

/// Adds, replaces, or removes the receipt photo of an entry. Nothing is stored until the form is saved.
struct ReceiptSection: View {
    @Environment(AppViewModel.self) private var model
    let filename: String?
    @Binding var edit: ReceiptEdit
    /// The form turns Save off while this is true, so an entry is never saved without the photo just picked.
    @Binding var isLoadingPhoto: Bool
    @State private var selection: PhotosPickerItem?
    @State private var preview: PlatformImage?
    @State private var problem: String?
    /// Goes up with every pick and removal. A slow load that no longer matches is dropped.
    @State private var loadGeneration = 0

    private var hasReceipt: Bool { edit.newData != nil || (filename != nil && !edit.remove) }

    var body: some View {
        // Read here because the picker label builds outside the main actor.
        let replaces = hasReceipt
        Section {
            if let preview {
                Image(platformImage: preview).resizable().scaledToFit().frame(maxHeight: 220)
                    .frame(maxWidth: .infinity).accessibilityLabel("Receipt photo")
            }
            if isLoadingPhoto { ProgressView("Loading photo…") }
            if let problem { ProblemRow(text: problem) }
            PhotosPicker(selection: $selection, matching: .images) {
                Label(replaces ? "Replace Receipt Photo" : "Add Receipt Photo", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            if hasReceipt || isLoadingPhoto {
                Button("Remove Receipt", systemImage: "trash", role: .destructive, action: remove).frame(minHeight: 44)
            }
        } header: {
            Text("Receipt")
                .foregroundStyle(GarageTheme.muted)
        } footer: {
            Text("GPS & camera EXIF stripped automatically")
                .foregroundStyle(GarageTheme.muted)
        }
        .task { await loadSaved() }
        .onChange(of: selection) { _, item in if let item { load(item) } }
    }

    private func remove() {
        loadGeneration += 1
        isLoadingPhoto = false
        edit = ReceiptEdit(newData: nil, remove: filename != nil)
        (selection, preview, problem) = (nil, nil, nil)
    }

    private func loadSaved() async {
        guard let filename, preview == nil, edit.newData == nil, !edit.remove else { return }
        let generation = loadGeneration
        do {
            let image = try await model.receiptImage(filename)
            if generation == loadGeneration { preview = image }
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            problem = String(localized: "The saved receipt photo could not be opened.")
        }
    }

    /// A failure changes nothing: the last photo and its preview stay as they were.
    private func load(_ item: PhotosPickerItem) {
        loadGeneration += 1
        let generation = loadGeneration
        (isLoadingPhoto, problem) = (true, nil)
        Task {
            var loaded: (data: Data, image: PlatformImage)?
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = try? await ReceiptThumbnail.decode(data) {
                loaded = (data, image)
            }
            guard generation == loadGeneration else { return }
            // Clearing the choice lets the user pick the same photo again.
            (isLoadingPhoto, selection) = (false, nil)
            if let loaded {
                (edit, preview) = (ReceiptEdit(newData: loaded.data), loaded.image)
            } else {
                // The saved photo may not have finished opening before this pick began.
                await loadSaved()
                guard generation == loadGeneration else { return }
                problem = String(localized: "That photo could not be opened. Your entry has not changed. Try another photo.")
            }
        }
    }
}
