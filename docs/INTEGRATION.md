# GlassPilot 与 Pinky 的技术整合方案

> 依据：`docs/PINKY-RESEARCH.md`（源码：DIYgod/pinky main，Apache-2.0；GlassPilot 代码全部原创，不复制 Pinky 代码）。
> 目标：用户只用自己的 iPhone 13，就能完成 GlassPilot 的安装、首次配对、API 配置和日常使用，日常使用不再连接电脑。

## 一、已整合（v1.0.0–v1.0.2 已有）

| Pinky 机制 | GlassPilot 的实现 | 位置 |
|---|---|---|
| LocalDevVPN 回环检测（getifaddrs 查 `10.7.0.0/16`） | `LocalDevVPNChecker`：未连接 / 地址错误 / 已连接三态 | `Sources/DeviceDriver.swift` |
| RemotePairing 发现（`_remotepairing._tcp`） | `RemotePairingDiscovery`（NWBrowser） | `Sources/DeviceDriver.swift` |
| WDA 控制通道（截图、元素树、点按、滑动、输入、启动应用） | `DeviceDriver`（WDA HTTP 客户端，探测 127.0.0.1:8100 与 10.7.0.1:8100） | `Sources/DeviceDriver.swift` |
| 审批网关化（Agent 不能自己批准） | `ApprovalManager` 独立模块，高风险可要求 Face ID | `Sources/ApprovalManager.swift` |
| 守卫思想（不在自己前台时输入、不代输密码） | AgentEngine：密码框拒绝代输；守卫由 UI 与引擎共同保证 | `Sources/AgentEngine.swift` |
| 任务历史、实时动态、暂停/继续/停止、插话 | AgentEngine + TaskControlBar + HistoryStore | `Sources/AgentEngine.swift`、`Sources/TaskControlBar.swift` |
| 模型接入（Key 只存 Keychain） | DeepSeek / OpenAI / Gemini / Claude / OpenAI 兼容 | `Sources/Providers.swift`、`Sources/KeychainStore.swift` |
| 连接状态机（一键检测、重试、前后台重验） | `DeviceConnectionManager`（v1.0.2 新增） | `Sources/DeviceConnectionManager.swift` |

## 二、v1.0.2 的整合工作

1. **连接管理独立模块**：`DeviceConnectionManager`（@MainActor），状态机 未检测 / 检测中 / 需配对 / VPN 未连接 / VPN 地址错误 / WDA 不可达 / DDI 未验证 / 就绪；每态配原因与下一步；一键重新检测（最多 3 次、退避重试）；回到前台自动重验；进入后台记录通道可能中断。
2. **设备页围绕管理器重写**：配对状态、VPN 状态、控制能力是否可用、失败原因、重试按钮、首次配对引导（两条路径，见第三节）。
3. **首页重设计**：顶部左右按钮（侧边栏 / 新建对话）、中央正圆吉祥物 Pio、状态胶囊、简洁聊天区、底部输入框（加号最左、语音与发送最右）、四个底部导航（聊天 / 任务 / 设备 / 设置）；键盘收起修复（FocusState + 滑动收起 + 点空白收起 + 输入框跟随键盘）。
4. **研究文档**：`docs/PINKY-RESEARCH.md`（原理分析）、`docs/INTEGRATION.md`（本文）。

## 三、诚实缺口清单（未实现，不标记为已完成）

| 缺口 | 为什么缺 | 需要什么才能做 | 状态 |
|---|---|---|---|
| 手机上挂载 DDI | Pinky 自己也没实现（M3 待办）：需下载约 100MB 镜像、向苹果申请该手机的个性化票据、经 cryptexd 挂载；扩展 50MB 上限装不下挂载代码，得放在应用里；且须先卸载测试机的已有 DDI 才能验证 | 实现 cryptex/个性化镜像挂载 + 真机验证（须 Hu 的手机配合，且有卸载现有 DDI 的风险） | 未实现 |
| iOS 27 设置内 code 配对 | 需实现 RemotePairing responder 协议：Bonjour 广播 `_remotepairing-pairable-host._tcp`、M1–M6 握手、6 位 PIN 生成与展示、配对身份存 Keychain；并在真机上验证；纯 Swift 应用无现成库，需按 idevice 的 responder 逻辑与 StikDebug 的实现从头写 | 实现 responder + 真机验证（Hu 的手机、iOS 27） | 未实现（后续工作第一位） |
| WDA 宿主（GlassPilot 自己托管 WebDriverAgent） | 需 test mode（环境变量进测试模式）、从 DDI 加载 XCTest、调用 `_XCTestMain`、把 WebDriverAgentRunner.xctest 打进 PlugIns 并签名；且须 DDI 已挂载 | DDI 已挂载 + 构建链改造 + 真机验证 | 未实现 |
| Live Activity（锁屏任务） | v1.0.1 去掉 Widget Extension 是因为全能签导入含 `.appex` 的 IPA 失败；扩展代码保留在仓库，Live Activity 调用失败时静默跳过 | 全能签支持含扩展的 IPA，或改用其他安装方式后恢复扩展 | 休眠 |
| 后台持续控制 | 应用离台 25–30 秒即被挂起；Pinky 的解法是包隧道扩展（须付费账号）或静默音频（违反商店规则 2.5.4）；GlassPilot 是免费签名的 lite 路线，无扩展可用 | 接受“任务期间须保持 GlassPilot 在前台或锁屏 Live Activity 可见”的限制，或将来做付费账号扩展 | 受限（已在 README 写清） |

## 四、当前已验证的完整路径（给用户）

> 这是今天就能走通的路，不需要等缺口补齐。

1. 借一台受信任的电脑一次：手机连电脑、点“信任”、开开发者模式。
2. 在电脑上做一次 host 配对（`rppair pair` 或等效工具），把配对身份交给 GlassPilot（存本机 Keychain）。
3. 在电脑上挂载一次 DDI（Xcode 或第三方镜像；iOS 27 重启后保留）。
4. 手机上安装 WDA helper（提供 127.0.0.1:8100 服务）与 LocalDevVPN（Tunnel IP 10.7.0.2/30、Device IP 10.7.0.1/32，点 Connect）。
5. 打开 GlassPilot → 设备页 → 一键检测，四项通过即就绪。
6. 在模型管理里填 API Key，回到聊天页输入任务，Pio 开始执行。

之后日常使用不再需要电脑；只有换密码、升级 iOS、签名过期（免费 7 天）时才需重新处理。

## 五、模块划分（v1.0.2）

```
用户指令 → 模型分析（带工具）→ 执行工具 → 观察屏幕 → 验证结果 → 下一步 → 汇报
```

| 层 | 模块 | 职责 |
|---|---|---|
| 界面 | ChatView / Companion / TaskControlBar | 聊天、吉祥物、状态胶囊、任务栏 |
| Agent | AgentEngine | 工具循环、暂停/继续/停止/插话、重试、历史 |
| 审批 | ApprovalManager | 独立审批，Face ID 二次确认 |
| 模型 | Providers / APIClient / KeychainStore | 五家协议、流式、Key 只存 Keychain |
| 连接 | DeviceConnectionManager | 状态机、检测、重试、前后台重验 |
| 设备 | DeviceDriver / LocalDevVPNChecker / RemotePairingDiscovery | WDA 客户端、VPN 检测、配对发现 |
| 存储 | HistoryStore / SkillStore / ProviderStore | SwiftData 任务历史、技能、模型配置 |

## 六、优化记录（v1.0.2，只做安全的小项）

- 屏幕观察：Live Activity 更新已有节流（同一文字 2 秒内不重复推、进度变化小于 0.05 不推），保持不变。
- API 流式：Provider 层流式保持现状；Agent 循环仍用非流式工具调用（行为不改，避免回归）。
- Agent 循环：不改行为；只补了一个真实的 `.replying` 阶段（模型返回文字时状态胶囊显示“正在回复”）。
- 连接检测：重试最多 3 次、退避 1s/2s；前台回来只在 stale（超过 60 秒或后台中断过）时重验，不重复启动检测。
- 界面动画：吉祥物动画全部 SwiftUI 轻量实现，设置里可关闭复杂动画；聊天区不强制滚动，不打断阅读。

## 七、后续路线图

1. iOS 27 设置内 code 配对（RemotePairing responder + 真机验证）。
2. 手机上挂载 DDI（cryptex 路径 + 真机验证）。
3. 恢复 Widget Extension（Live Activity）——待安装方式支持含扩展的 IPA。
4. WDA 宿主（GlassPilot 自己托管 WebDriverAgent，替代外挂 helper）。
