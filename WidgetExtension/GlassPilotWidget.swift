import SwiftUI
import WidgetKit
import ActivityKit

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xff) / 255
        let g = Double((value >> 8) & 0xff) / 255
        let b = Double(value & 0xff) / 255
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Live Activity widget (lock screen only; iPhone 13 has no Dynamic Island)

struct GlassPilotWidgetBundle: WidgetBundle {
    var body: some Widget {
        GlassPilotActivityWidget()
    }
}

struct GlassPilotActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GlassPilotActivityAttributes.self) { context in
            // 锁屏展开视图
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "paperplane.fill")
                        .foregroundStyle(Color(hex: "4D6BFE"))
                    Text(context.attributes.taskTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    if context.state.isPaused {
                        Text("已暂停")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Text(context.state.stepText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                ProgressView(value: context.state.progress)
                    .tint(Color(hex: "4D6BFE"))
                HStack {
                    Text("\(Int(context.state.progress * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    // 停止按钮：点开 App（Live Activity 里不能直接改 App 状态，用深链回 App 处理）
                    Link("停止任务", destination: URL(string: "glasspilot://stop")!)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.red)
                }
            }
            .padding(12)
            .activityBackgroundTint(Color(.systemBackground).opacity(0.85))
            .activitySystemActionForegroundColor(Color.primary)
        } dynamicIsland: { context in
            // iPhone 13 没有灵动岛；这里只为 API 完整保留最小实现，不会在无灵动岛的设备上显示。
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.taskTitle)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.progress * 100))%")
                        .font(.caption)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.stepText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } compactLeading: {
                Image(systemName: "paperplane.fill")
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption)
            } minimal: {
                Image(systemName: "paperplane.fill")
            }
        }
    }
}
