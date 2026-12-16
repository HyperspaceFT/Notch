import AppKit
import NotchKit
import SwiftUI
import UsageFeature

/// The Usage pane: per provider a switch for showing it in the Usage tab and
/// Home module, how its last read went, and its sign-in.
struct UsageSettingsView: View {
    let settings: UsageSettings
    let model: UsageModel
    /// Opens (or brings forward) the provider's sign-in window.
    let openSignIn: @MainActor (UsageProvider) -> Void

    var body: some View {
        Form {
            ForEach(UsageProvider.allCases, id: \.self) { provider in
                section(provider, isLast: provider == UsageProvider.allCases.last)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            model.refreshIfNeeded()
        }
    }

    @ViewBuilder
    private func section(_ provider: UsageProvider, isLast: Bool) -> some View {
        let content = Group {
            Toggle(isOn: shownBinding(provider)) {
                Label {
                    Text(localized(en: "Show \(provider.displayName)", zh: "显示 \(provider.displayName)"))
                    Text(statusText(provider))
                } icon: {
                    UsageProviderLogo(provider: provider, size: 16, style: .system)
                }
            }
            .toggleStyle(.switch)
            if settings.isShown(provider) {
                weeklyGoalControls(provider)
            }
            HStack {
                Spacer()
                if provider.usesWebSignIn {
                    Button(localized(en: "Sign Out", zh: "退出登录")) {
                        model.signOut(provider)
                    }
                    .disabled(model.status(of: provider).state == .signedOut)
                    Button(localized(en: "Sign In…", zh: "登录…")) {
                        openSignIn(provider)
                    }
                } else {
                    // Google signs in through the Antigravity app, not Notch.
                    Button(localized(en: "Open Antigravity", zh: "打开 Antigravity")) {
                        NSWorkspace.shared.open(provider.usagePageURL)
                    }
                }
            }
        }
        if isLast {
            Section {
                content
            } footer: {
                Text(localized(
                    en: "Notch reads the internal endpoints the claude.ai, chatgpt.com, and grok.com web pages use for their usage pages. You sign in once in Notch's own sign-in window, and that sign-in stays in Notch's web data on this Mac; Notch does not read your browser's sign-ins. Gemini is different: Notch cannot sign you in to Google (Google blocks embedded browsers), so it reads your Gemini usage by running Antigravity's own command-line tool — which starts no session and spends no quota. Sign in to Antigravity, and Notch picks it up; it changes nothing in the app. These endpoints and tools are undocumented and may stop working at any time. Other third-party sign-ins may not work in the sign-in window either, since pop-ups open in the same view; use an email code or a password.",
                    zh: "Notch 读取 claude.ai、chatgpt.com 和 grok.com 网页版的用量页面所用的内部接口。你只需在 Notch 自己的登录窗口中登录一次，登录状态保存在这台 Mac 上 Notch 的网页数据里；Notch 不会读取浏览器中的登录。Gemini 不同：Notch 无法让你登录 Google（Google 不允许内嵌浏览器），因此它通过运行 Antigravity 自带的命令行工具来读取你的 Gemini 用量——这不会开启会话、也不消耗任何额度。在 Antigravity 中登录后 Notch 便能读取，且不会改动该应用的任何状态。这些接口和工具没有公开文档，随时可能失效。其他第三方登录也可能无法在登录窗口中完成（弹出窗口会在同一视图中打开），请使用邮箱验证码或密码。"
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        } else {
            Section {
                content
            }
        }
    }

    @ViewBuilder
    private func weeklyGoalControls(_ provider: UsageProvider) -> some View {
        let goal = Binding(
            get: { settings[weeklyGoal: provider] },
            set: { settings[weeklyGoal: provider] = $0 }
        )
        Toggle(localized(en: "Weekly usage goal", zh: "每周用量目标"), isOn: goal.isEnabled)
            .toggleStyle(.switch)
        if goal.wrappedValue.isEnabled {
            let days = goal.wrappedValue.days
            Stepper(value: goal.days, in: WeeklyUsageGoal.daysRange) {
                Text(days == 1
                    ? localized(en: "Within 1 day of reset", zh: "每周重置后 1 天内")
                    : localized(en: "Within \(days) days of reset", zh: "每周重置后 \(days) 天内"))
                    .monospacedDigit()
            }
            HStack {
                let range = WeeklyUsageGoal.percentRange
                Slider(value: Binding(
                    get: { Double(goal.wrappedValue.percent) },
                    set: { goal.percent.wrappedValue = Int($0.rounded()) }
                ), in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                    Text(localized(en: "Use", zh: "累计用到"))
                }
                Text("\(goal.wrappedValue.percent)%")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            Text(localized(
                en: "The weekly bar shows today's target. Yellow means you're behind or in the last 24 hours with usage left to reach your goal.",
                zh: "周用量条显示今日累计目标。进度落后，或距截止不足一天仍未达标时，标线变黄。"
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func shownBinding(_ provider: UsageProvider) -> Binding<Bool> {
        Binding(
            get: { settings.isShown(provider) },
            set: { shown in
                // An action on the real usage ends any debug sample.
                model.dropSample()
                settings.setProvider(provider, shown: shown)
                if shown {
                    model.refresh(provider, force: true)
                }
            }
        )
    }

    private func statusText(_ provider: UsageProvider) -> String {
        let status = model.status(of: provider)
        if model.isRefreshing(provider), status.checkedAt == nil {
            return localized(en: "Loading…", zh: "正在读取…")
        }
        // A provider never read and not shown is not being read either.
        if status.checkedAt == nil, !settings.isShown(provider) {
            return localized(en: "Off", zh: "未开启")
        }
        return status.summary
    }
}
