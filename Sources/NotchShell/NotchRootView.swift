import AppKit
import NotchKit
import NotchUI
import Observation
import SwiftUI

/// Root of the panel: the island, pinned to the top center of the fixed-size panel.
struct NotchRootView: View {
    let model: NotchViewModel
    /// Opens the settings window; the app owns it.
    let openSettings: () -> Void
    /// Shared by an activity's wings and the tabs, for views that fly between
    /// them (`notchMorphHero`).
    @Namespace private var activityMorph
    /// Kept here, for the panel's lifetime, rather than in `@State`, which needs a
    /// macro plugin the Command Line Tools do not ship.
    private let trailingTabRowScroll = TrailingTabRowScroll()

    var body: some View {
        let shape = NotchShape(
            topCornerRadius: model.topCornerRadius,
            bottomCornerRadii: model.bottomCornerRadii
        )
        let state = model.state
        let isExpanded = state == .expanded
        let outlineAnimation = animation(for: state)
        let islandSize = model.islandSize
        let wingsActivity = model.wingsActivity
        let rimActivity = model.rimActivity
        // Shown only while it is the current activity on the closed island; else
        // retracted into its right end.
        let isRimRetracted = isExpanded || rimActivity.map { rim in
            model.currentActivity.map { $0.featureID == rim.featureID && $0.id == rim.id } != true
        } ?? true
        let morph = NotchActivityMorph(
            namespace: activityMorph,
            state: NotchMorphState(
                // Keep the wing as the source until its tab slot exists.
                isExpanded: isExpanded && model.isExpandedContentMounted,
                wingFeatureID: wingsActivity.flatMap { $0.morphsIntoTab ? $0.featureID : nil },
                shownTabID: model.detail == nil ? model.selectedTab?.id : nil
            )
        )

        // The expanded panel is the overlay below, which outlives the state; the
        // activity's wings are the overlay above it.
        Color.clear
        .frame(width: islandSize.width, height: islandSize.height, alignment: .top)
        .overlay(alignment: .top) {
            if model.isExpandedContentMounted {
                ExpandedIslandView(model: model, activityMorph: morph, trailingTabRowScroll: trailingTabRowScroll)
                    // Laid out at the expanded size even while the outline is
                    // smaller, so nothing reflows as the island opens or closes.
                    // Its width follows the selected tab, which opening and
                    // closing leave alone.
                    .frame(width: expandedIslandWidth, height: NotchTheme.expandedSize.height)
                    // Collapsing, and expanding again before that has finished,
                    // turn the content around with the state's animation.
                    .modifier(DropEffect(isDropped: model.isExpandedContentDropped))
                    // While it rises, clicks belong to the collapsed island.
                    .allowsHitTesting(model.isExpanded)
                    // Mounted raised and unmounted out of sight.
                    .transition(.identity)
                    .onAppear {
                        // The first drop sets off after the outline and trails it.
                        withAnimation(NotchTheme.expandDropAnimation.delay(model.remainingDropDelay())) {
                            model.expandedContentDidAppear()
                        }
                    }
            } else if isExpanded {
                // Wait for the moving frame to grow past even a hovered band.
                // The probe disappears as soon as the content is mounted.
                let closedHeight = model.geometry.notchRect.height + NotchTheme.hoverGrowth.height
                    + NotchTheme.activityRimThickness
                Color.clear
                    .allowsHitTesting(false)
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.size.height > closedHeight || proxy.size.height >= NotchTheme.expandedSize.height
                    } action: { started in
                        if started { mountContent() }
                    }
                    .task {
                        // If layout reports no intermediate size, still have
                        // the cards ready for their scheduled drop.
                        try? await Task.sleep(for: .seconds(model.remainingDropDelay()))
                        guard !Task.isCancelled else { return }
                        mountContent()
                    }
            }
        }
        // The band, over the expanded panel and kept while it is open (retracted),
        // so it moves with the outline as the island opens and closes.
        .overlay(alignment: .top) {
            if let activity = rimActivity, let rim = activity.rim {
                ActivityRimView(
                    rim: rim,
                    isRetracted: isRimRetracted,
                    outlineAnimation: outlineAnimation,
                    topCornerRadius: model.topCornerRadius,
                    bottomCornerRadii: model.bottomCornerRadii
                )
                // Clicks go to the island beneath, which expands.
                .allowsHitTesting(false)
                .id("\(activity.featureID).\(activity.id)")
                .transition(.blurReplace)
            }
        }
        // Over the expanded panel and outside its drop, so heroes kept while it
        // opens fly above it without rising, blurring, or fading with it; still
        // inside the outline's clip.
        .overlay(alignment: .top) {
            if let activity = wingsActivity {
                ActivityWingsView(
                    activity: activity,
                    notchSize: model.geometry.notchRect.size,
                    earInset: model.topCornerRadius,
                    islandOffset: model.islandOffset
                )
                .environment(\.notchIsHovered, model.isHovered)
                .environment(\.notchActivityMorph, morph)
                .allowsHitTesting(!isExpanded || model.isExpandedContentMounted)
                // A new activity replaces the old one with a blur instead of a cut.
                .id("\(activity.featureID).\(activity.id)")
                .transition(.blurReplace)
            }
        }
        .background {
            shape.fill(NotchTheme.islandColor)
            // Under the content: it lights the island, not the cards on it.
            // Mounted only while it shows, so its minute timer and blurs do not
            // redraw the collapsed or hovered island.
            if isExpanded && NotchAppearance.shared.isLightAndColorEnabled {
                IslandGlow(topCornerRadius: model.topCornerRadius, bottomCornerRadius: model.bottomCornerRadius)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(shape)
        // Cast by the outline alone, under the island, not by the content: on
        // macOS 26 a shadow derived from the content was partly erased and then
        // cut off as the glow, clock, or glass redrew.
        .background {
            // The hovered ring casts a lighter, tighter shadow than the expanded panel.
            shape
                .fill(NotchTheme.islandColor)
                .shadow(
                    color: .black.opacity(isExpanded ? 0.5 : model.isHovered ? 0.35 : 0),
                    radius: isExpanded ? NotchTheme.expandedShadowRadius : 8,
                    y: isExpanded ? NotchTheme.expandedShadowOffset : 4
                )
        }
        // The whole outline takes clicks, including the empty collapsed body.
        // The panel only passes them on while the island is hovered or expanded.
        .contentShape(shape)
        .gesture(
            TapGesture().onEnded {
                withAnimation(NotchTheme.expandAnimation) {
                    model.setExpanded(true)
                }
            },
            // Expanded: clicks belong to the controls inside.
            including: isExpanded ? .subviews : .all
        )
        .contextMenu {
            // Read inside the menu's builder, so the entries follow the features'
            // state and the interface language.
            let groups = model.menuGroups
            ForEach(groups.indices, id: \.self) { index in
                if index > 0 {
                    Divider()
                }
                FeatureMenuEntries(items: groups[index])
            }
            if !groups.isEmpty {
                Divider()
            }
            Button(localized(en: "Settings…", zh: "设置…"), systemImage: "gearshape", action: openSettings)
            Divider()
            Button(localized(en: "Quit", zh: "退出"), systemImage: "power") {
                NSApp.terminate(nil)
            }
        }
        // Off the notch's center while the current activity's wings are unequal,
        // so the notch stays between them; the animations below carry the move.
        .offset(x: model.islandOffset)
        // State changes take priority over simultaneous hover, activity and
        // width changes. Later card mounts do not change the outline state.
        .transaction(value: state) { transaction in
            transaction.animation = outlineAnimation
        }
        .animation(NotchTheme.activityAnimation, value: model.currentActivity.map(ActivityLayoutKey.init))
        .animation(model.isHovered ? NotchTheme.hoverAnimation : NotchTheme.collapseAnimation, value: model.isHovered)
        // A tab switch animates the width with its own transaction; this covers
        // the selected tab asking for another width, e.g. Home gaining a module
        // in the settings window while the island is open.
        .animation(NotchTheme.tabSwitchAnimation, value: model.expandedBodyWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The panel overlaps the notch; without this SwiftUI would push content below it.
        .ignoresSafeArea()
    }

    private func mountContent() {
        // Only a hero flying from the wing needs to animate the slot change.
        withAnimation(model.wingsActivity == nil ? nil : NotchTheme.expandAnimation) {
            model.mountExpandedContent()
        }
    }

    /// Frame width of the expanded island, ears included, at the selected tab's width.
    private var expandedIslandWidth: CGFloat {
        NotchShape.frameWidth(bodyWidth: model.expandedBodyWidth, topCornerRadius: NotchTheme.expandedTopRadius)
    }

    private func animation(for state: NotchViewModel.State) -> Animation {
        switch state {
        case .expanded: NotchTheme.expandAnimation
        case .collapsed: NotchTheme.collapseAnimation
        case .activity: NotchTheme.activityAnimation
        }
    }
}

/// What the island's activity animation follows: which activity is current, and
/// its wings' widths, which also change when an activity is presented again under
/// its id (a notification with shorter text replacing one still showing).
private struct ActivityLayoutKey: Equatable {
    let id: String
    let leadingWingWidth: CGFloat
    let trailingWingWidth: CGFloat

    @MainActor
    init(_ activity: NotchActivity) {
        id = "\(activity.featureID).\(activity.id)"
        let wings = NotchViewModel.wingWidths(of: activity)
        leadingWingWidth = wings.leading
        trailingWingWidth = wings.trailing
    }
}

/// Entries a feature adds to the right-click menu, submenus drawn recursively.
private struct FeatureMenuEntries: View {
    let items: [NotchMenuItem]

    var body: some View {
        ForEach(items.indices, id: \.self) { index in
            FeatureMenuEntry(item: items[index])
        }
    }
}

private struct FeatureMenuEntry: View {
    let item: NotchMenuItem

    var body: some View {
        switch item.kind {
        case .action(let action):
            if let symbol = item.symbol {
                Button(item.title, systemImage: symbol, action: action)
            } else {
                Button(item.title, action: action)
            }
        case .submenu(let items):
            Menu {
                FeatureMenuEntries(items: items)
            } label: {
                if let symbol = item.symbol {
                    Label(item.title, systemImage: symbol)
                } else {
                    Text(item.title)
                }
            }
        case .divider:
            Divider()
        }
    }
}

/// The expanded content in place, or raised into the notch: shifted up, narrowed
/// toward the top, blurred, and faded. The island's outline clips it, so dropping
/// looks like falling out of the notch, and rising like retracting into it.
private struct DropEffect: ViewModifier {
    let isDropped: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isDropped ? 1 : 0.94, anchor: .top)
            .offset(y: isDropped ? 0 : -NotchTheme.expandDropDistance)
            .blur(radius: isDropped ? 0 : 6)
            .opacity(isDropped ? 1 : 0)
    }
}

/// The expanded island's edge, lit by the sky (`SkyLight`): a soft halo for the
/// sun along the sides and bottom, and one for the moon along the top. The
/// island's clip keeps only the part of each halo inside the edge.
private struct IslandGlow: View {
    let topCornerRadius: CGFloat
    let bottomCornerRadius: CGFloat

    /// Where the sun's path meets the moon's on either side, as a share of the
    /// island's height: below the tab buttons.
    private static let horizon: CGFloat = 0.3

    /// A halo's layers, widest and faintest first; stacked, they fade out along
    /// and away from the edge. `spread` is a share of the path on either side of
    /// the halo's position; it and `lineWidth` scale with the halo's size.
    private static let layers: [(spread: Double, lineWidth: CGFloat, blur: CGFloat, opacity: Double)] = [
        (0.16, 56, 36, 0.3),
        (0.07, 36, 22, 0.3),
    ]

    var body: some View {
        // Redrawn every minute; the light moves too little in a minute to see a step.
        TimelineView(.everyMinute) { context in
            let light = SkyLight.at(context.date, sunTimes: Daylight.shared.sunTimes)
            ZStack {
                halo(light.sun, along: .lower)
                halo(light.moon, along: .upper)
            }
            // New sun times ease in rather than jump.
            .animation(.smooth(duration: 1), value: light)
        }
    }

    @ViewBuilder
    private func halo(_ halo: SkyLight.Halo, along arc: NotchEdge.Arc) -> some View {
        if halo.strength > 0 {
            let edge = NotchEdge(
                arc: arc,
                topCornerRadius: topCornerRadius,
                bottomCornerRadius: bottomCornerRadius,
                horizon: Self.horizon
            )
            let color = Color(halo.color)
            ZStack {
                ForEach(Self.layers.indices, id: \.self) { index in
                    let layer = Self.layers[index]
                    let spread = layer.spread * halo.size
                    edge
                        .trim(
                            from: min(max(halo.position - spread, 0), 1),
                            to: min(max(halo.position + spread, 0), 1)
                        )
                        .stroke(
                            color,
                            style: StrokeStyle(lineWidth: layer.lineWidth * CGFloat(halo.size), lineCap: .round)
                        )
                        .blur(radius: layer.blur)
                        .opacity(layer.opacity * halo.strength)
                }
            }
        }
    }
}

private extension Color {
    init(_ rgb: SkyLight.RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// Leading and trailing activity content on either side of the hardware notch.
private struct ActivityWingsView: View {
    let activity: NotchActivity
    let notchSize: CGSize
    let earInset: CGFloat
    /// The island's own offset from the notch's center (`NotchViewModel.islandOffset`).
    let islandOffset: CGFloat

    var body: some View {
        let wings = NotchViewModel.wingWidths(of: activity)
        HStack(spacing: 0) {
            activity.leading
                .frame(width: wings.leading, alignment: .center)
            // Nothing is visible behind the camera housing. Never hit, either:
            // wings kept over the open panel sit where its tab buttons are.
            Color.clear
                .frame(width: notchSize.width)
                .allowsHitTesting(false)
            activity.trailing
                .frame(width: wings.trailing, alignment: .center)
        }
        .frame(height: notchSize.height)
        .foregroundStyle(NotchTheme.primaryText)
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, earInset)
        // Unequal wings, centered on the island, put the gap off the notch by half
        // their difference; the island's own offset makes up for that while it is
        // theirs, and this the rest (over the open panel, which is centered).
        .offset(x: (wings.trailing - wings.leading) / 2 - islandOffset)
    }
}

/// An activity's band of light (`NotchActivityRim`): the lower arc of the island's
/// outline, just inside the edge and following its current corners, showing the
/// rim's fraction of it. Redrawn on every whole second, each step easing linearly
/// over the second toward where the band will be at its end, so the band retracts
/// smoothly; steps too small to see are drawn without animation, so a long timer
/// does not keep the island redrawing at display rate. The island's clip keeps
/// the glow inside.
///
/// Retracted, the band shrinks into its right end, just below the right ear, as
/// it does over time, and fades as it gets there; the outline's own animation
/// (opening, closing, another activity's wings) carries the move.
private struct ActivityRimView: View {
    let rim: NotchActivityRim
    let isRetracted: Bool
    let outlineAnimation: Animation
    let topCornerRadius: CGFloat
    let bottomCornerRadii: CGSize

    private static let lineWidth: CGFloat = 3
    /// The least change in the band's length, in points, that a step animates.
    private static let animatedStep: CGFloat = 1
    /// Retracting, the band fades late, near its end, where its round cap would
    /// otherwise stay as a dot; returning, it shows at once.
    private static let retractFade = Animation.easeIn(duration: 0.3)
    private static let returnFade = Animation.easeOut(duration: 0.12)
    /// Ticks on whole seconds whenever the view appears, so redraws that are not
    /// ticks (a hover changing the corners) see the same date and the same fraction.
    private static let schedule = PeriodicTimelineSchedule(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)

    var body: some View {
        // Insetting the path by half the stroke keeps the whole band inside the
        // outline; the corners shrink by as much, so they stay concentric with it.
        let inset = Self.lineWidth / 2
        let edge = NotchEdge(
            arc: .lower,
            topCornerRadius: topCornerRadius,
            bottomCornerRadii: CGSize(
                width: max(bottomCornerRadii.width - inset, 0),
                height: max(bottomCornerRadii.height - inset, 0)
            ),
            horizon: 0
        )
        GeometryReader { proxy in
            TimelineView(NotchTimelineSchedule(Self.schedule, paused: isRetracted)) { context in
                // Aimed at the end of the second this tick starts, which the step
                // reaches as the next tick arrives.
                let fraction = clamped(rim.fraction(context.date.addingTimeInterval(1)))
                let previous = clamped(rim.fraction(context.date))
                // About the arc's length: down both sides and across the bottom.
                let arcLength = proxy.size.height * 2 + proxy.size.width
                let animates = abs(fraction - previous) * arcLength >= Self.animatedStep
                let band = edge.trim(from: isRetracted ? 1 : 1 - fraction, to: 1)
                ZStack {
                    if NotchAppearance.shared.isLightAndColorEnabled {
                        band
                            .stroke(rim.color, style: StrokeStyle(lineWidth: Self.lineWidth * 3, lineCap: .round))
                            .blur(radius: 6)
                            .opacity(0.6)
                    }
                    band
                        .stroke(rim.color, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                }
                .padding(.horizontal, inset)
                .padding(.bottom, inset)
                .animation(isRetracted ? Self.retractFade : Self.returnFade) {
                    $0.opacity(isRetracted ? 0 : 1)
                }
                .opacity(rim.isDimmed() ? 0.45 : 1)
                // Resuming can change the fraction in the same update. The band
                // must return with the outline rather than take a whole tick.
                .animation(outlineAnimation, value: isRetracted)
                .animation(animates ? .linear(duration: 1) : nil, value: fraction)
            }
        }
    }

    private func clamped(_ fraction: Double) -> Double {
        min(max(fraction, 0), 1)
    }
}

/// The expanded panel: a header row with tab buttons, and the selected feature's
/// view below; or, with a detail, that view alone below an empty header band.
/// Quitting lives in the island's right-click menu.
private struct ExpandedIslandView: View {
    let model: NotchViewModel
    /// Set on every tab's content, so a tab can leave its places to the heroes
    /// that fly in from an activity's wings.
    let activityMorph: NotchActivityMorph
    let trailingTabRowScroll: TrailingTabRowScroll
    /// Shared by the tab buttons and the selection highlight that slides between them.
    @Namespace private var tabSelection
    /// Shared by the views in different tabs that grow into one another (`notchTabMorph`).
    @Namespace private var tabMorph

    /// The most right-side tab buttons the open row shows at once; it scrolls
    /// sideways to the others. At the standard width, more would reach under the
    /// hardware notch, which hides the leftmost one's selection.
    static let maximumVisibleTrailingTabs = 4
    private static let tabButtonSpacing: CGFloat = 6
    /// Room around the right-side buttons inside the row's clip, so it never cuts
    /// into a button at rest or into the selection's glass.
    private static let trailingRowMargin: CGFloat = 8
    /// Between the right-side buttons and the scroll indicator below them.
    private static let scrollIndicatorGap: CGFloat = 4
    /// The right-side row's clip, against which its buttons fade.
    nonisolated private static let trailingRowSpace = "trailingTabRow"

    /// Visible tabs in header order, left to right.
    private var orderedTabs: [NotchViewModel.Tab] {
        let tabs = model.visibleTabs
        return tabs.filter { $0.placement == .leading } + tabs.filter { $0.placement == .trailing }
    }

    var body: some View {
        VStack(spacing: 10) {
            if let detail = model.detail {
                // Keeps the detail clear of the hardware notch, where the tab buttons would be.
                Color.clear
                    .frame(height: headerHeight)
                detail.content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // A new detail replaces the old one's views rather than updating them.
                    .id(detail.sequence)
            } else {
                header
                    .environment(\.notchContentIsVisible, model.isExpanded)
                content
            }
        }
        .foregroundStyle(NotchTheme.primaryText)
        // The expanded radius, not the current one: the content stays on screen
        // while the island collapses.
        .padding(.horizontal, NotchTheme.expandedTopRadius + NotchTheme.contentPadding)
        .padding(.bottom, NotchTheme.contentPadding)
        // Also catches a tab's availability putting another tab in the selected
        // one's place, which leaves `selectedTabID` alone.
        .onChange(of: model.selectedTab?.id) {
            model.shownTabDidChange()
        }
    }

    /// Sits in the same band as the hardware notch, so the tab buttons stay clear
    /// of it: leading tabs to its left, trailing tabs to its right. The trailing
    /// tabs are one button at the header's right end (`trailingRepresentative`),
    /// spread into a row to its left while the pointer is on it, which shows at
    /// most `maximumVisibleTrailingTabs` of them and scrolls to the rest.
    private var header: some View {
        HStack(spacing: 0) {
            tabButtons(model.visibleTabs.filter { $0.placement == .leading })
            Spacer(minLength: model.geometry.notchRect.width)
            trailingTabGroup
        }
        .frame(height: headerHeight)
    }

    /// The buttons in a row clipped to `maximumVisibleTrailingTabs` of them and
    /// aligned on its right end, as before the clip: opening still only adds
    /// buttons to the left of the representative. With more buttons than it shows,
    /// the row moves by `trailingTabRowScroll`'s offset, and the indicator below
    /// shows that it scrolls and where it is.
    private var trailingTabGroup: some View {
        let isOpen = model.isTrailingTabGroupOpen
        let tabs = isOpen ? model.trailingTabRow : model.trailingRepresentative.map { [$0] } ?? []
        let visibleCount = min(tabs.count, Self.maximumVisibleTrailingTabs)
        let slot = TabButton.size + Self.tabButtonSpacing
        let range = CGFloat(tabs.count - visibleCount) * slot
        let margin = Self.trailingRowMargin
        let scroll = trailingTabRowScroll
        return ScrolledTrailingRow(scroll: scroll, range: range) {
            tabButtons(
                tabs,
                transition: .opacity.combined(with: .scale(scale: 0.6, anchor: .trailing)),
                fadeMargin: margin
            )
            .padding(margin)
        }
        // Wider than this, the row overflows to the left, under the clip.
        .frame(
            width: Self.rowWidth(buttons: visibleCount) + margin * 2,
            height: TabButton.size + margin * 2,
            alignment: .trailing
        )
        .coordinateSpace(.named(Self.trailingRowSpace))
        .clipped()
        // The clip alone leaves the hidden buttons hit-testable past it.
        .contentShape(.rect)
        // Laid out as the buttons alone, so they keep their places in the header.
        .padding(-margin)
        .overlay(alignment: .bottom) {
            if range > 0 {
                TrailingRowScrollIndicator(
                    scroll: scroll,
                    range: range,
                    visibleShare: CGFloat(visibleCount) / CGFloat(tabs.count)
                )
                .offset(y: Self.scrollIndicatorGap + TrailingRowScrollIndicator.height)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .onHover { hovered in
            model.setTrailingTabGroupHovered(hovered)
            scroll.setPointerOnRow(hovered)
        }
        // The island collapsed under the pointer, so no hover exit will come.
        .onDisappear { scroll.setPointerOnRow(false) }
        .onChange(of: range, initial: true) {
            scroll.setRange(range, slot: slot)
        }
        // Without overshoot either way, so the opening row never reaches past its
        // last visible button; with the hover's bounce it swung out too far.
        .animation(NotchTheme.collapseAnimation, value: isOpen)
    }

    /// Width of `buttons` tab buttons side by side.
    private static func rowWidth(buttons: Int) -> CGFloat {
        guard buttons > 0 else { return 0 }
        return CGFloat(buttons) * TabButton.size + CGFloat(buttons - 1) * tabButtonSpacing
    }

    private var headerHeight: CGFloat {
        max(model.geometry.notchRect.height, 30)
    }

    /// One side's buttons. Only the selected button has a glass background: one
    /// view per side that slides between that side's buttons, and fades out on one
    /// side and in on the other when the selection crosses the notch.
    /// `transition` brings buttons in and out as the right-side row opens and closes.
    /// With `fadeMargin`, the buttons are in the right-side row's clip
    /// (`trailingRowSpace`), which has that much room inside its edges.
    private func tabButtons(
        _ tabs: [NotchViewModel.Tab],
        transition: AnyTransition = .opacity,
        fadeMargin: CGFloat? = nil
    ) -> some View {
        let selectedID = model.selectedTab?.id
        return HStack(spacing: Self.tabButtonSpacing) {
            ForEach(tabs) { tab in
                TabButton(
                    symbol: tab.symbol(),
                    icon: tab.icon,
                    isSelected: tab.id == selectedID,
                    help: tab.title()
                ) {
                    withAnimation(NotchTheme.tabSwitchAnimation) {
                        model.selectedTabID = tab.id
                    }
                }
                // In the right-side row, a button shrinks and fades by how far it
                // is past the clip's room at either end: hidden ones, and ones
                // sliding out while the row scrolls, opens, or closes.
                .visualEffect { content, proxy in
                    var amount: CGFloat = 0
                    if let fadeMargin, let clip = proxy.bounds(of: .named(Self.trailingRowSpace)) {
                        let inside = clip.insetBy(dx: fadeMargin, dy: 0)
                        let outside = max(inside.minX, proxy.size.width - inside.maxX, 0)
                        amount = min(outside / max(proxy.size.width, 1), 1)
                    }
                    return content
                        .opacity(1 - amount * 0.7)
                        .scaleEffect(1 - amount * 0.3)
                }
                .matchedGeometryEffect(id: tab.id, in: tabSelection)
                .transition(transition)
            }
        }
        // Not inside a GlassEffectContainer: there this glass was drawn over the icons.
        .background {
            if let selectedID, tabs.contains(where: { $0.id == selectedID }) {
                Color.clear
                    .glassEffect(.regular.tint(.white.opacity(0.18)), in: .circle)
                    .matchedGeometryEffect(id: selectedID, in: tabSelection, isSource: false)
                    .transition(.opacity)
            }
        }
    }

    /// Keep the sliding containers in place, but only load a tab's content on
    /// first selection or when an activity needs its morph destination. Visited
    /// views stay mounted so a switch can slide them back or reverse a morph.
    @ViewBuilder
    private var content: some View {
        let tabs = orderedTabs
        if tabs.isEmpty {
            Text(localized(en: "Nothing to show", zh: "没有可显示的内容"))
                .font(.system(size: 12))
                .foregroundStyle(NotchTheme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let selectedID = model.selectedTab?.id
            let selectedIndex = tabs.firstIndex { $0.id == selectedID } ?? 0
            let shownID = tabs[selectedIndex].id
            let wingFeatureID = activityMorph.state.wingFeatureID
            ZStack {
                ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                    let isSelected = index == selectedIndex
                    // The slot follows the outline, but each page stays centered
                    // at its own width. A wider outgoing page cannot stretch the
                    // incoming one or push the header out of place.
                    Color.clear.overlay {
                        if model.shouldMountTab(tab.id, selectedID: shownID, wingFeatureID: wingFeatureID) {
                            tab.content
                                .frame(width: tab.contentWidth)
                                .environment(\.notchContentIsVisible, isSelected && model.isExpanded)
                                .environment(
                                    \.notchTabMorph,
                                    NotchTabMorph(namespace: tabMorph, tabID: tab.id, shownTabID: shownID)
                                )
                                .environment(\.notchActivityMorph, activityMorph)
                                .transition(.identity)
                                .onAppear { model.tabDidAppear(tab.id) }
                        }
                    }
                    .offset(x: CGFloat((index - selectedIndex).signum()) * NotchTheme.tabSwitchOffset)
                    .opacity(isSelected ? 1 : 0)
                    .blur(radius: isSelected ? 0 : 3)
                    // Hidden tabs must not take clicks or drops meant for the visible one.
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A tab's icon: the feature's own view when it draws one, else its symbol. It
/// draws no background of its own; the selected tab's glass highlight belongs to
/// the header.
private struct TabButton: View {
    let symbol: String
    let icon: AnyView?
    let isSelected: Bool
    let help: String
    let action: () -> Void

    /// Width and height, which the selection's glass circle takes too.
    static let size: CGFloat = 28

    var body: some View {
        Button(action: action) {
            Group {
                if let icon {
                    icon.environment(\.notchTabIsSelected, isSelected)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? NotchTheme.primaryText : NotchTheme.secondaryText)
                }
            }
            .frame(width: Self.size, height: Self.size)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// How far the header's right-side row is scrolled, and the scroll input that
/// moves it: while the pointer is on the row, the panel's scroll events go to it.
/// - Two-finger scrolling on a trackpad moves the row with the fingers, and its
///   momentum carries it on; it comes to rest on a whole button once momentum
///   stops, or when the fingers lift without any.
/// - A mouse's wheel, which reports no phases, moves it a button per notch.
@MainActor
@Observable
final class TrailingTabRowScroll {
    /// How far the row is moved right from its right end, in points, bringing the
    /// buttons on its left into view: 0 there, at most `range`.
    private(set) var offset: CGFloat = 0
    /// How far the row can move: the width of the buttons it does not show.
    @ObservationIgnored private var range: CGFloat = 0
    /// One button and the gap after it: a wheel notch's step, and where the row rests.
    @ObservationIgnored private var slot: CGFloat = 1
    @ObservationIgnored private var monitor: Any?
    /// Settles a scroll whose fingers lifted, unless momentum begins first.
    @ObservationIgnored private var pendingSettle: Task<Void, Never>?
    /// How long after the fingers lift to wait for momentum to begin; it follows
    /// the lift within a frame or two.
    private static let momentumGrace: Duration = .milliseconds(70)
    private static let settleAnimation = Animation.smooth(duration: 0.25)

    isolated deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        pendingSettle?.cancel()
    }

    /// Called by the row whenever its buttons change. A folded row has nothing to
    /// scroll, so it opens again on its right end.
    func setRange(_ range: CGFloat, slot: CGFloat) {
        self.range = max(range, 0)
        self.slot = max(slot, 1)
        offset = min(offset, self.range)
    }

    /// Takes the panel's scroll events while the pointer is on the row. A scroll
    /// still under way when it leaves comes to rest at once.
    func setPointerOnRow(_ isOn: Bool) {
        if isOn {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                let input = ScrollInput(event)
                let isTaken = MainActor.assumeIsolated { self?.take(input) ?? false }
                return isTaken ? nil : event
            }
        } else {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            if pendingSettle != nil || offset != restingOffset(near: offset) {
                settle()
            }
        }
    }

    /// Whether the event was the row's: the panel's, while the row scrolls.
    private func take(_ input: ScrollInput) -> Bool {
        guard input.isInPanel, range > 0 else { return false }
        if input.isWheel {
            // A notch that would move content right or down brings the buttons on
            // the left, as the trackpad does when the fingers move right.
            let delta = abs(input.deltaX) > abs(input.deltaY) ? input.deltaX : input.deltaY
            if delta != 0 {
                withAnimation(Self.settleAnimation) {
                    offset = restingOffset(near: offset + (delta > 0 ? slot : -slot))
                }
            }
            return true
        }
        // Only the horizontal part: a mostly vertical swipe barely moves it.
        if input.deltaX != 0 {
            offset = min(max(offset + input.deltaX, 0), range)
        }
        // Momentum carries the row on from where it is, and it settles where the
        // momentum ends. Fingers that lift settle it only when no momentum begins
        // within `momentumGrace`.
        pendingSettle?.cancel()
        pendingSettle = nil
        if input.isCancelled || input.didMomentumEnd {
            settle()
        } else if input.didFingersLift {
            pendingSettle = Task { [weak self] in
                try? await Task.sleep(for: Self.momentumGrace)
                guard !Task.isCancelled, let self else { return }
                self.settle()
            }
        }
        return true
    }

    private func settle() {
        pendingSettle?.cancel()
        pendingSettle = nil
        withAnimation(Self.settleAnimation) {
            offset = restingOffset(near: offset)
        }
    }

    /// The whole-button offset nearest `offset`, within the row's range.
    private func restingOffset(near offset: CGFloat) -> CGFloat {
        min(max((offset / slot).rounded() * slot, 0), range)
    }
}

/// What the row reads from a scroll event, taken out of the event so it can
/// cross into the main actor's code.
private struct ScrollInput: Sendable {
    let isInPanel: Bool
    let isWheel: Bool
    let deltaX: CGFloat
    let deltaY: CGFloat
    let didFingersLift: Bool
    let didMomentumEnd: Bool
    let isCancelled: Bool

    init(_ event: NSEvent) {
        isInPanel = event.window is NotchPanel
        isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        // A wheel's deltas are in lines; only its direction counts.
        deltaX = event.scrollingDeltaX
        deltaY = event.scrollingDeltaY
        didFingersLift = event.phase.contains(.ended)
        didMomentumEnd = event.momentumPhase.contains(.ended)
        isCancelled = event.phase.contains(.cancelled) || event.momentumPhase.contains(.cancelled)
    }
}

/// Moves the right-side row's buttons by its scroll offset, kept within `range`
/// so a folding row moves back to its right end along with the fold. A view of
/// its own, so a scroll redraws the row alone.
private struct ScrolledTrailingRow<Content: View>: View {
    let scroll: TrailingTabRowScroll
    let range: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content.offset(x: min(scroll.offset, range))
    }
}

/// Under the right-side row while it has more buttons than it shows: a short
/// track with a thumb as long as the share of the buttons in view, which moves
/// along with the scroll as a scroll bar's would. Faint, so it reads as a hint
/// rather than a control.
private struct TrailingRowScrollIndicator: View {
    let scroll: TrailingTabRowScroll
    /// How far the row can scroll, above 0.
    let range: CGFloat
    /// The share of the row's buttons in view, below 1.
    let visibleShare: CGFloat

    static let height: CGFloat = 3
    private static let trackWidth: CGFloat = 32

    var body: some View {
        let thumbWidth = Self.trackWidth * visibleShare
        // 0 with the row at its left end, 1 at its right end, as the thumb sits.
        let fraction = 1 - min(scroll.offset, range) / range
        Capsule()
            .fill(Color.white.opacity(0.15))
            .frame(width: Self.trackWidth, height: Self.height)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(NotchTheme.secondaryText)
                    .frame(width: thumbWidth)
                    .offset(x: (Self.trackWidth - thumbWidth) * fraction)
            }
    }
}
