import Foundation
import GlovebookCore

/// Compares a fill-up or charge with the entries on both sides of it, before it is saved.
///
/// The calculators restart where a reading goes down, and only if that lower record is approved. A backdated entry
/// can make the *next* record the lower one, so each side is checked and the approval goes to the right record.
struct FuelChainCheck: Equatable {
    var messages: [String] = []
    var approveCurrentRollback = false
    var followingEntryToApprove: FuelEntrySnapshot?
    /// A value that cannot be saved at all.
    var hardError: String?

    /// - Parameters:
    ///   - others: This vehicle's other entries, without the saved copy of `entry`.
    ///   - latestReading: The newest reading of any kind up to the entry's date. A service visit can reveal a typo.
    init(entry: FuelEntrySnapshot, others: [FuelEntrySnapshot], latestReading: Double?, unit: DistanceUnit) {
        let chain = (others + [entry]).sorted(by: Self.isBefore)
        let index = chain.firstIndex { $0.recordID == entry.recordID } ?? 0
        let before = index > 0 ? chain[index - 1] : nil
        let after = index + 1 < chain.count ? chain[index + 1] : nil

        switch Self.compare(entry, with: before?.odometer, unit) {
        case .hardError(let text):
            hardError = Display.localized(text)
            return
        case .softWarning(let warnings):
            for warning in warnings {
                switch warning {
                case .odometerDecreased(let previous, let current):
                    approveCurrentRollback = true
                    messages.append(String(localized: """
                        \(Display.distance(current, unit)) is lower than the last reading, \(Display.distance(previous, unit)). \
                        If the odometer was replaced or reset, save to restart the efficiency calculation here.
                        """))
                case .largeOdometerJump(let delta, _): messages.append(Self.jumpMessage(delta, unit))
                }
            }
        case .valid: break
        }

        if let latestReading, latestReading != before?.odometer,
           case .softWarning(let warnings) = Self.compare(entry, with: latestReading, unit) {
            for warning in warnings {
                switch warning {
                case .odometerDecreased(let previous, _) where !approveCurrentRollback:
                    messages.append(String(localized: """
                        This is lower than your latest service or odometer reading, \(Display.distance(previous, unit)). \
                        Check for a typing mistake.
                        """))
                case .largeOdometerJump(let delta, _) where messages.isEmpty: messages.append(Self.jumpMessage(delta, unit))
                default: break
                }
            }
        }

        guard let after else { return }
        let gap = after.odometer - entry.odometer
        let day = after.date.formatted(date: .abbreviated, time: .omitted)
        let reading = Display.distance(after.odometer, unit)
        if gap < 0 && !after.rollbackApproved {
            followingEntryToApprove = after
            messages.append(String(localized: """
                Your next entry (\(day)) has a lower reading: \(reading). Saving restarts the efficiency calculation there.
                """))
        } else if gap > unit.largeJumpThreshold {
            messages.append(String(localized: """
                Your next entry (\(day)) is \(Display.distance(gap, unit)) higher. Check for a typing mistake.
                """))
        }
    }

    /// The same order the calculators use: date, odometer, creation time, then ID.
    static func isBefore(_ left: FuelEntrySnapshot, _ right: FuelEntrySnapshot) -> Bool {
        (left.date, left.odometer, left.createdAt, left.recordID.uuidString)
            < (right.date, right.odometer, right.createdAt, right.recordID.uuidString)
    }

    private static func compare(
        _ entry: FuelEntrySnapshot, with previous: Double?, _ unit: DistanceUnit
    ) -> EntryValidationResult {
        FuelCalculator.validateEntry(
            odometer: entry.odometer, quantity: entry.quantity, totalCost: entry.totalCost,
            previousOdometer: previous, distanceUnit: unit
        )
    }

    private static func jumpMessage(_ delta: Double, _ unit: DistanceUnit) -> String {
        String(localized: "This is \(Display.distance(delta, unit)) more than the last reading. Check for a typing mistake.")
    }
}
