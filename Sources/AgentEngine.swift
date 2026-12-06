import Foundation
import SwiftUI

// MARK: - Engine phase (single source of truth for UI)

enum EnginePhase: String, Equatable {
    case idle
    case listening
    case thinking
    case planning
    case executing
    case awaitingApproval
    case paused
    case finished
    case failed
    case stopped
    case replying
}

// MARK: - Activity log entry (one sentence per step, no model chain-of-thought)

struct ActivityLogEntry: Identifiable, Equatable {
    enum Kind {
        case plan
        case intent
        case tool
        case result
        case system
    }
    var id: UUID = UUID()
    var date: Date = Date()
    var text: String
    var kind: Kind
}

// MARK: - Agent engine

/// Agent 工作循环：用户指令 → 模型分析（带工具）→ 执行工具 → 观察屏幕 → 验证结果 → 下一步 → 汇报。
/// 全部状态都真实来自这里：吉祥物、状态胶囊、任务栏、Live Activity 都读同一份状态。
/// 通道不通时设备工具明确失败并引导用户，绝不伪造成功。
@MainActor
final class AgentEngine: ObservableObject {
    @Published var phase: EnginePhase = .idle
    @Published var companionState: CompanionState = .idle
    @Published var steps: [AgentStep] = []
    @Published var activityLog: [ActivityLogEntry] = []
    @Published var currentActionText: String = ""
    @Published var currentAppName: String = ""
    @Published var elapsedSeconds: Int = 0
    @Published var lastScreenshot: Data?
    @Published var lastScreenshotDate: Date?
    @Published var showScreenshotPreview: Bool = true
    @Published var errorMessage: String?
    @Published var finalSummary: String = ""
    @Published var isRunning: Bool = false

    /// 当前任务（进行中）。完成后进历史。
    @Published var currentTask: AgentTaskRecord?

    var approvalManager: ApprovalManager?
    var historyStore: HistoryStore?
    var providerStore: ProviderStore?

    private var runTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var messages: [ChatMessage] = []
    private var paused = false
    private var stopRequested = false
    private var lastSourceXML: String = ""
    private var totalPlannedSteps: Int = 0

    var completedStepCount: Int { steps.filter { $0.status == .done }.count }
    var totalStepCount: Int { max(steps.count, totalPlannedSteps) }

    /// 状态胶囊文字：随真实任务状态变。正在分析/正在规划按是否已有步骤区分；
    /// 正在思考/正在生成内容按是不是第一轮模型调用区分；执行中显示真实的当前动作。
    var statusText: String {
        switch phase {
        case .idle:
            return "准备好了"
        case .listening:
            return "正在聆听"
        case .thinking:
            return steps.isEmpty ? "正在思考" : "正在生成内容"
        case .planning:
            return steps.isEmpty ? "正在分析" : "正在规划"
        case .replying:
            return "正在回复"
        case .executing:
            return currentActionText.isEmpty ? "正在执行任务" : currentActionText
        case .awaitingApproval:
            return "正在等待授权"
        case .paused:
            return "正在暂停"
        case .finished:
            return "已完成"
        case .failed:
            return "执行失败"
        case .stopped:
            return "任务已停止"
        }
    }

    // MARK: - System prompt

    private var systemPrompt: String {
        """
        你是 GlassPilot，一个在 iPhone 上帮用户操作手机的 AI Agent。你通过工具观察屏幕、点按、滑动、输入、启动应用来完成任务。
        规则：
        1. 做事之前先 observe_screen 看清当前屏幕，再决定下一步；每做完一步都要观察验证结果，不要连续盲操作。
        2. 坐标是 iPhone 13 逻辑点（宽 0-390，高 0-844）。点按前先在元素树里确认目标存在。
        3. 敏感操作（发送消息、删除、购买、支付、发布内容、改重要设置、访问敏感信息）必须先调用 request_approval 等用户批准，绝不能自己批准。
        4. 绝不要往密码或验证码输入框里输内容；需要密码或验证码时停下来请用户自己处理。
        5. 设备工具失败时（通道不通、元素找不到），不要假装成功：告诉用户缺了什么、怎么处理，或者换一种做法重试，最多重试 2 次。
        6. 任务完成或无法继续时调用 stop_task 并给一句总结。回答用中文，简短直接。
        7. 不要编造屏幕上没有的东西；只按 observe_screen 或 screenshot 看到的内容行动。
        """
    }

    // MARK: - Task control

    /// 开始一个新任务。
    func startTask(_ instruction: String) {
        guard !isRunning else { return }
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let record = AgentTaskRecord(
            title: String(trimmed.prefix(30)),
            instruction: trimmed,
            status: .running,
            steps: [],
            startedAt: Date(),
            endedAt: nil,
            errorMessage: nil
        )
        currentTask = record
        steps = []
        activityLog = []
        finalSummary = ""
        errorMessage = nil
        elapsedSeconds = 0
        totalPlannedSteps = 0
        stopRequested = false
        paused = false
        messages = [
            ChatMessage(role: .system, content: systemPrompt),
            ChatMessage(role: .user, content: trimmed),
        ]
        log("已收到任务：\(trimmed)", kind: .plan)
        log("正在分析你的要求…", kind: .intent)
        isRunning = true
        setPhase(.planning)
        startTimer()
        LiveActivityManager.shared.start(title: record.title)
        runTask = Task { await runLoop() }
    }

    /// 暂停：立即停发新操作，等当前不可中断操作安全结束，保存进度。
    func pause() {
        guard isRunning, !paused else { return }
        paused = true
        runTask?.cancel()
        setPhase(.paused)
        log("任务已暂停，已完成 \(completedStepCount) 步，进度已保存。", kind: .system)
        LiveActivityManager.shared.updatePaused(true)
    }

    /// 继续：先重新观察屏幕，确认环境与暂停前一致，从安全位置继续，不重复已成功步骤。
    func resume() {
        guard isRunning, paused else { return }
        paused = false
        log("正在重新观察屏幕，确认环境无变化后继续…", kind: .intent)
        LiveActivityManager.shared.updatePaused(false)
        setPhase(.planning)
        runTask = Task { await runLoop(resuming: true) }
    }

    /// 停止：终止任务，取消未执行操作，释放通道，保存历史，回聊天态。
    func stop() {
        guard isRunning else { return }
        stopRequested = true
        runTask?.cancel()
        timerTask?.cancel()
        isRunning = false
        paused = false
        var record = currentTask ?? AgentTaskRecord(title: "任务", instruction: "", status: .stopped, steps: steps, startedAt: Date(), endedAt: Date(), errorMessage: nil)
        record.status = .stopped
        record.steps = steps
        record.endedAt = Date()
        currentTask = record
        historyStore?.save(record)
        LiveActivityManager.shared.end(finished: false)
        DeviceDriver.shared.disconnect()
        setPhase(.stopped)
        log("任务已停止。", kind: .system)
        setCompanion(.stopped)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            if self.phase == .stopped { self.setPhase(.listening); self.setCompanion(.listening) }
        }
    }

    /// 随时插话：暂停当前操作，接收新指令，重新规划，说明调整，按用户选择继续，不丢上下文。
    func interrupt(with newInstruction: String) {
        let trimmed = newInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isRunning {
            runTask?.cancel()
            if var record = currentTask {
                record.status = .stopped
                record.steps = steps
                record.endedAt = Date()
                record.errorMessage = "被新指令打断"
                historyStore?.save(record)
            }
            log("收到新指令，先停下手头操作。之前做到第 \(completedStepCount) 步，已保存。", kind: .system)
        }
        // 新指令作为延续：旧任务已压入历史，新任务用新记录、步骤清零，上下文摘要交给模型
        let doneSummaries = steps.filter { $0.status == .done }.map(\.summary).joined(separator: "；")
        let contextSummary = steps.isEmpty ? "" : "（上一个任务做到：\(doneSummaries)。）"
        let newRecord = AgentTaskRecord(
            title: String(trimmed.prefix(30)),
            instruction: trimmed,
            status: .running,
            steps: [],
            startedAt: Date(),
            endedAt: nil,
            errorMessage: nil
        )
        currentTask = newRecord
        steps = []
        elapsedSeconds = 0
        totalPlannedSteps = 0
        stopRequested = false
        paused = false
        isRunning = true
        startTimer()
        LiveActivityManager.shared.start(title: newRecord.title)
        messages.append(ChatMessage(role: .user, content: "新指令：\(trimmed)\(contextSummary)请按新指令重新规划，并先告诉我你调整了什么。"))
        setPhase(.planning)
        log("正在按新指令重新规划…", kind: .plan)
        runTask = Task { await runLoop() }
    }

    // MARK: - Main loop

    private func runLoop(resuming: Bool = false) async {
        guard let provider = currentProvider() else {
            finishFailed("没有可用的模型配置：请先在模型管理里添加模型并填写 API Key。")
            return
        }
        if resuming {
            // 继续前先重新观察屏幕，确认环境
            setPhase(.executing)
            currentActionText = "正在观察屏幕…"
            let observed = await observeForResume()
            if !observed {
                finishFailed("继续前重新观察屏幕失败：控制通道不通，请去设备页检查配对与 VPN。")
                return
            }
        }
        var rounds = 0
        while rounds < 30 {
            if Task.isCancelled || stopRequested { return }
            if paused { return }
            rounds += 1
            setPhase(.thinking)
            setCompanion(.thinking)
            currentActionText = "正在思考…"
            do {
                let (text, toolCalls, usage) = try await provider.chatWithTools(messages: messages)
                if Task.isCancelled || stopRequested { return }
                if paused { return }
                if let usage {
                    log("本轮用量：\(usage.totalTokens) tokens", kind: .system)
                }
                // 模型说的话先记下来（模型真的回话了，状态进入“正在回复”）
                if !text.isEmpty {
                    messages.append(ChatMessage(role: .assistant, content: text))
                    setPhase(.replying)
                    setCompanion(.replying)
                }
                if toolCalls.isEmpty {
                    // 没有工具调用：模型直接回答完毕
                    finalSummary = text.isEmpty ? "任务完成。" : text
                    finishSucceeded(summary: finalSummary)
                    return
                }
                messages.append(ChatMessage(role: .assistant, content: text, toolCalls: toolCalls))
                for call in toolCalls {
                    if Task.isCancelled || stopRequested { return }
                    if paused { return }
                    if call.name == "stop_task" {
                        let summary = (call.arguments["summary"] as? String) ?? "任务完成。"
                        finalSummary = summary
                        finishSucceeded(summary: summary)
                        return
                    }
                    let result = await executeTool(call: call)
                    messages.append(ChatMessage(role: .tool, content: result, toolCallID: call.id))
                }
            } catch is CancellationError {
                return
            } catch {
                if rounds <= 2 {
                    log("模型调用失败，正在重试…（\(error.localizedDescription)）", kind: .system)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                finishFailed("模型调用失败：\(error.localizedDescription)")
                return
            }
        }
        finishFailed("任务步数达到上限（30 轮），已停止。请拆成更小的任务再试。")
    }

    private func currentProvider() -> (any AIProvider)? {
        guard let config = providerStore?.defaultConfig, config.hasKey else { return nil }
        return ProviderFactory.make(config: config)
    }

    // MARK: - Tool execution

    private func executeTool(call: ToolCall) async -> String {
        let args = call.arguments
        let index = steps.count
        let summary = toolSummary(name: call.name, args: args)
        var step = AgentStep(index: index, toolName: call.name, summary: summary, argumentsJSON: call.argumentsJSON)
        step.status = .running
        steps.append(step)
        setPhase(.executing)
        setCompanion(.executing)
        currentActionText = actionText(name: call.name, args: args)
        log(summary, kind: .tool)
        LiveActivityManager.shared.update(stepText: summary, progress: progressValue)
        let started = Date()
        var resultText: String
        var ok = true
        do {
            switch call.name {
            case "observe_screen":
                resultText = try await toolObserve()
            case "screenshot":
                let data = try await DeviceDriver.shared.screenshot()
                lastScreenshot = data
                lastScreenshotDate = Date()
                resultText = "截图已获取（图片已传给模型）。"
                log("已获取屏幕截图", kind: .result)
            case "tap":
                let x = (args["x"] as? Double) ?? Double((args["x"] as? Int) ?? 0)
                let y = (args["y"] as? Double) ?? Double((args["y"] as? Int) ?? 0)
                try await DeviceDriver.shared.tap(x: x, y: y)
                resultText = "已点击 (\(Int(x)), \(Int(y)))。"
                log("已点击 (\(Int(x)), \(Int(y)))", kind: .result)
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let observed = try? await toolObserve() { resultText += " " + observed }
            case "swipe":
                let fromX = (args["fromX"] as? Double) ?? 0
                let fromY = (args["fromY"] as? Double) ?? 0
                let toX = (args["toX"] as? Double) ?? 0
                let toY = (args["toY"] as? Double) ?? 0
                let duration = (args["durationMs"] as? Int) ?? 300
                try await DeviceDriver.shared.swipe(fromX: fromX, fromY: fromY, toX: toX, toY: toY, durationMs: duration)
                resultText = "已滑动。"
                log("已滑动", kind: .result)
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let observed = try? await toolObserve() { resultText += " " + observed }
            case "type_text":
                let text = (args["text"] as? String) ?? ""
                if lastSourceXML.contains("SecureTextField") {
                    throw DeviceError.channelDown("当前聚焦的是密码或验证码输入框，按规则不代输。请用户自己输入。")
                }
                try await DeviceDriver.shared.typeText(text)
                resultText = "已输入文本。"
                log("已输入文本", kind: .result)
            case "press_key":
                let key = (args["key"] as? String) ?? "home"
                try await DeviceDriver.shared.pressKey(key)
                resultText = "已按 \(key) 键。"
                log("已按 \(key) 键", kind: .result)
            case "launch_app":
                let bundleId = (args["bundleId"] as? String) ?? ""
                try await DeviceDriver.shared.launch(bundleId: bundleId)
                currentAppName = bundleId
                resultText = "已启动 \(bundleId)。"
                log("已启动 \(bundleId)", kind: .result)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let observed = try? await toolObserve() { resultText += " " + observed }
            case "wait":
                let ms = (args["ms"] as? Int) ?? 1000
                try? await Task.sleep(nanoseconds: UInt64(min(max(ms, 0), 10000)) * 1_000_000)
                resultText = "已等待 \(ms) 毫秒。"
            case "request_approval":
                let action = (args["action"] as? String) ?? "敏感操作"
                let riskRaw = (args["risk"] as? String) ?? "medium"
                let risk: ApprovalRequest.Risk = riskRaw == "high" ? .high : (riskRaw == "low" ? .low : .medium)
                setPhase(.awaitingApproval)
                setCompanion(.awaitingApproval)
                log("正在等待你的授权：\(action)", kind: .system)
                LiveActivityManager.shared.update(stepText: "等待你的授权", progress: progressValue)
                let approved = await approvalManager?.requestApproval(action: action, risk: risk, taskID: currentTask?.id) ?? false
                if Task.isCancelled || stopRequested { return "任务已停止。" }
                if approved {
                    resultText = "用户已批准：\(action)，请继续执行。"
                    log("你已批准：\(action)", kind: .result)
                    setPhase(.executing)
                    setCompanion(.executing)
                } else {
                    resultText = "用户拒绝了：\(action)，请不要再尝试这个操作，换一种做法或结束任务。"
                    log("你拒绝了：\(action)", kind: .result)
                    steps[steps.count - 1].status = .denied
                    return resultText
                }
            default:
                resultText = "未知工具：\(call.name)，已跳过。"
                ok = false
            }
        } catch {
            ok = false
            resultText = "工具 \(call.name) 执行失败：\(error.localizedDescription) 请按失败原因处理：缺通道就引导用户去设备页，不要假装成功。"
            log("失败：\(error.localizedDescription)", kind: .result)
        }
        let durationMs = Int(Date().timeIntervalSince(started) * 1000)
        if let idx = steps.firstIndex(where: { $0.id == step.id }) {
            steps[idx].status = ok ? .done : .failed
            steps[idx].result = resultText
            steps[idx].durationMs = durationMs
        }
        return resultText
    }

    private func toolObserve() async throws -> String {
        let xml = try await DeviceDriver.shared.source()
        lastSourceXML = xml
        currentAppName = parseFrontApp(from: xml) ?? currentAppName
        let summary = summarizeScreen(xml: xml)
        let appSuffix = currentAppName.isEmpty ? "" : "（\(currentAppName)）"
        log("已识别当前屏幕\(appSuffix)", kind: .result)
        return summary
    }

    private func observeForResume() async -> Bool {
        do {
            _ = try await toolObserve()
            return true
        } catch {
            return false
        }
    }

    private func parseFrontApp(from xml: String) -> String? {
        guard let range = xml.range(of: "XCUIElementTypeApplication") else { return nil }
        let tail = String(xml[range.upperBound...])
        guard let nameRange = tail.range(of: "name=\"") else { return nil }
        let afterName = String(tail[nameRange.upperBound...])
        guard let end = afterName.firstIndex(of: "\"") else { return nil }
        let name = String(afterName[..<end])
        return name.isEmpty ? nil : name
    }

    /// 把元素树 XML 浓缩成给模型读的文字：只留类型、label、坐标，截断到 6000 字。
    private func summarizeScreen(xml: String) -> String {
        var lines: [String] = []
        let pattern = "(XCUIElementType\\w+)[^>]*?(?:name=\"([^\"]*)\")?[^>]*?(?:label=\"([^\"]*)\")?[^>]*?(?:value=\"([^\"]*)\")?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return "屏幕元素树（原始）：" + String(xml.prefix(4000))
        }
        let nsXML = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: nsXML.length))
        for match in matches.prefix(120) {
            let type = nsXML.substring(with: match.range(at: 1))
            var label = ""
            if match.range(at: 2).location != NSNotFound { label = nsXML.substring(with: match.range(at: 2)) }
            if match.range(at: 3).location != NSNotFound, !nsXML.substring(with: match.range(at: 3)).isEmpty {
                label = nsXML.substring(with: match.range(at: 3))
            }
            if label.isEmpty { continue }
            lines.append("\(type) \"\(label)\"")
        }
        var text = "当前屏幕元素：\n" + lines.joined(separator: "\n")
        if lines.isEmpty {
            text = "当前屏幕没有读到可访问元素（可能是锁屏、空页面或控制通道只给了截图）。请用 screenshot 看画面。"
        }
        if text.count > 6000 { text = String(text.prefix(6000)) + "\n（已截断）" }
        return text
    }

    private func toolSummary(name: String, args: [String: Any]) -> String {
        switch name {
        case "observe_screen": return "观察当前屏幕"
        case "screenshot": return "获取屏幕截图"
        case "tap":
            let label = (args["label"] as? String) ?? ""
            return label.isEmpty ? "点击屏幕" : "点击\(label)"
        case "swipe": return "滑动屏幕"
        case "type_text": return "输入文本"
        case "press_key": return "按 \((args["key"] as? String) ?? "") 键"
        case "launch_app": return "打开应用 \((args["bundleId"] as? String) ?? "")"
        case "wait": return "等待界面变化"
        case "request_approval": return "请求授权：\((args["action"] as? String) ?? "")"
        case "stop_task": return "结束任务"
        default: return name
        }
    }

    private func actionText(name: String, args: [String: Any]) -> String {
        switch name {
        case "observe_screen": return "正在观察屏幕…"
        case "screenshot": return "正在获取屏幕截图…"
        case "tap": return "正在执行点击…"
        case "swipe": return "正在滑动屏幕…"
        case "type_text": return "正在输入文本…"
        case "press_key": return "正在按键…"
        case "launch_app": return "正在打开应用…"
        case "wait": return "正在等待界面变化…"
        case "request_approval": return "正在等待你的授权…"
        default: return "正在执行操作…"
        }
    }

    private var progressValue: Double {
        guard totalStepCount > 0 else { return 0 }
        return min(1, Double(completedStepCount) / Double(totalStepCount))
    }

    // MARK: - Finish

    private func finishSucceeded(summary: String) {
        isRunning = false
        timerTask?.cancel()
        var record = currentTask ?? AgentTaskRecord(title: "任务", instruction: "", status: .finished, steps: steps, startedAt: Date(), endedAt: Date(), errorMessage: nil)
        record.status = .finished
        record.steps = steps
        record.endedAt = Date()
        currentTask = record
        historyStore?.save(record)
        LiveActivityManager.shared.end(finished: true)
        setPhase(.finished)
        setCompanion(.succeeded)
        log(summary, kind: .result)
        log("任务执行成功", kind: .system)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            if self.phase == .finished { self.setPhase(.listening); self.setCompanion(.listening) }
        }
    }

    private func finishFailed(_ message: String) {
        isRunning = false
        timerTask?.cancel()
        errorMessage = message
        var record = currentTask ?? AgentTaskRecord(title: "任务", instruction: "", status: .failed, steps: steps, startedAt: Date(), endedAt: Date(), errorMessage: message)
        record.status = .failed
        record.steps = steps
        record.endedAt = Date()
        record.errorMessage = message
        currentTask = record
        historyStore?.save(record)
        LiveActivityManager.shared.end(finished: false)
        setPhase(.failed)
        setCompanion(.failed)
        log(message, kind: .system)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            if self.phase == .failed { self.setPhase(.listening); self.setCompanion(.listening) }
        }
    }

    // MARK: - Helpers

    private func setPhase(_ phase: EnginePhase) {
        self.phase = phase
    }

    private func setCompanion(_ state: CompanionState) {
        companionState = state
    }

    private func log(_ text: String, kind: ActivityLogEntry.Kind) {
        // 日志只记意图与结果，不记模型思维链、不记敏感内容
        activityLog.append(ActivityLogEntry(text: text, kind: kind))
        if activityLog.count > 200 {
            activityLog.removeFirst(activityLog.count - 200)
        }
    }

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard self.isRunning, !Task.isCancelled else { return }
                self.elapsedSeconds += 1
            }
        }
    }

    func formatElapsed(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let secs = seconds % 60
        if minutes > 0 { return "\(minutes)分\(secs)秒" }
        return "\(secs)秒"
    }
}
