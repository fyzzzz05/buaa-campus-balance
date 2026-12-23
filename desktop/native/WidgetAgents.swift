import Foundation
import CryptoKit

enum WidgetAgents {
    private static let label = "edu.buaa.campusbalance.widget-refresh"
    private static let bridgeLabel = "edu.buaa.campusbalance.widget-bridge"
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static var agents: URL { home.appendingPathComponent("Library/LaunchAgents", isDirectory: true) }
    private static var config: URL { home.appendingPathComponent("Library/Application Support/CampusBalance/widget-account.json") }
    private static func plist(_ label: String) -> URL { agents.appendingPathComponent(label + ".plist") }

    // Twice-daily schedule (08:30 and 20:30) keeps desktop widgets fresh even if the Mac slept through the morning run.
    static let refreshSchedule: [[String: Int]] = [
        ["Hour": 8, "Minute": 30],
        ["Hour": 20, "Minute": 30],
    ]

    private static func launchctl(_ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private static func launchctlAsync(_ args: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do { continuation.resume(returning: try launchctl(args)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func uidDomain() -> String { "gui/\(getuid())" }

    private static func write(_ value: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func buildIdentity(resources: URL) -> String? {
        guard let token = try? Data(contentsOf: resources.appendingPathComponent("widget-token")), !token.isEmpty else { return nil }
        return SHA256.hash(data: token).map { String(format: "%02x", $0) }.joined()
    }

    private static func account(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func ownsSnapshot(user: String, accountFile: URL? = nil) -> Bool {
        account(at: accountFile ?? config)?["user"] as? String == user
    }

    // Reuse registered jobs only when identity, auto-refresh policy, executable
    // paths and schedule all match. Otherwise the caller replaces them.
    static func matches(
        configValue: [String: Any],
        refresh: [String: Any]?,
        bridge: [String: Any],
        user: String,
        same: Bool,
        autoRefresh: Bool = true,
        resources: URL
    ) -> Bool {
        guard let identity = buildIdentity(resources: resources), configValue["widgetBuild"] as? String == identity else { return false }
        let expectedBridge = resources.appendingPathComponent("CampusWidgetBridge").path
        let expectedToken = resources.appendingPathComponent("widget-token").path
        let storedAutoRefresh = configValue["autoRefresh"] as? Bool ?? true
        guard configValue["user"] as? String == user,
              configValue["networkSamePassword"] as? Bool == same,
              storedAutoRefresh == autoRefresh,
              bridge["ProgramArguments"] as? [String] == [expectedBridge, expectedToken],
              bridge["RunAtLoad"] as? Bool == true,
              bridge["KeepAlive"] as? Bool == true else {
            return false
        }
        if !autoRefresh {
            return refresh == nil
        }
        guard let refresh else { return false }
        let expectedRefresh = resources.appendingPathComponent("CampusWidgetRefresh").path
        let expectedHelper = resources.appendingPathComponent("CampusWidgetSnapshot").path
        let schedule = refresh["StartCalendarInterval"] as? [[String: Int]]
        let environment = refresh["EnvironmentVariables"] as? [String: String]
        return refresh["ProgramArguments"] as? [String] == [expectedRefresh] &&
            environment?["CAMPUS_WIDGET_HELPER"] == expectedHelper &&
            schedule == refreshSchedule &&
            refresh["RunAtLoad"] as? Bool == true
    }

    static func isCurrentAsync(user: String, same: Bool, autoRefresh: Bool = true, resources: URL) async -> Bool {
        func readPlist(_ id: String) -> [String: Any]? {
            guard let data = try? Data(contentsOf: plist(id)) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
        guard let configValue = account(at: config),
              let bridge = readPlist(bridgeLabel),
              matches(
                configValue: configValue,
                refresh: readPlist(label),
                bridge: bridge,
                user: user,
                same: same,
                autoRefresh: autoRefresh,
                resources: resources
              ) else {
            return false
        }
        let bridgeRunning = (try? await launchctlAsync(["print", uidDomain() + "/" + bridgeLabel])) == 0
        guard bridgeRunning else { return false }
        if autoRefresh {
            return (try? await launchctlAsync(["print", uidDomain() + "/" + label])) == 0
        }
        return (try? await launchctlAsync(["print", uidDomain() + "/" + label])) != 0
    }

    static func disableAsync() async throws {
        for id in [label, bridgeLabel] {
            _ = try? await launchctlAsync(["bootout", uidDomain() + "/" + id])
            var stopped = false
            for attempt in 0..<30 {
                if (try? await launchctlAsync(["print", uidDomain() + "/" + id])) != 0 { stopped = true; break }
                if attempt < 29 { try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            guard stopped else { throw CampusHistoryError.invalid }
            if FileManager.default.fileExists(atPath: plist(id).path) { try FileManager.default.removeItem(at: plist(id)) }
        }
        if FileManager.default.fileExists(atPath: config.path) { try FileManager.default.removeItem(at: config) }
    }

    static func enableAsync(user: String, networkSamePassword: Bool, autoRefresh: Bool = true, resources: URL) async throws {
        guard user.range(of: #"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#, options: .regularExpression) != nil else { throw CampusHistoryError.invalid }
        let refresh = resources.appendingPathComponent("CampusWidgetRefresh").path
        let bridge = resources.appendingPathComponent("CampusWidgetBridge").path
        let helper = resources.appendingPathComponent("CampusWidgetSnapshot").path
        let token = resources.appendingPathComponent("widget-token").path
        let requiredPaths = autoRefresh ? [refresh, bridge, helper, token] : [bridge, helper, token]
        guard requiredPaths.allSatisfy({ FileManager.default.fileExists(atPath: $0) }) else { throw CampusHistoryError.invalid }
        guard let identity = buildIdentity(resources: resources) else { throw CampusHistoryError.invalid }

        try await disableAsync()
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONSerialization.data(withJSONObject: [
            "user": user,
            "networkSamePassword": networkSamePassword,
            "autoRefresh": autoRefresh,
            "widgetBuild": identity,
        ]).write(to: config, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)

        try write(["Label": bridgeLabel, "ProgramArguments": [bridge, token], "RunAtLoad": true, "KeepAlive": true], to: plist(bridgeLabel))
        guard try await launchctlAsync(["bootstrap", uidDomain(), plist(bridgeLabel).path]) == 0 else { throw CampusHistoryError.invalid }

        if autoRefresh {
            try write([
                "Label": label,
                "ProgramArguments": [refresh],
                "EnvironmentVariables": ["CAMPUS_WIDGET_HELPER": helper],
                "RunAtLoad": true,
                "StartCalendarInterval": refreshSchedule,
            ], to: plist(label))
            guard try await launchctlAsync(["bootstrap", uidDomain(), plist(label).path]) == 0 else {
                _ = try? await launchctlAsync(["bootout", uidDomain() + "/" + bridgeLabel])
                throw CampusHistoryError.invalid
            }
        }
    }
}
