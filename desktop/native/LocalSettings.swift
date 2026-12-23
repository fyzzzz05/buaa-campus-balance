import Foundation
import CryptoKit

struct DormSettings: Codable, Equatable {
    var dorm: String = ""
    var lighting: String = ""
    var air: String = ""

    func normalized() -> DormSettings {
        DormSettings(
            dorm: dorm.trimmingCharacters(in: .whitespacesAndNewlines),
            lighting: lighting.trimmingCharacters(in: .whitespacesAndNewlines),
            air: air.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func validate() throws {
        guard dorm.count <= 60, dorm.unicodeScalars.allSatisfy({ $0.value >= 32 }),
              lighting.range(of: #"^(?:\d{1,30})?$"#, options: .regularExpression) != nil,
              air.range(of: #"^(?:\d{1,30})?$"#, options: .regularExpression) != nil else {
            throw CampusHistoryError.invalid
        }
    }
}

enum LocalSettings {
    static func file(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let digest = SHA256.hash(data: Data(user.utf8)).map { String(format: "%02x", $0) }.joined()
        return home
            .appendingPathComponent("Library/Application Support/CampusBalance/users", isDirectory: true)
            .appendingPathComponent(digest + ".json")
    }

    static func read(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DormSettings {
        guard let data = try? Data(contentsOf: file(user: user, home: home)),
              let parsed = try? JSONDecoder().decode(DormSettings.self, from: data) else { return DormSettings() }
        let value = parsed.normalized()
        guard (try? value.validate()) != nil else { return DormSettings() }
        return value
    }

    static func write(user: String, value: DormSettings, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> DormSettings {
        let value = value.normalized()
        try value.validate()
        let target = file(user: user, home: home)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(value).write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return value
    }
}

// Local encrypted credential store (AES-256-GCM, 0600 permissions) under
// Application Support. Avoids macOS Keychain authorization prompts across
// ad-hoc rebuilds and in-place updates.
enum LocalCredentials {
    struct AutoLoginAccount: Codable, Equatable {
        let user: String
        let networkSamePassword: Bool
    }

    private static func baseDir(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/CampusBalance", isDirectory: true)
    }

    private static func keyFile(home: URL) -> URL {
        baseDir(home: home).appendingPathComponent(".credential-key")
    }

    static func credentialFile(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let digest = SHA256.hash(data: Data(user.utf8)).map { String(format: "%02x", $0) }.joined()
        return baseDir(home: home)
            .appendingPathComponent("credentials", isDirectory: true)
            .appendingPathComponent(digest + ".enc")
    }

    static func accountFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        baseDir(home: home).appendingPathComponent("auto-login.json")
    }

    private static func loadOrCreateKey(home: URL, createIfMissing: Bool) throws -> SymmetricKey {
        let url = keyFile(home: home)
        if let raw = try? Data(contentsOf: url), raw.count == 32 {
            return SymmetricKey(data: raw)
        }
        guard createIfMissing else { throw CampusHistoryError.invalid }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return key
    }

    static func save(
        user: String,
        password: String,
        networkSamePassword: Bool = false,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws {
        guard user.range(of: #"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#, options: .regularExpression) != nil,
              !password.isEmpty, password.utf8.count <= 1024,
              let plain = password.data(using: .utf8) else {
            throw CampusHistoryError.invalid
        }
        let key = try loadOrCreateKey(home: home, createIfMissing: true)
        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else { throw CampusHistoryError.invalid }

        let target = credentialFile(user: user, home: home)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try combined.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)

        let meta = AutoLoginAccount(user: user, networkSamePassword: networkSamePassword)
        let metaURL = accountFile(home: home)
        try JSONEncoder().encode(meta).write(to: metaURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metaURL.path)
    }

    static func read(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> String {
        let key = try loadOrCreateKey(home: home, createIfMissing: false)
        let data = try Data(contentsOf: credentialFile(user: user, home: home))
        let box = try AES.GCM.SealedBox(combined: data)
        let plain = try AES.GCM.open(box, using: key)
        guard let password = String(data: plain, encoding: .utf8), !password.isEmpty else {
            throw CampusHistoryError.invalid
        }
        return password
    }

    static func activeAccount(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AutoLoginAccount? {
        if let data = try? Data(contentsOf: accountFile(home: home)),
           let account = try? JSONDecoder().decode(AutoLoginAccount.self, from: data),
           account.user.range(of: #"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#, options: .regularExpression) != nil {
            return account
        }
        // Fallback to widget-account.json if present.
        let widgetAccount = baseDir(home: home).appendingPathComponent("widget-account.json")
        if let data = try? Data(contentsOf: widgetAccount),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let user = object["user"] as? String,
           user.range(of: #"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#, options: .regularExpression) != nil {
            return AutoLoginAccount(user: user, networkSamePassword: object["networkSamePassword"] as? Bool == true)
        }
        return nil
    }

    static func remove(user: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let target = credentialFile(user: user, home: home)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        let meta = accountFile(home: home)
        if FileManager.default.fileExists(atPath: meta.path) {
            try FileManager.default.removeItem(at: meta)
        }
    }
}
