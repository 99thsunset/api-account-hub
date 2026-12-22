'use strict';

const fs = require('node:fs');
const path = require('node:path');
const d = require('./domain.cjs');
const { normalizeSecret } = require('./portal-parser.cjs');

function atomicWrite(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const temporary = `${file}.${d.uuid()}.tmp`;
  try {
    const fd = fs.openSync(temporary, 'wx', 0o600);
    try { fs.writeFileSync(fd, data); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
    fs.renameSync(temporary, file);
  } finally {
    try { fs.unlinkSync(temporary); } catch (error) { if (error.code !== 'ENOENT') throw error; }
  }
}

class Store {
  constructor(directory, vault) {
    this.file = path.join(directory, 'state.enc.json');
    this.vault = vault;
    this.generation = 0;
    this.data = d.normalizeSnapshot({ version: 1, createdAt: d.now(), providers: [], communitySites: [], credentials: [] });
    this.communitySites = structuredClone(this.data.communitySites);
    this.communitySitesUpdatedAt = null;
    this.communitySitesRefreshing = false;
    this.communitySitesStatus = null;
    if (fs.existsSync(this.file)) {
      if (fs.statSync(this.file).size > 48000000) throw new Error('本地资料超过允许大小。');
      try {
        const envelope = JSON.parse(fs.readFileSync(this.file, 'utf8'));
        if (envelope.version !== 1 || typeof envelope.encrypted !== 'string') throw new Error('invalid');
        this.data = d.normalizeSnapshot(JSON.parse(vault.decrypt(Buffer.from(envelope.encrypted, 'base64'))));
      } catch { throw new Error('无法解密本地资料。请使用原 Windows 用户登录，或从加密备份恢复；原文件已保留。'); }
    }
  }

  commit(snapshot, replace = false) {
    const next = d.normalizeSnapshot(snapshot);
    const encrypted = this.vault.encrypt(JSON.stringify(next));
    atomicWrite(this.file, JSON.stringify({ version: 1, encrypted: encrypted.toString('base64') }));
    this.data = next;
    if (replace) this.generation++;
  }

  transaction(update) {
    const next = structuredClone(this.data);
    update(next);
    this.commit(next);
  }

  state() {
    const providers = structuredClone(this.data.providers);
    for (const p of providers) for (const a of p.accounts) {
      a.hasLoginPassword = !!this.secret(`provider.${a.id}.login-password`);
      a.hasGitHubPassword = !!this.secret(`provider.${a.id}.agentrouter.github-password`);
      a.hasGitHubTOTP = !!this.secret(`provider.${a.id}.agentrouter.github-totp`);
      for (const k of a.keys) k.hasSecret = !!this.secret(k.id);
    }
    return { providers, communitySites: structuredClone(this.communitySites),
      communitySitesUpdatedAt: this.communitySitesUpdatedAt,
      communitySitesRefreshing: this.communitySitesRefreshing,
      communitySitesStatus: this.communitySitesStatus,
      balanceProbeSettings: structuredClone(this.data.balanceProbeSettings),
      summary: d.summary(providers, this.communitySites) };
  }

  setCommunitySites(sites, updatedAt = null) {
    this.communitySites = d.communitySiteEntries(sites);
    this.communitySitesUpdatedAt = updatedAt;
  }

  updateBalanceProbeSettings(value) {
    const settings = d.balanceProbeSettings(value);
    this.transaction((next) => { next.balanceProbeSettings = settings; });
    return settings;
  }

  updateBalanceProbe(providerID, accountID, record, balance) {
    this.transaction((next) => {
      const account = this.find(providerID, accountID, null, next).account;
      account.balanceProbeRecord = { ...record };
      if (balance) {
        account.balance = balance.value;
        account.balanceUnit = balance.unit;
      }
    });
  }

  find(providerID, accountID, keyID, data = this.data) {
    const provider = data.providers.find((p) => p.id === providerID);
    if (!provider) throw new Error('站点不存在，请刷新后重试。');
    const account = accountID ? provider.accounts.find((a) => a.id === accountID) : null;
    if (accountID && !account) throw new Error('账号不存在，请刷新后重试。');
    const key = keyID ? account?.keys.find((k) => k.id === keyID) : null;
    if (keyID && !key) throw new Error('API Key 不存在，请刷新后重试。');
    return { provider, account, key };
  }

  secret(name) { return this.data.credentials.find((c) => c.account === name)?.value; }

  applyPortalSync(providerID, accountID, payload) {
    this.transaction((next) => {
      const current = this.find(providerID, accountID, null, next).account;
      if (payload.keys !== undefined) {
        const seen = new Set();
        const remoteSecrets = new Set();
        const duplicateIDs = new Set();
        for (const remote of payload.keys) {
          const secret = normalizeSecret(remote.secret, remote.usesNewAPITokenFormat);
          if (!secret || remoteSecrets.has(secret)) continue;
          remoteSecrets.add(secret);
          const matches = current.keys.filter((key) => !duplicateIDs.has(key.id) && next.credentials.some((c) =>
            c.account === key.id && normalizeSecret(c.value, remote.usesNewAPITokenFormat) === secret));
          let entry = matches[0];
          if (!entry) {
            entry = { id: d.uuid(), isEnabled: true, availableModels: [], createdAt: d.now() };
            current.keys.push(entry);
          }
          entry.name = remote.name.trim() || '同步密钥';
          entry.portalSyncStatus = 'synced';
          seen.add(entry.id);
          for (const duplicate of matches.slice(1)) duplicateIDs.add(duplicate.id);
          next.credentials = next.credentials.filter((c) => c.account !== entry.id);
          next.credentials.push({ account: entry.id, value: secret });
        }
        current.keys = current.keys.filter((key) => !duplicateIDs.has(key.id));
        next.credentials = next.credentials.filter((c) => !duplicateIDs.has(c.account));
        for (const key of current.keys) if (key.portalSyncStatus !== 'manual' && !seen.has(key.id)) key.portalSyncStatus = 'missingFromPortal';
      }
      if (payload.balance) { current.balance = payload.balance.value; current.balanceUnit = payload.balance.unit; }
      if (payload.models !== undefined) current.syncedModels = payload.models;
      current.lastSyncedAt = d.now();
    });
  }

  mutate(action, input = {}) {
    if (!input || typeof input !== 'object') throw new Error('操作参数无效。');
    const allowed = new Set(['saveProvider', 'deleteProvider',
      'createProviderFromCommunitySite', 'saveAccount', 'deleteAccount', 'saveKey', 'deleteKey', 'setKeyEnabled']);
    if (!allowed.has(action)) throw new Error('不支持的资料操作。');
    let createdProviderID;
    this.transaction((next) => {
      const putSecret = (name, value) => {
        if (value === undefined || value === '') return;
        next.credentials = next.credentials.filter((c) => c.account !== name);
        if (value !== null) {
          if (typeof value !== 'string' || Buffer.byteLength(value) > 65536) throw new Error('凭据过长或格式无效。');
          next.credentials.push({ account: name, value });
        }
      };
      if (action === 'createProviderFromCommunitySite') {
        const site = this.communitySites.find((entry) => entry.id === String(input.communitySiteID || '').toUpperCase());
        if (!site) throw new Error('公益站目录项不存在，请刷新后重试。');
        const invitation = new URL(site.invitationURL);
        const name = site.name || invitation.hostname.replace(/^www\./i, '') || invitation.hostname;
        const provider = { id: d.uuid(), name, baseURL: site.apiBaseURL, websiteURL: invitation.origin,
          syncSettings: d.syncSettings(), createdAt: d.now(), accounts: [] };
        next.providers.push(provider);
        createdProviderID = provider.id;
      } else if (action === 'saveProvider') {
        const p = input.providerID ? this.find(input.providerID, null, null, next).provider
          : { id: d.uuid(), createdAt: d.now(), accounts: [] };
        p.name = d.text(input.name, '站点名称');
        p.baseURL = d.address(input.baseURL, 'API 地址');
        p.websiteURL = d.address(input.websiteURL, '官网地址');
        if (input.syncSettings) p.syncSettings = d.syncSettings(input.syncSettings);
        if (!input.providerID) next.providers.push(p);
      } else {
        const { provider: p, account: a, key: k } = this.find(input.providerID, input.accountID, input.keyID, next);
        if (action === 'deleteProvider') next.providers = next.providers.filter((v) => v.id !== p.id);
        if (action === 'saveAccount') {
          const account = a ?? { id: d.uuid(), createdAt: d.now(), keys: [], syncedModels: [] };
          account.name = d.text(input.name, '账号名称');
          account.loginUsername = d.text(input.loginUsername, '登录账号', 1000, true);
          account.autoLoginEnabled = input.autoLoginEnabled === true;
          if (input.checkInSettings) account.checkInSettings = d.checkInSettings(input.checkInSettings);
          if (input.agentRouterGitHubSettings) account.agentRouterGitHubSettings = {
            isEnabled: input.agentRouterGitHubSettings.isEnabled === true,
            username: d.text(input.agentRouterGitHubSettings.username, 'GitHub 用户名', 1000, true)
          };
          if (input.githubTOTPSecret) require('./totp.cjs').normalize(input.githubTOTPSecret);
          putSecret(`provider.${account.id}.login-password`, input.loginPassword);
          putSecret(`provider.${account.id}.agentrouter.github-password`, input.githubPassword);
          putSecret(`provider.${account.id}.agentrouter.github-totp`, input.githubTOTPSecret);
          if (!a) p.accounts.push(account);
        }
        if (action === 'deleteAccount') {
          if (!a) throw new Error('请选择账号。');
          p.accounts = p.accounts.filter((v) => v.id !== a.id);
        }
        if (action === 'saveKey') {
          if (!a) throw new Error('请选择账号。');
          const entry = k ?? { id: d.uuid(), createdAt: d.now(), isEnabled: true, availableModels: [], portalSyncStatus: 'manual' };
          entry.name = d.text(input.name, 'Key 名称');
          if (!k && !input.secret?.trim()) throw new Error('请输入 API Key。');
          if (input.secret?.trim()) putSecret(entry.id, input.secret.trim());
          if (!k) a.keys.push(entry);
        }
        if (action === 'deleteKey') {
          if (!k) throw new Error('请选择 API Key。');
          a.keys = a.keys.filter((v) => v.id !== k.id);
        }
        if (action === 'setKeyEnabled') {
          if (!k || typeof input.isEnabled !== 'boolean') throw new Error('Key 状态无效。');
          k.isEnabled = input.isEnabled;
        }
      }
      const remaining = d.credentialNames(next.providers);
      next.credentials = next.credentials.filter((c) => remaining.has(c.account));
    });
    return { ...this.state(), ...(createdProviderID ? { createdProviderID } : {}) };
  }
}

module.exports = { Store, atomicWrite };
