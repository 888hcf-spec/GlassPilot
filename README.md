# GlassPilot

GlassPilot 是一款 iPhone AI Agent：你说话，它看屏幕、做规划、一步步帮你操作手机。

![GlassPilot](Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png)

- **一句话任务**：输入「打开设置，找到 Wi-Fi，查看当前连接的网络」，Pio 会看屏幕、规划步骤、点按滑动输入，最后汇报结果。
- **吉祥物 Pio**：一颗半透明玻璃球小伙伴，带飞行员光环。它的表情和状态胶囊直接跟着 Agent 的真实执行状态走：思考、执行、等授权、成功、失败，一看就知道。
- **实时任务栏**：任务运行时顶部出现任务胶囊（当前应用、当前动作、第 x/y 步、用时、暂停/停止），点开是液态玻璃详情面板：计划、步骤、屏幕预览、实时动态。锁屏上还有 Live Activity（iPhone 13 没有灵动岛，Live Activity 只出现在锁屏）。
- **权限审批**：发送消息、删除、购买、支付、发布、改重要设置、访问敏感信息，必须你点头；Agent 不能自己批准自己，高风险操作还要过 Face ID / 密码。
- **模型自由配**：DeepSeek、OpenAI、Gemini、Claude、OpenAI 兼容协议，自定义 Base URL、Key、模型名，Key 只存本机 Keychain。

## 架构

```
用户指令 → 模型分析（带工具）→ 执行工具 → 观察屏幕 → 验证结果 → 下一步 → 汇报
```

| 层 | 实现 |
|---|---|
| 设备控制 | `DeviceDriver`：纯 Swift WDA HTTP 客户端（截图、元素树、点按、滑动、输入、启动应用、锁屏状态），连 127.0.0.1:8100 与 10.7.0.1:8100 两个地址探测 |
| 配对发现 | `RemotePairingDiscovery`：Network 框架 NWBrowser 发现 `_remotepairing._tcp` 找 remotepairingd 端口 |
| VPN 检测 | `LocalDevVPNChecker`：getifaddrs 找 up 状态且持有 10.7.0.0/16 段 IPv4 的接口，判断隧道是否建立、Tunnel IP 是否正确 |
| Agent 引擎 | `AgentEngine`：工具循环、多步骤规划、错误重试（最多 2 次）、结果验证、任务历史、随时停止、随时插话 |
| 审批 | `ApprovalManager`：独立模块，审批只能由用户在 UI 上点；高风险可要求 Face ID / 密码二次确认 |
| 模型 | `Providers`：OpenAI 兼容（含 DeepSeek）、Anthropic、Gemini 三种协议，SSE 流式 + 工具调用 |
| 存储 | SwiftData 任务历史；UserDefaults 存配置；Key 只在 Keychain |

原理参考 Pinky（Apache-2.0）的公开设计（LocalDevVPN 回环、RemotePairing、DDI、WDA 控制路），代码全部原创编写，不是 Pinky 的分支或 fork，不含 Pinky 的任何代码。

## 能力与限制（诚实说明）

**真实可用的：**
- 多模型接入（DeepSeek / OpenAI / Gemini / Claude / OpenAI 兼容），流式输出、工具调用、连接测试。
- Agent 工具循环：观察屏幕、截图、点按、滑动、输入、按键、启动应用、等待、请求授权、停止任务。
- 权限审批、任务历史与回放、成功任务保存为技能、随时暂停/继续/停止/插话。
- LocalDevVPN 检测、RemotePairing 发现、WDA 通道探测、一键检测。
- 任务胶囊、详情面板、实时动态、Live Activity（锁屏）。

**受限的（原因写清楚）：**
- **设备控制需要三者就位**：WDA helper（提供 127.0.0.1:8100 控制服务）、开发者磁盘镜像（DDI，已挂载）、LocalDevVPN（Tunnel IP 10.7.0.2/30、Device IP 10.7.0.1/32）。缺任何一个，设备工具都会明确报错并引导你去设备页处理，绝不伪造成功。
- **首次配对仍需一台受信任的电脑做一次 host 配对**：向 remotepairingd 申请 host 身份、存入本机 Keychain；之后不再需要电脑。没有这一步，任何 App 都无法凭空获得控制通道。
- **DDI 状态只能推断**：GlassPilot 根据控制通道是否真实应答来推断 DDI 是否就绪；没应答就报“未验证”，绝不凭空宣称已挂载。
- **没有通道时 Agent 只做聊天与规划**：模型能正常回答、能做计划，设备步骤会明确失败并引导你去配对页，不会返回假截图假点击。
- **未实测的模型**：没有任何一个模型用真实 API Key 做过联网测试（构建环境没有 Key）；多轮工具调用、真机控制、Live Activity 锁屏显示都需要在真机上验证。
- **PiP（画中画）**：研究结论是 PiP 只支持视频播放（AVPictureInPictureController），不能用来悬浮任意任务控制界面，所以不做 PiP；Live Activity 就是 iOS 原生的替代方案。
- **灵动岛**：iPhone 13 没有灵动岛，Live Activity 只出现在锁屏；不要期待灵动岛显示。
- **第三方 App 不能自由控制灵动岛或全局悬浮窗**：iOS 不允许普通 App 在系统层面悬浮任意界面；应用内任务胶囊 + 锁屏 Live Activity 就是原生路线。

## 安装

见 [INSTALL.md](INSTALL.md)：全能签安装步骤、首次配对教程、LocalDevVPN 配置。

## 构建

GitHub Actions 自动构建（macOS 26 + Xcode 26）：`.github/workflows/build-ipa.yml` 生成未签名 IPA，`.github/workflows/publish-release.yml` 发 Release。本地构建：装 XcodeGen 后 `xcodegen generate`，再用 Xcode 打开编译（需要 macOS + Xcode 26）。

## 许可证

MIT。原理参考 Pinky（Apache-2.0）。
