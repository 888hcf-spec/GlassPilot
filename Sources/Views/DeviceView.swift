import SwiftUI
import UIKit

// MARK: - Device view (built around DeviceConnectionManager)

struct DeviceView: View {
    @EnvironmentObject var connection: DeviceConnectionManager

    @State private var showPairingGuide = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 设备信息 + 当前状态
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
                            StatusDot(state: connection.state.dotState)
                        }
                        HStack {
                            Text("控制能力")
                            Spacer()
                            Text(connection.state.isReady ? "可用" : "不可用")
                                .foregroundStyle(connection.state.isReady ? .green : .orange)
                        }
                        .font(.subheadline)
                        Text(connection.state.title)
                            .font(.headline)
                        Text(connection.state.guide)
                            .font(.body)
                            .foregroundStyle(.secondary)
                        Text(connection.state.nextStep)
                            .font(.callout)
                            .foregroundStyle(GlassAccent.blue)
                        if let last = connection.lastCheckedAt {
                            Text("上次检测：\(last, format: .dateTime.hour().minute())")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let error = connection.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(14)
                }
                // 一键检测（带重试）
                Button {
                    Task { await connection.check() }
                } label: {
                    HStack {
                        if connection.isChecking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.shield")
                        }
                        Text(connection.isChecking ? "检测中…" : "一键检测")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(connection.isChecking)
                if connection.attemptCount > 1 && !connection.state.isReady {
                    Text("已尝试 \(connection.attemptCount) 次（最多 3 次，失败后自动退避重试）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // 检测明细
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        checkRow(
                            title: "首次配对",
                            result: connection.paired ? "配对信息已保存" : "未配对",
                            detail: connection.paired ? "配对身份存在本机 Keychain，之后不再需要电脑。" : "首次配对需要做一次 host 配对（见下方配对引导）。",
                            ok: connection.paired
                        )
                        Divider()
                        checkRow(
                            title: "LocalDevVPN",
                            result: connection.vpn.title,
                            detail: connection.vpn.detail,
                            ok: connection.vpn == .ready(tunnelIP: "10.7.0.2")
                        )
                        Divider()
                        checkRow(
                            title: "WDA 控制通道",
                            result: connection.wdaReachable ? "已连接（\(connection.wdaHost ?? ""):8100）" : "未连接",
                            detail: connection.wdaReachable ? "截图、元素树、点按、滑动、输入、启动应用均可调用。" : "127.0.0.1:8100 与 10.7.0.1:8100 都没有应答：确认 helper 已安装运行、DDI 已挂载、VPN 已连接。",
                            ok: connection.wdaReachable
                        )
                        Divider()
                        checkRow(
                            title: "RemotePairing 发现",
                            result: connection.pairingService.map { "发现服务 \($0)" } ?? "未发现",
                            detail: "remotepairingd 在 lo0 上用 _remotepairing._tcp 广播端口（每次启动都可能变，49152 只是 fallback）。没发现通常意味着 DDI 未挂载或配对未完成。",
                            ok: connection.pairingService != nil
                        )
                        Divider()
                        checkRow(
                            title: "开发者磁盘镜像（DDI）",
                            result: connection.state.isReady ? "已验证" : "未验证",
                            detail: connection.state.isReady ? "控制通道有真实应答，DDI 已就绪。" : "DDI 只能由通道是否真实应答推断：remotepairingd 有应答但 WDA 不应答时，最可能就是 DDI 未挂载。没应答就报“未验证”，不假装已挂载。",
                            ok: connection.state.isReady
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
                        connection.disconnect()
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
                        Text("GlassPilot 不能替 LocalDevVPN 启动 VPN：它是独立的 App Store 应用，只能由你自己打开并点 Connect；GlassPilot 只检测它的真实连接状态。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Link("在 App Store 打开 LocalDevVPN", destination: URL(string: "https://apps.apple.com/app/localdevvpn/id6755608044")!)
                            .font(.callout)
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
                VStack(alignment: .leading, spacing: 14) {
                    Text("首次配对（只需要做一次）")
                        .font(.headline)
                    // 路径 A：已验证
                    VStack(alignment: .leading, spacing: 6) {
                        Text("路径 A：借一台受信任的电脑一次（已验证）")
                            .font(.headline)
                        Text("1. 把 iPhone 连到一台你信任的电脑，解锁并点“信任”，在设置 → 隐私与安全性里打开“开发者模式”（手机会重启一次）。\n2. 在电脑上向 remotepairingd 申请一个 host 身份（见 INSTALL.md 的具体步骤），把配对信息交给 GlassPilot（首次启动时导入或粘贴）。\n3. 挂载开发者磁盘镜像（DDI）：来自 Xcode，或第三方镜像；iOS 27 重启后保留。\n4. 在手机上安装并启动 WDA helper（提供 127.0.0.1:8100 控制服务）。\n5. 安装 LocalDevVPN：Tunnel IP 10.7.0.2/30，Device IP 10.7.0.1/32，点 Connect。\n6. 回到设备页点“一键检测”，四项都通过就是已就绪。")
                            .font(.body)
                    }
                    // 路径 B：未实现
                    VStack(alignment: .leading, spacing: 6) {
                        Text("路径 B：iOS 27 在手机设置里直接配对（未实现）")
                            .font(.headline)
                        Text("iOS 27 允许手机在“设置 › 隐私与安全性 › 开发者模式 › 与 … 配对”里直接与一个应用配对：应用广播自己是可配对 host，手机索要 6 位 PIN，应用显示 PIN，用户在手机上输入。Pinky 已在 iPhone 13 mini（iOS 27.0.1）上验证过这条路（2026-11-12，第一次就成功）。")
                            .font(.body)
                        Text("GlassPilot 还没实现这条路：要实现 RemotePairing responder 协议（Bonjour 广播 + M1–M6 握手 + PIN 生成与展示 + 配对身份存 Keychain），并在真机上验证。这是后续工作的第一位。实现之前，请走路径 A。")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    Text("诚实说明：没有受信任的电脑做一次 host 配对（或走通路径 B），任何 App 都无法凭空获得控制通道；GlassPilot 不伪造配对状态。")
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
