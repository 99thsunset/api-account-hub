'use strict';

function installPortalSync(expectedOrigin) {
  if (location.origin !== expectedOrigin || window.__iApiWindowsSync) return;
  const maximumBody = 2000000;
  const cache = [];
  const headers = {};
  const allowedHeaders = new Set(['authorization', 'new-api-user', 'x-csrf-token', 'x-xsrf-token']);
  const originalFetch = window.fetch;
  const excluded = /(?:^|\/)(?:login|logout|auth|oauth|session|password|register)(?:\/|$)/i;
  const sameOrigin = (value) => {
    try { const url = new URL(value, location.href); return url.origin === expectedOrigin ? url : null; }
    catch { return null; }
  };
  const eligible = (url) => url && (!excluded.test(url.pathname) || /\/auth\/me\/?$/i.test(url.pathname));
  const rememberHeaders = (value) => new Headers(value).forEach((v, k) => {
    if (allowedHeaders.has(k.toLowerCase()) && v.length <= 8192) headers[k.toLowerCase()] = v;
  });
  const read = async (response) => {
    if (Number(response.headers.get('content-length')) > maximumBody) throw new Error('接口响应超过 2 MB。');
    const reader = response.body?.getReader();
    if (!reader) throw new Error('接口响应为空。');
    let length = 0;
    const chunks = [];
    try {
      while (true) {
        const chunk = await reader.read();
        if (chunk.done) break;
        length += chunk.value.byteLength;
        if (length > maximumBody) { await reader.cancel(); throw new Error('接口响应超过 2 MB。'); }
        chunks.push(chunk.value);
      }
    } finally { reader.releaseLock(); }
    const bytes = new Uint8Array(length);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
    return new TextDecoder().decode(bytes);
  };
  const remember = (url, text) => {
    if (!eligible(url) || new TextEncoder().encode(text).length > maximumBody) return;
    if (!/"(?:balance|quota|credits?|available_balance|remaining_balance|models|groups|tokens|keys|items|key|token|api_key)"\s*:/i.test(text)) return;
    try { JSON.parse(text); } catch { return; }
    const path = url.pathname + url.search;
    const prior = cache.findIndex((v) => v.path === path);
    if (prior >= 0) cache.splice(prior, 1);
    cache.push({ path, body: text });
    while (cache.length > 64 || cache.reduce((sum, v) => sum + new TextEncoder().encode(v.body).length, 0) > 8000000) cache.shift();
  };
  window.fetch = function(input, init) {
    const url = sameOrigin(typeof input === 'string' || input instanceof URL ? String(input) : input?.url);
    const method = String(init?.method || input?.method || 'GET').toUpperCase();
    const promise = originalFetch.apply(this, arguments);
    promise.then(async (response) => {
      if (!url || method !== 'GET' || !response.ok) return;
      if (url.pathname.includes('/api/')) rememberHeaders(init?.headers || input?.headers || {});
      if (eligible(url) && /json/i.test(response.headers.get('content-type') || '')) {
        try { remember(url, await read(response.clone())); } catch { /* Oversized or non-JSON portal traffic is not cached. */ }
      }
    }).catch(() => {});
    return promise;
  };
  const open = XMLHttpRequest.prototype.open;
  const send = XMLHttpRequest.prototype.send;
  const setHeader = XMLHttpRequest.prototype.setRequestHeader;
  const requests = new WeakMap();
  XMLHttpRequest.prototype.open = function(method, value) {
    requests.set(this, { method: String(method).toUpperCase(), url: sameOrigin(value), headers: {} });
    return open.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function(name, value) {
    const request = requests.get(this);
    if (request && allowedHeaders.has(String(name).toLowerCase())) request.headers[name] = value;
    return setHeader.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function() {
    const request = requests.get(this);
    if (request) this.addEventListener('load', () => {
      if (!request.url || request.method !== 'GET' || this.status < 200 || this.status >= 300) return;
      rememberHeaders(request.headers);
      try {
        if (!/json/i.test(this.getResponseHeader('content-type') || '')) return;
        const body = this.responseType === 'json' ? JSON.stringify(this.response) : this.responseText;
        remember(request.url, body);
      } catch { /* Binary XHR responses are outside the JSON capture contract. */ }
    }, { once: true });
    return send.apply(this, arguments);
  };
  async function request(path, paginated) {
    if (location.origin !== expectedOrigin) throw new Error('请返回服务商官网后再同步。');
    const url = sameOrigin(path);
    if (!url || url.hash || url.username || url.password) throw new Error('同步接口必须与官网同源。');
    const fetchJSON = async (target) => {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 15000);
      try {
        const response = await originalFetch.call(window, target, { method: 'GET', credentials: 'include',
          redirect: 'error', cache: 'no-store', headers: { ...headers, Accept: 'application/json' }, signal: controller.signal });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        return JSON.parse(await read(response));
      } finally { clearTimeout(timer); }
    };
    if (!paginated) return fetchJSON(url.href);
    const all = [];
    let first;
    for (let page = 1; page <= 10; page++) {
      url.searchParams.set('page', String(page));
      url.searchParams.set('page_size', '100');
      const body = await fetchJSON(url.href);
      if (!Array.isArray(body?.data?.items) || body.success === false) throw new Error('分页列表无效，未写入部分数据。');
      first ??= body;
      all.push(...body.data.items);
      if (new TextEncoder().encode(JSON.stringify(all)).length > maximumBody) throw new Error('Key 汇总响应超过 2 MB。');
      const total = first.data.total == null ? null : Number(first.data.total);
      const complete = Number.isFinite(total) && total !== null ? all.length >= total : body.data.items.length < 100;
      if (complete) {
        const merged = { ...first, data: { ...first.data, items: all } };
        if (new TextEncoder().encode(JSON.stringify(merged)).length > maximumBody) throw new Error('Key 汇总响应超过 2 MB。');
        return merged;
      }
    }
    throw new Error('Key 分页超过 1000 条，未写入部分数据。');
  }
  window.__iApiWindowsSync = { captured: () => cache.slice(), clear: () => { cache.length = 0; }, request };
}

function fillPortalCredentials(expectedOrigin, username, password) {
  if (location.origin !== expectedOrigin) return false;
  const visible = (field) => field.getClientRects().length > 0 && !field.disabled && !field.readOnly
    && getComputedStyle(field).visibility !== 'hidden';
  const fields = [...document.querySelectorAll('input')].filter(visible);
  const pass = fields.find((v) => v.autocomplete === 'current-password')
    || fields.find((v) => v.type === 'password' && v.autocomplete !== 'new-password');
  if (!pass) return false;
  const container = pass.closest('form') || document;
  const users = [...container.querySelectorAll('input')].filter(visible);
  const user = users.find((v) => ['username', 'email'].includes(v.autocomplete))
    || users.find((v) => /email|user|login|account/i.test(`${v.name} ${v.id} ${v.placeholder}`) && ['text', 'email'].includes(v.type));
  const set = (field, value) => {
    if (!field || !value) return;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, value);
    field.dispatchEvent(new Event('input', { bubbles: true }));
    field.dispatchEvent(new Event('change', { bubbles: true }));
  };
  set(user, username); set(pass, password);
  return true;
}
