import Foundation

/// A cron line reported by an agent that ended its turn.
public enum WakeupSchedule {
    /// Whether it fires within the interval. Fields that are not plain numbers only widen the answer.
    public static func isDue(_ schedule: String, within interval: TimeInterval, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let fields = schedule.split(separator: " ").map { Int($0) }
        guard fields.count == 5 else { return false }
        var components = DateComponents()
        components.minute = fields[0]; components.hour = fields[1]; components.day = fields[2]; components.month = fields[3]
        if let weekday = fields[4] { components.weekday = weekday % 7 + 1 }
        guard fields.contains(where: { $0 != nil }) else { return true }
        guard let next = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) else { return false }
        return next.timeIntervalSince(now) <= interval
    }
}
