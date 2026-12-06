import ActivityKit
import Foundation

// MARK: - Live Activity attributes
// iPhone 13 没有灵动岛：Live Activity 只出现在锁屏上。不要声称有灵动岛。

struct GlassPilotActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var stepText: String
        var progress: Double
        var isPaused: Bool
        var isFinished: Bool
    }

    var taskTitle: String
}

// MARK: - Live Activity manager (throttled: only on step/state change, no high-frequency refresh)

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var activity: Activity<GlassPilotActivityAttributes>?
    private var lastUpdate: Date = .distantPast
    private var lastStepText: String = ""

    private init() {}

    var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func start(title: String) {
        guard isSupported else { return }
        end(finished: false)
        let attributes = GlassPilotActivityAttributes(taskTitle: title)
        let state = GlassPilotActivityAttributes.ContentState(stepText: "正在开始…", progress: 0, isPaused: false, isFinished: false)
        do {
            activity = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil), pushType: nil)
            lastStepText = "正在开始…"
            lastUpdate = Date()
        } catch {
            activity = nil
        }
    }

    func update(stepText: String, progress: Double) {
        guard let activity else { return }
        // 节流：同一文字 2 秒内不重复推；进度变化小于 0.05 也不推
        let now = Date()
        if stepText == lastStepText && now.timeIntervalSince(lastUpdate) < 2 { return }
        lastStepText = stepText
        lastUpdate = now
        let state = GlassPilotActivityAttributes.ContentState(stepText: stepText, progress: progress, isPaused: false, isFinished: false)
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }

    func updatePaused(_ paused: Bool) {
        guard let activity else { return }
        let state = GlassPilotActivityAttributes.ContentState(
            stepText: paused ? "已暂停" : lastStepText,
            progress: 0,
            isPaused: paused,
            isFinished: false
        )
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }

    func end(finished: Bool) {
        guard let activity else { return }
        let state = GlassPilotActivityAttributes.ContentState(
            stepText: finished ? "任务完成" : "任务已结束",
            progress: finished ? 1 : 0,
            isPaused: false,
            isFinished: true
        )
        Task {
            await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
        self.activity = nil
    }
}
