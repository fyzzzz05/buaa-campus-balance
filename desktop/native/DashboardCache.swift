import Foundation
import CryptoKit

// Sanitized local dashboard cache for instant app startup.
// Never stores passwords, cookies or authentication tokens.
enum DashboardCache {
    private static let maxFileSize = 1_000_000

    static func file(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let digest = SHA256.hash(data: Data(user.utf8)).map { String(format: "%02x", $0) }.joined()
        return home
            .appendingPathComponent("Library/Application Support/CampusBalance/cache", isDirectory: true)
            .appendingPathComponent(digest + ".json")
    }

    static func read(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DashboardState? {
        let target = file(user: user, home: home)
        guard let data = try? Data(contentsOf: target), data.count <= maxFileSize else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DashboardState.self, from: data)
    }

    static func write(user: String, state: DashboardState, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let target = file(user: user, home: home)
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            var copy = state
            copy.savedAt = Date()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(copy)
            guard data.count <= maxFileSize else { return }
            try data.write(to: target, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            // Cache failure must never interrupt dashboard updates.
        }
    }

    static func clear(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let target = file(user: user, home: home)
        try? FileManager.default.removeItem(at: target)
    }
}
