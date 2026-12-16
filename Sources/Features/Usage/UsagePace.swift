import Foundation
import NotchKit

/// Only two daily readings are needed: today's starting point and the one
/// used to work out yesterday's target. No per-refresh usage history.
struct WeeklyOpening: Codable, Equatable, Sendable {
    struct Reading: Codable, Equatable, Sendable {
        let start: Date
        let used: Double

        func target(by end: Date, deadline: Date, total: Double) -> Double {
            guard end < deadline, start < deadline else { return total }
            let fraction = max(0, end.timeIntervalSince(start)) / deadline.timeIntervalSince(start)
            return used + (total - used) * fraction
        }
    }

    let reset: Date
    let current: Reading
    let previous: Reading?

    func matches(_ date: Date) -> Bool {
        abs(reset.timeIntervalSince(date)) <= 60
    }
}

/// The cumulative share of a limit that an even pace would use by the end of
/// this local day or hour. A partial first or last period gets only its share.
/// A custom weekly goal uses its own deadline and stops at the goal once reached.
struct UsagePace: Equatable, Sendable {
    enum Period: Sendable { case day, hour }

    struct GoalProgress: Equatable, Sendable {
        enum State: Sendable { case onTrack, behind, dueSoon, overdue, reached }

        let percent: Int
        let gap: Double
        let timeLeft: TimeInterval
        let milestone: Date
        let deadline: Date
        let state: State
    }

    let period: Period
    let target: Double
    let isOver: Bool
    let validUntil: Date
    let goal: GoalProgress?

    var needsAttention: Bool {
        guard let goal else { return isOver }
        return goal.state != .reached && goal.state != .onTrack
    }

    init?(
        window: UsageWindow, now: Date, calendar: Calendar = .current,
        weeklyGoal: WeeklyUsageGoal? = nil
    ) {
        // An existing minute timeline may still hold the tick just before a
        // settings edit. Start at the saved instant instead of showing the old pace.
        var now = now
        if let plan = weeklyGoal, plan.isEnabled, let anchor = plan.anchor,
           window.duration == WeeklyUsageGoal.week, let reset = window.resetsAt,
           anchor.matches(reset), now < anchor.start, anchor.start.timeIntervalSince(now) < 60 {
            now = anchor.start
        }
        guard let duration = window.duration, let reset = window.resetsAt,
              window.percent.isFinite, window.percent >= 0,
              reset > now, reset.timeIntervalSince(now) <= duration else { return nil }
        switch duration {
        case 7 * 24 * 3600: period = .day
        case 5 * 3600: period = .hour
        default: return nil
        }
        guard let interval = calendar.dateInterval(of: period == .day ? .day : .hour, for: now),
              interval.end > now else { return nil }
        // A visible timeline can cross midnight before the next network read.
        // Until then the most recent report supplies the provisional opening.
        let opening = window.weeklyOpening.flatMap { $0.matches(reset) ? $0 : nil }
        let today = opening.flatMap { $0.current.start == interval.start ? $0.current : nil }
        let end = min(interval.end, reset)
        if period == .day, let plan = weeklyGoal, plan.isEnabled, plan.isValid,
           let anchor = plan.anchor, now >= anchor.start, now < anchor.reset,
           anchor.matches(reset) {
            // A provider may round a relative reset by a few seconds. Keep the
            // saved timestamps fixed and never apply them to another cycle.
            let deadline = anchor.deadline
            let reminder = deadline.addingTimeInterval(-86400)
            let total = Double(plan.percent)
            let milestone = min(interval.end, deadline)
            let setup = WeeklyOpening.Reading(start: anchor.start, used: anchor.used)
            let base = anchor.start >= interval.start ? setup
                : today ?? WeeklyOpening.Reading(start: interval.start, used: window.percent)
            let prior = today == nil ? opening?.current : opening?.previous
            let previous = prior.flatMap { $0.start > anchor.start && $0.start < interval.start ? $0 : nil } ?? setup
            let state: GoalProgress.State
            if window.percent >= total {
                state = .reached
            } else if now >= deadline {
                state = .overdue
            } else if now >= reminder {
                state = .dueSoon
            } else if window.percent < previous.target(by: interval.start, deadline: deadline, total: total) {
                // Give the user the whole local day to meet the next target.
                state = .behind
            } else {
                state = .onTrack
            }
            goal = GoalProgress(
                percent: plan.percent, gap: max(0, total - window.percent),
                timeLeft: deadline.timeIntervalSince(now), milestone: milestone, deadline: deadline, state: state
            )
            target = state == .reached ? total : base.target(by: milestone, deadline: deadline, total: total)
            switch state {
            case .reached, .overdue: validUntil = min(reset, anchor.reset)
            case .dueSoon: validUntil = min(milestone, reset)
            case .behind, .onTrack: validUntil = min(milestone, reminder, reset)
            }
        } else {
            goal = nil
            validUntil = end
            // Keep the same estimate when a relative reset drifts by seconds.
            // The real reset still controls when this report expires.
            let forecastReset = opening?.reset ?? reset
            let start = forecastReset.addingTimeInterval(-duration)
            if period == .day, start < interval.start {
                let base = today ?? WeeklyOpening.Reading(start: interval.start, used: window.percent)
                target = min(100, base.target(by: interval.end, deadline: forecastReset, total: 100))
            } else {
                // A session or the first partial day starts at zero on reset.
                let elapsed = duration - max(0, forecastReset.timeIntervalSince(interval.end))
                target = 100 * elapsed / duration
            }
        }
        isOver = window.percent > target
    }

    /// Generate boundaries on demand so a paused timeline only needs its first entry.
    static func dates(
        for window: UsageWindow, from start: Date, calendar: Calendar = .current,
        weeklyGoal: WeeklyUsageGoal? = nil
    ) -> UnfoldFirstSequence<Date> {
        sequence(first: start) { date in
            UsagePace(window: window, now: date, calendar: calendar, weeklyGoal: weeklyGoal)?.validUntil
        }
    }
}

extension UsageFormat {
    static func paceLabel(
        _ pace: UsagePace, language: AppLanguage = Localization.shared.language, calendar: Calendar = .current
    ) -> String {
        let value = pace.target.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))
        if let goal = pace.goal {
            if goal.state == .reached {
                return language == .english ? "\(goal.percent)% reached" : "已达标 \(goal.percent)%"
            }
            if goal.state == .overdue {
                return language == .english ? "\(goal.percent)% overdue" : "目标 \(goal.percent)% 已到期"
            }
            let time = goalDate(goal.milestone, calendar: calendar)
            return language == .english ? "\(value)% by \(time)" : "\(time) 前用到 \(value)%"
        }
        switch (language, pace.period) {
        case (.simplifiedChinese, .day): return "今日建议 ≤ \(value)%"
        case (.simplifiedChinese, .hour): return "本小时建议 ≤ \(value)%"
        case (.english, .day): return "Today ≤ \(value)%"
        case (.english, .hour): return "This hour ≤ \(value)%"
        }
    }

    private static func goalDate(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        let time = WeeklyUsageGoal.localTime(date, calendar: calendar)
        return "\(parts.month ?? 0)/\(parts.day ?? 0) \(time)"
    }

    static func paceHelp(
        _ pace: UsagePace, language: AppLanguage = Localization.shared.language, calendar: Calendar = .current
    ) -> String {
        let label = paceLabel(pace, language: language, calendar: calendar)
        if let goal = pace.goal {
            guard let detail = goalDetail(goal, language: language) else { return label }
            let deadline = goalDate(goal.deadline, calendar: calendar)
            let due = language == .english ? "Deadline \(deadline)" : "截止 \(deadline)"
            return "\(label) · \(detail) · \(due)"
        }
        guard pace.isOver else { return label }
        return language == .english ? "\(label) · Over pace" : "\(label) · 已超出建议用量"
    }

    static func goalDetail(_ goal: UsagePace.GoalProgress, language: AppLanguage = Localization.shared.language) -> String? {
        guard goal.state != .reached else { return nil }
        let english = language == .english
        let gap = goal.gap < 0.1 ? "<0.1" : goal.gap.formatted(.number.precision(.fractionLength(0...1)))
        guard goal.timeLeft > 0 else { return english ? "\(gap)% short" : "还差 \(gap)%" }
        let minutes = Int(ceil(goal.timeLeft / 60))
        let time: String
        if minutes >= 1440 {
            time = english ? "\(minutes / 1440)d \(minutes / 60 % 24)h" : "\(minutes / 1440) 天 \(minutes / 60 % 24) 小时"
        } else if minutes >= 60 {
            time = english ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes / 60) 小时 \(minutes % 60) 分"
        } else {
            time = english ? "\(minutes)m" : "\(minutes) 分钟"
        }
        let prefix = goal.state == .behind ? (english ? "Behind · " : "进度落后 · ") : ""
        return english
            ? "\(prefix)\(goal.percent)% goal · \(gap)% to go · \(time) left"
            : "\(prefix)距 \(goal.percent)% 还差 \(gap)% · 剩 \(time)"
    }
}
