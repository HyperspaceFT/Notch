import Foundation
import NotchKit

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
        let end = min(interval.end, reset)
        if period == .day, let plan = weeklyGoal, plan.isEnabled, plan.isValid,
           let anchor = plan.anchor, now >= anchor.start, now < anchor.reset,
           anchor.matches(reset) {
            // A provider may round a relative reset by a few seconds. Keep the
            // saved timestamps fixed and never apply them to another cycle.
            let deadline = anchor.deadline
            let span = deadline.timeIntervalSince(anchor.start)
            let reminder = deadline.addingTimeInterval(-86400)
            let total = Double(plan.percent)
            // Each milestone is one day from setup, capped at the chosen hour.
            // Starting at 40% with 48h to reach 100% gives 70% for the first 24h.
            let daysElapsed = floor(now.timeIntervalSince(anchor.start) / 86400)
            let previous = anchor.start.addingTimeInterval(daysElapsed * 86400)
            let milestone = min(previous.addingTimeInterval(86400), deadline)
            func expected(by date: Date) -> Double {
                let fraction = min(max(date.timeIntervalSince(anchor.start) / span, 0), 1)
                return anchor.used + (total - anchor.used) * fraction
            }
            let state: GoalProgress.State
            if window.percent >= total {
                state = .reached
            } else if now >= deadline {
                state = .overdue
            } else if now >= reminder {
                state = .dueSoon
            } else if window.percent < expected(by: previous) {
                // Give the user the whole interval to meet the next target.
                state = .behind
            } else {
                state = .onTrack
            }
            goal = GoalProgress(
                percent: plan.percent, gap: max(0, total - window.percent),
                timeLeft: deadline.timeIntervalSince(now), milestone: milestone, deadline: deadline, state: state
            )
            target = state == .reached ? total : expected(by: milestone)
            switch state {
            case .reached, .overdue: validUntil = min(reset, anchor.reset)
            case .dueSoon: validUntil = min(milestone, reset)
            case .behind, .onTrack: validUntil = min(milestone, reminder, reset)
            }
        } else {
            goal = nil
            validUntil = end
            let elapsed = duration - reset.timeIntervalSince(end)
            target = 100 * elapsed / duration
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
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%d/%d %02d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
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
