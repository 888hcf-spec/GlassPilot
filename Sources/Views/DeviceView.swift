import SwiftUI
import UIKit

// MARK: - Device status store (shared by Chat header + Device page)

@MainActor
final class DeviceStatusStore: ObservableObject {
    @Published var state: DeviceState = .unknown
    @Published var vpn: VPNCheckResult = .off
    @Published var wdaReachable: Bool = false
    @Published var wdaHost: String?
    @Published var pairingService: String?
    @Published var isChecking = false
    @Published var lastCheckedAt: Date?

    var paired: Bool {
        // 配对信息是否在 Keychain 里（首次配对由受信任电脑完成，见 INSTALL.md）
        KeychainStore.shared.load(forKey: "glasspilot.remotePairingIdentity") != nil
    }

    /// 一键检测：VPN → remotepairingd → WDA 通道，逐项汇报。
    func runCheck() async {
        isChecking = true
        defer { isChecking = false }
        vpn = LocalDevVPNChecker.check()
        wdaHost = await DeviceDriver.shared.probe()
        wdaReachable = wdaHost != nil
        state = DeviceStateEvaluator.evaluate(vpn: vpn, wdaReachable: wdaReachable, paired: paired)
        lastCheckedAt = Date()
    }
}

// MARK: - Device view

struct DeviceView: View {
    @EnvironmentObject var deviceStatus: DeviceStatusStore
    @EnvironmentObject var engine: AgentEngine

    @State private var showPairingGuide = false
    @StateObject private var discovery = RemotePairingDiscovery()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 设备信息
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "iphone")
                                .font(.system(size: 22))
                                .foregroundStyle(GlassAccent.blue)
                            VStack(alignment: .leading) {
                                Text(UIDevice.current.name)
                                    .font(.headline)
                                Text("iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusDot(state: deviceStatus.state == .ready ? .ready : .warning)
                        }
                        HStack {
                            Text("配对状态")
                            Spacer()
                            Text(deviceStatus.state.title)
                                .foregroundStyle(deviceStatus.state == .ready ? .green : .orange)
                        }
                        .font(.subheadline)
                    }
                    .padding(14)
                }
                // 状态说明 + 引导
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(deviceStatus.state.title)
                            .font(.headline)
                        Text(deviceStatus.state.guide)
                            .font(.body)
                            .foregroundStyle(.secondary)
                        if let last = deviceStatus.lastCheckedAt {
                            Text("上次检测：\(last, format: .dateTime.hour().minute())")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                }
                // 一键检测
                Button {
                    Task { await runFullCheck() }
                } label: {
                    HStack {
                        if deviceStatus.isChecking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.shield")
                        }
                        Text(deviceStatus.isChecking ? "检测中…" : "一键检测")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(deviceStatus.isChecking)
                // 检测明细
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        checkRow(title: "LocalDevVPN", result: deviceStatus.vpn.title, detail: deviceStatus.vpn.detail, ok: deviceStatus.vpn == .ready(tunnelIP: "10.7.0.2"))
                        Divider()
                        checkRow(
                            title: "WDA 控制通道",
                            result: deviceStatus.wdaReachable ? "已连接（\(deviceStatus.wdaHost ?? ""):8100）" : "未连接",
                            detail: deviceStatus.wdaReachable ? "截图、元素树、点按、滑动、输入、启动应用均可调用。" : "127.0.0.1:8100 与 10.7.0.1:8100 都没有应答：确认 helper 已安装运行、DDI 已挂载、VPN 已连接。",
                            ok: deviceStatus.wdaReachable
                        )
                        Divider()
                        checkRow(
                            title: "RemotePairing 发现",
                            result: deviceStatus.pairingService.map { "发现服务 \($0)" } ?? "未发现",
                            detail: "remotepairingd 在 lo0 上用 _remotepairing._tcp 广播端口（每次启动都可能变，49152 只是 fallback）。没发现通常意味着 DDI 未挂载或配对未完成。",
                            ok: deviceStatus.pairingService != nil
                        )
                        Divider()
                        checkRow(
                            title: "首次配对",
                            result: deviceStatus.paired ? "配对信息已保存" : "未配对",
                            detail: deviceStatus.paired ? "配对身份存在本机 Keychain，之后不再需要电脑。" : "首次配对需要在受信任的电脑上做一次 host 配对（见安装说明），配对信息存入本机 Keychain。",
                            ok: deviceStatus.paired
                        )
                    }
                    .padding(14)
                }
                // 配对 / 断开
                HStack(spacing: 12) {
                    Button("配对教程") {
                        showPairingGuide = true
                    }
                    .buttonStyle(.bordered)
                    Button("断开通道", role: .destructive) {
                        DeviceDriver.shared.disconnect()
                        Task { await deviceStatus.runCheck() }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                // VPN 配置速查
                GlassCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("LocalDevVPN 配置速查")
                            .font(.headline)
                        Text("Tunnel IP：10.7.0.2/30\nDevice IP：10.7.0.1/32")
                            .font(.body)
                            .foregroundStyle(.secondary)
                        Text("默认的 10.7.0.1.1/32 是错的，收不到手机应答。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .padding(14)
                }
            }
            .padding(16)
        }
        .navigationTitle("设备")
        .sheet(isPresented: $showPairingGuide) {
            pairingGuideSheet
        }
    }

    private func runFullCheck() async {
        await deviceStatus.runCheck()
        discovery.start()
        // 等发现完成（最多 8 秒）
        try? await Task.sleep(nanoseconds: 8_500_000_000)
        deviceStatus.pairingService = discovery.foundServiceName
        await deviceStatus.runCheck()
    }

    private func checkRow(title: String, result: String, detail: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? .green : .orange)
                Text(title)
                    .font(.headline)
                Spacer()
                Text(result)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var pairingGuideSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("首次配对（只需要做一次）")
                        .font(.headline)
                    Text("1. 把 iPhone 连到一台你信任的电脑，解锁并点“信任”，在设置 → 隐私与安全性里打开“开发者模式”（手机会重启一次）。\n2. 在电脑上向 remotepairingd 申请一个 host 身份（见 INSTALL.md 的具体步骤），把配对信息交给 GlassPilot（首次启动时导入或粘贴）。\n3. 挂载开发者磁盘镜像（DDI）：来自 Xcode，或第三方镜像；iOS 27 重启后保留。\n4. 在手机上安装并启动 WDA helper（提供 127.0.0.1:8100 控制服务）。\n5. 安装 LocalDevVPN：Tunnel IP 10.7.0.2/30，Device IP 10.7.0.1/32，点 Connect。\n6. 回到设备页点“一键检测”，四项都通过就是已就绪。")
                        .font(.body)
                    Text("诚实说明：没有受信任的电脑做一次 host 配对，任何 App 都无法凭空获得控制通道；GlassPilot 不伪造配对状态。")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                .padding(16)
            }
            .navigationTitle("配对教程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showPairingGuide = false }
                }
            }
        }
    }
}
