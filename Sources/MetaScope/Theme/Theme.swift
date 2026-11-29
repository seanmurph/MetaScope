import MetaScopeCore
import SwiftUI

// MARK: - Dynamic Font Scale Environment

private struct FontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

extension EnvironmentValues {
    var fontScale: CGFloat {
        get { self[FontScaleKey.self] }
        set { self[FontScaleKey.self] = newValue }
    }
}

struct ScaledFontModifier: ViewModifier {
    @Environment(\.fontScale) private var fontScale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: (size * fontScale).rounded(.toNearestOrAwayFromZero), weight: weight, design: design))
    }
}

extension View {
    func scaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(ScaledFontModifier(size: size, weight: weight, design: design))
    }
}

// MARK: - Color Tokens

enum Theme {
    // Deep obsidian / graphite palette
    static let canvas = Color(red: 0.047, green: 0.055, blue: 0.078)          // #0C0E14
    static let sidebar = Color(red: 0.059, green: 0.071, blue: 0.102)         // #0F121A
    static let surface = Color(red: 0.078, green: 0.094, blue: 0.133)         // #141822
    static let surfaceElevated = Color(red: 0.106, green: 0.125, blue: 0.176) // #1B202D
    static let surfaceHover = Color(red: 0.133, green: 0.157, blue: 0.220)    // #222838
    static let codeBackground = Color(red: 0.039, green: 0.047, blue: 0.067)  // #0A0C11

    // Borders
    static let border = Color.white.opacity(0.075)
    static let borderStrong = Color.white.opacity(0.14)
    static let borderAccent = Color(red: 0.506, green: 0.549, blue: 0.973).opacity(0.45)

    // Text hierarchy
    static let textPrimary = Color(red: 0.945, green: 0.957, blue: 0.980)     // #F1F4FA
    static let textSecondary = Color(red: 0.620, green: 0.663, blue: 0.745)   // #9EA9BE
    static let textMuted = Color(red: 0.424, green: 0.467, blue: 0.549)       // #6C778C

    // Semantic accents
    static let accent = Color(red: 0.506, green: 0.549, blue: 0.973)          // Indigo #818CF8
    static let accentBright = Color(red: 0.647, green: 0.706, blue: 0.988)    // #A5B4FC
    static let emerald = Color(red: 0.204, green: 0.827, blue: 0.600)         // #34D399
    static let rose = Color(red: 0.984, green: 0.443, blue: 0.522)            // #FB7185
    static let amber = Color(red: 0.984, green: 0.749, blue: 0.141)           // #FBBF24
    static let sky = Color(red: 0.220, green: 0.741, blue: 0.973)             // #38BDF8
    static let violet = Color(red: 0.753, green: 0.518, blue: 0.988)          // #C084FC
    static let teal = Color(red: 0.176, green: 0.831, blue: 0.749)            // #2DD4BF

    static func color(for generator: GeneratorType) -> Color {
        switch generator {
        case .comfyUI: return accent
        case .automatic1111: return sky
        case .novelAI: return violet
        case .invokeAI: return amber
        case .swarmUI: return teal
        case .fooocus: return Color(red: 0.957, green: 0.447, blue: 0.714)
        case .drawThings: return emerald
        case .midjourney: return Color(red: 0.580, green: 0.639, blue: 0.722)
        case .generic: return textSecondary
        case .none: return textMuted
        }
    }

    static func color(for category: ModelReference.Category) -> Color {
        switch category {
        case .checkpoint: return sky
        case .unet: return accent
        case .lora: return amber
        case .vae: return emerald
        case .clip: return violet
        case .controlNet: return rose
        case .upscaler: return teal
        case .embedding: return Color(red: 0.984, green: 0.573, blue: 0.235)
        case .ipAdapter: return Color(red: 0.957, green: 0.447, blue: 0.714)
        case .other: return textSecondary
        }
    }

    static func color(for kind: PromptSection.Kind) -> Color {
        switch kind {
        case .positive: return emerald
        case .negative: return rose
        case .character: return violet
        case .style: return sky
        }
    }
}

// MARK: - Reusable Dark Card Container

struct DarkCard<HeaderAccessory: View, Content: View>: View {
    @Environment(\.fontScale) private var fontScale
    let title: String
    let subtitle: String?
    let icon: String
    let accentColor: Color
    @ViewBuilder let headerAccessory: () -> HeaderAccessory
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        subtitle: String? = nil,
        icon: String,
        accentColor: Color = Theme.accent,
        @ViewBuilder headerAccessory: @escaping () -> HeaderAccessory = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.accentColor = accentColor
        self.headerAccessory = headerAccessory
        self.content = content
    }

    var body: some View {
        let badgeSize = max(22, (22 * fontScale).rounded())

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(accentColor)
                    .frame(width: badgeSize, height: badgeSize)
                    .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .scaledFont(size: 12.5, weight: .semibold)
                        .foregroundStyle(Theme.textPrimary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .scaledFont(size: 10.5, weight: .medium, design: .monospaced)
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                headerAccessory()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.02))

            Divider()
                .overlay(Theme.border)

            content()
                .padding(14)
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }
}

// MARK: - Copy Button with Tactile Feedback

struct CopyActionButton: View {
    let label: String
    let compact: Bool
    let action: () -> Void

    @State private var copied = false
    @State private var isHovering = false

    init(_ label: String = "Copy", compact: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.compact = compact
        self.action = action
    }

    var body: some View {
        Button {
            action()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                copied = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(.easeOut(duration: 0.2)) {
                    copied = false
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .scaledFont(size: compact ? 10 : 11, weight: .semibold)
                if !compact || copied {
                    Text(copied ? "Copied" : label)
                        .scaledFont(size: compact ? 10.5 : 11, weight: .medium)
                }
            }
            .foregroundStyle(copied ? Theme.emerald : (isHovering ? Theme.textPrimary : Theme.textSecondary))
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 4 : 5)
            .background(
                (copied ? Theme.emerald.opacity(0.16) : (isHovering ? Theme.surfaceHover : Theme.surfaceElevated)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(copied ? Theme.emerald.opacity(0.45) : Theme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(copied ? "Copied to clipboard" : "Copy \(label)")
    }
}

// MARK: - Pill Badge

struct StatusBadge: View {
    let text: String
    let color: Color
    let icon: String?

    init(_ text: String, color: Color, icon: String? = nil) {
        self.text = text
        self.color = color
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .scaledFont(size: 9.5, weight: .semibold)
            }
            Text(text)
                .scaledFont(size: 10.5, weight: .semibold)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 1))
    }
}
