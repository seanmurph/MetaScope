import AppKit
import Foundation
import MetaScopeCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct InspectedImage: Identifiable {
    let id: UUID
    let metadata: ExtractedMetadata
    let imageData: Data
    let nsImage: NSImage?
    let thumbnail: NSImage?
    let loadedAt: Date

    init(
        id: UUID = UUID(),
        metadata: ExtractedMetadata,
        imageData: Data,
        nsImage: NSImage?,
        thumbnail: NSImage?,
        loadedAt: Date = Date()
    ) {
        self.id = id
        self.metadata = metadata
        self.imageData = imageData
        self.nsImage = nsImage
        self.thumbnail = thumbnail
        self.loadedAt = loadedAt
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case nodes = "Nodes"
    case raw = "Raw"

    var id: String { rawValue }
}

@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    private static let fontScaleKey = "MetaScope.fontScale"
    private static let resolveCivitaiKey = "MetaScope.resolveCivitaiNames"
    static let minFontScale: CGFloat = 0.75
    static let maxFontScale: CGFloat = 1.80
    static let fontScaleStep: CGFloat = 0.10

    var items: [InspectedImage] = []
    var selectedID: UUID?
    var activeTab: InspectorTab = .overview
    var showSidebar: Bool = false
    var isLoading: Bool = false
    var toastMessage: String?
    var toastIsError: Bool = false
    var fontScale: CGFloat
    var resolveCivitaiNames: Bool {
        didSet {
            UserDefaults.standard.set(resolveCivitaiNames, forKey: Self.resolveCivitaiKey)
            if resolveCivitaiNames, let selected = selectedItem {
                triggerCivitaiResolutionIfNeeded(for: selected)
            }
        }
    }
    var resolvingImageIDs: Set<UUID> = []

    private var toastTask: Task<Void, Never>?
    private var recentOpenTimestamps: [String: Date] = [:]

    static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "tif", "tiff", "heic", "heif", "avif", "gif", "bmp"
    ]

    init() {
        let saved = UserDefaults.standard.double(forKey: Self.fontScaleKey)
        if saved >= Double(Self.minFontScale) && saved <= Double(Self.maxFontScale) {
            self.fontScale = CGFloat(saved)
        } else {
            self.fontScale = 1.0
        }
        if UserDefaults.standard.object(forKey: Self.resolveCivitaiKey) == nil {
            self.resolveCivitaiNames = true
        } else {
            self.resolveCivitaiNames = UserDefaults.standard.bool(forKey: Self.resolveCivitaiKey)
        }
    }

    var selectedItem: InspectedImage? {
        if let selectedID, let found = items.first(where: { $0.id == selectedID }) {
            return found
        }
        return items.first
    }

    // MARK: - Font Scaling (Cmd = / Cmd + / Cmd - / Cmd 0)

    func increaseFontSize() {
        let next = min(Self.maxFontScale, ((fontScale + Self.fontScaleStep) * 100).rounded() / 100)
        setFontScale(next)
    }

    func decreaseFontSize() {
        let next = max(Self.minFontScale, ((fontScale - Self.fontScaleStep) * 100).rounded() / 100)
        setFontScale(next)
    }

    func resetFontSize() {
        setFontScale(1.0)
    }

    private func setFontScale(_ scale: CGFloat) {
        fontScale = scale
        UserDefaults.standard.set(Double(scale), forKey: Self.fontScaleKey)
        let pct = Int((scale * 100).rounded())
        showToast("Text Size: \(pct)%")
    }

    // MARK: - Loading Files & Folders

    func openURLs(_ urls: [URL]) {
        let normalized = urls.map(Self.resolveFileURL)
        let expanded = expandImageURLs(from: normalized)

        // Deduplicate rapid double-delivery (e.g., both AppDelegate.open and SwiftUI .onOpenURL firing)
        let now = Date()
        let freshURLs = expanded.filter { url in
            let key = url.path
            if let last = recentOpenTimestamps[key], now.timeIntervalSince(last) < 0.35 {
                return false
            }
            recentOpenTimestamps[key] = now
            return true
        }

        guard !expanded.isEmpty else {
            showToast("No supported image files found", isError: true)
            return
        }
        guard !freshURLs.isEmpty else { return }

        isLoading = true
        Task {
            var loaded: [InspectedImage] = []
            var failureCount = 0

            for url in freshURLs {
                if let existing = items.first(where: { $0.metadata.fileInfo.fileURL?.path == url.path }) {
                    if let updated = await loadImage(from: url, preservingID: existing.id) {
                        if let idx = items.firstIndex(where: { $0.id == existing.id }) {
                            items[idx] = updated
                        }
                        selectedID = updated.id
                        triggerCivitaiResolutionIfNeeded(for: updated)
                    }
                    continue
                }
                if let inspected = await loadImage(from: url) {
                    loaded.append(inspected)
                } else {
                    failureCount += 1
                }
            }

            if !loaded.isEmpty {
                items.insert(contentsOf: loaded.reversed(), at: 0)
                selectedID = loaded.last?.id
                if items.count > 1 {
                    showSidebar = true
                }
                if loaded.count > 1 {
                    showToast("Loaded \(loaded.count) images")
                }
                for item in loaded {
                    triggerCivitaiResolutionIfNeeded(for: item)
                }
            } else if failureCount > 0 {
                showToast("Could not read image metadata", isError: true)
            }

            isLoading = false
        }
    }

    func openImageData(_ data: Data, fileName: String = "Dropped Image.png") {
        guard !data.isEmpty else { return }
        isLoading = true
        Task {
            let inspected: InspectedImage = await Task.detached(priority: .userInitiated) {
                let metadata = MetadataExtractor.extract(data: data, fileName: fileName)
                let image = NSImage(data: data)
                let thumb = image.flatMap { Self.makeThumbnail($0, maxDimension: 160) }
                return InspectedImage(metadata: metadata, imageData: data, nsImage: image, thumbnail: thumb)
            }.value

            items.insert(inspected, at: 0)
            selectedID = inspected.id
            if items.count > 1 { showSidebar = true }
            isLoading = false
            triggerCivitaiResolutionIfNeeded(for: inspected)
        }
    }

    // MARK: - Civitai Online Model Name Resolution

    func triggerCivitaiResolutionIfNeeded(for item: InspectedImage) {
        guard resolveCivitaiNames else { return }
        let needsResolution = item.metadata.models.contains { $0.canResolveOnline && $0.resolvedName == nil }
        guard needsResolution else { return }
        let metadataID = item.metadata.id
        let itemID = item.id
        guard !resolvingImageIDs.contains(metadataID) else { return }

        resolvingImageIDs.insert(metadataID)
        let originalModels = item.metadata.models

        Task {
            let resolvedModels = await CivitaiModelResolver.shared.resolveModels(originalModels)
            resolvingImageIDs.remove(metadataID)

            guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
            let current = items[idx]
            let updatedMetadata = current.metadata.withResolvedModels(resolvedModels)
            items[idx] = InspectedImage(
                id: current.id,
                metadata: updatedMetadata,
                imageData: current.imageData,
                nsImage: current.nsImage,
                thumbnail: current.thumbnail,
                loadedAt: current.loadedAt
            )
        }
    }

    /// Converts macOS Finder file-reference URLs (`file:///.file/id=...`) into real file path URLs.
    nonisolated static func resolveFileURL(_ url: URL) -> URL {
        if url.isFileURL {
            if let filePathURL = (url as NSURL).filePathURL {
                return filePathURL.standardizedFileURL
            }
            return url.standardizedFileURL
        }
        return url
    }

    private func loadImage(from url: URL, preservingID: UUID = UUID()) async -> InspectedImage? {
        await Task.detached(priority: .userInitiated) {
            let resolvedURL = Self.resolveFileURL(url)
            let accessed = resolvedURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { resolvedURL.stopAccessingSecurityScopedResource() }
            }
            guard let data = try? Data(contentsOf: resolvedURL, options: .mappedIfSafe) else {
                return nil
            }
            let resourceValues = try? resolvedURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let container = BinaryMetadataReader.read(
                data: data,
                fileName: resolvedURL.lastPathComponent,
                fileURL: resolvedURL,
                createdAt: resourceValues?.creationDate,
                modifiedAt: resourceValues?.contentModificationDate
            )
            let metadata = MetadataExtractor.analyze(container)
            let image = NSImage(data: data)
            let thumb = image.flatMap { Self.makeThumbnail($0, maxDimension: 160) }
            return InspectedImage(
                id: preservingID,
                metadata: metadata,
                imageData: data,
                nsImage: image,
                thumbnail: thumb
            )
        }.value
    }

    private func expandImageURLs(from urls: [URL]) -> [URL] {
        var result: [URL] = []
        let fm = FileManager.default

        for rawURL in urls {
            let url = Self.resolveFileURL(rawURL)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let contents = try? fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey, .contentTypeKey],
                    options: [.skipsHiddenFiles]
                ) {
                    let images = contents
                        .filter(Self.isSupportedImageURL)
                        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    result.append(contentsOf: images)
                }
            } else if Self.isSupportedImageURL(url) {
                result.append(url)
            }
        }
        return result
    }

    private static func isSupportedImageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if supportedExtensions.contains(ext) {
            return true
        }
        if !ext.isEmpty, let type = UTType(filenameExtension: ext), type.conforms(to: .image) {
            return true
        }
        if let contentType = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
           contentType.conforms(to: .image) {
            return true
        }
        return false
    }

    // MARK: - Open File Panel (Cmd+O)

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Images to Inspect"
        panel.message = "Select one or more AI-generated images or a folder."
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.png, .jpeg, .webP, .tiff, .heic, .gif, .image]

        if panel.runModal() == .OK {
            openURLs(panel.urls)
        }
    }

    // MARK: - Paste from Clipboard (Cmd+V)

    func pasteFromClipboard() {
        let pb = NSPasteboard.general

        // 1. Copied file URLs (e.g., Cmd+C on image files in Finder!)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            openURLs(urls)
            return
        }

        // 2. Raw PNG / JPEG / WebP / TIFF data directly on clipboard
        let rawTypes: [(NSPasteboard.PasteboardType, String)] = [
            (.png, "Pasted Image.png"),
            (NSPasteboard.PasteboardType("public.jpeg"), "Pasted Image.jpg"),
            (NSPasteboard.PasteboardType("org.webmproject.webp"), "Pasted Image.webp"),
            (.tiff, "Pasted Image.tiff")
        ]

        for (type, name) in rawTypes {
            if let data = pb.data(forType: type), !data.isEmpty {
                openImageData(data, fileName: name)
                showToast("Pasted image from clipboard")
                return
            }
        }

        showToast("Clipboard does not contain an image or file", isError: true)
    }

    // MARK: - Clipboard Copy Helpers

    func copy(_ text: String, label: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast("Copied \(label)")
    }

    func copyPrimaryPositivePrompt() {
        guard let prompt = selectedItem?.metadata.primaryPositivePrompt else {
            showToast("No positive prompt found", isError: true)
            return
        }
        copy(prompt, label: "Positive Prompt")
    }

    func copyPrimaryNegativePrompt() {
        guard let prompt = selectedItem?.metadata.primaryNegativePrompt else {
            showToast("No negative prompt found", isError: true)
            return
        }
        copy(prompt, label: "Negative Prompt")
    }

    func copyFullSummary() {
        guard let meta = selectedItem?.metadata else { return }
        copy(meta.fullSummaryCopyText, label: "Full Summary")
    }

    // MARK: - Export Workflow & Strip Metadata

    func exportComfyWorkflowJSON() {
        guard let item = selectedItem,
              let jsonText = item.metadata.rawWorkflowJSON ?? item.metadata.rawPromptJSON else {
            showToast("No ComfyUI workflow JSON available", isError: true)
            return
        }

        let baseName = URL(fileURLWithPath: item.metadata.fileInfo.fileName).deletingPathExtension().lastPathComponent
        let suffix = item.metadata.rawWorkflowJSON != nil ? "_workflow.json" : "_prompt.json"

        let panel = NSSavePanel()
        panel.title = "Export ComfyUI Workflow JSON"
        panel.nameFieldStringValue = "\(baseName)\(suffix)"
        panel.allowedContentTypes = [.json]

        if panel.runModal() == .OK, let destination = panel.url {
            do {
                try jsonText.write(to: destination, atomically: true, encoding: .utf8)
                showToast("Exported \(destination.lastPathComponent)")
            } catch {
                showToast("Export failed: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func saveStrippedImageCopy() {
        guard let item = selectedItem else { return }
        let baseName = URL(fileURLWithPath: item.metadata.fileInfo.fileName).deletingPathExtension().lastPathComponent

        let panel = NSSavePanel()
        panel.title = "Save Clean Copy (Metadata Stripped)"
        panel.message = "Saves a clean copy of the image with all AI prompts, workflows, EXIF, and stealth metadata removed."
        panel.nameFieldStringValue = "\(baseName)_clean.png"
        panel.allowedContentTypes = [.png, .jpeg]

        if panel.runModal() == .OK, let destination = panel.url {
            let ext = destination.pathExtension.lowercased()
            let outputType: UTType = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
            do {
                try MetadataStripper.stripMetadata(from: item.imageData, to: destination, outputType: outputType)
                showToast("Saved clean copy without metadata")
            } catch {
                showToast("Could not strip metadata: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func revealSelectedInFinder() {
        guard let url = selectedItem?.metadata.fileInfo.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Selection & History Management

    func selectNext() {
        guard items.count > 1, let current = selectedItem,
              let idx = items.firstIndex(where: { $0.id == current.id }) else { return }
        let next = (idx + 1) % items.count
        selectedID = items[next].id
    }

    func selectPrevious() {
        guard items.count > 1, let current = selectedItem,
              let idx = items.firstIndex(where: { $0.id == current.id }) else { return }
        let prev = (idx - 1 + items.count) % items.count
        selectedID = items[prev].id
    }

    func removeItem(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: idx)
        if selectedID == id {
            if items.isEmpty {
                selectedID = nil
            } else {
                selectedID = items[min(idx, items.count - 1)].id
            }
        }
        if items.count <= 1 {
            showSidebar = false
        }
    }

    func clearHistory() {
        items.removeAll()
        selectedID = nil
        showSidebar = false
    }

    // MARK: - Toast

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            toastMessage = message
            toastIsError = isError
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }

    // MARK: - Thumbnail Helper

    nonisolated private static func makeThumbnail(_ image: NSImage, maxDimension: CGFloat) -> NSImage {
        let size = image.size
        guard size.width > 0 && size.height > 0 else { return image }
        let scale = min(maxDimension / size.width, maxDimension / size.height, 1.0)
        let target = NSSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let thumb = NSImage(size: target)
        thumb.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: target), from: NSRect(origin: .zero, size: size), operation: .copy, fraction: 1.0)
        thumb.unlockFocus()
        return thumb
    }
}
