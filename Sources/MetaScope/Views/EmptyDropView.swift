import MetaScopeCore
import SwiftUI

struct EmptyDropView: View {
    let appState: AppState
    let isDropTargeted: Bool

    private let supportedGenerators: [GeneratorType] = [
        .comfyUI, .automatic1111, .novelAI, .invokeAI, .swarmUI, .fooocus, .drawThings, .midjourney
    ]

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            // Subtle ambient indigo glow
            RadialGradient(
                colors: [Theme.accent.opacity(isDropTargeted ? 0.22 : 0.08), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 380
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.25), value: isDropTargeted)

            VStack(spacing: 28) {
                // Drop Target Card
                VStack(spacing: 20) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.accent.opacity(isDropTargeted ? 0.22 : 0.12))
                            .frame(width: 72, height: 72)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
                            )

                        Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "sparkles.rectangle.stack")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(Theme.accentBright)
                            .scaleEffect(isDropTargeted ? 1.08 : 1.0)
                            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isDropTargeted)
                    }

                    VStack(spacing: 8) {
                        Text(isDropTargeted ? "Release to Inspect Metadata" : "Drop AI Images Anywhere")
                            .scaledFont(size: 21, weight: .semibold)
                            .foregroundStyle(Theme.textPrimary)

                        Text("Drop PNG, JPEG, or WebP files here, onto the Dock icon, use Finder “Open With”, or press ⌘V to paste.")
                            .scaledFont(size: 13)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }

                    HStack(spacing: 12) {
                        Button {
                            appState.presentOpenPanel()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "folder.badge.plus")
                                Text("Open Images")
                                Text("⌘O")
                                    .scaledFont(size: 10.5, weight: .medium, design: .monospaced)
                                    .foregroundStyle(.white.opacity(0.75))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            }
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            appState.pasteFromClipboard()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "doc.on.clipboard")
                                Text("Paste Image")
                                Text("⌘V")
                                    .scaledFont(size: 10.5, weight: .medium, design: .monospaced)
                                    .foregroundStyle(Theme.textMuted)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                            }
                            .scaledFont(size: 13, weight: .medium)
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Theme.borderStrong, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 44)
                .padding(.vertical, 40)
                .background(Theme.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? Theme.accent : Theme.borderStrong,
                            style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.2, dash: [7, 6])
                        )
                )

                // Supported Formats & Parsers Strip
                VStack(spacing: 10) {
                    Text("SUPPORTED GENERATORS & STEALTH METADATA")
                        .scaledFont(size: 10, weight: .semibold)
                        .tracking(1.1)
                        .foregroundStyle(Theme.textMuted)

                    FlowLayout(spacing: 8) {
                        ForEach(supportedGenerators, id: \.self) { gen in
                            StatusBadge(gen.rawValue, color: Theme.color(for: gen))
                        }
                        StatusBadge("Stealth PNG / RGB", color: Theme.emerald, icon: "eye.slash")
                    }
                    .frame(maxWidth: 580)
                }
            }
            .padding(32)
        }
    }
}

/// Compact wrapping flow layout for badges and parameter chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0 && rowWidth + spacing + size.width > maxWidth {
                totalHeight += rowHeight + spacing
                maxRowWidth = max(maxRowWidth, rowWidth)
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth = rowWidth == 0 ? size.width : rowWidth + spacing + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        totalHeight += rowHeight
        maxRowWidth = max(maxRowWidth, rowWidth)
        return CGSize(width: min(maxWidth, maxRowWidth), height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
