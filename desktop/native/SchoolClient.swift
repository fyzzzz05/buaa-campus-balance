import Foundation
import CryptoKit
import os

struct NativeSchoolSession {
    let user: String
    let networkDigest: String?
}

enum NativeSchoolError: Error { case loginFailed, unavailable, invalidResponse }

final class NativeSchoolClient {
    private let http: SchoolHTTP
    init(http: SchoolHTTP = SchoolHTTP()) { self.http = http }

    private func makeURL(_ string: String, query: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(string: string) else { throw NativeSchoolError.invalidResponse }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url, SchoolRedirectPolicy.allowed(url) else { throw NativeSchoolError.invalidResponse }
        return url
    }

    private func json(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url); request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await http.request(request)
        guard response.statusCode == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NativeSchoolError.invalidResponse }
        return object
    }

    private var pendingLogin: (form:SchoolLoginForm, source:URL)?
    private(set) var retryChallenge: [String:Any]?
    private(set) var retryLoginChallenge: LoginChallenge?

    func beginLoginChallenge() async throws -> LoginChallenge {
        let start=try makeURL("https://www.cc-pay.cn/login",query:[URLQueryItem(name:"channel",value:"BUAASSO")])
        let (data,response)=try await http.request(URLRequest(url:start))
        guard let url=response.url,let html=String(data:data,encoding:.utf8) else { throw CampusIssue(code:.invalidResponse) }
        return try await prepareTypedChallenge(html:html,url:url)
    }
    func beginLogin() async throws -> [String:Any] {
        let challenge = try await beginLoginChallenge()
        return ["challengeId":challenge.challengeId,"required":challenge.required,"image":challenge.imageDataURI ?? NSNull()]
    }
    private func prepareTypedChallenge(html:String,url:URL) async throws -> LoginChallenge {
        let form=try SchoolHTML.loginForm(html,at:url)
        var imageData: Data? = nil
        var imageURI: String? = nil
        if let id=form.captchaId {
            let imageURL=try makeURL("https://sso.buaa.edu.cn/captcha",query:[URLQueryItem(name:"captchaId",value:id),URLQueryItem(name:"t",value:String(Int(Date().timeIntervalSince1970*1000)))])
            let (data,response)=try await http.request(URLRequest(url:imageURL))
            let mime=response.mimeType?.lowercased() ?? ""
            guard ["image/png","image/jpeg","image/gif"].contains(mime), !data.isEmpty, data.count <= 512000 else { throw CampusIssue(code:.invalidResponse) }
            imageData=data
            imageURI="data:\(mime);base64,"+data.base64EncodedString()
        }
        pendingLogin=(form,url)
        return LoginChallenge(challengeId:UUID().uuidString,required:form.captchaId != nil,imageData:imageData,imageDataURI:imageURI)
    }

    func login(user: String, password: String, networkSamePassword: Bool, captcha:String? = nil) async throws -> NativeSchoolSession {
        guard user.range(of: #"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#, options: .regularExpression) != nil,
              !password.isEmpty, password.utf8.count <= 1024 else { throw NativeSchoolError.loginFailed }
        let log = Logger(subsystem:"edu.buaa.campusbalance",category:"performance")
        retryChallenge=nil
        retryLoginChallenge=nil
        if pendingLogin == nil { _ = try await beginLoginChallenge() }
        guard let prepared=pendingLogin else { throw CampusIssue(code:.loginChallengeExpired) }
        pendingLogin=nil
        let form=prepared.form,url=prepared.source
        let code=(captcha ?? "").trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if form.captchaId != nil, code.isEmpty || code.count > 32 { throw CampusIssue(code:.verificationRequired) }
        var fields = form.fields
        if form.captchaId != nil { fields["captcha"]=code }
        fields["username"] = user; fields["password"] = password; fields["submit"] = "LOGIN"
        var encoded = URLComponents(); encoded.queryItems = fields.keys.sorted().map { URLQueryItem(name: $0, value: fields[$0]) }
        // URLComponents leaves '+' unescaped; application/x-www-form-urlencoded
        // decodes it as a space, so encode it explicitly before submission.
        guard let body = encoded.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8) else { throw NativeSchoolError.invalidResponse }
        var login = URLRequest(url: form.action)
        login.httpMethod = "POST"; login.httpBody = body
        login.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        login.setValue("https://sso.buaa.edu.cn", forHTTPHeaderField: "Origin")
        login.setValue(url.absoluteString, forHTTPHeaderField: "Referer")
        let submitStart = Date()
        let (submission,submittedResponse) = try await http.request(login,allowLoginResponse:true)
        if submittedResponse.url?.host == "sso.buaa.edu.cn", submittedResponse.url?.path == "/login",
           let html=String(data:submission,encoding:.utf8), let issue=SchoolHTML.loginIssue(html,status:submittedResponse.statusCode) {
            if let next = try? await prepareTypedChallenge(html:html,url:submittedResponse.url!) {
                retryLoginChallenge = next
                retryChallenge = ["challengeId":next.challengeId,"required":next.required,"image":next.imageDataURI ?? NSNull()]
            }
            throw issue
        }
        log.info("login submission ms=\(Int(Date().timeIntervalSince(submitStart)*1000), privacy: .public)")
        let accountStart = Date()
        let account = try await json(makeURL("https://www.cc-pay.cn/api/user"))
        log.info("login account verification ms=\(Int(Date().timeIntervalSince(accountStart)*1000), privacy: .public)")
        guard account["success"] as? Bool == true, account["data"] is [String: Any] else { throw NativeSchoolError.loginFailed }
        let digest = networkSamePassword ? Insecure.MD5.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined() : nil
        return NativeSchoolSession(user: user, networkDigest: digest)
    }

    #if CAMPUS_TESTING
    func exportSchoolCookies() -> [[String:String]] { http.exportSchoolCookies() }
    #endif
    func loginWithCookies(_ cookies: [[String:String]]) async throws -> NativeSchoolSession {
        try http.importSchoolCookies(cookies)
        func account() async throws -> [String:Any] { try await json(makeURL("https://www.cc-pay.cn/api/user")) }
        var profile: [String:Any]
        do { profile = try await account() }
        catch {
            guard CampusDiagnostics.issue(error).code == .loginRequired else { throw error }
            profile = [:]
        }
        if profile["success"] as? Bool != true {
            _ = try await http.request(URLRequest(url:makeURL("https://www.cc-pay.cn/login",query:[URLQueryItem(name:"channel",value:"BUAASSO")])))
            profile = try await account()
        }
        guard profile["success"] as? Bool == true, let data = profile["data"] as? [String:Any] else { throw NativeSchoolError.loginFailed }
        let cards = try await json(makeURL("https://www.cc-pay.cn/api/campus_cards"))
        guard cards["success"] as? Bool == true else { throw NativeSchoolError.loginFailed }
        let nested = cards["data"] as? [String:Any]
        let list = (cards["data"] as? [[String:Any]]) ?? (nested?["data"] as? [[String:Any]]) ?? (nested?["list"] as? [[String:Any]]) ?? (nested?["records"] as? [[String:Any]]) ?? []
        let value = list.first?["stuNo"] ?? data["stuNo"] ?? data["userName"] ?? data["username"] ?? data["account"]
        guard let user = value.map({"\($0)"}), user.range(of:#"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#,options:.regularExpression) != nil else { throw NativeSchoolError.invalidResponse }
        return NativeSchoolSession(user:user,networkDigest:nil)
    }

    func cardBalanceAndNumber(_ current: NativeSchoolSession) async throws -> (value: Double, number: String) {
        var cards = try await json(makeURL("https://www.cc-pay.cn/api/campus_cards"))
        if cards["success"] as? Bool != true {
            _ = try await http.request(URLRequest(url: makeURL("https://www.cc-pay.cn/login", query: [URLQueryItem(name: "channel", value: "BUAASSO")])))
            cards = try await json(makeURL("https://www.cc-pay.cn/api/campus_cards"))
        }
        guard cards["success"] as? Bool == true else { throw NativeSchoolError.loginFailed }
        let data = cards["data"] as? [String: Any]
        let list = (cards["data"] as? [[String: Any]]) ?? (data?["data"] as? [[String: Any]]) ?? (data?["list"] as? [[String: Any]]) ?? (data?["records"] as? [[String: Any]]) ?? []
        let number = list.first?["stuNo"].map { "\($0)" } ?? current.user
        let payload = try await json(makeURL("https://www.cc-pay.cn/api/campus_card/balance", query: [URLQueryItem(name: "stuNo", value: number)]))
        guard payload["success"] as? Bool == true, let item = payload["data"] as? [String: Any], let raw = item["balance"], !(raw is NSNull),
              let value = Double("\(raw)"), value.isFinite else { throw NativeSchoolError.unavailable }
        return (value, number)
    }

    func cardBalance(_ current: NativeSchoolSession) async throws -> Double {
        try await cardBalanceAndNumber(current).value
    }

    func networkBalance(_ current: NativeSchoolSession) async throws -> NetworkQuota {
        guard let digest = current.networkDigest else { throw CampusIssue(code:.networkNotConfigured) }
        let home = try makeURL("https://zfw.buaa.edu.cn/home")
        func readHome() async throws -> NetworkQuota {
            let (data, response) = try await http.request(URLRequest(url: home))
            if response.url?.path == "/login" { throw CampusIssue(code:.loginRequired) }
            guard let html = String(data: data, encoding: .utf8) else { throw NativeSchoolError.invalidResponse }
            return try SchoolHTML.quota(html)
        }
        // Only try /home directly when we already hold a zfw session cookie;
        // otherwise go straight to /site/sso to skip a guaranteed 302 round-trip.
        if http.hasCookies(forHost: "zfw.buaa.edu.cn") {
            do { return try await readHome() }
            catch { if CampusDiagnostics.issue(error).code != .loginRequired { throw error } }
        }
        let sso = Data("zh-CN:\(current.user):\(digest)".utf8).base64EncodedString()
        let url = try makeURL("https://zfw.buaa.edu.cn/site/sso", query: [URLQueryItem(name: "data", value: sso)])
        let (ssoData, ssoResponse) = try await http.request(URLRequest(url: url))
        // /site/sso usually redirects straight to /home; parse it directly to save another round-trip.
        if ssoResponse.url?.path != "/login",
           let html = String(data: ssoData, encoding: .utf8),
           let direct = try? SchoolHTML.quota(html) {
            return direct
        }
        do { return try await readHome() }
        catch {
            if CampusDiagnostics.issue(error).code == .loginRequired { throw CampusDiagnostics.contextualize(error,url:url) }
            throw error
        }
    }
    static func recentDays(count: Int, now: Date = Date()) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        let today = calendar.startOfDay(for: now)
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0 - count + 1, to: today).map { formatter.string(from: $0) } }
    }

    func networkHistory(days: [String] = NativeSchoolClient.recentDays(count: 14)) async throws -> CampusHistoryResult {
        guard let first = days.first, let last = days.last else { throw CampusHistoryError.invalid }
        func fetchPage(_ page: Int) async throws -> (total: Int, rows: [(date: String, bytes: Double)]) {
            let url = try makeURL("https://zfw.buaa.edu.cn/log/detail", query: [
                URLQueryItem(name: "DetailLogSearch[start_time]", value: first + " 00:00:00"),
                URLQueryItem(name: "DetailLogSearch[end_time]", value: last + " 23:59:59"),
                URLQueryItem(name: "page", value: String(page))
            ])
            let (data, response) = try await http.request(URLRequest(url: url))
            guard response.statusCode == 200, let html = String(data: data, encoding: .utf8) else { throw CampusHistoryError.invalid }
            return try SchoolHTML.networkPage(html)
        }

        var result = NetworkHistoryAccumulator(days: days)
        let firstPage = try await fetchPage(1)
        if try result.appendPage(total: firstPage.total, rows: firstPage.rows) {
            return result.result()
        }
        guard !firstPage.rows.isEmpty else { throw CampusHistoryError.incomplete }

        // Fetch remaining pages concurrently in bounded batches of 4 to cut latency by ~4x.
        let pageSize = firstPage.rows.count
        let estimatedPages = min(50, max(2, (firstPage.total + pageSize - 1) / pageSize))
        var nextPage = 2
        while nextPage <= estimatedPages {
            try Task.checkCancellation()
            let batchEnd = min(estimatedPages, nextPage + 3)
            let batchRange = nextPage...batchEnd
            let batchPages = try await withThrowingTaskGroup(of: (Int, (total: Int, rows: [(date: String, bytes: Double)])).self) { group in
                for p in batchRange {
                    group.addTask { (p, try await fetchPage(p)) }
                }
                var collected: [Int: (total: Int, rows: [(date: String, bytes: Double)])] = [:]
                for try await (p, parsed) in group {
                    collected[p] = parsed
                }
                return collected
            }
            for p in batchRange {
                guard let parsed = batchPages[p] else { throw CampusHistoryError.incomplete }
                if try result.appendPage(total: parsed.total, rows: parsed.rows) {
                    return result.result()
                }
            }
            nextPage = batchEnd + 1
        }
        // Fallback sequential fetch if page size shrank mid-pagination.
        for page in nextPage...50 {
            try Task.checkCancellation()
            let parsed = try await fetchPage(page)
            if try result.appendPage(total: parsed.total, rows: parsed.rows) {
                return result.result()
            }
        }
        throw CampusHistoryError.incomplete
    }

    func cardHistory(user: String, days: [String] = NativeSchoolClient.recentDays(count: 14)) async throws -> CampusHistoryResult {
        guard let first = days.first, let last = days.last else { throw CampusHistoryError.invalid }
        let input = ISO8601DateFormatter(); input.formatOptions = [.withInternetDateTime]
        guard let start = input.date(from: first + "T00:00:00+08:00"), let end = input.date(from: last + "T00:00:00+08:00")?.addingTimeInterval(86400) else { throw CampusHistoryError.invalid }
        input.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var result = CardTradeAccumulator(days: days)
        for page in 1...20 {
            let url = try makeURL("https://mall.cc-pay.cn/api/campus_card/trades", query: [
                URLQueryItem(name:"t",value:String(Int(Date().timeIntervalSince1970 * 1000))), URLQueryItem(name:"pageSize",value:"100"),
                URLQueryItem(name:"pageNum",value:String(page)), URLQueryItem(name:"minTsCreation",value:input.string(from:start)),
                URLQueryItem(name:"maxTsCreation",value:input.string(from:end)), URLQueryItem(name:"tradeType",value:"all"), URLQueryItem(name:"stuNo",value:user)])
            var request = URLRequest(url: url)
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            request.setValue(try makeURL("https://mall.cc-pay.cn/cardInquiry", query: [URLQueryItem(name:"stuNo",value:user),URLQueryItem(name:"linkfrom",value:"pass")]).absoluteString, forHTTPHeaderField: "Referer")
            let (data, response) = try await http.request(request)
            guard response.statusCode == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CampusHistoryError.invalid }
            if try result.appendPage(object) { return result.result() }
        }
        throw CampusHistoryError.incomplete
    }

}
