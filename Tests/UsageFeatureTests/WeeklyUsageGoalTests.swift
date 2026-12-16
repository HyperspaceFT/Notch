import Foundation
import NotchKit
import Testing
@testable import UsageFeature

struct WeeklyUsageGoalTests {
    private let day: TimeInterval = 86400
    private let start = Date(timeIntervalSince1970: 0)
    private var plan: WeeklyUsageGoal {
        var goal = WeeklyUsageGoal()
        goal.percent = 80
        let window = UsageWindow(duration: 7 * day, percent: 0, resetsAt: start + 7 * day)
        goal.schedule(with: window, now: start, deadline: start + 5 * day, calendar: utc)
        return goal
    }
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private func pace(_ percent: Double, after days: Double, opening: Double? = nil) throws -> UsagePace {
        var window = UsageWindow(duration: 7 * day, percent: percent, resetsAt: start + 7 * day)
        if let opening {
            window.weeklyOpening = WeeklyOpening(
                reset: start + 7 * day,
                current: .init(start: start + floor(days) * day, used: opening), previous: nil
            )
        }
        return try #require(UsagePace(window: window, now: start + days * day, calendar: utc, weeklyGoal: plan))
    }

    @Test func goalsAreCumulativeAndStartAtSetup() throws {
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
        let ahead = try pace(60, after: 2.5, opening: 32)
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

    @Test func middaySetupProratesUntilMidnightAndKeepsTheDeadline() throws {
        let setup = start + 3.5 * day
        let deadline = setup + 2 * day
        let reset = start + 7 * day
        var window = UsageWindow(duration: 7 * day, percent: 40, resetsAt: reset)
        var goal = WeeklyUsageGoal()
        goal.schedule(with: window, now: setup, deadline: deadline, calendar: utc)
        let first = try #require(UsagePace(window: window, now: setup, calendar: utc, weeklyGoal: goal))
        // Noon to midnight is one quarter of the 48h left to spend 60%.
        #expect(first.target == 55)
        #expect(first.goal?.milestone == start + 4 * day)
        #expect(first.goal?.timeLeft == 2 * day)
        window.percent = 60
        let later = try #require(UsagePace(window: window, now: start + 4 * day - 1, calendar: utc, weeklyGoal: goal))
        #expect(later.target == 55)
        #expect(later.goal?.gap == 40)
        let second = try #require(UsagePace(window: window, now: setup + day, calendar: utc, weeklyGoal: goal))
        #expect(abs(second.target - (60 + 40 * 24.0 / 36)) < 0.0001)
        #expect(second.goal?.state == .dueSoon)
        let last = try #require(UsagePace(window: window, now: start + 5 * day, calendar: utc, weeklyGoal: goal))
        #expect(last.target == 100)
        #expect(last.goal?.milestone == deadline)
        let dates = Array(UsagePace.dates(for: window, from: setup, calendar: utc, weeklyGoal: goal))
        #expect(dates == [setup, start + 4 * day, setup + day, start + 5 * day, deadline, reset])
        #expect(UsagePace(window: window, now: reset, calendar: utc, weeklyGoal: goal) == nil)
        window.resetsAt = reset + 7 * day
        let next = try #require(UsagePace(window: window, now: reset, calendar: utc, weeklyGoal: goal))
        #expect(next.goal == nil)
        #expect(next.target == 100.0 / 7)
    }

    @MainActor
    @Test func aMinuteTickBeforeSetupAndPercentEditsKeepTheFixedAnchor() throws {
        let setup = start + 14 * 3600 + 37
        let deadline = start + 2 * day + 14 * 3600
        var window = UsageWindow(duration: 7 * day, percent: 40, resetsAt: start + 7 * day)
        var goal = WeeklyUsageGoal()
        goal.schedule(with: window, now: setup, deadline: deadline, calendar: utc)
        let tick = try #require(UsagePace(window: window, now: setup - 37, calendar: utc, weeklyGoal: goal))
        #expect(tick.goal?.milestone == start + day)
        #expect(tick.goal?.timeLeft == deadline.timeIntervalSince(setup))
        for language in [AppLanguage.english, .simplifiedChinese] {
            let text = UsageFormat.paceHelp(tick, language: language, calendar: utc)
            #expect(text.contains("14:00"))
            #expect(text.contains("00:00"))
        }
        let original = goal.anchor
        window.percent = 55
        goal.schedule(with: window, now: setup + 3600, deadline: deadline, calendar: utc)
        goal.percent = 90
        #expect(goal.anchor == original)
        goal.schedule(with: window, now: setup + 3600, deadline: deadline + 3600, calendar: utc)
        #expect(goal.anchor?.used == 55)
        #expect(goal.anchor?.start == setup + 3600)
        #expect(goal.deadline == deadline + 3600)
    }

    @Test func partialDaysUseExactTimeAndOnlyFutureHoursCanBeSelected() throws {
        let hour: TimeInterval = 3600
        let now = start + 1800
        let reset = start + 50 * hour + 1800
        let window = UsageWindow(duration: 7 * day, percent: 20, resetsAt: reset)
        let hours = WeeklyUsageGoal.hours(for: window, now: now, calendar: utc)
        #expect(hours.first == start + hour)
        #expect(hours.last == start + 50 * hour)
        var goal = WeeklyUsageGoal()
        let deadline = start + 36 * hour
        goal.schedule(with: window, now: now, deadline: deadline, calendar: utc)
        let pace = try #require(UsagePace(window: window, now: now, calendar: utc, weeklyGoal: goal))
        #expect(abs(pace.target - (20 + 80 * 23.5 / 35.5)) < 0.0001)
        #expect(pace.validUntil == deadline - day)
        let due = try #require(UsagePace(window: window, now: deadline, calendar: utc, weeklyGoal: goal))
        #expect(due.goal?.state == .overdue)
        let original = goal
        for invalid in [start, now, deadline + 60, reset + hour] {
            goal.schedule(with: window, now: now, deadline: invalid, calendar: utc)
            #expect(goal == original)
        }
        #expect(WeeklyUsageGoal.hours(for: window, now: reset - 60, calendar: utc).isEmpty)
    }

    @Test func springAndAutumnHourChoicesFollowTheActualClock() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Toronto"))
        for (month, dayOfMonth, expected) in [(3, 8, [1, 3, 4, 5]), (11, 1, [1, 1, 2, 3])] {
            let now = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: dayOfMonth)))
            let window = UsageWindow(duration: 7 * day, percent: 10, resetsAt: now + 4 * 3600)
            let hours = WeeklyUsageGoal.hours(for: window, now: now, calendar: calendar)
            #expect(hours.map { calendar.component(.hour, from: $0) } == expected)
            let labels = hours.map { WeeklyUsageGoal.localTime($0, calendar: calendar) }
            if month == 11 {
                #expect(labels == ["01:00 UTC−4", "01:00 UTC−5", "02:00", "03:00"])
            } else {
                #expect(labels == ["01:00", "03:00", "04:00", "05:00"])
            }
            for date in hours {
                var goal = WeeklyUsageGoal()
                goal.schedule(with: window, now: now, deadline: date, calendar: calendar)
                #expect(goal.deadline == date)
            }
        }
    }

    @MainActor
    @Test func localHourInputAndHintsShareTheZoneWithoutMovingTheDeadline() throws {
        var local = utc
        local.timeZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
        let now = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 18)))
        let window = UsageWindow(duration: 7 * day, percent: 40, resetsAt: now + 3 * day)
        let next = try #require(WeeklyUsageGoal.hours(for: window, now: now, calendar: local).first)
        #expect(next == now + 15 * 60)
        #expect(WeeklyUsageGoal.localTime(next, calendar: local) == "00:00")
        var goal = WeeklyUsageGoal()
        goal.schedule(with: window, now: now, deadline: next, calendar: local)
        #expect(goal.deadline == next)
        let pace = try #require(UsagePace(window: window, now: now, calendar: local, weeklyGoal: goal))
        #expect(UsageFormat.paceLabel(pace, language: .english, calendar: local).contains("12/17 00:00"))
        #expect(UsageFormat.paceLabel(pace, language: .english, calendar: utc).contains("12/16 18:15"))
    }

    @Test func disabledInvalidAndNonWeeklyPlansKeepTheirOriginalPace() {
        let weekly = UsageWindow(duration: 7 * day, percent: 30, resetsAt: start + 7 * day)
        let baseline = UsagePace(window: weekly, now: start, calendar: utc)
        var disabled = plan
        disabled.isEnabled = false
        var invalid = plan
        invalid.percent = 101
        for goal in [WeeklyUsageGoal(), disabled, invalid] {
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
        var other = plan
        other.percent = 1
        settings[weeklyGoal: .claude] = other
        settings[weeklyGoal: .codex].percent = 101
        let saved = UsageSettings(defaults: defaults)
        #expect(saved[weeklyGoal: .codex] == plan)
        #expect(saved[weeklyGoal: .claude].isEnabled)
        #expect(saved[weeklyGoal: .claude].percent == 1)
        #expect(!saved[weeklyGoal: .grok].isEnabled)
        #expect(saved.shownProviders.isEmpty)
        saved[weeklyGoal: .codex].isEnabled = false
        let disabled = UsageSettings(defaults: defaults)[weeklyGoal: .codex]
        #expect(!disabled.isEnabled)
        #expect(disabled.percent == 80)
        #expect(disabled.deadline == start + 5 * day)
    }

    @MainActor
    @Test func legacyDaysConvertOnceOnARealReportAndExpireAtReset() throws {
        let suite = "WeeklyUsageGoalTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = #"{"isEnabled":true,"days":2,"percent":90}"#
        defaults.set(Data(old.utf8), forKey: "NotchUsageWeeklyGoal.codex")
        let settings = UsageSettings(defaults: defaults)
        let now = start + 3 * day + 600
        let reset = start + 7 * day
        var report = UsageReport(plan: "", windows: [])
        settings.reconcileGoal(for: .codex, report: report, now: now)
        #expect(settings[weeklyGoal: .codex].deadline == nil)
        report.windows = [UsageWindow(duration: 7 * day, percent: 40, resetsAt: reset)]
        settings.reconcileGoal(for: .codex, report: report, now: now)
        let saved = settings[weeklyGoal: .codex]
        #expect(saved.anchor?.used == 40)
        #expect(saved.anchor?.start == now)
        #expect(saved.percent == 90)
        let deadline = try #require(saved.deadline)
        #expect(deadline >= now + 2 * day && deadline < now + 2 * day + 3600)
        let restored = UsageSettings(defaults: defaults)
        report.windows[0].percent = 65
        restored.reconcileGoal(for: .codex, report: report, now: now + day)
        #expect(restored[weeklyGoal: .codex] == saved)
        report.windows[0].resetsAt = reset + 30
        restored.reconcileGoal(for: .codex, report: report, now: now + day)
        #expect(restored[weeklyGoal: .codex] == saved)
        report.windows[0].resetsAt = reset + day
        restored.reconcileGoal(for: .codex, report: report, now: now + day)
        #expect(!restored[weeklyGoal: .codex].isEnabled)
        restored[weeklyGoal: .codex] = saved
        report.windows[0].resetsAt = reset + 7 * day
        restored.reconcileGoal(for: .codex, report: report, now: reset)
        #expect(!restored[weeklyGoal: .codex].isEnabled)
    }

    @MainActor
    @Test func theHintIncludesTheGapAndTimeRemaining() throws {
        let third = try pace(30, after: 2.5)
        let zh = UsageFormat.paceHelp(third, language: .simplifiedChinese)
        #expect(zh.contains("前用到 46.7%"))
        #expect(zh.contains("还差 50%"))
        #expect(zh.contains("2 天 12 小时"))
        let en = UsageFormat.paceHelp(third, language: .english)
        #expect(en.contains("80%"))
        #expect(en.contains("2d 12h"))
        let done = try pace(80, after: 3)
        #expect(UsageFormat.paceHelp(done, language: .simplifiedChinese) == "已达标 80%")
    }
}

@MainActor
struct WeeklyOpeningTests {
    private let day: TimeInterval = 86400
    private let start = Date(timeIntervalSince1970: 0)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private func read(
        _ used: Double, at now: Date, settings: UsageSettings, provider: UsageProvider = .codex,
        prior: UsageStatus? = nil, reset: Date? = nil, calendar: Calendar? = nil
    ) -> UsageWindow {
        let weekly = UsageWindow(duration: 7 * day, percent: used, resetsAt: reset ?? start + 7 * day)
        let session = UsageWindow(duration: 18000, percent: 80, resetsAt: now + 3600)
        var report = UsageReport(plan: "", windows: [session, weekly])
        settings.recordWeeklyOpening(in: &report, for: provider, now: now, prior: prior, calendar: calendar ?? utc)
        #expect(report.windows[0] == session)
        return report.windows[1]
    }

    @Test func previousSpendingChangesTheNextTargetInBothDirectionsAndSurvivesRelaunch() throws {
        let suite = "WeeklyOpeningTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = UsageSettings(defaults: defaults)
        var goal = WeeklyUsageGoal()
        goal.percent = 80
        let initial = read(0, at: start, settings: settings)
        goal.schedule(with: initial, now: start, deadline: start + 5 * day, calendar: utc)
        for (provider, used, expected) in [(UsageProvider.codex, 40.0, 50.0), (.claude, 20.0, 35.0)] {
            let morning = read(used, at: start + day, settings: settings, provider: provider)
            let pace = try #require(UsagePace(window: morning, now: start + day, calendar: utc, weeklyGoal: goal))
            #expect(pace.target == expected)
            let later = start + 2 * day - 1
            let reopened = UsageSettings(defaults: defaults)
            let evening = read(43, at: later, settings: reopened, provider: provider, reset: start + 7 * day + 30)
            let fixed = try #require(UsagePace(window: evening, now: later, calendar: utc, weeklyGoal: goal))
            #expect(fixed.target == expected)
            #expect(fixed.validUntil == start + 2 * day)
            let regular = try #require(UsagePace(window: evening, now: later, calendar: utc))
            #expect(abs(regular.target - (used + (100 - used) / 6)) < 0.0001)
        }
        // Yesterday's adjusted goal was 50%, even though the original plan said 32%.
        let today = read(44, at: start + 2 * day, settings: settings)
        let lagging = try #require(UsagePace(window: today, now: start + 2 * day, calendar: utc, weeklyGoal: goal))
        #expect(lagging.target == 56)
        #expect(lagging.goal?.state == .behind)
    }

    @Test func anActivePanelKeepsItsMidnightReadingButAStaleReadingIsNotReused() throws {
        let suite = "WeeklyOpeningTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = UsageSettings(defaults: defaults)
        let before = read(25, at: start + day - 60, settings: settings)
        let prior = UsageStatus(state: .ok, report: UsageReport(plan: "", windows: [before]), checkedAt: start + day - 60)
        let atMidnight = try #require(UsagePace(window: before, now: start + day, calendar: utc))
        let after = read(30, at: start + day + 120, settings: settings, prior: prior)
        #expect(after.weeklyOpening?.current.used == 25)
        #expect(UsagePace(window: after, now: start + day + 120, calendar: utc)?.target == atMidnight.target)
        let woke = read(55, at: start + 3 * day + 3600, settings: settings, prior: prior)
        #expect(woke.weeklyOpening?.current.used == 55)
        let next = read(3, at: start + 3 * day + 4000, settings: settings, reset: start + 9 * day)
        #expect(next.weeklyOpening?.current.used == 3)
        #expect(next.weeklyOpening?.previous == nil)
        settings.clearWeeklyOpening(for: .codex)
        let other = read(60, at: start + 3 * day + 5000, settings: settings, reset: start + 9 * day)
        #expect(other.weeklyOpening?.current.used == 60)
    }

    @Test func weeklyGoalsFollowLocalMidnightOnShortAndLongDays() throws {
        let suite = "WeeklyOpeningTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = UsageSettings(defaults: defaults)
        var toronto = Calendar(identifier: .gregorian)
        toronto.timeZone = try #require(TimeZone(identifier: "America/Toronto"))
        for (month, date, hours) in [(3, 8, 23.0), (11, 1, 25.0)] {
            let midnight = try #require(toronto.date(from: DateComponents(year: 2026, month: month, day: date)))
            let setup = midnight - day / 2
            let reset = midnight + 5 * day
            let first = read(10, at: setup, settings: settings, reset: reset, calendar: toronto)
            var goal = WeeklyUsageGoal()
            goal.schedule(with: first, now: setup, deadline: midnight + 3 * day, calendar: toronto)
            let window = read(40, at: midnight, settings: settings, reset: reset, calendar: toronto)
            let pace = try #require(UsagePace(window: window, now: midnight, calendar: toronto, weeklyGoal: goal))
            #expect(pace.validUntil == midnight + hours * 3600)
            #expect(abs(pace.target - (40 + 60 * hours / 72)) < 0.0001)
        }
    }
}
