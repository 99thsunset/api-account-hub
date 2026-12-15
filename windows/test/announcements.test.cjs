'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { SiteAnnouncements, REFRESH_INTERVAL } = require('../lib/announcements.cjs');

function setup(fetcher) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'api-account-hub-announcements-'));
  const provider = { id: 'provider-1', websiteURL: 'https://openminds.one', accounts: [{ id: 'account-1' }, { id: 'account-2' }] };
  let now = Date.UTC(2026, 0, 1);
  const instance = new SiteAnnouncements({ cachePath: path.join(directory, 'feed.json'), providers: () => [provider], fetcher, now: () => now });
  return { directory, provider, instance, advance: (amount) => { now += amount; } };
}

test('启动时拉取、间隔期不重复请求，到期后刷新', async () => {
  let calls = 0;
  const fixture = setup(async () => { calls++; return { status: 'succeeded', items: [], message: '' }; });
  assert.equal(fixture.instance.due(), true);
  await fixture.instance.refresh();
  assert.equal(calls, 1);
  assert.equal(fixture.instance.due(), false);
  fixture.advance(REFRESH_INTERVAL - 1);
  assert.equal(fixture.instance.due(), false);
  fixture.advance(1);
  assert.equal(fixture.instance.due(), true);
  await fixture.instance.refresh();
  assert.equal(calls, 2);
  fs.rmSync(fixture.directory, { recursive: true, force: true });
});

test('重置或恢复资料后忽略仍在等待的旧公告结果', async () => {
  let complete;
  const fixture = setup(() => new Promise((resolve) => { complete = resolve; }));
  const pending = fixture.instance.refresh();
  assert.equal(fixture.instance.refreshing, true);
  await fixture.instance.refresh();
  fixture.instance.reset();
  complete({ status: 'succeeded', items: [{ id: 'old', title: '旧资料公告', content: '旧内容', publishedAt: null }], message: '' });
  await pending;
  assert.deepEqual(fixture.instance.snapshot().announcementFeeds, []);
  assert.equal(fixture.instance.refreshing, false);
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(fixture.directory, 'feed.json'), 'utf8')).feeds, []);
  fs.rmSync(fixture.directory, { recursive: true, force: true });
});

test('登录失效可尝试同站其他账号，网络失败保留上次公告并写入缓存', async () => {
  let round = 0;
  const fixture = setup(async (_providerID, accountID) => {
    if (round === 0 && accountID === 'account-1') return { status: 'needsLogin', items: [], message: '需要登录' };
    if (round === 0) return { status: 'succeeded', items: [{ id: 'n1', title: '维护', content: '窗口', publishedAt: null }], message: '' };
    return { status: 'failed', items: [], message: '网络不可用' };
  });
  await fixture.instance.refresh();
  assert.equal(fixture.instance.snapshot().announcementFeeds[0].accountID, 'account-2');
  round = 1;
  await fixture.instance.refresh({ force: true });
  const feed = fixture.instance.snapshot().announcementFeeds[0];
  assert.equal(feed.status, 'failed');
  assert.equal(feed.items[0].id, 'n1');
  assert.equal(feed.fetchedAt, new Date(Date.UTC(2026, 0, 1)).toISOString());
  const restored = new SiteAnnouncements({ cachePath: path.join(fixture.directory, 'feed.json'),
    providers: () => [fixture.provider], fetcher: async () => ({ status: 'failed', items: [], message: '' }) });
  assert.equal(restored.snapshot().announcementFeeds[0].items[0].id, 'n1');
  fixture.instance.reset();
  assert.deepEqual(fixture.instance.snapshot().announcementFeeds, []);
  fs.rmSync(fixture.directory, { recursive: true, force: true });
});
