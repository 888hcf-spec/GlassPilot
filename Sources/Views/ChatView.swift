import SwiftUI
import Speech
import AVFoundation

// MARK: - Chat exchange (one user message + agent reply, session-local)

struct ChatExchange: Identifiable {
    var id: UUID = UUID()
    var userText: String
    var replyText: String
    var steps: [AgentStep]
    var date: Date = Date()
}

// MARK: - Chat view

struct ChatView: View {
    @EnvironmentObject var engine: AgentEngine
    @EnvironmentObject var providerStore: ProviderStore
    @EnvironmentObject var approvalManager: ApprovalManager
    @EnvironmentObject var deviceStatus: DeviceStatusStore

    @State private var inputText = ""
    @State private var exchanges: [ChatExchange] = []
    @State private var showTaskDetail = false
    @State private var showModelPicker = false
    @State private var isRecording = false
    @State private var voiceError: String?
    @State private var speechRecognizer: SFSpeechRecognizer?
    @State private var recognitionTask: SFSpeechRecognitionTask?
    @State private var audioEngine: AVAudioEngine?

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                header
                ScrollViewReader { proxy in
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
                    .onChange(of: engine.activityLog.count) { _, _ in
                        // 有新动态时不强制滚动（避免打断阅读）；只在任务刚开始时到底部
                    }
                }
                Spacer(minLength: 0)
                inputBar
            }
            // 顶部任务胶囊（只在任务运行时出现）
            TaskCapsule(engine: engine, showDetail: $showTaskDetail)
                .padding(.top, 8)
                .animation(.easeInOut(duration: 0.25), value: engine.isRunning)
        }
        .sheet(isPresented: $showTaskDetail) {
            TaskDetailPanel(engine: engine, isPresented: $showTaskDetail)
        }
        .alert("语音输入", isPresented: Binding(get: { voiceError != nil }, set: { if !$0 { voiceError = nil } })) {
            Button("好", role: .cancel) { voiceError = nil }
        } message: {
            Text(voiceError ?? "")
        }
        .onDisappear {
            stopRecording()
        }
    }

    // MARK: - Header: mascot + name + model + device status

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                CompanionView(state: engine.companionState, size: 76)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("GlassPilot")
                            .font(.system(size: 22, weight: .bold))
                        Text("Pio")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassAccent.blue)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .liquidGlassCapsule()
                    }
                    Button {
                        showModelPicker.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(providerStore.defaultConfig?.model ?? "未配置模型")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 5) {
                        StatusDot(state: deviceDotState)
                        Text(deviceStatus.state.title)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            StatusCapsule(text: engine.statusText, isBusy: engine.isRunning && engine.phase != .paused)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .sheet(isPresented: $showModelPicker) {
            modelPickerSheet
        }
    }

    private var deviceDotState: StatusDot.State {
        switch deviceStatus.state {
        case .ready: return .ready
        case .unknown: return .off
        case .vpnOff, .vpnWrongIP, .wdaUnreachable, .ddiUnverified: return .warning
        default: return .off
        }
    }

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
            if deviceStatus.state != .ready {
                Text("提示：\(deviceStatus.state.guide)")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(cornerRadius: 16)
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

    // MARK: - Input bar

    private var inputBar: some View {
        HStack(spacing: 8) {
            // 语音入口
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
            TextField(engine.isRunning ? "插话：告诉 Pio 换个做法…" : "给 Pio 下达指令…", text: $inputText, axis: .vertical)
                .font(.body)
                .lineLimit(1...4)
                .padding(.horizontal, 4)
            // 停止按钮（任务运行时）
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
            // 发送
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(canSend ? GlassAccent.blue : Color.gray, in: Circle())
            }
            .buttonStyle(GlassButtonStyle())
            .disabled(!canSend)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .liquidGlassCapsule()
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        inputText = ""
        if engine.isRunning {
            engine.interrupt(with: text)
        } else {
            engine.startTask(text)
        }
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
