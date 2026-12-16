import Foundation
import Observation

/// A cumulative target for the first days of each provider's weekly window.
package struct WeeklyUsageGoal: Codable, Equatable, Sendable {
    package static let daysRange = 1...7
    package static let percentRange = 1...100

    package var isEnabled = false
    package var days = 5
    package var percent = 100

    var isValid: Bool {
        Self.daysRange.contains(days) && Self.percentRange.contains(percent)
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

    public func isShown(_ provider: UsageProvider) -> Bool {
        shownProviders.contains(provider)
    }

    public func setProvider(_ provider: UsageProvider, shown: Bool) {
        guard shown != isShown(provider) else { return }
        shownProviders = UsageProvider.allCases.filter { $0 == provider ? shown : isShown($0) }
    }
}
