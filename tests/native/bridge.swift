import Foundation
import Darwin

// Pure Swift integration test for CampusWidgetBridge (replaces the former Node.js test).
@main
enum WidgetBridgeTests {
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            fputs("FAIL (WidgetBridge): \(message)\n", stderr)
            exit(1)
        }
    }

    static func reserveFreePort() -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        check(fd >= 0, "socket created")
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        check(bound == 0, "ephemeral port bound")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        return UInt16(bigEndian: addr.sin_port)
    }

    static func sendRawHTTP(port: UInt16, raw: String) -> (status: Int, body: Data)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard ok == 0 else { return nil }
        let bytes = Array(raw.utf8)
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf.prefix(n))
        }
        guard let marker = data.range(of: Data("\r\n\r\n".utf8)),
              let headerText = String(data: data[..<marker.lowerBound], encoding: .utf8),
              let firstLine = headerText.components(separatedBy: "\r\n").first else { return nil }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, let code = Int(parts[1]) else { return nil }
        return (code, Data(data[marker.upperBound...]))
    }

    static func httpRequest(port: UInt16, method: String, path: String, headers: [String: String] = [:]) -> (status: Int, body: Data)? {
        var lines = ["\(method) \(path) HTTP/1.1"]
        var merged = headers
        if merged["Host"] == nil { merged["Host"] = "127.0.0.1:\(port)" }
        for (k, v) in merged { lines.append("\(k): \(v)") }
        let raw = lines.joined(separator: "\r\n") + "\r\n\r\n"
        return sendRawHTTP(port: port, raw: raw)
    }

    static func json(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            fputs("Usage: bridge-test <CampusWidgetBridge binary>\n", stderr)
            exit(1)
        }
        let bridgeSource = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("widget-bridge-test-\(UUID().uuidString)", isDirectory: true)
        let folder = tempDir.appendingPathComponent("Library/Application Support/CampusBalance", isDirectory: true)
        let binDir = tempDir.appendingPathComponent("bin", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let bridgeBin = binDir.appendingPathComponent("CampusWidgetBridge")
        try fm.copyItem(at: bridgeSource, to: bridgeBin)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridgeBin.path)

        let token = String(repeating: "b", count: 64)
        let tokenFile = tempDir.appendingPathComponent("token")
        try Data(token.utf8).write(to: tokenFile)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let snapshotFile = folder.appendingPathComponent("widget-snapshot.json")
        let accountFile = folder.appendingPathComponent("widget-account.json")
        let callsFile = folder.appendingPathComponent("calls")
        let failFlag = folder.appendingPathComponent("fail")
        try JSONSerialization.data(withJSONObject: ["updatedAt": formatter.string(from: Date()), "card": ["value": 12]]).write(to: snapshotFile)

        let helperBin = binDir.appendingPathComponent("CampusWidgetSnapshot")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helperBin)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helperBin.path)

        let workerBin = binDir.appendingPathComponent("CampusWidgetRefresh")
        let workerScript = """
        #!/bin/sh
        set -eu
        DIR="$HOME/Library/Application Support/CampusBalance"
        printf 'refresh\\n' >> "$DIR/calls"
        sleep 0.4
        if [ -f "$DIR/fail" ]; then exit 1; fi
        TS=$(date -u +"%Y-%m-%dT%H:%M:%S.000Z")
        printf '{"updatedAt":"%s","card":{"value":99}}' "$TS" > "$DIR/widget-snapshot.json"
        """
        try Data(workerScript.utf8).write(to: workerBin)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workerBin.path)

        let port = reserveFreePort()
        let process = Process()
        process.executableURL = bridgeBin
        process.arguments = [tokenFile.path]
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = tempDir.path
        env["CAMPUS_WIDGET_BRIDGE_PORT"] = String(port)
        process.environment = env
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        // Wait for bridge listener
        var ready = false
        for _ in 0..<60 {
            if httpRequest(port: port, method: "GET", path: "/snapshot") != nil { ready = true; break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        check(ready, "native bridge started")

        let auth = ["Authorization": "Bearer " + token]

        // Auth, host, origin, method hardening
        check(httpRequest(port: port, method: "GET", path: "/snapshot")?.status == 404, "unauthenticated snapshot refused")
        let initial = httpRequest(port: port, method: "GET", path: "/snapshot", headers: auth)
        check(initial?.status == 200, "authenticated snapshot succeeds")
        check((json(initial!.body)["card"] as? [String: Any])?["value"] as? Int == 12, "initial snapshot value")

        check(httpRequest(port: port, method: "POST", path: "/refresh")?.status == 404, "unauthenticated refresh refused")
        check(httpRequest(port: port, method: "POST", path: "/refresh", headers: auth.merging(["Origin": "https://example.com"]) { _, n in n })?.status == 404, "foreign origin refused")
        check(httpRequest(port: port, method: "POST", path: "/refresh", headers: auth.merging(["Host": "example.com"]) { _, n in n })?.status == 404, "foreign host refused")
        check(httpRequest(port: port, method: "GET", path: "/refresh", headers: auth)?.status == 404, "GET refresh refused")
        check(httpRequest(port: port, method: "POST", path: "/refresh", headers: auth)?.status == 409, "refresh requires opted-in account")
        check(!fm.fileExists(atPath: callsFile.path), "rejected requests never run worker")

        // Read-only account (autoRefresh: false) serves snapshot with canRefresh=false and rejects POST /refresh
        try JSONSerialization.data(withJSONObject: ["user": "student", "networkSamePassword": false, "autoRefresh": false]).write(to: accountFile)
        let roSnap = httpRequest(port: port, method: "GET", path: "/snapshot", headers: auth)
        check(roSnap?.status == 200 && json(roSnap!.body)["canRefresh"] as? Bool == false, "read-only widget serves snapshot with canRefresh=false")
        check(httpRequest(port: port, method: "POST", path: "/refresh", headers: auth)?.status == 409, "read-only widget rejects refresh")
        check(!fm.fileExists(atPath: callsFile.path), "read-only widget never executes worker")

        // Opt-in and test coalescing + busy indicator + recovery
        try JSONSerialization.data(withJSONObject: ["user": "student", "networkSamePassword": true, "autoRefresh": true]).write(to: accountFile)

        func snapshotState() -> [String: Any] {
            let res = httpRequest(port: port, method: "GET", path: "/snapshot", headers: auth)
            check(res?.status == 200, "snapshot readable")
            return json(res!.body)
        }
        func waitForIdle() -> [String: Any] {
            for _ in 0..<160 {
                let state = snapshotState()
                if state["refreshStartedAt"] == nil { return state }
                Thread.sleep(forTimeInterval: 0.025)
            }
            check(false, "background refresh never cleared activity state")
            return [:]
        }

        let first = httpRequest(port: port, method: "POST", path: "/refresh", headers: auth)
        let second = httpRequest(port: port, method: "POST", path: "/refresh", headers: auth)
        check(first?.status == 202 && second?.status == 202, "overlapping refresh requests return 202 immediately")

        let during = snapshotState()
        check((during["card"] as? [String: Any])?["value"] as? Int == 12, "old balance stays visible during refresh")
        check(during["refreshStartedAt"] is String, "activity timestamp exposed during refresh")

        let fresh = waitForIdle()
        check((fresh["card"] as? [String: Any])?["value"] as? Int == 99, "fresh balance available after worker finishes")
        let calls = try String(contentsOf: callsFile, encoding: .utf8)
        check(calls == "refresh\n", "overlapping requests coalesce into one worker invocation")

        // Failure keeps old balance and exposes refreshFailed; next success clears it
        try Data("1".utf8).write(to: failFlag)
        check(httpRequest(port: port, method: "POST", path: "/refresh", headers: auth)?.status == 202, "refresh accepted before worker fails")
        let afterFail = waitForIdle()
        check((afterFail["card"] as? [String: Any])?["value"] as? Int == 99, "worker failure preserves last good balance")
        check(afterFail["refreshFailed"] as? Bool == true, "worker failure sets refreshFailed")

        try fm.removeItem(at: failFlag)
        check(httpRequest(port: port, method: "POST", path: "/refresh", headers: auth)?.status == 202, "refresh recovers after failure")
        let recovered = waitForIdle()
        check(recovered["refreshFailed"] == nil, "refreshFailed cleared after successful refresh")

        print("Native widget bridge tests passed")
    }
}
