import Foundation
import NotchUI
import SwiftUI
import Testing

@MainActor
struct NotchTimelineScheduleTests {
    @Test func pausingAndResumingPreservesTheWholeSecondSchedule() {
        let base = PeriodicTimelineSchedule(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)
        expectSameDatesWhenPausedAndResumed(base)
    }

    @Test func pausingAndResumingPreservesTheEveryMinuteSchedule() {
        let base: EveryMinuteTimelineSchedule = .everyMinute
        expectSameDatesWhenPausedAndResumed(base)
    }

    private func expectSameDatesWhenPausedAndResumed(_ base: some TimelineSchedule) {
        let start = Date(timeIntervalSinceReferenceDate: 12.25)
        let paused = NotchTimelineSchedule(base, paused: true)
        let pausedDates = Array(paused.entries(from: start, mode: .normal).prefix(2))
        let firstNativeDate = Array(base.entries(from: start, mode: .normal).prefix(1))
        #expect(pausedDates.count == 1)
        #expect(pausedDates == firstNativeDate)

        let restart = start.addingTimeInterval(125.5)
        let resumed = NotchTimelineSchedule(base, paused: false)
        let resumedDates = Array(resumed.entries(from: restart, mode: .normal).prefix(4))
        let nativeDates = Array(base.entries(from: restart, mode: .normal).prefix(4))
        #expect(resumedDates == nativeDates)
    }
}
