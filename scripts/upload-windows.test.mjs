import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

import {
  PUBLIC_DOWNLOAD_BASE_URL,
  PUBLIC_PACKAGE_BASE_URL,
  REMOTE_DOWNLOAD_DIR,
  REMOTE_PACKAGE_DIR,
  REMOTE_UPDATE_DIR,
  computeFileSHA256,
} from './upload-mac.mjs';
import {
  FIXED_WIN_NAME,
  WIN_MANIFEST_NAME,
  buildWindowsPlan,
  parseCsprojVersion,
  parseWinArgs,
  verifyLocalWinArtifact,
} from './upload-windows.mjs';

test('Zhiyue.csproj 版本解析与参数解析', () => {
  assert.equal(parseCsprojVersion('<Project><PropertyGroup><Version>0.3.1</Version></PropertyGroup></Project>'), '0.3.1');
  assert.throws(() => parseCsprojVersion('<Project></Project>'));

  const opts = parseWinArgs(['--version', '0.3.1', '--build', '12', '--notes', 'Windows 更新', '--dry-run']);
  assert.equal(opts.version, '0.3.1');
  assert.equal(opts.build, 12);
  assert.equal(opts.notes, 'Windows 更新');
  assert.equal(opts.dryRun, true);
});

test('Windows NSIS 安装包校验与三阶段原子计划', () => {
  const dir = mkdtempSync(join(tmpdir(), 'zhiyue-win-upload-test-'));
  try {
    const exePath = join(dir, 'Zhiyue_0.2.4_x64-setup.exe');
    writeFileSync(exePath, 'fake-nsis-installer-bytes');
    const hash = computeFileSHA256(exePath);
    writeFileSync(join(dir, 'SHA256SUMS.txt'), `${hash}  Zhiyue_0.2.4_x64-setup.exe\n`, 'utf8');

    const artifact = verifyLocalWinArtifact({ dir, version: '0.2.4' });
    assert.equal(artifact.fixedRemotePath, `${REMOTE_DOWNLOAD_DIR}/${FIXED_WIN_NAME}`);
    assert.equal(artifact.fixedPublicUrl, `${PUBLIC_DOWNLOAD_BASE_URL}${FIXED_WIN_NAME}`);
    assert.equal(artifact.versionedRemotePath, `${REMOTE_PACKAGE_DIR}/zhiyue-0.2.4-windows-x64-setup.exe`);
    assert.equal(artifact.versionedPublicUrl, `${PUBLIC_PACKAGE_BASE_URL}zhiyue-0.2.4-windows-x64-setup.exe`);
    assert.equal(artifact.manifestFileName, WIN_MANIFEST_NAME);

    const manifestPath = join(dir, WIN_MANIFEST_NAME);
    writeFileSync(manifestPath, '{"version":"0.2.4"}\n', 'utf8');
    const manifestSha = computeFileSHA256(manifestPath);

    const plan = buildWindowsPlan({
      host: 'root@47.101.149.240',
      artifact,
      manifestFile: manifestPath,
      manifestSha256: manifestSha,
    });
    assert.equal(plan.steps.length, 3);
    assert.equal(plan.steps[0].remotePath, `${REMOTE_DOWNLOAD_DIR}/${FIXED_WIN_NAME}`);
    assert.equal(plan.steps[1].remotePath, `${REMOTE_PACKAGE_DIR}/zhiyue-0.2.4-windows-x64-setup.exe`);
    assert.equal(plan.steps[2].remotePath, `${REMOTE_UPDATE_DIR}/${WIN_MANIFEST_NAME}`);

    writeFileSync(exePath, 'tampered-exe');
    assert.throws(() => verifyLocalWinArtifact({ dir, version: '0.2.4' }), /不一致/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
