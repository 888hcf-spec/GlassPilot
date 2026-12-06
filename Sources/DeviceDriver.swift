import Foundation
import Network
import SystemConfiguration

// MARK: - Driver errors (honest: every failure names the missing prerequisite)

enum DeviceError: LocalizedError {
    case unreachable(String)
    case noSession
    case httpStatus(Int, String)
    case invalidResponse
    case channelDown(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let detail):
            return "设备控制通道不通：\(detail)"
        case .noSession:
            return "没有建立设备会话：WDA 服务没有应答，请先确认配对与 VPN。"
        case .httpStatus(let code, let body):
            return "设备服务返回错误（HTTP \(code)）：\(body.prefix(200))"
        case .invalidResponse:
            return "设备服务返回了无法解析的数据。"
        case .channelDown(let reason):
            return "控制通道不可用：\(reason)"
        }
    }
}

// MARK: - WDA driver

/// WebDriverAgent HTTP 客户端。WDA 是手机上真实运行的控制服务（Poki / M-DSH 用的同一条路），
/// GlassPilot 只做客户端：连 loopback 127.0.0.1:8100 或经 LocalDevVPN 的 10.7.0.1:8100。
/// 通道不通时所有工具都返回明确的不可用错误，绝不伪造成功、绝不返回假截图假点击。
final class DeviceDriver {
    static let shared = DeviceDriver()

    /// 两个候选地址：本机回环与经 VPN 的回环。
    private let candidateHosts = ["127.0.0.1", "10.7.0.1"]
    private let port = 8100

    private var sessionID: String?
    private var activeHost: String?
    private let session = URLSession(configuration: .ephemeral)

    private init() {}

    var isConnected: Bool { sessionID != nil }

    var connectedHost: String? { activeHost }

    // MARK: Reachability probe

    /// 探测两个地址的 /status，返回第一个应答的主机；都不通时返回 nil。
    func probe() async -> String? {
        for host in candidateHosts {
            if await ping(host: host) { return host }
        }
        return nil
    }

    private func ping(host: String) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/status") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        do {
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    // MARK: Session

    /// 建会话。没有 WDA 应答就抛 unreachable，绝不假装建好了。
    func ensureSession() async throws -> String {
        if let sessionID, let host = activeHost, await ping(host: host) {
            return sessionID
        }
        sessionID = nil
        activeHost = nil
        guard let host = await probe() else {
            throw DeviceError.unreachable("127.0.0.1:8100 与 10.7.0.1:8100 都没有应答。缺失的前提可能是：WDA helper 未安装或未运行、DDI 未挂载、LocalDevVPN 未连接。请去设备页做一键检测。")
        }
        guard let url = URL(string: "http://\(host):\(port)/session") else {
            throw DeviceError.unreachable("控制地址无效。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["capabilities": ["alwaysMatch": ["platformName": "iOS", "automationName": "XCUITest"]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw DeviceError.httpStatus(code, String(data: data, encoding: .utf8) ?? "")
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let value = obj["value"] as? [String: Any],
                  let id = value["sessionId"] as? String, !id.isEmpty else {
                throw DeviceError.invalidResponse
            }
            sessionID = id
            activeHost = host
            return id
        } catch let error as DeviceError {
            throw error
        } catch {
            throw DeviceError.unreachable("建立会话失败：\(error.localizedDescription)")
        }
    }

    private func request(path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 15) async throws -> Any {
        let id = try await ensureSession()
        guard let host = activeHost,
              let url = URL(string: "http://\(host):\(port)/session/\(id)\(path)") else {
            throw DeviceError.noSession
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw DeviceError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                throw DeviceError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) else {
                throw DeviceError.invalidResponse
            }
            return obj
        } catch let error as DeviceError {
            throw error
        } catch {
            sessionID = nil
            throw DeviceError.unreachable("请求设备失败：\(error.localizedDescription)")
        }
    }

    private func valueOf(_ obj: Any) -> Any? {
        (obj as? [String: Any])?["value"]
    }

    // MARK: Tools (real WDA calls)

    /// 截图，返回 JPEG 数据。
    func screenshot() async throws -> Data {
        let obj = try await request(path: "/screenshot", timeout: 20)
        guard let base64 = valueOf(obj) as? String,
              let data = Data(base64Encoded: base64), !data.isEmpty else {
            throw DeviceError.invalidResponse
        }
        return data
    }

    /// 元素树（XML 文本）。模型读它来找可点的元素。
    func source() async throws -> String {
        let obj = try await request(path: "/source", timeout: 20)
        guard let xml = valueOf(obj) as? String else { throw DeviceError.invalidResponse }
        return xml
    }

    /// 点按一个逻辑点。
    func tap(x: Double, y: Double) async throws {
        _ = try await request(path: "/wda/tap/0", method: "POST", body: ["x": x, "y": y])
    }

    /// 滑动：W3C actions。
    func swipe(fromX: Double, fromY: Double, toX: Double, toY: Double, durationMs: Int = 300) async throws {
        let actions: [String: Any] = [
            "actions": [[
                "type": "pointer",
                "id": "finger1",
                "parameters": ["pointerType": "touch"],
                "actions": [
                    ["type": "pointerMove", "duration": 0, "x": fromX, "y": fromY],
                    ["type": "pointerDown", "button": 0],
                    ["type": "pause", "duration": max(50, durationMs)],
                    ["type": "pointerMove", "duration": max(50, durationMs), "x": toX, "y": toY],
                    ["type": "pointerUp", "button": 0],
                ],
            ]],
        ]
        _ = try await request(path: "/actions", method: "POST", body: actions)
    }

    /// 输入文本（当前聚焦的输入框）。
    func typeText(_ text: String) async throws {
        _ = try await request(path: "/keys", method: "POST", body: ["value": Array(text)])
    }

    /// 按系统键：home / lock / volumeUp / volumeDown。
    func pressKey(_ key: String) async throws {
        switch key {
        case "home":
            _ = try await request(path: "/wda/homescreen", method: "POST", body: [:])
        case "lock":
            _ = try await request(path: "/wda/lock", method: "POST", body: [:])
        case "volumeUp":
            _ = try await request(path: "/wda/pressButton", method: "POST", body: ["name": "volumeUp"])
        case "volumeDown":
            _ = try await request(path: "/wda/pressButton", method: "POST", body: ["name": "volumeDown"])
        case "back":
            _ = try await request(path: "/wda/pressButton", method: "POST", body: ["name": "back"])
        default:
            throw DeviceError.channelDown("不支持的按键：\(key)")
        }
    }

    /// 按 Bundle ID 启动应用。
    func launch(bundleId: String) async throws {
        _ = try await request(path: "/appium/app/launch", method: "POST", body: ["bundleId": bundleId])
    }

    /// 锁屏状态。
    func isLocked() async throws -> Bool {
        let obj = try await request(path: "/wda/locked")
        return (valueOf(obj) as? Bool) ?? false
    }

    /// 已安装应用列表（Bundle ID 与名称）。
    func installedApps() async throws -> [(bundleId: String, name: String)] {
        let obj = try await request(path: "/wda/apps/list", timeout: 20)
        guard let list = valueOf(obj) as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let bundleId = item["bundleId"] as? String else { return nil }
            return (bundleId: bundleId, name: item["name"] as? String ?? bundleId)
        }
    }

    /// 断开会话，释放通道。
    func disconnect() {
        sessionID = nil
        activeHost = nil
    }
}

// MARK: - RemotePairing discovery

/// 发现 remotepairingd：用 Network 框架在 lo0 上找 _remotepairing._tcp。
/// 端口每次启动都可能变，49152 只是 fallback——这里只报告“发现了服务”，不编造端口号。
final class RemotePairingDiscovery: NSObject, ObservableObject {
    @Published var foundServiceName: String?
    @Published var isBrowsing = false
    @Published var lastError: String?

    private var browser: NWBrowser?

    func start(timeoutSeconds: TimeInterval = 8) {
        stop()
        isBrowsing = true
        lastError = nil
        foundServiceName = nil
        let parameters = NWParameters.tcp
        let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed(let error):
                self.lastError = "发现服务失败：\(error.localizedDescription)"
                self.isBrowsing = false
            case .ready:
                break
            default:
                break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    self.foundServiceName = name
                    self.isBrowsing = false
                    self.stop()
                    return
                }
            }
        }
        self.browser = browser
        browser.start(queue: .main)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            guard let self, self.isBrowsing else { return }
            self.isBrowsing = false
            if self.foundServiceName == nil {
                self.lastError = "在本地网络里没有找到 remotepairingd（_remotepairing._tcp），可能 DDI 未挂载或配对未完成。"
            }
            self.stop()
        }
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
    }
}

// MARK: - LocalDevVPN checker

/// LocalDevVPN 检测：用 getifaddrs 找 up 状态且持有 10.7.0.0/16 段 IPv4 的接口。
/// 正确配置：Tunnel IP 10.7.0.2/30，Device IP 10.7.0.1/32。默认的 10.7.0.1.1/32 是错的。
enum VPNCheckResult: Equatable {
    case off
    case wrongTunnelIP(found: String)
    case ready(tunnelIP: String)

    var title: String {
        switch self {
        case .off: return "LocalDevVPN 未连接"
        case .wrongTunnelIP: return "Tunnel IP 配置错误"
        case .ready: return "LocalDevVPN 已连接"
        }
    }

    var detail: String {
        switch self {
        case .off:
            return "没有找到 10.7.0.0/16 段的隧道接口。请打开 LocalDevVPN，确认 Tunnel IP 为 10.7.0.2/30、Device IP 为 10.7.0.1/32，然后点 Connect。"
        case .wrongTunnelIP(let found):
            return "隧道已建立，但 Tunnel IP 是 \(found)，不是 10.7.0.2。去 LocalDevVPN → Settings → Network Configuration 改成 10.7.0.2/30，Device IP 保持 10.7.0.1/32，重新 Connect。"
        case .ready(let tunnelIP):
            return "隧道已建立，Tunnel IP \(tunnelIP)，Device IP 10.7.0.1。10.7.0.1 的连接会回环到本机。"
        }
    }
}

enum LocalDevVPNChecker {
    static func check() -> VPNCheckResult {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return .off }
        defer { freeifaddrs(ifaddr) }
        var found: [String] = []
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let cursor = current {
            let flags = Int32(cursor.pointee.ifa_flags)
            let isUp = (flags & Int32(IFF_UP)) != 0
            if isUp, let addr = cursor.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                if result == 0 {
                    let ip = String(cString: hostname)
                    if ip.hasPrefix("10.7.") {
                        found.append(ip)
                    }
                }
            }
            current = cursor.pointee.ifa_next
        }
        if found.isEmpty { return .off }
        if found.contains("10.7.0.2") { return .ready(tunnelIP: "10.7.0.2") }
        return .wrongTunnelIP(found: found.joined(separator: "、"))
    }
}

// MARK: - Device state evaluation

/// 综合判断设备状态：VPN → WDA 通道 → DDI 推断。DDI 只能由通道真实应答推断，绝不凭空宣称。
enum DeviceStateEvaluator {
    static func evaluate(vpn: VPNCheckResult, wdaReachable: Bool, paired: Bool) -> DeviceState {
        if !paired { return .notPaired }
        switch vpn {
        case .off:
            return .vpnOff
        case .wrongTunnelIP:
            return .vpnWrongIP
        case .ready:
            break
        }
        if !wdaReachable { return .wdaUnreachable }
        return .ready
    }
}
