import Foundation

// MARK: - Providers

/// 模型供应商类型。第一阶段优先支持的五类。
enum ProviderKind: String, CaseIterable, Codable {
    case deepSeek
    case openAI
    case gemini
    case anthropic
    case openAICompatible

    var displayName: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .openAI: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .anthropic: return "Anthropic Claude"
        case .openAICompatible: return "OpenAI 兼容"
        }
    }

    /// 工具调用走哪种协议。
    var adapter: ProviderAdapter {
        switch self {
        case .anthropic: return .anthropic
        case .gemini: return .gemini
        default: return .openAICompatible
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepSeek: return "https://api.deepseek.com"
        case .openAI: return "https://api.openai.com"
        case .gemini: return "https://generativelanguage.googleapis.com"
        case .anthropic: return "https://api.anthropic.com"
        case .openAICompatible: return "https://api.openai.com"
        }
    }

    var defaultModels: [String] {
        switch self {
        case .deepSeek: return ["deepseek-chat", "deepseek-reasoner"]
        case .openAI: return ["gpt-4o", "gpt-4o-mini"]
        case .gemini: return ["gemini-2.0-flash", "gemini-1.5-pro"]
        case .anthropic: return ["claude-sonnet-4-20250514", "claude-3-5-sonnet-20241022"]
        case .openAICompatible: return ["gpt-4o"]
        }
    }

    var keyHelp: String {
        switch self {
        case .deepSeek: return "在 platform.deepseek.com 申请 API Key"
        case .openAI: return "在 platform.openai.com 申请 API Key"
        case .gemini: return "在 Google AI Studio 申请 API Key"
        case .anthropic: return "在 console.anthropic.com 申请 API Key"
        case .openAICompatible: return "填入兼容 OpenAI 协议的服务商 Key"
        }
    }
}

enum ProviderAdapter: String, Codable {
    case openAICompatible
    case anthropic
    case gemini
}

/// 一个模型配置。API Key 只存 Keychain，绝不进这里。
struct ProviderConfig: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var kind: ProviderKind
    var baseURL: String
    var model: String
    var temperature: Double = 0.7
    var maxTokens: Int = 4096
    var enabled: Bool = true
    var isDefault: Bool = false
    var createdAt: Date = Date()

    init(kind: ProviderKind, name: String? = nil) {
        self.kind = kind
        self.name = name ?? kind.displayName
        self.baseURL = kind.defaultBaseURL
        self.model = kind.defaultModels.first ?? ""
    }

    var keychainKey: String { "provider-key-\(id.uuidString)" }

    var hasKey: Bool {
        KeychainStore.shared.load(forKey: keychainKey) != nil
    }
}

// MARK: - Chat

struct ChatMessage: Codable, Equatable {
    enum Role: String, Codable {
        case system
        case user
        case assistant
        case tool
    }
    var role: Role
    var content: String
    var toolCallID: String?
    var toolCalls: [ToolCall]?

    init(role: Role, content: String, toolCallID: String? = nil, toolCalls: [ToolCall]? = nil) {
        self.role = role
        self.content = content
        self.toolCallID = toolCallID
        self.toolCalls = toolCalls
    }
}

/// 模型发起的一次工具调用（统一内部表示，各家协议在 Provider 层转换）。
struct ToolCall: Codable, Equatable {
    var id: String
    var name: String
    var argumentsJSON: String

    var arguments: [String: Any] {
        guard let data = argumentsJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }
}

struct Usage: Codable, Equatable {
    var promptTokens: Int
    var completionTokens: Int
    var totalTokens: Int
}

// MARK: - Agent

/// Agent 执行的一步：工具名、参数、结果、状态、耗时。
struct AgentStep: Identifiable, Codable, Equatable {
    enum Status: String, Codable {
        case pending
        case running
        case done
        case failed
        case awaitingApproval
        case denied
        case skipped
    }

    var id: UUID = UUID()
    var index: Int
    var toolName: String
    var summary: String
    var argumentsJSON: String
    var result: String
    var status: Status
    var startedAt: Date
    var durationMs: Int

    init(index: Int, toolName: String, summary: String, argumentsJSON: String = "{}") {
        self.index = index
        self.toolName = toolName
        self.summary = summary
        self.argumentsJSON = argumentsJSON
        self.result = ""
        self.status = .pending
        self.startedAt = Date()
        self.durationMs = 0
    }
}

enum TaskStatus: String, Codable {
    case running
    case awaitingApproval
    case finished
    case failed
    case stopped
    case denied
}

/// 一次任务的完整记录（内存态，持久化用 TaskRecord）。
struct AgentTaskRecord: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var instruction: String
    var status: TaskStatus
    var steps: [AgentStep]
    var startedAt: Date
    var endedAt: Date?
    var errorMessage: String?

    var durationSeconds: Int {
        let end = endedAt ?? Date()
        return max(0, Int(end.timeIntervalSince(startedAt)))
    }
}

// MARK: - Approval

/// 一次权限审批请求。审批只能由用户在 UI 上点，Agent 不能自己批准。
struct ApprovalRequest: Identifiable, Equatable {
    enum Risk: String {
        case low
        case medium
        case high
    }
    enum State {
        case pending
        case approved
        case denied
    }

    var id: UUID = UUID()
    var actionDescription: String
    var risk: Risk
    var state: State = .pending
    var createdAt: Date = Date()
    /// 属于哪个任务（用于历史回放页按任务筛选）。
    var taskID: UUID?
}

// MARK: - Device

/// 设备控制通道状态。任何一环缺失都会明确报出来，不伪装就绪。
enum DeviceState: Equatable {
    case unknown
    case notPaired
    case trustNeeded
    case developerModeNeeded
    case ddiUnverified
    case vpnOff
    case vpnWrongIP
    case wdaUnreachable
    case ready

    var title: String {
        switch self {
        case .unknown: return "状态未知"
        case .notPaired: return "未配对"
        case .trustNeeded: return "需要信任电脑"
        case .developerModeNeeded: return "需要开启开发者模式"
        case .ddiUnverified: return "开发者磁盘镜像未验证"
        case .vpnOff: return "LocalDevVPN 未连接"
        case .vpnWrongIP: return "LocalDevVPN 配置错误"
        case .wdaUnreachable: return "设备控制通道不通"
        case .ready: return "已就绪"
        }
    }

    var guide: String {
        switch self {
        case .unknown:
            return "点“一键检测”查看每一步的状态。"
        case .notPaired:
            return "首次配对需要在受信任的电脑上做一次 host 配对（见安装说明），配对信息存入本机 Keychain 后不再需要电脑。"
        case .trustNeeded:
            return "把 iPhone 连到受信任的电脑，解锁并点“信任”，再做一次 host 配对。"
        case .developerModeNeeded:
            return "在设置 → 隐私与安全性里打开“开发者模式”，手机会重启一次。"
        case .ddiUnverified:
            return "开发者磁盘镜像（DDI）未验证：它来自 Xcode 或第三方镜像，iOS 27 重启后保留。控制通道没有应答前，这里只报“未验证”，不假装已挂载。"
        case .vpnOff:
            return "打开 LocalDevVPN 并点 Connect。Tunnel IP 须为 10.7.0.2/30，Device IP 须为 10.7.0.1/32。"
        case .vpnWrongIP:
            return "LocalDevVPN 的 Tunnel IP 不对：改成 10.7.0.2/30（默认的 10.7.0.1.1/32 收不到手机的应答），Device IP 保持 10.7.0.1/32，然后重新 Connect。"
        case .wdaUnreachable:
            return "WDA 控制服务没有应答：确认 helper 已安装并运行、DDI 已挂载、VPN 已连接，再点一次检测。"
        case .ready:
            return "控制通道已通：可以截图、读屏、点按、滑动、输入、启动应用。"
        }
    }
}
