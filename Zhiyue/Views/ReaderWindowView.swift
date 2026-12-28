import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WindowActions: Equatable {
    let windowID: UUID
    let newDocument: () -> Void
    let save: () -> Void
    let saveAs: () -> Void
    let toggleEditing: () -> Void
    let openFile: () -> Void
    let openSample: () -> Void
    let reload: () -> Void
    let revealInFinder: () -> Void
    let toggleSidebar: () -> Void
    let showFind: () -> Void
    let findNext: () -> Void
    let findPrev: () -> Void
    let exportPDF: () -> Void
    let exportHTML: () -> Void
    let hasDocument: Bool
    let hasFileURL: Bool
    let isEditable: Bool
    let isEditing: Bool

    static func == (lhs: WindowActions, rhs: WindowActions) -> Bool {
        lhs.windowID == rhs.windowID
            && lhs.hasDocument == rhs.hasDocument
            && lhs.hasFileURL == rhs.hasFileURL
            && lhs.isEditable == rhs.isEditable
            && lhs.isEditing == rhs.isEditing
    }
}

/// Weak handle to the NSWindow hosting a reader view.
final class WindowReference {
    weak var window: NSWindow? {
        didSet {
            // 新窗口先保持透明，直到确定它要显示文档还是欢迎页（见 ReaderWindowView.revealOrClose）。
            if let window, window !== oldValue, !isRevealed {
                window.alphaValue = 0
            }
        }
    }
    /// Retained here because NSWindow holds its delegate weakly.
    let closeGuard = WindowCloseGuard()
    private(set) var isRevealed = false

    func reveal() {
        guard !isRevealed else { return }
        isRevealed = true
        window?.alphaValue = 1
    }

    func bringToFront() {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
    }
}

private struct WindowChromeSync: NSViewRepresentable {
    let backgroundColor: NSColor
    let isDocumentEdited: Bool
    let windowRef: WindowReference

    func makeNSView(context: Context) -> NSView {
        let view = AttachObservingView()
        // 挂上窗口的当下同步拿到 NSWindow，赶在窗口第一次上屏前把它设为透明。
        view.onAttach = { [windowRef] window in
            if windowRef.window !== window {
                windowRef.window = window
            }
        }
        DispatchQueue.main.async {
            apply(to: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            apply(to: nsView.window)
        }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        windowRef.window = window
        windowRef.closeGuard.install(on: window)
        if !window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = true
        }
        if window.backgroundColor != backgroundColor {
            window.backgroundColor = backgroundColor
        }
        if window.isDocumentEdited != isDocumentEdited {
            window.isDocumentEdited = isDocumentEdited
        }
    }
}

private final class AttachObservingView: NSView {
    var onAttach: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { onAttach?(window) }
    }
}

private struct WindowActionsKey: FocusedValueKey {
    typealias Value = WindowActions
}

extension FocusedValues {
    var windowActions: WindowActions? {
        get { self[WindowActionsKey.self] }
        set { self[WindowActionsKey.self] = newValue }
    }
}

struct ReaderWindowView: View {
    /// The window's restorable value: which file it opened with, or a request for a new document.
    @Binding var payload: WindowPayload
    @Environment(\.openWindow) private var openWindow

    @StateObject private var document = MarkdownDocumentState()
    @StateObject private var webController = WebViewController()
    @State private var showSidebar = false
    @State private var isFindVisible = false
    @State private var findQuery = ""
    @State private var isDropTargeted = false
    @State private var isEditing = false
    @State private var windowID = UUID()
    @State private var windowRef = WindowReference()

    @ObservedObject private var preferences = ReaderPreferences.shared
    @ObservedObject private var updater = AppUpdater.shared
    private let router = AppRouter.shared

    private var l10n: L10n { preferences.l10n }

    private var showsEditor: Bool { isEditing && document.isEditable }

    private var displayTitle: String {
        document.isUntitled ? l10n.untitled : document.title
    }

    var body: some View {
        VStack(spacing: 0) {
            updateBanner

            ZStack(alignment: .topTrailing) {
                HStack(spacing: 0) {
                if showSidebar && document.hasDocument {
                    TOCSidebarView(
                        headings: document.headings,
                        activeHeadingID: document.activeHeadingID,
                        wordCount: document.wordCount,
                        readingMinutes: document.readingMinutes,
                        l10n: l10n
                    ) { item in
                        webController.scrollToHeading(item.id)
                    }
                    Divider()
                }

                Group {
                    if document.hasDocument {
                        MarkdownWebView(
                            document: document,
                            preferences: preferences,
                            controller: webController,
                            onFileDrop: { url in
                                openInThisWindow(url)
                            },
                            onDragHoverChanged: { hovering in
                                isDropTargeted = hovering
                            }
                        )
                    } else {
                        WelcomeView(
                            l10n: l10n,
                            onNewFile: startNewDocument,
                            onOpenFile: openFilePanel,
                            onOpenSample: openSample
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // The editor sits right of the preview; the preview keeps its place (and its
                // loaded page) when edit mode turns on or off.
                if showsEditor {
                    Divider()
                    MarkdownEditorView(
                        text: document.content,
                        fontSize: CGFloat(max(preferences.fontSize - 2, 11)),
                        backgroundColor: preferences.theme.editorNSColor,
                        focusOnAppear: true,
                        onEdit: { document.edit($0) }
                    )
                    .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if isFindVisible && document.hasDocument {
                FindBarView(
                    query: $findQuery,
                    currentMatch: webController.findCurrent,
                    totalMatches: webController.findTotal,
                    l10n: l10n,
                    onSearchChanged: { webController.find($0) },
                    onNext: { webController.findNext() },
                    onPrev: { webController.findPrev() },
                    onClose: closeFind
                )
                .padding(.top, 12)
                .padding(.trailing, 18)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08).clipShape(RoundedRectangle(cornerRadius: 12)))
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc")
                                .font(.system(size: 32, weight: .light))
                            Text(l10n.dropPrompt)
                                .font(.system(size: 14, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .padding(14)
                    .allowsHitTesting(false)
            }
        }
        }
        .background(preferences.theme.windowBackground)
        .background(WindowChromeSync(
            backgroundColor: preferences.theme.windowNSColor,
            isDocumentEdited: document.isDirty,
            windowRef: windowRef
        ))
        .preferredColorScheme(preferences.theme.preferredColorScheme)
        .navigationTitle(displayTitle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSidebar.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .disabled(!document.hasDocument)
                .help(l10n.toggleOutlineTip)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if document.isEditable {
                    Button {
                        toggleEditing()
                    } label: {
                        Image(systemName: showsEditor ? "pencil.circle.fill" : "pencil.circle")
                    }
                    .help(l10n.editModeTip)
                }

                if document.hasDocument {
                    Button {
                        openFind()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .help(l10n.findTip)
                }

                Menu {
                    Section(l10n.themeMenu) {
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

                    Divider()

                    Section(l10n.pageWidthMenu) {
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

                    Divider()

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

                    Button {
                        preferences.showFrontMatter.toggle()
                    } label: {
                        if preferences.showFrontMatter {
                            Label(l10n.showFrontMatter, systemImage: "checkmark")
                        } else {
                            Text(l10n.showFrontMatter)
                        }
                    }

                    Divider()

                    Button("\(l10n.zoomIn) (⌘+)") { preferences.zoomIn() }
                    Button("\(l10n.zoomOut) (⌘-)") { preferences.zoomOut() }
                    Button("\(l10n.actualSize) (⌘0)") { preferences.resetZoom() }

                    Divider()

                    Button(updater.isBusy ? l10n.checkingOrUpdatingMenu : l10n.checkForUpdatesMenu) {
                        Task { await updater.checkManually() }
                    }
                    .disabled(updater.isBusy)
                } label: {
                    Image(systemName: "textformat.size")
                }
                .help(l10n.appearanceTip)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onAppear {
            windowRef.closeGuard.shouldClose = { window in confirmClose(window) }
            if payload.isNewDocument == true {
                // Consume the request so a restored window does not start another new document.
                payload.isNewDocument = nil
                startNewDocument()
            }
            router.registerWindow(windowID, document: document, reference: windowRef, initialURL: payload.url) { url in
                // The original payload can outlive the file currently displayed in a reader.
                openWindow(id: "reader", value: WindowPayload(url: url, instanceID: UUID()))
            }
            if document.hasDocument {
                windowRef.reveal()
            } else {
                revealOrClose()
            }
        }
        .onChange(of: document.hasDocument) { hasDocument in
            if hasDocument { windowRef.reveal() }
        }
        .onDisappear {
            router.unregisterWindow(windowID)
        }
        .onOpenURL { url in
            router.openURL(url, deliveredTo: windowID)
        }
        .focusedSceneValue(
            \.windowActions,
            WindowActions(
                windowID: windowID,
                newDocument: startNewDocument,
                save: { save() },
                saveAs: { save(choosingLocation: true) },
                toggleEditing: toggleEditing,
                openFile: openFilePanel,
                openSample: openSample,
                reload: {
                    guard confirmDiscardChanges() else { return }
                    document.reload(preserveScroll: true)
                },
                revealInFinder: {
                    if let url = document.fileURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                },
                toggleSidebar: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSidebar.toggle()
                    }
                },
                showFind: openFind,
                findNext: { webController.findNext() },
                findPrev: { webController.findPrev() },
                exportPDF: {
                    let base = document.fileURL?.deletingPathExtension().lastPathComponent ?? "Zhiyue"
                    webController.exportPDF(suggestedName: base)
                },
                exportHTML: {
                    let base = document.fileURL?.deletingPathExtension().lastPathComponent ?? "Zhiyue"
                    webController.exportHTML(suggestedName: base, title: document.title)
                },
                hasDocument: document.hasDocument,
                hasFileURL: document.fileURL != nil,
                isEditable: document.isEditable,
                isEditing: showsEditor
            )
        )
        .alert(
            l10n.openErrorTitle,
            isPresented: Binding(
                get: { document.errorMessage != nil },
                set: { if !$0 { document.errorMessage = nil } }
            )
        ) {
            Button(l10n.okButton, role: .cancel) {}
        } message: {
            Text(document.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var updateBanner: some View {
        if updater.isInstalling {
            HStack(spacing: 10) {
                if let progress = updater.progressFraction {
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .frame(width: 120)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(updater.statusText(using: l10n) ?? "")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.08))
            Divider()
        } else if let manifest = updater.availableUpdate {
            let latest = AppUpdateCore.normalizedVersion(manifest.version)
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                Text(l10n.updateAvailableBanner(latest))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Button(l10n.updateNowButton) {
                    updater.promptAvailableUpdate()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button(l10n.updateLaterButton) {
                    updater.dismissAvailableBanner()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.08))
            Divider()
        }
    }

    private func openFind() {
        guard document.hasDocument else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            isFindVisible = true
        }
    }

    private func closeFind() {
        withAnimation(.easeInOut(duration: 0.15)) {
            isFindVisible = false
        }
        findQuery = ""
        webController.clearFind()
    }

    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "md") ?? .plainText,
            UTType(filenameExtension: "markdown") ?? .plainText,
            .plainText
        ]
        if panel.runModal() == .OK, let url = panel.url {
            openInThisWindow(url)
        }
    }

    /// Opens `url` here, unless this window has unsaved edits: then it goes to another window.
    private func openInThisWindow(_ url: URL) {
        if document.isDirty {
            router.enqueueExternalURLs([url])
        } else {
            document.load(url: url, preserveScroll: false)
        }
    }

    private func openSample() {
        guard confirmDiscardChanges() else { return }
        isEditing = false
        document.loadSample()
    }

    private func startNewDocument() {
        document.newUntitled(title: l10n.untitled)
        isEditing = true
    }

    private func toggleEditing() {
        guard document.isEditable else { return }
        isEditing = !showsEditor
    }

    /// Saves to the document's file, or asks where when it has none or `choosingLocation`.
    @discardableResult
    private func save(choosingLocation: Bool = false) -> Bool {
        guard document.isEditable else { return false }
        if !choosingLocation, let url = document.fileURL {
            return write(to: url)
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = document.fileURL?.lastPathComponent ?? l10n.untitledFileName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let directory = document.fileURL?.deletingLastPathComponent() {
            panel.directoryURL = directory
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return write(to: url)
    }

    private func write(to url: URL) -> Bool {
        do {
            try document.save(to: url)
            // Restore this window with the saved file next launch.
            payload.url = document.fileURL
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = l10n.saveErrorTitle
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: l10n.okButton)
            alert.runModal()
            return false
        }
    }

    private func confirmDiscardChanges() -> Bool {
        guard document.isDirty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.discardChangesPrompt(displayTitle)
        alert.informativeText = l10n.saveChangesDetail
        alert.addButton(withTitle: l10n.discardButton)
        alert.addButton(withTitle: l10n.cancelButton)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Window close button / ⌘W: ask about unsaved edits in a sheet, then close again.
    private func confirmClose(_ window: NSWindow) -> Bool {
        guard document.isDirty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.saveChangesPrompt(displayTitle)
        alert.informativeText = l10n.saveChangesDetail
        alert.addButton(withTitle: l10n.saveButton)
        alert.addButton(withTitle: l10n.cancelButton)
        alert.addButton(withTitle: l10n.dontSaveButton)
        let doc = document
        alert.beginSheetModal(for: window) { response in
            switch response {
            case .alertFirstButtonReturn:
                // Let the sheet finish closing before a save panel may appear.
                DispatchQueue.main.async {
                    if save() { window.close() }
                }
            case .alertThirdButtonReturn:
                doc.isDirty = false
                window.close()
            default:
                break
            }
        }
        return false
    }

    /// SwiftUI 会为 Finder 的每次「打开」先建一个空窗口，几十毫秒后才把文件交给它的
    /// onOpenURL（文件已打开时则转去旧窗口）；启动时还可能多出默认窗口、恢复的窗口。
    /// 所以空窗口先透明待命：期间被填上文档就立即显示（见 onChange），到时仍是空的——
    /// 旁边已有文档窗口就悄悄关掉，否则才显示欢迎页。避免欢迎页一闪而过。
    private func revealOrClose() {
        let id = windowID
        let ref = windowRef
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // 已显示，或这只是 SwiftUI 已丢弃的占位视图，都不再处理。
            guard !ref.isRevealed, router.isRegistered(id) else { return }
            if router.shouldCloseWelcomeWindow(id) {
                ref.window?.close()
            } else {
                ref.reveal()
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else {
                return
            }
            DispatchQueue.main.async {
                openInThisWindow(url)
            }
        }
        return true
    }
}
