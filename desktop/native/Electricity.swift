import Foundation
import CryptoKit

struct ElectricityReading {
    let value: Double
    let note: String
    var transportDiagnostic: [String: Any]? = nil

    var cutoffDay: String? {
        note.hasPrefix("截至 ") ? String(note.dropFirst(3)) : nil
    }
}

// Local daily electricity balance recorder so users get daily usage charts
// automatically without any external service.
enum ElectricityFallback {
    private struct MeterLedger: Codable {
        var meterId: String
        var days: [String: Double]
    }
    private struct Store: Codable {
        var user: String
        var meters: [String: MeterLedger]
    }

    static func file(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let digest = SHA256.hash(data: Data(user.utf8)).map { String(format: "%02x", $0) }.joined()
        return home
            .appendingPathComponent("Library/Application Support/CampusBalance", isDirectory: true)
            .appendingPathComponent("electricity-balance-" + digest + ".json")
    }

    static func capture(
        kind: String,
        meterId: String,
        value: Double,
        day: String? = nil,
        user: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date()
    ) throws -> CampusHistoryResult {
        guard ["lighting", "air"].contains(kind),
              meterId.range(of: #"^\d{1,30}$"#, options: .regularExpression) != nil,
              value.isFinite, value >= 0 else {
            throw CampusHistoryError.invalid
        }
        let target = file(user: user, home: home)
        var store: Store
        if let data = try? Data(contentsOf: target),
           let decoded = try? JSONDecoder().decode(Store.self, from: data),
           decoded.user == user {
            store = decoded
        } else {
            store = Store(user: user, meters: [:])
        }

        let recordDay: String
        if let day, day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            recordDay = day
        } else {
            recordDay = NativeSchoolClient.recentDays(count: 1, now: now)[0]
        }

        var ledger = store.meters[kind]?.meterId == meterId
            ? store.meters[kind]!
            : MeterLedger(meterId: meterId, days: [:])
        ledger.days[recordDay] = value
        let cleaned = ledger.days
            .filter { $0.key.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil && $0.value.isFinite && $0.value >= 0 }
            .sorted { $0.key < $1.key }
            .suffix(90)
        ledger.days = Dictionary(uniqueKeysWithValues: cleaned.map { ($0.key, $0.value) })
        store.meters[kind] = ledger

        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(store).write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)

        return buildResult(daysMap: ledger.days, now: now)
    }

    static func read(
        kind: String,
        meterId: String,
        user: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date()
    ) -> CampusHistoryResult? {
        let target = file(user: user, home: home)
        guard let data = try? Data(contentsOf: target),
              let decoded = try? JSONDecoder().decode(Store.self, from: data),
              decoded.user == user,
              let ledger = decoded.meters[kind],
              ledger.meterId == meterId,
              !ledger.days.isEmpty else {
            return nil
        }
        return buildResult(daysMap: ledger.days, now: now)
    }

    private static func buildResult(daysMap: [String: Double], now: Date) -> CampusHistoryResult {
        let anchorDate: Date
        if let latest = daysMap.keys.sorted().last {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            formatter.dateFormat = "yyyy-MM-dd"
            anchorDate = max(now, formatter.date(from: latest)?.addingTimeInterval(12 * 3600) ?? now)
        } else {
            anchorDate = now
        }
        let days = NativeSchoolClient.recentDays(count: 15, now: anchorDate)
        let history = (1..<days.count).map { i -> CampusDayValue in
            let difference = daysMap[days[i - 1]].flatMap { before in
                daysMap[days[i]].flatMap { after in
                    before >= after ? ((before - after) * 100).rounded() / 100 : nil
                }
            }
            return CampusDayValue(date: days[i], value: difference)
        }
        let records = history.reversed().compactMap { item -> CampusRecord? in
            guard let amount = item.value else { return nil }
            return CampusRecord(label: "余额减少估算", date: item.date, value: String(format: "¥%.2f", amount))
        }
        return CampusHistoryResult(history: history, records: records)
    }
}

enum Electricity {
    static func meter(_ html: String, id: String, kind: String) throws -> ElectricityReading {
        guard id.range(of: #"^\d{1,30}$"#, options: .regularExpression) != nil,
              ["air", "lighting"].contains(kind),
              html.utf8.count <= 2_000_000 else {
            throw CampusHistoryError.invalid
        }
        let doc = try XMLDocument(xmlString: html, options: [.documentTidyHTML])
        let paragraphs = try doc.nodes(forXPath: "//p").map {
            ($0.stringValue ?? "")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func field(_ prefix: String) -> String {
            let aliases = ["地址:": ["地址:", "地哈哈址:"], "电价:": ["电价:", "电哈哈价:"]][prefix] ?? [prefix]
            for label in aliases {
                if let value = paragraphs.first(where: { $0.hasPrefix(label) }) {
                    return String(value.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
                }
            }
            return ""
        }
        func number(_ value: String) -> Double? {
            guard let range = value.range(of: #"[-+]?\d+(?:\.\d+)?"#, options: .regularExpression) else { return nil }
            return Double(value[range])
        }
        let pattern = #"(?is)<svg\b[^>]*\bid\s*=\s*['\"]canvas1['\"][^>]*>(.*?)</svg\s*>"#
        let svgExpression = try NSRegularExpression(pattern: pattern)
        let fullRange = NSRange(html.startIndex..., in: html)
        guard let svg = svgExpression.firstMatch(in: html, range: fullRange),
              let svgRange = Range(svg.range(at: 1), in: html) else {
            throw CampusIssue(code: .fieldMissing, field: .quantity)
        }
        let svgText = String(html[svgRange])
        let spanExpression = try NSRegularExpression(pattern: #"(?is)<tspan\b[^>]*>(.*?)</tspan\s*>"#)
        guard let span = spanExpression.matches(in: svgText, range: NSRange(svgText.startIndex..., in: svgText)).last,
              let spanRange = Range(span.range(at: 1), in: svgText) else {
            throw CampusIssue(code: .fieldMissing, field: .quantity)
        }
        let quantityText = String(svgText[spanRange])
        guard !field("购电表号:").isEmpty else { throw CampusIssue(code: .fieldMissing, field: .meterID) }
        guard field("购电表号:") == id else { throw CampusIssue(code: .meterIDMismatch) }
        guard !field("地址:").isEmpty else { throw CampusIssue(code: .fieldMissing, field: .address) }
        guard field("地址:").contains(kind == "air" ? "空调" : "照明") else { throw CampusIssue(code: .meterKindMismatch) }
        guard !field("电价:").isEmpty else { throw CampusIssue(code: .fieldMissing, field: .price) }
        guard let price = number(field("电价:")), price.isFinite, price >= 0 else { throw CampusIssue(code: .meterValueInvalid, field: .price) }
        guard let quantity = number(quantityText), quantity.isFinite, quantity >= 0 else { throw CampusIssue(code: .meterValueInvalid, field: .quantity) }
        let note = cutoffNote(paragraphs.first(where: { $0.contains("截止") || $0.contains("截至") }) ?? "")
        return ElectricityReading(value: (price * quantity * 100).rounded() / 100, note: note)
    }

    static func cutoffNote(_ text: String) -> String {
        let expression = try! NSRegularExpression(pattern: #"(?:截止|截至)\s*(\d{4})[/-](\d{1,2})[/-](\d{1,2})"#)
        guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return "学校电表" }
        let parts = (1...3).compactMap { index in Range(match.range(at: index), in: text).flatMap { Int(text[$0]) } }
        guard parts.count == 3 else { return "学校电表" }
        let calendar = Calendar(identifier: .gregorian)
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: components), calendar.dateComponents([.year, .month, .day], from: date) == components else {
            return "学校电表"
        }
        return String(format: "截至 %04d-%02d-%02d", parts[0], parts[1], parts[2])
    }

    static func fetchMeter(id: String, kind: String, session suppliedSession: URLSession? = nil) async throws -> ElectricityReading {
        guard id.range(of: #"^\d{1,30}$"#, options: .regularExpression) != nil else { throw CampusHistoryError.invalid }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let session = suppliedSession ?? URLSession(configuration: configuration)
        defer { if suppliedSession == nil { session.invalidateAndCancel() } }

        func read(_ transport: CampusIssue.Transport) async throws -> ElectricityReading {
            do {
                var components = URLComponents(string: transport.rawValue + "://shsd.buaa.edu.cn/PubBuaa")!
                components.queryItems = [URLQueryItem(name: "id", value: id)]
                var request = URLRequest(url: components.url!)
                request.timeoutInterval = 7
                let (data, response) = try await session.data(for: request, delegate: ElectricityRedirectPolicy())
                guard let http = response as? HTTPURLResponse else { throw CampusIssue(code: .invalidResponse) }
                guard !(300...399).contains(http.statusCode) else { throw CampusIssue(code: .redirect) }
                guard http.statusCode == 200 else { throw CampusIssue(code: .http, httpStatus: http.statusCode) }
                guard http.url?.host == "shsd.buaa.edu.cn", http.url?.scheme == transport.rawValue else { throw CampusIssue(code: .redirect) }
                guard data.count <= 2_000_000 else { throw CampusIssue(code: .responseTooLarge) }
                guard let text = String(data: data, encoding: .utf8) else { throw CampusIssue(code: .invalidResponse) }
                return try meter(text, id: id, kind: kind)
            } catch {
                var issue = CampusDiagnostics.contextualize(error, url: URL(string: "https://shsd.buaa.edu.cn/PubBuaa")!)
                issue.transport = transport
                throw issue
            }
        }

        do { return try await read(.https) }
        catch {
            let issue = CampusDiagnostics.issue(error)
            guard issue.code == .connection || issue.code == .timeout else { throw error }
            let diagnostic = CampusDiagnostics.report(error, stage: kind == "air" ? .airMeter : .lightingMeter)
            var reading = try await read(.http)
            reading.transportDiagnostic = diagnostic
            return reading
        }
    }
}

final class ElectricityRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.currentRequest?.url, let target = request.url,
              ["http", "https"].contains(target.scheme ?? ""), target.scheme == original.scheme, target.host == original.host, target.port == nil,
              target.user == nil, target.password == nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
