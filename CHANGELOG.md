# Changelog

## v1.0.1 — 2026-12-06

只改打包，不改功能。

- 去掉构建里的 Widget Extension（Live Activity 扩展）：v1.0.0 的 IPA 里嵌了一个 GlassPilotWidget.appex，全能签导入时浅层扫描找不到可用的主包（Payload/*.app/Info.plist），导入失败；去掉扩展后 IPA 恢复成单个主包，和已验证可导入的 GlassMind 结构一致。Live Activity 相关代码仍在 App 内（调用失败时静默跳过），锁屏实时活动暂不可用，等扩展恢复后再开。
- 版本号 1.0.1（build 2），其余与 v1.0.0 相同。

## v1.0.0 — 2026-12-06

首个正式版本。

- AI Agent：用户指令 → 模型分析（带工具）→ 执行工具 → 观察屏幕 → 验证结果 → 下一步 → 汇报。
- 设备控制：纯 Swift WDA HTTP 客户端（截图、元素树、点按、滑动、输入、按键、启动应用、锁屏状态），探测 127.0.0.1:8100 与 10.7.0.1:8100。
- 配对与检测：RemotePairing 发现（_remotepairing._tcp）、LocalDevVPN 检测（10.7.0.0/16 接口、Tunnel IP 判断）、一键检测、每态引导文案。
- 模型接入：DeepSeek、OpenAI、Gemini、Claude、OpenAI 兼容协议；自定义 Base URL、Key、模型名；连接测试；流式输出；Key 只存 Keychain。
- 权限审批：独立 ApprovalManager，敏感操作必须用户批准，高风险可要求 Face ID / 密码；Agent 不能自己批准。
- 吉祥物 Pio：玻璃球小伙伴 + 飞行员光环，呼吸、眨眼、倾斜、弹跳、庆祝动画全 SwiftUI；状态与 Agent 真实执行状态绑定；下方液态玻璃状态胶囊。
- 实时任务栏：顶部任务胶囊（应用、动作、第 x/y 步、用时、暂停/停止）、液态玻璃详情面板、实时动态时间线、随时插话、暂停/继续/停止。
- Live Activity：锁屏显示任务标题、当前步骤、进度、停止按钮（深链回 App 停止）；iPhone 13 无灵动岛。
- 任务历史与回放：步骤、授权记录、暂停/继续记录、最终结果；成功任务可保存为技能（保存前提醒清除敏感内容，一键清除）。
- Liquid Glass：原生 glassEffect（iOS 26+）+ ultraThinMaterial 回退，统一视觉语言，深浅色适配。

### 已知问题

- 没有任何模型用真实 API Key 做过联网测试；多轮工具调用、真机控制、Live Activity 锁屏显示需要在真机上验证。
- 设备控制需要 WDA helper、DDI、LocalDevVPN 三者就位；首次配对仍需一台受信任的电脑做一次 host 配对。
- Agent 循环的模型回合暂用非流式工具调用（流式输出已在 Provider 层实现，供纯聊天使用）。
- 语音输入需要系统语音识别授权；无网络时不可用。
- 屏幕预览依赖控制通道；通道不通时不显示。
