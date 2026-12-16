import AppKit
import NotchKit
import Observation
import SwiftUI
import UsageFeature

@MainActor
@Observable
private final class UsageHourPicker {
    var provider: UsageProvider?
}

/// The Usage pane: per provider a switch for showing it in the Usage tab and
/// Home module, how its last read went, and its sign-in.
struct UsageSettingsView: View {
    let settings: UsageSettings
    let model: UsageModel
    /// Opens (or brings forward) the provider's sign-in window.
    let openSignIn: @MainActor (UsageProvider) -> Void
    @Environment(\.timeZone) private var timeZone
    private let hourPicker = UsageHourPicker()

    private var localCalendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return calendar
    }

    private var dayStyle: Date.FormatStyle {
        let locale = Locale(identifier: Localization.shared.language == .english ? "en_US" : "zh_CN")
        return Date.FormatStyle(locale: locale, calendar: localCalendar, timeZone: timeZone)
            .weekday(.abbreviated).month(.abbreviated).day()
    }

    private func localDateTime(_ date: Date) -> String {
        "\(date.formatted(dayStyle)) \(WeeklyUsageGoal.localTime(date, calendar: localCalendar))"
    }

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
                TimelineView(.everyMinute) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        weeklyGoalControls(provider)
                    }
                }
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
        let goal = settings[weeklyGoal: provider]
        let now = Date()
        let window = model.weeklyWindow(for: provider, now: now)
        let refreshing = model.isRefreshing(provider)
        let canSchedule = window?.resetsAt.map { reset in
            (localCalendar.dateInterval(of: .hour, for: now)?.end ?? .distantFuture) <= reset
        } ?? false
        Toggle(localized(en: "Weekly usage goal", zh: "每周用量目标"), isOn: Binding(
            get: { settings[weeklyGoal: provider].isEnabled },
            set: { enabled in
                if enabled {
                    setDeadline(nil, for: provider)
                } else {
                    settings[weeklyGoal: provider].isEnabled = false
                }
            }
        ))
        .toggleStyle(.switch)
        .disabled(!goal.isEnabled && (!canSchedule || refreshing))
        if goal.isEnabled, let deadline = goal.deadline {
            if let window {
                deadlineControls(provider, window: window, deadline: deadline, now: now)
                    .disabled(refreshing)
            } else {
                LabeledContent(localized(en: "Goal deadline", zh: "目标截止时间")) {
                    Text(localDateTime(deadline))
                }
            }
            HStack {
                let range = WeeklyUsageGoal.percentRange
                Slider(value: Binding(
                    get: { Double(settings[weeklyGoal: provider].percent) },
                    set: { settings[weeklyGoal: provider].percent = Int($0.rounded()) }
                ), in: Double(range.lowerBound)...Double(range.upperBound)) {
                    Text(localized(en: "Use", zh: "累计用到"))
                }
                .disabled(window == nil || deadline <= now)
                Text("\(goal.percent)%")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            if let reset = window?.resetsAt {
                let date = localDateTime(reset)
                Text(localized(
                    en: "The goal starts from your current usage. At local midnight, the daily target adjusts to the quota left. Your weekly limit resets on \(date).",
                    zh: "从设置时的已用量起算，每天本地零点按剩余额度调整当天目标。周额度将在 \(date) 重置。"
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        if !canSchedule {
            Text(window == nil
                ? localized(en: "A current weekly report is required to set a goal.", zh: "读取到本周用量后即可设置目标。")
                : localized(en: "No full hour boundary remains before reset.", zh: "本周重置前已没有可选的整点。"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func setDeadline(_ deadline: Date?, for provider: UsageProvider) {
        let now = Date()
        guard !model.isRefreshing(provider), let window = model.weeklyWindow(for: provider, now: now) else { return }
        var goal = settings[weeklyGoal: provider]
        goal.schedule(with: window, now: now, deadline: deadline, calendar: localCalendar)
        settings[weeklyGoal: provider] = goal
    }

    private func deadlineControls(
        _ provider: UsageProvider, window: UsageWindow, deadline: Date, now: Date
    ) -> some View {
        let calendar = localCalendar
        let hours = WeeklyUsageGoal.hours(for: window, now: now, calendar: calendar)
        let days = Dictionary(grouping: hours) { calendar.startOfDay(for: $0) }
        let selectedDay = calendar.startOfDay(for: deadline)
        let times = days[selectedDay] ?? []
        let isPresented = Binding(
            get: { hourPicker.provider == provider },
            set: { shown in
                if shown { hourPicker.provider = provider }
                else if hourPicker.provider == provider { hourPicker.provider = nil }
            }
        )
        return LabeledContent(localized(en: "Goal deadline", zh: "目标截止时间")) {
            HStack {
                Menu {
                    ForEach(days.keys.sorted(), id: \.self) { day in
                        Button(day.formatted(dayStyle)) {
                            guard let options = days[day], let first = options.first else { return }
                            if day == selectedDay, options.contains(deadline) { return }
                            let hour = calendar.component(.hour, from: deadline)
                            let match = options.first { calendar.component(.hour, from: $0) == hour }
                            setDeadline(match ?? first, for: provider)
                        }
                    }
                } label: {
                    Text(deadline.formatted(dayStyle))
                }
                .disabled(days.isEmpty)
                Button {
                    isPresented.wrappedValue = true
                } label: {
                    HStack(spacing: 5) {
                        Text(WeeklyUsageGoal.localTime(deadline, calendar: calendar))
                        Image(systemName: hourPicker.provider == provider ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                    }
                }
                .disabled(times.isEmpty)
                .accessibilityLabel(localized(en: "Local deadline time", zh: "本地截止时间"))
                .accessibilityValue(WeeklyUsageGoal.localTime(deadline, calendar: calendar))
                .popover(isPresented: isPresented) {
                    hourGrid(times, deadline: deadline, calendar: calendar) { date in
                        isPresented.wrappedValue = false
                        setDeadline(date, for: provider)
                    }
                }
            }
            .fixedSize()
            .monospacedDigit()
        }
    }

    private func hourGrid(
        _ times: [Date], deadline: Date, calendar: Calendar, select: @escaping (Date) -> Void
    ) -> some View {
        let columns = 4
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(localized(en: "Local time", zh: "本地时间")).fontWeight(.medium)
                Spacer()
                Text(calendar.timeZone.identifier)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<((times.count + columns - 1) / columns), id: \.self) { row in
                    GridRow {
                        ForEach(times.dropFirst(row * columns).prefix(columns), id: \.self) { date in
                            let selected = date == deadline
                            Button {
                                select(date)
                            } label: {
                                Text(WeeklyUsageGoal.localTime(date, calendar: calendar))
                                    .monospacedDigit()
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .multilineTextAlignment(.center)
                                    .minimumScaleFactor(0.8)
                                    .frame(width: 56, height: 30)
                                    .foregroundStyle(selected ? Color.white : .primary)
                                    .background(selected ? Color.accentColor : .primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(12)
        .fixedSize()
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
