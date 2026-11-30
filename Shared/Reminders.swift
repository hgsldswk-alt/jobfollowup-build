import Foundation
import UserNotifications

actor Reminders {
    static let shared = Reminders()
    static let prefix = "jobs.due."
    private var running = false
    private var dirty = false

    func reconcile() async {
        guard !Launch.testing else { return }
        dirty = true
        guard !running else { return }
        running = true
        defer { running = false }
        while dirty {
            dirty = false
            await reconcileOnce()
        }
    }

    private func reconcileOnce() async {
        let center = UNUserNotificationCenter.current()
        let permission = await center.notificationSettings()
        guard let state = try? JobStore.shared.read() else { return }
        let existing = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(Self.prefix) }
        let allowed = state.settings.reminders && [.authorized, .provisional, .ephemeral].contains(permission.authorizationStatus)
        let schedule = allowed ? Self.schedule(state, from: Date()) : []
        func identifier(_ item: (date: Date, count: Int)) -> String {
            Self.prefix + String(Int(item.date.timeIntervalSince1970))
        }
        let desired = Set(schedule.map { identifier($0) })
        center.removePendingNotificationRequests(withIdentifiers: existing.map(\.identifier).filter { !desired.contains($0) })
        let indexed = Dictionary(uniqueKeysWithValues: existing.map { ($0.identifier, $0) })
        for item in schedule {
            let id = identifier(item)
            let content = UNMutableNotificationContent()
            content.title = L.t("notification.title")
            content.body = L.f("notification.body", item.count)
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            if let previous = indexed[id], let trigger = previous.trigger as? UNCalendarNotificationTrigger,
               trigger.dateComponents == components, previous.content.body == content.body,
               previous.content.title == content.title { continue }
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func schedule(_ state: JobState, from now: Date, calendar: Calendar = .current) -> [(date: Date, count: Int)] {
        let dates = state.jobs.compactMap { $0.follow.due(for: $0, calendar: calendar) }.sorted()
        guard let first = dates.first else { return [] }
        let counts = dates.reduce(into: [Day: Int]()) { $0[$1, default: 0] += 1 }
        let today = Day(now, calendar: calendar)
        let start = max(today, first.adding(-1, calendar: calendar))
        let end = start.adding(60, calendar: calendar)
        var results: [(date: Date, count: Int)] = []
        var day = start
        var overdue = dates.prefix(while: { $0 < day }).count
        while day <= end && results.count < 59 {
            let next = day.adding(1, calendar: calendar)
            let dueToday = counts[day, default: 0]
            if let noon = day.date(in: calendar),
               let advanced = calendar.date(bySettingHour: state.settings.reminderHour, minute: state.settings.reminderMinute, second: 0, of: noon),
               let basic = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: noon) {
                let premium = state.entitlement.hasPro(at: advanced)
                let fire = premium ? advanced : basic
                let early = premium && state.settings.earlyReminder == true
                let repeatOverdue = premium && state.settings.repeatReminders != false
                let count = dueToday + (repeatOverdue ? overdue : 0) + (early ? counts[next, default: 0] : 0)
                if count > 0, fire > now { results.append((fire, count)) }
            }
            guard next > day else { break }
            overdue += dueToday
            day = next
        }
        if let preview = state.settings.previewReminderAt, preview > now, !state.entitlement.hasPro(at: now) {
            let nextDay = Day(preview, calendar: calendar).adding(1, calendar: calendar)
            let count = counts[nextDay, default: 0]
            if count > 0 {
                if let index = results.firstIndex(where: { $0.date == preview }) {
                    results[index].count += count
                } else { results.append((preview, count)) }
            }
        }
        return results.sorted { $0.date < $1.date }
    }
}
