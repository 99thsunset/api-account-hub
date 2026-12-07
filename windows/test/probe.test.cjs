'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { probe } = require('../lib/probe.cjs');

async function serve(t, handler) {
  const server = http.createServer(handler);
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
  t.after(() => { server.closeAllConnections(); server.close(); });
  return `http://127.0.0.1:${server.address().port}`;
}

test('接口测试保持路径前缀，只发送 Bearer 到登记地址并解析模型', async (t) => {
  const baseURL = await serve(t, (req, res) => {
    assert.equal(req.url, '/prefix/v1/models');
    assert.equal(req.headers.authorization, 'Bearer synthetic-probe-key');
    res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify({ data: [{ id: 'model-a' }, { id: 'model-a' }, { id: 'model-b' }] }));
  });
  const result = await probe(`${baseURL}/prefix/v1`, 'synthetic-probe-key');
  assert.deepEqual(result.models, ['model-a', 'model-b']);
});

test('接口重定向不被跟随，因此不会向第二地址发送凭据', async (t) => {
  let redirected = false;
  const destination = await serve(t, (_req, res) => { redirected = true; res.end('{}'); });
  const origin = await serve(t, (_req, res) => { res.writeHead(302, { Location: destination }); res.end(); });
  await assert.rejects(probe(origin, 'synthetic-probe-key'), /重定向/);
  assert.equal(redirected, false);
});

test('声明大小和分块流超过 2 MB 时停止读取', async (t) => {
  const declared = await serve(t, (_req, res) => { res.writeHead(200, { 'Content-Length': '2000001' }); res.flushHeaders(); });
  await assert.rejects(probe(declared, 'synthetic-probe-key'), /超过 2 MB/);
  const streamed = await serve(t, (_req, res) => { res.writeHead(200); res.end('x'.repeat(2000001)); });
  await assert.rejects(probe(streamed, 'synthetic-probe-key'), /超过 2 MB/);
});

test('持续等待的响应受整个请求超时约束，认证失败不会返回站点正文', async (t) => {
  const stalled = await serve(t, (_req, res) => { res.writeHead(200); res.write('{'); });
  await assert.rejects(probe(stalled, 'synthetic-probe-key', { timeout: 50 }), /超时/);
  const unauthorized = await serve(t, (_req, res) => { res.writeHead(401); res.end('synthetic-sensitive-response'); });
  await assert.rejects(probe(unauthorized, 'synthetic-probe-key'), (error) => /认证失败/.test(error.message) && !error.message.includes('synthetic-sensitive'));
});
