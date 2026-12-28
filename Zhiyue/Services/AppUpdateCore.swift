import CryptoKit
import Foundation

/// 在音闻官网（zaiyinwen.com）在线更新清单
/// 对应 darwin-arm64.json / darwin-x86_64.json / windows-x86_64.json
struct UpdateManifest: Codable, Equatable, Sendable {
    let version: String
    let build: Int?
    let notes: String?
    let pubDate: String?
    let url: URL
    let sha256: String
    let size: Int64?
    let downloadPage: String?

    enum CodingKeys: String, CodingKey {
        case version
        case build
        case notes
        case pubDate = "pub_date"
        case url
        case sha256
        case size
        case downloadPage = "download_page"
    }

    init(
        version: String,
        build: Int? = nil,
        notes: String? = nil,
        pubDate: String? = nil,
        url: URL,
        sha256: String,
        size: Int64? = nil,
        downloadPage: String? = nil
    ) {
        self.version = version
        self.build = build
        self.notes = notes
        self.pubDate = pubDate
        self.url = url
        self.sha256 = sha256
        self.size = size
        self.downloadPage = downloadPage
    }
}

/// 在线更新核心错误（纯值类型，供跨端单测与多语言 UI 展示）
enum UpdateError: LocalizedError, Equatable, Sendable {
    case disallowedHost(String)
    case unsupportedArchitecture(String)
    case timedOut
    case networkUnavailable(String)
    case manifestNotFound
    case assetNotFound(String)
    case httpStatus(Int)
    case invalidResponse
    case invalidManifest(String)
    case sha256Mismatch(expected: String, actual: String)
    case mountFailed(String)
    case appNotFoundInDMG
    case codesignVerifyFailed(String)
    case teamIDMismatch(expected: String, actual: String?)
    case notarizationFailed(String)
    case copyFailed(String)
    case applicationsNotWritable
    case unsavedDocuments
    case scriptLaunchFailed(String)

    var errorDescription: String? {
        switch self {
        case .disallowedHost(let host):
            return "Blocked non-zaiyinwen.com host: \(host)"
        case .unsupportedArchitecture(let arch):
            return "Unsupported architecture for online update: \(arch)"
        case .timedOut:
            return "Connection to zaiyinwen.com timed out."
        case .networkUnavailable(let detail):
            return detail.isEmpty ? "Unable to reach zaiyinwen.com." : "Unable to reach zaiyinwen.com: \(detail)"
        case .manifestNotFound:
            return "No update manifest found for this platform on zaiyinwen.com."
        case .assetNotFound(let fileName):
            return "Update package not found: \(fileName)"
        case .httpStatus(let code):
            return "Unexpected server response (HTTP \(code))."
        case .invalidResponse:
            return "Unable to parse response from zaiyinwen.com."
        case .invalidManifest(let detail):
            return "Invalid update manifest: \(detail)"
        case .sha256Mismatch:
            return "SHA-256 verification failed. Update aborted."
        case .mountFailed(let detail):
            return "Failed to mount DMG: \(detail)"
        case .appNotFoundInDMG:
            return "Zhiyue.app was not found in the downloaded DMG."
        case .codesignVerifyFailed(let detail):
            return "Code signature verification failed: \(detail)"
        case .teamIDMismatch(let expected, let actual):
            return "Signing Team ID mismatch (expected \(expected), got \(actual ?? "none"))."
        case .notarizationFailed(let detail):
            return "Apple notarization check failed: \(detail)"
        case .copyFailed(let detail):
            return "Failed to stage new version: \(detail)"
        case .applicationsNotWritable:
            return "No write permission for /Applications."
        case .unsavedDocuments:
            return "Please save or close unsaved documents before installing the update."
        case .scriptLaunchFailed(let detail):
            return "Failed to launch update helper script: \(detail)"
        }
    }
}

/// 在线更新纯函数核心（遵循 docs/update-contract.md，无 UI 依赖，可直接单测）
enum AppUpdateCore {
    /// Developer ID Application: Tao Luo 团队 ID
    static let expectedTeamID = "MZ9KV92QM2"

    /// 在音闻官网在线更新根地址与公开下载页
    static let updateBaseURL = URL(string: "https://zaiyinwen.com/updates/zhiyue/")!
    static let downloadPageURL = URL(string: "https://zaiyinwen.com/apps/zhiyue/")!

    /// 更新包所在的 OSS 域名与路径前缀（下载流量不走网站；清单和下载页仍在 zaiyinwen.com）
    static let packageHost = "zaiyinwen.oss-cn-shanghai.aliyuncs.com"
    static let packagePathPrefix = "/software/zhiyue/"

    /// 清单与下载页只允许访问的主机
    static let websiteHost = "zaiyinwen.com"

    /// 应用包文件名与目标安装路径
    static let appBundleName = "Zhiyue.app"
    static let targetAppPath = "/Applications/Zhiyue.app"

    /// 检查接口超时（秒）
    static let checkTimeoutSeconds: TimeInterval = 20

    /// 当前本机芯片架构（arm64 或 x86_64）
    static func currentArchitecture() -> String {
        #if arch(arm64)
            return "arm64"
        #elseif arch(x86_64)
            return "x86_64"
        #else
            var info = utsname()
            uname(&info)
            return withUnsafePointer(to: &info.machine) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
            }
        #endif
    }

    /// 按芯片架构拼装清单地址（darwin-arm64.json / darwin-x86_64.json）
    static func manifestURL(for arch: String) -> URL? {
        switch normalizedArchitecture(arch) {
        case "arm64":
            return updateBaseURL.appendingPathComponent("darwin-arm64.json")
        case "x86_64":
            return updateBaseURL.appendingPathComponent("darwin-x86_64.json")
        default:
            return nil
        }
    }

    /// 清单、下载页地址：仅 HTTPS 且主机严格为 zaiyinwen.com
    static func isAllowedURL(_ url: URL) -> Bool {
        isSecureURL(url, host: websiteHost)
    }

    private static func isSecureURL(_ url: URL, host allowed: String) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased()
        else { return false }
        return host == allowed
    }

    /// 校验更新包 URL（含下载时的每一跳）：必须是 HTTPS 的 OSS 域名，且路径位于 `/software/zhiyue/` 下、非目录、无 .. 路径穿越
    static func isAllowedUpdateAssetURL(_ url: URL) -> Bool {
        guard isSecureURL(url, host: packageHost) else { return false }
        // 原始字符串先拦 .. 与未标准化路径穿越（Foundation URL 可能折叠 ..，因此同时检查 absoluteString）
        let rawString = url.absoluteString
        if rawString.contains("/../")
            || rawString.hasSuffix("/..")
            || rawString.contains("%2e%2e")
            || rawString.contains("%2E%2E")
        {
            return false
        }
        let rawPath = url.path
        guard rawPath.hasPrefix(packagePathPrefix),
              rawPath.count > packagePathPrefix.count,
              !rawPath.hasSuffix("/"),
              !url.pathComponents.contains("..")
        else { return false }
        let standardizedPath = url.standardized.path
        return standardizedPath.hasPrefix(packagePathPrefix)
            && standardizedPath.count > packagePathPrefix.count
    }

    /// 校验 64 位小写十六进制 SHA-256
    static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 97 && b <= 102)
        }
    }

    /// 解码并强校验更新清单 JSON
    static func parseManifest(from data: Data) throws -> UpdateManifest {
        let manifest: UpdateManifest
        do {
            manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        } catch {
            throw UpdateError.invalidManifest("malformed JSON or missing required fields")
        }
        try validateManifest(manifest)
        return manifest
    }

    /// 对已解码的更新清单执行强校验
    static func validateManifest(_ manifest: UpdateManifest) throws {
        let ver = normalizedVersion(manifest.version)
        guard !ver.isEmpty else {
            throw UpdateError.invalidManifest("empty version")
        }
        guard isSecureURL(manifest.url, host: packageHost) else {
            throw UpdateError.disallowedHost(manifest.url.host ?? manifest.url.absoluteString)
        }
        guard isAllowedUpdateAssetURL(manifest.url) else {
            throw UpdateError.invalidManifest("asset URL must be under \(packagePathPrefix)")
        }
        guard isValidSHA256Hex(manifest.sha256) else {
            throw UpdateError.invalidManifest("sha256 must be 64 lowercase hex chars")
        }
    }

    /// 规范化版本号（去首尾空白与前导 v/V）
    static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// 语义版本比较：支持 v 前缀、任意段数、预发布低于同数字正式版、忽略 +build 元数据
    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = parseSemVer(lhs)
        let b = parseSemVer(rhs)

        let count = max(a.core.count, b.core.count)
        for i in 0..<count {
            let va = i < a.core.count ? a.core[i] : 0
            let vb = i < b.core.count ? b.core[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }

        switch (a.prerelease, b.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (.some, nil):
            return .orderedAscending
        case (nil, .some):
            return .orderedDescending
        case (.some(let pa), .some(let pb)):
            let segsA = pa.split(separator: ".").map(String.init)
            let segsB = pb.split(separator: ".").map(String.init)
            let n = max(segsA.count, segsB.count)
            for i in 0..<n {
                if i >= segsA.count { return .orderedAscending }
                if i >= segsB.count { return .orderedDescending }
                let sa = segsA[i]
                let sb = segsB[i]
                if let na = Int(sa), let nb = Int(sb) {
                    if na != nb { return na < nb ? .orderedAscending : .orderedDescending }
                } else if sa != sb {
                    return sa < sb ? .orderedAscending : .orderedDescending
                }
            }
            return .orderedSame
        }
    }

    /// 仅当 current < latest 时返回 true
    static func isUpdateAvailable(current: String, latest: String) -> Bool {
        compareVersions(current, latest) == .orderedAscending
    }

    /// 从 codesign -dv 输出中提取 TeamIdentifier
    static func parseTeamIdentifier(from codesignOutput: String) -> String? {
        for rawLine in codesignOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && value != "not set" {
                    return value
                }
            }
        }
        return nil
    }

    /// 截断更新说明正文到指定字符数（默认 800 字）
    static func truncatedReleaseNotes(
        _ notes: String?,
        maxLength: Int = 800,
        fallback: String = "No release notes provided."
    ) -> String {
        let trimmed = (notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        guard trimmed.count > maxLength else { return trimmed }
        let end = trimmed.index(trimmed.startIndex, offsetBy: maxLength)
        return String(trimmed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// 流式计算文件 SHA-256（小写十六进制）
    static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 内部辅助

    private struct ParsedSemVer {
        let core: [Int]
        let prerelease: String?
    }

    private static func normalizedArchitecture(_ arch: String) -> String {
        switch arch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "aarch64": return "arm64"
        case "amd64": return "x86_64"
        default: return arch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    private static func parseSemVer(_ raw: String) -> ParsedSemVer {
        var s = normalizedVersion(raw)
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        let corePart: String
        let prerelease: String?
        if let dashIdx = s.firstIndex(of: "-") {
            corePart = String(s[..<dashIdx])
            let pre = String(s[s.index(after: dashIdx)...])
            prerelease = pre.isEmpty ? nil : pre
        } else {
            corePart = s
            prerelease = nil
        }
        let nums = corePart.split(separator: ".").map { Int($0) ?? 0 }
        return ParsedSemVer(core: nums, prerelease: prerelease)
    }
}
