# 指月（Zhiyue）× 在音闻网站（zaiyinwen.com）下载与在线更新契约

本文件为指月 macOS（`arm64` / `x86_64` 独立包）、指月 Windows（`x64` Inno Setup 安装包）与在音闻网站（`~/Code/zaiyinwen`）三方共用的发布与在线更新接口契约（严格遵循 `~/Code/zaiyinwen/docs/software-distribution.md` 提交 `8950a6b` 统一架构）。

## 1. 网站页面与固定下载直链（`~/Code/zaiyinwen`）

- **聚合下载页入口**：`https://zaiyinwen.com/apps/`（仅国内站，海外构建整目录移除）
- **指月下载页**：`https://zaiyinwen.com/apps/zhiyue/`（由 `software-catalog.ts` 数据驱动生成）
- **固定文件名直链**（`/srv/zaiyinwen/releases/zhiyue/`，不含版本号，发版原子覆盖）：
  - macOS Apple Silicon：`https://zaiyinwen.com/releases/zhiyue/zhiyue-macos-arm64.dmg`
  - macOS Intel：`https://zaiyinwen.com/releases/zhiyue/zhiyue-macos-x86_64.dmg`
  - Windows 64 位：`https://zaiyinwen.com/releases/zhiyue/zhiyue-windows-x64-setup.exe`
- **Nginx 通用路由**（已在 `~/Code/zaiyinwen/deploy/nginx-site.conf` 提交 `8950a6b` 上线，关闭 `autoindex`、不缓存、禁用 `.tar` / `.gz` / `.zip`）：

```nginx
# 通用软件固定直链安装包目录：/releases/<slug>/<filename>
location ^~ /releases/ {
    alias /srv/zaiyinwen/releases/;
    default_type application/octet-stream;
    add_header Content-Disposition "attachment";
    add_header Cache-Control "no-cache";
}

# 通用软件在线更新静态目录：/updates/<slug>/
location ^~ /updates/ {
    alias /srv/zaiyinwen/updates/;
    default_type application/octet-stream;
    add_header Cache-Control "no-cache";
}
```

## 2. 在线更新清单与包命名

- 服务器目录：`/srv/zaiyinwen/updates/zhiyue/`
- 公网根地址：`https://zaiyinwen.com/updates/zhiyue/`
- 平台清单文件（固定文件名，上传时最后原子替换）：
  - macOS Apple Silicon：`https://zaiyinwen.com/updates/zhiyue/darwin-arm64.json`
  - macOS Intel：`https://zaiyinwen.com/updates/zhiyue/darwin-x86_64.json`
  - Windows 64 位：`https://zaiyinwen.com/updates/zhiyue/windows-x86_64.json`
- 带版本号更新包文件名（与清单 `url` 一致，防缓存串包）：
  - macOS Apple Silicon：`zhiyue-<版本>-macos-arm64.dmg`
  - macOS Intel：`zhiyue-<版本>-macos-x86_64.dmg`
  - Windows 64 位：`zhiyue-<版本>-windows-x64-setup.exe`

### 清单 JSON 格式

```json
{
  "version": "0.2.4",
  "build": 12,
  "notes": "新增在音闻官网在线检查与一键更新功能",
  "pub_date": "2026-12-28T04:00:00.000Z",
  "url": "https://zaiyinwen.com/updates/zhiyue/zhiyue-0.2.4-macos-arm64.dmg",
  "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  "size": 4200000,
  "download_page": "https://zaiyinwen.com/apps/zhiyue/"
}
```

字段约束：
- `version`（必填）：语义版本号，不带 `v` 前缀（如 `"0.2.4"`）；客户端解析时也兼容前导 `v` / `V`。
- `build`（可选整数）：构建号（仅作元信息展示，版本新旧比较只看 `version` 语义版本）。
- `notes`（可选字符串）：本版更新说明（展示在更新提示框，过长截断至 800 字）。
- `pub_date`（可选字符串）：ISO-8601 发布时间。
- `url`（必填）：更新包完整 HTTPS 地址，主机必须为 `zaiyinwen.com`，路径必须位于 `/updates/zhiyue/` 下且非目录、不含 `..` 路径穿越。
- `sha256`（必填）：64 位小写十六进制 SHA-256，客户端下载完后强制校验。
- `size`（可选整数）：安装包字节数。
- `download_page`（可选字符串）：官网下载页地址（默认 `https://zaiyinwen.com/apps/zhiyue/`）。

## 3. 客户端行为红线（Mac & Windows 统一）

- **触发时机**：
  1. 启动后 3 秒后台静默检查一次：已是最新或网络失败完全静默不打扰；仅发现更高版本时在窗口顶部温和提示（不弹窗强制）。
  2. 手动检查入口：
     - macOS：菜单栏「指月 → 检查更新…」以及工具栏外观菜单底部「检查更新…」；
     - Windows：顶栏外观菜单底部「检查更新…」。
- **主机白名单**：仅允许 HTTPS 访问 `zaiyinwen.com`（含重定向守卫，拦截任意非 `zaiyinwen.com` 跳转）。
- **网络策略**：强制直连 `zaiyinwen.com`（明确禁用系统代理）。
- **安全校验与安装**：
  - **macOS**：强制校验 `sha256` + `codesign --verify --deep --strict` + 签名 Team ID `MZ9KV92QM2` + Apple 公证 `spctl --assess --type execute`。更新前确认无未保存文稿；确认后由脱钩 `/bin/sh` 脚本等待旧进程退出 → 备份旧 `/Applications/Zhiyue.app` → `ditto` 放入新版（失败自动回滚并重开旧版）→ 刷新 LaunchServices 与 Quick Look (`qlmanage -r`) → 拉起新版。
  - **Windows**：流式下载并实时回报进度，强制校验 `sha256`，通过后释放单实例互斥锁、拉起下载好的 Inno Setup 安装程序覆盖安装并退出旧进程。

## 4. 三阶段原子上传（防半成品暴露）

- 目标主机默认 `DEPLOY_HOST=root@47.101.149.240`。
- 上传顺序（单文件均走 `.upload-<sha12>` 临时文件 → 远端 `sha256sum --check` → `chmod 644` → `mv -f`）：
  1. 固定直链安装包（`/srv/zaiyinwen/releases/zhiyue/zhiyue-<平台>.<ext>`）；
  2. 带版本号更新包（`/srv/zaiyinwen/updates/zhiyue/zhiyue-<版本>-<平台>.<ext>`）；
  3. **最后**原子写入并替换平台清单（`darwin-arm64.json`、`darwin-x86_64.json`、`windows-x86_64.json`）；
  4. 公网自检：核对线上清单与安装包字节数一致。
- 脚本命令：
  - macOS（默认读 `project.yml` 的版本与构建号，支持 `~/Documents/安装包/指月/<版本>/` 或 `dist/`）：
    ```bash
    node scripts/upload-mac.mjs --notes "更新说明" --dry-run
    node scripts/upload-mac.mjs --notes "更新说明"
    ```
  - Windows（从 GitHub Actions 下载 `Zhiyue-Windows-x64` 产物到本地目录后运行）：
    ```bash
    node scripts/upload-windows.mjs --notes "更新说明" --dry-run
    node scripts/upload-windows.mjs --notes "更新说明"
    ```
