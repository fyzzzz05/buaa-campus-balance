import Foundation
import SwiftUI
import os

enum ChartDisplayMode: String, CaseIterable, Identifiable {
    case bar
    case line

    var id: String { rawValue }
    var title: String { self == .bar ? "柱状" : "折线" }
}

@MainActor
final class AppStore: ObservableObject {
    enum Screen {
        case login
        case dashboard
    }

    // Navigation & view state
    @Published var screen: Screen = .login
    @Published var selectedMetric: MetricKind = .card
    @Published var chartMode: ChartDisplayMode = .bar
    @Published var purposeScope: PurposeScope? = nil
    @Published var selectedDay: String? = nil
    @Published var showRecords: Bool = false
    @Published var showSettingsSheet: Bool = false
    @Published var showSSOSheet: Bool = false
    @Published var keyboardNavigationActive: Bool = false

    // Login state
    @Published var username: String = ""
    @Published var password: String = ""
    @Published var captchaCode: String = ""
    @Published var networkSamePassword: Bool = false
    @Published var autoLogin: Bool = false
    @Published var loginChallenge: LoginChallenge? = nil
    @Published var loadingChallenge: Bool = false
    @Published var loggingIn: Bool = false
    @Published var loginError: String = ""
    @Published var loginInfo: String = ""

    // Dashboard state
    @Published var dashboard: DashboardState = .initial
    @Published var refreshing: Bool = false
    @Published var refreshTrigger: Int = 0
    @Published var statusBanner: String? = nil
    @Published var settings: DormSettings = DormSettings()
    @Published var settingsError: String = ""
    @Published var savingSettings: Bool = false

    private var loginClient: NativeSchoolClient?
    private var activeUser: String?
    private var activeAutoLogin: Bool = false
    private var dashboardActor: NativeDashboard?
    private var refreshGeneration: Int = 0
    private var activeRefreshTask: Task<Void, Never>?
    private var pendingMetricFromURL: MetricKind?
    private let performance = Logger(subsystem: "edu.buaa.campusbalance", category: "performance")

    var hasIncompleteMeters: Bool {
        settings.lighting.isEmpty || settings.air.isEmpty
    }

    var currentMetricState: MetricState {
        dashboard[selectedMetric]
    }

    func bootstrap() {
        Task {
            await tryRestoreAutoLogin()
        }
    }

    func openFromURL(metric: MetricKind) {
        if screen == .dashboard {
            selectMetric(metric, viaKeyboard: false)
        } else {
            pendingMetricFromURL = metric
        }
    }

    func selectMetric(_ metric: MetricKind, viaKeyboard: Bool) {
        keyboardNavigationActive = viaKeyboard
        if selectedMetric != metric {
            purposeScope = nil
            selectedDay = nil
        }
        withAnimation(.spring(response: 0.44, dampingFraction: 0.85)) {
            selectedMetric = metric
        }
    }

    func stepMetric(delta: Int) {
        let all = MetricKind.allCases
        guard let idx = all.firstIndex(of: selectedMetric) else { return }
        let next = all[(idx + delta + all.count) % all.count]
        selectMetric(next, viaKeyboard: true)
    }

    func drillDown(_ item: PurposeItem) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            purposeScope = PurposeScope(
                key: item.key,
                title: item.name,
                remainderSources: item.isRemainder ? item.sources : nil
            )
            selectedDay = nil
        }
    }

    func clearDrillDown() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            purposeScope = nil
            selectedDay = nil
        }
    }

    // MARK: - Saved auto-login restore

    private func tryRestoreAutoLogin() async {
        if let saved = LocalCredentials.activeAccount() {
            username = saved.user
            networkSamePassword = saved.networkSamePassword
            autoLogin = true
            if let savedPassword = try? LocalCredentials.read(user: saved.user) {
                loggingIn = true
                loginInfo = "正在自动登录…"
                let client = NativeSchoolClient()
                do {
                    let session = try await client.login(
                        user: saved.user,
                        password: savedPassword,
                        networkSamePassword: saved.networkSamePassword
                    )
                    loginInfo = ""
                    loggingIn = false
                    await finishLogin(session: session, client: client, remember: true, same: saved.networkSamePassword, password: savedPassword)
                    return
                } catch {
                    loginInfo = ""
                    loggingIn = false
                    if let retry = client.retryLoginChallenge {
                        loginClient = client
                        loginChallenge = retry
                    } else {
                        await preloadLoginChallenge(silent: true)
                    }
                    return
                }
            }
        }
        await preloadLoginChallenge(silent: true)
    }

    // MARK: - Login & CAPTCHA

    func preloadLoginChallenge(silent: Bool = false) async {
        guard !loadingChallenge else { return }
        loadingChallenge = true
        if !silent { loginError = "" }
        defer { loadingChallenge = false }

        let client = NativeSchoolClient()
        do {
            let challenge = try await client.beginLoginChallenge()
            loginClient = client
            loginChallenge = challenge
            captchaCode = ""
        } catch {
            loginClient = nil
            loginChallenge = nil
            if !silent {
                let diagnostic = CampusDiagnostics.report(error, stage: .schoolLogin)
                loginError = diagnostic["message"] as? String ?? "验证码加载失败，请重试"
            }
        }
    }

    func submitPasswordLogin() async {
        guard !loggingIn else { return }
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            loginError = "请输入学号或工号，以及密码。"
            return
        }
        if loginChallenge?.required == true, captchaCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            loginError = "请输入验证码。"
            return
        }

        loggingIn = true
        loginError = ""
        loginInfo = ""
        let submittedPassword = password
        let submittedCaptcha = captchaCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let remember = autoLogin
        let same = networkSamePassword
        let started = Date()

        let client = loginClient ?? NativeSchoolClient()
        loginClient = nil

        do {
            let session = try await client.login(
                user: trimmedUser,
                password: submittedPassword,
                networkSamePassword: same,
                captcha: submittedCaptcha.isEmpty ? nil : submittedCaptcha
            )
            password = ""
            captchaCode = ""
            performance.info("login total ms=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)")
            loggingIn = false
            await finishLogin(session: session, client: client, remember: remember, same: same, password: submittedPassword)
        } catch {
            password = ""
            captchaCode = ""
            loggingIn = false
            let diagnostic = CampusDiagnostics.report(error, stage: .schoolLogin)
            loginError = diagnostic["message"] as? String ?? "登录失败，请重试。"
            if let retry = client.retryLoginChallenge {
                loginClient = client
                loginChallenge = retry
            } else {
                await preloadLoginChallenge(silent: true)
            }
        }
    }

    func completeSSOLogin(cookies: [[String: String]]) async -> Bool {
        let client = NativeSchoolClient()
        do {
            let session = try await client.loginWithCookies(cookies)
            showSSOSheet = false
            password = ""
            captchaCode = ""
            loginError = ""
            await finishLogin(session: session, client: client, remember: false, same: false, password: nil)
            return true
        } catch {
            return false
        }
    }

    private func finishLogin(
        session: NativeSchoolSession,
        client: NativeSchoolClient,
        remember: Bool,
        same: Bool,
        password: String?
    ) async {
        statusBanner = nil
        let resources = Bundle.main.resourceURL
        let widgetAvailable = WidgetSnapshots.isAvailable && resources != nil

        if remember, let password {
            do {
                try LocalCredentials.save(user: session.user, password: password, networkSamePassword: same)
            } catch {
                statusBanner = "无法保存本机凭据，自动重新登录未启用"
            }
        }

        if widgetAvailable, let resources {
            let reuseWidget = await WidgetAgents.isCurrentAsync(
                user: session.user,
                same: same,
                autoRefresh: remember,
                resources: resources
            )
            if !reuseWidget {
                let keepSnapshot = WidgetAgents.ownsSnapshot(user: session.user)
                do {
                    try await WidgetAgents.disableAsync()
                } catch {
                    statusBanner = "小组件后台任务切换失败"
                }
                if !keepSnapshot {
                    try? await WidgetSnapshots.clearAsync()
                }
                do {
                    try await WidgetAgents.enableAsync(
                        user: session.user,
                        networkSamePassword: same,
                        autoRefresh: remember,
                        resources: resources
                    )
                } catch {
                    statusBanner = remember ? "小组件后台更新尚未启用" : "小组件数据桥接尚未启用"
                }
            }
        }

        activeUser = session.user
        activeAutoLogin = remember
        settings = LocalSettings.read(user: session.user)
        dashboardActor = NativeDashboard(client: client, current: session, autoLogin: remember)
        purposeScope = nil
        selectedDay = nil
        showRecords = false

        // Instant first paint from sanitized local cache, then silent live refresh.
        if let cached = DashboardCache.read(user: session.user) {
            dashboard = cached
        } else {
            dashboard = .initial
        }

        if let pending = pendingMetricFromURL {
            selectedMetric = pending
            pendingMetricFromURL = nil
        }

        withAnimation(.easeOut(duration: 0.28)) {
            screen = .dashboard
        }
        await refresh(force: true)
    }

    // MARK: - Refresh & Settings

    func triggerRefresh() {
        Task { await refresh(force: true) }
    }

    func refresh(force: Bool = false) async {
        guard let actor = dashboardActor, let user = activeUser else { return }
        if refreshing {
            if !force { return }
            // Cancel any stuck or slow in-flight refresh so clicking Refresh always responds immediately.
            activeRefreshTask?.cancel()
            activeRefreshTask = nil
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        refreshing = true
        refreshTrigger += 1
        let started = Date()

        let task = Task { [weak self] in
            guard let store = self else { return }
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let card = await actor.loadCard(onBalance: { partial in
                        Task { @MainActor in
                            guard store.refreshGeneration == generation else { return }
                            var merged = partial
                            if merged.history.isEmpty { merged.history = store.dashboard.card.history }
                            if merged.records.isEmpty { merged.records = store.dashboard.card.records }
                            if merged.purposeHistory.isEmpty { merged.purposeHistory = store.dashboard.card.purposeHistory }
                            merged.historySource = merged.historySource ?? store.dashboard.card.historySource
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                                store.dashboard.card = merged
                            }
                        }
                    })
                    await MainActor.run {
                        guard store.refreshGeneration == generation else { return }
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                            store.dashboard.card = card
                        }
                    }
                }
                group.addTask {
                    let net = await actor.loadNet(onBalance: { partial in
                        Task { @MainActor in
                            guard store.refreshGeneration == generation else { return }
                            var merged = partial
                            if merged.history.isEmpty { merged.history = store.dashboard.net.history }
                            if merged.records.isEmpty { merged.records = store.dashboard.net.records }
                            merged.historySource = merged.historySource ?? store.dashboard.net.historySource
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                                store.dashboard.net = merged
                            }
                        }
                    })
                    await MainActor.run {
                        guard store.refreshGeneration == generation else { return }
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                            store.dashboard.net = net
                        }
                    }
                }
                group.addTask {
                    let (lighting, air) = await actor.loadElectricity()
                    await MainActor.run {
                        guard store.refreshGeneration == generation else { return }
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                            store.dashboard.lighting = lighting
                            store.dashboard.air = air
                        }
                    }
                }
            }

            await MainActor.run {
                guard store.refreshGeneration == generation else { return }
                store.dashboard.savedAt = Date()
                DashboardCache.write(user: user, state: store.dashboard)
                store.performance.info("dashboard refresh ms=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)")
                store.refreshing = false
                store.activeRefreshTask = nil
            }

            if WidgetSnapshots.isAvailable {
                let snapshot = await MainActor.run { store.dashboard.toSnapshot() }
                do {
                    try await WidgetSnapshots.publishAsync(snapshot)
                } catch {
                    await MainActor.run {
                        guard store.refreshGeneration == generation else { return }
                        store.statusBanner = "小组件数据共享暂不可用"
                    }
                }
            }
        }
        activeRefreshTask = task
        await task.value
    }

    func openSettings() {
        guard let user = activeUser else { return }
        settings = LocalSettings.read(user: user)
        settingsError = ""
        showSettingsSheet = true
    }

    func saveSettings(_ draft: DormSettings) async {
        guard let user = activeUser else { return }
        savingSettings = true
        settingsError = ""
        defer { savingSettings = false }
        do {
            let saved = try LocalSettings.write(user: user, value: draft)
            settings = saved
            showSettingsSheet = false
            await refresh(force: true)
        } catch {
            settingsError = "请检查宿舍名称和电表号格式。"
        }
    }

    func logout() async {
        let user = activeUser
        let shouldRemoveCredentials = activeAutoLogin

        // Always clear in-memory session & local cache so a flaky launchctl
        // never traps the user inside the logged-in dashboard.
        refreshGeneration += 1
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        refreshing = false
        dashboardActor = nil
        activeUser = nil
        activeAutoLogin = false
        dashboard = .initial
        purposeScope = nil
        selectedDay = nil
        showRecords = false
        statusBanner = nil

        if let user {
            DashboardCache.clear(user: user)
            if shouldRemoveCredentials {
                try? LocalCredentials.remove(user: user)
            }
        }

        var warning = ""
        if WidgetSnapshots.isAvailable {
            do {
                try await WidgetAgents.disableAsync()
                try await WidgetSnapshots.clearAsync()
            } catch {
                warning = "已退出登录，但小组件后台任务清理未完全成功。"
            }
        }

        withAnimation(.easeOut(duration: 0.24)) {
            screen = .login
        }
        loginError = warning
        loginInfo = ""
        await preloadLoginChallenge(silent: true)
    }

    func returnToLoginForReauth() {
        withAnimation(.easeOut(duration: 0.24)) {
            screen = .login
        }
        loginInfo = "请重新验证学校账号以更新数据。"
        Task { await preloadLoginChallenge(silent: true) }
    }
}
