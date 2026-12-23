import Foundation

actor NativeDashboard {
    private var client: NativeSchoolClient
    private var current: NativeSchoolSession
    private let autoLogin: Bool
    private var renewalTask: Task<(NativeSchoolClient, NativeSchoolSession), Error>?
    private let passwordProvider: @Sendable (String) throws -> String
    private let clientFactory: @Sendable () -> NativeSchoolClient

    init(
        client: NativeSchoolClient,
        current: NativeSchoolSession,
        autoLogin: Bool,
        passwordProvider: @escaping @Sendable (String) throws -> String = { try LocalCredentials.read(user: $0) },
        clientFactory: @escaping @Sendable () -> NativeSchoolClient = { NativeSchoolClient() }
    ) {
        self.client = client
        self.current = current
        self.autoLogin = autoLogin
        self.passwordProvider = passwordProvider
        self.clientFactory = clientFactory
    }

    // Coalesce concurrent re-authentication attempts across parallel card/net
    // refreshes so Swift actor reentrancy never causes duplicate logins or races.
    private func renewSession() async throws {
        if let existing = renewalTask {
            _ = try await existing.value
            return
        }
        let user = current.user
        let samePassword = current.networkDigest != nil
        let provider = passwordProvider
        let factory = clientFactory
        let task = Task<(NativeSchoolClient, NativeSchoolSession), Error> {
            let password: String
            do {
                password = try provider(user)
            } catch {
                throw CampusIssue(code: .keychain, stage: .autoLogin)
            }
            let nextClient = factory()
            let renewed = try await nextClient.login(user: user, password: password, networkSamePassword: samePassword)
            return (nextClient, renewed)
        }
        renewalTask = task
        defer { renewalTask = nil }
        let (nextClient, renewed) = try await task.value
        self.client = nextClient
        self.current = renewed
    }

    private func fetchCard(balanceOnly: Bool, onBalance: (@Sendable (MetricState) -> Void)? = nil) async throws -> MetricState {
        let activeClient = client
        let activeSession = current
        let (value, number) = try await activeClient.cardBalanceAndNumber(activeSession)
        let now = Date()
        var state = MetricState(
            status: .ok,
            value: value,
            unit: "元",
            note: "当前余额",
            history: [],
            records: [],
            purposeHistory: [],
            historyNote: nil,
            historySource: nil,
            updatedAt: now
        )
        if balanceOnly { return state }
        onBalance?(state)
        do {
            let history = try await activeClient.cardHistory(user: number)
            state.history = history.history
            state.records = history.records
            state.purposeHistory = history.purposeHistory
            state.historyNote = "校园卡消费 · 元"
            state.historySource = "transactions"
        } catch {
            if error is CancellationError { throw error }
            let diagnostic = CampusDiagnostics.report(error, stage: .cardHistory)
            if let fallback = try? CardFallback.capture(value: value, user: activeSession.user) {
                state.history = fallback.history
                state.records = fallback.records
                state.historyNote = "余额减少估算 · " + (diagnostic["message"] as? String ?? "消费流水查询失败")
                state.historySource = "fallback"
            } else {
                state.historyNote = diagnostic["message"] as? String
            }
        }
        return state
    }

    private func fetchNetwork(balanceOnly: Bool, onBalance: (@Sendable (MetricState) -> Void)? = nil) async throws -> MetricState {
        let activeClient = client
        let activeSession = current
        let quota = try await activeClient.networkBalance(activeSession)
        let now = Date()
        var state = MetricState(
            status: .ok,
            value: quota.free + quota.paid,
            unit: "GB",
            note: String(format: "本期已用 %.2f GB", quota.used),
            history: [],
            records: [],
            purposeHistory: [],
            historyNote: nil,
            historySource: nil,
            updatedAt: now
        )
        if balanceOnly { return state }
        onBalance?(state)
        do {
            let history = try await activeClient.networkHistory()
            state.history = history.history
            state.records = history.records
            state.historyNote = "按学校结算日 · GB"
            state.historySource = "settlement"
        } catch {
            if error is CancellationError { throw error }
            let diagnostic = CampusDiagnostics.report(error, stage: .networkHistory)
            state.historyNote = diagnostic["message"] as? String
        }
        return state
    }

    func loadCard(balanceOnly: Bool = false, onBalance: (@Sendable (MetricState) -> Void)? = nil) async -> MetricState {
        do {
            return try await fetchCard(balanceOnly: balanceOnly, onBalance: onBalance)
        } catch {
            if error is CancellationError { return .loading(for: .card) }
            guard CampusDiagnostics.issue(error).code == .loginRequired else {
                let diagnostic = CampusDiagnostics.report(error, stage: .cardBalance)
                return .unavailable(for: .card, note: diagnostic["message"] as? String ?? "查询失败")
            }
            guard autoLogin else {
                let diagnostic = CampusDiagnostics.report(error, stage: .cardBalance)
                return .unavailable(for: .card, note: diagnostic["message"] as? String ?? "请重新登录", status: .loginRequired)
            }
            do {
                try await renewSession()
            } catch {
                let issue = CampusDiagnostics.issue(error)
                let stage: CampusDiagnostics.Stage = issue.code == .keychain ? .autoLogin : .schoolLogin
                let diagnostic = CampusDiagnostics.report(error, stage: stage)
                return .unavailable(for: .card, note: diagnostic["message"] as? String ?? "请重新登录", status: .loginRequired)
            }
            do {
                return try await fetchCard(balanceOnly: balanceOnly, onBalance: onBalance)
            } catch {
                let isLogin = CampusDiagnostics.issue(error).code == .loginRequired
                let diagnostic = CampusDiagnostics.report(error, stage: .cardBalance)
                return .unavailable(
                    for: .card,
                    note: diagnostic["message"] as? String ?? "查询失败",
                    status: isLogin ? .loginRequired : .unavailable
                )
            }
        }
    }

    func loadNet(balanceOnly: Bool = false, onBalance: (@Sendable (MetricState) -> Void)? = nil) async -> MetricState {
        do {
            return try await fetchNetwork(balanceOnly: balanceOnly, onBalance: onBalance)
        } catch {
            if error is CancellationError { return .loading(for: .net) }
            let issue = CampusDiagnostics.issue(error)
            if issue.code == .loginRequired && autoLogin {
                do {
                    try await renewSession()
                    return try await fetchNetwork(balanceOnly: balanceOnly, onBalance: onBalance)
                } catch {
                    let retryIssue = CampusDiagnostics.issue(error)
                    let diagnostic = CampusDiagnostics.report(error, stage: .networkBalance)
                    return .unavailable(
                        for: .net,
                        note: diagnostic["message"] as? String ?? "查询失败",
                        status: retryIssue.code == .loginRequired ? .loginRequired : .unavailable
                    )
                }
            }
            let diagnostic = CampusDiagnostics.report(error, stage: .networkBalance)
            return .unavailable(
                for: .net,
                note: diagnostic["message"] as? String ?? "查询失败",
                status: issue.code == .loginRequired ? .loginRequired : .unavailable
            )
        }
    }

    func loadElectricity(balanceOnly: Bool = false) async -> (lighting: MetricState, air: MetricState) {
        let user = current.user
        let settings = LocalSettings.read(user: user)
        async let lightingRequest = capture {
            settings.lighting.isEmpty ? nil : try await Electricity.fetchMeter(id: settings.lighting, kind: "lighting")
        }
        async let airRequest = capture {
            settings.air.isEmpty ? nil : try await Electricity.fetchMeter(id: settings.air, kind: "air")
        }
        let (lightingLoaded, airLoaded) = await (lightingRequest, airRequest)

        let now = Date()
        func resolve(kind: MetricKind, key: String, id: String, loaded: Result<ElectricityReading?, Error>) -> MetricState {
            guard !id.isEmpty else {
                return .unavailable(for: kind, note: "请先设置宿舍电表")
            }
            switch loaded {
            case .success(let live?):
                // Always capture today's meter balance into the local ledger (even during
                // background balanceOnly refreshes) so daily usage charts stay continuous.
                let localResult = (try? ElectricityFallback.capture(
                    kind: key,
                    meterId: id,
                    value: live.value,
                    day: live.cutoffDay,
                    user: user,
                    now: now
                )) ?? (balanceOnly ? nil : ElectricityFallback.read(kind: key, meterId: id, user: user, now: now))
                let history = balanceOnly ? [] : (localResult?.history ?? [])
                let hasValues = history.contains { $0.value != nil }
                return MetricState(
                    status: .ok,
                    value: live.value,
                    unit: "元",
                    note: live.note,
                    history: history,
                    records: balanceOnly ? [] : (localResult?.records ?? []),
                    purposeHistory: [],
                    historyNote: hasValues ? "余额减少估算 · 元" : "本机已记录今日余额，次日起显示消耗趋势",
                    historySource: hasValues ? "local" : nil,
                    updatedAt: now
                )
            case .failure(let error):
                let diagnostic = CampusDiagnostics.report(error, stage: key == "air" ? .airMeter : .lightingMeter)
                return .unavailable(for: kind, note: diagnostic["message"] as? String ?? "电表查询失败")
            case .success(nil):
                let diagnostic = CampusDiagnostics.describe(CampusIssue(code: .invalidResponse), stage: key == "air" ? .airMeter : .lightingMeter)
                return .unavailable(for: kind, note: diagnostic["message"] as? String ?? "电表查询失败")
            }
        }

        let lighting = resolve(kind: .lighting, key: "lighting", id: settings.lighting, loaded: lightingLoaded)
        let air = resolve(kind: .air, key: "air", id: settings.air, loaded: airLoaded)
        return (lighting, air)
    }

    func loadAll(balanceOnly: Bool = false) async -> DashboardState {
        async let power = loadElectricity(balanceOnly: balanceOnly)
        async let card = loadCard(balanceOnly: balanceOnly)
        async let net = loadNet(balanceOnly: balanceOnly)
        let (cardState, netState, electricityState) = await (card, net, power)
        return DashboardState(
            card: cardState,
            net: netState,
            lighting: electricityState.lighting,
            air: electricityState.air,
            savedAt: Date()
        )
    }

    func refresh(balanceOnly: Bool = false) async -> NativeDashboardSnapshot {
        await loadAll(balanceOnly: balanceOnly).toSnapshot()
    }

    private func capture<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await operation()) } catch { return .failure(error) }
    }
}
