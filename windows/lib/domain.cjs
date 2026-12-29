'use strict';

const { randomUUID } = require('node:crypto');
const builtInCommunitySites = require('./community-sites.cjs');
const APPLE_EPOCH = 978307200000;
const now = () => (Date.now() - APPLE_EPOCH) / 1000;
const uuid = () => randomUUID().toUpperCase();
const toDate = (value) => typeof value === 'number' ? new Date(value * 1000 + APPLE_EPOCH) : new Date(value);
const sameDay = (value, date = new Date()) => value != null && toDate(value).toDateString() === date.toDateString();
const statuses = new Set(['succeeded', 'alreadyCompleted', 'needsLogin', 'needsVerification', 'needsGitHubCredentials',
  'requiresRelogin', 'creditNotClaimed', 'notEnabled', 'balanceFull', 'unsupported', 'uncertain', 'failed']);
const checkInIssues = {
  networkTimeout: '网络超时，请检查网络或稍后重试。',
  networkFailure: '网络连接失败，请检查网络和站点可用性。',
  browserInitialization: '浏览器初始化失败，请重启应用后重试。',
  browserTerminated: '浏览器进程已中断，请重新打开此账号的网页登录。',
  pageLoadFailed: '官网页面加载失败，请检查官网地址和签到页面路径。',
  needsLogin: '网页登录已失效或尚未登录，请在此账号的网页登录窗口重新登录。',
  needsVerification: '请在此账号的网页登录窗口完成人工验证或授权。'
};

function requiresStatusCheck(record, date = new Date()) {
  return ['uncertain', 'creditNotClaimed'].includes(record?.status) && sameDay(record.attemptedAt, date);
}

function text(value, label, max = 500, optional = false) {
  if (optional && (value == null || value === '')) return '';
  if (typeof value !== 'string' || !value.trim() || value.length > max) throw new Error(`${label}不能为空，且不能超过 ${max} 个字符。`);
  return value.trim();
}

function address(value, label = '地址') {
  const raw = text(value, label, 2048);
  let url;
  try { url = new URL(raw); } catch { throw new Error(`${label}需要完整的 http:// 或 https:// 地址。`); }
  if (!['https:', 'http:'].includes(url.protocol) || !url.hostname || url.username || url.password || url.search || url.hash
    || raw.includes('\\')) throw new Error(`${label}不允许携带用户名、密码、查询参数或片段。`);
  url.pathname = url.pathname.replace(/\/+$/, '');
  return url.href.replace(/\/$/, '');
}

function invitationURL(value) {
  const raw = text(value, '邀请链接', 4096);
  let url;
  try { url = new URL(raw); } catch { throw new Error('邀请链接需要完整的 http:// 或 https:// 地址。'); }
  if (!['https:', 'http:'].includes(url.protocol) || !url.hostname || url.username || url.password) {
    throw new Error('邀请链接需要有效的 HTTP 或 HTTPS 地址，不能包含用户名或密码。');
  }
  return url.href;
}

function invitationOrigin(value) {
  const url = new URL(invitationURL(value));
  return url.origin;
}

function communitySite(value) {
  if (!value || typeof value !== 'object') throw new Error('公益站目录项无效。');
  if (typeof value.id !== 'string' || !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value.id)) {
    throw new Error('公益站目录标识无效。');
  }
  const createdAt = value.createdAt == null ? now()
    : typeof value.createdAt === 'number' ? value.createdAt : (new Date(value.createdAt).getTime() - APPLE_EPOCH) / 1000;
  if (!Number.isFinite(createdAt) || !Number.isFinite(toDate(createdAt).getTime())) throw new Error('公益站目录日期无效。');
  const name = value.name == null ? null : text(value.name, '公益站名称', 100);
  return { id: value.id.toUpperCase(), name, invitationURL: invitationURL(value.invitationURL),
    apiBaseURL: address(value.apiBaseURL, 'API 调用地址'), createdAt };
}

function communitySiteEntries(values) {
  if (!Array.isArray(values) || values.length === 0 || values.length > 100) throw new Error('公益站目录不能为空或超过 100 项。');
  const entries = values.map(communitySite);
  const ids = new Set();
  for (const entry of entries) {
    if (ids.has(entry.id)) throw new Error('公益站目录包含重复标识。');
    ids.add(entry.id);
  }
  return entries;
}

const communitySiteCatalog = Object.freeze(communitySiteEntries(builtInCommunitySites).map((site) => Object.freeze(site)));

function endpoint(value = '') {
  if (typeof value !== 'string' || value.length > 2048 || value.startsWith('//') || /[\\#\u0000-\u0020]/.test(value)
    || /^[a-z][a-z\d+.-]*:/i.test(value)) throw new Error('同步或签到路径必须是官网同源的相对路径。');
  if (value && new URL(value, 'https://local.invalid').origin !== 'https://local.invalid') throw new Error('路径必须与官网同源。');
  return value;
}

function checkInSettings(value = {}) {
  value ??= {};
  const result = { isEnabled: value.isEnabled === true, mode: value.mode ?? 'automatic', hour: value.hour ?? 9,
    minute: value.minute ?? 0, pagePath: endpoint(value.pagePath ?? ''), buttonSelector: value.buttonSelector ?? '' };
  if (!['automatic', 'page', 'background'].includes(result.mode) || !Number.isInteger(result.hour) || result.hour < 0
    || result.hour > 23 || !Number.isInteger(result.minute) || result.minute < 0 || result.minute > 59
    || typeof result.buttonSelector !== 'string' || result.buttonSelector.length > 500 || result.pagePath.includes('?')) {
    throw new Error('签到时间、方式或按钮选择器无效。');
  }
  return result;
}

function syncSettings(value = {}) {
  value ??= {};
  const defaults = { keysEndpoint: '', keysArrayPath: 'data', keyNamePath: 'name', keySecretPath: 'key',
    balanceEndpoint: '', balancePath: 'data.balance', balanceUnitPath: 'data.currency', modelsEndpoint: '',
    modelsArrayPath: 'data', modelNamePath: 'id' };
  return Object.fromEntries(Object.entries(defaults).map(([key, fallback]) => {
    const field = value[key] ?? fallback;
    if (typeof field !== 'string' || field.length > 2048) throw new Error('同步字段配置无效。');
    return [key, key.endsWith('Endpoint') ? endpoint(field) : field];
  }));
}

function balanceProbeSettings(value = {}) {
  value ??= {};
  const result = { isEnabled: value.isEnabled === true, intervalHours: value.intervalHours ?? 24 };
  if (!Number.isInteger(result.intervalHours) || result.intervalHours < 1 || result.intervalHours > 168) {
    throw new Error('余额探测周期必须为 1 至 168 小时。');
  }
  return result;
}

function balanceProbeDue(settings, record, date = new Date()) {
  if (!settings?.isEnabled) return false;
  if (!record) return true;
  const retryHours = record.status === 'inProgress' ? 5 / 60
    : record.status === 'failed' ? Math.min(settings.intervalHours, 1) : settings.intervalHours;
  return date.getTime() - toDate(record.attemptedAt).getTime() >= retryHours * 60 * 60 * 1000;
}

function credentialNames(providers) {
  return new Set(providers.flatMap((p) => p.accounts.flatMap((a) => [
    `provider.${a.id}.login-password`, `provider.${a.id}.agentrouter.github-password`,
    `provider.${a.id}.agentrouter.github-totp`, ...a.keys.map((k) => k.id)
  ])));
}

function normalizeSnapshot(input) {
  if (!input || input.version !== 1 || !Array.isArray(input.providers) || input.providers.length > 1000
    || !Array.isArray(input.credentials) || input.credentials.length > 20000) throw new Error('备份版本或内容无效。');
  const ids = [new Set(), new Set(), new Set()];
  function id(value, group) {
    if (typeof value !== 'string' || !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value)) throw new Error('资料标识无效。');
    const normalized = value.toUpperCase();
    if (ids[group].has(normalized)) throw new Error('资料中包含重复标识。');
    ids[group].add(normalized);
    return normalized;
  }
  function date(value) {
    if (value == null) return now();
    const normalized = typeof value === 'number' ? value : (new Date(value).getTime() - APPLE_EPOCH) / 1000;
    if (!Number.isFinite(normalized) || !Number.isFinite(toDate(normalized).getTime())) throw new Error('资料日期无效。');
    return normalized;
  }
  function models(value = []) {
    if (!Array.isArray(value) || value.length > 20000 || value.some((v) => typeof v !== 'string' || v.length > 1000)) {
      throw new Error('模型目录无效。');
    }
    return [...new Set(value)];
  }
  const communitySites = communitySiteCatalog;
  const providers = input.providers.map((p) => {
    if (!p || !Array.isArray(p.accounts) || p.accounts.length > 2000) throw new Error('站点账号列表无效。');
    return { id: id(p.id, 0), name: text(p.name, '站点名称'), baseURL: address(p.baseURL, 'API 地址'),
      ...(p.websiteURL ? { websiteURL: address(p.websiteURL, '官网地址') } : {}),
      createdAt: date(p.createdAt), syncSettings: syncSettings(p.syncSettings), accounts: p.accounts.map((a) => {
        if (!a || !Array.isArray(a.keys) || a.keys.length > 10000) throw new Error('API Key 列表无效。');
        const account = { id: id(a.id, 1), name: text(a.name, '账号名称'),
          loginUsername: text(a.loginUsername, '登录账号', 1000, true), createdAt: date(a.createdAt),
          autoLoginEnabled: a.autoLoginEnabled === true,
          syncedModels: models(a.syncedModels), checkInSettings: checkInSettings(a.checkInSettings),
          agentRouterGitHubSettings: { isEnabled: a.agentRouterGitHubSettings?.isEnabled === true,
            username: text(a.agentRouterGitHubSettings?.username, 'GitHub 用户名', 1000, true) },
          keys: a.keys.map((k) => ({ id: id(k.id, 2), name: text(k.name, 'Key 名称'), isEnabled: k.isEnabled !== false,
            createdAt: date(k.createdAt), availableModels: models(k.availableModels),
            portalSyncStatus: ['manual', 'synced', 'missingFromPortal'].includes(k.portalSyncStatus) ? k.portalSyncStatus : 'manual',
            ...(k.lastConnectionTest ? { lastConnectionTest: { testedAt: date(k.lastConnectionTest.testedAt),
              succeeded: k.lastConnectionTest.succeeded === true } } : {}) })) };
        if (a.balance != null) account.balance = text(String(a.balance), '余额', 200);
        if (a.balanceUnit != null) account.balanceUnit = text(a.balanceUnit, '余额单位', 100, true);
        if (a.lastSyncedAt != null) account.lastSyncedAt = date(a.lastSyncedAt);
        if (a.balanceProbeRecord != null) {
          const record = a.balanceProbeRecord;
          if (!record || !['inProgress', 'succeeded', 'failed'].includes(record.status)) throw new Error('余额探测状态无效。');
          account.balanceProbeRecord = { attemptedAt: date(record.attemptedAt), status: record.status,
            ...(record.message != null ? { message: text(record.message, '余额探测结果', 2000, true) } : {}) };
        }
        if (a.checkInRecord) {
          if (!statuses.has(a.checkInRecord.status)) throw new Error('签到状态无效。');
          const issue = a.checkInRecord.issue;
          if (issue != null && (typeof issue !== 'string' || !Object.hasOwn(checkInIssues, issue))) throw new Error('签到错误类型无效。');
          account.checkInRecord = { attemptedAt: date(a.checkInRecord.attemptedAt), status: a.checkInRecord.status,
            ...(issue ? { issue } : {}),
            ...(a.checkInRecord.completedAt != null ? { completedAt: date(a.checkInRecord.completedAt) } : {}) };
        }
        return account;
      }) };
  });
  const allowed = credentialNames(providers);
  const seen = new Set();
  const credentials = input.credentials.map((c) => {
    if (!c || typeof c.account !== 'string') throw new Error('凭据引用无效。');
    const account = c.account.replace(/[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}/ig, (v) => v.toUpperCase());
    if (!allowed.has(account) || seen.has(account) || typeof c.value !== 'string' || !c.value
      || Buffer.byteLength(c.value) > 65536) throw new Error('凭据内容无效或不属于本备份。');
    seen.add(account);
    return { account, value: c.value };
  });
  return { version: 1, createdAt: date(input.createdAt), balanceProbeSettings: balanceProbeSettings(input.balanceProbeSettings),
    providers, communitySites, credentials };
}

function parseBalance(value) {
  const raw = String(value ?? '').trim();
  if (!raw || raw.length > 128) return null;
  const match = /^([+-]?)(?:(\d+)(?:\.(\d*))?|\.(\d+))(?:[eE]([+-]?\d+))?$/.exec(raw);
  if (!match) return null;

  const integer = match[2] || '0';
  const fraction = match[2] ? (match[3] || '') : match[4];
  const exponent = Number(match[5] || 0);
  if (!Number.isSafeInteger(exponent) || Math.abs(exponent) > 100) return null;

  let coefficient = BigInt(`${integer}${fraction}` || '0');
  if (match[1] === '-') coefficient = -coefficient;
  let scale = fraction.length - exponent;
  if (scale < 0) {
    coefficient *= 10n ** BigInt(-scale);
    scale = 0;
  }
  if (scale > 100) return null;
  return { coefficient, scale };
}

function formatDecimal(coefficient, scale) {
  const negative = coefficient < 0n;
  let digits = (negative ? -coefficient : coefficient).toString();
  if (scale > 0) {
    digits = digits.padStart(scale + 1, '0');
    const split = digits.length - scale;
    digits = `${digits.slice(0, split)}.${digits.slice(split)}`.replace(/0+$/, '').replace(/\.$/, '');
  }
  return `${negative ? '-' : ''}${digits}`;
}

function balanceTotals(accounts = []) {
  const totals = new Map();
  for (const account of accounts) {
    const parsed = parseBalance(account.balance);
    if (!parsed) continue;
    const rawUnit = typeof account.balanceUnit === 'string' ? account.balanceUnit.trim() : '';
    const unit = rawUnit ? rawUnit.toUpperCase() : null;
    const key = unit || '';
    const current = totals.get(key);
    if (!current) {
      totals.set(key, { unit, ...parsed });
      continue;
    }
    const scale = Math.max(current.scale, parsed.scale);
    const coefficient = current.coefficient * (10n ** BigInt(scale - current.scale))
      + parsed.coefficient * (10n ** BigInt(scale - parsed.scale));
    totals.set(key, { unit: current.unit, coefficient, scale });
  }

  return [...totals.values()]
    .map(({ unit, coefficient, scale }) => ({ unit, value: formatDecimal(coefficient, scale) }))
    .sort((left, right) => (left.unit || '').localeCompare(right.unit || ''));
}

function summary(providers, communitySites = []) {
  const accounts = providers.flatMap((p) => p.accounts);
  const keys = accounts.flatMap((a) => a.keys);
  return { providerCount: providers.length, communitySiteCount: communitySites.length, accountCount: accounts.length, keyCount: keys.length,
    enabledKeyCount: keys.filter((k) => k.isEnabled).length,
    balanceTotals: balanceTotals(accounts),
    providerBalanceTotals: Object.fromEntries(providers.map((provider) => [provider.id, balanceTotals(provider.accounts)])) };
}

module.exports = { now, uuid, toDate, sameDay, text, address, endpoint, checkInSettings, syncSettings, balanceProbeSettings, balanceProbeDue,
  invitationURL, invitationOrigin, communitySite, communitySiteEntries, communitySiteCatalog, credentialNames, normalizeSnapshot, balanceTotals, summary, statuses,
  checkInIssues, requiresStatusCheck };
