import Foundation
import SwiftUI

// MARK: - Connection state machine
// 显式连接状态机：每个状态都有原因和下一步，绝不伪造“已就绪”。
// DDI 一项是推断：remotepairingd 有应答但 WDA 不应答时，最可能的原因是 DDI 未挂载；
// 这是推断不是证明，文案里写清楚。

enum ConnectionState: Equatable {
    case notChecked
    case checking(attempt: Int)
    case needsPairing
    case vpnOff
    case vpnWrongIP(found: String)
    case wdaUnreachable
    case ddiUnverified
    case ready

    var title: String {
        switch self {
        case .notChecked: return "尚未检测"
        case .checking(let attempt): return "检测中（第 \(attempt) 次）"
        case .needsPairing: return "未配对"
        case .vpnOff: return "LocalDevVPN 未连接"
        case .vpnWrongIP: return "LocalDevVPN 配置错误"
        case .wdaUnreachable: return "设备控制通道不通"
        case .ddiUnverified: return "开发者磁盘镜像未验证"
        case .ready: return "已就绪"
        }
    }

    var guide: String {
        switch self {
        case .notChecked:
            return "还没有检测过这台 iPhone 的控制条件。点“一键检测”，逐项检查配对、VPN 与控制通道。"
        case .checking:
            return "正在检查配对、VPN 与控制通道，请稍等。"
        case .needsPairing:
            return "本机 Keychain 里没有配对身份。首次配对需要做一次 host 配对（见下方配对引导），完成后不再需要电脑。"
        case .vpnOff:
            return "没有找到 10.7.0.0/16 段的隧道接口。请打开 LocalDevVPN，确认 Tunnel IP 为 10.7.0.2/30、Device IP 为 10.7.0.1/32，然后点 Connect。"
        case .vpnWrongIP(let found):
            return "隧道已建立，但 Tunnel IP 是 \(found)，不是 10.7.0.2。去 LocalDevVPN → Settings → Network Configuration 改成 10.7.0.2/30，Device IP 保持 10.7.0.1/32，重新 Connect。"
        case .wdaUnreachable:
            return "127.0.0.1:8100 与 10.7.0.1:8100 都没有应答：确认 WDA helper 已安装并运行、DDI 已挂载、VPN 已连接，再点一次检测。"
        case .ddiUnverified:
            return "remotepairingd 有应答，但 WDA 控制服务不应答。最可能的原因是开发者磁盘镜像（DDI）未挂载：它来自 Xcode 或第三方镜像，iOS 27 重启后保留。这是根据通道应答做的推断，不是直接检测；挂载 DDI 后再检测一次。"
        case .ready:
            return "控制通道已通：可以截图、读屏、点按、滑动、输入、启动应用。"
        }
    }

    var nextStep: String {
        switch self {
        case .notChecked, .checking:
            return "点“一键检测”开始检查。"
        case .needsPairing:
            return "下一步：按配对引导完成首次配对。"
        case .vpnOff:
            return "下一步：打开 LocalDevVPN 并点 Connect。"
        case .vpnWrongIP:
            return "下一步：把 Tunnel IP 改成 10.7.0.2/30 后重新 Connect。"
        case .wdaUnreachable:
            return "下一步：确认 helper 与 VPN 后，点“重新检测”。"
        case .ddiUnverified:
            return "下一步：挂载 DDI 后，点“重新检测”。"
        case .ready:
            return "可以去聊天页下达任务了。"
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var dotState: StatusDot.State {
        switch self {
        case .ready: return .ready
        case .checking: return .busy
        case .notChecked: return .off
        default: return .warning
        }
    }
}

// MARK: - Device connection manager (independent module)

/// 设备连接管理：状态机、一键检测（带重试）、前后台重验。只检测和引导，不启动 LocalDevVPN 本身
/// （它是独立的 App Store 应用，GlassPilot 无法替它启动 VPN），不伪造任何状态。
@MainActor
final class DeviceConnectionManager: ObservableObject {
    @Published var state: ConnectionState = .notChecked
    @Published var vpn: VPNCheckResult = .off
    @Published var wdaReachable = false
    @Published var wdaHost: String?
    @Published var pairingService: String?
    @Published var isChecking = false
    @Published var lastCheckedAt: Date?
    @Published var lastError: String?
    @Published var attemptCount = 0
    @Published var wasInterruptedInBackground = false

    private let discovery = RemotePairingDiscovery()

    /// 配对身份是否在 Keychain 里（首次配对由受信任电脑完成，或 iOS 27 设置内配对）。
    var paired: Bool {
        KeychainStore.shared.load(forKey: "glasspilot.remotePairingIdentity") != nil
    }

    /// 一键检测：VPN → remotepairingd → WDA 通道，逐项汇报。
    /// WDA 不通时最多重试 3 次（退避 1s、2s），因为隧道刚建立时服务可能还没起来。
    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        lastError = nil
        attemptCount = 0
        for attempt in 1...3 {
            attemptCount = attempt
            state = .checking(attempt: attempt)
            await runOnePass()
            if state.isReady { break }
            let retryable: Bool
            switch state {
            case .wdaUnreachable, .ddiUnverified:
                retryable = true
            default:
                retryable = false
            }
            if !retryable || attempt == 3 { break }
            lastError = "第 \(attempt) 次检测未通过，\(attempt == 1 ? 1 : 2) 秒后重试…"
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
        }
        if !state.isReady, case .checking = state {
            state = .wdaUnreachable
        }
        lastCheckedAt = Date()
    }

    /// 一次完整检查：VPN 状态、RemotePairing 发现、WDA 探测。
    private func runOnePass() async {
        vpn = LocalDevVPNChecker.check()
        discovery.start()
        // 等发现完成（最多 8 秒，discovery 自己会停）
        try? await Task.sleep(nanoseconds: 8_500_000_000)
        pairingService = discovery.foundServiceName
        wdaHost = await DeviceDriver.shared.probe()
        wdaReachable = wdaHost != nil
        state = evaluate()
    }

    private func evaluate() -> ConnectionState {
        if !paired { return .needsPairing }
        switch vpn {
        case .off:
            return .vpnOff
        case .wrongTunnelIP(let found):
            return .vpnWrongIP(found: found)
        case .ready:
            break
        }
        if !wdaReachable {
            // remotepairingd 有应答但 WDA 不应答：DDI 未挂载是最可能的原因（推断）。
            if pairingService != nil { return .ddiUnverified }
            return .wdaUnreachable
        }
        return .ready
    }

    /// 回到前台时调用：上次检测超过 60 秒，或后台可能中断过，才重新验证；不重复启动检测。
    func refreshIfNeeded() {
        guard !isChecking else { return }
        let stale: Bool
        if let last = lastCheckedAt {
            stale = Date().timeIntervalSince(last) > 60 || wasInterruptedInBackground
        } else {
            stale = true
        }
        guard stale else { return }
        wasInterruptedInBackground = false
        Task { await check() }
    }

    /// 进入后台时调用：通道可能已中断，回来后重验。
    func noteBackgrounded() {
        if state.isReady {
            wasInterruptedInBackground = true
        }
    }

    /// 断开通道并重新检测。
    func disconnect() {
        DeviceDriver.shared.disconnect()
        Task { await check() }
    }
}
