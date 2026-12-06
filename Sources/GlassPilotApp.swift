import SwiftUI
import SwiftData

@main
struct GlassPilotApp: App {
    @StateObject private var engine = AgentEngine()
    @StateObject private var approvalManager = ApprovalManager()
    @StateObject private var historyStore = HistoryStore()
    @StateObject private var skillStore = SkillStore()
    @StateObject private var providerStore = ProviderStore()
    @StateObject private var deviceStatus = DeviceStatusStore()

    @AppStorage("glasspilot.appearance") private var appearance = "system"

    private let container: ModelContainer = {
        do {
            return try ModelContainer(for: TaskRecord.self)
        } catch {
            fatalError("无法创建数据容器：\(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .environmentObject(approvalManager)
                .environmentObject(historyStore)
                .environmentObject(skillStore)
                .environmentObject(providerStore)
                .environmentObject(deviceStatus)
                .preferredColorScheme(colorScheme)
                .onAppear {
                    engine.approvalManager = approvalManager
                    engine.historyStore = historyStore
                    engine.providerStore = providerStore
                }
        }
        .modelContainer(container)
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

private struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var engine: AgentEngine

    var body: some View {
        TabView {
            ChatView()
                .tabItem { Label("聊天", systemImage: "bubble.left.and.text.bubble.right") }
                .tag(0)
            DeviceView()
                .tabItem { Label("设备", systemImage: "iphone") }
                .tag(1)
            ProvidersView()
                .tabItem { Label("模型", systemImage: "cpu") }
                .tag(2)
            HistoryView()
                .tabItem { Label("历史", systemImage: "clock.arrow.circlepath") }
                .tag(3)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        }
        .onAppear {
            historyStore.attach(modelContext)
        }
        .onOpenURL { url in
            // Live Activity 里的“停止任务”深链：回到 App 后真正停止任务
            if url.scheme == "glasspilot", url.host == "stop" {
                engine.stop()
            }
        }
    }
}
