import Foundation

private final class TestRunner {
    private(set) var passed = 0
    private(set) var failures: [String] = []

    func check(_ condition: Bool, _ message: String) {
        if condition {
            passed += 1
        } else {
            failures.append(message)
            fputs("FAIL: \(message)\n", stderr)
        }
    }

    func expectThrows(_ message: String, _ block: () throws -> Void) {
        do {
            try block()
            failures.append(message)
            fputs("FAIL (did not throw): \(message)\n", stderr)
        } catch {
            passed += 1
        }
    }

    func finish() {
        print("Native core tests: \(passed) passed, \(failures.count) failed")
        if !failures.isEmpty { exit(1) }
    }
}

final class MeterTestProtocol: URLProtocol {
    static var schemes: [String] = []
    static var secureFailure = NSURLErrorCannotConnectToHost
    static var fixture = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.schemes.append(url.scheme!)
        if url.scheme == "https" {
            client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: Self.secureFailure))
        } else {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.fixture.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

final class ConcurrentReauthProtocol: URLProtocol {
    static let lock = NSLock()
    static var loginCount = 0
    static var authenticated = false

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        loginCount = 0
        authenticated = false
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200
        var finalURL = url
        var contentType = "application/json"
        var body = Data()

        Self.lock.lock()
        let isAuthed = Self.authenticated
        Self.lock.unlock()

        if url.host == "www.cc-pay.cn" && url.path == "/login" {
            finalURL = URL(string: "https://sso.buaa.edu.cn/login?service=test")!
            contentType = "text/html"
            body = Data("<form id='loginForm' action='/login'><input name='execution' value='e1'><input name='_eventId' value='submit'></form>".utf8)
        } else if url.host == "sso.buaa.edu.cn" && request.httpMethod == "POST" {
            Thread.sleep(forTimeInterval: 0.08)
            Self.lock.lock()
            Self.loginCount += 1
            Self.authenticated = true
            Self.lock.unlock()
            finalURL = URL(string: "https://www.cc-pay.cn/done")!
            contentType = "text/html"
            body = Data("ok".utf8)
        } else if url.host == "www.cc-pay.cn" && url.path == "/api/user" {
            body = Data(#"{"success":true,"data":{"account":"u1"}}"#.utf8)
        } else if url.host == "www.cc-pay.cn" && url.path == "/api/campus_cards" {
            if !isAuthed {
                status = 401
            } else {
                body = Data(#"{"success":true,"data":[{"stuNo":"20260001"}]}"#.utf8)
            }
        } else if url.host == "www.cc-pay.cn" && url.path == "/api/campus_card/balance" {
            body = Data(#"{"success":true,"data":{"balance":88.5}}"#.utf8)
        } else if url.host == "zfw.buaa.edu.cn" && url.path == "/home" {
            if !isAuthed {
                finalURL = URL(string: "https://zfw.buaa.edu.cn/login")!
                contentType = "text/html"
                body = Data("<form id='login-form'></form>".utf8)
            } else {
                contentType = "text/html"
                body = Data("<table><tr><th>已用流量</th><th>免费流量剩余</th><th>计费流量剩余</th></tr><tr><td>10.0G</td><td>20.0G</td><td>5.0G</td></tr></table>".utf8)
            }
        } else if url.host == "zfw.buaa.edu.cn" && url.path == "/site/sso" {
            contentType = "text/html"
            body = Data("sso".utf8)
        }

        let response = HTTPURLResponse(url: finalURL, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
enum NativeCoreTests {
    static func main() async throws {
        let t = TestRunner()

        // 1. Card & network history accumulators
        let day = "2026-10-28"
        var card = CardTradeAccumulator(days: [day])
        let complete = try card.appendPage(["success": true, "data": ["data": [
            ["date": day + " 12:00:00", "amount": -1733, "merName": "食堂"],
            ["date": day + " 13:00:00", "amount": 5000],
            ["date": day + " 14:00:00", "amount": -260],
        ], "count": 3]])
        t.check(complete, "card completion")
        t.check(card.result().history[0].value == 19.93, "card consumption excludes top-ups")
        t.check(card.result().records.count == 2, "card records")
        t.check(card.result().purposeHistory[0].categories["food:食堂"] == 17.33, "canteen subtotal")
        t.check(card.result().purposeHistory[0].categories["other"] == 2.6, "unknown merchant is other")

        var categorized = CardTradeAccumulator(days: [day, "2026-10-29"])
        _ = try categorized.appendPage(["success": true, "data": ["data": [
            ["date": day + " 12:00:00", "amount": -1400, "merName": "沙河东区第三食堂"],
            ["date": day + " 12:30:00", "amount": -1300, "merName": "北区学生第六食堂"],
            ["date": day + " 17:00:00", "amount": -1600, "merName": "沙河东区第三食堂"],
            ["date": day + " 19:00:00", "amount": -1000, "merName": "车载POS"],
            ["date": day + " 21:00:00", "amount": -61, "merName": "沙河浴室"],
            ["date": day + " 22:00:00", "amount": 5000, "merName": "航财通转账充值"],
            ["date": "2026-10-30 12:00:00", "amount": -100, "merName": "食堂"],
        ], "count": 7]])
        let categories = categorized.result().purposeHistory[0].categories
        t.check(categories["food:沙河东区第三食堂"] == 30 && categories["food:北区学生第六食堂"] == 13, "canteens remain distinct and aggregate repeat purchases")
        t.check(categories["bus"] == 10 && categories["bath"] == 0.61, "school bus and bath merchant classification")
        t.check(abs(categories.values.reduce(0, +) - categorized.result().history[0].value!) < 0.000001, "purpose totals reconcile with daily spending")
        t.check(categorized.result().purposeHistory[1].categories.isEmpty && categorized.result().history[1].value == 0, "zero-spending day preserved")
        t.check(CardPurpose.classify("某超市") == "shop" && CardPurpose.classify("文印中心") == "print", "other known purposes")

        // 2. PurposeAnalysis UI aggregation & drill-down
        let cardMetric = MetricState(
            status: .ok, value: 100, unit: "元", note: "当前余额",
            history: categorized.result().history,
            records: categorized.result().records,
            purposeHistory: categorized.result().purposeHistory,
            historyNote: "校园卡消费 · 元", historySource: "transactions", updatedAt: Date()
        )
        let topSeries = PurposeAnalysis.build(metric: .card, state: cardMetric, scope: nil)
        t.check(topSeries.items.first?.key == "food" && topSeries.items.first?.canDrillDown == true, "food category aggregates multiple canteens and allows drill-down")
        t.check(abs((topSeries.items.first?.total ?? 0) - 43.0) < 0.001, "food total sums all canteens")
        let foodDrill = PurposeAnalysis.build(metric: .card, state: cardMetric, scope: PurposeScope(key: "food", title: "餐饮", remainderSources: nil))
        t.check(foodDrill.items.count == 2 && foodDrill.items[0].name == "东区三食堂" && foodDrill.items[1].name == "北区六食堂", "canteen names shortened cleanly on drill-down")
        t.check(PurposeAnalysis.niceMax(0) == 1 && PurposeAnalysis.niceMax(35) == 40, "niceMax rounding")

        var noCount = CardTradeAccumulator(days: [day])
        t.check((try noCount.appendPage(["success": true, "data": ["data": [["date": day + " 12:00:00", "amount": -100]], "count": 0]])), "zero count with rows")
        var incomplete = CardTradeAccumulator(days: [day])
        t.expectThrows("expected incomplete page error") {
            _ = try incomplete.appendPage(["success": true, "data": ["data": [], "count": 3]])
        }
        var network = NetworkHistoryAccumulator(days: [day])
        t.check((try network.appendPage(total: 2, rows: [(date: day + " 04:30:00", bytes: 1_073_741_824)])) == false, "network pagination")
        t.check((try network.appendPage(total: 2, rows: [(date: day + " 05:30:00", bytes: 2_147_483_648)])), "network completed")
        t.check(network.result().history[0].value == 3, "network total")

        // 3. Redirect policy
        let source = URL(string: "https://sso.buaa.edu.cn/login")!
        var request = URLRequest(url: source)
        request.httpMethod = "POST"
        request.httpBody = Data("synthetic".utf8)
        let forbidden = URLRequest(url: URL(string: "https://example.com/")!)
        let differentSchool = URLRequest(url: URL(string: "https://www.cc-pay.cn/")!)
        let sameSchool = URLRequest(url: URL(string: "https://sso.buaa.edu.cn/next")!)
        let redirect = HTTPURLResponse(url: source, statusCode: 307, httpVersion: nil, headerFields: nil)!
        t.check(!SchoolRedirectPolicy.redirectAllowed(from: request, response: redirect, to: forbidden), "reject unrelated host")
        t.check(!SchoolRedirectPolicy.redirectAllowed(from: request, response: redirect, to: differentSchool), "reject credential body redirect")
        t.check(SchoolRedirectPolicy.redirectAllowed(from: request, response: redirect, to: sameSchool), "allow same host")
        t.check(!SchoolRedirectPolicy.allowed(URL(string: "http://sso.buaa.edu.cn/")!), "reject cleartext")
        t.check(!SchoolRedirectPolicy.allowed(URL(string: "https://sso.buaa.edu.cn:443/")!), "reject explicit ports")

        // 4. School HTML parsing
        let html = "<table><thead><tr><th>已用流量</th><th>免费流量剩余</th><th>计费流量剩余</th></tr></thead><tbody><tr><td>35.774G</td><td>34.226G</td><td>40.000G</td></tr></tbody></table>"
        t.check((try SchoolHTML.quota(html)) == NetworkQuota(free: 34.226, paid: 40, used: 35.774), "network quota")
        let exhaustedQuotaHTML = "<table><tr><th>已用流量</th><th>免费流量剩余(不含套餐)</th><th>计费流量剩余(不含套餐)</th></tr><tr><td>70.000G</td><td>0byte</td><td>40.000G</td></tr></table>"
        t.check((try SchoolHTML.quota(exhaustedQuotaHTML)) == NetworkQuota(free: 0, paid: 40, used: 70), "exhausted free quota in bytes")
        for unit in ["B", "byte", "BYTES"] {
            let byteQuotaHTML = exhaustedQuotaHTML.replacingOccurrences(of: "0byte", with: "1073741824 " + unit)
            t.check((try SchoolHTML.quota(byteQuotaHTML)) == NetworkQuota(free: 1, paid: 40, used: 70), "byte quota converted to GB (\(unit))")
        }
        t.expectThrows("should reject missing quota table") { _ = try SchoolHTML.quota("登录 免费流量剩余") }
        let form = try SchoolHTML.loginForm("<form id='loginForm' action='login'><input name='execution' value='flow'><input name='type' value='username_password'></form>", at: URL(string: "https://sso.buaa.edu.cn/login")!)
        let captchaHTML = "<form id='loginForm' action='/login'><input name='execution' value='flow'><input name='captcha'></form><script>config.captcha = { id: 'school-captcha-id' };</script>"
        let captchaForm = try SchoolHTML.loginForm(captchaHTML, at: source)
        t.check(captchaForm.captchaId == "school-captcha-id", "parse CAS CAPTCHA config without executing scripts")
        let hiddenCaptcha = try SchoolHTML.loginForm("<form id='loginForm' action='/login'><input name='execution' value='flow'><input name='captchaId' value='hidden-captcha'></form>", at: source)
        t.check(hiddenCaptcha.captchaId == "hidden-captcha", "parse hidden CAPTCHA id")
        t.check(form.captchaId == nil, "login without CAPTCHA remains supported")
        t.expectThrows("missing CAPTCHA id accepted") {
            _ = try SchoolHTML.loginForm("<form id='loginForm' action='/login'><input name='execution' value='flow'><input name='captcha'></form>", at: source)
        }
        t.check(form.fields["execution"] == "flow" && form.action.host == "sso.buaa.edu.cn", "login form fields and host")
        t.check(SchoolHTML.loginIssue("<div id='errorDiv'><p>Invalid credentials: secret-account</p></div>", status: 401)?.code == .credentialsRejected, "school credential rejection")
        t.check(SchoolHTML.loginIssue("<div id='errorDiv'><p>请输入验证码</p></div>", status: 401)?.code == .verificationRequired, "school captcha requirement")
        t.check(SchoolHTML.loginIssue("<div id='errorDiv'><p>Account locked</p></div>", status: 200)?.code == .verificationRequired, "school account lock")
        t.check(SchoolHTML.loginIssue("<form id='loginForm'></form>", status: 200)?.code == .loginRejected, "submission returning login form")
        t.check(SchoolHTML.loginIssue("Unauthorized", status: 401)?.code == .loginRejected, "opaque school rejection")
        t.check(SchoolHTML.loginIssue("<html>Welcome</html>", status: 200) == nil, "successful login response")
        let rejected = CampusDiagnostics.describe(SchoolHTML.loginIssue("<div id='errorDiv'><p>Invalid credentials: secret-account</p></div>", status: 401)!, stage: .schoolLogin)
        t.check(!String(describing: rejected).contains("secret-account"), "school errors are sanitized")

        let pageHTML = "<div class='summary'>第1-1条，共2条数据.</div><table><thead><tr><th>总流量</th></tr></thead><tbody><tr><td>start</td><td>2026-10-28 04:30:00(虚拟下线)</td><td>mac</td><td>ip</td><td>1,073,741,824</td><td>G</td></tr></tbody></table>"
        let parsedPage = try SchoolHTML.networkPage(pageHTML)
        t.check(parsedPage.total == 2 && parsedPage.rows.count == 1 && parsedPage.rows[0].bytes == 1_073_741_824, "network history page")
        t.check(NativeSchoolClient.recentDays(count: 14).count == 14, "recent days")

        // 5. Electricity meter parsing & local ElectricityFallback
        let meterHTML = "<p>购电表号:123</p><p>地址:某楼[照明]</p><p>电价:0.5</p><p>截止 2026/10/27</p><svg id='canvas1'><text><tspan>20</tspan></text></svg>"
        t.check((try Electricity.meter(meterHTML, id: "123", kind: "lighting")).value == 10, "live meter balance")
        t.expectThrows("wrong meter kind accepted") { _ = try Electricity.meter(meterHTML, id: "123", kind: "air") }

        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        let fmt = ISO8601DateFormatter()
        let fixedNow = fmt.date(from: "2026-10-28T12:00:00+08:00")!
        _ = try ElectricityFallback.capture(kind: "lighting", meterId: "123", value: 30.0, day: "2026-10-26", user: "testuser", home: tempHome, now: fixedNow)
        _ = try ElectricityFallback.capture(kind: "lighting", meterId: "123", value: 27.5, day: "2026-10-27", user: "testuser", home: tempHome, now: fixedNow)
        let localElec = try ElectricityFallback.capture(kind: "lighting", meterId: "123", value: 50.0, day: "2026-10-28", user: "testuser", home: tempHome, now: fixedNow)
        let usage27 = localElec.history.first(where: { $0.date == "2026-10-27" })?.value
        let usage28 = localElec.history.first(where: { $0.date == "2026-10-28" })?.value
        t.check(usage27 == 2.5 && usage28 == nil, "local electricity fallback computes drop and ignores recharge")
        // Switching meter id resets ledger so two meters are never subtracted
        let swappedElec = try ElectricityFallback.capture(kind: "lighting", meterId: "999", value: 12.0, day: "2026-10-28", user: "testuser", home: tempHome, now: fixedNow)
        t.check(swappedElec.history.allSatisfy { $0.value == nil }, "switching meter resets local electricity ledger")

        // 6. Local settings & DashboardCache
        let settings = DormSettings(dorm: "某楼", lighting: "123", air: "456")
        _ = try LocalSettings.write(user: "testuser", value: settings, home: tempHome)
        t.check(LocalSettings.read(user: "testuser", home: tempHome) == settings, "settings round trip")
        t.check(LocalSettings.read(user: "other", home: tempHome) != settings, "account isolation")
        t.expectThrows("invalid meter accepted") { try DormSettings(dorm: "", lighting: "../../bad", air: "").validate() }

        // Local encrypted credentials (no macOS Keychain prompts)
        try LocalCredentials.save(user: "testuser", password: "my+secret#password", networkSamePassword: true, home: tempHome)
        t.check((try LocalCredentials.read(user: "testuser", home: tempHome)) == "my+secret#password", "local credentials round trip")
        t.check(LocalCredentials.activeAccount(home: tempHome) == LocalCredentials.AutoLoginAccount(user: "testuser", networkSamePassword: true), "auto-login metadata stored")
        let encBytes = try Data(contentsOf: LocalCredentials.credentialFile(user: "testuser", home: tempHome))
        t.check(!String(decoding: encBytes, as: UTF8.self).contains("my+secret#password"), "credentials never written in plaintext")
        let encPerms = try FileManager.default.attributesOfItem(atPath: LocalCredentials.credentialFile(user: "testuser", home: tempHome).path)[.posixPermissions] as? NSNumber
        t.check(encPerms?.intValue == 0o600, "local credentials private permissions")
        try LocalCredentials.remove(user: "testuser", home: tempHome)
        t.expectThrows("removed credentials unreadable") { _ = try LocalCredentials.read(user: "testuser", home: tempHome) }
        t.check(LocalCredentials.activeAccount(home: tempHome) == nil, "auto-login metadata removed on logout")

        var cacheState = DashboardState.initial
        cacheState.card = cardMetric
        DashboardCache.write(user: "testuser", state: cacheState, home: tempHome)
        let cached = DashboardCache.read(user: "testuser", home: tempHome)
        t.check(cached?.card.value == 100 && DashboardCache.read(user: "other", home: tempHome) == nil, "dashboard cache round trip and account isolation")
        let cachePerms = try FileManager.default.attributesOfItem(atPath: DashboardCache.file(user: "testuser", home: tempHome).path)[.posixPermissions] as? NSNumber
        t.check(cachePerms?.intValue == 0o600, "dashboard cache private permissions")
        DashboardCache.clear(user: "testuser", home: tempHome)
        t.check(DashboardCache.read(user: "testuser", home: tempHome) == nil, "dashboard cache cleared on logout")

        // 7. WidgetAgents matching & snapshot ownership
        let resource = tempHome.appendingPathComponent("widget-resources")
        try FileManager.default.createDirectory(at: resource, withIntermediateDirectories: true)
        let tokenPath = resource.appendingPathComponent("widget-token")
        try Data(String(repeating: "a", count: 64).utf8).write(to: tokenPath)
        let refresh: [String: Any] = ["ProgramArguments": [resource.appendingPathComponent("CampusWidgetRefresh").path], "EnvironmentVariables": ["CAMPUS_WIDGET_HELPER": resource.appendingPathComponent("CampusWidgetSnapshot").path], "RunAtLoad": true, "StartCalendarInterval": WidgetAgents.refreshSchedule]
        let bridge: [String: Any] = ["ProgramArguments": [resource.appendingPathComponent("CampusWidgetBridge").path, resource.appendingPathComponent("widget-token").path], "RunAtLoad": true, "KeepAlive": true]
        let jobConfig: [String: Any] = ["user": "testuser", "networkSamePassword": true, "autoRefresh": true, "widgetBuild": WidgetAgents.buildIdentity(resources: resource)!]
        let readOnlyConfig: [String: Any] = ["user": "testuser", "networkSamePassword": false, "autoRefresh": false, "widgetBuild": WidgetAgents.buildIdentity(resources: resource)!]
        let accountFile = tempHome.appendingPathComponent("widget-account.json")
        try JSONSerialization.data(withJSONObject: jobConfig).write(to: accountFile)
        t.check(WidgetAgents.ownsSnapshot(user: "testuser", accountFile: accountFile), "keep snapshot when replacing same account agents")
        t.check(!WidgetAgents.ownsSnapshot(user: "other", accountFile: accountFile), "discard snapshot when changing accounts")
        t.check(WidgetAgents.matches(configValue: jobConfig, refresh: refresh, bridge: bridge, user: "testuser", same: true, autoRefresh: true, resources: resource), "reuse matching agents")
        t.check(WidgetAgents.matches(configValue: readOnlyConfig, refresh: nil, bridge: bridge, user: "testuser", same: false, autoRefresh: false, resources: resource), "reuse read-only widget bridge without auto-refresh")
        t.check(!WidgetAgents.matches(configValue: readOnlyConfig, refresh: refresh, bridge: bridge, user: "testuser", same: false, autoRefresh: false, resources: resource), "read-only mode must not keep scheduled refresh plist")
        t.check(!WidgetAgents.matches(configValue: jobConfig, refresh: refresh, bridge: bridge, user: "other", same: true, autoRefresh: true, resources: resource), "different account must not reuse")
        t.check(!WidgetAgents.matches(configValue: jobConfig, refresh: refresh, bridge: bridge, user: "testuser", same: false, autoRefresh: true, resources: resource), "different network policy must not reuse")
        try Data(String(repeating: "b", count: 64).utf8).write(to: tokenPath)
        t.check(!WidgetAgents.matches(configValue: jobConfig, refresh: refresh, bridge: bridge, user: "testuser", same: true, autoRefresh: true, resources: resource), "in-place update restarts agents for new widget token")

        // 8. Concurrent re-authentication coalescing in NativeDashboard
        ConcurrentReauthProtocol.reset()
        let makeReauthClient: @Sendable () -> NativeSchoolClient = {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [ConcurrentReauthProtocol.self]
            return NativeSchoolClient(http: SchoolHTTP(configuration: cfg))
        }
        let dashboard = NativeDashboard(
            client: makeReauthClient(),
            current: NativeSchoolSession(user: "testuser", networkDigest: "deadbeef"),
            autoLogin: true,
            passwordProvider: { _ in "secret" },
            clientFactory: makeReauthClient
        )
        async let cardRenew = dashboard.loadCard(balanceOnly: true)
        async let netRenew = dashboard.loadNet(balanceOnly: true)
        let (cState, nState) = await (cardRenew, netRenew)
        t.check(cState.status == .ok && cState.value == 88.5, "card succeeds after coalesced auto-reauth")
        t.check(nState.status == .ok && nState.value == 25.0, "network succeeds after coalesced auto-reauth")
        t.check(ConcurrentReauthProtocol.loginCount == 1, "concurrent card and net reauth share a single login")

        // 9. Diagnostics categorization & privacy
        for (urlCode, expected) in [(NSURLErrorTimedOut, "TIMEOUT"), (NSURLErrorCannotConnectToHost, "CONNECTION_FAILED"), (NSURLErrorCannotFindHost, "DNS_FAILED"), (NSURLErrorServerCertificateUntrusted, "TLS_FAILED")] {
            let error = NSError(domain: NSURLErrorDomain, code: urlCode, userInfo: [NSLocalizedDescriptionKey: "secret-password-cookie", NSURLErrorFailingURLErrorKey: URL(string: "https://zfw.buaa.edu.cn/site/sso?data=secret")!])
            let diagnostic = CampusDiagnostics.describe(error, stage: .networkAuth)
            t.check(diagnostic["code"] as? String == expected, "native transport error category \(expected)")
            let encoded = String(data: try JSONSerialization.data(withJSONObject: diagnostic), encoding: .utf8)!
            t.check(!encoded.contains("secret") && !encoded.contains("data="), "diagnostics omit credentials and auth URLs")
        }
        t.expectThrows("invalid quota accepted") { _ = try SchoolHTML.quota(exhaustedQuotaHTML.replacingOccurrences(of: "0byte", with: "unknown")) }
        do { _ = try SchoolHTML.quota("<form id='login-form'></form>") } catch { t.check(CampusDiagnostics.issue(error).code == .loginRequired, "recognize network login page") }
        do { _ = try SchoolHTML.quota("<table><tr><td>new layout</td></tr></table>") } catch { t.check(CampusDiagnostics.issue(error).code == .quotaTableMissing, "recognize missing network table") }
        do { _ = try Electricity.meter(meterHTML.replacingOccurrences(of: "电价:", with: "其他字段:"), id: "123", kind: "lighting") } catch {
            let issue = CampusDiagnostics.issue(error)
            t.check(issue.code == .fieldMissing && issue.field == .price, "missing price diagnosed separately")
        }
        do { _ = try Electricity.meter(meterHTML, id: "456", kind: "lighting") } catch { t.check(CampusDiagnostics.issue(error).code == .meterIDMismatch, "meter identity mismatch") }

        let logDir = tempHome.appendingPathComponent("diagnostics")
        let logRecord = CampusDiagnostics.describe(CampusIssue(code: .http, httpStatus: 503), stage: .lightingMeter)
        CampusDiagnostics.write(logRecord, directory: logDir)
        let logPath = logDir.appendingPathComponent("diagnostics.ndjson")
        let filePermissions = try FileManager.default.attributesOfItem(atPath: logPath.path)[.posixPermissions] as? NSNumber
        t.check(filePermissions?.intValue == 0o600, "private diagnostic permissions")
        try Data(repeating: 32, count: 262144).write(to: logPath)
        CampusDiagnostics.write(logRecord, directory: logDir)
        t.check(FileManager.default.fileExists(atPath: logDir.appendingPathComponent("diagnostics.ndjson.1").path), "bounded diagnostic rotation")
        let logData = try Data(contentsOf: logPath)
        let logged = try JSONSerialization.jsonObject(with: logData) as! [String: Any]
        t.check(logged["httpStatus"] as? Int == 503 && logged["stage"] as? String == "lightingMeter", "diagnostic record context")

        // 10. Electricity HTTPS -> HTTP fallback
        let aliasedMeterHTML = meterHTML.replacingOccurrences(of: "地址:", with: "地哈哈址:").replacingOccurrences(of: "电价:", with: "电哈哈价:")
        t.check((try Electricity.meter(aliasedMeterHTML, id: "123", kind: "lighting")).value == 10, "known school electricity field aliases")
        let meterConfiguration = URLSessionConfiguration.ephemeral
        meterConfiguration.protocolClasses = [MeterTestProtocol.self]
        let meterSession = URLSession(configuration: meterConfiguration)
        MeterTestProtocol.fixture = aliasedMeterHTML
        let fallbackReading = try await Electricity.fetchMeter(id: "123", kind: "lighting", session: meterSession)
        t.check(MeterTestProtocol.schemes == ["https", "http"], "HTTPS connection failure falls back to HTTP once")
        t.check(fallbackReading.value == 10 && fallbackReading.note == "截至 2026-10-27", "HTTP details do not alter balance date note")
        t.check(Electricity.cutoffNote("[截止 2026/10/31 0:00:00]") == "截至 2026-10-31", "normalize school cutoff date")
        t.check(Electricity.cutoffNote("截止 2026/2/30") == "学校电表", "reject invalid cutoff date")
        t.check(fallbackReading.transportDiagnostic?["code"] as? String == "CONNECTION_FAILED", "HTTPS failure preserved on success")
        MeterTestProtocol.schemes = []; MeterTestProtocol.secureFailure = NSURLErrorServerCertificateUntrusted
        do {
            _ = try await Electricity.fetchMeter(id: "123", kind: "lighting", session: meterSession)
            t.check(false, "TLS failure accepted")
        } catch {
            t.check(CampusDiagnostics.issue(error).code == .tls, "TLS failure preserved")
        }
        t.check(MeterTestProtocol.schemes == ["https"], "do not downgrade after certificate failures")
        meterSession.invalidateAndCancel()

        t.finish()
    }
}
