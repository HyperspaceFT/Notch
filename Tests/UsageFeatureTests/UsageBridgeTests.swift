import Foundation
import Testing
@testable import UsageFeature

@MainActor
struct UsageBridgeTests {
    @Test func bridgeSharesTheSameTargetsAndOnlyDisplayFields() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let report = UsageSample.report(for: .claude, now: now)
        let status = UsageStatus(state: .ok, report: report, checkedAt: now)
        let weekly = report.windows[1]
        var goal = WeeklyUsageGoal()
        goal.schedule(with: weekly, now: now)
        let shared = try #require(SharedUsageReport(status: status, provider: .claude, goal: goal, now: now))
        let pace = try #require(UsagePace(window: weekly, now: now, weeklyGoal: goal))
        #expect(shared.windows.map(\.label) == ["5 小时", "每周"])
        #expect(shared.windows[1].pace?.target == pace.target)
        #expect(shared.windows[1].pace?.deadline == goal.deadline)
        #expect(shared.windows[1].pace?.validUntil == pace.validUntil)
        #expect(shared.windows[1].scoped.first?.label == "Fable")
        #expect(shared.windows[1].resetsAt == weekly.resetsAt)
        #expect(shared.windows[1].percent == weekly.percent)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let json = try JSONSerialization.jsonObject(with: encoder.encode(shared))
        let fields = try #require(json as? [String: Any])
        #expect(Set(fields.keys) == ["plan", "checkedAt", "windows"])
        #expect(fields["checkedAt"] as? Double == now.timeIntervalSince1970 * 1000)
    }

    @Test func noStaleOrFailedReportsCrossTheBridge() {
        let now = Date()
        let report = UsageSample.report(for: .codex, now: now)
        var status = UsageStatus(state: .ok, report: report, checkedAt: now - 300)
        func snapshot() -> SharedUsageReport? {
            SharedUsageReport(status: status, provider: .codex, goal: WeeklyUsageGoal(), now: now)
        }
        #expect(snapshot() == nil)
        status.checkedAt = now
        status.state = .loading
        #expect(snapshot() == nil)
        status.state = .failed(.network)
        #expect(snapshot() == nil)
        status.state = .ok
        status.report?.windows[0].resetsAt = now
        #expect(snapshot() == nil)
    }

    @Test func disabledAndSampleProvidersNeverStartARequest() async throws {
        let suite = "UsageBridgeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = UsageSettings(defaults: defaults)
        let model = UsageModel(settings: settings, webSession: UsageWebSession(defaults: defaults))
        let disabled = await model.sharedUsage(for: .codex)
        #expect(disabled == nil)
        settings.setProvider(.codex, shown: true)
        model.showSample(.reports(now: Date()))
        let sample = await model.sharedUsage(for: .codex)
        #expect(sample == nil)
        #expect(model.refreshing.isEmpty)
        model.dropSample()
        let now = Date()
        model.applyRefresh(.success(UsageSample.report(for: .codex, now: now)), for: .codex, now: now)
        let live = await model.sharedUsage(for: .codex)
        #expect(live?.checkedAt == now)
        #expect(model.refreshing.isEmpty)
    }
}
