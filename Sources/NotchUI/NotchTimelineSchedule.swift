import SwiftUI

/// Keeps the timeline's view and its current entry in place through a transition,
/// without scheduling further ticks while hidden.
package struct NotchTimelineSchedule<Base: TimelineSchedule>: TimelineSchedule {
    private let base: Base
    private let paused: Bool

    package init(_ base: Base, paused: Bool) {
        self.base = base
        self.paused = paused
    }

    package func entries(from startDate: Date, mode: Mode) -> PrefixSequence<Base.Entries> {
        base.entries(from: startDate, mode: mode).prefix(paused ? 1 : Int.max)
    }
}
