import SwiftUI

// MARK: - Companion: Pio
// 原创吉祥物：一颗半透明玻璃球小伙伴，带飞行员环（光环轨道），名字 Pio。
// 形象：玻璃球 + 腮红 + 光环在图片里（Assets.xcassets/Companion.imageset）；
// 眼睛用 SwiftUI 画，才能眨眼、转动、看向用户。动画全部 SwiftUI 实现，不用逐帧图。

enum CompanionState: String, Equatable {
    case idle
    case listening
    case thinking
    case replying
    case planning
    case executing
    case awaitingApproval
    case paused
    case succeeded
    case failed
    case stopped

    /// 状态相关的一句话（点吉祥物时显示）。
    var line: String {
        switch self {
        case .idle: return "我在这里，随时可以出发。"
        case .listening: return "我在听，你说。"
        case .thinking: return "让我想想……"
        case .replying: return "正在跟你说呢。"
        case .planning: return "正在想怎么做最顺。"
        case .executing: return "正在干活，别急。"
        case .awaitingApproval: return "这一步要你点头才行。"
        case .paused: return "先歇会儿，等你。"
        case .succeeded: return "搞定！"
        case .failed: return "这一步卡住了，我们换个办法。"
        case .stopped: return "停下来了，随时再来。"
        }
    }
}

// MARK: - Companion view
// Pio 放在正圆玻璃容器里：外层是固定 size 的正方形 frame + 圆形玻璃，
// 球体图片按 0.8*size 完整显示在圆内，不裁切。动画全部 SwiftUI 实现。

struct CompanionView: View {
    var state: CompanionState
    var size: CGFloat = 120

    @AppStorage("glasspilot.reduceCompanionMotion") private var reduceMotion = false
    @State private var breathing = false
    @State private var blinking = false
    @State private var bounce = false
    @State private var bubbleText: String?
    @State private var bubbleTask: Task<Void, Never>?
    @State private var blinkTask: Task<Void, Never>?

    /// 圆内球体的直径（留出边缘给光环和呼吸缩放）。
    private var ballSize: CGFloat { size * 0.8 }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                // 正圆玻璃容器（正方形 frame + 圆形玻璃 = 正圆）
                Color.clear
                // 玻璃球本体（图片：球体 + 腮红 + 飞行员光环）
                ZStack {
                    Image("Companion")
                        .resizable()
                        .scaledToFit()
                        .frame(width: ballSize, height: ballSize)
                    // 眼睛（SwiftUI 画：才能眨眼、转动、看向）
                    GeometryReader { geo in
                        HStack(spacing: geo.size.width * 0.10) {
                            eye
                            eye
                        }
                        .position(x: geo.size.width * 0.5, y: geo.size.height * eyeY)
                    }
                }
                .frame(width: ballSize, height: ballSize)
            }
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .liquidGlassCircle()
            .scaleEffect(breathingScale)
            .rotationEffect(.degrees(tiltDegrees))
            .offset(y: bounce ? -10 : 0)
            .animation(breathingAnimation, value: breathing)
            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: state)
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: bounce)
            .onAppear {
                breathing = true
                startBlinking()
            }
            .onDisappear {
                blinkTask?.cancel()
                blinkTask = nil
            }
            .onTapGesture {
                interact()
            }

            // 点一下的互动气泡
            if let bubbleText {
                Text(bubbleText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassCapsule()
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: bubbleText)
        .onChange(of: state) { _, _ in
            if state == .succeeded {
                celebrate()
            }
        }
    }

    // MARK: Eyes

    private var eye: some View {
        Capsule()
            .fill(Color.primary)
            .frame(width: ballSize * 0.075, height: ballSize * 0.11)
            .scaleEffect(x: 1, y: blinking ? 0.12 : 1.0)
            .offset(x: eyeLookX)
            .animation(.easeInOut(duration: 0.12), value: blinking)
    }

    /// 眼睛在球里的垂直位置（球心偏上一点）。
    private var eyeY: CGFloat { 0.46 }

    /// 眼睛看向：思考时看向一边，执行时专注看前。
    private var eyeLookX: CGFloat {
        switch state {
        case .thinking, .planning:
            return ballSize * 0.02
        default:
            return 0
        }
    }

    // MARK: Motion

    private var breathingScale: CGFloat {
        if reduceMotion { return 1.0 }
        if bounce { return 1.06 }
        switch state {
        case .executing:
            return breathing ? 1.03 : 1.0
        case .succeeded:
            return 1.05
        default:
            return breathing ? 1.04 : 1.0
        }
    }

    private var breathingAnimation: Animation? {
        if reduceMotion { return nil }
        switch state {
        case .executing:
            return .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
        default:
            return .easeInOut(duration: 1.8).repeatForever(autoreverses: true)
        }
    }

    private var tiltDegrees: Double {
        if reduceMotion { return 0 }
        switch state {
        case .thinking, .planning:
            return -7
        case .failed:
            return 6
        case .succeeded:
            return 0
        default:
            return 0
        }
    }

    private func startBlinking() {
        blinkTask?.cancel()
        blinkTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64.random(in: 2_200_000_000...4_000_000_000))
                await MainActor.run { blinking = true }
                try? await Task.sleep(nanoseconds: 140_000_000)
                await MainActor.run { blinking = false }
            }
        }
    }

    private func interact() {
        bounce = true
        bubbleText = state.line
        bubbleTask?.cancel()
        bubbleTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            await MainActor.run {
                bubbleText = nil
                bounce = false
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            bounce = false
        }
    }

    private func celebrate() {
        bounce = true
        bubbleText = CompanionState.succeeded.line
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { bounce = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { bubbleText = nil }
    }
}

// MARK: - Status capsule (under the companion)

/// 吉祥物正下方的小胶囊：文字随真实任务状态变，半透明玻璃，切换带过渡动画，宽度随文字自适应。
/// 同一时间只显示一个状态；有图标时显示图标，否则忙时显示转圈、闲时显示绿点。
struct StatusCapsule: View {
    var text: String
    var icon: String? = nil
    var isBusy: Bool = true

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(GlassAccent.blue)
            } else if isBusy {
                ProgressView()
                    .controlSize(.mini)
            } else {
                StatusDot(state: .ready)
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .liquidGlassCapsule()
        .animation(.easeInOut(duration: 0.25), value: text)
    }
}
