import Foundation

struct PurposeItem: Identifiable, Equatable {
    let key: String
    let name: String
    let colorHex: UInt32
    let total: Double
    let sources: [String]
    let isRemainder: Bool
    let canDrillDown: Bool

    var id: String { key }
}

struct ChartPoint: Identifiable, Equatable {
    let date: String
    let value: Double?
    let segments: [String: Double]

    var id: String { date }
}

struct PurposeScope: Equatable {
    let key: String
    let title: String
    let remainderSources: [String]?
}

struct PurposeSeries {
    let items: [PurposeItem]
    let points: [ChartPoint]
}

// Pure purpose aggregation and canteen drill-down logic shared by the chart and tests.
enum PurposeAnalysis {
    struct BaseCategory {
        let key: String
        let name: String
        let colorHex: UInt32
    }

    static let baseCategories: [BaseCategory] = [
        BaseCategory(key: "food", name: "餐饮", colorHex: 0xF2A23A),
        BaseCategory(key: "bath", name: "洗浴", colorHex: 0x28A8D8),
        BaseCategory(key: "bus", name: "校车", colorHex: 0x9B7BF0),
        BaseCategory(key: "shop", name: "超市", colorHex: 0x3DBE7C),
        BaseCategory(key: "print", name: "打印等服务", colorHex: 0xC65D9E),
        BaseCategory(key: "other", name: "其他", colorHex: 0x94A0B4),
    ]

    static let drillPalette: [UInt32] = [0xF2A23A, 0x28A8D8, 0x3DBE7C, 0xC65D9E]
    static let otherColorHex: UInt32 = 0x94A0B4

    static func shortenCanteenName(_ raw: String) -> String {
        var name = raw
        if name.hasPrefix("沙河") { name = String(name.dropFirst(2)) }
        if name.hasPrefix("北区学生第") { name = "北区" + String(name.dropFirst(5)) }
        if let regex = try? NSRegularExpression(pattern: #"第([一二三四五六七八九十]+)"#) {
            let range = NSRange(name.startIndex..., in: name)
            name = regex.stringByReplacingMatches(in: name, range: range, withTemplate: "$1")
        }
        return name.isEmpty ? raw : name
    }

    static func fallbackDays(count: Int = 14, now: Date = Date()) -> [CampusDayValue] {
        NativeSchoolClient.recentDays(count: count, now: now).map { CampusDayValue(date: $0, value: nil) }
    }

    static func build(
        metric: MetricKind,
        state: MetricState,
        scope: PurposeScope?,
        now: Date = Date()
    ) -> PurposeSeries {
        let baseDays = state.history.isEmpty ? fallbackDays(now: now) : Array(state.history.suffix(14))
        guard metric == .card,
              state.historySource == "transactions",
              !state.purposeHistory.isEmpty else {
            return PurposeSeries(
                items: [],
                points: baseDays.map { ChartPoint(date: $0.date, value: $0.value, segments: [:]) }
            )
        }

        let byDate = Dictionary(uniqueKeysWithValues: state.purposeHistory.map { ($0.date, $0.categories) })
        let rows = baseDays.map { day in (day: day, raw: byDate[day.date] ?? [:]) }

        var totals: [String: Double] = [:]
        for row in rows {
            for (key, amount) in row.raw where amount > 0 && amount.isFinite {
                totals[key, default: 0] += amount
            }
        }

        struct Bucket {
            let key: String
            let name: String
            let colorHex: UInt32
            var total: Double
            var sources: [String]
        }

        var buckets: [String: Bucket] = [:]
        for (rawKey, amount) in totals {
            let category = rawKey.hasPrefix("food:") ? "food" : rawKey
            if let scope {
                if scope.key == "remainder" {
                    guard scope.remainderSources?.contains(rawKey) == true else { continue }
                } else if category != scope.key {
                    continue
                }
            }

            let bucketId = scope != nil ? rawKey : category
            let base = baseCategories.first { $0.key == category } ?? baseCategories.last!
            let displayName: String
            if scope != nil && rawKey.hasPrefix("food:") {
                displayName = shortenCanteenName(String(rawKey.dropFirst(5)))
            } else {
                displayName = base.name
            }

            if var existing = buckets[bucketId] {
                existing.total += amount
                existing.sources.append(rawKey)
                buckets[bucketId] = existing
            } else {
                buckets[bucketId] = Bucket(
                    key: bucketId,
                    name: displayName,
                    colorHex: base.colorHex,
                    total: amount,
                    sources: [rawKey]
                )
            }
        }

        let sorted = buckets.values.sorted {
            if abs($0.total - $1.total) > 0.0001 { return $0.total > $1.total }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }

        var items: [PurposeItem] = []
        if sorted.count > 5 {
            let top = Array(sorted.prefix(4))
            let rest = Array(sorted.dropFirst(4))
            for (index, bucket) in top.enumerated() {
                let color = scope != nil ? (index < drillPalette.count ? drillPalette[index] : otherColorHex) : bucket.colorHex
                items.append(PurposeItem(
                    key: bucket.key,
                    name: bucket.name,
                    colorHex: color,
                    total: bucket.total,
                    sources: bucket.sources,
                    isRemainder: false,
                    canDrillDown: scope == nil && bucket.sources.count > 1
                ))
            }
            items.append(PurposeItem(
                key: "remainder",
                name: "其他",
                colorHex: otherColorHex,
                total: rest.reduce(0) { $0 + $1.total },
                sources: rest.flatMap(\.sources),
                isRemainder: true,
                canDrillDown: scope == nil && rest.flatMap(\.sources).count > 1
            ))
        } else {
            for (index, bucket) in sorted.enumerated() {
                let color = scope != nil ? (index < drillPalette.count ? drillPalette[index] : otherColorHex) : bucket.colorHex
                items.append(PurposeItem(
                    key: bucket.key,
                    name: bucket.name,
                    colorHex: color,
                    total: bucket.total,
                    sources: bucket.sources,
                    isRemainder: false,
                    canDrillDown: scope == nil && bucket.sources.count > 1
                ))
            }
        }

        if items.isEmpty {
            if scope != nil {
                return build(metric: metric, state: state, scope: nil, now: now)
            }
            return PurposeSeries(
                items: [],
                points: baseDays.map { ChartPoint(date: $0.date, value: $0.value, segments: [:]) }
            )
        }

        let points: [ChartPoint] = rows.map { row in
            var segments: [String: Double] = [:]
            var dayTotal: Double = 0
            for item in items {
                let amount = item.sources.reduce(0.0) { $0 + (row.raw[$1] ?? 0) }
                segments[item.key] = amount
                dayTotal += amount
            }
            return ChartPoint(
                date: row.day.date,
                value: row.day.value == nil ? nil : dayTotal,
                segments: segments
            )
        }

        return PurposeSeries(items: items, points: points)
    }

    static func niceMax(_ value: Double) -> Double {
        guard value > 0 && value.isFinite else { return 1 }
        let raw = value * 1.08
        let power = pow(10.0, floor(log10(raw)))
        let steps: [Double] = [1, 2, 4, 8, 10]
        let chosen = steps.first { $0 * power >= raw } ?? 10
        return chosen * power
    }
}
