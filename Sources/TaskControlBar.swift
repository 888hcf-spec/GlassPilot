import SwiftUI

// MARK: - Task capsule (top floating bar, only while a task runs)
// 参考 dsh-Go 悬浮条的原理（只参考原理）：胶囊 = 应用 + 当前动作 + 第 x/y 步 + 用时 + 暂停/停止；
// 点胶囊展开详情卡片；iOS 没有系统级悬浮窗，所以这是应用内胶囊，锁屏用 Live Activity 承接。

struct TaskCapsule: View {
    @ObservedObject var engine: AgentEngine
    @Binding var showDetail: Bool

    var body: some View {
        if engine.isRunning {
            HStack(spacing: 10) {
                // 当前应用
                Image(systemName: "apps.iphone")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GlassAccent.blue)
                    .frame(width: 30, height: 30)
                    .liquidGlassCircle()
                // 点中间展开详情（暂停/停止是独立按钮，不嵌套）
                VStack(alignment: .leading, spacing: 1) {
                    Text(engine.currentActionText.isEmpty ? "正在执行…" : engine.currentActionText)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("\(engine.currentAppName.isEmpty ? "GlassPilot" : engine.currentAppName) · 第 \(engine.completedStepCount)/\(max(engine.totalStepCount, 1)) 步 · \(engine.formatElapsed(engine.elapsedSeconds))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { showDetail.toggle() }
                // 暂停 / 继续
                Button {
                    if engine.phase == .paused { engine.resume() } else { engine.pause() }
                } label: {
                    Image(systemName: engine.phase == .paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .liquidGlassCircle()
                }
                .buttonStyle(GlassButtonStyle())
                // 停止
                Button {
                    engine.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.red)
                        .frame(width: 30, height: 30)
                        .liquidGlassCircle()
                }
                .buttonStyle(GlassButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .liquidGlassCapsule()
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

// MARK: - Task detail panel (expanded glass panel)

struct TaskDetailPanel: View {
    @ObservedObject var engine: AgentEngine
    @Binding var isPresented: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 最初任务
                    if let task = engine.currentTask {
                        detailSection(title: "最初任务") {
                            Text(task.instruction)
                                .font(.body)
                        }
                    }
                    // AI 计划（已完成 + 进行中的步骤）
                    detailSection(title: "AI 计划") {
                        if engine.steps.isEmpty {
                            Text("正在分析你的要求…")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(engine.steps) { step in
                                HStack(alignment: .top, spacing: 8) {
                                    stepIcon(step.status)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(step.summary)
                                            .font(.body)
                                        if !step.result.isEmpty {
                                            Text(step.result)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(3)
                                        }
                                    }
                                    Spacer()
                                    Text(step.durationMs > 0 ? "\(step.durationMs)ms" : "")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    // 当前应用 + 运行时间
                    detailSection(title: "当前状态") {
                        HStack {
                            Text("应用")
                            Spacer()
                            Text(engine.currentAppName.isEmpty ? "—" : engine.currentAppName)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("运行时间")
                            Spacer()
                            Text(engine.formatElapsed(engine.elapsedSeconds))
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("进度")
                            Spacer()
                            Text("第 \(engine.completedStepCount)/\(max(engine.totalStepCount, 1)) 步")
                                .foregroundStyle(.secondary)
                        }
                    }
                    // 最新屏幕预览（可关闭）
                    if engine.showScreenshotPreview, let data = engine.lastScreenshot, let uiImage = UIImage(data: data) {
                        detailSection(title: "最新屏幕预览") {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                    // 实时操作动态记录
                    detailSection(title: "实时动态") {
                        ActivityLogView(entries: engine.activityLog)
                    }
                    // 控制按钮
                    HStack(spacing: 12) {
                        Button(engine.phase == .paused ? "继续" : "暂停") {
                            if engine.phase == .paused { engine.resume() } else { engine.pause() }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("停止任务", role: .destructive) {
                            engine.stop()
                            isPresented = false
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
            .navigationTitle("任务详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { isPresented = false }
                }
            }
        }
    }

    private func detailSection<Content: View>(title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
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

// MARK: - Activity log (one-sentence timeline, no chain-of-thought)

struct ActivityLogView: View {
    var entries: [ActivityLogEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entries.isEmpty {
                Text("还没有动态。")
                    .font(.body)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries.suffix(30)) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text(timeString(entry.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)
                        Text(entry.text)
                            .font(.body)
                    }
                }
            }
        }
    }

    private func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}
