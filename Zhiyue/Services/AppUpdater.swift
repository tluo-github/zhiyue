import AppKit
import Foundation

/// 指月（Zhiyue）macOS 在线更新器：
/// - 仅允许 HTTPS 直连在音闻官网（zaiyinwen.com/updates/zhiyue/），明确禁用系统代理；
/// - 支持启动后后台静默检查一次（仅发现新版时在顶部温和提示）+ 菜单栏「检查更新…」手动检查；
/// - 下载后强校验 SHA-256 + codesign --verify --deep --strict + Team ID MZ9KV92QM2 + Apple 公证 spctl，
///   确认无未保存文稿后由脱钩脚本备份替换 /Applications/Zhiyue.app、刷新 Quick Look 并自动重启。
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    enum VerifyingStep: Equatable {
        case sha256
        case mounting
        case signature
        case teamID
        case notarization
        case staging
    }

    enum Phase: Equatable {
        case idle
        case checking
        case downloading(progress: Double?)
        case verifying(VerifyingStep)
        case preparingRestart
        case upToDate(version: String)
        case failed(message: String)
    }

    @Published private(set) var phase: Phase = .idle
    /// 启动静默检查或手动检查发现的新版本（供窗口顶部温和提示条展示；用户忽略或完成安装后清空）
    @Published private(set) var availableUpdate: UpdateManifest?

    private var didScheduleLaunchCheck = false

    private init() {}

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .verifying, .preparingRestart:
            return true
        case .idle, .upToDate, .failed:
            return false
        }
    }

    var isInstalling: Bool {
        switch phase {
        case .downloading, .verifying, .preparingRestart:
            return true
        case .idle, .checking, .upToDate, .failed:
            return false
        }
    }

    var progressFraction: Double? {
        if case .downloading(let p) = phase {
            return p
        }
        return nil
    }

    func statusText(using l10n: L10n) -> String? {
        switch phase {
        case .idle:
            return nil
        case .checking:
            return l10n.updateCheckingStatus
        case .downloading(let progress):
            if let progress {
                let pct = max(0, min(100, Int((progress * 100).rounded())))
                return l10n.updateDownloadingStatus(percent: pct)
            }
            return l10n.updateDownloadingStatus(percent: nil)
        case .verifying(let step):
            switch step {
            case .sha256: return l10n.updateVerifyingSHA256
            case .mounting: return l10n.updateMountingDMG
            case .signature: return l10n.updateVerifyingSignature
            case .teamID: return l10n.updateVerifyingTeamID
            case .notarization: return l10n.updateVerifyingNotarization
            case .staging: return l10n.updateStagingNewVersion
            }
        case .preparingRestart:
            return l10n.updatePreparingRestart
        case .upToDate(let version):
            return l10n.updateUpToDateTitle(version)
        case .failed(let message):
            return message
        }
    }

    func dismissAvailableBanner() {
        availableUpdate = nil
    }

    // MARK: - 启动静默检查（仅发现新版才提示，失败/最新完全静默）

    func scheduleLaunchCheck() {
        guard !didScheduleLaunchCheck else { return }
        didScheduleLaunchCheck = true

        Task { [weak self] in
            // 启动后稍等 3 秒再查，避免抢占首屏打开文档与渲染资源
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.checkSilentlyOnLaunch()
        }
    }

    private func checkSilentlyOnLaunch() async {
        guard !isBusy else { return }
        do {
            let manifest = try await fetchLatestManifest()
            let current = currentAppVersion()
            if AppUpdateCore.isUpdateAvailable(current: current, latest: manifest.version) {
                availableUpdate = manifest
            }
        } catch {
            // 启动静默检查失败不弹窗、不打扰
        }
    }

    // MARK: - 手动检查更新

    func checkManually() async {
        guard !isBusy else { return }
        let l10n = ReaderPreferences.shared.l10n
        phase = .checking

        do {
            let manifest = try await fetchLatestManifest()
            let current = currentAppVersion()
            let latest = AppUpdateCore.normalizedVersion(manifest.version)

            if AppUpdateCore.isUpdateAvailable(current: current, latest: latest) {
                availableUpdate = manifest
                phase = .idle
                promptAndInstallIfConfirmed(manifest: manifest)
            } else {
                availableUpdate = nil
                phase = .upToDate(version: current)
                presentUpToDateAlert(currentVersion: current, latestVersion: latest, l10n: l10n)
            }
        } catch {
            let message = localizedError(error, l10n: l10n)
            phase = .failed(message: message)
            presentErrorAlert(title: l10n.updateCheckFailedTitle, message: message, downloadPageURL: nil, l10n: l10n)
        }
    }

    /// 用户点击顶部新版提示条中的「立即更新」时弹窗确认并开始安装
    func promptAvailableUpdate() {
        guard let manifest = availableUpdate, !isBusy else { return }
        promptAndInstallIfConfirmed(manifest: manifest)
    }

    private func promptAndInstallIfConfirmed(manifest: UpdateManifest) {
        let l10n = ReaderPreferences.shared.l10n
        let current = currentAppVersion()
        let latest = AppUpdateCore.normalizedVersion(manifest.version)
        let confirmed = presentUpdateAvailableAlert(
            currentVersion: current,
            latestVersion: latest,
            notes: manifest.notes,
            l10n: l10n
        )
        if confirmed {
            Task { [weak self] in
                await self?.downloadAndInstall(manifest: manifest)
            }
        }
    }

    // MARK: - 下载、强校验与替换重启

    func downloadAndInstall(manifest: UpdateManifest) async {
        guard !isBusy else { return }
        let l10n = ReaderPreferences.shared.l10n
        let safeDownloadPage = validatedDownloadPageURL(from: manifest)

        do {
            try AppUpdateCore.validateManifest(manifest)
        } catch let err as UpdateError {
            failAndAlert(title: l10n.updateDownloadFailedTitle, error: err, downloadPageURL: safeDownloadPage, l10n: l10n)
            return
        } catch {
            phase = .failed(message: error.localizedDescription)
            presentErrorAlert(title: l10n.updateDownloadFailedTitle, message: error.localizedDescription, downloadPageURL: safeDownloadPage, l10n: l10n)
            return
        }

        if AppRouter.shared.hasUnsavedDocuments {
            failAndAlert(title: l10n.updateInstallFailedTitle, error: .unsavedDocuments, downloadPageURL: nil, l10n: l10n)
            return
        }

        guard FileManager.default.isWritableFile(atPath: "/Applications") else {
            failAndAlert(title: l10n.updateInstallFailedTitle, error: .applicationsNotWritable, downloadPageURL: safeDownloadPage, l10n: l10n)
            return
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zhiyue-update-\(UUID().uuidString)", isDirectory: true)
        var keepWorkDirForScript = false
        defer {
            if !keepWorkDirForScript {
                try? FileManager.default.removeItem(at: workDir)
            }
        }

        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

            let fileName = manifest.url.lastPathComponent.isEmpty
                ? "zhiyue-update.dmg"
                : manifest.url.lastPathComponent
            let dmgURL = workDir.appendingPathComponent(fileName)

            // 1. 强制直连下载 DMG 并实时更新进度
            phase = .downloading(progress: 0)
            try await downloadFile(from: manifest.url, fileName: fileName, to: dmgURL) { [weak self] written, total in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if total > 0 {
                        self.phase = .downloading(progress: Double(written) / Double(total))
                    } else {
                        self.phase = .downloading(progress: nil)
                    }
                }
            }

            // 2. 校验 SHA-256
            phase = .verifying(.sha256)
            let actualHash = try await Task.detached(priority: .userInitiated) {
                try AppUpdateCore.sha256Hex(ofFileAt: dmgURL)
            }.value
            guard actualHash == manifest.sha256 else {
                throw UpdateError.sha256Mismatch(expected: manifest.sha256, actual: actualHash)
            }

            // 3. 挂载 DMG → 校验签名 / Team ID / Apple 公证 → ditto 到暂存目录 → 卸载 DMG
            let mountDir = workDir.appendingPathComponent("mount", isDirectory: true)
            let stagedDir = workDir.appendingPathComponent("staged", isDirectory: true)
            let stagedApp = stagedDir.appendingPathComponent(AppUpdateCore.appBundleName, isDirectory: true)
            try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: stagedDir, withIntermediateDirectories: true)

            phase = .verifying(.mounting)
            try await Self.verifyAndStageFromDMG(
                dmgURL: dmgURL,
                mountDir: mountDir,
                stagedAppURL: stagedApp
            ) { [weak self] step in
                Task { @MainActor [weak self] in
                    self?.phase = .verifying(step)
                }
            }

            // 4. 退出前再次确认无未保存文档（避免下载期间新产生的编辑被丢弃）
            if AppRouter.shared.hasUnsavedDocuments {
                throw UpdateError.unsavedDocuments
            }

            phase = .preparingRestart
            availableUpdate = nil
            try Self.launchReplaceScript(stagedAppURL: stagedApp, workDir: workDir)
            keepWorkDirForScript = true
            NSApp.terminate(nil)
        } catch {
            let currentL10n = ReaderPreferences.shared.l10n
            let message = localizedError(error, l10n: currentL10n)
            phase = .failed(message: message)
            let offerPage = (error as? UpdateError) != .unsavedDocuments ? safeDownloadPage : nil
            presentErrorAlert(title: currentL10n.updateInstallFailedTitle, message: message, downloadPageURL: offerPage, l10n: currentL10n)
        }
    }

    // MARK: - 网络层（强制直连 zaiyinwen.com，绝不走系统代理）

    nonisolated static func directSessionConfiguration(
        requestTimeout: TimeInterval = AppUpdateCore.checkTimeoutSeconds,
        resourceTimeout: TimeInterval? = nil
    ) -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = requestTimeout
        cfg.timeoutIntervalForResource = resourceTimeout ?? requestTimeout
        cfg.waitsForConnectivity = false
        // 明确置空代理字典：直连在音闻国内官网
        cfg.connectionProxyDictionary = [:]
        return cfg
    }

    private func fetchLatestManifest() async throws -> UpdateManifest {
        let arch = AppUpdateCore.currentArchitecture()
        guard let manifestURL = AppUpdateCore.manifestURL(for: arch) else {
            throw UpdateError.unsupportedArchitecture(arch)
        }
        guard AppUpdateCore.isAllowedURL(manifestURL) else {
            throw UpdateError.disallowedHost(manifestURL.host ?? manifestURL.absoluteString)
        }

        let guardDelegate = UpdateRedirectGuard()
        let session = URLSession(
            configuration: Self.directSessionConfiguration(requestTimeout: AppUpdateCore.checkTimeoutSeconds),
            delegate: guardDelegate,
            delegateQueue: nil
        )
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(
            url: manifestURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: AppUpdateCore.checkTimeoutSeconds
        )
        req.setValue("Zhiyue/\(currentAppVersion())", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: req)
            if let blockedHost = guardDelegate.blockedHost {
                throw UpdateError.disallowedHost(blockedHost)
            }
            try Self.validateHTTPResponse(response, notFoundFileName: nil)
            return try AppUpdateCore.parseManifest(from: data)
        } catch let err as UpdateError {
            throw err
        } catch {
            if let blockedHost = guardDelegate.blockedHost {
                throw UpdateError.disallowedHost(blockedHost)
            }
            throw Self.mapNetworkError(error)
        }
    }

    private func downloadFile(
        from url: URL,
        fileName: String,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        guard AppUpdateCore.isAllowedUpdateAssetURL(url) else {
            throw UpdateError.disallowedHost(url.host ?? url.absoluteString)
        }

        let delegate = UpdateDownloadDelegate(
            fileName: fileName,
            destinationURL: destinationURL,
            onProgress: onProgress
        )
        let session = URLSession(
            configuration: Self.directSessionConfiguration(
                requestTimeout: AppUpdateCore.checkTimeoutSeconds,
                resourceTimeout: 600
            ),
            delegate: delegate,
            delegateQueue: nil
        )
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: AppUpdateCore.checkTimeoutSeconds
        )
        req.setValue("Zhiyue/\(currentAppVersion())", forHTTPHeaderField: "User-Agent")

        try await delegate.start(request: req, on: session)
    }

    nonisolated private static func validateHTTPResponse(_ response: URLResponse, notFoundFileName: String?) throws {
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        if (200...299).contains(http.statusCode) { return }
        if http.statusCode == 404 {
            if let notFoundFileName {
                throw UpdateError.assetNotFound(notFoundFileName)
            }
            throw UpdateError.manifestNotFound
        }
        throw UpdateError.httpStatus(http.statusCode)
    }

    nonisolated private static func mapNetworkError(_ error: Error) -> UpdateError {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain {
            switch nsErr.code {
            case NSURLErrorTimedOut:
                return .timedOut
            case NSURLErrorNotConnectedToInternet,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorCannotFindHost,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorDNSLookupFailed:
                return .networkUnavailable("")
            default:
                return .networkUnavailable(nsErr.localizedDescription)
            }
        }
        return .networkUnavailable(error.localizedDescription)
    }

    // MARK: - DMG 校验与脱钩替换脚本

    nonisolated private static func verifyAndStageFromDMG(
        dmgURL: URL,
        mountDir: URL,
        stagedAppURL: URL,
        onStep: @escaping @Sendable (VerifyingStep) -> Void
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let attach = try runProcess(
                "/usr/bin/hdiutil",
                arguments: ["attach", "-nobrowse", "-readonly", "-mountpoint", mountDir.path, dmgURL.path]
            )
            guard attach.exitCode == 0 else {
                throw UpdateError.mountFailed(attach.combinedOutput)
            }
            defer {
                let detach = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-quiet"])
                if detach?.exitCode != 0 {
                    _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-force", "-quiet"])
                }
            }

            let mountedApp = mountDir.appendingPathComponent(AppUpdateCore.appBundleName, isDirectory: true)
            guard FileManager.default.fileExists(atPath: mountedApp.path) else {
                throw UpdateError.appNotFoundInDMG
            }

            // 校验 1：codesign --verify --deep --strict（覆盖主程序与嵌入式 ZhiyueQuickLook.appex）
            onStep(.signature)
            let verifySign = try runProcess(
                "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", mountedApp.path]
            )
            guard verifySign.exitCode == 0 else {
                throw UpdateError.codesignVerifyFailed(verifySign.combinedOutput)
            }

            // 校验 2：codesign -dv 核对 TeamIdentifier
            onStep(.teamID)
            let inspectSign = try runProcess("/usr/bin/codesign", arguments: ["-dv", mountedApp.path])
            let teamID = AppUpdateCore.parseTeamIdentifier(from: inspectSign.combinedOutput)
            guard inspectSign.exitCode == 0, teamID == AppUpdateCore.expectedTeamID else {
                throw UpdateError.teamIDMismatch(expected: AppUpdateCore.expectedTeamID, actual: teamID)
            }

            // 校验 3：spctl --assess --type execute 检查 Apple 公证
            onStep(.notarization)
            let spctl = try runProcess("/usr/sbin/spctl", arguments: ["--assess", "--type", "execute", mountedApp.path])
            guard spctl.exitCode == 0 else {
                throw UpdateError.notarizationFailed(spctl.combinedOutput)
            }

            // 拷贝到临时暂存目录
            onStep(.staging)
            let ditto = try runProcess("/usr/bin/ditto", arguments: [mountedApp.path, stagedAppURL.path])
            guard ditto.exitCode == 0 else {
                throw UpdateError.copyFailed(ditto.combinedOutput)
            }
        }.value
    }

    nonisolated static func makeReplaceScript() -> String {
        """
        #!/bin/sh
        set -u

        OLD_PID="$1"
        STAGED_APP="$2"
        TARGET_APP="$3"
        WORK_DIR="$4"
        BACKUP_DIR="$WORK_DIR/backup"
        BACKUP_APP="$BACKUP_DIR/Zhiyue.app"
        LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

        # 1. 等待旧指月进程完全退出（最多 60 秒）
        WAITED=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
          if [ "$WAITED" -ge 300 ]; then
            rm -rf "$WORK_DIR"
            exit 0
          fi
          sleep 0.2
          WAITED=$((WAITED + 1))
        done

        # 2. 备份现有 /Applications/Zhiyue.app
        HAS_BACKUP=0
        if [ -e "$TARGET_APP" ]; then
          mkdir -p "$BACKUP_DIR"
          if mv "$TARGET_APP" "$BACKUP_APP"; then
            HAS_BACKUP=1
          else
            rm -rf "$WORK_DIR"
            exit 1
          fi
        fi

        # 3. 放入新版指月（成功删备份、刷新 LaunchServices 与 Quick Look 并拉起新版；失败自动回滚并重开旧版）
        if /usr/bin/ditto "$STAGED_APP" "$TARGET_APP"; then
          [ "$HAS_BACKUP" -eq 1 ] && rm -rf "$BACKUP_APP"
          /usr/bin/touch "$TARGET_APP" 2>/dev/null || true
          if [ -x "$LSREGISTER" ]; then
            "$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
          fi
          /usr/bin/qlmanage -r >/dev/null 2>&1 || true
          /usr/bin/open "$TARGET_APP" >/dev/null 2>&1 || true
          rm -rf "$WORK_DIR"
          exit 0
        else
          rm -rf "$TARGET_APP"
          if [ "$HAS_BACKUP" -eq 1 ] && [ -e "$BACKUP_APP" ]; then
            mv "$BACKUP_APP" "$TARGET_APP" || true
            /usr/bin/open "$TARGET_APP" >/dev/null 2>&1 || true
          fi
          rm -rf "$WORK_DIR"
          exit 1
        fi
        """
    }

    nonisolated private static func launchReplaceScript(stagedAppURL: URL, workDir: URL) throws {
        let scriptURL = workDir.appendingPathComponent("apply-update.sh")
        do {
            try makeReplaceScript().write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        } catch {
            throw UpdateError.scriptLaunchFailed(error.localizedDescription)
        }

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [
            "-c",
            "nohup /bin/sh \"$1\" \"$2\" \"$3\" \"$4\" \"$5\" >/dev/null 2>&1 </dev/null &",
            "_",
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            stagedAppURL.path,
            AppUpdateCore.targetAppPath,
            workDir.path,
        ]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice

        do {
            try launcher.run()
            launcher.waitUntilExit()
            if launcher.terminationStatus != 0 {
                throw UpdateError.scriptLaunchFailed("exit code \(launcher.terminationStatus)")
            }
        } catch let err as UpdateError {
            throw err
        } catch {
            throw UpdateError.scriptLaunchFailed(error.localizedDescription)
        }
    }

    // MARK: - 弹窗与子进程工具

    private func currentAppVersion() -> String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    private func validatedDownloadPageURL(from manifest: UpdateManifest) -> URL? {
        if let raw = manifest.downloadPage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw),
           AppUpdateCore.isAllowedURL(url)
        {
            return url
        }
        return AppUpdateCore.downloadPageURL
    }

    private func localizedError(_ error: Error, l10n: L10n) -> String {
        if let err = error as? UpdateError {
            return l10n.updateErrorMessage(err)
        }
        return error.localizedDescription
    }

    private func failAndAlert(title: String, error: UpdateError, downloadPageURL: URL?, l10n: L10n) {
        let msg = l10n.updateErrorMessage(error)
        phase = .failed(message: msg)
        presentErrorAlert(title: title, message: msg, downloadPageURL: downloadPageURL, l10n: l10n)
    }

    private func presentUpToDateAlert(currentVersion: String, latestVersion: String, l10n: L10n) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = l10n.updateUpToDateTitle(currentVersion)
        alert.informativeText = l10n.updateUpToDateMessage(latestVersion)
        alert.addButton(withTitle: l10n.okButton)
        alert.runModal()
    }

    private func presentUpdateAvailableAlert(
        currentVersion: String,
        latestVersion: String,
        notes: String?,
        l10n: L10n
    ) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = l10n.updateAvailableAlertTitle(latestVersion)
        let formattedNotes = AppUpdateCore.truncatedReleaseNotes(
            notes,
            maxLength: 800,
            fallback: l10n.updateNoNotesFallback
        )
        alert.informativeText = l10n.updateAvailableAlertMessage(
            current: currentVersion,
            latest: latestVersion,
            notes: formattedNotes
        )
        alert.addButton(withTitle: l10n.updateDownloadAndInstallButton)
        alert.addButton(withTitle: l10n.updateLaterButton)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func presentErrorAlert(title: String, message: String, downloadPageURL: URL?, l10n: L10n) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: l10n.okButton)
        if downloadPageURL != nil {
            alert.addButton(withTitle: l10n.openDownloadPageButton)
        }
        let response = alert.runModal()
        if response == .alertSecondButtonReturn, let url = downloadPageURL {
            NSWorkspace.shared.open(url)
        }
    }

    private struct ProcessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String

        var combinedOutput: String {
            [stdout, stderr]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }
    }

    nonisolated private static func runProcess(_ executable: String, arguments: [String]) throws -> ProcessResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()

        let group = DispatchGroup()
        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        proc.waitUntilExit()
        group.wait()

        return ProcessResult(
            exitCode: proc.terminationStatus,
            stdout: String(data: outBox.data, encoding: .utf8) ?? "",
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }
}

// MARK: - 重定向守卫与带进度下载委托

private final class UpdateRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _blockedHost: String?

    var blockedHost: String? {
        lock.withLock { _blockedHost }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, AppUpdateCore.isAllowedURL(url) else {
            let host = request.url?.host ?? request.url?.absoluteString ?? "unknown"
            lock.withLock { _blockedHost = host }
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let fileName: String
    private let destinationURL: URL
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var blockedHost: String?
    private var moveError: Error?
    private var lastReportedPercent: Int = -1

    init(
        fileName: String,
        destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) {
        self.fileName = fileName
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    func start(request: URLRequest, on session: URLSession) async throws {
        try await withCheckedThrowingContinuation { cont in
            lock.withLock { self.continuation = cont }
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    private func finish(with result: Result<Void, Error>) {
        let cont: CheckedContinuation<Void, Error>? = lock.withLock {
            let c = continuation
            continuation = nil
            return c
        }
        switch result {
        case .success: cont?.resume()
        case .failure(let err): cont?.resume(throwing: err)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, AppUpdateCore.isAllowedUpdateAssetURL(url) else {
            let host = request.url?.host ?? request.url?.absoluteString ?? "unknown"
            lock.withLock { blockedHost = host }
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > 0 {
            let pct = Int((Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 100).rounded())
            let shouldNotify: Bool = lock.withLock {
                guard pct != lastReportedPercent else { return false }
                lastReportedPercent = pct
                return true
            }
            if shouldNotify {
                onProgress(totalBytesWritten, totalBytesExpectedToWrite)
            }
        } else {
            onProgress(totalBytesWritten, -1)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let response = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(response.statusCode) {
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
        } catch {
            lock.withLock { moveError = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (blocked, moveErr) = lock.withLock { (blockedHost, moveError) }
        if let blocked {
            finish(with: .failure(UpdateError.disallowedHost(blocked)))
            return
        }
        if let error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain, nsErr.code == NSURLErrorTimedOut {
                finish(with: .failure(UpdateError.timedOut))
            } else {
                finish(with: .failure(UpdateError.networkUnavailable(error.localizedDescription)))
            }
            return
        }
        if let http = task.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 404 {
                finish(with: .failure(UpdateError.assetNotFound(fileName)))
            } else {
                finish(with: .failure(UpdateError.httpStatus(http.statusCode)))
            }
            return
        }
        if let moveErr {
            finish(with: .failure(UpdateError.copyFailed(moveErr.localizedDescription)))
            return
        }
        finish(with: .success(()))
    }
}
