import AppKit
import MetaScopeCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var appState: AppState
    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            if let selected = appState.selectedItem {
                HStack(spacing: 0) {
                    if appState.showSidebar && !appState.items.isEmpty {
                        historySidebar
                        Divider().overlay(Theme.border)
                    }

                    HSplitView {
                        ImagePreviewPane(item: selected, appState: appState)
                            .frame(minWidth: 320, idealWidth: 460)

                        MetadataInspectorView(metadata: selected.metadata, appState: appState)
                            .frame(minWidth: 380, idealWidth: 560)
                    }
                }
            } else {
                EmptyDropView(appState: appState, isDropTargeted: isDropTargeted)
            }

            // Global Drop Overlay when dragging over an already loaded image
            if isDropTargeted && appState.selectedItem != nil {
                ZStack {
                    Color.black.opacity(0.65).ignoresSafeArea()
                    VStack(spacing: 14) {
                        Image(systemName: "arrow.down.doc.fill")
                            .scaledFont(size: 38)
                            .foregroundStyle(Theme.accentBright)
                        Text("Drop Images or Folder to Inspect")
                            .scaledFont(size: 18, weight: .semibold)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .padding(.horizontal, 40)
                    .padding(.vertical, 30)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    )
                }
                .transition(.opacity)
            }

            // Floating Toast Feedback
            if let message = appState.toastMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: appState.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(appState.toastIsError ? Theme.rose : Theme.emerald)
                        Text(message)
                            .scaledFont(size: 12.5, weight: .medium)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .background(Theme.surfaceElevated.opacity(0.88), in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                (appState.toastIsError ? Theme.rose : Theme.emerald).opacity(0.4),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
                    .padding(.bottom, 20)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .environment(\.fontScale, appState.fontScale)
        .preferredColorScheme(.dark)
        .dropDestination(for: DroppedPayload.self) { payloads, _ in
            handleDroppedPayloads(payloads)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if !appState.items.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            appState.showSidebar.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .help("Toggle Recent Images Sidebar (\(appState.items.count))")
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.presentOpenPanel()
                } label: {
                    Label("Open", systemImage: "folder.badge.plus")
                }
                .help("Open Images or Folder (⌘O)")

                Button {
                    appState.pasteFromClipboard()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .help("Paste Image or File from Clipboard (⌘V)")

                if let item = appState.selectedItem {
                    if item.metadata.primaryPositivePrompt != nil {
                        Button {
                            appState.copyPrimaryPositivePrompt()
                        } label: {
                            Label("Copy Prompt", systemImage: "text.quote")
                        }
                        .help("Copy Positive Prompt (⇧⌘C)")
                    }

                    if item.metadata.rawWorkflowJSON != nil || item.metadata.rawPromptJSON != nil {
                        Button {
                            appState.exportComfyWorkflowJSON()
                        } label: {
                            Label("Export Workflow", systemImage: "square.and.arrow.up")
                        }
                        .help("Export ComfyUI Workflow JSON (⌘E)")
                    }
                }
            }
        }
    }

    // MARK: - History Sidebar

    private var historySidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("RECENT (\(appState.items.count))")
                    .scaledFont(size: 10, weight: .semibold)
                    .tracking(0.9)
                    .foregroundStyle(Theme.textMuted)
                Spacer()
                Button("Clear") {
                    appState.clearHistory()
                }
                .buttonStyle(.plain)
                .scaledFont(size: 11, weight: .medium)
                .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(Theme.border)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(appState.items) { item in
                        let isSelected = item.id == appState.selectedItem?.id
                        HStack(spacing: 9) {
                            Group {
                                if let thumb = item.thumbnail {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else {
                                    Theme.surfaceElevated
                                        .overlay(Image(systemName: "photo").foregroundStyle(Theme.textMuted))
                                }
                            }
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Theme.border, lineWidth: 1)
                            )

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.metadata.fileInfo.fileName)
                                    .scaledFont(size: 11.5, weight: isSelected ? .semibold : .medium)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(Theme.color(for: item.metadata.generator))
                                        .frame(width: 6, height: 6)
                                    Text(item.metadata.generator.rawValue)
                                        .scaledFont(size: 10, weight: .medium)
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 2)

                            Button {
                                appState.removeItem(item.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .scaledFont(size: 9, weight: .bold)
                                    .foregroundStyle(Theme.textMuted)
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.plain)
                            .opacity(isSelected ? 0.9 : 0.4)
                        }
                        .padding(7)
                        .background(
                            isSelected ? Theme.accent.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(isSelected ? Theme.borderAccent : .clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            appState.selectedID = item.id
                        }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: max(215, 215 * min(appState.fontScale, 1.35)))
        .background(Theme.sidebar)
    }

    // MARK: - Drag & Drop Handler (Modern Transferable DropDestination)

    private func handleDroppedPayloads(_ payloads: [DroppedPayload]) -> Bool {
        guard !payloads.isEmpty else { return false }
        var urls: [URL] = []
        var rawImages: [(Data, String)] = []

        for payload in payloads {
            switch payload {
            case .fileURL(let url):
                urls.append(url)
            case .imageData(let data, let ext):
                rawImages.append((data, "Dropped Image.\(ext)"))
            }
        }

        if !urls.isEmpty {
            appState.openURLs(urls)
        }
        for (data, name) in rawImages {
            appState.openImageData(data, fileName: name)
        }
        return !urls.isEmpty || !rawImages.isEmpty
    }
}

private enum DroppedPayload: Transferable {
    case fileURL(URL)
    case imageData(Data, String)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in
            .fileURL(AppState.resolveFileURL(url))
        })
        DataRepresentation(importedContentType: .png) { .imageData($0, "png") }
        DataRepresentation(importedContentType: .jpeg) { .imageData($0, "jpg") }
        DataRepresentation(importedContentType: .webP) { .imageData($0, "webp") }
        DataRepresentation(importedContentType: .tiff) { .imageData($0, "tiff") }
        DataRepresentation(importedContentType: .image) { .imageData($0, "png") }
    }
}
