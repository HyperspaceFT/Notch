import Foundation
import Testing
@testable import UsageFeature

struct WeeklyUsageGoalTests {
    private let day: TimeInterval = 86400
    private let start = Date(timeIntervalSince1970: 0)
    private let plan = WeeklyUsageGoal(isEnabled: true, days: 5, percent: 80)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private func pace(_ percent: Double, after days: Double) throws -> UsagePace {
        let window = UsageWindow(duration: 7 * day, percent: percent, resetsAt: start + 7 * day)
        return try #require(UsagePace(window: window, now: start + days * day, calendar: utc, weeklyGoal: plan))
    }

    @Test func goalsAreCumulativeAndStartAtTheProvidersReset() throws {
        let first = try pace(0, after: 0)
        #expect(first.target == 16)
        #expect(!first.needsAttention)
        let third = try pace(32, after: 2.5)
        #expect(third.target == 48)
        #expect(third.goal?.timeLeft == 2.5 * day)
        #expect(third.goal?.gap == 48)
        #expect(third.goal?.state == .onTrack)
        #expect(!third.needsAttention)
        let behind = try pace(31.5, after: 2.5)
        #expect(behind.goal?.state == .behind)
        #expect(behind.needsAttention)
        let ahead = try pace(60, after: 2.5)
        #expect(ahead.target == 48)
        #expect(!ahead.needsAttention)
    }

    @Test func finalDayDeadlineAndCompletionAreDistinct() throws {
        let before = try pace(79, after: 3.99)
        #expect(!before.needsAttention)
        let lastDay = try pace(79, after: 4)
        #expect(lastDay.goal?.state == .dueSoon)
        #expect(lastDay.needsAttention)
        let overdue = try pace(79, after: 5)
        #expect(overdue.goal?.state == .overdue)
        #expect(overdue.target == 80)
        #expect(overdue.needsAttention)
        let done = try pace(80, after: 2)
        #expect(done.goal?.state == .reached)
        #expect(done.target == 80)
        #expect(done.validUntil == start + 7 * day)
        #expect(!done.needsAttention)
        let over = try pace(101, after: 6)
        #expect(over.goal?.gap == 0)
        #expect(!over.needsAttention)
    }

    @Test func aMiddayResetKeepsBothReminderBoundariesAndStartsANewWeek() throws {
        let noon = start + day / 2
        let reset = noon + 7 * day
        var window = UsageWindow(duration: 7 * day, percent: 0, resetsAt: reset)
        let dates = Array(UsagePace.dates(for: window, from: noon, calendar: utc, weeklyGoal: plan))
        #expect(dates == [noon, start + day, start + 2 * day, start + 3 * day, start + 4 * day,
                          noon + 4 * day, start + 5 * day, noon + 5 * day, reset])
        #expect(UsagePace(window: window, now: reset, calendar: utc, weeklyGoal: plan) == nil)
        window.resetsAt = reset + 7 * day
        let next = try #require(UsagePace(window: window, now: reset, calendar: utc, weeklyGoal: plan))
        #expect(next.target == 8)
        #expect(next.goal?.timeLeft == 5 * day)
        #expect(next.goal?.state == .onTrack)
    }

    @Test func disabledInvalidAndNonWeeklyPlansKeepTheirOriginalPace() {
        let weekly = UsageWindow(duration: 7 * day, percent: 30, resetsAt: start + 7 * day)
        let baseline = UsagePace(window: weekly, now: start, calendar: utc)
        for goal in [
            WeeklyUsageGoal(), WeeklyUsageGoal(isEnabled: true, days: 0),
            WeeklyUsageGoal(isEnabled: true, days: 8), WeeklyUsageGoal(isEnabled: true, percent: 101),
            WeeklyUsageGoal(isEnabled: true, percent: 0),
        ] {
            #expect(UsagePace(window: weekly, now: start, calendar: utc, weeklyGoal: goal) == baseline)
        }
        for duration: TimeInterval in [18000, 86400] {
            let window = UsageWindow(duration: duration, percent: 33, resetsAt: start + duration)
            let original = UsagePace(window: window, now: start, calendar: utc)
            #expect(UsagePace(window: window, now: start, calendar: utc, weeklyGoal: plan) == original)
            let dates = Array(UsagePace.dates(for: window, from: start, calendar: utc, weeklyGoal: plan))
            #expect(dates == Array(UsagePace.dates(for: window, from: start, calendar: utc)))
        }
        let unknown = UsageWindow(duration: 7 * day, percent: 33, resetsAt: nil)
        #expect(UsagePace(window: unknown, now: start, calendar: utc, weeklyGoal: plan) == nil)
    }

    @MainActor
    @Test func aGoalIsOptInAndSavedSeparatelyForEachProvider() throws {
        let suite = "WeeklyUsageGoalTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = UsageSettings(defaults: defaults)
        #expect(!settings[weeklyGoal: .codex].isEnabled)
        settings[weeklyGoal: .codex] = plan
        settings[weeklyGoal: .claude] = WeeklyUsageGoal(isEnabled: true, days: 1, percent: 1)
        settings[weeklyGoal: .codex].days = 8
        let saved = UsageSettings(defaults: defaults)
        #expect(saved[weeklyGoal: .codex] == plan)
        #expect(saved[weeklyGoal: .claude].days == 1)
        #expect(saved[weeklyGoal: .claude].percent == 1)
        #expect(!saved[weeklyGoal: .grok].isEnabled)
        #expect(saved.shownProviders.isEmpty)
        saved[weeklyGoal: .codex].isEnabled = false
        let disabled = UsageSettings(defaults: defaults)[weeklyGoal: .codex]
        #expect(!disabled.isEnabled)
        #expect(disabled.percent == 80)
        #expect(disabled.days == 5)
    }

    @MainActor
    @Test func theHintIncludesTheGapAndTimeRemaining() throws {
        let third = try pace(30, after: 2.5)
        let zh = UsageFormat.paceHelp(third, language: .simplifiedChinese)
        #expect(zh.contains("今日目标 48%"))
        #expect(zh.contains("还差 50%"))
        #expect(zh.contains("2 天 12 小时"))
        let en = UsageFormat.paceHelp(third, language: .english)
        #expect(en.contains("80%"))
        #expect(en.contains("2d 12h"))
        let done = try pace(80, after: 3)
        #expect(UsageFormat.paceHelp(done, language: .simplifiedChinese) == "已达标 80%")
    }
}
