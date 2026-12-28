---
title: Zhiyue Showcase
platform: Windows
license: Free & Offline
author: Zhiyue
---

# Welcome to Zhiyue

**Zhiyue** — A minimal, native Windows Markdown reader and editor inspired by Typora's typography aesthetics.

Open any `.md` file from File Explorer, drag and drop it onto this window, or press `Ctrl+O` to start reading immediately.

| Feature | Status | Shortcut |
| :--- | :--- | :--- |
| GitHub Flavored Markdown | Supported | — |
| Syntax highlighting (Highlight.js) | 35+ languages offline | — |
| Typora-inspired themes | GitHub / Night / Newsprint / Vue | Toolbar / View Menu |
| Edit and save | Side by side with the preview | `Ctrl+E` / `Ctrl+S` |
| Collapsible Table of Contents | Synced while scrolling | `Ctrl+Shift+O` |
| In-document Find | Highlight & jump | `Ctrl+F` |
| Live File Reload | Preserves scroll position | `Ctrl+R` |
| Front Matter toggle | Shown or hidden | `Ctrl+Shift+M` |
| PDF & HTML Export | From File menu | `Ctrl+P` / `Ctrl+Shift+E` |

## Task Lists & Inline Formatting

- [x] Tables, task lists, ~~strikethrough~~, and autolinks
- [x] YAML front matter shown or hidden cleanly
- [x] Local relative image resolution
- [x] One-click code block copy
- [ ] Nothing else to configure

> Everything renders locally on your PC. Free, no network, no account.

> [!TIP]
> 支持 GitHub / Obsidian 风格的提示卡片（`NOTE`、`TIP`、`IMPORTANT`、`WARNING`、`CAUTION`），以及 ==文本荧光笔高亮== 与中英文混排优化。

## Syntax Highlighting

### C#

```csharp
public sealed record Heading(string Id, int Level, string Title);

public static class Outline
{
    /// Indents each heading by its level.
    public static IEnumerable<string> Format(IEnumerable<Heading> headings) =>
        headings.Select(h => $"{new string(' ', (h.Level - 1) * 2)}{h.Title}");
}
```

### TypeScript

```typescript
interface MarkdownDocument {
  path: string;
  title: string;
  headings: Array<{ id: string; level: number; title: string }>;
}

export function estimateReadingMinutes(text: string): number {
  const words = text.trim().split(/\s+/).filter(Boolean).length;
  return Math.max(1, Math.ceil(words / 220));
}
```

### Python

```python
from pathlib import Path

def find_markdown_files(root: Path) -> list[Path]:
    """Recursively collect local Markdown files."""
    return sorted(p for p in root.rglob("*.md") if not p.name.startswith("."))
```

### PowerShell

```powershell
# Build Zhiyue and install it for the current user
.\scripts\build-windows.ps1 -Install
```

## Typography & Hierarchy

Good typography gets out of the way so you can focus on ideas. Try switching between **GitHub (Auto)**, **Night**, **Newsprint**, and **Vue** in the toolbar to experience different reading moods, or press `Ctrl++` / `Ctrl+-` to adjust reading scale.
