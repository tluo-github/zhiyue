// 独立运行指月 AppUpdateCore 纯函数单元测试（使用 shared/cases/update.json 跨端共享用例）。
// 用法：./scripts/run-update-tests.sh

import Foundation

// 注意：本脚本由 scripts/run-update-tests.sh 与 Zhiyue/Services/AppUpdateCore.swift 联合编译执行。

@main
struct UpdateCoreTestRunner {
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let casesURL = root.appendingPathComponent("shared/cases/update.json")
        let data = try Data(contentsOf: casesURL)

        struct Suite: Decodable {
            struct VersionCase: Decodable {
                let name: String
                let current: String
                let latest: String
                let expected_update: Bool
            }
            struct URLCase: Decodable {
                let name: String
                let url: String
                let is_asset: Bool
                let expected_allowed: Bool
            }
            struct ManifestCase: Decodable {
                let name: String
                let input: String
                let expected_valid: Bool
                let expected_version: String?
            }
            let version_cases: [VersionCase]
            let url_cases: [URLCase]
            let manifest_cases: [ManifestCase]
        }

        let suite = try JSONDecoder().decode(Suite.self, from: data)
        var failures: [String] = []
        var passed = 0

        for tc in suite.version_cases {
            let actual = AppUpdateCore.isUpdateAvailable(current: tc.current, latest: tc.latest)
            if actual != tc.expected_update {
                failures.append("version[\(tc.name)]: expected \(tc.expected_update), got \(actual)")
            } else {
                passed += 1
            }
        }

        for tc in suite.url_cases {
            let actual: Bool
            if let url = URL(string: tc.url) {
                actual = tc.is_asset
                    ? AppUpdateCore.isAllowedUpdateAssetURL(url)
                    : AppUpdateCore.isAllowedURL(url)
            } else {
                actual = false
            }
            if actual != tc.expected_allowed {
                failures.append("url[\(tc.name)]: expected \(tc.expected_allowed), got \(actual) (\(tc.url))")
            } else {
                passed += 1
            }
        }

        for tc in suite.manifest_cases {
            let rawData = Data(tc.input.utf8)
            do {
                let manifest = try AppUpdateCore.parseManifest(from: rawData)
                if !tc.expected_valid {
                    failures.append("manifest[\(tc.name)]: expected invalid, but parsed \(manifest.version)")
                } else if let expectedVer = tc.expected_version,
                          AppUpdateCore.normalizedVersion(manifest.version) != expectedVer
                {
                    failures.append("manifest[\(tc.name)]: expected version \(expectedVer), got \(manifest.version)")
                } else {
                    passed += 1
                }
            } catch {
                if tc.expected_valid {
                    failures.append("manifest[\(tc.name)]: expected valid, got error \(error)")
                } else {
                    passed += 1
                }
            }
        }

        // 额外测试：manifestURL、parseTeamIdentifier、truncatedReleaseNotes、sha256Hex
        if AppUpdateCore.manifestURL(for: "arm64")?.lastPathComponent == "darwin-arm64.json"
            && AppUpdateCore.manifestURL(for: "aarch64")?.lastPathComponent == "darwin-arm64.json"
            && AppUpdateCore.manifestURL(for: "x86_64")?.lastPathComponent == "darwin-x86_64.json"
            && AppUpdateCore.manifestURL(for: "amd64")?.lastPathComponent == "darwin-x86_64.json"
            && AppUpdateCore.manifestURL(for: "riscv64") == nil
        {
            passed += 1
        } else {
            failures.append("manifestURL arch mapping failed")
        }

        let codesignSample = """
        Executable=/Applications/Zhiyue.app/Contents/MacOS/Zhiyue
        Identifier=com.markread.app
        TeamIdentifier=MZ9KV92QM2
        """
        if AppUpdateCore.parseTeamIdentifier(from: codesignSample) == "MZ9KV92QM2"
            && AppUpdateCore.parseTeamIdentifier(from: "TeamIdentifier=not set") == nil
        {
            passed += 1
        } else {
            failures.append("parseTeamIdentifier failed")
        }

        let longNotes = String(repeating: "指", count: 900)
        let truncated = AppUpdateCore.truncatedReleaseNotes(longNotes, maxLength: 800)
        if truncated.count == 801 && truncated.hasSuffix("…") {
            passed += 1
        } else {
            failures.append("truncatedReleaseNotes failed: len=\(truncated.count)")
        }

        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("zhiyue-sha-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpFile) }
        try Data("zhiyue-online-update".utf8).write(to: tmpFile)
        let digest = try AppUpdateCore.sha256Hex(ofFileAt: tmpFile)
        if AppUpdateCore.isValidSHA256Hex(digest) {
            passed += 1
        } else {
            failures.append("sha256Hex invalid digest: \(digest)")
        }

        if failures.isEmpty {
            print("AppUpdateCore tests passed: \(passed) cases")
        } else {
            for f in failures {
                fputs("FAIL: \(f)\n", stderr)
            }
            exit(1)
        }
    }
}
