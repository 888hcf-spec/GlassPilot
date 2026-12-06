# Pinky 技术原理分析（源码依据）

> 研究对象：DIYgod/pinky 的 main 分支（本地只读克隆 `~/workspace/pinky-upstream/`，commit `12ed579`）。
> Hu 说的“PINKY 分支”经核实并不存在：888hcf-spec/pinky 只有一个分支 main；上游也只有 main 和 claude/* 开发分支。
> Pinky 的无电脑操控能力就在 main 分支的 iOS 代码里。本文只陈述源码和实测记录，不猜测、不伪装。
> Pinky 许可证：Apache-2.0。GlassPilot 只参考原理，不复制代码。

## 研究依据（文件）

- `docs/notes/standalone-phone.md`——原型结论：三种无电脑操控路线、Q1/Q2/Q3 实测
- `docs/notes/iphone-app.md`——iPhone 应用 M1/M2 里程碑、配对实测、WDA 托管、签名
- `docs/notes/ios.md`——iOS 驱动：隧道、视频、输入、remoteAXService、WDA
- `ios/README.md`——iPhone 应用架构：回环、配对、核心、双构建
- `ios/app/App/LocalDevVPN.swift`——LocalDevVPN 检测（getifaddrs）
- `ios/app/App/PhonePairing.swift`——iOS 27 手机上配对（Bonjour 广播 + PIN）
- `ios/app/App/PairingPort.swift`——发现 `_remotepairing._tcp` 端口
- `ios/onphone/core.go`、`guard.go`、`claims.go`——手机上的网关、守卫、占用声明
- `ios/cmd/rppair/main.go`、`ios/rppair/`——从 Mac 做 RemotePairing 配对
- `docs/mcp.md`——20 个 MCP 工具、审批网关、状态机

## 一、Pinky 为什么能不连电脑？

因为“控制大脑”本来就在手机上，不在电脑上。Pinky 的 iPhone 应用把整套 Agent 核心（Go 编写的网关：规则、审批、历史、Agent 循环，`internal/standalone`）编译成 C 库，链进手机应用（lite 版）或包隧道扩展（完整版）。运行时序：

1. **回环**：LocalDevVPN（免费方案）或自带包隧道（完整版）把发往 `10.7.0.1` 的包原样送回本机网络栈。`remotepairingd` 在本机回环接口 `lo0` 上应答 RemotePairing。
2. **配对验证**：应用用存入 Keychain 的 host 配对身份做 pair-verify，打开 TLS-PSK 隧道，连 RSD 服务。
3. **控制**：经 RSD 拿屏幕流（displayservice）、HID 输入、辅助功能树（remoteAXService）、截图、应用列表、锁屏状态。iOS 27 走这条路；iOS 17.4–26 走手机上的 WebDriverAgent（见第七节）。
4. **模型**：应用直接用本机 Keychain 里的 Key 调模型 API（默认 Claude / OpenAI 兼容），不经过电脑。2026-11-12 实测：iPhone 13 mini（iOS 27.0.1）上，DeepSeek 经家庭网络网关做 12 × 34，24 秒完成，电脑只负责启动应用和读日志。

一句话：**电脑只在“准备阶段”出现一次；准备好之后，手机自己就是控制端。**

## 二、首次配对需要什么条件？

有两种首次配对路径，条件不同。

### 路径 A：从受信任的 Mac 配对（已验证，iOS 全版本）

- 一台手机已信任的 Mac（USB 或 Wi-Fi 上 `usbmuxd` 能看到手机）。
- Mac 上跑 `rppair pair -udid <udid> -out <file>`（`ios/cmd/rppair/main.go`）：经 lockdown 向 `remotepairingd` 申请一个新的 host 身份（固定 PIN，手机上无提示），写入配对文件（`rp_pairing_file.plist`，权限 0600）。
- 配对文件交给应用，存入 Keychain。之后不再需要这台电脑。
- 注意：配对文件就是开隧道的钥匙，泄露等于别人能从网络连这台手机，必须只放本机 Keychain，绝不能进仓库。

### 路径 B：iOS 27 在手机设置里配对（已验证，仅 iOS 27）

- iOS 27、Wi-Fi、本地网络权限、开发者模式已打开（开发者模式开关只在开始配对后出现）。
- 应用保持在前台存活（静默音频保活），在 TCP 端口监听，用系统 Bonjour 广播自己是可配对 host：`_remotepairing-pairable-host._tcp`，伪装成一台 Mac（型号 `Mac17,7`），`ios/app/App/PhonePairing.swift`（`DNSServiceRegister`，Go 自组播需要 entitlement，所以用系统 API）。
- 用户去“设置 › 隐私与安全性 › 开发者模式 › 与 … 配对”，选中应用，手机索要 6 位 PIN；应用显示 PIN（并以限时通知推送，因为用户正在设置里），用户在手机上输入；`rppair.Respond` 回答 M1–M6 握手，输错 PIN 当次失败（错误 2），换新 PIN 重试。
- 实测（2026-11-12，iPhone 13 mini，iOS 27.0.1）：第一次就配对成功；配对后仅凭该身份就连通，pair-verify 330ms，`remoteAXService` 14ms 应答。
- 每次启动生成新的身份和 altIRK；手机已信任的 host 不再重复广播。

### 首次配对的共同前提

- 开发者模式、Wi-Fi、应用存活、用户在场操作。
- iOS 17.4–26 没有设置内配对，只能走路径 A（电脑一次）。
- 配对在改密码后失效（StikDebug PAIRING.md），苹果建议 iOS 升级后重新配对。

## 三、配对后能否完全脱离电脑？

**能，但有四个保留条件**，缺一不可：

1. **DDI 已挂载**：开发者磁盘镜像（DDI）提供 HID、remoteAXService 等开发者服务。来自 Xcode 或第三方镜像（doronz88/DeveloperDiskImage，约 100MB，须校验 checksum）；首次挂载要联网（苹果签发该手机的票据）。iOS 27 的 Cryptex1 DDI 重启后保留，直到系统更新或还原；iOS 26.4 以下的个性化镜像每次重启都会卸载。
2. **VPN 在**：LocalDevVPN 已连接且地址正确（见第四节），或完整版自带隧道在运行。
3. **签名在有效期内**：免费个人团队 7 天、3 个应用；付费 1 年。过期后应用打不开，得重新签名安装（又要电脑或 SideStore 续签）。
4. **系统不捣乱**：手机锁定超过一定时间会锁住操作（须用户解锁）；`remoteAXService` 偶尔挂起（实测用了一天后挂起，重启解决）；iOS 升级可能要求重新配对。

Pinky 的 M2 已验证：配对后，电脑只负责启动应用和读日志，任务全程在手机上完成。

## 四、LocalDevVPN 的作用

LocalDevVPN 是 App Store 上的免费应用（id 6755608044），在架构里只干一件事：**回环**。

- 它的包隧道把发往 `10.7.0.1` 的每个 IPv4 包源和目的互换后送回，连接 `10.7.0.1` 就等于连接本机。`remotepairingd` 拒绝来自 `::1` 的连接，所以必须走这条隧道绕一下（`docs/notes/standalone-phone.md` “What broke on the way”）。
- 正确配置：Tunnel IP `10.7.0.2/30`、Device IP `10.7.0.1/32`。它的默认 `10.7.0.1.1/32` 收不到应答。
- 检测方法（`ios/app/App/LocalDevVPN.swift`，GlassPilot 沿用同一原理）：`getifaddrs` 读接口，找 up 状态且持有 `10.7.0.0/16` 段 IPv4 的接口；`10.7.0.2` 在就表示隧道通，其他地址表示配置错。沙盒允许读接口，不允许读路由表，所以用 `getifaddrs`，不用路由查询。检查很便宜，每几秒调一次没问题。
- 完整版 Pinky 不用它：自己带包隧道扩展（需要付费开发者账号，Network Extensions 能力免费团队签不了）。免费方案只能用 LocalDevVPN。
- 重要：LocalDevVPN 只负责回环，不管配对、不管 DDI、不管控制。GlassPilot 不能“启动”它（它是独立应用），只能检测状态、引导用户去配置、失败后重试。

## 五、用的 iOS 接口与通信机制

| 层 | 机制 | 来源 |
|---|---|---|
| 发现 | Bonjour：`_remotepairing._tcp` 在 `lo0` 上广播，端口每次启动都可能变（49152 只是 fallback）；连接该服务可知端口（`::1%lo0:49152`） | `ios/app/App/PairingPort.swift`、`docs/notes/standalone-phone.md` |
| 配对 | RemotePairing（RPPairing）：pair-verify → TLS-PSK 隧道 → RSD。iOS 26.4 起拒绝 lockdown 式配对文件走回环，必须用 RPPairing | `ios/cmd/rppair/main.go`、`ios/onphone/core.go` |
| 屏幕 | displayservice 视频流；remoteAXService 辅助功能树；截图（PNG） | `docs/notes/ios.md`、`docs/notes/standalone-phone.md` Q1 |
| 输入 | DDI 的 HID daemon（合成事件须 displayservice 媒体流处于活动状态，否则丢弃） | `idevice hid.rs`（见 standalone-phone.md） |
| 元素树 | remoteAXService；失败时桌面版回退到 inspector + OCR，手机上 inspector 不可达，只能报错 | `docs/notes/iphone-app.md` |
| OCR | Vision（macOS/Windows）；手机上因 50MB 内存限制不做截图 OCR，只读元素树 | `docs/notes/iphone-app.md` |
| WDA | iOS 17.4–26：手机上的 WebDriverAgent（XCTest runner，经 testmanagerd 启动，端口 8100） | `docs/notes/iphone-app.md` “Pinky Helper inside the app” |
| 保活 | 包隧道扩展（50MB 上限，超了被内核杀掉且不写崩溃报告）或应用内静默音频 | `docs/notes/standalone-phone.md` Q2 |
| 审批 | 应用内审批卡片，Allow 须 Face ID 或密码；通知不带批准按钮；守卫禁止 Agent 在 Pinky 自己在前台时输入、禁止打开 Pinky | `ios/onphone/guard.go` |
| 模型 | 各家 API 直连；Key 存 Keychain（`AfterFirstUnlockThisDeviceOnly`），任务期间只留在核心内存 | `docs/notes/iphone-app.md` |

## 六、哪些可直接复用到 GlassPilot？

已在 GlassPilot 里的（原理相同，代码原创）：

- LocalDevVPN 检测（getifaddrs 查 `10.7.0.0/16`，三态：未连接/地址错误/已连接）。
- RemotePairing 发现（NWBrowser 找 `_remotepairing._tcp`）。
- WDA HTTP 客户端（截图、元素树、点按、滑动、输入、启动应用，探测 127.0.0.1:8100 与 10.7.0.1:8100）。
- 审批网关化：审批只能由用户在 UI 上点，Agent 不能自己批准；高风险可要求 Face ID。
- 守卫思想：Agent 绝不在 GlassPilot 自己在前台时输入，不打开自己，不代输密码/验证码。
- 任务历史、实时动态、暂停/继续/停止。

可复用但尚未实现（见 `docs/INTEGRATION.md` 的缺口清单）：

- iOS 27 设置内 code 配对（需实现 RemotePairing responder 协议：Bonjour 广播 + M1–M6 + PIN + Keychain 存身份，并真机验证）。
- 手机上挂载 DDI（需实现 cryptex/个性化镜像挂载 + 约 100MB 下载 + 苹果票据，Pinky 自己也未实现，列为 M3）。
- WDA 托管：让 GlassPilot 自己成为 WebDriverAgent 的宿主（test mode + 从 DDI 加载 XCTest + `_XCTestMain`），替代外挂 helper。
- 保活策略：任务期间的后台存活（扩展 50MB 上限、静默音频的取舍与耗电）。

## 七、受系统权限限制的功能

- **上不了 App Store**：Guideline 2.5.1（只用公开 API）和 2.5.2 直接排除；欧盟替代市场公证也适用。StikDebug 2025 年上过架，同年 12 月开发者账号被终止后下架。只能侧载。
- **免费签名 7 天、3 个应用**：每换一个 bundle id 就消耗 App ID；扩展各占一个 App ID。完整版要 3 个（应用+隧道+Live Activity），lite 版 2 个。
- **付费账号才能签包隧道**：Network Extensions 能力免费团队没有，Xcode 会拒绝。免费方案只能依赖 LocalDevVPN。
- **保活**：应用离开前台 25–30 秒即被挂起（实测）；静默音频能保 15 分钟但违反 2.5.4，且更耗电（+160mA vs 扩展 +90mA）；扩展 50MB 上限，截图 + OCR 就超。
- **一次只有一个 remoteAXService 客户端**：桌面 Pinky 连着手机时，手机上自己的读取得不到应答（多轮实测支持，未完全证实）。用电脑时要先 Pause。
- **回环只在 Wi-Fi 下工作**（iCTRL）。
- **锁屏**：手机锁定时启动应用失败，须用户解锁；操作时屏幕保持亮起。
- **首次安装、首次配对、首次开 VPN、通知授权都要用户在场**；每次新 build 都要重新授权。
- **密码框**：Agent 不能往密码/OTP 框里输；银行/钱包类应用默认对 Agent 不可见；一次性验证码在 Agent 读到的内容和截图里被打码。

## 八、三件事的区别（首次配对 / 后续连接 / 持续控制）

| | 首次配对 | 后续连接 | 持续控制 |
|---|---|---|---|
| 做什么 | 取得一个 host 身份，存入 Keychain | 用已存身份 pair-verify，打开 TLS-PSK 隧道，连 RSD | 经 RSD/WDA 持续读屏、输入、执行任务 |
| 需要电脑吗 | 要一次（Mac 的 rppair）或 iOS 27 设置内配对（不要电脑） | 不要 | 不要 |
| 需要 DDI 吗 | 不需要 | 不需要（但没有 DDI 时 RSD 服务不答） | 需要已挂载 |
| 需要 VPN 吗 | 不需要（Mac 路径走 lockdown/USB；设置内路径走本地网络） | 需要（回环） | 需要（全程） |
| 失败时表现 | 配对失败、PIN 错误 | pair-verify 失败、隧道打不开 | 读屏失败、输入无应答、应用被挂起 |
| GlassPilot 现状 | 路径 A 已有引导；路径 B 未实现 | 检测 + 引导已实现 | WDA 客户端已实现；DDI 缺失时明确报错 |

## 九、实测数据（Pinky 原型与 M1/M2，iPhone 13 mini，iOS 27.0.1）

| 项目 | 数据 |
|---|---|
| 连接（pair-verify + 隧道 + RSD，85 个服务） | 610–720ms（原型）；配对后 330ms（M2） |
| 读元素树 | 首次 4.8s，之后 0.6s；23 个元素 |
| 截图 | 360KB PNG，841ms |
| 点按 | 65ms |
| 任务 12 × 34（含一次 Face ID 审批） | 10 步，13s（审批等待 2 分 50 秒另计） |
| 任务 12 × 34（真模型 DeepSeek） | 10 步，24s，2 次模型调用，30,399 tokens |
| 保活 20 分钟（扩展宿主） | 120/120 轮成功，0 重连，内存 15–17MB，耗电约 18%/小时（亮屏） |
| 保活 15 分钟（应用 + 静默音频） | 90/90 轮成功，内存 17–39MB，耗电更高 |
| 应用单独（无保活） | 25–30 秒后被挂起 |
| 扩展内存峰值（整任务） | 28MB（上限 50MB，截图 + OCR 会超） |

## 十、结论清单

1. Pinky 无电脑运行的本质是“核心在手机上 + 回环 VPN + 已配对身份 + 已挂载 DDI”，四个条件缺一不可。
2. GlassPilot 已复用其中三条检测与控制路径（LocalDevVPN 检测、RemotePairing 发现、WDA 客户端），缺的是“首次配对”和“DDI 挂载”这两个准备步骤的手机上实现。
3. iOS 27 设置内配对是已验证可行的（Pinky 2026-11-12 实测），是 GlassPilot 下一步最值得做的事；DDI 手机上挂载连 Pinky 都没做完，是更远的工作。
4. 所有“已连接”状态必须来自真实检测（VPN 接口、pair-verify、WDA 应答），缺一环就明确报缺哪一环，不伪造。
