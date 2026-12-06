# 安装说明

## 1. 安装 IPA（全能签）

1. 从 [Releases](https://github.com/888hcf-spec/glasspilot/releases) 下载 `GlassPilot-iOS-v1.0.0.ipa`。
2. 用全能签导入 IPA 并签名，安装到 iPhone（iOS 18.0+，iPhone 13 已验证目标机型）。
3. 首次打开：设置 → 通用 → VPN 与设备管理，信任签名证书。
4. 打开 GlassPilot，到「模型」页添加你的模型：选供应商、填 Base URL（默认已填好）、填模型名、填 API Key（只存本机 Keychain），点「测试连接」。

免费签名 7 天过期，过期后用全能签重新签名即可，配对信息存在 Keychain 里不会丢。

## 2. 首次配对（只需要做一次，需要一台受信任的电脑）

诚实说明：没有这一步，任何 App 都无法凭空获得 iPhone 控制通道。GlassPilot 不伪造配对状态。

1. 把 iPhone 连到一台你信任的电脑（Mac 或 Windows），解锁并点「信任」。
2. 在设置 → 隐私与安全性里打开「开发者模式」，手机会重启一次，重启后点「打开」并输入锁屏密码。
3. 在电脑上向手机的 remotepairingd 申请一个 host 身份（配对工具见 Pinky 项目的 `rppair` 原理：向 `com.apple.dt.remotepairingdeviced.lockdown` 申请，固定 PIN），把得到的配对信息交给 GlassPilot（首次启动时按提示导入）。
4. 挂载开发者磁盘镜像（DDI）：来自 Xcode，或第三方镜像；iOS 27 重启后保留。
5. 在手机上安装并启动 WDA helper（提供 127.0.0.1:8100 控制服务）。

## 3. LocalDevVPN 配置（Lite 路线，不需要付费开发者账号）

1. 在 App Store 安装免费的 [LocalDevVPN](https://apps.apple.com/app/localdevvpn/id6755608044)。
2. 打开 LocalDevVPN → Settings → Network Configuration：
   - **Tunnel IP：10.7.0.2/30**
   - **Device IP：10.7.0.1/32**
   - 注意：默认的 Tunnel IP（10.7.0.1.1/32）是错的，收不到手机的应答，一定要改成 10.7.0.2/30。
3. 回到 LocalDevVPN 首页点 Connect，等状态变成 Connected。
4. 回到 GlassPilot →「设备」页点「一键检测」：LocalDevVPN、WDA 通道、RemotePairing、首次配对四项都通过，就是已就绪。

## 4. 开始用

在聊天页输入一句话，比如「打开设置，找到 Wi-Fi，查看当前连接的网络」，Pio 会看屏幕、做规划、一步步执行。涉及发送消息、删除、购买、支付等敏感操作时，会先弹授权卡等你点头；点顶部任务胶囊可以看详情、暂停、停止；锁屏上也有 Live Activity。

## 常见问题

- **设备页显示“控制通道不通”**：按顺序查：LocalDevVPN 连了没、Tunnel IP 对不对、WDA helper 在运行没、DDI 挂载没、手机解锁没。
- **“开发者磁盘镜像未验证”**：DDI 没挂载或没应答。重新挂载一次；iOS 27 重启后 DDI 会保留。
- **模型连接失败**：先看报错：401/403 是 Key 错了，402/429 是余额或限流，404 是模型名或 Base URL 错了。
- **任务中途卡住**：点暂停再继续，Pio 会先重新观察屏幕再接着做；不行就点停止，换个说法再试。
