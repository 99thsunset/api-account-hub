'use strict';

const path = require('node:path');

const OWNER = '99thsunset';
const REPOSITORY = 'api-account-hub';
const RELEASES_API = `https://api.github.com/repos/${OWNER}/${REPOSITORY}/releases?per_page=100`;
const RELEASE_PAGE = `https://github.com/${OWNER}/${REPOSITORY}/releases`;
const MAX_RESPONSE_SIZE = 2_000_000;
const UPDATE_ACTIONS = new Set(['getState', 'checkForUpdates', 'downloadUpdate', 'installUpdate', 'openWindowsRelease']);

function isUpdateActionAllowed(action, update) {
  return update?.mandatory !== true || UPDATE_ACTIONS.has(action);
}

function versionParts(value) {
  if (typeof value !== 'string' || !/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(value)) return null;
  const parts = value.split('.').map(Number);
  return parts.every(Number.isSafeInteger) ? parts : null;
}

function compareVersions(left, right) {
  const a = versionParts(left);
  const b = versionParts(right);
  if (!a || !b) throw new Error('Windows 更新版本号格式无效。');
  for (let index = 0; index < a.length; index++) {
    if (a[index] !== b[index]) return a[index] > b[index] ? 1 : -1;
  }
  return 0;
}

function releaseVersion(release) {
  if (typeof release?.tag_name !== 'string') return null;
  const match = /^windows-v((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*))$/.exec(release.tag_name);
  return match && versionParts(match[1]) ? match[1] : null;
}

function hasAsset(release, name) {
  return Array.isArray(release.assets) && release.assets.some((asset) => asset?.name === name
    && Number.isSafeInteger(asset.size) && asset.size > 0
    && typeof asset.browser_download_url === 'string'
    && asset.browser_download_url.startsWith('https://github.com/'));
}

function releasePageURL(tag) {
  if (typeof tag !== 'string' || !/^windows-v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/.test(tag)
    || !versionParts(tag.slice('windows-v'.length))) {
    throw new Error('Windows Release 标签无效。');
  }
  return `https://github.com/${OWNER}/${REPOSITORY}/releases/tag/${tag}`;
}

function selectWindowsRelease(releases, currentVersion) {
  if (!Array.isArray(releases) || !versionParts(currentVersion)) return null;
  return releases.filter((release) => {
    const version = releaseVersion(release);
    return version
      && release.draft === false
      && release.prerelease === false
      && hasAsset(release, 'latest.yml')
      && hasAsset(release, `APIAccountHub-${version}-windows-x64-setup.exe`)
      && hasAsset(release, `APIAccountHub-${version}-windows-x64.zip`)
      && compareVersions(version, currentVersion) > 0;
  }).sort((left, right) => compareVersions(releaseVersion(right), releaseVersion(left)))[0] ?? null;
}

function updateFeedURL(tag) {
  if (typeof tag !== 'string' || !/^windows-v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/.test(tag)
    || !versionParts(tag.slice('windows-v'.length))) {
    throw new Error('Windows Release 标签无效。');
  }
  return `https://github.com/${OWNER}/${REPOSITORY}/releases/download/${tag}/`;
}

function isNsisInstalled(executablePath, exists = require('node:fs').existsSync) {
  if (typeof executablePath !== 'string' || !path.isAbsolute(executablePath)) return false;
  return exists(path.join(path.dirname(executablePath), 'Uninstall APIAccountHub.exe'));
}

async function fetchReleases(fetcher, signal = AbortSignal.timeout(15000)) {
  const response = await fetcher(RELEASES_API, {
    headers: {
      Accept: 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
      'User-Agent': 'APIAccountHub-Windows-Updater'
    },
    redirect: 'error',
    signal
  });
  if (!response.ok) throw new Error(`GitHub Release 查询失败（HTTP ${response.status}）。`);
  const body = await response.text();
  if (Buffer.byteLength(body) > MAX_RESPONSE_SIZE) throw new Error('GitHub Release 列表超过允许大小。');
  try {
    const releases = JSON.parse(body);
    if (!Array.isArray(releases)) throw new Error('列表无效');
    return releases;
  } catch {
    throw new Error('GitHub Release 列表格式无效。');
  }
}

class WindowsUpdater {
  constructor({ currentVersion, installed, autoUpdater, fetcher, mandatoryUpdates = false, onChange = () => {} }) {
    this.currentVersion = currentVersion;
    this.installed = installed === true;
    this.mandatoryUpdates = mandatoryUpdates === true;
    this.autoUpdater = autoUpdater;
    this.fetcher = fetcher;
    this.onChange = onChange;
    this.checkPromise = null;
    this.downloadPromise = null;
    this.release = null;
    this.value = {
      phase: this.mandatoryUpdates ? 'checking' : this.installed ? 'idle' : 'portable',
      currentVersion,
      availableVersion: null,
      releasePage: RELEASE_PAGE,
      mandatory: this.mandatoryUpdates,
      progress: null,
      checkedAt: null,
      error: null
    };
    this.attachUpdaterEvents();
  }

  snapshot() { return { ...this.value, installed: this.installed }; }

  set(patch) {
    this.value = { ...this.value, ...patch };
    this.onChange(this.snapshot());
    return this.snapshot();
  }

  attachUpdaterEvents() {
    this.autoUpdater.autoDownload = false;
    this.autoUpdater.autoInstallOnAppQuit = false;
    this.autoUpdater.allowPrerelease = false;
    this.autoUpdater.allowDowngrade = false;
    this.autoUpdater.on('checking-for-update', () => this.set({ phase: 'checking', error: null }));
    this.autoUpdater.on('update-available', (info) => this.set({
      phase: 'available',
      availableVersion: info?.version ?? this.value.availableVersion,
      releaseNotes: typeof info?.releaseNotes === 'string' ? info.releaseNotes.slice(0, 8000) : null
    }));
    this.autoUpdater.on('update-not-available', () => {
      const mandatory = this.mandatoryUpdates && this.release !== null;
      this.set({
        phase: mandatory ? 'available' : 'current',
        availableVersion: mandatory ? releaseVersion(this.release) : null,
        mandatory,
        progress: null,
        error: mandatory ? '更新源尚未提供必需版本的完整安装元数据，可打开 Release 页面手动更新。' : null
      });
    });
    this.autoUpdater.on('download-progress', (progress) => this.set({
      phase: 'downloading',
      progress: Number.isFinite(progress?.percent) ? Math.max(0, Math.min(100, Math.round(progress.percent))) : 0
    }));
    this.autoUpdater.on('update-downloaded', (info) => this.set({
      phase: 'downloaded',
      availableVersion: info?.version ?? this.value.availableVersion,
      progress: 100,
      error: null
    }));
    this.autoUpdater.on('error', (error) => this.set({
      phase: 'error',
      mandatory: this.mandatoryUpdates && this.release !== null,
      error: safeError(error)
    }));
  }

  async check({ manual = false } = {}) {
    if (this.checkPromise) return this.checkPromise;
    if (this.downloadPromise || ['downloading', 'downloaded', 'installing'].includes(this.value.phase)) return this.snapshot();

    this.checkPromise = this.performCheck({ manual });
    try { return await this.checkPromise; }
    finally { this.checkPromise = null; }
  }

  async performCheck({ manual }) {
    const knownMandatoryRelease = this.mandatoryUpdates && this.release !== null;
    this.set({
      phase: 'checking',
      mandatory: this.value.mandatory === true || knownMandatoryRelease,
      error: null,
      checkedAt: new Date().toISOString()
    });
    try {
      const releases = await fetchReleases(this.fetcher);
      const release = selectWindowsRelease(releases, this.currentVersion);
      if (!release) {
        this.release = null;
        return this.set({ phase: 'current', availableVersion: null, releasePage: RELEASE_PAGE, mandatory: false, progress: null, error: null });
      }
      this.release = release;
      const mandatory = this.mandatoryUpdates;
      this.set({ availableVersion: releaseVersion(release), releasePage: releasePageURL(release.tag_name), mandatory });
      if (!this.installed) {
        return this.set({ phase: 'available', availableVersion: releaseVersion(release), mandatory, error: null });
      }
      this.autoUpdater.setFeedURL({
        provider: 'generic',
        url: updateFeedURL(release.tag_name),
        channel: 'latest',
        useMultipleRangeRequest: false
      });
      const result = await this.autoUpdater.checkForUpdates();
      if (result?.isUpdateAvailable) {
        this.set({ phase: 'available', availableVersion: result.updateInfo?.version ?? releaseVersion(release), error: null });
      } else if (this.value.phase === 'checking') {
        this.set({ phase: 'current', availableVersion: null, error: null });
      }
      return this.snapshot();
    } catch (error) {
      const state = this.set({
        phase: 'error',
        mandatory: this.mandatoryUpdates && this.release !== null,
        error: safeError(error)
      });
      if (manual) return state;
      return state;
    }
  }

  async download() {
    if (!this.installed || this.value.phase !== 'available' || !this.release) {
      throw new Error('当前没有可下载的 Windows 更新。');
    }
    if (this.downloadPromise) return this.downloadPromise;
    this.set({ phase: 'downloading', progress: 0, error: null });
    this.downloadPromise = Promise.resolve().then(() => this.autoUpdater.downloadUpdate());
    try {
      await this.downloadPromise;
      if (this.value.phase === 'downloading') {
        this.set({ phase: 'downloaded', progress: 100, error: null });
      }
      return this.snapshot();
    } catch (error) {
      this.set({ phase: 'error', error: safeError(error), progress: null });
      throw new Error(this.value.error);
    } finally { this.downloadPromise = null; }
  }

  install() {
    if (!this.installed || this.value.phase !== 'downloaded') {
      throw new Error('请先下载完整的 Windows 更新。');
    }
    this.set({ phase: 'installing' });
    this.autoUpdater.quitAndInstall(false, false);
    return { ...this.snapshot(), message: '应用将退出并启动更新安装程序。' };
  }
}

function safeError(error) {
  const message = typeof error?.message === 'string' ? error.message : '';
  if (/https?:\/\/|token|cookie|authorization|bearer|secret|password/i.test(message)) {
    return '更新服务暂时不可用，请检查网络后重试。';
  }
  return message.slice(0, 500) || '更新服务暂时不可用，请检查网络后重试。';
}

module.exports = {
  RELEASES_API,
  RELEASE_PAGE,
  WindowsUpdater,
  compareVersions,
  fetchReleases,
  isNsisInstalled,
  isUpdateActionAllowed,
  releaseVersion,
  selectWindowsRelease,
  updateFeedURL,
  releasePageURL,
  versionParts
};
