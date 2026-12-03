import Foundation
import UserNotifications
import DueCore

/// Without a delegate, iOS silently drops a notification that arrives while its app is open. This one shows it as a banner with sound.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}

/// Local notifications: weekly or monthly nudges for ongoing notes, and a reminder for every dated item that has one.
/// Calendar's own alarms are not relied on: an alarm written to a Google calendar does not reliably reach the phone.
@MainActor
final class NudgeScheduler: NudgeScheduling {
    private let center = UNUserNotificationCenter.current()
    private static let prefix = "due."
    private static let limit = 60          // iOS keeps at most 64 pending notifications

    func sync(_ items: [Item], includeDated: Bool) {
        if CommandLine.arguments.contains("--no-notifications") { return }
        Task { await apply(items, includeDated: includeDated) }
    }

    private func apply(_ items: [Item], includeDated: Bool) async {
        let open = items.filter { !$0.done }
        let nudged = open.filter { $0.kind == .ongoing && ($0.nudge == .weekly || $0.nudge == .monthly) }
        // Due raises every alert itself (one notification, one place that can be checked in Settings). An event may also get Calendar's own alarm, so
        // an event with a reminder can alert twice; a missed reminder is worse than a doubled one.
        let dated = open.filter { $0.start != nil && !$0.remindersMin.isEmpty }
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard !nudged.isEmpty || !dated.isEmpty, await authorized() else { return }

        var count = 0
        let cal = Calendar.current
        for it in nudged where count < Self.limit {
            var c = DateComponents(); c.hour = 9; c.minute = 0
            if it.nudge == .weekly { c.weekday = cal.component(.weekday, from: it.createdAt) }
            else { c.day = min(28, cal.component(.day, from: it.createdAt)) }
            let content = UNMutableNotificationContent()
            content.title = "Still on your list"
            content.body = it.title
            content.sound = .default
            await add("nudge.\(it.id)", content, UNCalendarNotificationTrigger(dateMatching: c, repeats: true))
            count += 1
        }
        let now = Date()
        for it in dated.sorted(by: { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }) {
            guard let due = it.start else { continue }
            for m in it.remindersMin {
                let fire = due.addingTimeInterval(-Double(m) * 60)
                guard fire > now, count < Self.limit else { continue }
                let content = UNMutableNotificationContent()
                content.title = it.title
                content.body = (it.trueReminder == true && m == 0) ? "Reminder" : reminderLabel(m, kind: it.kind).capitalizedFirst
                content.sound = .default
                let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                await add("dated.\(it.id).\(m)", content, UNCalendarNotificationTrigger(dateMatching: c, repeats: false))
                count += 1
            }
        }
    }

    /// Schedules one one-shot and one weekly test notification, checks they are pending, then removes them.
    func selfTest() async -> String {
        var log: [String] = []
        let ok = await authorized()
        log.append("notifications authorized: \(ok)")
        guard ok else { return log.joined(separator: "\n") }
        let c = UNMutableNotificationContent(); c.title = "Due self-test"; c.body = "This should never be delivered."
        var weekly = DateComponents(); weekly.hour = 9; weekly.minute = 0; weekly.weekday = 2
        await add("selftest.once", c, UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false))
        await add("selftest.weekly", c, UNCalendarNotificationTrigger(dateMatching: weekly, repeats: true))
        let pending = await center.pendingNotificationRequests()
        let ids = Set(pending.map(\.identifier))
        log.append("pending after scheduling: once=\(ids.contains("due.selftest.once")) weekly=\(ids.contains("due.selftest.weekly"))")
        if let w = pending.first(where: { $0.identifier == "due.selftest.weekly" })?.trigger as? UNCalendarNotificationTrigger, let next = w.nextTriggerDate() {
            log.append("weekly next fires: \(next.formatted(.dateTime.weekday(.wide).month().day().hour().minute()))")
        }
        center.removePendingNotificationRequests(withIdentifiers: ["due.selftest.once", "due.selftest.weekly"])
        let after = Set(await center.pendingNotificationRequests().map(\.identifier))
        log.append("removed: \(!after.contains("due.selftest.once") && !after.contains("due.selftest.weekly"))")
        return log.joined(separator: "\n")
    }

    private func add(_ id: String, _ content: UNNotificationContent, _ trigger: UNNotificationTrigger) async {
        try? await center.add(UNNotificationRequest(identifier: Self.prefix + id, content: content, trigger: trigger))
    }

    /// What iOS or macOS will let Due's own notifications do, in a plain sentence.
    func permissionText() async -> String {
        let s = await center.notificationSettings()
        switch s.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return "Due's own notifications: allowed"
        case .notDetermined: return "Due's own notifications: not asked yet"
        default: return "Due's own notifications: blocked (turn them on in the system settings for Due)"
        }
    }

    /// Schedules one notification five seconds from now so the user can see that Due can reach them.
    func sendTest() async -> String {
        guard await authorized() else { return await permissionText() }
        let content = UNMutableNotificationContent()
        content.title = "Due test"; content.body = "If you can read this, Due's notifications work."; content.sound = .default
        await add("selftest.now", content, UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false))
        return "Sent. It arrives in 5 seconds (switch to another app or lock the screen to see it as a banner)."
    }

    private func authorized() async -> Bool {
        let s = await center.notificationSettings()
        switch s.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default: return false
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
