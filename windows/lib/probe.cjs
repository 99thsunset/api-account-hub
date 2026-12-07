'use strict';
const http = require('node:http');
const https = require('node:https');
const { address } = require('./domain.cjs');
const MAX_BODY = 2000000;

function probe(baseURL, secret, options = {}) {
  if (typeof secret !== 'string' || !secret || /[\r\n]/.test(secret)) return Promise.reject(new Error('API Key 无效或未保存。'));
  const url = new URL(`${address(baseURL, 'API 地址')}/models`);
  return new Promise((resolve, reject) => {
    let complete = false;
    const finish = (error, result) => {
      if (complete) return;
      complete = true;
      clearTimeout(timer);
      error ? reject(error) : resolve(result);
    };
    const request = (url.protocol === 'https:' ? https : http).get(url, {
      headers: { Authorization: `Bearer ${secret}`, Accept: 'application/json', 'Accept-Encoding': 'identity' }
    }, (response) => {
      if (response.statusCode >= 300 && response.statusCode < 400) {
        finish(new Error('接口发生重定向，已停止发送凭据；请核对 API 地址。'));
        response.destroy(); return;
      }
      if (Number(response.headers['content-length']) > MAX_BODY) {
        finish(new Error('接口响应超过 2 MB。')); response.destroy(); return;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        const message = response.statusCode === 401 || response.statusCode === 403
          ? '认证失败，请核对 API Key 及站点权限。' : `接口返回 HTTP ${response.statusCode}，请核对 API 地址。`;
        finish(new Error(message)); response.destroy(); return;
      }
      const chunks = [];
      let length = 0;
      response.on('data', (chunk) => {
        length += chunk.length;
        if (length > MAX_BODY) { finish(new Error('接口响应超过 2 MB。')); response.destroy(); }
        else chunks.push(chunk);
      });
      response.on('error', () => finish(new Error('读取响应失败，请检查网络连接。')));
      response.on('end', () => {
        try {
          const body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
          if (!Array.isArray(body.data)) throw new Error('invalid');
          const models = [...new Set(body.data.map((v) => v?.id).filter((v) => typeof v === 'string' && v.length <= 1000))].sort();
          finish(null, { models, message: `连接成功，可访问 ${models.length} 个模型。` });
        } catch { finish(new Error('接口未返回 OpenAI 兼容的模型列表。')); }
      });
    });
    const timer = setTimeout(() => { finish(new Error('接口测试超时，请检查网络或 API 地址。')); request.destroy(); }, options.timeout ?? 15000);
    request.on('error', () => finish(new Error('无法连接接口，请检查网络、证书和 API 地址。')));
  });
}

module.exports = { probe };
