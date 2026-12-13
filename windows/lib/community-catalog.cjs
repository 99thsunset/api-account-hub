'use strict';

const fs = require('node:fs');
const path = require('node:path');
const d = require('./domain.cjs');

const CATALOG_URL = 'https://raw.githubusercontent.com/99thsunset/api-account-hub/main/community-sites.json';
const MAX_DOCUMENT_SIZE = 512_000;

function parseSites(document) {
  if (!document || typeof document !== 'object' || document.version !== 1 || !Array.isArray(document.sites)) {
    throw new Error('公益站目录格式或版本无效。');
  }
  return d.communitySiteEntries(document.sites.map((site) => ({ ...site, createdAt: site.createdAt ?? -978307200 })));
}

class CommunityCatalogLoader {
  constructor({ cachePath, fetcher = globalThis.fetch, url = CATALOG_URL } = {}) {
    if (typeof cachePath !== 'string' || !cachePath) throw new Error('公益站目录缓存路径无效。');
    this.cachePath = cachePath;
    this.fetcher = fetcher;
    this.url = url;
  }

  loadCached() {
    try {
      const cache = JSON.parse(fs.readFileSync(this.cachePath, 'utf8'));
      if (cache.version !== 1 || typeof cache.updatedAt !== 'string' || !Number.isFinite(Date.parse(cache.updatedAt))) return null;
      return { sites: parseSites({ version: 1, sites: cache.sites }), updatedAt: cache.updatedAt };
    } catch {
      return null;
    }
  }

  async refresh() {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 10000);
    try {
      const response = await this.fetcher(this.url, {
        cache: 'no-store',
        headers: { 'Cache-Control': 'no-cache', Pragma: 'no-cache' },
        signal: controller.signal
      });
      if (!response?.ok) throw new Error(`公益站目录下载失败：HTTP ${response?.status ?? '无响应'}。`);
      const data = Buffer.from(await response.arrayBuffer());
      if (data.length > MAX_DOCUMENT_SIZE) throw new Error('公益站目录文件超过大小限制。');
      const sites = parseSites(JSON.parse(data.toString('utf8')));
      const updatedAt = new Date().toISOString();
      this.writeCache({ version: 1, updatedAt, sites });
      return { sites, updatedAt };
    } finally {
      clearTimeout(timeout);
    }
  }

  writeCache(value) {
    fs.mkdirSync(path.dirname(this.cachePath), { recursive: true, mode: 0o700 });
    const temporaryPath = `${this.cachePath}.${process.pid}.${Date.now()}.tmp`;
    try {
      fs.writeFileSync(temporaryPath, JSON.stringify(value), { flag: 'wx', mode: 0o600 });
      fs.renameSync(temporaryPath, this.cachePath);
    } finally {
      try { fs.unlinkSync(temporaryPath); } catch (error) { if (error.code !== 'ENOENT') throw error; }
    }
  }
}

module.exports = { CATALOG_URL, CommunityCatalogLoader, parseSites };
