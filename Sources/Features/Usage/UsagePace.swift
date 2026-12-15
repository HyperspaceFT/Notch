import Foundation
import NotchKit

/// The cumulative share of a limit that an even pace would use by the end of
/// this local day or hour. A partial first or last period gets only its share.
/// Spending more cannot move the target until the next boundary.
struct UsagePace: Equatable, Sendable {
    enum Period: Sendable { case day, hour }

    let period: Period
    let target: Double
    let isOver: Bool
    let validUntil: Date

    init?(window: UsageWindow, now: Date, calendar: Calendar = .current) {
        guard let duration = window.duration, let reset = window.resetsAt,
              window.percent.isFinite, window.percent >= 0,
              reset > now, reset.timeIntervalSince(now) <= duration else { return nil }
        switch duration {
        case 7 * 24 * 3600: period = .day
        case 5 * 3600: period = .hour
        default: return nil
        }
        guard let end = calendar.dateInterval(of: period == .day ? .day : .hour, for: now)?.end,
              end > now else { return nil }
        validUntil = min(end, reset)
        let elapsed = duration - reset.timeIntervalSince(validUntil)
        target = 100 * elapsed / duration
        isOver = window.percent > target
    }

    /// Generate boundaries on demand so a paused timeline only needs its first entry.
    static func dates(
        for window: UsageWindow, from start: Date, calendar: Calendar = .current
    ) -> UnfoldFirstSequence<Date> {
        sequence(first: start) { date in
            UsagePace(window: window, now: date, calendar: calendar)?.validUntil
        }
    }
}

extension UsageFormat {
    static func paceLabel(_ pace: UsagePace, language: AppLanguage = Localization.shared.language) -> String {
        let value = pace.target.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))
        switch (language, pace.period) {
        case (.simplifiedChinese, .day): return "今日建议 ≤ \(value)%"
        case (.simplifiedChinese, .hour): return "本小时建议 ≤ \(value)%"
        case (.english, .day): return "Today ≤ \(value)%"
        case (.english, .hour): return "This hour ≤ \(value)%"
        }
    }

    static func paceHelp(_ pace: UsagePace, language: AppLanguage = Localization.shared.language) -> String {
        let label = paceLabel(pace, language: language)
        guard pace.isOver else { return label }
        return language == .english ? "\(label) · Over pace" : "\(label) · 已超出建议用量"
    }
}
