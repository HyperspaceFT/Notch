import CoreGraphics
import Foundation
import Testing
@testable import UsageFeature

struct UsagePaceTests {
    private let hour: TimeInterval = 3600
    private let day: TimeInterval = 86400
    private let midnight = Date(timeIntervalSince1970: 0)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    @Test func weeklyPaceAppliesTodaysSpendingOnlyAfterMidnight() throws {
        var window = UsageWindow(duration: 7 * day, percent: 0, resetsAt: midnight + 7 * day)
        let start = try #require(UsagePace(window: window, now: midnight, calendar: utc))
        #expect(start.target == 100.0 / 7)
        #expect(start.validUntil == midnight + day)
        #expect(!start.isOver)
        window.percent = 25
        let late = try #require(UsagePace(window: window, now: midnight + day - 1, calendar: utc))
        #expect(late.target == start.target)
        #expect(late.isOver)
        let tomorrow = try #require(UsagePace(window: window, now: midnight + day, calendar: utc))
        // Six days and 75% remain. The 25% already spent stays in the total.
        #expect(tomorrow.target == 37.5)
        #expect(!tomorrow.isOver)
        let dates = Array(UsagePace.dates(for: window, from: midnight, calendar: utc))
        #expect(dates == (0...7).map { midnight + Double($0) * day })
    }

    @Test func aMiddayResetProratesTheFirstAndLastDays() throws {
        let start = midnight + 12 * hour
        let reset = start + 7 * day
        let window = UsageWindow(duration: 7 * day, percent: 90, resetsAt: reset)
        let first = try #require(UsagePace(window: window, now: start, calendar: utc))
        #expect(first.target == 100.0 / 14)
        let last = try #require(UsagePace(window: window, now: reset - 1, calendar: utc))
        #expect(last.target == 100)
        #expect(last.validUntil == reset)
        #expect(!last.isOver)
        #expect(UsagePace(window: window, now: reset, calendar: utc) == nil)
    }

    @Test func sessionUsesClockHoursAndOnlyWarnsAboveTheLine() throws {
        let start = midnight + hour / 2
        let reset = start + 5 * hour
        var window = UsageWindow(duration: 5 * hour, percent: 10, resetsAt: reset)
        let first = try #require(UsagePace(window: window, now: start, calendar: utc))
        #expect(first.target == 10)
        #expect(!first.isOver)
        window.percent = 10.1
        #expect(UsagePace(window: window, now: midnight + hour - 1, calendar: utc)?.isOver == true)
        let next = try #require(UsagePace(window: window, now: midnight + hour, calendar: utc))
        #expect(next.target == 30)
        #expect(!next.isOver)
        let dates = Array(UsagePace.dates(for: window, from: start, calendar: utc))
        #expect(dates == [start] + (1...5).map { midnight + Double($0) * hour } + [reset])
        window.percent = 103
        #expect(UsagePace(window: window, now: reset - 1, calendar: utc)?.isOver == true)
    }

    @Test func localMidnightAccountsForAShortDay() throws {
        var toronto = Calendar(identifier: .gregorian)
        toronto.timeZone = try #require(TimeZone(identifier: "America/Toronto"))
        let start = try #require(toronto.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let window = UsageWindow(duration: 7 * day, percent: 0, resetsAt: start + 7 * day)
        let pace = try #require(UsagePace(window: window, now: start, calendar: toronto))
        #expect(pace.validUntil == start + 23 * hour)
        #expect(abs(pace.target - 2300.0 / 168) < 0.0001)
    }

    @Test func skipsUnsupportedMissingFutureAndExpiredWindows() {
        let windows: [UsageWindow] = [
            UsageWindow(duration: nil, percent: 20, resetsAt: midnight + hour),
            UsageWindow(duration: day, percent: 20, resetsAt: midnight + hour),
            UsageWindow(duration: 5 * hour, percent: 20, resetsAt: nil),
            UsageWindow(duration: 5 * hour, percent: 20, resetsAt: midnight + 6 * hour),
            UsageWindow(duration: 7 * day, percent: 20, resetsAt: midnight - 1),
            UsageWindow(duration: 7 * day, percent: .nan, resetsAt: midnight + day),
        ]
        for window in windows {
            #expect(UsagePace(window: window, now: midnight, calendar: utc) == nil)
            #expect(Array(UsagePace.dates(for: window, from: midnight, calendar: utc)) == [midnight])
        }
    }

    @Test func theSameTargetRunsUpOnHomeAndRightInTheTab() throws {
        let window = UsageWindow(duration: 5 * hour, percent: 0, resetsAt: midnight + 5 * hour)
        let pace = try #require(UsagePace(window: window, now: midnight, calendar: utc))
        #expect(pace.markerRect(in: CGSize(width: 12, height: 100), verticalBar: true).midY == 80)
        #expect(pace.markerRect(in: CGSize(width: 100, height: 5), verticalBar: false).midX == 20)
        let last = try #require(UsagePace(window: window, now: midnight + 4 * hour, calendar: utc))
        #expect(last.markerRect(in: CGSize(width: 4, height: 20), verticalBar: true).minY == 0)
        #expect(last.markerRect(in: CGSize(width: 100, height: 5), verticalBar: false).maxX == 100)
        #expect(last.markerRect(in: .zero, verticalBar: true) == .zero)
    }

    @Test func markerHoverBandFollowsTheTickAndStaysInsideEachBar() throws {
        let window = UsageWindow(duration: 5 * hour, percent: 0, resetsAt: midnight + 5 * hour)
        let pace = try #require(UsagePace(window: window, now: midnight, calendar: utc))
        let vertical = pace.markerHoverRect(in: CGSize(width: 12, height: 100), verticalBar: true)
        #expect(vertical == CGRect(x: 0, y: 77, width: 12, height: 6))
        let horizontal = pace.markerHoverRect(in: CGSize(width: 100, height: 5), verticalBar: false)
        #expect(horizontal == CGRect(x: 17, y: 0, width: 6, height: 5))
        let end = try #require(UsagePace(window: window, now: midnight + 4 * hour, calendar: utc))
        for size in [CGSize(width: 4, height: 32), CGSize(width: 100, height: 5)] {
            for isVertical in [true, false] {
                let band = end.markerHoverRect(in: size, verticalBar: isVertical)
                #expect(CGRect(origin: .zero, size: size).contains(band))
                #expect(band.contains(end.markerRect(in: size, verticalBar: isVertical)))
            }
        }
        #expect(end.markerHoverRect(in: .zero, verticalBar: true) == .zero)
    }

    @MainActor
    @Test func labelsExplainBothTargetsAndWarnings() throws {
        let weekly = UsageWindow(duration: 7 * day, percent: 0, resetsAt: midnight + 7 * day)
        let dayPace = try #require(UsagePace(window: weekly, now: midnight, calendar: utc))
        #expect(UsageFormat.paceLabel(dayPace, language: .simplifiedChinese) == "今日建议 ≤ 14.3%")
        #expect(UsageFormat.paceHelp(dayPace, language: .english) == "Today ≤ 14.3%")
        let session = UsageWindow(duration: 5 * hour, percent: 21, resetsAt: midnight + 5 * hour)
        let hourPace = try #require(UsagePace(window: session, now: midnight, calendar: utc))
        #expect(UsageFormat.paceHelp(hourPace, language: .simplifiedChinese) == "本小时建议 ≤ 20% · 已超出建议用量")
        #expect(UsageFormat.paceHelp(hourPace, language: .english) == "This hour ≤ 20% · Over pace")
    }
}
