import SwiftUI

private struct NotchTabIsSelectedKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

private struct NotchContentIsVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Hidden tabs stay mounted for transitions. Pause their view work, including
    /// Home modules, without pausing independent views such as the header icons.
    package var notchContentIsVisible: Bool {
        get { self[NotchContentIsVisibleKey.self] }
        set { self[NotchContentIsVisibleKey.self] = newValue }
    }

    /// Whether the tab whose button draws this view is the selected one. The shell
    /// sets it on a tab button's custom icon (`NotchFeature.makeTabIcon`), so the icon
    /// can take the colors the symbol buttons take: primary text when selected,
    /// secondary otherwise; `false` everywhere else.
    public var notchTabIsSelected: Bool {
        get { self[NotchTabIsSelectedKey.self] }
        set { self[NotchTabIsSelectedKey.self] = newValue }
    }
}
