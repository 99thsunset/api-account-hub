'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const path = require('node:path');
const {
  RELEASES_API,
  WindowsUpdater,
  compareVersions,
  fetchReleases,
  isUpdateActionAllowed,
  isNsisInstalled,
  releasePageURL,
  releaseVersion,
  selectWindowsRelease,
  updateFeedURL,
  versionParts
} = require('../lib/windows-updater.cjs');

function makeRelease(version, overrides = {}) {
  const tag = overrides.tag_name ?? `windows-v${version}`;
  return {
    tag_name: tag,
    draft: false,
    prerelease: false,
    assets: [
      { name: `APIAccountHub-${version}-windows-x64.zip`, size: 5000, browser_download_url: `https://github.com/99thsunset/api-account-hub/releases/download/${tag}/APIAccountHub-${version}-windows-x64.zip` },
      { name: 'latest.yml', size: 300, browser_download_url: `https://github.com/99thsunset/api-account-hub/releases/download/${tag}/latest.yml` },
      { name: `APIAccountHub-${version}-windows-x64-setup.exe`, size: 5000, browser_download_url: `https://github.com/99thsunset/api-account-hub/releases/download/${tag}/setup.exe` }
    ],
    ...overrides
  };
}

function updaterDouble(updateVersion = '0.2.0') {
  const events = new EventEmitter();
  const calls = { feeds: [], checks: 0, downloads: 0, installs: [] };
  Object.assign(events, {
    setFeedURL: (feed) => calls.feeds.push(feed),
    checkForUpdates: async () => { calls.checks++; return { isUpdateAvailable: true, updateInfo: { version: updateVersion } }; },
    downloadUpdate: async () => { calls.downloads++; },
    quitAndInstall: (...args) => calls.installs.push(args)
  });
  return { autoUpdater: events, calls };
}

function response(status, body) {
  return { ok: status >= 200 && status < 300, status, text: async () => body };
}

test('Windows Release 筛选只选有效的新稳定版本，并排除 macOS、草稿和缺少更新元数据的发布', () => {
  const releases = [
    { tag_name: 'v9.0.0', draft: false, prerelease: false, assets: [
      { name: 'appcast.xml', size: 300, browser_download_url: 'https://github.com/99thsunset/api-account-hub/releases/download/v9.0.0/appcast.xml' },
      { name: 'APIAccountHub-9.0.0-arm64.zip', size: 5000, browser_download_url: 'https://github.com/99thsunset/api-account-hub/releases/download/v9.0.0/APIAccountHub-9.0.0-arm64.zip' }
    ] },
    makeRelease('8.0.0', { draft: true }),
    makeRelease('7.0.0', { prerelease: true }),
    makeRelease('6.5.0', { draft: undefined, prerelease: undefined }),
    makeRelease('6.0.0', { assets: [] }),
    makeRelease('0.1.0'),
    makeRelease('0.2.1'),
    makeRelease('0.2.0')
  ];

  assert.equal(selectWindowsRelease(releases, '0.1.0').tag_name, 'windows-v0.2.1');
  assert.equal(selectWindowsRelease(releases, '0.2.1'), null);
  assert.equal(selectWindowsRelease({}, '0.1.0'), null);
  assert.equal(releaseVersion(makeRelease('1.2.3')), '1.2.3');
  assert.equal(releaseVersion(makeRelease('1.2.3', { tag_name: 'v1.2.3' })), '1.2.3');
  assert.equal(releaseVersion({ tag_name: 'windows-v01.2.3' }), null);
  assert.equal(selectWindowsRelease([makeRelease('0.1.10'), makeRelease('1.2.0', { tag_name: 'v1.2.0' })], '0.1.10').tag_name, 'v1.2.0');
});

test('版本比较按数字处理并拒绝非规范 semver', () => {
  assert.deepEqual(versionParts('10.2.0'), [10, 2, 0]);
  assert.equal(versionParts('1.02.0'), null);
  assert.equal(compareVersions('0.10.0', '0.2.0'), 1);
  assert.equal(compareVersions('1.2.3', '1.2.3'), 0);
  assert.equal(compareVersions('1.2.2', '1.2.3'), -1);
  assert.throws(() => compareVersions('1.2', '1.2.0'), /版本号格式无效/);
});

test('更新源接受共用版本与历史 Windows 标签，并拒绝不规范标签', () => {
  assert.equal(updateFeedURL('windows-v0.2.0'), 'https://github.com/99thsunset/api-account-hub/releases/download/windows-v0.2.0/');
  assert.equal(updateFeedURL('v1.2.0'), 'https://github.com/99thsunset/api-account-hub/releases/download/v1.2.0/');
  for (const value of ['v01.2.0', 'windows-v01.2.0', 'windows-v999999999999999999999.2.0', 'windows-v1.2.3/../../other', 'https://evil.test/windows-v1.2.3']) {
    assert.throws(() => updateFeedURL(value), /标签无效/);
  }
});

test('便携版 Release 链接接受共用版本与历史 Windows 标签', () => {
  assert.equal(releasePageURL('windows-v0.2.0'), 'https://github.com/99thsunset/api-account-hub/releases/tag/windows-v0.2.0');
  assert.equal(releasePageURL('v1.2.0'), 'https://github.com/99thsunset/api-account-hub/releases/tag/v1.2.0');
  for (const value of ['v01.2.0', 'windows-v01.2.0', 'windows-v1.2.3/../../other', 'https://evil.test/windows-v1.2.3']) {
    assert.throws(() => releasePageURL(value), /标签无效/);
  }
});

test('GitHub Release API 使用固定端点、限制重定向和响应体大小', async () => {
  let request;
  const releases = [makeRelease('0.2.0')];
  const result = await fetchReleases(async (url, options) => {
    request = { url, options };
    return response(200, JSON.stringify(releases));
  });

  assert.deepEqual(result, releases);
  assert.equal(request.url, RELEASES_API);
  assert.equal(request.options.redirect, 'error');
  assert.equal(request.options.headers.Accept, 'application/vnd.github+json');
  assert.equal(request.options.headers['X-GitHub-Api-Version'], '2022-11-28');
  await assert.rejects(fetchReleases(async () => response(503, '')), /HTTP 503/);
  await assert.rejects(fetchReleases(async () => response(200, '{')), /列表格式无效/);
  await assert.rejects(fetchReleases(async () => response(200, 'x'.repeat(2_000_001))), /超过允许大小/);
});

test('只把 NSIS 安装目录识别为可自动更新环境', () => {
  const executable = path.join(path.resolve('test-fixtures'), 'APIAccountHub.exe');
  const checked = [];
  assert.equal(isNsisInstalled(executable, (file) => { checked.push(file); return true; }), true);
  assert.equal(checked[0], path.join(path.dirname(executable), 'Uninstall APIAccountHub.exe'));
  assert.equal(isNsisInstalled('relative/APIAccountHub.exe', () => true), false);
});

test('便携版检查可发现新版并提供对应下载页，不调用安装更新器', async () => {
  const { autoUpdater, calls } = updaterDouble();
  const updater = new WindowsUpdater({ currentVersion: '0.1.0', installed: false, autoUpdater,
    fetcher: async () => response(200, JSON.stringify([makeRelease('0.2.0')])) });

  const update = await updater.check();
  assert.equal(update.phase, 'available');
  assert.equal(update.availableVersion, '0.2.0');
  assert.equal(update.releasePage, 'https://github.com/99thsunset/api-account-hub/releases/tag/windows-v0.2.0');
  assert.equal(updater.snapshot().installed, false);
  assert.equal(calls.checks, 0);
  assert.deepEqual(calls.feeds, []);
  assert.equal(autoUpdater.autoDownload, false);
  assert.equal(autoUpdater.autoInstallOnAppQuit, false);
});

test('便携版无更新时报告最新版本，网络错误后可手动重试', async () => {
  const { autoUpdater, calls } = updaterDouble();
  let attempts = 0;
  const updater = new WindowsUpdater({ currentVersion: '0.2.0', installed: false, autoUpdater,
    fetcher: async () => {
      attempts++;
      if (attempts === 1) throw new Error('network unavailable');
      return response(200, JSON.stringify([makeRelease('0.2.0')]));
    } });

  assert.equal((await updater.check()).phase, 'error');
  assert.equal((await updater.check({ manual: true })).phase, 'current');
  assert.equal(calls.checks, 0);
  assert.equal(calls.feeds.length, 0);
});

test('安装版检查只设定经过验证的 Windows feed，并可在网络错误后重试', async () => {
  const { autoUpdater, calls } = updaterDouble();
  let attempt = 0;
  const macOSRelease = { tag_name: 'v9.0.0', draft: false, prerelease: false, assets: [
    { name: 'appcast.xml', size: 300, browser_download_url: 'https://github.com/99thsunset/api-account-hub/releases/download/v9.0.0/appcast.xml' },
    { name: 'APIAccountHub-9.0.0-arm64.zip', size: 5000, browser_download_url: 'https://github.com/99thsunset/api-account-hub/releases/download/v9.0.0/APIAccountHub-9.0.0-arm64.zip' }
  ] };
  const updater = new WindowsUpdater({ currentVersion: '0.1.0', installed: true, autoUpdater,
    fetcher: async () => {
      attempt++;
      if (attempt === 1) throw new Error('network unavailable');
      return response(200, JSON.stringify([makeRelease('0.2.0'), macOSRelease]));
    } });

  const failed = await updater.check({ manual: true });
  assert.equal(failed.phase, 'error');
  assert.match(failed.error, /network unavailable/);
  const retried = await updater.check({ manual: true });
  assert.equal(retried.phase, 'available');
  assert.equal(retried.availableVersion, '0.2.0');
  assert.equal(retried.installed, true);
  assert.equal(calls.feeds.length, 1);
  assert.deepEqual(calls.feeds[0], {
    provider: 'generic',
    url: updateFeedURL('windows-v0.2.0'),
    channel: 'latest',
    useMultipleRangeRequest: false
  });
  assert.equal(calls.checks, 1);
});

test('强制更新在启动检查期间锁定功能，并区分安装版与便携版', async () => {
  for (const installed of [true, false]) {
    const { autoUpdater } = updaterDouble('0.1.2');
    const updater = new WindowsUpdater({ currentVersion: '0.1.1', installed, mandatoryUpdates: true, autoUpdater,
      fetcher: async () => response(200, JSON.stringify([makeRelease('0.1.2')])) });
    assert.equal(updater.snapshot().phase, 'checking');
    assert.equal(updater.snapshot().mandatory, true);
    assert.equal(isUpdateActionAllowed('getState', updater.snapshot()), true);
    assert.equal(isUpdateActionAllowed('checkForUpdates', updater.snapshot()), true);
    assert.equal(isUpdateActionAllowed('sync', updater.snapshot()), false);

    const result = await updater.check();
    assert.equal(result.phase, 'available');
    assert.equal(result.availableVersion, '0.1.2');
    assert.equal(result.mandatory, true);
    assert.equal(isUpdateActionAllowed('downloadUpdate', result), true);
    assert.equal(isUpdateActionAllowed('openWindowsRelease', result), true);
  }
  assert.equal(isUpdateActionAllowed('sync', { mandatory: false }), true);

  const current = new WindowsUpdater({ currentVersion: '0.1.2', installed: false, mandatoryUpdates: true,
    autoUpdater: updaterDouble().autoUpdater, fetcher: async () => response(200, JSON.stringify([makeRelease('0.1.2')])) });
  assert.equal(current.snapshot().mandatory, true);
  const currentState = await current.check();
  assert.equal(currentState.phase, 'current');
  assert.equal(currentState.mandatory, false);
});

test('强制更新检查首次离线时放行，已确认必需版本后网络错误继续锁定', async () => {
  const { autoUpdater } = updaterDouble();
  let available = true;
  const updater = new WindowsUpdater({ currentVersion: '0.1.1', installed: false, mandatoryUpdates: true, autoUpdater,
    fetcher: async () => available ? response(200, JSON.stringify([makeRelease('0.1.2')])) : response(503, '') });
  assert.equal((await updater.check()).mandatory, true);
  available = false;
  const failed = await updater.check({ manual: true });
  assert.equal(failed.phase, 'error');
  assert.equal(failed.mandatory, true);
  assert.equal(isUpdateActionAllowed('restore', failed), false);

  const firstCheckFailed = new WindowsUpdater({ currentVersion: '0.1.1', installed: false, mandatoryUpdates: true,
    autoUpdater: updaterDouble().autoUpdater, fetcher: async () => response(503, '') });
  const offline = await firstCheckFailed.check();
  assert.equal(offline.phase, 'error');
  assert.equal(offline.mandatory, false);
  assert.equal(isUpdateActionAllowed('restore', offline), true);
});

test('更新下载展示进度，下载完成后只在用户确认时重启安装', async () => {
  const { autoUpdater, calls } = updaterDouble();
  const updater = new WindowsUpdater({ currentVersion: '0.1.0', installed: true, autoUpdater,
    fetcher: async () => response(200, JSON.stringify([makeRelease('0.2.0')])) });
  await updater.check();

  let finishDownload;
  autoUpdater.downloadUpdate = () => {
    calls.downloads++;
    return new Promise((resolve) => { finishDownload = resolve; });
  };
  const download = updater.download();
  assert.equal(updater.snapshot().phase, 'downloading');
  await Promise.resolve();
  autoUpdater.emit('download-progress', { percent: 43.7 });
  assert.equal(updater.snapshot().progress, 44);
  finishDownload();
  const downloaded = await download;
  assert.equal(downloaded.phase, 'downloaded');
  assert.equal(downloaded.progress, 100);
  assert.equal(calls.downloads, 1);
  assert.deepEqual(updater.install().message, '应用将退出并启动更新安装程序。');
  assert.equal(updater.snapshot().phase, 'installing');
  assert.deepEqual(calls.installs, [[false, false]]);
});

test('下载失败保留可见错误，检查更新时可重新发现并下载', async () => {
  const { autoUpdater } = updaterDouble();
  const updater = new WindowsUpdater({ currentVersion: '0.1.0', installed: true, mandatoryUpdates: true, autoUpdater,
    fetcher: async () => response(200, JSON.stringify([makeRelease('0.2.0')])) });
  await updater.check();
  autoUpdater.downloadUpdate = () => { throw new Error('download failed'); };

  await assert.rejects(updater.download(), /download failed/);
  assert.equal(updater.snapshot().phase, 'error');
  assert.equal(updater.snapshot().mandatory, true);
  assert.equal(isUpdateActionAllowed('restore', updater.snapshot()), false);
  assert.equal(updater.snapshot().error, 'download failed');
  assert.equal((await updater.check()).phase, 'available');
});

test('错误消息隐藏链接与凭据类内容', async () => {
  const { autoUpdater } = updaterDouble();
  const updater = new WindowsUpdater({ currentVersion: '0.1.0', installed: true, autoUpdater,
    fetcher: async () => { throw new Error('request https://example.test/?token=synthetic-secret failed'); } });
  const result = await updater.check();
  assert.equal(result.phase, 'error');
  assert.equal(result.error, '更新服务暂时不可用，请检查网络后重试。');
});
