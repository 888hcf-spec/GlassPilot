import SwiftUI

// MARK: - Glass helpers
// Liquid Glass 是整体视觉语言、不是卖点：iOS 26+ 用原生 glassEffect，
// 低版本用 ultraThinMaterial 回退。只在操作处用一个强调色 #4D6BFE。

enum GlassAccent {
    static let blue = Color(hex: "4D6BFE")
}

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

extension View {
    /// 液态玻璃圆角矩形：iOS 26+ 原生 glassEffect，低版本 ultraThinMaterial。
    func liquidGlass(cornerRadius: CGFloat = 24) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            } else {
                self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
    }

    /// 液态玻璃胶囊。
    func liquidGlassCapsule() -> some View {
        Group {
            if #available(iOS 26.0, *) {
                self.glassEffect(.regular, in: .capsule)
            } else {
                self.background(.ultraThinMaterial, in: Capsule())
            }
        }
    }

    /// 液态玻璃圆。
    func liquidGlassCircle() -> some View {
        Group {
            if #available(iOS 26.0, *) {
                self.glassEffect(.regular, in: .circle)
            } else {
                self.background(.ultraThinMaterial, in: Circle())
            }
        }
    }

    /// 着色液态玻璃（强调色 tint）。
    func liquidGlassTinted(_ tint: Color, cornerRadius: CGFloat = 24) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                self.glassEffect(.regular.tint(tint.opacity(0.35)), in: .rect(cornerRadius: cornerRadius))
            } else {
                self.background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
    }
}

// MARK: - GlassCard

struct GlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 24
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .liquidGlass(cornerRadius: cornerRadius)
    }
}

// MARK: - GlassPill

struct GlassPill: View {
    var text: String
    var tint: Color?
    var icon: String?

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(tint ?? Color.primary)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .liquidGlassCapsule()
    }
}

// MARK: - GlassButtonStyle (press scale 0.96 + spring)

struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - StatusDot

struct StatusDot: View {
    enum State {
        case ready
        case busy
        case warning
        case off
    }
    var state: State

    private var color: Color {
        switch state {
        case .ready: return .green
        case .busy: return .blue
        case .warning: return .orange
        case .off: return .gray
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .shadow(color: color.opacity(0.6), radius: 3)
    }
}

// MARK: - UsageBadge

struct UsageBadge: View {
    var usage: Usage?

    var body: some View {
        if let usage, usage.totalTokens > 0 {
            Text("\(usage.totalTokens) tokens")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .liquidGlassCapsule()
        }
    }
}

// MARK: - RichTextView (code fences + Markdown)

struct RichTextView: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(segments(), id: \.offset) { segment in
                if segment.isCode {
                    Text(segment.text)
                        .font(.system(.body, design: .monospaced))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Text(attributed(segment.text))
                        .font(.body)
                }
            }
        }
    }

    private struct Segment: Identifiable {
        let id = UUID()
        var offset: Int
        var text: String
        var isCode: Bool
    }

    private func segments() -> [Segment] {
        var out: [Segment] = []
        var remaining = text
        var index = 0
        while let start = remaining.range(of: "```") {
            let before = String(remaining[..<start.lowerBound])
            if !before.isEmpty {
                out.append(Segment(offset: index, text: before, isCode: false))
                index += 1
            }
            let afterStart = String(remaining[start.upperBound...])
            if let end = afterStart.range(of: "```") {
                var code = String(afterStart[..<end.lowerBound])
                // 去掉首行语言标记
                if let newline = code.firstIndex(of: "\n") {
                    let firstLine = String(code[..<newline])
                    if !firstLine.contains(" ") && firstLine.count <= 20 {
                        code = String(code[newline...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                out.append(Segment(offset: index, text: code, isCode: true))
                index += 1
                remaining = String(afterStart[end.upperBound...])
            } else {
                out.append(Segment(offset: index, text: afterStart, isCode: true))
                index += 1
                remaining = ""
            }
        }
        if !remaining.isEmpty {
            out.append(Segment(offset: index, text: remaining, isCode: false))
        }
        return out
    }

    private func attributed(_ string: String) -> AttributedString {
        if let parsed = try? AttributedString(markdown: string) {
            return parsed
        }
        return AttributedString(string)
    }
}
