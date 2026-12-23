import AppIntents
import Foundation
import SwiftUI
import WidgetKit

// The container holds display data only. Credentials stay in the app's local encrypted store.
private let widgetKind = "CampusBalanceWidget"

enum BalanceMetric: String, CaseIterable, Codable {
    case card, network, lighting, air

    var title: String {
        switch self {
        case .card: return "校园卡余额"
        case .network: return "校园网流量余额"
        case .lighting: return "照明电费余额"
        case .air: return "空调电费余额"
        }
    }

    var shortTitle: String {
        switch self {
        case .card: return "校园卡"
        case .network: return "校园网"
        case .lighting: return "照明"
        case .air: return "空调"
        }
    }

    var icon: String {
        switch self {
        case .card: return "creditcard"
        case .network: return "wifi"
        case .lighting: return "lightbulb"
        case .air: return "snowflake"
        }
    }

    var unit: String { self == .network ? "GB" : "元" }

    var deepLink: URL {
        URL(string: "campusbalance://dashboard?item=\(rawValue)")!
    }
}

struct BalanceValue: Codable {
    let value: Double?
    let note: String?
    let updatedAt: Date?
}

struct BalanceSnapshot: Codable {
    let updatedAt: Date
    let card: BalanceValue
    let network: BalanceValue
    let lighting: BalanceValue
    let air: BalanceValue
    var canRefresh: Bool? = nil
    var refreshStartedAt: Date? = nil
    var refreshFailed: Bool? = nil
    var refreshError: String? = nil

    func metric(_ metric: BalanceMetric) -> BalanceValue {
        switch metric {
        case .card: return card
        case .network: return network
        case .lighting: return lighting
        case .air: return air
        }
    }
}

private enum WidgetStorage {
    static var defaults: UserDefaults? { UserDefaults.standard }
    static func selected() -> BalanceMetric {
        BalanceMetric(rawValue: defaults?.string(forKey: "selectedMetric") ?? "") ?? .card
    }

    static func decode(_ data: Data) -> BalanceSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: raw) else {
                throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "Invalid snapshot date")
            }
            return date
        }
        return try? decoder.decode(BalanceSnapshot.self, from: data)
    }

    static func snapshot(_ completion: @escaping (BalanceSnapshot?) -> Void) {
        guard let token = Bundle.main.object(forInfoDictionaryKey: "CampusWidgetToken") as? String,
              let url = URL(string: "http://127.0.0.1:49771/snapshot") else { completion(nil); return }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count <= 4096 else { completion(nil); return }
            completion(decode(data))
        }.resume()
    }

    static func refresh() async throws {
        guard let token = Bundle.main.object(forInfoDictionaryKey: "CampusWidgetToken") as? String,
              let url = URL(string: "http://127.0.0.1:49771/refresh") else { throw WidgetIntentError.refreshUnavailable }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 409 { throw WidgetIntentError.autoLoginRequired }
        guard status == 202 || status == 200 else { throw WidgetIntentError.refreshUnavailable }
    }
}

struct RefreshBalanceIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新余额"
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        try await WidgetStorage.refresh()
        return .result()
    }
}

struct SelectBalanceIntent: AppIntent {
    static var title: LocalizedStringResource = "切换余额"
    static var openAppWhenRun: Bool = false
    @Parameter(title: "类别") var metric: String

    init() { metric = BalanceMetric.card.rawValue }
    init(metric: BalanceMetric) { self.metric = metric.rawValue }

    func perform() async throws -> some IntentResult {
        guard BalanceMetric(rawValue: metric) != nil, let defaults = WidgetStorage.defaults else {
            throw WidgetIntentError.storageUnavailable
        }
        defaults.set(metric, forKey: "selectedMetric")
        guard defaults.synchronize() else { throw WidgetIntentError.storageUnavailable }
        return .result()
    }
}

private enum WidgetIntentError: LocalizedError {
    case storageUnavailable, autoLoginRequired, refreshUnavailable
    var errorDescription: String? {
        switch self {
        case .storageUnavailable: return "小组件无法访问共享数据"
        case .autoLoginRequired: return "请先在 App 中开启自动重新登录"
        case .refreshUnavailable: return "刷新失败，请打开 App 检查登录状态后重试"
        }
    }
}

struct BalanceEntry: TimelineEntry {
    let date: Date
    let selected: BalanceMetric
    let snapshot: BalanceSnapshot?

    var refreshInterval: ClosedRange<Date>? {
        guard let start = snapshot?.refreshStartedAt, date < start.addingTimeInterval(46) else { return nil }
        return start...start.addingTimeInterval(46)
    }
}

struct BalanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> BalanceEntry {
        BalanceEntry(date: Date(), selected: .card, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (BalanceEntry) -> Void) {
        WidgetStorage.snapshot { snapshot in
            completion(BalanceEntry(date: Date(), selected: WidgetStorage.selected(), snapshot: snapshot))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BalanceEntry>) -> Void) {
        WidgetStorage.snapshot { snapshot in
            let now = Date()
            let entry = BalanceEntry(date: now, selected: WidgetStorage.selected(), snapshot: snapshot)
            if let interval = entry.refreshInterval {
                let expiry = BalanceEntry(date: interval.upperBound, selected: entry.selected, snapshot: snapshot)
                completion(Timeline(entries: [entry, expiry], policy: .after(interval.upperBound)))
            } else {
                completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(6 * 60 * 60))))
            }
        }
    }
}

struct BalanceWidgetView: View {
    let entry: BalanceEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var metric: BalanceMetric { entry.selected }
    private var balance: BalanceValue? { entry.snapshot?.metric(metric) }
    private var isRefreshing: Bool { entry.refreshInterval != nil }
    private var canRefresh: Bool { entry.snapshot?.canRefresh != false }

    private var accent: Color {
        colorScheme == .dark ? Color(red: 76/255, green: 123/255, blue: 1) : Color(red: 47/255, green: 91/255, blue: 234/255)
    }
    private var ink: Color {
        colorScheme == .dark ? Color(red: 234/255, green: 239/255, blue: 247/255) : Color(red: 24/255, green: 33/255, blue: 47/255)
    }
    private var muted: Color {
        colorScheme == .dark ? Color(red: 151/255, green: 163/255, blue: 184/255) : Color(red: 106/255, green: 117/255, blue: 135/255)
    }
    private var tileBackground: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(red: 24/255, green: 33/255, blue: 47/255).opacity(0.045)
    }
    private var warningColor: Color {
        colorScheme == .dark ? Color(red: 240/255, green: 160/255, blue: 112/255) : Color(red: 194/255, green: 96/255, blue: 45/255)
    }

    private func isLow(_ kind: BalanceMetric, value: Double?) -> Bool {
        guard let value else { return false }
        return (kind == .lighting || kind == .air) && value <= 10
    }

    private func shortTime(_ date: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: entry.date) {
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
    }

    private var smallSubtitle: String {
        guard let snapshot = entry.snapshot else { return "打开 App 更新数据" }
        let updated = balance?.updatedAt ?? snapshot.updatedAt
        let failed = balance?.note == "更新失败" || snapshot.refreshFailed == true || snapshot.refreshError != nil
        if failed {
            let reason = snapshot.refreshError ?? "上次更新"
            if reason == "上次更新" || reason == "更新失败" {
                return "上次更新 " + shortTime(updated)
            }
            return "\(reason) · \(shortTime(updated))"
        }
        if entry.date.timeIntervalSince(updated) > 26 * 60 * 60 {
            return "上次更新 " + shortTime(updated)
        }
        if isLow(metric, value: balance?.value) { return "余额偏低" }
        return balance?.note ?? "暂不可用"
    }

    private var mediumHeaderStatus: String {
        if isRefreshing { return "正在刷新…" }
        guard let snapshot = entry.snapshot else { return "打开 App 更新数据" }
        if let reason = snapshot.refreshError, !reason.isEmpty {
            return "\(reason) · \(shortTime(snapshot.updatedAt))"
        }
        if snapshot.refreshFailed == true {
            return "上次更新 " + shortTime(snapshot.updatedAt)
        }
        return "更新于 " + shortTime(snapshot.updatedAt)
    }

    @ViewBuilder
    private var refreshControl: some View {
        if canRefresh {
            if let interval = entry.refreshInterval {
                ProgressView(timerInterval: interval, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .controlSize(.mini)
                .tint(accent)
                .frame(width: 22, height: 22)
                .accessibilityLabel("正在刷新余额")
            } else {
                Button(intent: RefreshBalanceIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新余额")
            }
        }
    }

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
        .containerBackground(for: .widget) {
            colorScheme == .dark
                ? Color(red: 30/255, green: 36/255, blue: 50/255).opacity(0.76)
                : Color.white.opacity(0.82)
        }
    }

    private var smallView: some View {
        let warning = isLow(metric, value: balance?.value)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(metric.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                refreshControl
            }
            .frame(height: 18)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(balance?.value.map { $0.formatted(.number.precision(.fractionLength(metric == .network ? 1 : 2))) } ?? "—")
                    .font(.system(size: 38, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(warning ? warningColor : ink)
                    .contentTransition(.numericText())
                Text(metric.unit)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(muted)
            }
            .padding(.top, 5)

            Text(isRefreshing ? "正在刷新…" : smallSubtitle)
                .font(.system(size: 11))
                .foregroundStyle(!isRefreshing && (warning || entry.snapshot?.refreshError != nil) ? warningColor : muted)
                .lineLimit(2)
                .padding(.top, 6)

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                ForEach(BalanceMetric.allCases, id: \.self) { item in
                    Button(intent: SelectBalanceIntent(metric: item)) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13.5, weight: .medium))
                            .frame(width: 30, height: 30)
                            .foregroundStyle(item == metric ? (colorScheme == .dark ? Color.black : Color.white) : muted)
                            .background(item == metric ? accent : ink.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    if item != BalanceMetric.allCases.last { Spacer(minLength: 0) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.35), value: metric)
        .animation(.easeOut(duration: 0.5), value: balance?.value)
        .widgetURL(metric.deepLink)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("校园余额")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ink)
                Text(mediumHeaderStatus)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(!isRefreshing && entry.snapshot?.refreshError != nil ? warningColor : muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                refreshControl
            }
            .frame(height: 18)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    metricTile(.card)
                    metricTile(.network)
                }
                HStack(spacing: 8) {
                    metricTile(.lighting)
                    metricTile(.air)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func metricTile(_ kind: BalanceMetric) -> some View {
        let item = entry.snapshot?.metric(kind)
        let warning = isLow(kind, value: item?.value)
        return Link(destination: kind.deepLink) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: kind.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(warning ? warningColor : accent)
                    Text(kind.shortTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(muted)
                    Spacer(minLength: 0)
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(item?.value.map { $0.formatted(.number.precision(.fractionLength(kind == .network ? 1 : 2))) } ?? "—")
                        .font(.system(size: 21, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .foregroundStyle(warning ? warningColor : ink)
                        .contentTransition(.numericText())
                    Text(kind.unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(muted)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tileBackground)
            )
        }
    }
}

@main struct CampusBalanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: widgetKind, provider: BalanceProvider()) { entry in
            BalanceWidgetView(entry: entry)
        }
        .configurationDisplayName("校园余额")
        .description("查看校园卡、校园网和宿舍电费余额。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
