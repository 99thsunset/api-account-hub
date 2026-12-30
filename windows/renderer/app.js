'use strict';

const $ = (selector) => document.querySelector(selector);
const e = (value) => String(value ?? '').replace(/[&<>"']/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);
const icon = (name) => `<svg aria-hidden="true"><use href="#i-${name}"></use></svg>`;
const glassIcon = (name) => `<span class="glass-icon" aria-hidden="true">${icon(name)}</span>`;
const appleEpoch = 978307200000;
const date = (value) => value == null ? '尚未执行' : new Date(typeof value === 'number' ? value * 1000 + appleEpoch : value)
  .toLocaleString('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false });
const statusText = { succeeded: '签到成功', alreadyCompleted: '今日已签到', needsLogin: '需要登录', needsVerification: '需要人工验证',
  needsGitHubCredentials: '需要 GitHub 登录', requiresRelogin: '需要重新登录', creditNotClaimed: '额度未确认', notEnabled: '站点未开放签到',
  balanceFull: '余额已满', unsupported: '未识别签到方式', uncertain: '签到结果待确认', failed: '签到失败' };
const issueText = { networkTimeout: '网络超时', networkFailure: '网络连接失败', browserInitialization: '浏览器初始化失败',
  browserTerminated: '浏览器进程已中断', pageLoadFailed: '官网页面加载失败', needsLogin: '需要重新登录', needsVerification: '需要人工验证' };
function checkInTitle(record) {
  const issue = issueText[record.issue];
  if (!issue) return statusText[record.status] || '签到结果待确认';
  return record.status === 'uncertain' ? '待确认 · ' + issue : issue;
}
let state = { providers: [], summary: {}, busy: {} };
let route = 'dashboard';
let section = 'providers';
let usesList = localStorage.getItem('workbench.providerList') === 'true';
const searches = { providers: '', announcements: '', models: '', communitySites: '', accounts: '' };
const scopes = { providers: 'all', accounts: 'all' };
let dialogContext;
let toastTimer;
let batchRunning = false;
let balanceProbeBatchRunning = false;
let batchStop = false;
const keyFilters = new Map();
const selectedKeys = new Set();
const expandedAccounts = new Set();
const checkInMotionPreference = window.matchMedia('(prefers-reduced-motion: reduce)');
const checkInPhrases = [
  { text: '领鸡蛋啦～', symbol: 'gift' },
  { text: '一代人有一代人的鸡蛋要领', symbol: 'accounts' },
  { text: '中转在手，天下我有', symbol: 'send' },
  { text: '等着吧，等我签完到，天才就降临了', symbol: 'sparkles' },
  { text: 'Token 在手，我将亲赴中州', symbol: 'ticket' },
  { text: '中州没去成，我将亲临帝关之战', symbol: 'flag' }
];
const announcementHistory = new Map();

function notice(message, error = false) {
  $('#toast').textContent = message;
  $('#toast').className = error ? 'error' : '';
  $('#toast').hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { $('#toast').hidden = true; }, error ? 12000 : 7500);
}

async function invoke(name, input = {}) {
  const result = await window.hub.invoke(name, input);
  if (result?.providers) { state = { ...state, ...result }; render(); }
  if (result?.message) notice(result.message);
  return result;
}

function attrs(providerID, accountID, keyID) {
  return `data-provider="${e(providerID)}"${accountID ? ` data-account="${e(accountID)}"` : ''}${keyID ? ` data-key="${e(keyID)}"` : ''}`;
}
function startBatchAnimation() {
  const slot = $('#batchAnimation');
  let previous;
  function nextPhrase() {
    const choices = checkInPhrases.filter((item) => item !== previous);
    const phrase = choices[Math.floor(Math.random() * choices.length)];
    previous = phrase;
    const container = document.createElement('div');
    container.className = 'checkin-loading';
    container.setAttribute('aria-hidden', 'true');
    container.innerHTML = glassIcon(phrase.symbol);
    const slogan = document.createElement('strong');
    slogan.className = 'checkin-slogan';
    const characters = Array.from(phrase.text);
    const split = characters.length > 12 ? characters.lastIndexOf('，') + 1 : 0;
    let line;
    for (const [index, character] of characters.entries()) {
      if (index === 0 || index === split) {
        line = document.createElement('span');
        line.className = 'checkin-line';
        slogan.append(line);
      }
      const letter = document.createElement('span');
      letter.textContent = character;
      letter.style.animationDelay = index * 32 + 'ms';
      line.append(letter);
    }
    container.append(slogan);
    slot.replaceChildren(container);
  }
  nextPhrase();
  const timer = setInterval(nextPhrase, 3500);
  return () => {
    clearInterval(timer);
    slot.replaceChildren();
    slot.hidden = true;
  };
}

function button(action, label, ids = '', className = '', disabled = false) {
  return `<button type="button" data-action="${action}" ${ids} class="${className}"${disabled ? ' disabled' : ''}>${label}</button>`;
}
function busy() { return Object.keys(state.busy || {}).length > 0 || batchRunning || balanceProbeBatchRunning; }
function header(title, subtitle, actions = '') {
  return `<header class="page-header"><div><h1>${e(title)}</h1>${subtitle ? `<p>${e(subtitle)}</p>` : ''}</div><div class="actions">${actions}</div></header>`;
}
function modelTags(models) { return `<div class="model-catalog">${models.map((model) => `<span class="model-tag">${e(model)}</span>`).join('')}</div>`; }
const balanceFormatter = new Intl.NumberFormat('en-US', { useGrouping: false, maximumFractionDigits: 0 });
function balanceValue(value) {
  const raw = String(value).trim();
  if (!/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(raw) || !Number.isFinite(Number(raw))) return String(value);
  const formatted = balanceFormatter.format(raw);
  return formatted === '-0' ? '0' : formatted;
}
function balanceText(totals) {
  if (!Array.isArray(totals) || !totals.length) return '暂无余额数据';
  return totals.map(({ unit, value }) => `${unit ? `${unit} ` : ''}${balanceValue(value)}`).join(' · ');
}
function find(ids) {
  const provider = state.providers.find((p) => p.id === ids.providerID);
  const account = provider?.accounts.find((a) => a.id === ids.accountID);
  const key = account?.keys.find((k) => k.id === ids.keyID);
  return { provider, account, key };
}

function mandatoryUpdatePage(update) {
  const version = e(update.availableVersion || '必需版本');
  const installInstructions = update.installed
    ? '下载完成后，选择重启并安装。'
    : '下载 ZIP 后退出应用，替换原文件夹中的全部文件，再启动新版。';
  const footer = update.installed
    ? '安装程序会校验更新包。下载和安装需要连接 GitHub。'
    : '便携版需要手动替换整个应用文件夹。更新完成后重新启动新版。';
  const message = {
    checking: `正在检查 Windows 版 ${e(update.currentVersion || state.version || '')} 是否需要更新。`,
    available: `必须安装 Windows 版 ${version} 后才能继续使用。${installInstructions}`,
    downloading: `正在下载 Windows 版 ${version} · ${update.progress ?? 0}%。`,
    downloaded: `Windows 版 ${version} 已下载。${installInstructions}`,
    installing: `正在启动 Windows 版 ${version} 安装程序。`,
    error: `更新服务暂时不可用。${e(update.error || '请重试，或打开对应 Release 页面手动更新。')}`
  }[update.phase] || `必须安装 Windows 版 ${version} 后才能继续使用。${installInstructions}`;
  let actions = '';
  if (update.phase === 'available') {
    actions = update.installed
      ? button('downloadUpdate', `下载并更新至 ${version}`, '', 'primary')
      : button('openWindowsRelease', `下载便携版 ${version}`, '', 'primary');
  } else if (update.phase === 'downloaded') {
    actions = button('installUpdate', `重启并安装 ${version}`, '', 'primary');
  } else if (update.phase === 'error') {
    actions = button('checkForUpdates', '重试检查', '', 'primary')
      + button('openWindowsRelease', '打开 Windows Release');
  } else if (update.phase === 'downloading' && update.installed) {
    actions = button('openWindowsRelease', '打开 Windows Release');
  }
  return `<section class="mandatory-update" role="alert" aria-live="assertive">
    <h1>此版本必须更新</h1>
    <p class="mandatory-update-version">当前版本 ${e(update.currentVersion || state.version || '')}${update.availableVersion ? ` · 必需版本 ${version}` : ''}</p>
    <p>${message}</p>
    ${update.phase === 'downloading' ? `<progress max="100" value="${update.progress ?? 0}" aria-label="更新下载进度"></progress>` : ''}
    <div class="actions">${actions}</div>
    <p class="helper">${footer}</p>
  </section>`;
}

function renderSidebarProviders() {
  const query = $('#providerSearch').value.trim();
  const filtered = state.providers.filter((p) => siteMatches(p, query));
  $('#providers').innerHTML = filtered.map((p) => `<button class="nav-item${route === p.id ? ' active' : ''}" data-action="provider" data-provider="${p.id}"${route === p.id ? ' aria-current="page"' : ''}>
    ${glassIcon('server')}<span class="nav-name">${e(p.name)}</span><span class="nav-count">${p.accounts.length}</span></button>`).join('')
    || `<p class="sidebar-empty">${query ? '没有匹配的中转站' : '添加中转站，开始整理账号与密钥。'}</p>`;
}

function render() {
  const update = state.update || {};
  document.body.classList.toggle('update-required', update.mandatory === true);
  if (update.mandatory === true) {
    $('#main').innerHTML = mandatoryUpdatePage(update);
    $('#main').scrollTop = 0;
    return;
  }
  const active = document.activeElement;
  const focus = active?.dataset.focus;
  const selection = active?.selectionStart;
  const scroll = $('#main').scrollTop;
  renderSidebarProviders();
  $('#dashboardNav').classList.toggle('active', route === 'dashboard');
  $('#communitySitesNav').classList.toggle('active', route === 'communitySites');
  for (const name of ['dashboard', 'communitySites', 'settings']) {
    const nav = $(`#${name}Nav`);
    if (route === name) nav.setAttribute('aria-current', 'page');
    else nav.removeAttribute('aria-current');
  }
  $('#settingsNav').classList.toggle('active', route === 'settings');
  const updateLabel = update.phase === 'available' ? '发现新版本'
    : update.phase === 'checking' ? '正在检查更新…'
      : update.phase === 'error' ? '重试检查更新' : '检查更新';
  const updateActionDisabled = ['checking', 'downloading', 'downloaded', 'installing'].includes(update.phase);
  const updateNotice = update.phase === 'available' ? `<span class="update-nav-badge">${update.installed ? '可更新' : '有新版'}</span>` : '';
  $('#updateNav').innerHTML = `${glassIcon('refresh')}<span>${updateLabel}</span>${updateNotice}`;
  $('#updateNav').disabled = updateActionDisabled;
  $('#updateNav').classList.toggle('available', update.phase === 'available');
  $('#updateNav').setAttribute('aria-label', update.phase === 'available' ? `发现 Windows 版 ${update.availableVersion} 更新` : updateLabel);
  const content = route === 'dashboard' ? dashboard() : route === 'communitySites' ? communityDirectory()
    : route === 'settings' ? settings() : providerDetail();
  $('#main').innerHTML = updateBanner() + content;
  $('#main').scrollTop = scroll;
  if (focus) {
    const target = [...document.querySelectorAll('[data-focus]')].find((v) => v.dataset.focus === focus);
    target?.focus({ preventScroll: true });
    if (target?.setSelectionRange && selection != null) target.setSelectionRange(selection, selection);
  }
}

function matches(value, query) {
  return String(value ?? '').normalize('NFKC').toLocaleLowerCase().includes(query.trim().normalize('NFKC').toLocaleLowerCase());
}

function siteMatches(provider, query) {
  return [provider.name, provider.baseURL, provider.websiteURL].some((value) => matches(value, query));
}

function isToday(timestamp) {
  if (timestamp == null) return false;
  const time = typeof timestamp === 'number' ? timestamp * 1000 + appleEpoch : timestamp;
  return new Date(time).toDateString() === new Date().toDateString();
}

function completedToday(account) {
  return isToday(account.checkInRecord?.completedAt);
}

function requiresCheckInVerification(account) {
  const record = account.checkInRecord;
  return ['uncertain', 'creditNotClaimed'].includes(record?.status) && isToday(record.attemptedAt);
}

function isAgentRouterWebsite(websiteURL) {
  if (!websiteURL) return false;
  const hostname = new URL(websiteURL).hostname;
  return ['agentrouter.org', 'ps.air-outer.com'].some((host) => hostname === host || hostname.endsWith(`.${host}`));
}

function accountMatches(provider, account, query, scope) {
  if (scope === 'pending' && (!provider.websiteURL || completedToday(account))) return false;
  if (scope === 'noEnabledKey' && account.keys.some((key) => key.isEnabled)) return false;
  return matches(account.name, query) || matches(account.loginUsername, query)
    || account.keys.some((key) => matches(key.name, query));
}

function workbenchMatches(provider) {
  const site = siteMatches(provider, searches.providers);
  if (site && scopes.providers === 'all') return true;
  if (site && scopes.providers === 'noEnabledKey' && !provider.accounts.length) return true;
  return provider.accounts.some((account) => accountMatches(provider, account, site ? '' : searches.providers, scopes.providers));
}

function matchingAccounts(provider) {
  return provider.accounts.filter((account) => accountMatches(provider, account, searches.accounts, scopes.accounts));
}

function visibleKeys(account) {
  const filter = keyFilters.get(account.id) || { search: '', enabled: 'all' };
  return account.keys.filter((key) => matches(key.name, filter.search)
    && (filter.enabled === 'all' || key.isEnabled === (filter.enabled === 'enabled')));
}

function searchControls(name) {
  const prompt = {
    providers: '搜索站点、账号或 Key 名称', announcements: '搜索站点或公告', models: '搜索模型或站点',
    communitySites: '搜索公益站名称', accounts: '搜索账号或 Key 名称'
  }[name];
  const scope = scopes[name];
  const choices = [['all', '全部'], ['pending', '今日待签到'], ['noEnabledKey', '无启用 Key']];
  return `<div class="search-controls">
    <label class="search">${icon('search')}<input type="search" aria-label="${prompt}" placeholder="${prompt}"
      value="${e(searches[name])}" data-search="${name}" data-focus="query-${name}" autocomplete="off"></label>
    ${scope ? `<select data-scope="${name}" data-focus="scope-${name}" aria-label="按账号状态筛选">
      ${choices.map(([value, label]) => `<option value="${value}"${scope === value ? ' selected' : ''}>${label}</option>`).join('')}
    </select>` : ''}
    ${name === 'providers' ? button('toggleLayout', icon(usesList ? 'grid' : 'list'),
      `data-focus="toggle-layout" title="切换为${usesList ? '卡片' : '列表'}视图" aria-label="切换为${usesList ? '卡片' : '列表'}视图"`, 'icon-button layout-toggle') : ''}
  </div>`;
}

function noMatches() {
  return `<div class="inline-empty" role="status"><p>没有匹配的结果</p>${button('clearFilters', '清除筛选', '', 'small')}</div>`;
}

function directoryName(site) {
  if (site.name?.trim()) return site.name;
  return new URL(site.invitationURL).hostname.replace(/^www\./i, '');
}

function communityDirectory() {
  const sites = state.communitySites || [];
  const results = sites.filter((site) => matches(directoryName(site), searches.communitySites));
  const refreshLabel = state.communitySitesRefreshing ? '正在刷新…' : '刷新目录';
  const refreshButton = button('refreshCommunitySites', icon('refresh') + refreshLabel, '', '', state.communitySitesRefreshing);
  const updatedAt = state.communitySitesUpdatedAt ? `最近更新 ${date(state.communitySitesUpdatedAt)}` : '尚无在线目录缓存';
  const catalogStatus = state.communitySitesStatus ? `<p class="helper">${e(state.communitySitesStatus)}</p>` : '';
  const heading = header('公益站目录', '站点地址已隐藏，复制后可粘贴查看。', refreshButton)
    + `<div class="section-heading"><div><p>${e(updatedAt)}</p>${catalogStatus}</div>${searchControls('communitySites')}</div>`;
  if (!sites.length) return heading + `<section class="empty-state">${glassIcon('globe')}<h2>当前没有可用公益站</h2><p>请检查网络连接后刷新目录。</p></section>`;
  if (!results.length) return heading + noMatches();
  const showNetworkHelp = results.some((site) => /(^|\.)openminds\.one$/i.test(new URL(site.invitationURL).hostname));
  const networkHelp = showNetworkHelp ? `<div class="community-site-network-help"><p>OpenMinds 提示同一网络领取账号过多时，可断开 VPN 后重新打开邀请链接。</p>${button('openVpnSettings', icon('globe') + '打开 VPN 设置', '', 'small')}</div>` : '';
  return heading + `<div class="community-sites">${results.map((site) => {
    const ids = `data-community-site="${e(site.id)}"`;
    const name = directoryName(site);
    return `<article class="community-site">
      <div class="community-site-heading">${glassIcon('heart')}<h2 title="${e(name)}">${e(name)}</h2>
        ${button('createProviderFromCommunitySite', icon('plus') + '创建中转站', ids, 'small')}</div>
      <div class="actions">
        ${button('copyCommunityInvitation', icon('copy') + '复制邀请链接', ids, 'small quiet')}
        ${button('copyCommunityAPI', icon('copy') + '复制 API 地址', ids, 'small quiet')}
      </div>
    </article>`;
  }).join('')}</div>` + networkHelp;
}

function dashboard() {
  const tabs = [['providers', '中转站'], ['announcements', '站点公告'], ['models', '模型目录']];
  const hasAccounts = state.providers.some((provider) => provider.websiteURL && provider.accounts.length);
  const actions = button('probeAllBalances', icon('refresh') + (balanceProbeBatchRunning ? '正在探测余额…' : '批量探测余额'),
    'title="探测所有已配置官网的账号余额"', '', !hasAccounts || busy())
    + button('batchCheckIn', icon('calendar') + '批量签到', '', '', !state.providers.some((p) => p.accounts.length) || busy())
    + button('addProvider', icon('plus') + '添加中转站', '', 'primary', busy());
  const content = section === 'providers' ? providerOverview() : section === 'announcements' ? announcementsSection() : modelDirectory();
  return '<div class="workbench">' + header('工作台', '', actions)
    + (state.providers.length ? summaryStrip(state.providers, state.summary.balanceTotals) : '')
    + `<div class="workbench-tools">
        <div class="segments" role="group" aria-label="工作台内容">
          ${tabs.map(([id, label]) => `<button data-section="${id}" data-focus="tab-${id}" aria-pressed="${section === id}">${label}</button>`).join('')}
        </div>
        ${searchControls(section)}
      </div>` + content + '</div>';
}

function summaryStrip(providers, balances, detail = false) {
  const accounts = providers.flatMap((site) => site.accounts);
  const models = new Set(accounts.flatMap((account) => account.syncedModels));
  const keys = accounts.flatMap((account) => account.keys);
  const enabled = keys.filter((key) => key.isEnabled).length;
  const percent = keys.length ? Math.round(enabled * 100 / keys.length) : 0;
  const eligible = providers.filter((site) => site.websiteURL).flatMap((site) => site.accounts);
  const done = eligible.filter(completedToday).length;
  const pending = detail ? scopes.accounts === 'pending' : section === 'providers' && scopes.providers === 'pending';
  const amount = balanceText(balances);
  const count = accounts.filter((account) => account.balance != null && String(account.balance).trim() && Number.isFinite(Number(account.balance))).length;
  const metric = (symbol, name, value) => `<div><dt><span class="metric-icon">${icon(symbol)}</span><span>${name}</span></dt><dd>${value}</dd></div>`;
  return `<div class="summary-strip">
    <dl class="summary-item summary-counts">${detail ? '' : metric('server', '中转站', providers.length)}${metric('accounts', '账号', accounts.length)}${metric('models', '模型', models.size)}</dl>
    <div class="summary-item key-metric" aria-label="API Key 启用比例" title="共 ${keys.length} 个 API Key，已启用 ${enabled} 个">
      <span class="key-ring"><svg viewBox="0 0 52 52" aria-hidden="true"><circle cx="26" cy="26" r="22"/>${enabled ? `<circle cx="26" cy="26" r="22" pathLength="100" stroke-dasharray="${enabled * 100 / keys.length} 100"/>` : ''}</svg>${keys.length ? percent + '%' : '—'}</span>
      <dl><dt>已启用 Key</dt><dd>${enabled} <small>/ ${keys.length}</small></dd></dl>
    </div>
    <button class="summary-item checkin-metric" data-action="togglePending" data-focus="toggle-pending" aria-pressed="${pending}" ${!eligible.length && !pending ? 'disabled' : ''}
      title="仅统计已配置官网的账号，点击${pending ? '取消筛选' : '筛选待签到账号'}">
      <span><span class="metric-icon">${icon('calendar')}</span>今日签到${icon(pending ? 'check' : 'arrow')}</span>
      <strong>${done} <small>/ ${eligible.length}</small></strong><progress value="${done}" max="${Math.max(1, eligible.length)}" aria-label="今日签到进度"></progress>
    </button>
    <dl class="summary-item balance-metric"><dt><span class="metric-icon">${icon('wallet')}</span>余额合计</dt><dd title="${count} 个账号 · ${e(amount)}">${Array.isArray(balances) && balances.length ? balances.map((total) => `<span class="balance-total"><span>${e(total.unit || '未标单位')}</span><strong>${e(balanceValue(total.value))}</strong></span>`).join('') : '<span class="muted">暂无余额数据</span>'}</dd></dl>
  </div>`;
}

function providerOverview() {
  if (!state.providers.length) {
    return `<section class="empty-state">${glassIcon('key')}<h2>添加第一个中转站</h2>
      <p>填写官网和 API 地址，或从公益站目录中选择站点。</p>
      <div class="actions">${button('communitySites', icon('globe') + '公益站目录')}${button('restore', '从加密备份恢复')}</div></section>`;
  }
  const results = state.providers.filter(workbenchMatches);
  if (!results.length) return noMatches();
  return `<div class="provider-grid${usesList ? ' list' : ''}">${results.map((provider) => {
    const keys = provider.accounts.flatMap((account) => account.keys);
    const active = keys.filter((key) => key.isEnabled).length;
    const done = provider.accounts.filter(completedToday).length;
    const balance = balanceText(state.summary.providerBalanceTotals?.[provider.id]);
    const ids = attrs(provider.id);
    const name = `<span class="provider-identity"><strong title="${e(provider.name)}">${e(provider.name)}</strong>`;
    const metrics = `<span class="site-metrics"><span title="账号数量">${icon('accounts')}${provider.accounts.length}</span>
      <span title="已启用 / 全部 Key">${icon('key')}${active}/${keys.length}</span>
      ${provider.websiteURL ? `<span title="今日签到 / 全部账号">${icon('calendar')}${done}/${provider.accounts.length}</span>` : ''}</span>`;
    const balanceLabel = `<span class="provider-balance${balance === '暂无余额数据' ? ' is-empty' : ''}" title="${e(balance)}">${icon('wallet')}${e(balance)}</span>`;
    const heading = usesList
      ? `${glassIcon('server')}${name}
          ${metrics}</span>${balanceLabel}${icon('arrow')}`
      : `<span class="provider-card-top">${glassIcon('server')}${name}</span>${icon('arrow')}</span>
          <span class="provider-card-bottom">${metrics}${balanceLabel}</span>`;
    return `<article class="provider-card">
      <button class="provider-card-heading" data-action="openResult" ${ids} aria-label="打开${e(provider.name)}">
        ${heading}
      </button>
    </article>`;
  }).join('')}</div>`;
}

function modelDirectory() {
  const sources = new Map();
  for (const provider of state.providers) {
    for (const name of new Set(provider.accounts.flatMap((account) => account.syncedModels))) {
      if (!sources.has(name)) sources.set(name, []);
      sources.get(name).push(provider);
    }
  }
  if (!sources.size) return '<div class="inline-empty">网页登录后同步站点模型目录，即可按模型查找中转站。</div>';
  const query = searches.models;
  const results = [...sources].filter(([name, sites]) => matches(name, query) || sites.some((site) => matches(site.name, query)))
    .sort(([left], [right]) => left.localeCompare(right, 'zh-CN', { numeric: true }));
  if (!results.length) return noMatches();
  return `<p class="helper">${results.length} 个站点模型 · 各 Key 的可用模型见账号详情</p>
    <div class="model-directory">${results.map(([name, sites]) => `<div class="model-source">
      <code>${e(name)}</code>
      ${button('copyModel', icon('copy'), `data-model="${e(name)}" aria-label="复制模型名称" title="复制模型名称"`, 'quiet icon-button')}
      <details><summary>${sites.length} 个站点</summary><div class="actions">
        ${sites.map((site) => button('provider', e(site.name), attrs(site.id), 'small')).join('')}
      </div></details>
    </div>`).join('')}</div>`;
}

function publicationTime(item) {
  const time = Date.parse(item.publishedAt);
  return Number.isFinite(time) ? time : -Infinity;
}

function announcementMatches(item, query) {
  return matches(item.title, query) || matches(item.content, query);
}

function announcementItem(item) {
  let published = '';
  const time = publicationTime(item);
  if (Number.isFinite(time)) {
    const stamp = new Date(time);
    const label = stamp.toLocaleDateString('zh-CN', { month: 'long', day: 'numeric' });
    published = `<time datetime="${stamp.toISOString()}" title="${e(stamp.toLocaleString('zh-CN'))}">${e(label)}</time>`;
  }
  return `<section class="announcement-item"><div><h4>${e(item.title)}</h4>${published}</div>
    ${item.content ? `<p>${e(item.content)}</p>` : ''}</section>`;
}

function historySection(provider, history, query) {
  if (!history.length) return '';
  const suggestedSearch = history.some((item) => announcementMatches(item, query)) ? query : '';
  if (announcementHistory.get(provider.id)?.suggestedSearch !== suggestedSearch) {
    announcementHistory.set(provider.id, { suggestedSearch, search: suggestedSearch, open: Boolean(suggestedSearch) });
  }
  const { open, search } = announcementHistory.get(provider.id);
  const results = history.filter((item) => announcementMatches(item, search));
  const id = e(provider.id);
  return `<details class="announcement-history" data-history="${id}"${open ? ' open' : ''}>
    <summary>历史公告（${history.length}）</summary>
    <label class="search">${icon('search')}<input type="search" autocomplete="off" placeholder="搜索历史公告标题或正文"
      aria-label="搜索${e(provider.name)}的历史公告" data-history-search="${id}" data-focus="history-${id}" value="${e(search)}"></label>
    ${results.length ? results.map(announcementItem).join('') : '<p class="helper" role="status">没有匹配的历史公告</p>'}
  </details>`;
}

function announcementsSection() {
  const feeds = state.announcementFeeds || [];
  const query = searches.announcements.trim();
  const results = state.providers.map((provider) => {
    const feed = feeds.find((item) => item.providerID === provider.id && item.websiteURL === provider.websiteURL
      && (item.accountID == null || provider.accounts.some((account) => account.id === item.accountID)));
    const siteMatches = matches(provider.name, query);
    const items = (feed?.items || []).toSorted((a, b) => publicationTime(b) - publicationTime(a));
    return { provider, feed, items, siteMatches };
  }).filter((row) => row.siteMatches || row.items.some((item) => announcementMatches(item, query)));
  return `<section class="announcements-section"><div class="section-heading"><p>每 30 分钟刷新一次，需登录的公告沿用账号网页登录状态。</p>${button('refreshAnnouncements', state.announcementsRefreshing ? '正在拉取…' : '刷新公告', '', 'small', state.announcementsRefreshing)}</div>
    ${state.announcementCacheError ? `<p class="helper">${e(state.announcementCacheError)}</p>` : ''}
    ${results.length ? results.map(({ provider, feed, items, siteMatches }) => {
      const label = !provider.websiteURL ? '未配置官网' : !feed ? state.announcementsRefreshing ? '正在拉取' : '等待拉取'
        : { succeeded: items.length ? '' : '暂无公告', needsLogin: '需要登录',
          unsupported: '接口暂不支持', failed: '拉取失败' }[feed.status];
      const fetched = feed?.fetchedAt ? '最近成功拉取：' + date(feed.fetchedAt) : '';
      const [latest, ...history] = items;
      return `<article class="announcement-feed">
        <div class="announcement-heading" title="${e(fetched)}">${glassIcon('megaphone')}<h3>${e(provider.name)}</h3>
          ${label ? `<span class="helper">${e(label)}</span>` : ''}${button('provider', '查看账号', attrs(provider.id), 'small quiet')}</div>
        ${feed?.message ? `<p class="helper">${e(feed.message)}</p>` : ''}
        ${fetched && feed.status !== 'succeeded' ? `<p class="helper">${e(fetched)} · 显示上次内容</p>` : ''}
        ${latest ? announcementItem(latest) : ''}
        ${historySection(provider, history, siteMatches ? '' : query)}
      </article>`;
    }).join('') : state.providers.length ? noMatches() : '<p class="helper">添加中转站后，这里会汇总站点公告。</p>'}</section>`;
}

function providerDetail() {
  const p = state.providers.find((v) => v.id === route);
  if (!p) { route = 'dashboard'; return dashboard(); }
  const providerBalances = state.summary.providerBalanceTotals?.[p.id] || [];
  const accounts = matchingAccounts(p);
  return header(p.name, '',
    button('editProvider', '编辑站点', attrs(p.id), '', busy()) + button('batchCheckIn', '批量签到', attrs(p.id), '', !accounts.length || busy())
    + button('addAccount', icon('plus') + '添加账号', attrs(p.id), 'primary', busy()))
    + summaryStrip([p], providerBalances, true)
    + `<section class="provider-info" aria-label="中转站地址">
      <div class="provider-address-row"><span>API 请求地址</span><code title="${e(p.baseURL)}">${e(p.baseURL)}</code>${button('copyAddress', `${icon('copy')}复制`, attrs(p.id), 'small quiet')}</div>
      <div class="provider-address-row"><span>服务商官网</span><code title="${e(p.websiteURL || '未填写')}">${e(p.websiteURL || '未填写')}</code><div class="actions">${p.websiteURL ? button('copyWebsiteAddress', `${icon('copy')}复制`, attrs(p.id), 'small quiet') : ''}${providerLoginAction(p)}</div></div>
    </section>`
    + (p.baseURL.startsWith('http:') || p.websiteURL?.startsWith('http:') ? '<p class="http-note">此站点使用 HTTP，登录资料或 API Key 会通过未加密连接发送。请确认这是可信网络。</p>' : '')
    + (p.accounts.length ? `<div class="section-heading"><h2>账号 ${accounts.length}</h2>${searchControls('accounts')}</div>
      ${accounts.length ? `<div class="account-grid">${accounts.map((a) => accountSection(p, a)).join('')}</div>` : noMatches()}`
      : `<section class="empty-state">${glassIcon('globe')}<h2>为这个站点添加账号</h2><p>账号的登录资料、API Key 和网页登录会话会独立保存。</p></section>`);
}

function providerLoginAction(p) {
  if (!p.websiteURL) return button('editProvider', '补充官网地址', attrs(p.id), 'small', busy());
  if (!p.accounts.length) return button('addAccount', '添加登录账号', attrs(p.id), 'small', busy());
  if (p.accounts.length === 1) {
    const account = p.accounts[0];
    return button('openPortal', `${icon('globe')}网页登录`, attrs(p.id, account.id), 'small', !!state.busy[account.id]);
  }
  return `<details class="provider-login-menu"><summary>选择账号登录</summary><div class="menu-actions">${p.accounts
    .map((account) => button('openPortal', e(account.name), attrs(p.id, account.id), 'small', !!state.busy[account.id])).join('')}</div></details>`;
}

function accountSection(p, a) {
  const ids = attrs(p.id, a.id);
  const filter = keyFilters.get(a.id) || { search: '', enabled: 'all' };
  const keys = visibleKeys(a);
  const enabledKeys = keys.filter((key) => key.isEnabled);
  const selectedCount = enabledKeys.filter((key) => selectedKeys.has(key.id)).length;
  const running = state.busy[a.id];
  const record = a.checkInRecord;
  const completed = completedToday(a);
  const attemptToday = isToday(record?.attemptedAt);
  const retryAvailable = !completed && requiresCheckInVerification(a) && isAgentRouterWebsite(p.websiteURL);
  const badge = completed ? '今日已签到' : attemptToday ? checkInTitle(record) : '今日待签到';
  const badgeClass = completed ? 'success' : !attemptToday ? ''
    : ['failed', 'needsLogin', 'needsGitHubCredentials'].includes(record.status) ? 'error' : 'warning';
  return `<details class="account" data-account-panel="${a.id}"${expandedAccounts.has(a.id) ? ' open' : ''}><summary><div class="account-title">${glassIcon('accounts')}<h2>${e(a.name)}</h2><span>${a.keys.length} 个 Key</span></div>
    <span class="account-balance">${icon('wallet')}${a.balance == null ? '余额未同步' : `余额 ${e(balanceValue(a.balance))} ${e(a.balanceUnit)}`}</span><span class="badge ${running ? 'busy' : badgeClass}">${e(running || (p.websiteURL ? badge : '请补充官网地址'))}</span></summary><div class="account-body">
    <div class="account-meta"><span>登录账号 <strong>${e(a.loginUsername || '未设置')}</strong></span><span>站点模型 <strong>${a.syncedModels.length}</strong></span></div>
    <div class="account-toolbar"><div class="actions primary-account-actions">${button('openPortal', icon('globe') + '网页登录', ids, '', !!running || !p.websiteURL)}${button('sync', icon('refresh') + '同步数据', ids, '', !!running || !p.websiteURL)}${button('checkIn', icon('check') + '签到', ids, '', completed || !!running || !p.websiteURL)}</div>
      <details class="account-actions-menu"><summary>更多操作</summary><div class="menu-actions">${retryAvailable ? button('retryCheckIn', '重新登录领取额度…', ids, 'small', !!running) : ''}${button('probeBalance', '探测余额', ids, 'small', !!running || !p.websiteURL)}${button('copyUsername', '复制账号', ids, 'small quiet', !a.loginUsername)}${button('copyPassword', '复制密码', ids, 'small quiet', !a.hasLoginPassword)}${button('editAccount', '账号设置', ids, 'small', busy())}</div></details>
    </div>
    <div class="key-controls"><label class="search">${icon('search')}<input type="search" placeholder="按 Key 名称搜索" aria-label="${e(a.name)}的 Key 搜索" data-key-search="${a.id}" data-focus="search-${a.id}" value="${e(filter.search)}"></label><select aria-label="按 Key 状态筛选" data-key-filter="${a.id}" data-focus="filter-${a.id}"><option value="all"${filter.enabled === 'all' ? ' selected' : ''}>全部状态</option><option value="enabled"${filter.enabled === 'enabled' ? ' selected' : ''}>仅已启用</option><option value="disabled"${filter.enabled === 'disabled' ? ' selected' : ''}>仅已停用</option></select><div class="actions">${button('batchProbe', `批量测试 ${selectedCount}`, ids, 'small', !selectedCount || busy())}${button('addKey', icon('plus') + '添加 Key', ids, 'small primary', busy())}</div></div>
    ${keys.length ? `<div class="table-wrap"><table><thead><tr><th><input type="checkbox" aria-label="选择当前可见的已启用 Key" data-select-all="${a.id}"${!enabledKeys.length ? ' disabled' : selectedCount === enabledKeys.length ? ' checked' : ''}></th><th>名称 / 密钥</th><th>状态</th><th>最近测试</th><th>操作</th></tr></thead><tbody>${keys.map((k) => keyRow(p, a, k)).join('')}</tbody></table></div>`
      : `<div class="inline-empty">${a.keys.length ? '没有匹配的 Key，请调整搜索或筛选。' : '还没有 API Key。可以手动添加，也可以登录官网后同步。'}</div>`}
    ${a.keys.some((k) => k.availableModels.length) ? `<details class="key-models"><summary>查看各 Key 的可用模型</summary>${a.keys.filter((k) => k.availableModels.length).map((k) => `<p class="helper">${e(k.name)} · ${k.availableModels.length} 个模型</p>${modelTags(k.availableModels)}`).join('')}</details>` : ''}
    ${a.syncedModels.length ? `<details class="key-models"><summary>站点模型目录 · ${a.syncedModels.length} 个模型</summary>${modelTags(a.syncedModels)}</details>` : ''}
    <div class="account-footer">最近同步：${date(a.lastSyncedAt)}<span> · </span>${a.checkInSettings?.isEnabled ? `每日 ${String(a.checkInSettings.hour).padStart(2, '0')}:${String(a.checkInSettings.minute).padStart(2, '0')} 自动签到` : '自动签到未开启'}${record ? ` · 最近签到尝试：${date(record.attemptedAt)}` : ''}${a.balanceProbeRecord ? ` · 余额${a.balanceProbeRecord.status === 'succeeded' ? '探测成功' : a.balanceProbeRecord.status === 'inProgress' ? '探测中断' : '探测失败'}：${date(a.balanceProbeRecord.attemptedAt)}` : ''}${a.balanceProbeRecord?.message ? `<div class="probe-message">${e(a.balanceProbeRecord.message)}</div>` : ''}</div>
  </div></details>`;
}

function keyRow(p, a, k) {
  const ids = attrs(p.id, a.id, k.id);
  const test = k.lastConnectionTest;
  return `<tr><td><input type="checkbox" data-select-key="${k.id}" aria-label="选择 ${e(k.name)}"${!k.isEnabled ? ' disabled' : selectedKeys.has(k.id) ? ' checked' : ''}></td><td class="key-name"><strong>${e(k.name)}</strong><span class="masked">${k.hasSecret ? '••••••••••••' : '尚未保存密钥'}</span>${k.portalSyncStatus === 'missingFromPortal' ? '<span class="helper">最近同步未找到</span>' : ''}</td><td><span class="badge ${k.isEnabled ? 'success' : ''}">${k.isEnabled ? '已启用' : '已停用'}</span></td><td><span class="${test && !test.succeeded ? 'form-error' : ''}">${e(state.busy[k.id] || (test ? test.succeeded ? '连接成功' : '测试失败' : '未测试'))}</span>${test ? `<div class="helper">${date(test.testedAt)}</div>` : ''}</td><td><div class="key-actions">${button('copyKey', icon('copy') + '复制', ids, 'small quiet', !k.hasSecret)}${button('probe', icon('signal') + '测试', ids, 'small', !k.isEnabled || !!state.busy[k.id] || !!state.busy[a.id])}<details class="key-menu"><summary>更多</summary><div class="menu-actions">${button('editKey', '编辑', ids, 'small', busy())}${button('toggleKey', k.isEnabled ? '停用' : '启用', ids, 'small', busy())}${button('exportKey', '导出 JSON', ids, 'small')}${button('deleteKey', '删除', ids, 'small danger', busy())}</div></details></div></td></tr>`;
}

function settings() {
  const update = state.update || { phase: 'portable', currentVersion: state.version };
  const balanceProbe = state.balanceProbeSettings || { isEnabled: false, intervalHours: 24 };
  const updateStatus = {
    idle: '已开启自动检查，将在启动后检查并每 12 小时重试。',
    checking: '正在检查 GitHub 上的 Windows 版本…',
    current: '已是最新版本。',
    available: update.installed
      ? `发现新版本 ${e(update.availableVersion)}。下载后可确认安装。`
      : `发现新版本 ${e(update.availableVersion)}。便携版需下载 ZIP 并替换当前文件夹。`,
    downloading: `正在下载 ${e(update.availableVersion)} · ${update.progress ?? 0}%`,
    downloaded: `版本 ${e(update.availableVersion)} 已下载，准备好后可以重启安装。`,
    installing: '正在启动更新安装程序…',
    error: e(update.error || '检查更新失败，请重试。'),
    portable: '当前运行便携版。检查发现新版时会打开对应 Release 页面下载 ZIP。'
  }[update.phase] || '自动更新已就绪。';
  const updateActions = update.installed
    ? `<div class="actions">${button('checkForUpdates', update.phase === 'checking' ? '正在检查…' : '检查更新', '', '', ['checking', 'downloading', 'installing'].includes(update.phase))}
      ${update.phase === 'available' ? button('downloadUpdate', `下载 ${e(update.availableVersion)}`, '', 'primary') : ''}
      ${update.phase === 'downloaded' ? button('installUpdate', `重启并安装 ${e(update.availableVersion)}`, '', 'primary') : ''}</div>`
    : update.phase === 'available'
      ? button('openWindowsRelease', `下载便携版 ${e(update.availableVersion)}`, '', 'primary')
      : button('checkForUpdates', update.phase === 'checking' ? '正在检查…' : '检查更新', '', '', ['checking', 'downloading', 'installing'].includes(update.phase));
  return header('数据与设置', '备份、迁移和本机运行设置。')
    + `<section class="settings-section"><h2>软件更新</h2><p>当前版本 ${e(update.currentVersion || state.version || '0.1.4')} · ${updateStatus}</p>${updateActions}<p class="helper">应用会在启动时立即检查、每 12 小时复查，并在电脑唤醒后补查。发现新版后必须完成更新才能继续使用；便携版需替换整个应用文件夹。需要网络连接 GitHub。</p></section>`
    + `<section class="settings-section"><h2>加密备份与恢复</h2><p>备份包含全部站点、账号、API Key 和登录凭据，使用独立密码加密。Windows 与 macOS 版本可以互相恢复加密备份。网页登录会话需要重新登录。</p><div class="actions">${button('backup', icon('shield') + '创建加密备份')}${button('restore', '恢复加密备份', '', '', busy())}</div></section>
    <section class="settings-section"><h2>导出资料</h2><p>导出全部信息为 JSON，包含登录密码、GitHub 密码、TOTP 密钥和 API Key 的明文值。用于迁移或自行处理，请将文件保存在可信位置。</p>${button('exportAll', '导出全部信息')}</section>
    <section class="settings-section"><h2>余额探测</h2><p>使用每个账号的独立网页登录会话，只读取账户余额，不同步或修改 API Key。定时任务会在应用运行且电脑唤醒时执行。</p><label class="check-label"><input type="checkbox" id="balanceProbeEnabled"${balanceProbe.isEnabled ? ' checked' : ''}><span>开启定时余额探测</span></label><label class="form-field probe-interval">探测周期<select id="balanceProbeInterval">${[6, 12, 24, 48, 72, 168].map((hours) => `<option value="${hours}"${balanceProbe.intervalHours === hours ? ' selected' : ''}>每 ${hours} 小时</option>`).join('')}</select></label><div class="actions">${button('saveBalanceProbeSettings', '保存探测设置', '', 'primary')}${button('probeAllBalances', '立即探测全部账号')}</div></section>
    <section class="settings-section"><h2>启动与自动签到</h2><p>开启账号的每日签到后，应用会在运行期间检查到期任务。电脑休眠或应用退出时暂停，重新启动或唤醒后补执行当天任务。</p><label class="check-label"><input type="checkbox" id="launchAtLogin"${state.launchAtLogin ? ' checked' : ''}${state.platform !== 'win32' ? ' disabled' : ''}><span>登录 Windows 时启动<span class="helper">便携版请将应用文件夹保存在固定位置。</span></span></label></section>
    <section class="settings-section"><h2>本地数据</h2><p>Windows 使用当前用户的系统凭据保护机制加密本地资料。请使用加密备份在其他电脑或用户之间迁移。</p><code>${e(state.dataDirectory || '')}</code><p class="helper">API 账号聚合 ${e(state.version || '0.1.4')} · Windows 64 位</p></section>`;
}

function updateBanner() {
  const update = state.update;
  if (!update) return '';
  if (update.phase === 'available') return `<aside class="update-banner" role="status"><div><strong>发现 Windows 版 ${e(update.availableVersion)} 更新</strong><span>${update.installed ? '下载完成后会再确认安装。' : '便携版需要下载新版 ZIP 并替换当前文件夹。'}</span></div>${update.installed ? button('downloadUpdate', '下载更新', '', 'primary') : button('openWindowsRelease', '下载便携版', '', 'primary')}<button type="button" class="quiet small" data-action="settings">稍后</button></aside>`;
  if (update.phase === 'downloading') return `<aside class="update-banner" role="status"><div><strong>正在下载版本 ${e(update.availableVersion)}</strong><span>${update.progress ?? 0}%</span></div><progress max="100" value="${update.progress ?? 0}"></progress></aside>`;
  if (update.phase === 'downloaded') return `<aside class="update-banner" role="status"><div><strong>版本 ${e(update.availableVersion)} 已下载</strong><span>选择安装后，应用会退出并运行 Windows 安装程序。</span></div>${button('installUpdate', '重启并安装', '', 'primary')}<button type="button" class="quiet small" data-action="settings">稍后</button></aside>`;
  return '';
}

function field(name, label, value = '', options = {}) {
  return `<label class="form-field">${e(label)}<input name="${name}" type="${options.type || 'text'}" value="${e(value)}"${options.required ? ' required' : ''}${options.minLength ? ` minlength="${options.minLength}"` : ''} maxlength="${options.maxLength || 2048}" placeholder="${e(options.placeholder || '')}" autocomplete="${options.type === 'password' ? 'new-password' : 'off'}"${options.autofocus ? ' autofocus' : ''}>${options.help ? `<span class="helper">${e(options.help)}</span>` : ''}</label>`;
}

function showDialog(context, title, body, submit = '保存') {
  if (batchRunning) { notice('请等待批量操作完成，或先停止批量任务。', true); return; }
  dialogContext = context;
  $('#dialogTitle').textContent = title;
  $('#dialogBody').innerHTML = body;
  $('#dialogError').textContent = '';
  $('#dialogSubmit').textContent = submit;
  $('#dialogSubmit').disabled = false;
  $('#dialogSubmit').hidden = false;
  $('.dialog-heading [data-action="closeDialog"]').hidden = false;
  $('.dialog-actions [data-action="closeDialog"]').textContent = '取消';
  $('#dialogSubmit').className = context.kind?.startsWith('delete') ? 'primary danger' : 'primary';
  if (!$('#editor').open) $('#editor').showModal();
  $('#dialogBody').querySelector('input')?.focus();
}

function providerForm(ids = {}) {
  const p = find(ids).provider;
  const settings = p?.syncSettings || {};
  const syncFields = [['keysEndpoint', 'Key 接口路径', ''], ['keysArrayPath', 'Key 列表字段', 'data'], ['keyNamePath', 'Key 名称字段', 'name'], ['keySecretPath', 'Key 密钥字段', 'key'],
    ['balanceEndpoint', '余额接口路径', ''], ['balancePath', '余额字段', 'data.balance'], ['balanceUnitPath', '余额单位字段', 'data.currency'],
    ['modelsEndpoint', '模型接口路径', ''], ['modelsArrayPath', '模型列表字段', 'data'], ['modelNamePath', '模型名称字段', 'id']];
  showDialog({ kind: 'saveProvider', ...ids }, p ? '编辑中转站' : '添加中转站',
    field('name', '站点名称', p?.name, { required: true, maxLength: 500, autofocus: true })
    + field('websiteURL', '官网地址', p?.websiteURL, { required: true, type: 'url', placeholder: 'https://example.com' })
    + field('baseURL', 'API 请求地址', p?.baseURL, { required: true, type: 'url', placeholder: 'https://api.example.com/v1', help: '填写接口根地址，测试时会在后面添加 /models。' })
    + `<details class="advanced"><summary>高级同步设置（可选）</summary><p class="helper">优先自动识别 New API / One API、Sub2API。特殊站点可填写同源相对接口路径和 JSON 字段，字段用点分隔。</p>${syncFields.map(([name, label, fallback]) => field(name, label, settings[name] ?? fallback)).join('')}</details>`
    + (p ? button('deleteProvider', '删除此站点及其账号', attrs(p.id), 'danger small') : ''));
}

function accountForm(ids) {
  const { provider, account: a } = find(ids);
  const s = a?.checkInSettings || { hour: 9, minute: 0, mode: 'automatic' };
  const autoLogin = provider.websiteURL && ['https://aiapi.52pojie.xyz', 'https://jarvisai.to'].includes(new URL(provider.websiteURL).origin);
  const github = isAgentRouterWebsite(provider.websiteURL);
  const clear = (key, label, exists) => exists ? `<label class="check-label clear-secret"><input type="checkbox" name="${key}">${label}</label>` : '';
  showDialog({ kind: 'saveAccount', ...ids }, a ? '账号设置' : '添加账号',
    field('name', '账号名称', a?.name, { required: true, maxLength: 500 }) + field('loginUsername', '登录账号', a?.loginUsername, { maxLength: 1000 })
    + field('loginPassword', '登录密码', '', { type: 'password', help: a?.hasLoginPassword ? '已保存密码。留空保留原密码。' : '可选，仅在登记官网的可见登录表单中填写；提交由你确认。', maxLength: 65536 })
    + clear('clearLoginPassword', '清除已保存的登录密码', a?.hasLoginPassword)
    + (autoLogin ? `<label class="check-label"><input name="autoLoginEnabled" type="checkbox"${a?.autoLoginEnabled ? ' checked' : ''}>允许自动登录</label><p class="helper">默认仅填入凭据。开启后在此站点登录页自动提交；服务协议和人机验证仍需手动完成。</p>` : '')
    + `<details class="advanced"><summary>每日签到设置</summary><label class="check-label"><input name="checkInEnabled" type="checkbox"${s.isEnabled ? ' checked' : ''}>开启每日自动签到</label><div class="field-row">${field('time', '执行时间', `${String(s.hour).padStart(2, '0')}:${String(s.minute).padStart(2, '0')}`, { type: 'time', required: true })}<label class="form-field">执行方式<select name="mode">${[['automatic', '自动选择'], ['page', '网页点击'], ['background', '后台接口']].map(([key, label]) => `<option value="${key}"${s.mode === key ? ' selected' : ''}>${label}</option>`).join('')}</select></label></div>${field('pagePath', '签到页面路径（可选）', s.pagePath, { placeholder: '/console/checkin' })}${field('buttonSelector', '按钮 CSS 选择器（可选）', s.buttonSelector, { maxLength: 500 })}<p class="helper">使用电脑的本地时区。应用退出或休眠时暂停；每天只自动尝试一次，需要人工验证时请登录官网后手动重试。</p></details>`
    + (github ? `<details class="advanced"><summary>AgentRouter GitHub 登录</summary><label class="check-label"><input name="githubEnabled" type="checkbox"${a?.agentRouterGitHubSettings?.isEnabled ? ' checked' : ''}>允许自动填入此账号的 GitHub 凭据</label>${field('githubUsername', 'GitHub 用户名', a?.agentRouterGitHubSettings?.username)}${field('githubPassword', 'GitHub 密码', '', { type: 'password', help: a?.hasGitHubPassword ? '已保存，留空保留。' : '' })}${clear('clearGitHubPassword', '清除已保存的 GitHub 密码', a?.hasGitHubPassword)}${field('githubTOTPSecret', 'TOTP Base32 设置密钥（可选）', '', { type: 'password', help: '填写固定设置密钥，不是六位动态验证码。留空可在网页登录窗口手动输入验证码。' })}${clear('clearGitHubTOTP', '清除已保存的 TOTP 密钥', a?.hasGitHubTOTP)}</details>` : '')
    + (a ? `<div class="advanced">${button('deleteAccount', '删除此账号及其 Key', attrs(provider.id, a.id), 'danger small')}</div>` : ''));
}

function keyForm(ids) {
  const k = find(ids).key;
  showDialog({ kind: 'saveKey', ...ids }, k ? '编辑 API Key' : '添加 API Key',
    field('name', 'Key 名称', k?.name, { required: true, maxLength: 500 })
    + field('secret', 'API Key', '', { type: 'password', required: !k, maxLength: 65536,
      help: k ? '留空保留原密钥。' : '实际值会加密保存在本机，列表只显示掩码。' }));
}

function backupForm(restore) {
  showDialog({ kind: restore ? 'restore' : 'backup' }, restore ? '恢复加密备份' : '创建加密备份',
    `<p class="muted">${restore ? '输入备份密码，选择文件后会显示资料数量，再确认是否替换当前资料。' : '设置独立备份密码。请保管好密码，丢失后无法恢复此备份。'}</p>`
    + field('password', '备份密码', '', { type: 'password', required: true, minLength: restore ? 1 : 12, maxLength: 1024,
      help: restore ? '' : '至少 12 个字符。' })
    + (restore ? '' : field('confirmPassword', '再次输入密码', '', { type: 'password', required: true, minLength: 12, maxLength: 1024 })),
    restore ? '选择备份文件' : '加密并保存');
}

function confirmDelete(kind, ids) {
  const { provider, account, key } = find(ids);
  const name = key?.name || account?.name || provider?.name;
  const message = '此操作会同时删除关联资料和凭据，且无法撤销。建议先创建加密备份。';
  showDialog({ kind, ...ids }, '确认删除', `<p>删除“${e(name)}”？</p><p class="helper">${message}</p>`, '删除');
}

function batchDialog(providerID) {
  const providers = providerID ? state.providers.filter((p) => p.id === providerID) : state.providers;
  const items = providers.flatMap((p) => p.accounts.map((a) => ({ p, a })));
  showDialog({ kind: 'batchCheckIn' }, '批量签到', `
    <div id="batchChoices">
      <p class="muted">按顺序执行选中的账号，今日已完成的会跳过。停止会在当前账号完成后生效。</p>
      <label class="search">${icon('search')}<input type="search" id="batchSearch" placeholder="搜索站点、账号或 Key 名称" aria-label="搜索待签到账号" autocomplete="off"></label>
      <div class="actions">
        ${button('selectBatch', '全选待签到', '', 'small')}
        ${button('clearBatch', '清空', '', 'small')}
        <span id="batchSelection" aria-live="polite"></span>
      </div>
      <p id="batchEmpty" class="helper" hidden>没有匹配的结果，请调整搜索条件。</p>
      <div id="batchAgentRouterRetryOption" hidden>
        <label class="check-label"><input type="checkbox" id="batchAgentRouterRetry" checked><span id="batchAgentRouterRetryLabel"></span></label>
        <p class="helper">会先退出这些账号的官网会话，再重新登录。取消勾选可只核验结果。</p>
      </div>
    </div>
    <section class="batch-progress-hero" id="batchProgressHero" hidden>
      <div id="batchAnimation"></div>
      <div class="batch-progress-copy">
        <strong id="batchProgressTitle" aria-live="polite">准备开始</strong>
        <span id="batchProgressAccount" aria-live="polite">每完成一个账号后继续下一个。</span>
        <progress id="batchProgressMeter" value="0" max="1" aria-label="批量签到进度"></progress>
        <span id="batchProgressCount">0 / 0</span>
      </div>
    </section>
    <h3 id="batchRecordsHeading" class="batch-records-heading" hidden>签到记录</h3>
    <div class="batch-list">${items.map(({ p, a }) => {
      const reason = !p.websiteURL ? '请补充官网地址' : completedToday(a) ? '今日已签到' : state.busy[a.id];
      const selected = providerID ? accountMatches(p, a, searches.accounts, scopes.accounts)
        : section !== 'providers' || accountMatches(p, a, siteMatches(p, searches.providers) ? '' : searches.providers, scopes.providers);
      return `<div class="batch-item">
        <label><input type="checkbox" name="batchAccount" value="${e(a.id)}" data-provider="${e(p.id)}"
          data-provider-name="${e(p.name)}" data-account-name="${e(a.name)}"${reason ? ' disabled' : selected ? ' checked' : ''}>
          ${e(p.name)} / ${e(a.name)}</label>
        <span class="batch-status is-pending" data-batch-status="${e(a.id)}">${e(reason || '待签到')}</span>
      </div>`;
    }).join('')}</div>`, '开始签到');
  updateBatchSelection();
}

function updateBatchSelection(action) {
  if (batchRunning || !$('#batchSearch')) return;
  const query = $('#batchSearch').value.trim();
  let selected = 0;
  let hidden = 0;
  let visible = 0;
  let eligible = 0;
  let retryCount = 0;
  const retryEnabled = $('#batchAgentRouterRetry').checked;
  for (const input of document.querySelectorAll('[name="batchAccount"]')) {
    const { provider, account } = find({ providerID: input.dataset.provider, accountID: input.value });
    const show = account && (matches(provider.name, query) || accountMatches(provider, account, query, 'all'));
    input.closest('.batch-item').hidden = !show;
    if (show) visible++;
    if (show && !input.disabled) eligible++;
    if (action === 'select') input.checked = show && !input.disabled;
    if (action === 'clear') input.checked = false;
    const pending = Boolean(account && !input.disabled && requiresCheckInVerification(account));
    const canRetry = pending && isAgentRouterWebsite(provider.websiteURL);
    input.dataset.retryUnconfirmed = String(canRetry);
    if (pending) {
      input.closest('.batch-item').querySelector('.batch-status').textContent = canRetry && retryEnabled
        ? '待确认 · 重新登录' : '待确认 · 仅核验';
    }
    if (input.checked) {
      selected++;
      if (canRetry) retryCount++;
      if (!show) hidden++;
    }
  }
  $('#batchEmpty').hidden = visible > 0;
  const select = $('#batchChoices [data-action="selectBatch"]');
  select.textContent = query ? '只选搜索结果' : '全选待签到';
  select.disabled = !eligible;
  $('#batchChoices [data-action="clearBatch"]').disabled = !selected;
  $('#batchSelection').textContent = `已选 ${selected} 个账号` + (hidden ? `，其中 ${hidden} 个在搜索结果外` : '');
  $('#batchAgentRouterRetryOption').hidden = retryCount === 0;
  $('#batchAgentRouterRetryLabel').textContent = `为 ${retryCount} 个待确认的 AgentRouter 账号重新登录领取`;
  $('#dialogSubmit').textContent = retryCount && retryEnabled ? '签到并重登' : '开始签到';
  $('#dialogError').textContent = '';
}

async function performBatchCheckIn() {
  if (batchRunning) return;
  const items = [...$('#dialogBody').querySelectorAll('input[name="batchAccount"]:checked:enabled')].map((v) => ({
    providerID: v.dataset.provider,
    providerName: v.dataset.providerName,
    accountID: v.value,
    accountName: v.dataset.accountName,
    retryUnconfirmed: $('#batchAgentRouterRetry').checked && v.dataset.retryUnconfirmed === 'true'
  }));
  if (!items.length) throw new Error('请至少选择一个账号。');
  $('#batchChoices').hidden = true;
  batchRunning = true;
  batchStop = false;
  $('#dialogSubmit').disabled = true;
  $('#dialogSubmit').textContent = '正在签到…';
  $('#dialogSubmit').hidden = true;
  $('.dialog-heading [data-action="closeDialog"]').hidden = true;
  const stopButton = $('.dialog-actions [data-action="closeDialog"]');
  stopButton.textContent = '完成当前项后停止';
  $('#dialogBody').querySelectorAll('input[name="batchAccount"]').forEach((input) => {
    input.disabled = true;
    const status = document.querySelector(`[data-batch-status="${input.value}"]`);
    input.closest('.batch-item').hidden = true;
    status.className = 'batch-status is-pending';
    status.textContent = '等待签到';
    status.setAttribute('role', 'status');
    status.setAttribute('aria-live', 'polite');
  });
  const hero = $('#batchProgressHero');
  hero.hidden = false;
  $('#batchRecordsHeading').hidden = false;
  const stopAnimation = startBatchAnimation();
  const batchList = $('.batch-list');
  batchList.classList.add('is-progress');
  const progressTitle = $('#batchProgressTitle');
  const progressAccount = $('#batchProgressAccount');
  const progressMeter = $('#batchProgressMeter');
  const progressCount = $('#batchProgressCount');
  progressMeter.max = items.length;
  progressCount.textContent = `0 / ${items.length}`;
  let processedCount = 0;
  try {
    for (let index = 0; index < items.length; index += 1) {
      if (batchStop) break;
      const ids = items[index];
      const statusTarget = document.querySelector('[data-batch-status="' + ids.accountID + '"]');
      const currentRow = statusTarget.closest('.batch-item');
      progressTitle.textContent = `正在签到 ${index + 1} / ${items.length}`;
      progressAccount.textContent = `${ids.providerName} / ${ids.accountName}`;
      progressAccount.title = progressAccount.textContent;
      statusTarget.className = 'batch-status is-running';
      statusTarget.textContent = '正在签到';
      currentRow.hidden = false;
      currentRow?.classList.add('is-current');
      batchList.scrollTo({
        top: batchList.scrollHeight, behavior: checkInMotionPreference.matches ? 'instant' : 'smooth'
      });
      try {
        const result = await invoke('checkIn', {
          providerID: ids.providerID, accountID: ids.accountID, retryUnconfirmed: ids.retryUnconfirmed
        });
        statusTarget.textContent = checkInTitle(result);
        statusTarget.title = result.message;
        statusTarget.className = `batch-status ${['succeeded', 'alreadyCompleted'].includes(result.status) ? 'is-complete' : 'is-warning'}`;
      } catch (error) {
        statusTarget.textContent = error.message;
        statusTarget.className = 'batch-status is-warning';
      }
      currentRow?.classList.remove('is-current');
      processedCount += 1;
      progressMeter.value = processedCount;
      progressCount.textContent = `${processedCount} / ${items.length}`;
    }
  } finally {
    stopAnimation();
    progressAccount.removeAttribute('title');
    const stopped = batchStop && processedCount < items.length;
    progressTitle.textContent = stopped ? '批量签到已停止' : '批量签到完成';
    progressAccount.textContent = `已处理 ${processedCount} / ${items.length} 个账号${stopped ? `，剩余 ${items.length - processedCount} 个未执行` : ''}，签到记录见下方。`;
    batchRunning = false;
    $('#dialogSubmit').textContent = stopped ? '已停止' : '已完成';
    $('.dialog-heading [data-action="closeDialog"]').hidden = false;
    stopButton.textContent = '关闭';
    render();
  }
}

function navigate(destination) {
  if (route !== destination && !$('#toast').classList.contains('error')) $('#toast').hidden = true;
  route = destination;
  $('#main').scrollTop = 0;
  render();
}

function openProvider(id, fromResults = false) {
  const site = state.providers.find((provider) => provider.id === id);
  if (!site) return;
  if (fromResults) $('#providerSearch').value = '';
  searches.accounts = fromResults && !siteMatches(site, searches.providers) ? searches.providers : '';
  scopes.accounts = fromResults ? scopes.providers : 'all';
  navigate(id);
}

const handlers = {
  dashboard: () => navigate('dashboard'),
  settings: () => navigate('settings'),
  communitySites: () => navigate('communitySites'),
  openResult: (ids) => openProvider(ids.providerID, true),
  toggleLayout: () => {
    usesList = !usesList;
    localStorage.setItem('workbench.providerList', String(usesList));
    render();
  },
  togglePending: () => {
    const dashboard = route === 'dashboard';
    const scope = dashboard ? 'providers' : 'accounts';
    const active = (!dashboard || section === 'providers') && scopes[scope] === 'pending';
    if (dashboard) section = 'providers';
    scopes[scope] = active ? 'all' : 'pending';
    render();
  },
  clearFilters: () => {
    const name = route === 'dashboard' ? section : route === 'communitySites' ? route : 'accounts';
    searches[name] = '';
    if (scopes[name]) scopes[name] = 'all';
    render();
    $('#main [data-search]')?.focus();
  },
  copyModel: async (_, target) => {
    await navigator.clipboard.writeText(target.dataset.model);
    notice('已复制模型名称。');
  },
  refreshCommunitySites: () => invoke('refreshCommunitySites'),
  refreshAnnouncements: () => invoke('refreshAnnouncements'),
  openVpnSettings: () => invoke('openVpnSettings'),
  provider: (ids) => openProvider(ids.providerID),
  addProvider: () => providerForm(), editProvider: (ids) => providerForm(ids),
  copyCommunityInvitation: (ids) => invoke('copyCommunitySite', { ...ids, field: 'invitationURL' }),
  copyCommunityAPI: (ids) => invoke('copyCommunitySite', { ...ids, field: 'apiBaseURL' }),
  createProviderFromCommunitySite: async (ids) => {
    const result = await invoke('createProviderFromCommunitySite', ids);
    $('#providerSearch').value = '';
    openProvider(result.createdProviderID);
  },
  addAccount: (ids) => accountForm(ids), editAccount: (ids) => accountForm(ids),
  addKey: (ids) => keyForm(ids), editKey: (ids) => keyForm(ids),
  deleteProvider: (ids) => confirmDelete('deleteProvider', ids), deleteAccount: (ids) => confirmDelete('deleteAccount', ids), deleteKey: (ids) => confirmDelete('deleteKey', ids),
  closeDialog: () => { if (batchRunning) { batchStop = true; notice('已请求停止，当前账号完成后不再执行后续项。'); } else $('#editor').close(); },
  openPortal: (ids) => invoke('openPortal', ids), sync: (ids) => invoke('sync', ids), checkIn: (ids) => invoke('checkIn', ids), probe: (ids) => invoke('probe', ids),
  retryCheckIn: (ids) => showDialog({ kind: 'retryCheckIn', ...ids }, '重新登录领取额度？',
    '<p>将退出此账号的 AgentRouter 会话并重新进行 GitHub 登录，由官网判断是否发放今日额度。</p><p class="helper">请先确认此前的待确认操作未到账；普通签到仍只核验结果。</p>', '重新登录领取额度'),
  probeBalance: (ids) => invoke('probeBalance', ids),
  probeAllBalances: async () => {
    if (balanceProbeBatchRunning) return;
    balanceProbeBatchRunning = true;
    render();
    try { return await invoke('probeAllBalances'); }
    finally { balanceProbeBatchRunning = false; render(); }
  },
  saveBalanceProbeSettings: () => invoke('updateBalanceProbeSettings', {
    isEnabled: $('#balanceProbeEnabled').checked,
    intervalHours: Number($('#balanceProbeInterval').value)
  }),
  checkForUpdates: () => invoke('checkForUpdates'), downloadUpdate: () => invoke('downloadUpdate'),
  installUpdate: () => invoke('installUpdate'), openWindowsRelease: () => invoke('openWindowsRelease'),
  copyAddress: (ids) => invoke('copy', { ...ids, kind: 'apiAddress' }),
  copyWebsiteAddress: (ids) => invoke('copy', { ...ids, kind: 'websiteAddress' }),
  copyUsername: (ids) => invoke('copy', { ...ids, kind: 'username' }),
  copyPassword: (ids) => invoke('copy', { ...ids, kind: 'password' }), copyKey: (ids) => invoke('copy', { ...ids, kind: 'key' }),
  toggleKey: (ids) => invoke('setKeyEnabled', { ...ids, isEnabled: !find(ids).key.isEnabled }),
  backup: () => backupForm(false), restore: () => backupForm(true), exportAll: () => invoke('exportJSON'), exportKey: (ids) => invoke('exportJSON', ids),
  batchCheckIn: (ids) => batchDialog(ids.providerID),
  selectBatch: () => updateBatchSelection('select'),
  clearBatch: () => updateBatchSelection('clear'),
  batchProbe: async (ids) => {
    const keys = visibleKeys(find(ids).account).filter((key) => key.isEnabled && selectedKeys.has(key.id));
    if (!keys.length || busy()) return;
    batchRunning = true; render();
    let passed = 0;
    try { for (const k of keys) { try { await invoke('probe', { ...ids, keyID: k.id }); passed++; } catch { /* Each failure is persisted beside its key. */ } } }
    finally { batchRunning = false; render(); }
    notice(`批量测试完成：${passed} 个成功，${keys.length - passed} 个失败。`, passed < keys.length);
  }
};

document.addEventListener('click', async (event) => {
  const tab = event.target.closest('[data-section]');
  if (tab) {
    section = tab.dataset.section;
    render();
    return;
  }
  const target = event.target.closest('[data-action]');
  if (!target || target.disabled) return;
  const ids = { providerID: target.dataset.provider, accountID: target.dataset.account, keyID: target.dataset.key,
    communitySiteID: target.dataset.communitySite };
  try { await handlers[target.dataset.action]?.(ids, target); }
  catch (error) { notice(error.message, true); }
});

$('#editorForm').addEventListener('submit', async (event) => {
  event.preventDefault();
  const context = dialogContext;
  const values = new FormData(event.target);
  const value = (name) => String(values.get(name) ?? '');
  const checked = (name) => values.has(name);
  const input = { providerID: context.providerID, accountID: context.accountID, keyID: context.keyID };
  $('#dialogError').textContent = '';
  if (context.kind === 'batchCheckIn') {
    try { await performBatchCheckIn(); }
    catch (error) { $('#dialogError').textContent = error.message; }
    return;
  }
  $('#dialogSubmit').disabled = true;
  try {
    if (context.kind === 'retryCheckIn') {
      await invoke('checkIn', { ...input, retryUnconfirmed: true });
      $('#editor').close();
      return;
    } else if (context.kind === 'saveProvider') {
      Object.assign(input, { name: value('name'), websiteURL: value('websiteURL'), baseURL: value('baseURL') });
      input.syncSettings = Object.fromEntries(['keysEndpoint', 'keysArrayPath', 'keyNamePath', 'keySecretPath', 'balanceEndpoint', 'balancePath', 'balanceUnitPath', 'modelsEndpoint', 'modelsArrayPath', 'modelNamePath'].map((key) => [key, value(key)]));
    } else if (context.kind === 'saveAccount') {
      const [hour, minute] = value('time').split(':').map(Number);
      Object.assign(input, { name: value('name'), loginUsername: value('loginUsername'), loginPassword: checked('clearLoginPassword') ? null : value('loginPassword'),
        autoLoginEnabled: checked('autoLoginEnabled'),
        checkInSettings: { isEnabled: checked('checkInEnabled'), hour, minute, mode: value('mode'), pagePath: value('pagePath'), buttonSelector: value('buttonSelector') } });
      if (values.has('githubUsername')) Object.assign(input, {
        agentRouterGitHubSettings: { isEnabled: checked('githubEnabled'), username: value('githubUsername') },
        githubPassword: checked('clearGitHubPassword') ? null : value('githubPassword'),
        githubTOTPSecret: checked('clearGitHubTOTP') ? null : value('githubTOTPSecret')
      });
    } else if (context.kind === 'saveKey') Object.assign(input, { name: value('name'), secret: value('secret') });
    else if (context.kind === 'backup' || context.kind === 'restore') {
      if (context.kind === 'backup' && value('password') !== value('confirmPassword')) throw new Error('两次输入的密码不一致。');
      input.password = value('password');
      $('#dialogSubmit').textContent = '正在处理…';
    }
    const result = await invoke(context.kind, input);
    if (result?.canceled) return;
    if (context.kind === 'saveAccount' && !context.accountID) {
      searches.accounts = '';
      scopes.accounts = 'all';
      render();
    }
    if (context.kind === 'saveKey' && !context.keyID) {
      keyFilters.delete(context.accountID);
      clearSelectedKeys(context.accountID);
      render();
    }
    $('#editor').close();
    $('#editorForm').reset();
    $('#dialogBody').innerHTML = '';
    if (!result?.message) notice(context.kind.startsWith('delete') ? '资料已删除。' : '资料已保存。');
  } catch (error) { $('#dialogError').textContent = error.message; }
  finally {
    if (context.kind !== 'batchCheckIn') {
      $('#dialogSubmit').disabled = false;
      $('#dialogSubmit').textContent = ['backup', 'restore'].includes(context.kind) ? context.kind === 'restore' ? '选择备份文件' : '加密并保存' : context.kind.startsWith('delete') ? '删除' : '保存';
    }
  }
});

$('#editor').addEventListener('cancel', (event) => { if (batchRunning) { event.preventDefault(); batchStop = true; } });
$('#editor').addEventListener('close', () => { if (!batchRunning) { $('#editorForm').reset(); $('#dialogBody').innerHTML = ''; } });
function clearSelectedKeys(accountID) {
  const account = state.providers.flatMap((provider) => provider.accounts).find((item) => item.id === accountID);
  for (const key of account?.keys || []) selectedKeys.delete(key.id);
}

document.addEventListener('keydown', (event) => {
  if (event.isComposing || state.update?.mandatory) return;
  if ((event.ctrlKey || event.metaKey) && !$('#editor').open && ['1', '2'].includes(event.key)) {
    event.preventDefault();
    navigate(event.key === '1' ? 'dashboard' : 'communitySites');
    return;
  }
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'f') {
    const search = $('#editor').open ? $('#batchSearch') : $('#main [data-search]') || $('#providerSearch');
    if (search) {
      event.preventDefault();
      search.focus();
      search.select();
    }
  }
  if (event.key === 'Enter' && event.target.id === 'batchSearch') event.preventDefault();
  if (event.key === 'Enter' && event.target.id === 'providerSearch') {
    $('#providers [data-action="provider"]')?.click();
  }
});

function handleSearch(target) {
  const { keySearch, search, historySearch } = target.dataset;
  if (target.id === 'batchSearch') { updateBatchSelection(); return; }
  if (target.id === 'providerSearch') { renderSidebarProviders(); return; }
  if (search) {
    searches[search] = target.value;
    render();
  } else if (historySearch) {
    const history = announcementHistory.get(historySearch);
    history.search = target.value;
    history.open = true;
    render();
  } else if (keySearch) {
    clearSelectedKeys(keySearch);
    keyFilters.set(keySearch, { ...(keyFilters.get(keySearch) || { enabled: 'all' }), search: target.value });
    render();
  }
}

document.addEventListener('input', (event) => {
  if (!event.isComposing) handleSearch(event.target);
});
document.addEventListener('compositionend', (event) => handleSearch(event.target));
document.addEventListener('change', async (event) => {
  const target = event.target;
  if (target.dataset.scope) {
    scopes[target.dataset.scope] = target.value;
    render();
  }
  if (target.name === 'batchAccount' || target.id === 'batchAgentRouterRetry') updateBatchSelection();
  if (target.dataset.keyFilter) {
    const id = target.dataset.keyFilter;
    clearSelectedKeys(id);
    keyFilters.set(id, { ...(keyFilters.get(id) || { search: '' }), enabled: target.value });
    render();
  }
  if (target.dataset.selectKey) {
    if (target.checked) selectedKeys.add(target.dataset.selectKey);
    else selectedKeys.delete(target.dataset.selectKey);
    render();
  }
  if (target.dataset.selectAll) {
    const account = state.providers.flatMap((p) => p.accounts).find((a) => a.id === target.dataset.selectAll);
    for (const key of visibleKeys(account).filter((item) => item.isEnabled)) {
      if (target.checked) selectedKeys.add(key.id);
      else selectedKeys.delete(key.id);
    }
    render();
  }
  if (target.id === 'launchAtLogin') {
    try { await invoke('launchAtLogin', { enabled: target.checked }); }
    catch (error) { target.checked = !target.checked; notice(error.message, true); }
  }
});
document.addEventListener('toggle', (event) => {
  const history = announcementHistory.get(event.target.dataset?.history);
  if (history && event.target.isConnected) history.open = event.target.open;
  const id = event.target.dataset?.accountPanel;
  if (id && event.target.isConnected) event.target.open ? expandedAccounts.add(id) : expandedAccounts.delete(id);
}, true);

if (window.hub) {
  window.hub.onState((next) => { state = next; render(); });
  window.hub.onNotice(({ message, error }) => notice(message, error));
  invoke('getState').catch((error) => { $('#main').innerHTML = `<div class="loading-state" role="alert">${e(error.message)}<p>请退出应用后重试，原有资料会保留。</p></div>`; });
} else {
  $('#main').innerHTML = '<div class="loading-state" role="alert">无法连接本地应用服务。请通过 APIAccountHub.exe 启动应用。</div>';
}
