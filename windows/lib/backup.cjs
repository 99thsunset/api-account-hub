'use strict';

const { randomBytes, pbkdf2, createCipheriv, createDecipheriv } = require('node:crypto');
const { promisify } = require('node:util');
const { normalizeSnapshot } = require('./domain.cjs');
const derive = promisify(pbkdf2);
const AAD = Buffer.from('APIAccountHub encrypted backup v1');
const ITERATIONS = 600000;
const MAX_ARCHIVE = 32000000;
const MAX_PLAINTEXT = 24000000;

async function encrypt(snapshot, password) {
  if (typeof password !== 'string' || [...password].length < 12 || Buffer.byteLength(password) > 1024) {
    throw new Error('备份密码至少需要 12 个字符，且不能超过 1024 字节。');
  }
  const plaintext = Buffer.from(JSON.stringify(normalizeSnapshot(snapshot)));
  if (plaintext.length > MAX_PLAINTEXT) throw new Error('备份超过允许大小。');
  const salt = randomBytes(16);
  const nonce = randomBytes(12);
  const key = await derive(password, salt, ITERATIONS, 32, 'sha256');
  try {
    const cipher = createCipheriv('aes-256-gcm', key, nonce);
    cipher.setAAD(AAD);
    const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
    const sealedData = Buffer.concat([nonce, ciphertext, cipher.getAuthTag()]);
    const archive = Buffer.from(JSON.stringify({ version: 1, iterations: ITERATIONS,
      salt: salt.toString('base64'), sealedData: sealedData.toString('base64') }));
    if (archive.length > MAX_ARCHIVE) throw new Error('备份超过允许大小。');
    return archive;
  } finally { key.fill(0); plaintext.fill(0); }
}

async function decrypt(data, password) {
  if (!Buffer.isBuffer(data) || data.length === 0 || data.length > MAX_ARCHIVE) throw new Error('备份文件大小无效。');
  if (typeof password !== 'string' || !password || Buffer.byteLength(password) > 1024) throw new Error('备份密码无效。');
  let envelope;
  try { envelope = JSON.parse(data.toString('utf8')); } catch { throw new Error('备份文件格式无效。'); }
  if (envelope.version !== 1 || envelope.iterations !== ITERATIONS
    || typeof envelope.salt !== 'string' || typeof envelope.sealedData !== 'string') throw new Error('备份版本或格式无效。');
  const salt = Buffer.from(envelope.salt, 'base64');
  const sealed = Buffer.from(envelope.sealedData, 'base64');
  if (salt.length !== 16 || sealed.length < 28 || sealed.length - 28 > MAX_PLAINTEXT) throw new Error('备份文件格式无效。');
  const key = await derive(password, salt, ITERATIONS, 32, 'sha256');
  let plaintext;
  try {
    const cipher = createDecipheriv('aes-256-gcm', key, sealed.subarray(0, 12));
    cipher.setAAD(AAD);
    cipher.setAuthTag(sealed.subarray(-16));
    try { plaintext = Buffer.concat([cipher.update(sealed.subarray(12, -16)), cipher.final()]); }
    catch { throw new Error('密码不正确或备份文件已损坏。'); }
    let snapshot;
    try { snapshot = JSON.parse(plaintext.toString('utf8')); } catch { throw new Error('备份内容无效。'); }
    return normalizeSnapshot(snapshot);
  } finally { key.fill(0); plaintext?.fill(0); }
}

module.exports = { encrypt, decrypt, MAX_ARCHIVE };
