import SwiftUI

// MARK: - History view

struct HistoryView: View {
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var skillStore: SkillStore
    @State private var selected: TaskRecord?

    var body: some View {
        List {
            if !skillStore.skills.isEmpty {
                Section("我的技能") {
                    ForEach(skillStore.skills) { skill in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(skill.name)
                                .font(.body)
                            Text("\(skill.steps.count) 步 · \(skill.createdAt, format: .dateTime.month().day())")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                skillStore.delete(skill)
                            }
                        }
                    }
                }
            }
            Section("任务历史") {
                if historyStore.records.isEmpty {
                    Text("还没有任务记录。完成一次任务后会出现在这里。")
                        .font(.body)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(historyStore.records) { record in
                        Button {
                            selected = record
                        } label: {
                            HStack {
                                statusIcon(record.status)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.title)
                                        .font(.body)
                                        .lineLimit(1)
                                    Text("\(record.startedAt, format: .dateTime.month().day().hour().minute()) · \(record.steps.count) 步")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(statusText(record.status))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                historyStore.delete(record)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("历史")
        .toolbar {
            if !historyStore.records.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") {
                        historyStore.clearAll()
                    }
                }
            }
        }
        .sheet(item: $selected) { record in
            HistoryDetailView(record: record)
        }
    }

    private func statusIcon(_ status: TaskStatus) -> some View {
        Group {
            switch status {
            case .finished:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .stopped, .denied:
                Image(systemName: "stop.circle.fill").foregroundStyle(.orange)
            case .running, .awaitingApproval:
                Image(systemName: "clock.fill").foregroundStyle(.blue)
            }
        }
        .font(.system(size: 16))
    }

    private func statusText(_ status: TaskStatus) -> String {
        switch status {
        case .finished: return "成功"
        case .failed: return "失败"
        case .stopped: return "已停止"
        case .denied: return "被拒绝"
        case .running: return "进行中"
        case .awaitingApproval: return "等授权"
        }
    }
}

// MARK: - History detail + replay + save as skill

struct HistoryDetailView: View {
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var skillStore: SkillStore
    @EnvironmentObject var approvalManager: ApprovalManager
    @Environment(\.dismiss) private var dismiss

    var record: TaskRecord

    @State private var showSaveSkill = false
    @State private var skillName = ""
    @State private var scrubSensitive = true
    @State private var savedMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 任务
                    GlassCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(record.title)
                                .font(.headline)
                            Text(record.instruction)
                                .font(.body)
                            HStack {
                                Text(record.startedAt, format: .dateTime.month().day().hour().minute())
                                Spacer()
                                Text("用时 \(record.endedAt.map { Int($0.timeIntervalSince(record.startedAt)) } ?? 0) 秒")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            if let error = record.errorMessage {
                                Text(error)
                                    .font(.callout)
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(14)
                    }
                    // 每步结果
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("步骤回放")
                                .font(.headline)
                            if record.steps.isEmpty {
                                Text("没有步骤记录。")
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(record.steps) { step in
                                HStack(alignment: .top, spacing: 8) {
                                    stepIcon(step.status)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(step.summary)
                                            .font(.body)
                                        if !step.result.isEmpty {
                                            Text(step.result)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Text(step.durationMs > 0 ? "\(step.durationMs)ms" : "")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(14)
                    }
                    // 授权记录（只显示属于本次任务的）
                    let approvals = approvalManager.history.filter { $0.taskID == record.id }
                    if !approvals.isEmpty {
                        GlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("授权记录")
                                    .font(.headline)
                                ForEach(approvals.prefix(10)) { approval in
                                    HStack {
                                        Text(approval.actionDescription)
                                            .font(.body)
                                            .lineLimit(2)
                                        Spacer()
                                        Text(approval.state == .approved ? "已批准" : "已拒绝")
                                            .font(.caption)
                                            .foregroundStyle(approval.state == .approved ? .green : .red)
                                    }
                                }
                            }
                            .padding(14)
                        }
                    }
                    // 保存为技能
                    if record.status == .finished {
                        Button("保存为技能") {
                            skillName = record.title
                            showSaveSkill = true
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                    }
                    if let savedMessage {
                        Text(savedMessage)
                            .font(.callout)
                            .foregroundStyle(.green)
                    }
                }
                .padding(16)
            }
            .navigationTitle("任务详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showSaveSkill) {
                saveSkillSheet
            }
        }
    }

    private var saveSkillSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("技能名字", text: $skillName)
                    Text("保存前请检查步骤里有没有个人信息、账号、密码等敏感内容。")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    Toggle("一键清除敏感字段", isOn: $scrubSensitive)
                } header: {
                    Text("保存为技能")
                }
                Section {
                    ForEach(record.steps.filter { $0.status == .done }) { step in
                        Text(step.summary)
                            .font(.body)
                    }
                } header: {
                    Text("将保存的步骤（仅成功的步骤）")
                }
            }
            .navigationTitle("保存为技能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showSaveSkill = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let name = skillName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        var skill = SkillTemplate.from(
                            task: AgentTaskRecord(
                                id: record.id,
                                title: record.title,
                                instruction: record.instruction,
                                status: record.status,
                                steps: record.steps,
                                startedAt: record.startedAt,
                                endedAt: record.endedAt,
                                errorMessage: record.errorMessage
                            ),
                            name: name
                        )
                        if scrubSensitive {
                            skill = skill.scrubbed()
                        }
                        skillStore.add(skill)
                        savedMessage = "已保存为技能“\(name)”。"
                        showSaveSkill = false
                    }
                }
            }
        }
    }

    private func stepIcon(_ status: AgentStep.Status) -> some View {
        Group {
            switch status {
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .running:
                ProgressView().controlSize(.mini)
            case .awaitingApproval:
                Image(systemName: "clock.fill").foregroundStyle(.orange)
            case .denied:
                Image(systemName: "nosign").foregroundStyle(.red)
            case .pending, .skipped:
                Image(systemName: "circle").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 15))
        .frame(width: 20, height: 20)
    }
}
