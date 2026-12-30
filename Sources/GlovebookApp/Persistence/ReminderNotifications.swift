import Foundation
import GlovebookCore
import UserNotifications

/// Local date reminders. Distance reminders appear in the app only, because Glovebook never tracks location.
public enum ReminderNotificationScheduler: Sendable {
    private static let prefix = "glovebook.reminder."
    /// iOS keeps at most 64 waiting notifications per app and silently drops the rest.
    private static let maximumPending = 60
    private static let deliveryHour = 9

    public static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every waiting reminder with one at 9 a.m. on each due date that is still ahead.
    public static func syncDateReminders(
        vehicles: [VehicleSnapshot], rules: [MaintenanceRuleSnapshot], evaluations: [ReminderEvaluation],
        enabled: Bool, calendar: Calendar = .current
    ) async {
        let center = UNUserNotificationCenter.current()
        let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: waiting)
        let status = await center.notificationSettings().authorizationStatus
        guard enabled, status != .denied, status != .notDetermined else { return }

        let names = Dictionary(vehicles.map { ($0.recordID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let rulesByID = Dictionary(rules.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
        let upcoming = evaluations.compactMap { evaluation -> (rule: MaintenanceRuleSnapshot, date: Date)? in
            guard let rule = rulesByID[evaluation.ruleID], let due = evaluation.nextDueDate,
                  let date = calendar.date(bySettingHour: deliveryHour, minute: 0, second: 0, of: due), date > Date()
            else { return nil }
            return (rule, date)
        }
        for (rule, date) in upcoming.sorted(by: { $0.date < $1.date }).prefix(maximumPending) {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Maintenance due")
            content.body = names[rule.vehicleID].map { "\($0): \(rule.title)" } ?? rule.title
            content.sound = .default
            var when = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            when.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            try? await center.add(UNNotificationRequest(
                identifier: prefix + rule.recordID.uuidString, content: content, trigger: trigger
            ))
        }
    }
}
