import AppKit
import os
import SwiftUI

struct WindowPayload: Codable, Hashable {
    var url: URL?
    var instanceID: UUID? = nil
    /// Set by File > New; the window starts an untitled document in edit mode.
    var isNewDocument: Bool? = nil
}

final class AppRouter {
    static let shared = AppRouter()

    private struct ReaderWindow {
        let id: UUID
        weak var document: MarkdownDocumentState?
        weak var reference: WindowReference?
    }

    private var initialQueue: [URL] = []
    private var readerWindows: [ReaderWindow] = []
    private var openingURLs: Set<URL> = []
    private var openNewWindow: ((URL) -> Void)?

    private init() {
        // Parse CLI file arguments if launched via terminal: Zhiyue path/to/file.md
        let args = Array(CommandLine.arguments.dropFirst())
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--preview-lang" || arg == "--preview-appearance" {
                index += 2
                continue
            }
            index += 1
            guard !arg.hasPrefix("-") else { continue }
            let url = URL(fileURLWithPath: arg).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.path), !initialQueue.contains(url) {
                initialQueue.append(url)
            }
        }
    }

    func enqueueExternalURLs(_ urls: [URL]) {
        for requestedURL in urls {
            let url = requestedURL.standardizedFileURL
            if let existingWindow = readerWindows.first(where: { $0.document?.fileURL == url }) {
                openLog.notice("route \(url.path, privacy: .public): already open")
                existingWindow.reference?.bringToFront()
            } else if openingURLs.contains(url) {
                openLog.notice("route \(url.path, privacy: .public): window already opening")
                continue
            } else if let emptyWindow = readerWindows.first(where: { $0.document?.hasDocument == false }) {
                openLog.notice("route \(url.path, privacy: .public): load into welcome window")
                emptyWindow.document?.load(url: url)
                emptyWindow.reference?.bringToFront()
            } else if let openNewWindow {
                openLog.notice("route \(url.path, privacy: .public): open new window")
                openingURLs.insert(url)
                openNewWindow(url)
            } else if !initialQueue.contains(url) {
                openLog.notice("route \(url.path, privacy: .public): queued until a window appears")
                initialQueue.append(url)
            }
        }
    }

    func registerWindow(
        _ id: UUID,
        document: MarkdownDocumentState,
        reference: WindowReference,
        initialURL: URL?,
        openNewWindow: @escaping (URL) -> Void
    ) {
        unregisterWindow(id)
        openLog.notice("window \(id.uuidString, privacy: .public) appeared, initialURL=\(initialURL?.path ?? "nil", privacy: .public), queued=\(self.initialQueue.count)")
        readerWindows.append(ReaderWindow(id: id, document: document, reference: reference))
        if let initialURL {
            let url = initialURL.standardizedFileURL
            openingURLs.remove(url)
            document.load(url: url)
        }
        self.openNewWindow = openNewWindow
        let queuedURLs = initialQueue
        initialQueue.removeAll()
        enqueueExternalURLs(queuedURLs)
    }

    /// A Finder "open" event that SwiftUI delivered to the window `id`. SwiftUI picked that
    /// window, so it is the one on screen: fill it if it still shows the welcome screen.
    func openURL(_ requestedURL: URL, deliveredTo id: UUID) {
        guard requestedURL.isFileURL else { return }
        let url = requestedURL.standardizedFileURL
        openLog.notice("onOpenURL in window \(id.uuidString, privacy: .public): \(url.path, privacy: .public)")
        if let window = readerWindows.first(where: { $0.id == id }),
           let document = window.document,
           !document.hasDocument,
           !readerWindows.contains(where: { $0.document?.fileURL == url }) {
            openingURLs.remove(url)
            document.load(url: url)
            window.reference?.bringToFront()
        } else {
            enqueueExternalURLs([url])
        }
    }

    func unregisterWindow(_ id: UUID) {
        readerWindows.removeAll { $0.id == id }
    }

    func isRegistered(_ id: UUID) -> Bool {
        readerWindows.contains { $0.id == id }
    }

    var hasUnsavedDocuments: Bool {
        readerWindows.contains { $0.document?.isDirty == true }
    }

    func shouldCloseWelcomeWindow(_ id: UUID) -> Bool {
        readerWindows.contains { $0.id == id && $0.document?.hasDocument == false }
            && readerWindows.contains { $0.id != id && $0.document?.hasDocument == true }
    }
}

let openLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.zhiyue.app", category: "open")

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--preview-about") {
            let langArg = Self.argumentValue(after: "--preview-lang", in: args)
            let langOverride = langArg.flatMap { AppLanguage(rawValue: $0) }
            let appearanceArg = Self.argumentValue(after: "--preview-appearance", in: args)
            let appearanceOverride: ColorScheme?
            switch appearanceArg {
            case "dark": appearanceOverride = .dark
            case "light": appearanceOverride = .light
            default: appearanceOverride = nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                AboutPanel.show(languageOverride: langOverride, appearanceOverride: appearanceOverride)
            }
        } else {
            Task { @MainActor in
                AppUpdater.shared.scheduleLaunchCheck()
            }
        }
    }

    private static func argumentValue(after flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppRouter.shared.hasUnsavedDocuments else { return .terminateNow }
        let l10n = ReaderPreferences.shared.l10n
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.quitWithUnsavedPrompt
        alert.informativeText = l10n.saveChangesDetail
        alert.addButton(withTitle: l10n.cancelButton)
        alert.addButton(withTitle: l10n.quitButton)
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    /// SwiftUI hands Finder "open" events to the window's onOpenURL first and passes only
    /// what is left here, often nothing; files that do arrive here are routed the same way.
    func application(_ application: NSApplication, open urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }
        openLog.notice("application(_:open:): \(fileURLs.map(\.path), privacy: .public)")
        AppRouter.shared.enqueueExternalURLs(fileURLs)
    }
}

@main
struct ZhiyueApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(id: "reader", for: WindowPayload.self) { $payload in
            ReaderWindowView(payload: $payload)
                // Existing windows take Finder "open" events (see onOpenURL in ReaderWindowView),
                // so SwiftUI does not spawn an extra empty window for each one.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        } defaultValue: {
            WindowPayload(url: nil)
        }
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 960, height: 720)
        .commands {
            ZhiyueCommands()
        }
    }
}

/// 把菜单命令独立出来，避免 @FocusedValue 和偏好设置变化时重建整个 App 的 Scene，
/// 防止打开“编辑”等系统菜单时触发菜单反复重建、宽度闪烁。
private struct ZhiyueCommands: Commands {
    @FocusedValue(\.windowActions) private var windowActions
    @ObservedObject private var preferences = ReaderPreferences.shared
    @ObservedObject private var updater = AppUpdater.shared
    private var l10n: L10n { preferences.l10n }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(l10n.aboutMenu) {
                AboutPanel.show()
            }
            Button(updater.isBusy ? l10n.checkingOrUpdatingMenu : l10n.checkForUpdatesMenu) {
                Task { await updater.checkManually() }
            }
            .disabled(updater.isBusy)
        }

        CommandGroup(replacing: .newItem) {
            NewDocumentButton(title: l10n.newMenu, windowActions: windowActions)

            Button(l10n.openMenu) {
                windowActions?.openFile()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button(l10n.openShowcaseMenu) {
                windowActions?.openSample()
            }

            Divider()

            Button(l10n.saveMenu) {
                windowActions?.save()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!(windowActions?.isEditable ?? false))

            Button(l10n.saveAsMenu) {
                windowActions?.saveAs()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!(windowActions?.isEditable ?? false))

            Divider()

            Button(l10n.reloadFile) {
                windowActions?.reload()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!(windowActions?.hasDocument ?? false))

            Button(l10n.revealInFinder) {
                windowActions?.revealInFinder()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!(windowActions?.hasFileURL ?? false))

            Divider()

            Button(l10n.exportPDF) {
                windowActions?.exportPDF()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!(windowActions?.hasDocument ?? false))

            Button(l10n.exportHTML) {
                windowActions?.exportHTML()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!(windowActions?.hasDocument ?? false))
        }

        CommandGroup(after: .textEditing) {
            Divider()

            Button(l10n.findMenu) {
                windowActions?.showFind()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!(windowActions?.hasDocument ?? false))

            Button(l10n.findNext) {
                windowActions?.findNext()
            }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(!(windowActions?.hasDocument ?? false))

            Button(l10n.findPrevious) {
                windowActions?.findPrev()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(!(windowActions?.hasDocument ?? false))
        }

        CommandMenu(l10n.viewMenu) {
            Button {
                windowActions?.toggleEditing()
            } label: {
                if windowActions?.isEditing == true {
                    Label(l10n.editModeMenu, systemImage: "checkmark")
                } else {
                    Text(l10n.editModeMenu)
                }
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(!(windowActions?.isEditable ?? false))

            Button(l10n.toggleOutline) {
                windowActions?.toggleSidebar()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(!(windowActions?.hasDocument ?? false))

            Button(preferences.showFrontMatter ? l10n.hideFrontMatter : l10n.showFrontMatter) {
                preferences.showFrontMatter.toggle()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Divider()

            Menu(l10n.themeMenu) {
                ForEach(ReaderTheme.allCases) { theme in
                    Button {
                        preferences.theme = theme
                    } label: {
                        if preferences.theme == theme {
                            Label(l10n.themeName(theme), systemImage: "checkmark")
                        } else {
                            Text(l10n.themeName(theme))
                        }
                    }
                }
            }

            Menu(l10n.pageWidthMenu) {
                ForEach(PageWidth.allCases) { width in
                    Button {
                        preferences.pageWidth = width
                    } label: {
                        if preferences.pageWidth == width {
                            Label(l10n.pageWidthName(width), systemImage: "checkmark")
                        } else {
                            Text(l10n.pageWidthName(width))
                        }
                    }
                }
            }

            Menu(l10n.languageMenu) {
                ForEach(AppLanguage.allCases) { lang in
                    Button {
                        preferences.language = lang
                    } label: {
                        if preferences.language == lang {
                            Label(lang.nativeName, systemImage: "checkmark")
                        } else {
                            Text(lang.nativeName)
                        }
                    }
                }
            }

            Divider()

            Button(l10n.zoomIn) {
                preferences.zoomIn()
            }
            .keyboardShortcut("+", modifiers: .command)

            Button(l10n.zoomOut) {
                preferences.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)

            Button(l10n.actualSize) {
                preferences.resetZoom()
            }
            .keyboardShortcut("0", modifiers: .command)
        }
    }
}

/// File > New (⌘N). A window still on the welcome screen becomes the new document;
/// otherwise, or with no window at all, a new window opens.
private struct NewDocumentButton: View {
    let title: String
    let windowActions: WindowActions?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) {
            if let windowActions, !windowActions.hasDocument {
                windowActions.newDocument()
            } else {
                openWindow(id: "reader", value: WindowPayload(url: nil, instanceID: UUID(), isNewDocument: true))
            }
        }
        .keyboardShortcut("n", modifiers: .command)
    }
}
