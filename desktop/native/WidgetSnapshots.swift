import Foundation

enum WidgetSnapshots {
    static var helperPath: String? {
        if let env = ProcessInfo.processInfo.environment["CAMPUS_WIDGET_HELPER"], env.hasPrefix("/") {
            return env
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("CampusWidgetSnapshot").path,
           FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        return nil
    }

    static var isAvailable: Bool {
        helperPath != nil
    }

    static func send(_ body: [String: Any]) throws {
        guard let helper = helperPath else { throw CampusHistoryError.invalid }
        let process = Process(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: helper)
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: body))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CampusHistoryError.invalid }
    }

    private static func sendAsync(_ body: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: body)
        guard let helper = helperPath else { throw CampusHistoryError.invalid }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let process = Process(), input = Pipe()
                    process.executableURL = URL(fileURLWithPath: helper)
                    process.standardInput = input
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    try process.run()
                    input.fileHandleForWriting.write(data)
                    try input.fileHandleForWriting.close()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else { throw CampusHistoryError.invalid }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func clear() throws { try send(["action": "clear"]) }
    static func clearAsync() async throws { try await sendAsync(["action": "clear"]) }

    static func publishFailure(reason: String = "更新失败") throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let unavailable: [String: Any] = ["value": NSNull(), "note": "更新失败", "updatedAt": NSNull()]
        try send([
            "updatedAt": formatter.string(from: Date()),
            "refreshError": reason,
            "card": unavailable,
            "network": unavailable,
            "lighting": unavailable,
            "air": unavailable,
        ])
    }

    private static func payload(for snapshot: NativeDashboardSnapshot, now: Date) -> [String: Any] {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let timestamp = f.string(from: now)
        func item(_ data: [String: Any], kind: String) -> [String: Any] {
            guard data["status"] as? String == "ok", let value = data["value"] as? Double, value.isFinite, value >= 0 else {
                return ["value": NSNull(), "note": "暂不可用", "updatedAt": NSNull()]
            }
            let source = data["note"] as? String ?? ""
            let note: String
            if kind == "network", source.range(of: #"^本期已用 \d+(?:\.\d+)? GB$"#, options: .regularExpression) != nil {
                note = source
            } else if kind == "power", source.range(of: #"^截至 \d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil {
                note = String(source.prefix(13))
            } else {
                note = "当前余额"
            }
            return ["value": value, "note": note, "updatedAt": timestamp]
        }
        return [
            "updatedAt": timestamp,
            "card": item(snapshot.card, kind: "card"),
            "network": item(snapshot.net, kind: "network"),
            "lighting": item(snapshot.lighting, kind: "power"),
            "air": item(snapshot.air, kind: "power"),
        ]
    }

    static func publish(_ snapshot: NativeDashboardSnapshot, now: Date = Date()) throws {
        try send(payload(for: snapshot, now: now))
    }

    static func publishAsync(_ snapshot: NativeDashboardSnapshot, now: Date = Date()) async throws {
        try await sendAsync(payload(for: snapshot, now: now))
    }
}
