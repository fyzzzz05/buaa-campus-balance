import Foundation

enum MetricKind: String, CaseIterable, Codable, Identifiable {
    case card
    case net
    case lighting
    case air

    var id: String { rawValue }

    var title: String {
        switch self {
        case .card: return "校园卡余额"
        case .net: return "校园网流量余额"
        case .lighting: return "照明电费余额"
        case .air: return "空调电费余额"
        }
    }

    var shortTitle: String {
        switch self {
        case .card: return "校园卡"
        case .net: return "校园网"
        case .lighting: return "照明"
        case .air: return "空调"
        }
    }

    var unit: String { self == .net ? "GB" : "元" }

    var usageLabel: String {
        switch self {
        case .card: return "每日消费"
        case .net: return "每日使用"
        case .lighting, .air: return "每日用电费"
        }
    }

    var icon: String {
        switch self {
        case .card: return "creditcard"
        case .net: return "wifi"
        case .lighting: return "lightbulb"
        case .air: return "snowflake"
        }
    }

    var isElectricity: Bool { self == .lighting || self == .air }

    init?(queryValue: String) {
        switch queryValue.lowercased() {
        case "card": self = .card
        case "net", "network": self = .net
        case "lighting": self = .lighting
        case "air": self = .air
        default: return nil
        }
    }
}

enum MetricStatus: String, Codable, Equatable {
    case loading
    case ok
    case unavailable
    case loginRequired = "login_required"
}

struct MetricState: Codable, Equatable {
    var status: MetricStatus
    var value: Double?
    var unit: String
    var note: String
    var history: [CampusDayValue]
    var records: [CampusRecord]
    var purposeHistory: [CampusPurposeDay]
    var historyNote: String?
    var historySource: String?
    var updatedAt: Date?

    static func loading(for kind: MetricKind) -> MetricState {
        MetricState(
            status: .loading,
            value: nil,
            unit: kind.unit,
            note: "正在查询",
            history: [],
            records: [],
            purposeHistory: [],
            historyNote: nil,
            historySource: nil,
            updatedAt: nil
        )
    }

    static func unavailable(for kind: MetricKind, note: String = "暂时无法查询", status: MetricStatus = .unavailable) -> MetricState {
        MetricState(
            status: status,
            value: nil,
            unit: kind.unit,
            note: note,
            history: [],
            records: [],
            purposeHistory: [],
            historyNote: nil,
            historySource: nil,
            updatedAt: nil
        )
    }

    var isLowElectricityWarning: Bool {
        guard status == .ok, let value else { return false }
        return value <= 10
    }

    func snapshotDictionary() -> [String: Any] {
        var result: [String: Any] = [
            "status": status.rawValue,
            "unit": unit,
            "note": note,
        ]
        if let value { result["value"] = value }
        return result
    }
}

struct NativeDashboardSnapshot {
    let card: [String: Any]
    let net: [String: Any]
    let lighting: [String: Any]
    let air: [String: Any]
    var data: [String: Any] { ["card": card, "net": net, "lighting": lighting, "air": air] }
}

struct DashboardState: Codable, Equatable {
    var card: MetricState
    var net: MetricState
    var lighting: MetricState
    var air: MetricState
    var savedAt: Date?

    static var initial: DashboardState {
        DashboardState(
            card: .loading(for: .card),
            net: .loading(for: .net),
            lighting: .loading(for: .lighting),
            air: .loading(for: .air),
            savedAt: nil
        )
    }

    subscript(_ kind: MetricKind) -> MetricState {
        get {
            switch kind {
            case .card: return card
            case .net: return net
            case .lighting: return lighting
            case .air: return air
            }
        }
        set {
            switch kind {
            case .card: card = newValue
            case .net: net = newValue
            case .lighting: lighting = newValue
            case .air: air = newValue
            }
        }
    }

    func toSnapshot() -> NativeDashboardSnapshot {
        NativeDashboardSnapshot(
            card: card.snapshotDictionary(),
            net: net.snapshotDictionary(),
            lighting: lighting.snapshotDictionary(),
            air: air.snapshotDictionary()
        )
    }
}

struct LoginChallenge: Equatable {
    let challengeId: String
    let required: Bool
    let imageData: Data?
    let imageDataURI: String?
}
