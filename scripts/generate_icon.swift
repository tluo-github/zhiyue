#!/usr/bin/env swift
// 统一图标生成入口：调用 scripts/generate_moon_icon.swift 按定稿方案 B（白底「抱月含光」）
// 生成 macOS AppIcon、docs/icon.png 以及 Windows 应用图标。
// 用法：swift scripts/generate_icon.swift [仓库根目录]

import Foundation

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let moonScriptURL = scriptURL.deletingLastPathComponent().appendingPathComponent("generate_moon_icon.swift")
let rootPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.arguments = ["swift", moonScriptURL.path, "--apply-all", "b", rootPath]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
