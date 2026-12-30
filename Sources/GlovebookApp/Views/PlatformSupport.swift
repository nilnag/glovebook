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

// MARK: - Images

func platformImage(cgImage: CGImage) -> PlatformImage {
    #if canImport(UIKit)
    UIImage(cgImage: cgImage)
    #else
    NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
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

// MARK: - Theme

/// Adaptive "Garage" palette. Text colors adapt to Dark Mode; `*Button` fills stay dark so white text
/// keeps at least 4.5:1 contrast in both modes.
enum GarageTheme {
    static let navy = adaptive(light: 0x1b3448, dark: 0x78a9cc)
    static let brass = adaptive(light: 0x8a5314, dark: 0xe3a857)
    static let pine = adaptive(light: 0x205a42, dark: 0x7ac4a1)
    static let rust = adaptive(light: 0x9a3412, dark: 0xf2a07b)
    static let crimson = adaptive(light: 0x991b1b, dark: 0xf49a9a)

    /// Small supporting text. The system secondary color falls below 4.5:1 on white.
    static let muted = adaptive(light: 0x565b63, dark: 0xaeb3bb)

    static let navyButton = fixed(0x1b3448)
    static let brassButton = fixed(0x7d4910)
    static let pineButton = fixed(0x1e533d)
    static let rustButton = fixed(0x9a3412)
    static let crimsonButton = fixed(0x991b1b)

    /// Chart marks. This pair passes the color-blind separation and 3:1 surface checks in both modes.
    static let chartEnergy = adaptive(light: 0x1f6aa5, dark: 0x4a8fc0)
    static let chartService = adaptive(light: 0xb06a1c, dark: 0xc98a34)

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
        case .ok: pine
        case .soon: brass
        case .due: rust
        case .overdue: crimson
        }
    }

    static func fill(for status: ReminderStatus) -> Color {
        switch status {
        case .ok: pineButton
        case .soon: brassButton
        case .due: rustButton
        case .overdue: crimsonButton
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? platformColor(dark) : platformColor(light) })
        #else
        Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? platformColor(dark) : platformColor(light)
        })
        #endif
    }

    private static func fixed(_ hex: UInt32) -> Color {
        #if canImport(UIKit)
        Color(uiColor: platformColor(hex))
        #else
        Color(nsColor: platformColor(hex))
        #endif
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
}

// MARK: - Shared components

/// White text on a dark fill, at least 44 pt tall. Labels wrap instead of truncating.
struct FilledButtonStyle: ButtonStyle {
    var fill: Color = GarageTheme.navyButton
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
    var fill: Color = GarageTheme.navyButton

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
