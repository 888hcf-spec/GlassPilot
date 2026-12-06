import SwiftUI

// MARK: - Settings view

struct SettingsView: View {
    @EnvironmentObject var approvalManager: ApprovalManager
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var providerStore: ProviderStore

    @AppStorage("glasspilot.reduceCompanionMotion") private var reduceMotion = false
    @AppStorage("glasspilot.requireBiometrics") private var requireBiometrics = true
    @AppStorage("glasspilot.glassEnabled") private var glassEnabled = true

    @State private var showClearConfirm = false
    @State private var showAbout = false

    var body: some View {
        List {
            Section("应用") {
                HStack {
                    Image("Companion")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading) {
                        Text("GlassPilot")
                            .font(.headline)
                        Text("版本 1.0.2（build 3）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Pio")
                        .font(.caption)
                        .foregroundStyle(GlassAccent.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .liquidGlassCapsule()
                }
                Button("关于项目") {
                    showAbout = true
                }
                Link("GitHub 项目地址", destination: URL(string: "https://github.com/888hcf-spec/glasspilot")!)
            }
            Section("模型管理") {
                NavigationLink {
                    ProvidersView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("API 与模型")
                        Text(providerStore.defaultConfig == nil ? "尚未配置模型" : "默认：\(providerStore.defaultConfig!.model)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("支持 DeepSeek / OpenAI / Gemini / Claude 与 OpenAI 兼容接口；Key 只存本机 Keychain。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("权限管理") {
                Toggle("高风险操作需要 Face ID / 密码确认", isOn: $requireBiometrics)
                    .onChange(of: requireBiometrics) { _, value in
                        approvalManager.requireBiometricsForHighRisk = value
                    }
                NavigationLink("审批记录（\(approvalManager.history.count)）") {
                    approvalHistoryList
                }
                Text("发送消息、删除、购买、支付、发布内容、改重要设置、访问敏感信息都必须经过你批准。Agent 不能自己批准。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("吉祥物") {
                Toggle("关闭复杂动画（只保留呼吸和眨眼）", isOn: $reduceMotion)
                Text("Pio 是你的玻璃球小伙伴：呼吸、眨眼、思考时倾斜、成功时庆祝跳跃。点它可以打招呼。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("外观") {
                Toggle("液态玻璃效果", isOn: $glassEnabled)
                Text("关闭后用系统材质代替玻璃效果。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("隐私与数据") {
                Text("API Key 只存本机 Keychain；任务历史只存本机 SwiftData；屏幕截图不上传到任何地方，只传给正在使用的模型服务商。")
                    .font(.callout)
                Button("清除全部数据（模型 Key、任务历史、技能）", role: .destructive) {
                    showClearConfirm = true
                }
            }
        }
        .navigationTitle("设置")
        .alert("清除全部数据？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("清除", role: .destructive) {
                clearAll()
            }
        } message: {
            Text("会删除本机保存的所有 API Key、任务历史和技能，不可恢复。")
        }
        .sheet(isPresented: $showAbout) {
            aboutSheet
        }
        .onAppear {
            approvalManager.requireBiometricsForHighRisk = requireBiometrics
        }
    }

    private var approvalHistoryList: some View {
        List {
            if approvalManager.history.isEmpty {
                Text("还没有审批记录。")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(approvalManager.history) { approval in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(approval.actionDescription)
                                .font(.body)
                                .lineLimit(2)
                            Text(approval.createdAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(approval.state == .approved ? "已批准" : "已拒绝")
                            .font(.caption)
                            .foregroundStyle(approval.state == .approved ? .green : .red)
                    }
                }
            }
        }
        .navigationTitle("审批记录")
    }

    private var aboutSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("GlassPilot 是一款 iPhone AI Agent：你说话，它看屏幕、做规划、一步步帮你操作手机。")
                        .font(.body)
                    Text("核心能力：配对 iPhone、接入 DeepSeek / OpenAI / Gemini / Claude 等模型、Agent 多步骤执行、权限审批、任务历史。")
                        .font(.body)
                    Text("诚实说明：设备控制需要 WDA helper、开发者磁盘镜像（DDI）与 LocalDevVPN 三者就位；首次配对仍需一台受信任的电脑做一次 host 配对。没有通道时，Agent 只做聊天与规划，不伪造操作。")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Text("开源协议：MIT。原理参考 Pinky（Apache-2.0）的公开设计，代码全部原创编写。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("关于 GlassPilot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAbout = false }
                }
            }
        }
    }

    private func clearAll() {
        KeychainStore.shared.deleteAllKeys()
        historyStore.clearAll()
        for config in providerStore.configs {
            providerStore.clearKey(for: config)
        }
    }
}
