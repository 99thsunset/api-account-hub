async function fetchPortalAnnouncements(expectedOrigin, websiteURL) {
    const reply = (status, items = [], message = '') => JSON.stringify({ status, items, message });
    let website;
    try { website = new URL(websiteURL); } catch { return reply('failed', [], '官网地址无效。'); }
    if (location.origin !== expectedOrigin || website.origin !== expectedOrigin || website.username || website.password) {
        return reply('needsLogin', [], '请在此账号的网页登录窗口完成登录后刷新公告。');
    }
    if (website.protocol !== 'https:') {
        return reply('failed', [], '官网使用未加密连接，已停止公告请求以保护网页登录会话。');
    }

    const plainText = (value, maximum) => String(value ?? '')
        .replace(/<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, '')
        .replace(/<br\s*\/?\s*>|<\/(?:p|div|li|h[1-6])\s*>/gi, '\n')
        .replace(/<[^>]+>/g, '')
        .replace(/&(?:nbsp|amp|lt|gt|quot|apos);|&#(?:x[0-9a-f]+|[0-9]+);/gi, (entity) => {
            const named = { '&nbsp;': ' ', '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&apos;': "'" };
            if (named[entity.toLowerCase()] !== undefined) return named[entity.toLowerCase()];
            const number = entity.slice(2, -1);
            const code = /^x/i.test(number) ? parseInt(number.slice(1), 16) : Number(number);
            return code > 0 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff) ? String.fromCodePoint(code) : '';
        }).replace(/\r\n?/g, '\n').replace(/\n{3,}/g, '\n\n').trim().slice(0, maximum);
    const date = (value) => {
        if (value == null || value === '') return null;
        const timestamp = typeof value === 'string' && /^[0-9]{10,13}$/.test(value) ? Number(value) : value;
        const parsed = new Date(typeof timestamp === 'number' && timestamp < 1e12 ? timestamp * 1000 : timestamp);
        return Number.isFinite(parsed.getTime()) ? parsed.toISOString() : null;
    };
    const prefix = website.pathname.replace(/\/+$/, '');
    const candidates = [...new Set(['/api/v1/announcements', '/api/notice']
        .flatMap((path) => prefix ? [prefix + path, path] : [path]))];
    let needsLogin = false;
    let failure = '';
    for (const path of candidates) {
        const url = new URL(path, expectedOrigin);
        if (url.origin !== expectedOrigin) continue;
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 8000);
        try {
            const headers = { Accept: 'application/json', 'Cache-Control': 'no-cache' };
            // Sub2API uses this browser-session token, never an API key from the account vault.
            const token = localStorage.getItem('auth_token');
            if (token && path.endsWith('/api/v1/announcements')) headers.Authorization = `Bearer ${token}`;
            const response = await fetch(url.href, { method: 'GET', credentials: 'same-origin',
                redirect: 'error', cache: 'no-store', headers, signal: controller.signal });
            if (response.status === 401 || response.status === 403) { needsLogin = true; continue; }
            if (response.status === 404 || response.status === 405) continue;
            if (!response.ok) { failure = `公告接口返回 HTTP ${response.status}，请稍后刷新。`; continue; }
            if (!/\bapplication\/(?:[\w.-]+\+)?json\b/i.test(response.headers.get('content-type') || '')) continue;
            const limit = 512000;
            if (Number(response.headers.get('content-length')) > limit) {
                failure = '公告响应超过 512 KB，已停止读取。'; continue;
            }
            const reader = response.body.getReader();
            const chunks = [];
            let size = 0;
            try {
                for (;;) {
                    const { value, done } = await reader.read();
                    if (done) break;
                    size += value.byteLength;
                    if (size > limit) {
                        controller.abort();
                        throw new Error('oversized');
                    }
                    chunks.push(value);
                }
            } finally {
                reader.releaseLock();
            }
            const data = new Uint8Array(size);
            let offset = 0;
            for (const chunk of chunks) { data.set(chunk, offset); offset += chunk.byteLength; }
            let body;
            try { body = JSON.parse(new TextDecoder().decode(data)); } catch { failure = '公告接口返回了无效 JSON。'; continue; }
            if (body?.success === false || body?.error || (typeof body?.code === 'number' && body.code !== 0 && body.code !== 200)) {
                failure = '公告接口未返回成功结果。'; continue;
            }
            if (path.endsWith('/api/notice')) {
                if (body?.success !== true || typeof body.data !== 'string') continue;
                const content = plainText(body.data, 12000);
                return reply('succeeded', content ? [{ id: 'notice', title: '站点公告', content, publishedAt: null }] : []);
            }
            const records = Array.isArray(body) ? body : Array.isArray(body?.data) ? body.data : body?.data?.items;
            if (!Array.isArray(records)) continue;
            const seen = new Set();
            const items = [];
            for (const record of records.slice(0, 100)) {
                if (!record || typeof record !== 'object' || !['string', 'number'].includes(typeof record.id)
                    || typeof record.title !== 'string' || typeof record.content !== 'string') {
                    return reply('failed', [], '公告列表格式无效，已保留上次内容。');
                }
                const id = String(record.id).slice(0, 200);
                if (!id || seen.has(id)) continue;
                seen.add(id);
                items.push({ id, title: plainText(record.title, 200) || '站点公告',
                    content: plainText(record.content, 12000),
                    publishedAt: date(record.published_at ?? record.created_at ?? record.starts_at) });
            }
            // A pinned or unordered feed may put the newest announcement after the cache limit.
            items.sort((a, b) => (b.publishedAt || '').localeCompare(a.publishedAt || ''));
            return reply('succeeded', items.slice(0, 20));
        } catch (error) {
            failure = error?.message === 'oversized' ? '公告响应超过 512 KB，已停止读取。'
                : controller.signal.aborted ? '公告读取超时，请检查网络后刷新。' : '公告读取失败，请检查网络后刷新。';
        } finally { clearTimeout(timer); }
    }
    if (needsLogin) return reply('needsLogin', [], '登录已失效或公告需要登录，请在账号网页登录后刷新。');
    return failure ? reply('failed', [], failure) : reply('unsupported', [], '未识别到支持的公告接口，可在站点官网查看。');
}
