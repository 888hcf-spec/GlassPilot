import SwiftUI
import Speech
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

// 相册选择范围（自有枚举，调用处用字面量推断）
private enum PhotoPickKind {
    case images
    case videos
    case any
}

// MARK: - Chat exchange (one user message + agent reply, session-local)

struct ChatExchange: Identifiable {
    var id: UUID = UUID()
    var userText: String
    var replyText: String
    var steps: [AgentStep]
    var date: Date = Date()
}

// MARK: - Pending attachment
// 只记录文件名，不读文件内容、不发给模型。相册图片/视频用时间戳命名（PhotosPicker 不直接给原文件名）。

struct PendingAttachment: Identifiable {
    enum Kind {
        case image
        case video
        case file
    }
    var id: UUID = UUID()
    var name: String
    var kind: Kind
}

// MARK: - Chat view (minimal home, Muse-style)

struct ChatView: View {
    @EnvironmentObject var engine: AgentEngine
    @EnvironmentObject var providerStore: ProviderStore
    @EnvironmentObject var approvalManager: ApprovalManager
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var skillStore: SkillStore
    @EnvironmentObject var router: TabRouter

    @State private var inputText = ""
    @FocusState private var inputFocused: Bool
    @State private var exchanges: [ChatExchange] = []
    @State private var archivedSessions: [[ChatExchange]] = []
    @State private var showSidebar = false
    @State private var showTaskDetail = false
    @State private var showModelPicker = false
    @State private var showNewChatNotice = false
    @State private var selectedRecord: TaskRecord?
    @State private var attachments: [PendingAttachment] = []
    @State private var photoPickKind: PhotoPickKind = .images
    @State private var showPhotosPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var fileImporterMultiple = false
    @State private var isRecording = false
    @State private var voiceError: String?
    @State private var speechRecognizer: SFSpeechRecognizer?
    @State private var recognitionTask: SFSpeechRecognitionTask?
    @State private var audioEngine: AVAudioEngine?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                topBar
                // 顶部任务胶囊（只在任务运行时出现）
                if engine.isRunning {
                    TaskCapsule(engine: engine, showDetail: $showTaskDetail)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
                heroSection
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // 欢迎区（无对话时）
                        if exchanges.isEmpty && !engine.isRunning && engine.steps.isEmpty {
                            welcomeSection
                        }
                        // 历史对话
                        ForEach(exchanges) { exchange in
                            exchangeView(exchange)
                        }
                        // 进行中的任务：步骤时间线 + 动态 + 审批卡片
                        if engine.isRunning || !engine.steps.isEmpty {
                            liveTaskSection
                        }
                        // 审批卡片（等待用户决定）
                        ForEach(approvalManager.pending) { request in
                            approvalCard(request)
                        }
                        // 错误提示
                        if let error = engine.errorMessage {
                            Text(error)
                                .font(.body)
                                .foregroundStyle(.red)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .liquidGlass(cornerRadius: 18)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .padding(.bottom, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(TapGesture().onEnded { inputFocused = false })
            }
            .safeAreaInset(edge: .bottom) {
                inputBarArea
            }
            // 侧边栏（滑出式）
            if showSidebar {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.25)) { showSidebar = false }
                    }
                sidebarPanel
            }
        }
        .sheet(isPresented: $showTaskDetail) {
            TaskDetailPanel(engine: engine, isPresented: $showTaskDetail)
        }
        .sheet(isPresented: $showModelPicker) {
            modelPickerSheet
        }
        .sheet(item: $selectedRecord) { record in
            HistoryDetailView(record: record)
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $photoItem, matching: photoPickKind == .videos ? .videos : photoPickKind == .images ? .images : .any(of: [.images, .videos]))
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: fileImporterMultiple) { result in
            if case .success(let urls) = result {
                for url in urls {
                    attachments.append(PendingAttachment(name: url.lastPathComponent, kind: .file))
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { inputFocused = false }
            }
        }
        .alert("语音输入", isPresented: Binding(get: { voiceError != nil }, set: { if !$0 { voiceError = nil } })) {
            Button("好", role: .cancel) { voiceError = nil }
        } message: {
            Text(voiceError ?? "")
        }
        .onChange(of: photoItem) { item in
            guard let item else { return }
            let kind: PendingAttachment.Kind = photoPickKind == .videos ? .video : .image
            let prefix = kind == .video ? "视频" : "图片"
            Task {
                _ = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    let stamp = Self.timeFormatter.string(from: Date())
                    attachments.append(PendingAttachment(name: "\(prefix) \(stamp)", kind: kind))
                    photoItem = nil
                }
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    // MARK: - Top bar: sidebar | model | new chat

    private var topBar: some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showSidebar = true }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .liquidGlassCircle()
            }
            .buttonStyle(GlassButtonStyle())
            Spacer()
            Button {
                showModelPicker.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(providerStore.defaultConfig?.model ?? "未配置模型")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                newConversation()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .liquidGlassCircle()
            }
            .buttonStyle(GlassButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Hero: circular companion + status capsule

    /// 对话为空时 120pt，有对话时缩小到 84pt（仍是正圆），不占大屏。
    private var heroSize: CGFloat {
        exchanges.isEmpty && !engine.isRunning ? 120 : 84
    }

    private var heroSection: some View {
        VStack(spacing: 10) {
            CompanionView(state: engine.companionState, size: heroSize)
            StatusCapsule(text: engine.statusText, icon: statusIcon, isBusy: engine.isRunning && engine.phase != .paused)
        }
        .padding(.top, 10)
        .padding(.bottom, 2)
        .animation(.easeInOut(duration: 0.3), value: heroSize)
    }

    private var statusIcon: String? {
        switch engine.phase {
        case .listening: return "ear.fill"
        case .thinking: return "brain"
        case .planning: return "list.bullet"
        case .replying: return "text.bubble"
        case .executing: return "bolt.fill"
        case .awaitingApproval: return "hand.raised.fill"
        case .paused: return "pause.fill"
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .stopped: return "stop.fill"
        case .idle: return nil
        }
    }

    // MARK: - Sidebar

    private var sidebarPanel: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image("Companion")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                    Text("GlassPilot")
                        .font(.headline)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { showSidebar = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                Button {
                    newConversation()
                    withAnimation(.easeInOut(duration: 0.25)) { showSidebar = false }
                } label: {
                    Label("新建对话", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .liquidGlass(cornerRadius: 14)
                }
                .buttonStyle(GlassButtonStyle())
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                List {
                    if !archivedSessions.isEmpty {
                        Section("历史对话") {
                            ForEach(archivedSessions.indices, id: \.self) { index in
                                Button {
                                    restoreSession(index)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(archivedSessions[index].first?.userText ?? "对话")
                                            .font(.body)
                                            .lineLimit(1)
                                        Text("\(archivedSessions[index].count) 条对话")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Section("已保存任务") {
                        if historyStore.records.isEmpty {
                            Text("还没有任务记录。")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(historyStore.records.prefix(8)) { record in
                                Button {
                                    selectedRecord = record
                                } label: {
                                    HStack {
                                        Text(record.title)
                                            .font(.body)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(record.status == .finished ? "成功" : record.status == .failed ? "失败" : "进行中")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Section("我的技能") {
                        if skillStore.skills.isEmpty {
                            Text("还没有保存的技能。")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(skillStore.skills) { skill in
                                Text(skill.name)
                                    .font(.body)
                            }
                        }
                    }
                    Section("入口") {
                        Button {
                            goToTab(1)
                        } label: {
                            Label("任务历史", systemImage: "list.clipboard")
                        }
                        Button {
                            goToTab(2)
                        } label: {
                            Label("设备", systemImage: "iphone")
                        }
                        Button {
                            goToTab(3)
                        } label: {
                            Label("模型管理", systemImage: "cpu")
                        }
                        Button {
                            goToTab(3)
                        } label: {
                            Label("设置", systemImage: "gearshape")
                        }
                    }
                }
                .listStyle(.plain)
            }
            .frame(width: min(UIScreen.main.bounds.width * 0.82, 320))
            .background(Color(.systemBackground))
            Spacer()
        }
        .transition(.move(edge: .leading))
    }

    private func goToTab(_ tab: Int) {
        withAnimation(.easeInOut(duration: 0.25)) { showSidebar = false }
        router.selectedTab = tab
    }

    private func restoreSession(_ index: Int) {
        let session = archivedSessions[index]
        if exchanges.isEmpty {
            archivedSessions.remove(at: index)
        } else {
            archivedSessions[index] = exchanges
        }
        exchanges = session
        withAnimation(.easeInOut(duration: 0.25)) { showSidebar = false }
    }

    /// 新建对话：当前对话归档到侧边栏的历史对话；不删历史、不清 API 配置、不动配对；
    /// 正在执行的任务绝不中断，继续在任务栏运行，并给用户一句提示。
    private func newConversation() {
        if !exchanges.isEmpty {
            archivedSessions.insert(exchanges, at: 0)
            exchanges = []
        }
        inputText = ""
        inputFocused = false
        if engine.isRunning {
            showNewChatNotice = true
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await MainActor.run { showNewChatNotice = false }
            }
        }
    }

    // MARK: - Model picker

    private var modelPickerSheet: some View {
        NavigationStack {
            List {
                ForEach(providerStore.configs) { config in
                    Button {
                        providerStore.setDefault(config)
                        showModelPicker = false
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(config.name).font(.body)
                                Text(config.model).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if providerStore.defaultConfig?.id == config.id {
                                Image(systemName: "checkmark").foregroundStyle(GlassAccent.blue)
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showModelPicker = false }
                }
            }
        }
    }

    // MARK: - Welcome

    private var welcomeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("让 Pio 帮你操作手机")
                .font(.system(size: 20, weight: .bold))
            Text("输入一句话，Pio 会看屏幕、做规划、一步步帮你完成。比如：")
                .font(.body)
                .foregroundStyle(.secondary)
            ForEach(samplePrompts, id: \.self) { prompt in
                Button {
                    inputText = prompt
                } label: {
                    Text(prompt)
                        .font(.body)
                        .foregroundStyle(GlassAccent.blue)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlass(cornerRadius: 16)
                }
                .buttonStyle(GlassButtonStyle())
            }
        }
    }

    private var samplePrompts: [String] {
        [
            "打开设置，找到 Wi-Fi，查看当前连接的网络。",
            "打开 Safari，搜索今天的天气。",
            "打开相册，看看最新的一张照片。",
        ]
    }

    // MARK: - Exchange + live task

    private func exchangeView(_ exchange: ChatExchange) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // 用户气泡
            HStack {
                Spacer()
                Text(exchange.userText)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(GlassAccent.blue, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            // Agent 回复
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image("Companion")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 26, height: 26)
                    Text("Pio")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                RichTextView(text: exchange.replyText)
                if !exchange.steps.isEmpty {
                    Text("共 \(exchange.steps.filter { $0.status == .done }.count)/\(exchange.steps.count) 步完成")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(cornerRadius: 20)
        }
    }

    private var liveTaskSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let task = engine.currentTask {
                HStack {
                    Spacer()
                    Text(task.instruction)
                        .font(.body)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(GlassAccent.blue, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            // 步骤时间线
            ForEach(engine.steps) { step in
                HStack(alignment: .top, spacing: 8) {
                    stepIcon(step.status)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.summary).font(.body)
                        if !step.result.isEmpty {
                            Text(step.result)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    Spacer()
                }
            }
            // 最新屏幕预览
            if engine.showScreenshotPreview, let data = engine.lastScreenshot, let uiImage = UIImage(data: data) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("屏幕预览")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("隐藏") { engine.showScreenshotPreview = false }
                            .font(.caption)
                    }
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            } else if engine.isRunning {
                Button("显示屏幕预览") { engine.showScreenshotPreview = true }
                    .font(.caption)
            }
            // 实时动态
            if !engine.activityLog.isEmpty {
                ActivityLogView(entries: engine.activityLog)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(cornerRadius: 16)
            }
            // 任务结束：归档到对话
            if !engine.isRunning, let task = engine.currentTask, task.status == .finished {
                Button("归档到对话") {
                    exchanges.append(ChatExchange(
                        userText: task.instruction,
                        replyText: engine.finalSummary.isEmpty ? "任务完成。" : engine.finalSummary,
                        steps: engine.steps
                    ))
                    engine.currentTask = nil
                }
                .font(.callout)
                .buttonStyle(.bordered)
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

    // MARK: - Approval card

    private func approvalCard(_ request: ApprovalRequest) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "shield.fill")
                        .foregroundStyle(.orange)
                    Text("需要你的授权")
                        .font(.headline)
                    Spacer()
                    Text(request.risk == .high ? "高风险" : (request.risk == .medium ? "中风险" : "低风险"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .liquidGlassCapsule()
                }
                Text(request.actionDescription)
                    .font(.body)
                Text("只有你能批准，Agent 不能自己批准。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("允许") {
                        Task { await approvalManager.approve(request.id) }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("拒绝", role: .destructive) {
                        approvalManager.deny(request.id)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(14)
        }
    }

    // MARK: - Input bar (plus | text | mic + send)

    private var inputBarArea: some View {
        VStack(spacing: 8) {
            if showNewChatNotice {
                Text("新对话已建立，正在执行的任务继续在任务栏运行。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassCapsule()
            }
            if !attachments.isEmpty {
                attachmentChips
            }
            HStack(spacing: 8) {
                // 左侧：加号（附件菜单）
                Menu {
                    Button("添加图片") { pickPhoto(.images) }
                    Button("添加视频") { pickPhoto(.videos) }
                    Button("从相册选择") { pickPhoto(.any) }
                    Button("添加文件") { pickFile(multiple: true) }
                    Button("从系统文件中选择") { pickFile(multiple: false) }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle()
                }
                .buttonStyle(GlassButtonStyle())
                // 中间：多行文本输入（自适应高度）
                TextField(engine.isRunning ? "插话：告诉 Pio 换个做法…" : "给 Pio 下达指令…", text: $inputText, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .padding(.horizontal, 4)
                // 右侧：语音
                Button {
                    if isRecording { stopRecording() } else { startRecording() }
                } label: {
                    Image(systemName: isRecording ? "mic.fill" : "mic")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isRecording ? .red : .primary)
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle()
                }
                .buttonStyle(GlassButtonStyle())
                // 右侧：发送（有文字时显示）
                if canSend {
                    Button {
                        send()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(GlassAccent.blue, in: Circle())
                    }
                    .buttonStyle(GlassButtonStyle())
                }
                // 右侧：停止（任务运行时）
                if engine.isRunning {
                    Button {
                        engine.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.red, in: Circle())
                    }
                    .buttonStyle(GlassButtonStyle())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .liquidGlassCapsule()
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private var attachmentChips: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(attachments) { attachment in
                        HStack(spacing: 4) {
                            Image(systemName: attachment.kind == .image ? "photo" : attachment.kind == .video ? "video" : "doc")
                                .font(.system(size: 11))
                            Text(attachment.name)
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Button {
                                attachments.removeAll { $0.id == attachment.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlassCapsule()
                    }
                }
                .padding(.horizontal, 12)
            }
            Text("附件只记录文件名，不发给模型。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        var text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !attachments.isEmpty {
            let names = attachments.map(\.name).joined(separator: "、")
            text += text.isEmpty ? "[附件：\(names)]" : "\n[附件：\(names)]"
        }
        guard !text.isEmpty else { return }
        inputText = ""
        attachments = []
        // 发送后保持键盘弹出，方便继续输入
        if engine.isRunning {
            engine.interrupt(with: text)
        } else {
            engine.startTask(text)
        }
    }

    // MARK: - Attachments

    private func pickPhoto(_ kind: PhotoPickKind) {
        photoPickKind = kind
        showPhotosPicker = true
    }

    private func pickFile(multiple: Bool) {
        fileImporterMultiple = multiple
        showFileImporter = true
    }

    // MARK: - Voice input (SFSpeechRecognizer)

    private func startRecording() {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        guard let recognizer, recognizer.isAvailable else {
            voiceError = "这台设备不支持语音识别。"
            return
        }
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.voiceError = "语音识别未授权：请在设置 → GlassPilot 里打开语音识别。"
                    return
                }
                self.beginAudioSession(recognizer: recognizer)
            }
        }
    }

    private func beginAudioSession(recognizer: SFSpeechRecognizer) {
        let audioEngine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            voiceError = "无法启动录音：\(error.localizedDescription)"
            return
        }
        self.audioEngine = audioEngine
        self.speechRecognizer = recognizer
        isRecording = true
        recognitionTask = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                self.inputText = result.bestTranscription.formattedString
            }
            if error != nil || (result?.isFinal == true) {
                self.stopRecording()
            }
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            voiceError = "无法启动录音：\(error.localizedDescription)"
            stopRecording()
        }
    }

    private func stopRecording() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionTask?.cancel()
        recognitionTask = nil
        audioEngine = nil
        isRecording = false
    }
}
