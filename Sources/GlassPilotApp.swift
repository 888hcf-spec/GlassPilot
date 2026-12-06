import SwiftUI
import SwiftData

// MARK: - Tab router (shared selected tab, so the sidebar can jump to a tab)

@MainActor
final class TabRouter: ObservableObject {
    @Published var selectedTab = 0
}

// MARK: - App

@main
struct GlassPilotApp: App {
    @StateObject private var router = TabRouter()
    @StateObject private var engine = AgentEngine()
    @StateObject private var approvalManager = ApprovalManager()
    @StateObject private var historyStore = HistoryStore()
    @StateObject private var skillStore = SkillStore()
    @StateObject private var providerStore = ProviderStore()
    @StateObject private var connection = DeviceConnectionManager()

    @AppStorage("glasspilot.appearance") private var appearance = "system"
    @Environment(\.scenePhase) private var scenePhase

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
                .environmentObject(router)
                .environmentObject(engine)
                .environmentObject(approvalManager)
                .environmentObject(historyStore)
                .environmentObject(skillStore)
                .environmentObject(providerStore)
                .environmentObject(connection)
                .preferredColorScheme(colorScheme)
                .onAppear {
                    engine.approvalManager = approvalManager
                    engine.historyStore = historyStore
                    engine.providerStore = providerStore
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        // 回到前台：通道可能已中断，自动重新验证一次（超过 60 秒或被打断才跑）
                        connection.refreshIfNeeded()
                    case .background:
                        connection.noteBackgrounded()
                    case .inactive:
                        break
                    @unknown default:
                        break
                    }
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

// MARK: - Main tabs (only four: 聊天 / 任务 / 设备 / 设置)
// 模型管理从 Tab 栏移出，放在设置页的“模型管理”区；聊天页顶部保留当前模型名，点开可切换。

private struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var engine: AgentEngine
    @EnvironmentObject var router: TabRouter

    var body: some View {
        TabView(selection: $router.selectedTab) {
            NavigationStack {
                ChatView()
            }
            .tabItem { Label("聊天", systemImage: "message.fill") }
            .tag(0)
            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("任务", systemImage: "list.clipboard.fill") }
            .tag(1)
            NavigationStack {
                DeviceView()
            }
            .tabItem { Label("设备", systemImage: "iphone") }
            .tag(2)
            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape.fill") }
            .tag(3)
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
