'use strict';

const normalize = (value) => value.toLowerCase().replace(/[_-]/g, '');
const field = (value, names) => {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return undefined;
  const entry = Object.entries(value).find(([key]) => names.includes(normalize(key)));
  return entry?.[1];
};
const successful = (value) => value && value.success !== false && value.error == null
  && (value.code == null || [0, 200, '0', '200'].includes(value.code));
const secretNames = ['key', 'token', 'secret', 'apikey', 'accesstoken', 'accesskey', 'keyvalue', 'tokenvalue'];
const nameFields = ['name', 'keyname', 'tokenname', 'label', 'title', 'remark', 'description'];
const normalizeSecret = (value, usesNewAPITokenFormat = false) => {
  const secret = value.trim();
  return usesNewAPITokenFormat && secret && !secret.startsWith('sk-') ? `sk-${secret}` : secret;
};
const usesTokenFormat = (endpoint = '') => /\/api\/token\/?$/.test(endpoint.split('?')[0]);

function keys(value, depth = 0, usesNewAPITokenFormat = false) {
  if (depth > 9 || !successful(value)) return null;
  if (!Array.isArray(value) && Array.isArray(value.items) && Number(value.total) > value.items.length) return null;
  if (Array.isArray(value)) {
    if (!value.length) return [];
    if (value.some((item) => field(item, secretNames) !== undefined)) {
      const result = value.flatMap((item) => {
        const secret = field(item, secretNames);
        if (typeof secret !== 'string' || !secret || /\*|…|\.\.\./.test(secret)) return [];
        return [{ name: String(field(item, nameFields) || '同步密钥').slice(0, 500),
          secret: normalizeSecret(secret, usesNewAPITokenFormat), usesNewAPITokenFormat }];
      });
      return result.length ? result : null;
    }
    return null;
  }
  for (const name of ['items', 'tokens', 'keys', 'list', 'records', 'results', 'data']) {
    const nested = field(value, [name]);
    if (nested && typeof nested === 'object') {
      const result = keys(nested, depth + 1, usesNewAPITokenFormat);
      if (result !== null) return result;
    }
  }
  return null;
}

function quotaConversion(status) {
  const data = status?.data;
  const ratio = data?.quota_per_unit;
  return successful(status) && status.success === true && data?.display_in_currency === true
    && ['number', 'string'].includes(typeof ratio) && Number.isFinite(Number(ratio)) && Number(ratio) > 0
    ? Number(ratio) : null;
}

function convertedBalance(amount, name, unit, conversion) {
  if (['quota', 'remainquota', 'remainingquota', 'availablequota'].includes(normalize(name))
    && (!unit || unit === '额度') && conversion > 0 && Number.isFinite(Number(amount) / conversion)) {
    return { value: String(Number(amount) / conversion), unit: 'USD' };
  }
  return { value: String(amount), unit: String(unit ?? (/quota|credit/.test(name) ? '额度' : '')) };
}

function balance(value, depth = 0, inheritedUnit, conversion = null) {
  if (depth > 9 || !successful(value) || Array.isArray(value)) return null;
  const unit = field(value, ['unit', 'currency', 'balanceunit', 'quotaunit']) ?? inheritedUnit;
  for (const name of ['balance', 'availablebalance', 'remainingbalance', 'walletbalance', 'remainquota', 'remainingquota', 'availablequota', 'quota', 'credit', 'credits']) {
    const raw = field(value, [name]);
    const amount = raw && typeof raw === 'object' ? (raw.amount ?? raw.value) : raw;
    if (['number', 'string'].includes(typeof amount) && String(amount).trim() && Number.isFinite(Number(amount))) {
      return convertedBalance(amount, name, raw?.currency ?? raw?.unit ?? unit, conversion);
    }
  }
  for (const name of ['data', 'result', 'payload', 'user', 'userinfo', 'currentuser', 'account', 'accountinfo',
    'currentaccount', 'profile', 'wallet', 'walletinfo', 'billing', 'balanceinfo', 'summary', 'overview', 'accountsummary', 'usersummary']) {
    const result = balance(field(value, [name]), depth + 1, unit, conversion);
    if (result) return result;
  }
  return null;
}

function models(value, depth = 0) {
  if (depth > 9 || !successful(value)) return null;
  if (Array.isArray(value)) {
    if (!value.length) return [];
    const groups = value.flatMap((item) => Array.isArray(item?.models) ? models(item.models, depth + 1) ?? [] : []);
    if (groups.length) return [...new Set(groups)].sort();
    const names = value.map((item) => typeof item === 'string' ? item : item?.id ?? item?.model_name ?? item?.name)
      .filter((item) => typeof item === 'string' && item.length <= 1000);
    return names.length === value.length ? [...new Set(names)].sort() : null;
  }
  for (const name of ['models', 'groups', 'data', 'items', 'list', 'result']) {
    if (!Object.hasOwn(value, name)) continue;
    const result = models(value[name], depth + 1);
    if (result !== null) return result;
  }
  return null;
}

function resolve(value, path) {
  if (!path) return value;
  return path.split('.').reduce((current, key) => current && typeof current === 'object'
    && Object.hasOwn(current, key) ? current[key] : undefined, value);
}

function parse(category, body, settings, configured = false, context = {}) {
  if (!successful(body)) return null;
  if (!configured) {
    if (category === 'keys') return keys(body, 0, usesTokenFormat(context.endpoint));
    if (category === 'balance') return balance(body, 0, undefined, context.quotaConversion);
    return models(body);
  }
  if (category === 'keys') {
    const list = resolve(body, settings.keysArrayPath);
    if (!Array.isArray(list) || (Array.isArray(body.data?.items) && Number(body.data.total) > body.data.items.length)) return null;
    const result = list.flatMap((item) => {
      const secret = resolve(item, settings.keySecretPath);
      if (typeof secret !== 'string' || !secret || /\*|…|\.\.\./.test(secret)) return [];
      const usesNewAPITokenFormat = usesTokenFormat(context.endpoint);
      return [{ name: String(resolve(item, settings.keyNamePath) || '同步密钥').slice(0, 500),
        secret: normalizeSecret(secret, usesNewAPITokenFormat), usesNewAPITokenFormat }];
    });
    return !list.length || result.length ? result : null;
  }
  if (category === 'balance') {
    const amount = resolve(body, settings.balancePath);
    return ['number', 'string'].includes(typeof amount) && Number.isFinite(Number(amount))
      ? convertedBalance(amount, settings.balancePath.split(/[./]/).at(-1),
        resolve(body, settings.balanceUnitPath), context.quotaConversion) : null;
  }
  const list = resolve(body, settings.modelsArrayPath);
  return Array.isArray(list) ? models(list.map((item) => typeof item === 'string' ? item : resolve(item, settings.modelNamePath))) : null;
}

module.exports = { keys, balance, models, parse, resolve, normalizeSecret, quotaConversion };
