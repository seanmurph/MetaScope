import AppKit
import MetaScopeCore
import SwiftUI

struct ImagePreviewPane: View {
    let item: InspectedImage
    let appState: AppState

    @State private var zoomScale: CGFloat = 1.0
    @State private var showCheckerboard: Bool = false

    private var fileInfo: ImageFileInfo { item.metadata.fileInfo }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar: Filename & Generator Badges
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(fileInfo.fileName)
                        .scaledFont(size: 13.5, weight: .semibold)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        StatusBadge(
                            item.metadata.generator.rawValue,
                            color: Theme.color(for: item.metadata.generator),
                            icon: generatorIcon(item.metadata.generator)
                        )
                        if let details = item.metadata.generatorDetails, !details.isEmpty {
                            Text(details)
                                .scaledFont(size: 11, design: .monospaced)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        if item.metadata.isStealthMetadata {
                            StatusBadge("Stealth LSB", color: Theme.emerald, icon: "eye.slash")
                        }
                    }
                }

                Spacer(minLength: 8)

                // Zoom controls
                HStack(spacing: 2) {
                    iconButton("minus.magnifyingglass", help: "Zoom Out Image") {
                        withAnimation(.easeOut(duration: 0.15)) {
                            zoomScale = max(0.5, zoomScale - 0.25)
                        }
                    }
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            zoomScale = 1.0
                        }
                    } label: {
                        Text("\(Int((zoomScale * 100).rounded()))%")
                            .scaledFont(size: 10.5, weight: .medium, design: .monospaced)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(minWidth: 38)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .help("Reset Image Zoom")

                    iconButton("plus.magnifyingglass", help: "Zoom In Image") {
                        withAnimation(.easeOut(duration: 0.15)) {
                            zoomScale = min(4.0, zoomScale + 0.25)
                        }
                    }

                    if fileInfo.hasAlpha {
                        Divider().frame(height: 14).overlay(Theme.border).padding(.horizontal, 2)
                        iconButton(
                            "checkerboard.rectangle",
                            active: showCheckerboard,
                            help: "Toggle Transparency Grid"
                        ) {
                            showCheckerboard.toggle()
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.sidebar)

            Divider().overlay(Theme.border)

            // Image Viewport
            GeometryReader { geo in
                ZStack {
                    if showCheckerboard {
                        CheckerboardBackground()
                    } else {
                        Theme.codeBackground
                    }

                    if let nsImage = item.nsImage {
                        ScrollView([.horizontal, .vertical], showsIndicators: zoomScale > 1.01) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(
                                    width: max(1, (geo.size.width - 32) * zoomScale),
                                    height: max(1, (geo.size.height - 32) * zoomScale)
                                )
                                .shadow(color: .black.opacity(0.45), radius: 20, x: 0, y: 10)
                                .padding(16)
                                .onTapGesture(count: 2) {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        zoomScale = zoomScale > 1.05 ? 1.0 : 2.0
                                    }
                                }
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .scaledFont(size: 32)
                                .foregroundStyle(Theme.textMuted)
                            Text("Preview Unavailable")
                                .scaledFont(size: 13)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }

            Divider().overlay(Theme.border)

            // Bottom Specs & Quick Actions Bar
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    specPill(icon: "aspectratio", text: fileInfo.resolutionString)
                    if let ar = fileInfo.aspectRatioString {
                        specPill(icon: "rectangle.ratio.3.to.4", text: ar)
                    }
                    specPill(icon: "doc", text: fileInfo.format)
                    specPill(icon: "internaldrive", text: fileInfo.formattedFileSize)
                    if let source = item.metadata.extractionSource {
                        specPill(icon: "tag", text: source)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    if fileInfo.fileURL != nil {
                        footerButton("Reveal in Finder", icon: "folder") {
                            appState.revealSelectedInFinder()
                        }
                    }

                    if item.metadata.rawWorkflowJSON != nil || item.metadata.rawPromptJSON != nil {
                        footerButton("Export Workflow", icon: "square.and.arrow.up") {
                            appState.exportComfyWorkflowJSON()
                        }
                    }

                    footerButton("Strip Metadata…", icon: "sparkles.slash") {
                        appState.saveStrippedImageCopy()
                    }

                    Spacer()

                    CopyActionButton("Copy Summary") {
                        appState.copyFullSummary()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.sidebar)
        }
        .onChange(of: item.id) { _, _ in
            zoomScale = 1.0
        }
    }

    private func specPill(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .scaledFont(size: 10)
                .foregroundStyle(Theme.textMuted)
            Text(text)
                .scaledFont(size: 11, weight: .medium, design: .monospaced)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private func iconButton(_ systemName: String, active: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .scaledFont(size: 11.5, weight: .medium)
                .foregroundStyle(active ? Theme.accentBright : Theme.textSecondary)
                .frame(width: 24, height: 22)
                .background(active ? Theme.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func footerButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .scaledFont(size: 11, weight: .medium)
                Text(title)
                    .scaledFont(size: 11.5, weight: .medium)
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func generatorIcon(_ generator: GeneratorType) -> String {
        switch generator {
        case .comfyUI: return "point.3.connected.trianglepath.dotted"
        case .automatic1111: return "slider.horizontal.3"
        case .novelAI: return "wand.and.stars"
        case .invokeAI: return "bolt.fill"
        case .swarmUI: return "square.grid.3x3.fill"
        case .fooocus: return "camera.aperture"
        case .drawThings: return "paintbrush.pointed.fill"
        case .midjourney: return "sailboat.fill"
        case .generic: return "info.circle"
        case .none: return "questionmark.circle"
        }
    }
}

private struct CheckerboardBackground: View {
    var body: some View {
        Canvas { context, size in
            let tile: CGFloat = 14
            let dark = Color(white: 0.11)
            let light = Color(white: 0.16)
            let cols = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            for r in 0..<rows {
                for c in 0..<cols {
                    let rect = CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile, width: tile, height: tile)
                    context.fill(Path(rect), with: .color((r + c).isMultiple(of: 2) ? dark : light))
                }
            }
        }
    }
}
