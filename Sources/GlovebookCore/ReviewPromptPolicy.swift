import Foundation

/// Everything the review-prompt decision depends on, gathered by the app shell.
public struct ReviewPromptContext: Sendable, Equatable {
    public let loggedEntryCount: Int
    public let exportedBinderCount: Int
    public let isDebugBuild: Bool
    public let isTestFlightOrProvisioned: Bool
    public let hasPromptedBefore: Bool
    public let justCompletedWithoutError: Bool

    public init(
        loggedEntryCount: Int,
        exportedBinderCount: Int,
        isDebugBuild: Bool,
        isTestFlightOrProvisioned: Bool,
        hasPromptedBefore: Bool,
        justCompletedWithoutError: Bool
    ) {
        self.loggedEntryCount = loggedEntryCount
        self.exportedBinderCount = exportedBinderCount
        self.isDebugBuild = isDebugBuild
        self.isTestFlightOrProvisioned = isTestFlightOrProvisioned
        self.hasPromptedBefore = hasPromptedBefore
        self.justCompletedWithoutError = justCompletedWithoutError
    }
}

public enum ReviewPromptDecision: String, Sendable, Equatable {
    case requestReview
    case suppressDebug
    case suppressTestFlight
    case suppressAlreadyPrompted
    case suppressAfterErrorOrCancel
    case suppressThresholdNotMet
}

/// Zero-nag ratings rule (`P-07`): ask at most once per production install, only after a real win.
///
/// This policy is pure. The caller must persist the "has prompted" flag, and only when the decision
/// is `.requestReview`, so DEBUG and TestFlight builds never use up the single prompt.
public enum ReviewPromptPolicy: Sendable {
    public static let minimumEntries = 5
    public static let minimumExportedBinders = 1

    /// When several suppression reasons apply, the first one in this order is reported.
    public static func evaluate(_ context: ReviewPromptContext) -> ReviewPromptDecision {
        if context.isDebugBuild { return .suppressDebug }
        if context.isTestFlightOrProvisioned { return .suppressTestFlight }
        if context.hasPromptedBefore { return .suppressAlreadyPrompted }
        if !context.justCompletedWithoutError { return .suppressAfterErrorOrCancel }

        let hasWin = context.loggedEntryCount >= minimumEntries
            || context.exportedBinderCount >= minimumExportedBinders
        return hasWin ? .requestReview : .suppressThresholdNotMet
    }
}
