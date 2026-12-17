import Foundation
import Observation

/// A one-time plan for the current weekly window. Refreshes must not move
/// either endpoint or replace the usage that was already spent at setup.
package struct WeeklyUsageGoal: Codable, Equatable, Sendable {
    package static let percentRange = 1...100
    static let week: TimeInterval = 7 * 86400

    struct Anchor: Codable, Equatable, Sendable {
        let start: Date
        let used: Double
        let deadline: Date
        let reset: Date

        func matches(_ reportedReset: Date) -> Bool {
            abs(reportedReset.timeIntervalSince(reset)) <= 60
        }
    }

    package var isEnabled = false
    package var percent = 100
    /// Older builds saved only a count of days. Convert it once, when a real
    /// weekly report can supply the missing starting percentage.
    private(set) var days: Int?
    private(set) var anchor: Anchor?
    package var deadline: Date? { anchor?.deadline }

    var isValid: Bool {
        guard Self.percentRange.contains(percent) else { return false }
        if let days { return (1...7).contains(days) && anchor == nil }
        guard let anchor else { return !isEnabled }
        return anchor.used.isFinite && anchor.used >= 0 && anchor.start < anchor.deadline
            && anchor.deadline <= anchor.reset && anchor.reset.timeIntervalSince(anchor.start) <= Self.week
    }

    static func accepts(_ window: UsageWindow, at now: Date) -> Bool {
        guard window.duration == week, let reset = window.resetsAt else { return false }
        return window.percent.isFinite && window.percent >= 0 && reset > now && reset.timeIntervalSince(now) <= week
    }

    /// Use the same local clock in the picker and the usage hints. During a
    /// fall-back, distinguish the two instants that share a wall-clock time.
    package static func localTime(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let label = String(format: "%02d:%02d", hour, minute)
        guard let day = calendar.dateInterval(of: .day, for: date), day.duration > 86400,
              let first = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date,
                                        matchingPolicy: .strict, repeatedTimePolicy: .first),
              let last = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date,
                                       matchingPolicy: .strict, repeatedTimePolicy: .last),
              first != last else { return label }
        let offset = calendar.timeZone.secondsFromGMT(for: date) / 60
        let sign = offset < 0 ? "−" : "+"
        let minutes = abs(offset) % 60
        let suffix = minutes == 0 ? "" : String(format: ":%02d", minutes)
        return "\(label) UTC\(sign)\(abs(offset) / 60)\(suffix)"
    }

    /// Enumerate actual local hour boundaries, including both occurrences of
    /// an hour when the clocks go back. Never offer time after the real reset.
    package static func hours(for window: UsageWindow, now: Date, calendar: Calendar = .current) -> [Date] {
        guard accepts(window, at: now), let reset = window.resetsAt else { return [] }
        var result: [Date] = []
        var cursor = now
        while let next = calendar.dateInterval(of: .hour, for: cursor)?.end, next > cursor, next <= reset {
            result.append(next)
            cursor = next
        }
        return result
    }

    package mutating func schedule(
        with window: UsageWindow, now: Date, deadline: Date? = nil, calendar: Calendar = .current
    ) {
        guard let reset = window.resetsAt, Self.accepts(window, at: now) else { return }
        if isEnabled, let anchor, anchor.matches(reset), anchor.deadline == deadline { return }
        let chosen: Date
        if let deadline {
            guard deadline > now, deadline <= reset,
                  calendar.dateInterval(of: .hour, for: deadline)?.start == deadline else { return }
            chosen = deadline
        } else {
            let hours = Self.hours(for: window, now: now, calendar: calendar)
            let preferred = now.addingTimeInterval(Double(days ?? 2) * 86400)
            guard let next = hours.first(where: { $0 >= preferred }) ?? hours.last else { return }
            chosen = next
        }
        isEnabled = true
        days = nil
        anchor = Anchor(start: now, used: window.percent, deadline: chosen, reset: reset)
    }
}

/// Which providers the Usage tab and Home module show, as the settings window edits it.
@MainActor
@Observable
public final class UsageSettings {
    public static let shared = UsageSettings(defaults: .standard)

    static let providersKey = "NotchUsageProviders"
    private var goals: [UsageProvider: WeeklyUsageGoal] = [:]

    private static func goalKey(_ provider: UsageProvider) -> String {
        "NotchUsageWeeklyGoal.\(provider.rawValue)"
    }

    private static func openingKey(_ provider: UsageProvider) -> String {
        "NotchUsageWeeklyOpening.\(provider.rawValue)"
    }

    /// Only the numbers needed to draw the bars, never a provider's response,
    /// account information, or the state controlling the next refresh.
    private struct CachedBars: Codable {
        struct Bar: Codable {
            let duration: TimeInterval?
            let percent: Double
            let resetsAt: Date?
        }

        let savedAt: Date
        let bars: [Bar]
    }

    private static func barsKey(_ provider: UsageProvider) -> String {
        "NotchUsageLastBars.\(provider.rawValue)"
    }

    func saveBars(_ report: UsageReport, for provider: UsageProvider, now: Date) {
        let bars = report.windows.map {
            CachedBars.Bar(duration: $0.duration, percent: $0.percent, resetsAt: $0.resetsAt)
        }
        guard !bars.isEmpty, let data = try? JSONEncoder().encode(CachedBars(savedAt: now, bars: bars)) else { return }
        defaults.set(data, forKey: Self.barsKey(provider))
    }

    func cachedBars(for provider: UsageProvider, now: Date) -> UsageReport? {
        guard let data = defaults.data(forKey: Self.barsKey(provider)),
              let cached = try? JSONDecoder().decode(CachedBars.self, from: data),
              cached.savedAt <= now else { return nil }
        let windows = cached.bars.compactMap { bar -> UsageWindow? in
            // A short session can expire while the weekly limit is still useful.
            let expiry = bar.resetsAt ?? cached.savedAt.addingTimeInterval(bar.duration ?? 86400)
            guard expiry > now, bar.percent >= 0, bar.percent < Double(Int.max) else { return nil }
            var window = UsageWindow(duration: bar.duration, percent: bar.percent, resetsAt: bar.resetsAt)
            if bar.duration == WeeklyUsageGoal.week, let reset = bar.resetsAt {
                window.weeklyOpening = savedOpening(for: provider, reset: reset)
            }
            return window
        }
        return windows.isEmpty ? nil : UsageReport(plan: "", windows: windows)
    }

    func clearBars(for provider: UsageProvider) {
        defaults.removeObject(forKey: Self.barsKey(provider))
    }

    /// In `UsageProvider.allCases` order; none until the user picks some.
    /// Saved as the providers' raw values; unknown saved values are ignored.
    public private(set) var shownProviders: [UsageProvider] {
        didSet { defaults.set(shownProviders.map(\.rawValue), forKey: Self.providersKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let saved = Set((defaults.array(forKey: Self.providersKey) ?? []).compactMap { $0 as? String })
        shownProviders = UsageProvider.allCases.filter { saved.contains($0.rawValue) }
        for provider in UsageProvider.allCases {
            if let data = defaults.data(forKey: Self.goalKey(provider)),
               let goal = try? JSONDecoder().decode(WeeklyUsageGoal.self, from: data), goal.isValid {
                goals[provider] = goal
            }
        }
    }

    package subscript(weeklyGoal provider: UsageProvider) -> WeeklyUsageGoal {
        get { goals[provider] ?? WeeklyUsageGoal() }
        set {
            guard newValue.isValid, newValue != goals[provider],
                  let data = try? JSONEncoder().encode(newValue) else { return }
            goals[provider] = newValue
            defaults.set(data, forKey: Self.goalKey(provider))
        }
    }

    private func savedOpening(for provider: UsageProvider, reset: Date) -> WeeklyOpening? {
        defaults.data(forKey: Self.openingKey(provider))
            .flatMap { try? JSONDecoder().decode(WeeklyOpening.self, from: $0) }
            .flatMap { $0.matches(reset) ? $0 : nil }
    }

    /// Freeze each day's opening across refreshes and launches. When the panel
    /// was open at midnight, keep the fresh reading the timeline used then;
    /// after a gap, the first successful live read is our best estimate.
    func recordWeeklyOpening(
        in report: inout UsageReport, for provider: UsageProvider, now: Date,
        prior: UsageStatus? = nil, calendar: Calendar = .current
    ) {
        guard let index = report.windows.firstIndex(where: { WeeklyUsageGoal.accepts($0, at: now) }),
              let reset = report.windows[index].resetsAt else { return }
        let key = Self.openingKey(provider)
        let day = calendar.startOfDay(for: now)
        let saved = savedOpening(for: provider, reset: reset)
        if let saved, saved.current.start == day {
            report.windows[index].weeklyOpening = saved
            return
        }

        var used = report.windows[index].percent
        if let prior, prior.state == .ok, let checked = prior.checkedAt, checked < day,
           day.timeIntervalSince(checked) <= UsageRefreshPolicy.staleAfter,
           now.timeIntervalSince(day) <= UsageRefreshPolicy.staleAfter,
           let window = prior.report?.windows.first(where: { WeeklyUsageGoal.accepts($0, at: day) }),
           let priorReset = window.resetsAt, abs(priorReset.timeIntervalSince(reset)) <= 60 {
            used = window.percent
        }
        let opening = WeeklyOpening(
            reset: reset,
            current: .init(start: day, used: used),
            previous: saved.flatMap { $0.current.start < day ? $0.current : nil }
        )
        report.windows[index].weeklyOpening = opening
        if let data = try? JSONEncoder().encode(opening) { defaults.set(data, forKey: key) }
    }

    func clearWeeklyOpening(for provider: UsageProvider) {
        defaults.removeObject(forKey: Self.openingKey(provider))
    }

    /// Called only for successful live reads, never for a debug sample or a
    /// cached failure. A new week cannot inherit last week's deadline.
    func reconcileGoal(for provider: UsageProvider, report: UsageReport, now: Date) {
        var goal = self[weeklyGoal: provider]
        guard goal.isEnabled else { return }
        let windows = report.windows.filter { WeeklyUsageGoal.accepts($0, at: now) }
        if let anchor = goal.anchor {
            let resets = windows.compactMap(\.resetsAt)
            if now >= anchor.reset || (!resets.isEmpty && !resets.contains(where: anchor.matches)) {
                goal.isEnabled = false
                self[weeklyGoal: provider] = goal
            }
        } else if let window = windows.first {
            goal.schedule(with: window, now: now)
            if goal.anchor == nil { goal.isEnabled = false }
            self[weeklyGoal: provider] = goal
        }
    }

    public func isShown(_ provider: UsageProvider) -> Bool {
        shownProviders.contains(provider)
    }

    public func setProvider(_ provider: UsageProvider, shown: Bool) {
        guard shown != isShown(provider) else { return }
        shownProviders = UsageProvider.allCases.filter { $0 == provider ? shown : isShown($0) }
    }
}
