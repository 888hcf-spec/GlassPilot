# Contributing

欢迎提 Issue 和 PR。

## 规则

- 只提交原创代码。不要从 Pinky、Poki、WebDriverAgent 或其他项目复制代码；可以参考它们的公开原理和文档，写自己的实现。
- 不要提交 API Key、配对信息、证书、任何密钥。
- 不要伪造功能：做不到的能力写进 README 的「受限」一节并写清原因，不要用假接口模拟成功。
- 保持 Liquid Glass 视觉统一：原生 glassEffect 优先，低版本用系统材质回退；不要为了效果牺牲可读性和性能。
- 每次改动都要能过 GitHub Actions 构建。

## 开发流程

1. Fork 仓库，本地改代码。
2. 装 XcodeGen：`brew install xcodegen`，生成工程：`xcodegen generate`。
3. 用 Xcode 打开编译（macOS + Xcode 26）。
4. 提交 PR，写清改了什么、为什么、测过什么。
