import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

import {
  DOWNLOAD_PAGE_URL,
  PUBLIC_DOWNLOAD_BASE_URL,
  PUBLIC_PACKAGE_BASE_URL,
  REMOTE_DOWNLOAD_DIR,
  REMOTE_PACKAGE_DIR,
  buildManifest,
  buildRemoteSwapCommand,
  computeFileSHA256,
  parseArgs,
  parseProjectMeta,
  parseSHA256Sums,
  validateHost,
  validateSHA256,
  validateVersion,
  verifyLocalMacArtifact,
} from './upload-mac.mjs';

test('project.yml 元数据解析与基本校验', () => {
  const meta = parseProjectMeta(`
settings:
  base:
    MARKETING_VERSION: "0.2.4"
    CURRENT_PROJECT_VERSION: "12"
`);
  assert.equal(meta.version, '0.2.4');
  assert.equal(meta.build, 12);

  assert.equal(validateVersion('v0.2.4'), '0.2.4');
  assert.throws(() => validateVersion('../0.2.4'));
  assert.equal(validateHost('root@47.101.149.240'), 'root@47.101.149.240');
  assert.throws(() => validateHost('root@host;id'));

  const validHash = '0123456789abcdef'.repeat(4);
  assert.equal(validateSHA256(validHash), validHash);
  assert.throws(() => validateSHA256(validHash.toUpperCase()));
});

test('校验本地双架构 DMG 与 SHA256SUMS.txt 篡改拦截', () => {
  const dir = mkdtempSync(join(tmpdir(), 'zhiyue-mac-upload-test-'));
  try {
    const armDmg = join(dir, 'Zhiyue-0.2.4-arm64.dmg');
    const intelDmg = join(dir, 'Zhiyue-0.2.4-x86_64.dmg');
    writeFileSync(armDmg, 'fake-arm64-dmg-data');
    writeFileSync(intelDmg, 'fake-x86_64-dmg-data');

    const armHash = computeFileSHA256(armDmg);
    const intelHash = computeFileSHA256(intelDmg);
    writeFileSync(
      join(dir, 'SHA256SUMS.txt'),
      `${armHash}  Zhiyue-0.2.4-arm64.dmg\n${intelHash}  ./Zhiyue-0.2.4-x86_64.dmg\n`,
      'utf8',
    );

    const parsed = parseSHA256Sums(`${intelHash}  ./Zhiyue-0.2.4-x86_64.dmg\n`);
    assert.equal(parsed['Zhiyue-0.2.4-x86_64.dmg'], intelHash);

    const arm = verifyLocalMacArtifact({ dir, version: '0.2.4', arch: 'arm64' });
    assert.equal(arm.fixedRemotePath, `${REMOTE_DOWNLOAD_DIR}/zhiyue-macos-arm64.dmg`);
    assert.equal(arm.fixedPublicUrl, `${PUBLIC_DOWNLOAD_BASE_URL}zhiyue-macos-arm64.dmg`);
    assert.equal(arm.versionedRemotePath, `${REMOTE_PACKAGE_DIR}/zhiyue-0.2.4-macos-arm64.dmg`);
    assert.equal(arm.versionedPublicUrl, `${PUBLIC_PACKAGE_BASE_URL}zhiyue-0.2.4-macos-arm64.dmg`);
    assert.equal(arm.manifestFileName, 'darwin-arm64.json');
    assert.equal(arm.sha256, armHash);

    const intel = verifyLocalMacArtifact({ dir, version: '0.2.4', arch: 'x86_64' });
    assert.equal(intel.manifestFileName, 'darwin-x86_64.json');
    assert.equal(intel.sha256, intelHash);

    writeFileSync(armDmg, 'tampered');
    assert.throws(() => verifyLocalMacArtifact({ dir, version: '0.2.4', arch: 'arm64' }), /不一致/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('清单构造、参数解析与远端原子落位命令', () => {
  const sha = 'a'.repeat(64);
  const manifest = buildManifest({
    version: 'v0.2.4',
    build: 12,
    notes: '支持官网在线更新',
    pubDate: '2026-12-28T04:00:00.000Z',
    url: `${PUBLIC_PACKAGE_BASE_URL}zhiyue-0.2.4-macos-arm64.dmg`,
    sha256: sha,
    size: 4200000,
  });
  assert.equal(manifest.version, '0.2.4');
  assert.equal(manifest.build, 12);
  assert.equal(manifest.download_page, DOWNLOAD_PAGE_URL);

  const opts = parseArgs(['--version', '0.2.4', '--build', '12', '--arch', 'arm64', '--notes', '测试', '--dry-run']);
  assert.equal(opts.version, '0.2.4');
  assert.equal(opts.build, 12);
  assert.equal(opts.arch, 'arm64');
  assert.equal(opts.dryRun, true);

  const cmd = buildRemoteSwapCommand({ sha256: sha, tempPath: '/tmp/a.tmp', remotePath: '/tmp/a.dmg' });
  assert.match(cmd, /sha256sum --check --status/);
  assert.match(cmd, /chmod 644/);
  assert.match(cmd, /mv -f/);

  // 安装包发到 OSS，由服务器上的 zy-publish 核对
  assert.equal(
    buildRemoteSwapCommand({ sha256: 'a'.repeat(64), tempPath: '/srv/t', remotePath: 'oss:zhiyue/zhiyue-0.2.4-macos-arm64.dmg' }),
    `zy-publish '/srv/t' ${'a'.repeat(64)} 'zhiyue/zhiyue-0.2.4-macos-arm64.dmg'`,
  );
});
