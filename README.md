<img src="docs/icon.png" width="96" alt="Zhiyue icon">

# Zhiyue

**A minimal, free & offline Markdown reader for macOS and Windows, inspired by Typora's typography aesthetics.**

English | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | [日本語](README.ja.md) | [한국어](README.ko.md)

Zhiyue focuses purely on comfortable, distraction-free local Markdown reading — no account, no subscription, no network requests. Everything renders locally on your machine with crisp typography, offline Highlight.js syntax highlighting, and native OS integration.

## Features

- **Native & Lightweight**: Pure SwiftUI + WebKit on macOS (~2.5 MB) and WinUI 3 + WebView2 on Windows (~18 MB installer), with instant launch and zero network access
- **Finder Quick Look (macOS)**: Built-in `ZhiyueQuickLook` extension — press Spacebar on any `.md` file in Finder for an instant formatted preview with syntax highlighting
- **5 Typora-Inspired Themes**: **GitHub (Auto Light/Dark)**, **GitHub Light**, **Night**, **Newsprint**, and **Vue** — with seamless window chrome and custom scrollbars
- **Offline Highlight.js Syntax Highlighting**: 35+ languages bundled offline with language badge and one-click code copy
- **Rich Markdown Rendering**: GFM tables, custom checkboxes for task lists, strikethrough, GitHub/Obsidian Callout alerts (`NOTE` / `TIP` / `IMPORTANT` / `WARNING` / `CAUTION`), `==text highlight==`, YAML Front Matter toggle, local relative images with click-to-zoom lightbox, and relative `.md` link navigation
- **Reading Productivity**: Collapsible Table of Contents sidebar with live scroll sync and word count / reading time stats, in-document find with match navigation, and live file auto-reload that preserves scroll position when edited externally
- **Export**: Export cleanly to **PDF** or self-contained **HTML**
- **5 Languages**: English, 简体中文, 繁體中文, 日本語, and 한국어 — follows your system language or switch live anytime

## Install

### macOS (Homebrew — Recommended)

Signed with Apple Developer ID and notarized by Apple:

```bash
brew tap tluo-github/zhiyue https://github.com/tluo-github/zhiyue
brew install --cask zhiyue
```

Upgrade with `brew upgrade --cask zhiyue`, remove with `brew uninstall --cask zhiyue`.

### Direct Download (macOS & Windows)

Download from [GitHub Releases](https://github.com/tluo-github/zhiyue/releases/latest):

- **macOS (Apple Silicon)**: `Zhiyue-<version>-arm64.dmg`
- **macOS (Intel)**: `Zhiyue-<version>-x86_64.dmg`
- **Windows Installer** (adds Zhiyue to “Open with” for `.md` files, no admin required): `Zhiyue_<version>_x64-setup.exe`
- **Windows Portable** (unzip and run `Zhiyue.exe`): `Zhiyue_<version>_x64-portable.zip`

## Shortcuts

| Action | macOS | Windows |
| :--- | :--- | :--- |
| Open Markdown file | `⌘O` | `Ctrl+O` |
| New Markdown file (edit mode) | `⌘N` | `Ctrl+N` |
| Toggle edit mode | `⌘E` | `Ctrl+E` |
| Save / Save As | `⌘S` / `⇧⌘S` | `Ctrl+S` / `Ctrl+Shift+S` |
| Toggle Outline (TOC) | `⇧⌘O` | `Ctrl+Shift+O` |
| Find in document | `⌘F` / `⌘G` / `⇧⌘G` | `Ctrl+F` / `F3` / `Shift+F3` |
| Show / Hide Front Matter | `⇧⌘M` | `Ctrl+Shift+M` |
| Zoom In / Out / Reset | `⌘+` / `⌘-` / `⌘0` | `Ctrl++` / `Ctrl+-` / `Ctrl+0` |
| Reload file | `⌘R` | `Ctrl+R` |
| Reveal in Finder / Explorer | `⇧⌘R` | `Ctrl+Shift+R` |
| Export HTML | `⇧⌘E` | `Ctrl+Shift+E` |
| Export PDF / Print | `⇧⌘P` | `Ctrl+P` |

## Architecture

- `shared/web/`: Single-source offline rendering engine (`markdown-it`, `Highlight.js`, `themes.css`, `renderer.js`) shared 100% by macOS and Windows
- `Zhiyue/` & `ZhiyueQuickLook/`: Native macOS SwiftUI app + Finder Quick Look extension
- `windows/`: Native Windows app (WinUI 3 / C#, compiled to native code) with WebView2
- `.github/workflows/build-windows.yml`: Automated Windows installer and portable zip builds via GitHub Actions

## Build from Source

### macOS

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
./scripts/build.sh --run     # Build & launch locally
./scripts/install.sh         # Install to /Applications, enable Quick Look & set default .md app
./scripts/release-macos.sh   # Build, sign, notarize & package arm64 + x86_64 DMG/ZIP
```

### Windows

Requires the .NET 10 SDK and the Visual Studio C++ build tools:

```powershell
.\scripts\build-windows.ps1            # Build the installer and portable zip into dist/
.\scripts\build-windows.ps1 -Install   # Also install it for the current user
```
