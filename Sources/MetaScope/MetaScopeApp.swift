import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Force rich native dark appearance across titlebar, menus, and panels
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Smart keyboard monitor:
        // - Cmd+= / Cmd++ / Cmd+- / Cmd+0 adjust app-wide text size (no Shift required for = / -)
        // - Cmd+V pastes image/file unless actively editing a text field
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers ?? ""

            // Text zoom shortcuts: Cmd+= , Cmd+Shift+= (+) , Cmd+- , Cmd+0 (including numpad)
            if flags == .command || flags == [.command, .shift] || flags == [.command, .numericPad] {
                if chars == "=" || chars == "+" {
                    Task { @MainActor in AppState.shared.increaseFontSize() }
                    return nil
                }
                if chars == "-" || chars == "_" {
                    Task { @MainActor in AppState.shared.decreaseFontSize() }
                    return nil
                }
                if chars == "0" && flags == .command {
                    Task { @MainActor in AppState.shared.resetFontSize() }
                    return nil
                }
            }

            // Paste image/file when not typing in a text field
            if flags == .command, chars.lowercased() == "v" {
                let isEditingText = NSApp.keyWindow?.firstResponder is NSTextView
                if !isEditingText {
                    Task { @MainActor in
                        AppState.shared.pasteFromClipboard()
                    }
                    return nil
                }
            }

            return event
        }

        // Handle file paths passed via CLI arguments (e.g. `open -a MetaScope --args img.png`)
        let cliPaths = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        let cliURLs = cliPaths.compactMap { path -> URL? in
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if !cliURLs.isEmpty {
            Task { @MainActor in
                AppState.shared.openURLs(cliURLs)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    /// Invoked when files or folders are dropped onto the Dock icon or opened via Finder "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        bringToFront(application)
        Task { @MainActor in
            AppState.shared.openURLs(urls)
        }
    }

    /// Legacy fallback for Finder / AppleEvent single-file open.
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        bringToFront(sender)
        let url = URL(fileURLWithPath: filename)
        Task { @MainActor in
            AppState.shared.openURLs([url])
        }
        return true
    }

    /// Legacy fallback for Finder / AppleEvent multi-file open.
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        bringToFront(sender)
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        Task { @MainActor in
            AppState.shared.openURLs(urls)
        }
        sender.reply(toOpenOrPrint: .success)
    }

    private func bringToFront(_ application: NSApplication) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = application.windows.first {
            window.makeKeyAndOrderFront(self)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows {
                window.makeKeyAndOrderFront(self)
            }
        }
        return true
    }
}

@main
struct MetaScopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var appState = AppState.shared

    var body: some Scene {
        Window("MetaScope", id: "main") {
            ContentView(appState: appState)
                .frame(minWidth: 780, minHeight: 540)
                .background(WindowConfigurator())
                .onOpenURL { url in
                    appState.openURLs([url])
                }
        }
        .defaultSize(width: 1140, height: 760)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Images or Folder…") {
                    appState.presentOpenPanel()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button("Paste Image or File") {
                    appState.pasteFromClipboard()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Divider()

                Button("Export ComfyUI Workflow JSON…") {
                    appState.exportComfyWorkflowJSON()
                }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(appState.selectedItem?.metadata.rawWorkflowJSON == nil && appState.selectedItem?.metadata.rawPromptJSON == nil)

                Button("Save Stripped Copy…") {
                    appState.saveStrippedImageCopy()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(appState.selectedItem == nil)
            }

            CommandMenu("View") {
                Button("Increase Text Size") {
                    appState.increaseFontSize()
                }
                .keyboardShortcut("=", modifiers: [.command])

                Button("Decrease Text Size") {
                    appState.decreaseFontSize()
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("Actual Text Size (\(Int((appState.fontScale * 100).rounded()))%)") {
                    appState.resetFontSize()
                }
                .keyboardShortcut("0", modifiers: [.command])
                .disabled(abs(appState.fontScale - 1.0) < 0.001)

                Divider()

                Button(appState.showSidebar ? "Hide Recent Images Sidebar" : "Show Recent Images Sidebar") {
                    withAnimation(.easeOut(duration: 0.18)) {
                        appState.showSidebar.toggle()
                    }
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(appState.items.isEmpty)
            }

            CommandMenu("Metadata") {
                Button("Copy Positive Prompt") {
                    appState.copyPrimaryPositivePrompt()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(appState.selectedItem?.metadata.primaryPositivePrompt == nil)

                Button("Copy Negative Prompt") {
                    appState.copyPrimaryNegativePrompt()
                }
                .keyboardShortcut("c", modifiers: [.command, .control])
                .disabled(appState.selectedItem?.metadata.primaryNegativePrompt == nil)

                Button("Copy Full Summary") {
                    appState.copyFullSummary()
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(appState.selectedItem == nil)

                Divider()

                Button("Previous Image") {
                    appState.selectPrevious()
                }
                .keyboardShortcut(.upArrow, modifiers: [.command])
                .disabled(appState.items.count < 2)

                Button("Next Image") {
                    appState.selectNext()
                }
                .keyboardShortcut(.downArrow, modifiers: [.command])
                .disabled(appState.items.count < 2)

                Divider()

                Toggle("Resolve Civitai Model Names", isOn: $appState.resolveCivitaiNames)

                Divider()

                Button("Reveal in Finder") {
                    appState.revealSelectedInFinder()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(appState.selectedItem?.metadata.fileInfo.fileURL == nil)
            }
        }
    }
}

/// Applies seamless dark titlebar styling to the underlying NSWindow.
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.appearance = NSAppearance(named: .darkAqua)
                window.backgroundColor = NSColor(red: 0.047, green: 0.055, blue: 0.078, alpha: 1.0)
                window.titlebarAppearsTransparent = false
                window.isMovableByWindowBackground = false
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
