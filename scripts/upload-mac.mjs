#!/usr/bin/env node
// 指月（Zhiyue）Mac 双架构（arm64 / x86_64）在音闻官网原子上传脚本（零第三方依赖）。
// 严格遵循 docs/update-contract.md 的三阶段原子顺序：
//   1. 固定下载页文件发到 OSS software/zhiyue/latest/zhiyue-macos-<arch>.dmg
//   2. 带版本号更新包发到 OSS software/zhiyue/zhiyue-<版本>-macos-<arch>.dmg
//   3. 最后原子替换 darwin-<arch>.json（清单一换，客户端即发现新版）
//   4. 从公网校验清单内容与安装包大小
// 安装包放 OSS（下载不走网站服务器）：先传到服务器临时目录，由服务器上的 zy-publish 核对 SHA-256、经内网发到 OSS；清单仍放网站。
// remotePath 以 oss: 开头的是 OSS 上的位置。规范见 zaiyinwen 仓库 docs/software-distribution.md。

import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export const DEFAULT_HOST = 'root@47.101.149.240';
export const REMOTE_DOWNLOAD_DIR = 'oss:zhiyue/latest';
export const REMOTE_PACKAGE_DIR = 'oss:zhiyue';
export const REMOTE_UPDATE_DIR = '/srv/zaiyinwen/updates/zhiyue';
export const PUBLIC_DOWNLOAD_BASE_URL = 'https://zaiyinwen.com/releases/zhiyue/';
export const PUBLIC_PACKAGE_BASE_URL = 'https://zaiyinwen.oss-cn-shanghai.aliyuncs.com/software/zhiyue/';
export const PUBLIC_UPDATE_BASE_URL = 'https://zaiyinwen.com/updates/zhiyue/';
export const DOWNLOAD_PAGE_URL = 'https://zaiyinwen.com/apps/zhiyue/';
export const ALL_ARCHS = ['arm64', 'x86_64'];

const HOST_PATTERN = /^[a-zA-Z0-9_.-]+@[a-zA-Z0-9.-]+$/;
const SHA256_PATTERN = /^[a-f0-9]{64}$/;
const VERSION_PATTERN = /^[0-9A-Za-z._+-]+$/;
const SSH_COMMON_OPTS = ['-o', 'BatchMode=yes', '-o', 'ServerAliveInterval=10', '-o', 'ServerAliveCountMax=3'];

/** 从 project.yml 读取 MARKETING_VERSION 与 CURRENT_PROJECT_VERSION */
export function parseProjectMeta(projectYmlContent) {
  const versionMatch = projectYmlContent.match(/MARKETING_VERSION:\s*"([^"]+)"/);
  const buildMatch = projectYmlContent.match(/CURRENT_PROJECT_VERSION:\s*"([^"]+)"/);
  if (!versionMatch) {
    throw new Error('无法从 project.yml 读取 MARKETING_VERSION。');
  }
  const version = validateVersion(versionMatch[1]);
  const build = buildMatch ? Number.parseInt(buildMatch[1], 10) : null;
  return {
    version,
    build: Number.isInteger(build) && build > 0 ? build : null,
  };
}

/** 校验并规范化版本号（去除前导 v/V，禁止空白与路径穿越） */
export function validateVersion(rawVersion) {
  const trimmed = String(rawVersion ?? '').trim().replace(/^[vV]/, '');
  if (!trimmed || !VERSION_PATTERN.test(trimmed) || trimmed.includes('..')) {
    throw new Error(`版本号格式无效：${rawVersion}`);
  }
  return trimmed;
}

/** 校验 DEPLOY_HOST 格式（user@host） */
export function validateHost(host) {
  const value = String(host ?? '').trim();
  if (!HOST_PATTERN.test(value)) {
    throw new Error(`DEPLOY_HOST 格式应为 user@host，当前为：${host}`);
  }
  return value;
}

/** 校验 64 位小写十六进制 SHA-256 */
export function validateSHA256(sha256) {
  const value = String(sha256 ?? '').trim();
  if (!SHA256_PATTERN.test(value)) {
    throw new Error(`SHA-256 必须为 64 位小写十六进制字符串，当前为：${sha256}`);
  }
  return value;
}

/** 解析 SHA256SUMS.txt（支持 `<hash>  <file>` 与 `<hash> *<file>` 两种格式） */
export function parseSHA256Sums(content) {
  const result = {};
  for (const rawLine of String(content ?? '').split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const match = line.match(/^([a-fA-F0-9]{64})[ \t]+\*?(.+)$/);
    if (!match) continue;
    const hash = match[1].toLowerCase();
    let fileName = match[2].trim();
    if (fileName.startsWith('./')) {
      fileName = fileName.slice(2);
    }
    if (!fileName) continue;
    result[fileName] = hash;
  }
  return result;
}

/** 计算本地文件 SHA-256（小写十六进制） */
export function computeFileSHA256(filePath) {
  return validateSHA256(createHash('sha256').update(readFileSync(filePath)).digest('hex'));
}

/** 解析命令行参数 */
export function parseArgs(argv, env = process.env) {
  const opts = {
    version: null,
    build: null,
    notes: '',
    dir: null,
    arch: null,
    host: env.DEPLOY_HOST ?? DEFAULT_HOST,
    dryRun: false,
    skipVerify: false,
    help: false,
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--dry-run') {
      opts.dryRun = true;
    } else if (arg === '--skip-verify') {
      opts.skipVerify = true;
    } else if (arg === '-h' || arg === '--help') {
      opts.help = true;
    } else if (
      arg === '--version' ||
      arg === '--build' ||
      arg === '--notes' ||
      arg === '--dir' ||
      arg === '--arch' ||
      arg === '--host'
    ) {
      const value = argv[i + 1];
      if (value === undefined) {
        throw new Error(`参数 ${arg} 缺少取值。`);
      }
      i += 1;
      if (arg === '--version') opts.version = value;
      else if (arg === '--build') opts.build = Number.parseInt(value, 10);
      else if (arg === '--notes') opts.notes = value;
      else if (arg === '--dir') opts.dir = value;
      else if (arg === '--arch') opts.arch = value;
      else if (arg === '--host') opts.host = value;
    } else {
      throw new Error(`未知参数：${arg}`);
    }
  }
  return opts;
}

/** 核对单个架构的本地 DMG（若目录存在 SHA256SUMS.txt 则严格比对） */
export function verifyLocalMacArtifact({
  dir,
  version,
  arch,
  expectedSums = null,
  computeSha256 = computeFileSHA256,
}) {
  if (!ALL_ARCHS.includes(arch)) {
    throw new Error(`不支持的架构：${arch}（仅支持 ${ALL_ARCHS.join(', ')}）`);
  }
  const cleanVersion = validateVersion(version);
  const candidates = [
    `Zhiyue-${cleanVersion}-${arch}.dmg`,
    `zhiyue-${cleanVersion}-macos-${arch}.dmg`,
  ];
  let localFile = null;
  let localFileName = null;
  for (const name of candidates) {
    const candidate = join(dir, name);
    if (existsSync(candidate)) {
      localFile = candidate;
      localFileName = name;
      break;
    }
  }
  if (!localFile) {
    throw new Error(`在 ${dir} 中找不到指月 ${cleanVersion} (${arch}) 的 DMG 安装包（期望 ${candidates[0]}）。`);
  }

  let sums = expectedSums;
  if (!sums) {
    const sumsPath = join(dir, 'SHA256SUMS.txt');
    if (existsSync(sumsPath)) {
      sums = parseSHA256Sums(readFileSync(sumsPath, 'utf8'));
    }
  }

  const actualHash = validateSHA256(computeSha256(localFile));
  if (sums && sums[localFileName]) {
    const expectedHash = validateSHA256(sums[localFileName]);
    if (actualHash !== expectedHash) {
      throw new Error(
        `${localFileName} SHA-256 与 SHA256SUMS.txt 不一致：实际 ${actualHash}，期望 ${expectedHash}`,
      );
    }
  }

  const size = statSync(localFile).size;
  if (size <= 0) {
    throw new Error(`安装包为空文件：${localFile}`);
  }

  const fixedFileName = `zhiyue-macos-${arch}.dmg`;
  const versionedFileName = `zhiyue-${cleanVersion}-macos-${arch}.dmg`;
  const manifestFileName = `darwin-${arch}.json`;
  return {
    arch,
    version: cleanVersion,
    localFile,
    localFileName,
    fixedFileName,
    fixedRemotePath: `${REMOTE_DOWNLOAD_DIR}/${fixedFileName}`,
    fixedPublicUrl: `${PUBLIC_DOWNLOAD_BASE_URL}${fixedFileName}`,
    versionedFileName,
    versionedRemotePath: `${REMOTE_PACKAGE_DIR}/${versionedFileName}`,
    versionedPublicUrl: `${PUBLIC_PACKAGE_BASE_URL}${versionedFileName}`,
    manifestFileName,
    manifestRemotePath: `${REMOTE_UPDATE_DIR}/${manifestFileName}`,
    manifestPublicUrl: `${PUBLIC_UPDATE_BASE_URL}${manifestFileName}`,
    sha256: actualHash,
    size,
  };
}

/** 构造在线更新清单对象（符合 docs/update-contract.md） */
export function buildManifest({ version, build = null, notes = '', pubDate, url, sha256, size }) {
  const cleanVersion = validateVersion(version);
  const cleanSha = validateSHA256(sha256);
  const manifest = {
    version: cleanVersion,
    notes: String(notes ?? '').trim(),
    pub_date: pubDate ?? new Date().toISOString(),
    url,
    sha256: cleanSha,
    size,
    download_page: DOWNLOAD_PAGE_URL,
  };
  if (Number.isInteger(build) && build > 0) {
    manifest.build = build;
  }
  return manifest;
}

/** 临时文件位置：发 OSS 的先放服务器上传目录，清单放目标文件旁边 */
export function buildTempPath(remotePath, sha256) {
  const short = validateSHA256(sha256).slice(0, 12);
  return remotePath.startsWith('oss:')
    ? `/srv/zaiyinwen/upload/${short}-${remotePath.split('/').pop()}`
    : `${remotePath}.upload-${short}`;
}

/** 生成单文件的远端校核与落位（或发布到 OSS）命令 */
export function buildRemoteSwapCommand({ sha256, tempPath, remotePath }) {
  const cleanSha = validateSHA256(sha256);
  if (remotePath.startsWith('oss:')) {
    return `zy-publish '${tempPath}' ${cleanSha} '${remotePath.slice(4)}'`;
  }
  return [
    `printf '%s  %s\\n' '${cleanSha}' '${tempPath}' | sha256sum --check --status`,
    `chmod 644 '${tempPath}'`,
    `mv -f '${tempPath}' '${remotePath}'`,
  ].join(' && ');
}

function runRemote(host, script) {
  execFileSync('ssh', [...SSH_COMMON_OPTS, host, 'sh -s'], {
    input: `${script}\n`,
    stdio: ['pipe', 'inherit', 'inherit'],
  });
}

export function uploadAtomicFile(host, localPath, remoteFinalPath, sha256, dryRun) {
  const tempPath = buildTempPath(remoteFinalPath, sha256);
  const swap = buildRemoteSwapCommand({ sha256, tempPath, remotePath: remoteFinalPath });
  if (dryRun) {
    console.log(`[dry-run] scp ${localPath} -> ${host}:${tempPath}`);
    console.log(`[dry-run] ssh ${host} "${swap}"`);
    return;
  }
  execFileSync('scp', ['-q', ...SSH_COMMON_OPTS, `./${basename(localPath)}`, `${host}:${tempPath}`], {
    cwd: dirname(localPath),
    stdio: 'inherit',
  });
  runRemote(host, swap);
}

/** 上传后从公网核对：清单一致且固定直链与更新包大小匹配 */
export async function verifyPublicMac(artifact, manifest, fetchImpl = fetch) {
  const manifestResp = await fetchImpl(artifact.manifestPublicUrl, { cache: 'no-store' });
  if (!manifestResp.ok) {
    throw new Error(`公网读取清单失败（HTTP ${manifestResp.status}）：${artifact.manifestPublicUrl}`);
  }
  const live = await manifestResp.json();
  if (live.version !== manifest.version || live.sha256 !== manifest.sha256) {
    throw new Error(`公网清单与刚上传的内容不一致：${artifact.manifestPublicUrl}`);
  }
  for (const url of [artifact.fixedPublicUrl, artifact.versionedPublicUrl]) {
    const head = await fetchImpl(url, { method: 'HEAD', cache: 'no-store' });
    const length = Number(head.headers.get('content-length'));
    if (!head.ok || length !== artifact.size) {
      throw new Error(`公网安装包校验失败（HTTP ${head.status}，${length} 字节，期望 ${artifact.size}）：${url}`);
    }
  }
}

function resolveDefaultDir(repoRoot, version) {
  const archiveDir = join(homedir(), 'Documents', '安装包', '指月', version);
  if (existsSync(archiveDir)) return archiveDir;
  return join(repoRoot, 'dist');
}

function printHelp() {
  console.log(`用法：
  node scripts/upload-mac.mjs --notes "<更新说明>" [选项]

选项：
  --version <ver>   默认读取 project.yml 的 MARKETING_VERSION
  --build <num>     默认读取 project.yml 的 CURRENT_PROJECT_VERSION
  --arch <arch>     仅上传单架构（arm64 或 x86_64）；默认同时上传双架构
  --dir <path>      安装包目录（默认 ~/Documents/安装包/指月/<版本>/，不存在时回退 dist/）
  --host <u@h>      目标主机（默认环境变量 DEPLOY_HOST 或 ${DEFAULT_HOST}）
  --dry-run         仅核对本地包并打印上传计划，不连接服务器
  --skip-verify     跳过上传后的公网核对

三阶段原子上传顺序：
  1. 固定直链：${REMOTE_DOWNLOAD_DIR}/zhiyue-macos-<arch>.dmg
  2. 版本更新包：${REMOTE_PACKAGE_DIR}/zhiyue-<版本>-macos-<arch>.dmg
  3. 平台清单：${REMOTE_UPDATE_DIR}/darwin-<arch>.json（最后原子替换）
`);
}

async function main(argv = process.argv.slice(2)) {
  const opts = parseArgs(argv);
  if (opts.help) {
    printHelp();
    return;
  }

  const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
  const meta = parseProjectMeta(readFileSync(join(repoRoot, 'project.yml'), 'utf8'));
  const version = opts.version ? validateVersion(opts.version) : meta.version;
  const build = opts.build !== null ? opts.build : meta.build;
  if (build !== null && !(Number.isInteger(build) && build > 0)) {
    throw new Error('--build 必须为正整数。');
  }
  if (!opts.notes.trim() && !opts.dryRun) {
    throw new Error('请通过 --notes 提供更新说明，将展示在客户端更新提示框中。');
  }

  const host = validateHost(opts.host);
  const dir = opts.dir ? resolve(opts.dir) : resolveDefaultDir(repoRoot, version);
  const archs = opts.arch ? [opts.arch] : ALL_ARCHS;

  const artifacts = archs.map((arch) => verifyLocalMacArtifact({ dir, version, arch }));
  for (const item of artifacts) {
    console.log(`本地校验通过 [${item.arch}]：${item.localFileName} (${item.size} bytes, sha256=${item.sha256})`);
  }

  const mkdirCmd = `mkdir -p '${REMOTE_UPDATE_DIR}'`;
  if (opts.dryRun) {
    console.log(`[dry-run] ssh ${host} "${mkdirCmd}"`);
  } else {
    runRemote(host, mkdirCmd);
  }

  const pubDate = new Date().toISOString();
  const tmpDir = mkdtempSync(join(tmpdir(), 'zhiyue-upload-mac-'));
  try {
    const manifestPairs = [];
    for (const item of artifacts) {
      // 阶段 1：固定下载直链
      console.log(`[1/3][${item.arch}] 上传固定直链 ${item.fixedFileName} -> ${item.fixedRemotePath}`);
      uploadAtomicFile(host, item.localFile, item.fixedRemotePath, item.sha256, opts.dryRun);

      // 阶段 2：带版本号更新包
      console.log(`[2/3][${item.arch}] 上传更新包 ${item.versionedFileName} -> ${item.versionedRemotePath}`);
      uploadAtomicFile(host, item.localFile, item.versionedRemotePath, item.sha256, opts.dryRun);

      const manifest = buildManifest({
        version,
        build,
        notes: opts.notes,
        pubDate,
        url: item.versionedPublicUrl,
        sha256: item.sha256,
        size: item.size,
      });
      const localManifest = join(tmpDir, item.manifestFileName);
      writeFileSync(localManifest, `${JSON.stringify(manifest, null, 2)}\n`, 'utf8');
      const manifestSha = computeFileSHA256(localManifest);

      // 阶段 3：最后原子替换平台清单
      console.log(`[3/3][${item.arch}] 原子替换清单 ${item.manifestFileName} -> ${item.manifestRemotePath}`);
      uploadAtomicFile(host, localManifest, item.manifestRemotePath, manifestSha, opts.dryRun);
      manifestPairs.push({ item, manifest });
    }

    if (opts.dryRun) {
      console.log('预演完成（未连接服务器）。');
      return;
    }

    if (!opts.skipVerify) {
      for (const { item, manifest } of manifestPairs) {
        await verifyPublicMac(item, manifest);
      }
      console.log(`公网校验通过！下载页：${DOWNLOAD_PAGE_URL}`);
    }
  } finally {
    rmSync(tmpDir, { recursive: true, force: true });
  }
}

const isEntry = process.argv[1] && resolve(process.argv[1]) === resolve(fileURLToPath(import.meta.url));
if (isEntry) {
  main().catch((err) => {
    console.error(`错误：${err.message}`);
    process.exit(1);
  });
}
