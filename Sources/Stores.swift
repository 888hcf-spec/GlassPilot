import Foundation
import SwiftData

// MARK: - SwiftData task record

@Model
final class TaskRecord {
    @Attribute(.unique) var id: UUID
    var title: String
    var instruction: String
    var statusRaw: String
    var stepsData: Data
    var startedAt: Date
    var endedAt: Date?
    var errorMessage: String?

    init(record: AgentTaskRecord) {
        self.id = record.id
        self.title = record.title
        self.instruction = record.instruction
        self.statusRaw = record.status.rawValue
        self.stepsData = (try? JSONEncoder().encode(record.steps)) ?? Data()
        self.startedAt = record.startedAt
        self.endedAt = record.endedAt
        self.errorMessage = record.errorMessage
    }

    var status: TaskStatus {
        TaskStatus(rawValue: statusRaw) ?? .stopped
    }

    var steps: [AgentStep] {
        (try? JSONDecoder().decode([AgentStep].self, from: stepsData)) ?? []
    }
}

// MARK: - History store

@MainActor
final class HistoryStore: ObservableObject {
    @Published var records: [TaskRecord] = []
    private var context: ModelContext?

    func attach(_ context: ModelContext) {
        self.context = context
        fetch()
    }

    func fetch() {
        guard let context else { return }
        let descriptor = FetchDescriptor<TaskRecord>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        records = (try? context.fetch(descriptor)) ?? []
    }

    func save(_ record: AgentTaskRecord) {
        guard let context else { return }
        if let existing = records.first(where: { $0.id == record.id }) {
            existing.statusRaw = record.status.rawValue
            existing.stepsData = (try? JSONEncoder().encode(record.steps)) ?? Data()
            existing.endedAt = record.endedAt
            existing.errorMessage = record.errorMessage
        } else {
            context.insert(TaskRecord(record: record))
        }
        try? context.save()
        fetch()
    }

    func delete(_ record: TaskRecord) {
        guard let context else { return }
        context.delete(record)
        try? context.save()
        fetch()
    }

    func clearAll() {
        guard let context else { return }
        for record in records { context.delete(record) }
        try? context.save()
        fetch()
    }
}

// MARK: - Skill template (saved successful task)

/// 成功任务保存成的技能：名字 + 步骤模板。下次执行同类任务时可直接按模板跑。
struct SkillTemplate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var instruction: String
    var steps: [SkillStep]
    var createdAt: Date = Date()

    struct SkillStep: Codable, Equatable {
        var toolName: String
        var summary: String
        var argumentsJSON: String
    }

    /// 从一次成功任务生成模板（调用前先让用户检查并清除敏感内容）。
    static func from(task: AgentTaskRecord, name: String) -> SkillTemplate {
        let steps = task.steps
            .filter { $0.status == .done }
            .map { SkillStep(toolName: $0.toolName, summary: $0.summary, argumentsJSON: $0.argumentsJSON) }
        return SkillTemplate(name: name, instruction: task.instruction, steps: steps)
    }

    /// 一键清除敏感字段：含密码、账号、验证码、电话、地址、支付等关键词的参数与结果。
    func scrubbed() -> SkillTemplate {
        var copy = self
        let sensitiveKeywords = ["密码", "password", "账号", "验证码", "code", "电话", "phone", "地址", "支付", "pay", "卡号", "身份证", "token", "key"]
        func scrub(_ text: String) -> String {
            var result = text
            for keyword in sensitiveKeywords {
                if result.localizedCaseInsensitiveContains(keyword) {
                    result = "（已清除敏感内容）"
                    break
                }
            }
            return result
        }
        copy.instruction = scrub(copy.instruction)
        copy.steps = copy.steps.map { step in
            SkillStep(toolName: step.toolName, summary: scrub(step.summary), argumentsJSON: scrub(step.argumentsJSON))
        }
        return copy
    }
}

// MARK: - Skill store (UserDefaults JSON)

@MainActor
final class SkillStore: ObservableObject {
    @Published var skills: [SkillTemplate] = []
    private let key = "glasspilot.skills.v1"

    init() {
        load()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SkillTemplate].self, from: data) else { return }
        skills = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(skills) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func add(_ skill: SkillTemplate) {
        skills.insert(skill, at: 0)
        persist()
    }

    func delete(_ skill: SkillTemplate) {
        skills.removeAll { $0.id == skill.id }
        persist()
    }
}

// MARK: - Provider store

@MainActor
final class ProviderStore: ObservableObject {
    @Published var configs: [ProviderConfig] = []
    @Published var defaultConfigID: UUID?

    private let configsKey = "glasspilot.providers.v1"
    private let defaultKey = "glasspilot.defaultProvider.v1"

    init() {
        load()
        if configs.isEmpty {
            configs = [ProviderConfig(kind: .deepSeek), ProviderConfig(kind: .openAI), ProviderConfig(kind: .gemini), ProviderConfig(kind: .anthropic)]
            configs[0].isDefault = true
            defaultConfigID = configs[0].id
            persist()
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: configsKey),
           let decoded = try? JSONDecoder().decode([ProviderConfig].self, from: data) {
            configs = decoded
        }
        if let idString = UserDefaults.standard.string(forKey: defaultKey) {
            defaultConfigID = UUID(uuidString: idString)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(configs) {
            UserDefaults.standard.set(data, forKey: configsKey)
        }
        UserDefaults.standard.set(defaultConfigID?.uuidString, forKey: defaultKey)
    }

    var defaultConfig: ProviderConfig? {
        if let id = defaultConfigID, let found = configs.first(where: { $0.id == id }) { return found }
        return configs.first(where: { $0.isDefault }) ?? configs.first
    }

    func add(_ config: ProviderConfig) {
        configs.append(config)
        persist()
    }

    func update(_ config: ProviderConfig) {
        guard let index = configs.firstIndex(where: { $0.id == config.id }) else { return }
        configs[index] = config
        persist()
    }

    func remove(_ config: ProviderConfig) {
        configs.removeAll { $0.id == config.id }
        KeychainStore.shared.delete(forKey: config.keychainKey)
        if defaultConfigID == config.id {
            defaultConfigID = configs.first?.id
            configs.indices.forEach { configs[$0].isDefault = configs[$0].id == defaultConfigID }
        }
        persist()
    }

    func setDefault(_ config: ProviderConfig) {
        defaultConfigID = config.id
        configs.indices.forEach { configs[$0].isDefault = configs[$0].id == config.id }
        persist()
    }

    func setKey(_ key: String, for config: ProviderConfig) {
        KeychainStore.shared.save(key, forKey: config.keychainKey)
        objectWillChange.send()
    }

    func clearKey(for config: ProviderConfig) {
        KeychainStore.shared.delete(forKey: config.keychainKey)
        objectWillChange.send()
    }

    func testConnection(config: ProviderConfig) async -> String {
        let provider = ProviderFactory.make(config: config)
        return await provider.testConnection()
    }
}
