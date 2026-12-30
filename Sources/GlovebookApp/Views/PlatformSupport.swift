import GlovebookCore
import SwiftUI
#if canImport(UIKit)
import UIKit

typealias PlatformImage = UIImage
private typealias PlatformColor = UIColor
#elseif canImport(AppKit)
import AppKit

typealias PlatformImage = NSImage
private typealias PlatformColor = NSColor
#endif

// MARK: - Images & Pasteboard

func platformImage(cgImage: CGImage) -> PlatformImage {
    #if canImport(UIKit)
    UIImage(cgImage: cgImage)
    #else
    NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    #endif
}

func copyToPasteboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

// MARK: - Theme (Take C 4-Way Native Apple Token Bridge)

/// 4-way `(light, lightHigh, dark, darkHigh)` semantic palette bridging Nil Nag's Take C Dual-Firing Clay
/// mineral pigments onto pure native Apple system surfaces (`SF Pro` Dynamic Type and `SF Symbols`).
enum GarageTheme {
    /// Primary signature tint & `"OK"` / Verified status (Onyina Jade).
    static let jade = adaptive(light: 0x0d5e43, lightHigh: 0x064a33, dark: 0x53cfa0, darkHigh: 0x70f0be)
    /// `"Soon"` / Caution status (Kiln Gold).
    static let brass = adaptive(light: 0x754300, lightHigh: 0x593100, dark: 0xf0bc54, darkHigh: 0xffd275)
    /// `"Due"` status (Fired Terracotta).
    static let rust = adaptive(light: 0x8c3b08, lightHigh: 0x6b2800, dark: 0xf09a4f, darkHigh: 0xffb878)
    /// `"Overdue"` / Destructive status (Ember Crimson).
    static let crimson = adaptive(light: 0x9c1e19, lightHigh: 0x7a100c, dark: 0xff857d, darkHigh: 0xffb8b3)
    /// Supporting caption ink (>= 6.12:1 standard, >= 7.85:1 Increase Contrast).
    static let muted = adaptive(light: 0x544840, lightHigh: 0x3a302a, dark: 0xb5aaa0, darkHigh: 0xd8cfc7)
    /// Neutral secondary accent (Kiln Iron).
    static let iron = adaptive(light: 0x2c3e4c, lightHigh: 0x192630, dark: 0x8bb8d9, darkHigh: 0xb3d7f2)

    /// Filled CTA & SolidPill dark mineral backgrounds paired with `#FFFFFF` labels (>= 7.65:1 standard, >= 10.32:1 High Contrast).
    static let jadeButton = adaptiveFill(normal: 0x0d5e43, highContrast: 0x064a33)
    static let brassButton = adaptiveFill(normal: 0x754300, highContrast: 0x593100)
    static let rustButton = adaptiveFill(normal: 0x8c3b08, highContrast: 0x6b2800)
    static let crimsonButton = adaptiveFill(normal: 0x9c1e19, highContrast: 0x7a100c)
    static let ironButton = adaptiveFill(normal: 0x2c3e4c, highContrast: 0x192630)

    /// Semantic aliases preserving domain readability.
    static var pine: Color { jade }
    static var pineButton: Color { jadeButton }
    static var terracotta: Color { rust }
    static var terracottaButton: Color { rustButton }

    /// Swift Charts series (>= 3.28:1 graphical contrast, >= 2.45:1 grayscale luminance ratio, and CVD separation across all 4 modes).
    static let chartEnergy = adaptive(light: 0x06483e, lightHigh: 0x03332b, dark: 0x74ecc8, darkHigh: 0x96fae0)
    static let chartService = adaptive(light: 0xd66518, lightHigh: 0xb24b06, dark: 0xca6a28, darkHigh: 0xdf7a32)

    #if canImport(UIKit)
    static let screenBackground = Color(uiColor: .systemGroupedBackground)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let raisedBackground = Color(uiColor: .tertiarySystemGroupedBackground)
    static let disabledFill = Color(uiColor: .systemGray)
    static let separator = Color(uiColor: .separator)
    #else
    static let screenBackground = Color(nsColor: .windowBackgroundColor)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let raisedBackground = Color(nsColor: .underPageBackgroundColor)
    static let disabledFill = Color(nsColor: .systemGray)
    static let separator = Color(nsColor: .separatorColor)
    #endif

    static func accent(for status: ReminderStatus) -> Color {
        switch status {
        case .ok: jade
        case .soon: brass
        case .due: rust
        case .overdue: crimson
        }
    }

    static func fill(for status: ReminderStatus) -> Color {
        switch status {
        case .ok: jadeButton
        case .soon: brassButton
        case .due: rustButton
        case .overdue: crimsonButton
        }
    }

    private static func adaptive(
        light: UInt32, lightHigh: UInt32, dark: UInt32, darkHigh: UInt32
    ) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            let isHigh = traits.accessibilityContrast == .high
            let hex = traits.userInterfaceStyle == .dark
                ? (isHigh ? darkHigh : dark)
                : (isHigh ? lightHigh : light)
            return platformColor(hex)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ]) {
            case .accessibilityHighContrastDarkAqua: platformColor(darkHigh)
            case .darkAqua: platformColor(dark)
            case .accessibilityHighContrastAqua: platformColor(lightHigh)
            default: platformColor(light)
            }
        })
        #endif
    }

    private static func adaptiveFill(normal: UInt32, highContrast: UInt32) -> Color {
        adaptive(light: normal, lightHigh: highContrast, dark: normal, darkHigh: highContrast)
    }

    private static func platformColor(_ hex: UInt32) -> PlatformColor {
        PlatformColor(
            red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1
        )
    }
}

// MARK: - Modifiers that exist on one platform only

extension View {
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    func decimalKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }

    func wholeNumberKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// A long list opens on its own screen on iPhone and iPad, and as a menu on Mac.
    func longListPickerStyle() -> some View {
        #if os(iOS)
        pickerStyle(.navigationLink)
        #else
        pickerStyle(.menu)
        #endif
    }

    /// Mac sheets shrink to fit their content, so a scrolling form needs a minimum size.
    func sheetSizing() -> some View {
        #if os(macOS)
        frame(minWidth: 480, idealWidth: 540, minHeight: 520, idealHeight: 640)
        #else
        self
        #endif
    }

    /// Keeps wide iPadOS 17+ canvases comfortable to scan without over-stretching single-column cards or charts.
    func readableContentWidth(_ maxWidth: CGFloat = 960) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Persistent 1-Tap Global Quick-Log Toolbar

private struct QuickLogToolbarModifier: ViewModifier {
    @Environment(AppViewModel.self) private var model

    private var primaryLabel: String {
        guard let vehicle = model.activeVehicle else {
            return String(localized: "Add First Vehicle")
        }
        return vehicle.isBEV ? String(localized: "Log Charge") : String(localized: "Log Fill-Up")
    }

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let vehicle = model.activeVehicle {
                        model.activeSheet = .fuel(vehicle, nil)
                    } else {
                        model.activeSheet = .vehicle(nil)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(primaryLabel)
                .accessibilityHint(
                    model.activeVehicle.map { String(localized: "Opens quick entry for \($0.name)") }
                        ?? String(localized: "Adds your first vehicle")
                )
                .contextMenu {
                    if let vehicle = model.activeVehicle {
                        Button {
                            model.activeSheet = .fuel(vehicle, nil)
                        } label: {
                            Label(
                                vehicle.isBEV ? "Log Charge" : "Log Fill-Up",
                                systemImage: vehicle.isBEV ? "bolt.fill" : "fuelpump.fill"
                            )
                        }
                        Button {
                            model.activeSheet = .service(vehicle, nil)
                        } label: {
                            Label("Log Service", systemImage: "wrench.and.screwdriver.fill")
                        }
                        Button {
                            model.activeSheet = .odometer(vehicle)
                        } label: {
                            Label("Update Odometer", systemImage: "gauge.with.needle")
                        }
                    } else {
                        Button {
                            model.activeSheet = .vehicle(nil)
                        } label: {
                            Label("Add First Vehicle", systemImage: "car.fill")
                        }
                    }
                }
            }
        }
    }
}

extension View {
    /// Persistent top-trailing `44×44pt` `+` quick-log button shared across `Garage`, `Log`, and `Trends & Binder`.
    func quickLogToolbar() -> some View {
        modifier(QuickLogToolbarModifier())
    }
}

// MARK: - Shared components

/// White text on a dark mineral fill, at least 44 pt tall. Labels wrap instead of truncating.
struct FilledButtonStyle: ButtonStyle {
    var fill: Color = GarageTheme.jadeButton
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isEnabled ? fill : GarageTheme.disabledFill, in: .rect(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

struct SolidPill: View {
    let text: String
    var systemImage: String?
    var fill: Color = GarageTheme.ironButton

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(fill, in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

/// Lays items out in a row, or in a column when they do not fit or text is very large.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

extension View {
    func garageCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GarageTheme.cardBackground, in: .rect(cornerRadius: 16))
    }
}
