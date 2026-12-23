import Foundation

@main enum WidgetRefresh {
    static func failureReason(for error: Error) -> String {
        switch CampusDiagnostics.issue(error).code {
        case .verificationRequired:
            return "需打开 App 验证"
        case .credentialsRejected, .loginRequired, .loginRejected, .keychain:
            return "需重新登录"
        case .offline, .dns, .connection, .timeout:
            return "网络不可用"
        default:
            return "更新失败"
        }
    }

    static func isTransientNetworkError(_ error: Error) -> Bool {
        switch CampusDiagnostics.issue(error).code {
        case .offline, .dns, .connection, .timeout:
            return true
        default:
            return false
        }
    }

    static func main() async {
        do {
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CampusBalance")
            let data = try Data(contentsOf: dir.appendingPathComponent("widget-account.json"))
            guard let config = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  config["autoRefresh"] as? Bool != false,
                  let user = config["user"] as? String,
                  user.range(of: #"^[A-Za-z0-9][A-Za-z0-9@._-]{1,64}$"#, options: .regularExpression) != nil else {
                exit(1)
            }
            let samePassword = config["networkSamePassword"] as? Bool == true
            let password = try LocalCredentials.read(user: user)

            // Retry once after 8s if Mac just woke from sleep and networking is still coming up.
            var client = NativeSchoolClient()
            let current: NativeSchoolSession
            do {
                current = try await client.login(user: user, password: password, networkSamePassword: samePassword)
            } catch {
                guard isTransientNetworkError(error) else { throw error }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                client = NativeSchoolClient()
                current = try await client.login(user: user, password: password, networkSamePassword: samePassword)
            }

            let dashboard = NativeDashboard(client: client, current: current, autoLogin: false)
            let snapshot = await dashboard.refresh(balanceOnly: true)
            try WidgetSnapshots.publish(snapshot)
        } catch {
            _ = CampusDiagnostics.report(error, stage: .autoLogin)
            try? WidgetSnapshots.publishFailure(reason: failureReason(for: error))
            exit(1)
        }
    }
}
