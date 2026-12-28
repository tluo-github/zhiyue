#!/usr/bin/env node
// 指月（Zhiyue）Windows（x64 NSIS）在音闻官网原子上传脚本（零第三方依赖）。
// 在 Mac 上运行：先从 GitHub Actions 下载 Zhiyue-Windows-x64 产物到本地目录。
// 严格遵循 docs/update-contract.md 的三阶段原子顺序：
//   1. 固定下载页文件：OSS software/zhiyue/latest/zhiyue-windows-x64-setup.exe
//   2. 带版本号更新包：OSS software/zhiyue/zhiyue-<版本>-windows-x64-setup.exe
//   3. 最后原子替换平台清单：/srv/zaiyinwen/updates/zhiyue/windows-x86_64.json

import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  DEFAULT_HOST,
  DOWNLOAD_PAGE_URL,
  PUBLIC_DOWNLOAD_BASE_URL,
  PUBLIC_PACKAGE_BASE_URL,
  PUBLIC_UPDATE_BASE_URL,
  REMOTE_DOWNLOAD_DIR,
  REMOTE_PACKAGE_DIR,
  REMOTE_UPDATE_DIR,
  buildManifest,
  buildRemoteSwapCommand,
  buildTempPath,
  computeFileSHA256,
  parseSHA256Sums,
  uploadAtomicFile,
  validateHost,
  validateSHA256,
  validateVersion,
} from './upload-mac.mjs';

export const FIXED_WIN_NAME = 'zhiyue-windows-x64-setup.exe';
export const WIN_MANIFEST_NAME = 'windows-x86_64.json';

const SSH_COMMON_OPTS = ['-o', 'BatchMode=yes', '-o', 'ServerAliveInterval=10', '-o', 'ServerAliveCountMax=3'];

/** 从 windows/Zhiyue.csproj 读取版本号 */
export function parseCsprojVersion(xmlContent) {
  const match = String(xmlContent ?? '').match(/<Version>([^<]+)<\/Version>/);
  if (!match) {
    throw new Error('无法从 windows/Zhiyue.csproj 读取 <Version>。');
  }
  return validateVersion(match[1]);
}

/** 解析命令行参数 */
export function parseWinArgs(argv, env = process.env) {
  const opts = {
    version: null,
    build: null,
    notes: '',
    dir: null,
    file: null,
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
      arg === '--file' ||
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
      else if (arg === '--file') opts.file = value;
      else if (arg === '--host') opts.host = value;
    } else {
      throw new Error(`未知参数：${arg}`);
    }
  }
  return opts;
}

/** 核对本地 Windows NSIS 安装包（若目录存在 SHA256SUMS.txt 则严格比对） */
export function verifyLocalWinArtifact({
  dir,
  version,
  filePath = null,
  expectedSums = null,
  computeSha256 = computeFileSHA256,
}) {
  const cleanVersion = validateVersion(version);
  let localFile = filePath;
  let localFileName = null;

  if (!localFile) {
    const candidates = [
      `Zhiyue_${cleanVersion}_x64-setup.exe`,
      `zhiyue-${cleanVersion}-windows-x64-setup.exe`,
      `Zhiyue-${cleanVersion}-x64-setup.exe`,
    ];
    for (const name of candidates) {
      const candidate = join(dir, name);
      if (existsSync(candidate)) {
        localFile = candidate;
        localFileName = name;
        break;
      }
    }
    if (!localFile) {
      throw new Error(`在 ${dir} 中找不到指月 ${cleanVersion} 的 Windows NSIS 安装包（期望 ${candidates[0]}）。`);
    }
  } else {
    if (!existsSync(localFile)) {
      throw new Error(`找不到指定安装包：${localFile}`);
    }
    localFileName = basename(localFile);
  }

  let sums = expectedSums;
  if (!sums) {
    const sumsDir = dir ?? dirname(localFile);
    const sumsPath = join(sumsDir, 'SHA256SUMS.txt');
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

  const versionedFileName = `zhiyue-${cleanVersion}-windows-x64-setup.exe`;
  return {
    version: cleanVersion,
    localFile,
    localFileName,
    fixedFileName: FIXED_WIN_NAME,
    fixedRemotePath: `${REMOTE_DOWNLOAD_DIR}/${FIXED_WIN_NAME}`,
    fixedPublicUrl: `${PUBLIC_DOWNLOAD_BASE_URL}${FIXED_WIN_NAME}`,
    versionedFileName,
    versionedRemotePath: `${REMOTE_PACKAGE_DIR}/${versionedFileName}`,
    versionedPublicUrl: `${PUBLIC_PACKAGE_BASE_URL}${versionedFileName}`,
    manifestFileName: WIN_MANIFEST_NAME,
    manifestRemotePath: `${REMOTE_UPDATE_DIR}/${WIN_MANIFEST_NAME}`,
    manifestPublicUrl: `${PUBLIC_UPDATE_BASE_URL}${WIN_MANIFEST_NAME}`,
    sha256: actualHash,
    size,
  };
}

/** 构造三阶段上传计划（清单永远排最后） */
export function buildWindowsPlan({ host, artifact, manifestFile, manifestSha256 }) {
  const step = (stage, file, sha256, remotePath, publicUrl) => {
    const tempPath = buildTempPath(remotePath, sha256);
    return {
      stage,
      file,
      sha256,
      remotePath,
      tempPath,
      publicUrl,
      swap: buildRemoteSwapCommand({ sha256, tempPath, remotePath }),
    };
  };
  return {
    host: validateHost(host),
    mkdir: `mkdir -p '${REMOTE_UPDATE_DIR}'`,
    steps: [
      step(1, artifact.localFile, artifact.sha256, artifact.fixedRemotePath, artifact.fixedPublicUrl),
      step(2, artifact.localFile, artifact.sha256, artifact.versionedRemotePath, artifact.versionedPublicUrl),
      step(3, manifestFile, manifestSha256, artifact.manifestRemotePath, artifact.manifestPublicUrl),
    ],
  };
}

export async function verifyPublicWindows(artifact, manifest, fetchImpl = fetch) {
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

function resolveDefaultWinDir(version) {
  const sub = join(homedir(), 'Documents', '安装包', '指月', version, 'windows');
  if (existsSync(sub)) return sub;
  return join(homedir(), 'Documents', '安装包', '指月', version);
}

function printHelp() {
  console.log(`用法：
  node scripts/upload-windows.mjs --notes "<更新说明>" [选项]

选项：
  --version <ver>   默认读取 windows/Zhiyue.csproj 的 <Version>
  --build <num>     构建号（可选正整数）
  --dir <path>      安装包目录（默认 ~/Documents/安装包/指月/<版本>/windows）
  --file <path>     直接指定 NSIS setup.exe 文件路径
  --host <u@h>      目标主机（默认环境变量 DEPLOY_HOST 或 ${DEFAULT_HOST}）
  --dry-run         仅核对本地包并打印上传计划，不连接服务器
  --skip-verify     跳过上传后的公网核对

三阶段原子上传顺序：
  1. 固定直链：${REMOTE_DOWNLOAD_DIR}/${FIXED_WIN_NAME}
  2. 版本更新包：${REMOTE_PACKAGE_DIR}/zhiyue-<版本>-windows-x64-setup.exe
  3. 平台清单：${REMOTE_UPDATE_DIR}/${WIN_MANIFEST_NAME}（最后原子替换）
`);
}

async function main(argv = process.argv.slice(2)) {
  const opts = parseWinArgs(argv);
  if (opts.help) {
    printHelp();
    return;
  }
  if (opts.build !== null && !(Number.isInteger(opts.build) && opts.build > 0)) {
    throw new Error('--build 必须为正整数。');
  }
  if (!opts.notes.trim() && !opts.dryRun) {
    throw new Error('请通过 --notes 提供更新说明，将展示在客户端更新提示框中。');
  }

  const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
  const version = opts.version
    ? validateVersion(opts.version)
    : parseCsprojVersion(readFileSync(join(repoRoot, 'windows', 'Zhiyue.csproj'), 'utf8'));
  const host = validateHost(opts.host);
  const dir = opts.dir ? resolve(opts.dir) : resolveDefaultWinDir(version);
  const filePath = opts.file ? resolve(opts.file) : null;
  const artifact = verifyLocalWinArtifact({ dir, version, filePath });

  console.log(`本地校验通过 [windows-x64]：${artifact.localFileName} (${artifact.size} bytes, sha256=${artifact.sha256})`);

  const manifest = buildManifest({
    version,
    build: opts.build,
    notes: opts.notes,
    pubDate: new Date().toISOString(),
    url: artifact.versionedPublicUrl,
    sha256: artifact.sha256,
    size: artifact.size,
  });

  const tmpDir = mkdtempSync(join(tmpdir(), 'zhiyue-upload-win-'));
  try {
    const manifestFile = join(tmpDir, WIN_MANIFEST_NAME);
    writeFileSync(manifestFile, `${JSON.stringify(manifest, null, 2)}\n`, 'utf8');
    const manifestSha = computeFileSHA256(manifestFile);
    const plan = buildWindowsPlan({ host, artifact, manifestFile, manifestSha256: manifestSha });

    if (opts.dryRun) {
      console.log(`[dry-run] ssh ${host} "${plan.mkdir}"`);
      for (const s of plan.steps) {
        console.log(`[${s.stage}/3][dry-run] ${basename(s.file)} -> ${s.remotePath}\n      ${s.publicUrl}`);
      }
      console.log(`清单预览：\n${JSON.stringify(manifest, null, 2)}`);
      console.log('预演完成（未连接服务器）。');
      return;
    }

    execFileSync('ssh', [...SSH_COMMON_OPTS, host, 'sh -s'], {
      input: `${plan.mkdir}\n`,
      stdio: ['pipe', 'inherit', 'inherit'],
    });
    for (const s of plan.steps) {
      console.log(`[${s.stage}/3] 上传 ${basename(s.file)} -> ${s.remotePath}`);
      uploadAtomicFile(host, s.file, s.remotePath, s.sha256, false);
    }

    if (!opts.skipVerify) {
      await verifyPublicWindows(artifact, manifest);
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
