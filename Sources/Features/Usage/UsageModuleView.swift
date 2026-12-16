import NotchKit
import NotchUI
import Observation
import SwiftUI

/// What the pointer rests on in the Usage Home module: a provider's window
/// column, or its state symbol (`window == nil`).
struct UsageHoverTarget: Equatable {
    var provider: UsageProvider
    var window: Int?
}

/// The Home module's hover target, created once with the module rather than
/// by the view (`@State` needs a macro plugin the Command Line Tools do not ship).
@MainActor
@Observable
final class UsageModuleHover {
    private(set) var target: UsageHoverTarget?
    private(set) var isOnMarker = false

    /// The marker and its enclosing column can receive their enters in either order.
    func enter(_ target: UsageHoverTarget, onMarker: Bool = false) {
        if self.target != target {
            self.target = target
            isOnMarker = onMarker
        } else if onMarker {
            isOnMarker = true
        }
    }

    func leaveMarker(_ target: UsageHoverTarget) {
        if self.target == target, isOnMarker { isOnMarker = false }
    }

    /// Clears the target on hover-out only if it is still `target`, so moving
    /// straight onto the next column does not clear that one's.
    func leave(_ target: UsageHoverTarget) {
        if self.target == target { clear() }
    }

    func clear() {
        target = nil
        isOnMarker = false
    }
}

/// How the Usage Home module's groups fill its fixed width: one column width
/// for every window, the logos' size, and the gap between groups.
struct UsageModuleLayout: Equatable, Sendable {
    var columnWidth: CGFloat
    var logoSize: CGFloat
    var groupGap: CGFloat

    static let columnWidths: ClosedRange<CGFloat> = 4...12
    static let logoSizes: ClosedRange<CGFloat> = 9...12
    static let columnGap: CGFloat = 3
    static let groupGap: CGFloat = 6
    /// The narrowest the group gap may get, only when nothing fits otherwise.
    static let minimumGroupGap: CGFloat = 3
    /// From this column width on the percent shows above the bar.
    static let numberWidth: CGFloat = 11
    /// From this column width on the window's icon shows below the bar.
    static let iconWidth: CGFloat = 9

    var showsNumbers: Bool { columnWidth >= Self.numberWidth }
    var showsIcons: Bool { columnWidth >= Self.iconWidth }

    /// The groups' width at this layout, each at least as wide as its logo.
    static func width(columnCounts: [Int], columnWidth: CGFloat, logoSize: CGFloat, groupGap: CGFloat) -> CGFloat {
        let groups = columnCounts.reduce(CGFloat(0)) { total, count in
            let count = max(count, 1)
            return total + max(logoSize, CGFloat(count) * columnWidth + CGFloat(count - 1) * columnGap)
        }
        return groups + CGFloat(max(columnCounts.count - 1, 0)) * groupGap
    }

    /// The widest columns that fit `contentWidth`, with the 6-pt group gap and
    /// logos from 12 down to 9 pt first; only when nothing fits at the
    /// narrowest columns does the group gap shrink toward 3 pt. `columnCounts`
    /// holds each provider's window count, 1 for one shown as a state symbol.
    static func make(contentWidth: CGFloat, columnCounts: [Int]) -> UsageModuleLayout {
        let step: CGFloat = 0.25
        var gap = groupGap
        while gap >= minimumGroupGap {
            var logo = logoSizes.upperBound
            while logo >= logoSizes.lowerBound {
                var column = columnWidths.upperBound
                while column >= columnWidths.lowerBound {
                    if width(columnCounts: columnCounts, columnWidth: column, logoSize: logo, groupGap: gap) <= contentWidth + 0.001 {
                        return UsageModuleLayout(columnWidth: column, logoSize: logo, groupGap: gap)
                    }
                    column -= step
                }
                logo -= step
            }
            gap -= step
        }
        return UsageModuleLayout(
            columnWidth: columnWidths.lowerBound,
            logoSize: logoSizes.lowerBound,
            groupGap: minimumGroupGap
        )
    }
}

/// The Usage Home module, as wide as the providers the user shows need
/// (`width(for:)`, fixed, so it cannot be dragged): one group per displayed
/// provider, spread across the card, each its logo over a vertical bar per
/// window (the short window left, the weekly one right), with the percent above
/// each bar and the window's icon below. A Debug sample with more providers
/// than the width was made for still fits, its bars thinner and without those
/// (`UsageModuleLayout`). Hovering a bar shows usage and reset time; its
/// marker shows the pace details. A click opens the Usage tab.
struct UsageModuleView: View {
    let model: UsageModel
    let hover: UsageModuleHover
    let size: CGSize
    let openTab: @MainActor () -> Void

    /// The narrowest the module gets, so the bubble's words do not break mid-word.
    nonisolated static let minimumWidth: CGFloat = 68
    /// The gap between groups the width is made for.
    nonisolated static let widthGroupGap: CGFloat = 8

    /// The module's width for `providers`: their groups at 12-pt columns and
    /// logos, 3-pt column gaps and 8-pt group gaps, plus the card's padding, no
    /// narrower than `minimumWidth`. It counts each provider's expected windows,
    /// so the width does not change when the data arrives.
    nonisolated static func width(for providers: [UsageProvider]) -> CGFloat {
        let column = UsageModuleLayout.columnWidths.upperBound
        let logo = UsageModuleLayout.logoSizes.upperBound
        let groups = providers.reduce(CGFloat(0)) { total, provider in
            let count = CGFloat(provider.expectedWindowCount)
            return total + max(logo, count * column + (count - 1) * UsageModuleLayout.columnGap)
        }
        let content = groups + CGFloat(max(providers.count - 1, 0)) * widthGroupGap
        return max(minimumWidth, content + cardPadding * 2)
    }

    /// Fixed at the width the user's own choice of providers needs. It reads
    /// the settings, never a Debug sample, so a sample cannot change the saved
    /// Home layout.
    @MainActor
    static func sizing(settings: UsageSettings) -> HomeModuleSizing {
        .fixed(.points(width(for: settings.shownProviders)))
    }
    /// The card's padding on each side (`NotchCard`).
    nonisolated static let cardPadding: CGFloat = 12

    var body: some View {
        Button(action: openTab) {
            UsageModuleCard(model: model, hover: hover, width: size.width)
                .overlay(alignment: .top) {
                    UsageHoverBubble(model: model, hover: hover)
                        .padding(4)
                        .allowsHitTesting(false)
                }
        }
        .buttonStyle(.plain)
        .contentShape(.rect)
        .frame(width: size.width, height: size.height)
        .modifier(UsageRefreshLoop(model: model))
    }
}

/// Keep column layout independent of tab visibility and the bubble's clock.
private struct UsageModuleCard: View {
    let model: UsageModel
    let hover: UsageModuleHover
    let width: CGFloat

    var body: some View {
        let level = model.worstLevel
        NotchCard(tint: level == .normal ? nil : level.color) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        let providers = model.displayedProviders
        if providers.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "gauge.with.needle")
                    .font(.system(size: 18))
                    .foregroundStyle(NotchTheme.secondaryText)
                Text(localized(en: "Choose AIs under Settings → Usage.", zh: "在「设置 → 用量」中选择要显示的 AI。"))
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
            }
        } else {
            let layout = UsageModuleLayout.make(
                contentWidth: width - UsageModuleView.cardPadding * 2,
                columnCounts: providers.map { max(model.status(of: $0).report?.windows.count ?? 1, 1) }
            )
            HStack(alignment: .top, spacing: 0) {
                Spacer(minLength: 0)
                ForEach(providers.indices, id: \.self) { index in
                    if index > 0 {
                        Spacer(minLength: layout.groupGap)
                    }
                    ProviderGroup(model: model, hover: hover, provider: providers[index], layout: layout)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct UsageHoverBubble: View {
    let model: UsageModel
    let hover: UsageModuleHover
    @Environment(\.notchContentIsVisible) private var isVisible

    var body: some View {
        ZStack {
            if isVisible, let target = hover.target, model.displayedProviders.contains(target.provider) {
                let status = model.status(of: target.provider)
                if let index = target.window, let window = status.report?.windows[safe: index] {
                    let used = UsageFormat.usedText(window.percent)
                    if let reset = window.resetsAt {
                        // Only a visible reset countdown needs minute ticks.
                        TimelineView(.everyMinute) { context in
                            if hover.isOnMarker, let pace = UsagePace(
                                window: window, now: context.date,
                                weeklyGoal: model.settings[weeklyGoal: target.provider]
                            ) {
                                let title = pace.goal == nil ? UsageFormat.limitName(window.duration)
                                    : localized(en: "Weekly goal", zh: "每周目标")
                                bubble(title, detail: nil, pace: pace)
                            } else {
                                bubble(used, detail: UsageFormat.resetText(reset, now: context.date))
                            }
                        }
                    } else {
                        bubble(used, detail: nil)
                    }
                } else {
                    let state = switch status.state {
                    case .loading, .ok: localized(en: "Loading…", zh: "正在读取…")
                    default: UsageFormat.stateTitle(status.state) ?? ""
                    }
                    bubble(target.provider.displayName, detail: state)
                }
            }
        }
        .animation(.smooth(duration: 0.15), value: hover.target)
        // A tab switch or collapse can take the pointer away without a hover exit.
        .onChange(of: isVisible) {
            if !isVisible, hover.target != nil { hover.clear() }
        }
        .onDisappear {
            if hover.target != nil { hover.clear() }
        }
    }

    /// Usage and reset, pace details, or the provider and its state:
    /// never truncated, wrapping onto more lines as the card's width needs.
    private func bubble(_ title: String, detail: String?, pace: UsagePace? = nil) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(NotchTheme.primaryText)
            if let pace {
                Text(UsageFormat.paceLabel(pace))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(pace.markerColor)
                if let goal = pace.goal {
                    if let detail = UsageFormat.goalDetail(goal) {
                        Text(detail)
                            .font(.system(size: 10))
                            .foregroundStyle(pace.markerColor)
                            .monospacedDigit()
                    }
                } else if pace.isOver {
                    Text(localized(en: "Over pace", zh: "已超建议线"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.yellow)
                }
            }
            if let detail {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.secondaryText)
                    .monospacedDigit()
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(6)
        .frame(maxWidth: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            shape.fill(.black.opacity(0.85))
                .overlay { shape.strokeBorder(.white.opacity(0.15), lineWidth: 1) }
        }
        .transition(.opacity)
    }
}

/// One provider: its logo over its window columns, or over a state symbol.
private struct ProviderGroup: View {
    let model: UsageModel
    let hover: UsageModuleHover
    let provider: UsageProvider
    let layout: UsageModuleLayout

    var body: some View {
        let status = model.status(of: provider)
        VStack(spacing: 4) {
            UsageProviderLogo(provider: provider, size: layout.logoSize)
            if let report = status.report, !report.windows.isEmpty {
                HStack(alignment: .bottom, spacing: UsageModuleLayout.columnGap) {
                    ForEach(report.windows.indices, id: \.self) { index in
                        WindowColumn(
                            window: report.windows[index],
                            weeklyGoal: model.settings[weeklyGoal: provider],
                            provider: provider,
                            layout: layout,
                            target: UsageHoverTarget(provider: provider, window: index),
                            hover: hover
                        )
                    }
                }
            } else {
                stateSymbol(status.state)
                    .frame(width: layout.logoSize)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                    .onHover { inside in
                        let target = UsageHoverTarget(provider: provider, window: nil)
                        if inside { hover.enter(target) } else { hover.leave(target) }
                    }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func stateSymbol(_ state: UsageStatus.State) -> some View {
        let symbol: String? = switch state {
        case .loading, .ok: nil
        case .signedOut: "person.crop.circle.badge.questionmark"
        case .needsVerification: "checkmark.shield"
        case .failed: "exclamationmark.triangle"
        }
        if let symbol {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(NotchTheme.secondaryText)
        } else {
            ProgressView()
                .controlSize(.mini)
        }
    }
}

/// One window: the percent and the window's icon when there is room
/// (`UsageModuleLayout`), and a bar filled from the bottom.
private struct WindowColumn: View {
    let window: UsageWindow
    let weeklyGoal: WeeklyUsageGoal
    let provider: UsageProvider
    let layout: UsageModuleLayout
    let target: UsageHoverTarget
    let hover: UsageModuleHover

    var body: some View {
        let isHovered = hover.target == target
        let width = layout.columnWidth
        VStack(spacing: 3) {
            if layout.showsNumbers {
                Text("\(Int(window.percent.rounded()))")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(UsageLevel(percent: window.percent).color ?? NotchTheme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: width)
            }
            TimedUsageBar(window: window, weeklyGoal: weeklyGoal, provider: provider, target: target, hover: hover)
                .frame(width: width)
                .frame(maxHeight: .infinity)
            if layout.showsIcons {
                UsageWindowIcon(
                    duration: window.duration,
                    size: min(10, width),
                    color: isHovered ? NotchTheme.primaryText : NotchTheme.secondaryText
                )
            }
        }
        .contentShape(.rect)
        .onHover { inside in
            if inside { hover.enter(target) } else { hover.leave(target) }
        }
    }
}

/// Keep the clock out of the card layout. A bar only ticks at pace, reminder
/// and reset boundaries, and stops ticking when Home is hidden.
private struct TimedUsageBar: View {
    let window: UsageWindow
    let weeklyGoal: WeeklyUsageGoal
    let provider: UsageProvider
    let target: UsageHoverTarget
    let hover: UsageModuleHover
    @Environment(\.notchContentIsVisible) private var isVisible

    private struct Schedule: TimelineSchedule {
        let window: UsageWindow
        let weeklyGoal: WeeklyUsageGoal

        func entries(from startDate: Date, mode: Mode) -> UnfoldFirstSequence<Date> {
            UsagePace.dates(for: window, from: startDate, weeklyGoal: weeklyGoal)
        }
    }

    var body: some View {
        let schedule = Schedule(window: window, weeklyGoal: weeklyGoal)
        TimelineView(NotchTimelineSchedule(schedule, paused: !isVisible)) { context in
            let pace = UsagePace(window: window, now: context.date, weeklyGoal: weeklyGoal)
            VerticalUsageBar(percent: window.percent, provider: provider, pace: pace)
                .overlay {
                    if let pace {
                        GeometryReader { proxy in
                            let band = pace.markerHoverRect(in: proxy.size, verticalBar: true)
                            Color.clear
                                .frame(width: band.width, height: band.height)
                                .contentShape(.rect)
                                .onHover { inside in
                                    if inside && isVisible { hover.enter(target, onMarker: true) }
                                    else { hover.leaveMarker(target) }
                                }
                                .onDisappear { hover.leaveMarker(target) }
                                .position(x: band.midX, y: band.midY)
                        }
                    }
                }
                .accessibilityValue(pace.map { UsageFormat.paceHelp($0) } ?? "")
        }
    }
}

/// A vertical capsule filled from the bottom to `percent` (at most 100): the
/// provider's color, or yellow and red from 70% and 90%.
struct VerticalUsageBar: View {
    let percent: Double
    let provider: UsageProvider
    let pace: UsagePace?

    nonisolated static func fillRect(percent: Double, in size: CGSize) -> CGRect {
        let height = size.height * min(max(percent / 100, 0), 1)
        return CGRect(x: 0, y: size.height - height, width: size.width, height: height)
    }

    var body: some View {
        let style = fill
        Canvas { context, size in
            let capsule = Capsule()
            let track = capsule.path(in: CGRect(origin: .zero, size: size))
            context.fill(track, with: .color(.white.opacity(0.14)))
            let level = Self.fillRect(percent: percent, in: size)
            if !level.isEmpty {
                // Clip only the fill: the marker spans the track even at the rounded ends.
                var fillContext = context
                if level.height < size.width { fillContext.clip(to: track) }
                fillContext.fill(capsule.path(in: level), with: .style(style))
            }
            pace?.drawMarker(in: &context, size: size, verticalBar: true)
        }
    }

    private var fill: AnyShapeStyle {
        if let color = UsageLevel(percent: percent).color { return AnyShapeStyle(color) }
        return NotchTheme.accent(provider.accentColor)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
