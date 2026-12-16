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
        if period == .day, let plan = weeklyGoal, plan.isEnabled, plan.isValid {
            // The deadline follows the provider's reset, even when the user
            // enables the goal midweek. Only the daily marks use local midnight.
            let start = reset.addingTimeInterval(-duration)
            let span = Double(plan.days) * 86400
            let deadline = start.addingTimeInterval(span)
            let reminder = deadline.addingTimeInterval(-86400)
            let total = Double(plan.percent)
            func expected(by date: Date) -> Double {
                total * min(max(date.timeIntervalSince(start), 0), span) / span
            }
            let state: GoalProgress.State
            if window.percent >= total {
                state = .reached
            } else if now >= deadline {
                state = .overdue
            } else if now >= reminder {
                state = .dueSoon
            } else if window.percent < expected(by: interval.start) {
                // Give the user the whole of today to meet today's target.
                state = .behind
            } else {
                state = .onTrack
            }
            goal = GoalProgress(
                percent: plan.percent, gap: max(0, total - window.percent),
                timeLeft: deadline.timeIntervalSince(now), state: state
            )
            target = state == .reached ? total : expected(by: end)
            switch state {
            case .reached, .overdue: validUntil = reset
            case .dueSoon: validUntil = min(end, deadline)
            case .behind, .onTrack: validUntil = min(end, reminder)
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
    static func paceLabel(_ pace: UsagePace, language: AppLanguage = Localization.shared.language) -> String {
        let value = pace.target.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))
        if let goal = pace.goal {
            if goal.state == .reached {
                return language == .english ? "\(goal.percent)% reached" : "已达标 \(goal.percent)%"
            }
            if goal.state == .overdue {
                return language == .english ? "\(goal.percent)% overdue" : "目标 \(goal.percent)% 已到期"
            }
            return language == .english ? "Aim for \(value)% today" : "今日目标 \(value)%"
        }
        switch (language, pace.period) {
        case (.simplifiedChinese, .day): return "今日建议 ≤ \(value)%"
        case (.simplifiedChinese, .hour): return "本小时建议 ≤ \(value)%"
        case (.english, .day): return "Today ≤ \(value)%"
        case (.english, .hour): return "This hour ≤ \(value)%"
        }
    }

    static func paceHelp(_ pace: UsagePace, language: AppLanguage = Localization.shared.language) -> String {
        let label = paceLabel(pace, language: language)
        if let goal = pace.goal {
            guard let detail = goalDetail(goal, language: language) else { return label }
            return "\(label) · \(detail)"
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
