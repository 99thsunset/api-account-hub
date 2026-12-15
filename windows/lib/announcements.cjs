'use strict';

const fs = require('node:fs');
const { atomicWrite } = require('./store.cjs');
const REFRESH_INTERVAL = 30 * 60 * 1000;
const MAX_CACHE_SIZE = 2_000_000;
const statuses = new Set(['succeeded', 'needsLogin', 'unsupported', 'failed']);

function belongs(feed, provider) {
  return feed.providerID === provider.id && feed.websiteURL === provider.websiteURL
    && (feed.accountID == null || provider.accounts.some((account) => account.id === feed.accountID));
}

class SiteAnnouncements {
  constructor({ cachePath, providers, fetcher, onChange = () => {}, now = () => Date.now() }) {
    this.cachePath = cachePath;
    this.providers = providers;
    this.fetcher = fetcher;
    this.onChange = onChange;
    this.now = now;
    this.feeds = [];
    this.refreshing = false;
    this.lastAttemptAt = null;
    this.cacheError = null;
    this.runID = 0;
    try {
      if (fs.statSync(cachePath).size > MAX_CACHE_SIZE) return;
      const cache = JSON.parse(fs.readFileSync(cachePath, 'utf8'));
      if (cache.version !== 1 || !Array.isArray(cache.feeds)) return;
      const seen = new Set();
      this.feeds = cache.feeds.filter((feed) => {
        if (!feed || !statuses.has(feed.status) || !Array.isArray(feed.items) || feed.items.length > 20
          || !Number.isFinite(Date.parse(feed.attemptedAt)) || (feed.fetchedAt && !Number.isFinite(Date.parse(feed.fetchedAt)))
          || typeof feed.message !== 'string' || !feed.items.every((item) => item && typeof item.id === 'string'
            && typeof item.title === 'string' && item.title.length <= 200 && typeof item.content === 'string'
            && item.content.length <= 12000) || seen.has(feed.providerID)) return false;
        seen.add(feed.providerID);
        return this.providers().some((provider) => belongs(feed, provider));
      });
    } catch (error) {
      if (error.code !== 'ENOENT') this.cacheError = '公告缓存不可用，正在等待重新拉取。';
    }
  }

  snapshot() {
    return { announcementFeeds: structuredClone(this.feeds.filter((feed) => this.providers().some((provider) => belongs(feed, provider)))),
      announcementsRefreshing: this.refreshing, announcementCacheError: this.cacheError };
  }

  due() {
    return this.lastAttemptAt === null || this.now() - this.lastAttemptAt >= REFRESH_INTERVAL
      || this.providers().some((provider) => provider.websiteURL && !this.snapshot().announcementFeeds.some((feed) => feed.providerID === provider.id));
  }

  reset() {
    this.runID++;
    this.refreshing = false;
    this.lastAttemptAt = null;
    this.feeds = [];
    this.cacheError = null;
    try { atomicWrite(this.cachePath, JSON.stringify({ version: 1, feeds: [] })); }
    catch { this.cacheError = '无法清除旧公告缓存。'; }
  }

  stop() {
    this.runID++;
    this.refreshing = false;
  }

  async refresh({ force = false } = {}) {
    if (this.refreshing || (!force && !this.due())) return this.snapshot();
    const runID = ++this.runID;
    const providers = structuredClone(this.providers().filter((provider) => provider.websiteURL));
    this.refreshing = true;
    this.lastAttemptAt = this.now();
    this.cacheError = null;
    this.feeds = this.snapshot().announcementFeeds;
    this.onChange();
    try {
      for (const provider of providers) {
        let reply = { status: 'failed', items: [], message: '公告读取失败，请稍后刷新。' };
        let accountID = null;
        const accounts = provider.accounts.length ? [...provider.accounts] : [null];
        const cachedAccount = this.feeds.find((feed) => feed.providerID === provider.id)?.accountID;
        const cachedIndex = accounts.findIndex((account) => account?.id === cachedAccount);
        if (cachedIndex > 0) accounts.unshift(accounts.splice(cachedIndex, 1)[0]);
        for (const account of accounts) {
          accountID = account?.id ?? null;
          try { reply = await this.fetcher(provider.id, accountID); }
          catch { reply = { status: 'failed', items: [], message: '公告读取失败，请检查网络或在账号网页登录后刷新。' }; }
          if (this.runID !== runID) return this.snapshot();
          if (reply.status !== 'needsLogin') break;
        }
        const current = this.providers().find((item) => item.id === provider.id);
        if (!current || current.websiteURL !== provider.websiteURL
          || (accountID !== null && !current.accounts.some((account) => account.id === accountID))) continue;
        const old = this.feeds.find((feed) => belongs(feed, current));
        const success = reply.status === 'succeeded';
        const feed = { providerID: provider.id, websiteURL: provider.websiteURL,
          accountID: success ? accountID : old?.accountID ?? accountID,
          items: success ? reply.items : old?.items ?? [], fetchedAt: success ? new Date(this.now()).toISOString() : old?.fetchedAt ?? null,
          attemptedAt: new Date(this.now()).toISOString(), status: reply.status, message: reply.message };
        this.feeds = this.feeds.filter((item) => item.providerID !== provider.id).concat(feed);
        this.onChange();
      }
      if (this.runID !== runID) return this.snapshot();
      this.feeds = this.snapshot().announcementFeeds;
      try {
        const data = JSON.stringify({ version: 1, feeds: this.feeds });
        if (Buffer.byteLength(data) > MAX_CACHE_SIZE) throw new Error('cache too large');
        atomicWrite(this.cachePath, data);
      } catch { this.cacheError = '公告缓存保存失败，本次内容仅在软件运行期间保留。'; }
    } finally {
      if (this.runID === runID) { this.refreshing = false; this.onChange(); }
    }
    return this.snapshot();
  }
}

module.exports = { SiteAnnouncements, REFRESH_INTERVAL };
