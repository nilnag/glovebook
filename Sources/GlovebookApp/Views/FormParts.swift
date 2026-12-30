import GlovebookCore
import SwiftUI

// MARK: - Form parts shared by every editor

/// Prominent active-vehicle context banner at the top of entry, odometer, reminder, and import sheets
/// so multi-vehicle owners never log or import to the wrong car.
struct VehicleContextHeader: View {
    let vehicle: VehicleSnapshot

    var body: some View {
        Section {
            AdaptiveRow {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vehicle.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(vehicle.preset.displayName)
                            .font(.caption)
                            .foregroundStyle(GarageTheme.muted)
                    }
                } icon: {
                    Image(systemName: vehicle.isBEV ? "bolt.car.fill" : "car.fill")
                        .foregroundStyle(GarageTheme.jade)
                }
                Spacer(minLength: 0)
                SolidPill(text: vehicle.preset.efficiencyUnitSymbol, fill: GarageTheme.ironButton)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

struct ProblemRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(GarageTheme.crimson)
            .onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// Level 3 technical diagnostic disclosure with a copy action and zero personal vehicle data.
struct DiagnosticCodeRow: View {
    let code: String
    @State private var copied = false

    var body: some View {
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 2) {
                Text("Technical diagnostic code")
                    .font(.caption)
                    .foregroundStyle(GarageTheme.muted)
                Text(code)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy Code") {
                copyToPasteboard(code)
                copied = true
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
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
    let hasUnsavedChanges: Bool
    let save: () -> Void

    @State private var isConfirmingDiscard = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .inlineNavigationTitle()
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(hasUnsavedChanges || isBusy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedChanges {
                            isConfirmingDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(isBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(isBusy)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
            .confirmationDialog(
                "Discard unsaved changes?",
                isPresented: $isConfirmingDiscard,
                titleVisibility: .visible
            ) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your changes have not been saved.")
            }
    }
}

extension View {
    func editorToolbar(
        _ title: LocalizedStringKey,
        isBusy: Bool,
        hasUnsavedChanges: Bool = false,
        save: @escaping () -> Void
    ) -> some View {
        modifier(EditorToolbar(
            title: title,
            isBusy: isBusy,
            hasUnsavedChanges: hasUnsavedChanges,
            save: save
        ))
    }
}
