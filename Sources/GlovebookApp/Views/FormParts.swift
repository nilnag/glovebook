import SwiftUI

// MARK: - Form parts shared by every editor

struct ProblemRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(GarageTheme.crimson)
            .onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// A labeled decimal field with its unit. The label stacks above the field at large text sizes.
struct NumberRow: View {
    let title: LocalizedStringResource
    @Binding var text: String
    let unit: String

    init(_ title: LocalizedStringResource, text: Binding<String>, unit: String) {
        (self.title, self._text, self.unit) = (title, text, unit)
    }

    var body: some View {
        AdaptiveRow {
            Text(title).accessibilityHidden(true)
            HStack(spacing: 6) {
                TextField("0", text: $text)
                    .decimalKeyboard()
                    .multilineTextAlignment(.trailing)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .accessibilityLabel(Text(verbatim: "\(String(localized: title)), \(unit)"))
                Text(unit).foregroundStyle(GarageTheme.muted).accessibilityHidden(true)
            }
        }
    }
}

struct DeleteRow: View {
    let title: LocalizedStringKey
    @Binding var isConfirming: Bool
    var warning: LocalizedStringKey = "You cannot undo this."
    let action: () -> Void

    var body: some View {
        Button(title, role: .destructive) { isConfirming = true }
            .frame(minHeight: 44)
            .confirmationDialog(title, isPresented: $isConfirming, titleVisibility: .visible) {
                Button(title, role: .destructive, action: action)
            } message: { Text(warning) }
    }
}

private struct EditorToolbar: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    let isBusy: Bool
    let save: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .inlineNavigationTitle()
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(isBusy) }
            }
    }
}

extension View {
    func editorToolbar(_ title: LocalizedStringKey, isBusy: Bool, save: @escaping () -> Void) -> some View {
        modifier(EditorToolbar(title: title, isBusy: isBusy, save: save))
    }
}
