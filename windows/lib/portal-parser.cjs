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

function keys(value, depth = 0) {
  if (depth > 9 || !successful(value)) return null;
  if (!Array.isArray(value) && Array.isArray(value.items) && Number(value.total) > value.items.length) return null;
  if (Array.isArray(value)) {
    if (!value.length) return [];
    if (value.some((item) => field(item, secretNames) !== undefined)) {
      const result = value.flatMap((item) => {
        const secret = field(item, secretNames);
        if (typeof secret !== 'string' || !secret || /\*|…|\.\.\./.test(secret)) return [];
        return [{ name: String(field(item, nameFields) || '同步密钥').slice(0, 500), secret }];
      });
      return result.length ? result : null;
    }
    return null;
  }
  for (const name of ['items', 'tokens', 'keys', 'list', 'records', 'results', 'data']) {
    const nested = field(value, [name]);
    if (nested && typeof nested === 'object') {
      const result = keys(nested, depth + 1);
      if (result !== null) return result;
    }
  }
  return null;
}

function balance(value, depth = 0, inheritedUnit) {
  if (depth > 9 || !successful(value) || Array.isArray(value)) return null;
  const unit = field(value, ['unit', 'currency', 'balanceunit', 'quotaunit']) ?? inheritedUnit;
  for (const name of ['balance', 'availablebalance', 'remainingbalance', 'walletbalance', 'quota', 'remainingquota', 'credit', 'credits']) {
    const raw = field(value, [name]);
    const amount = raw && typeof raw === 'object' ? (raw.amount ?? raw.value) : raw;
    if (['number', 'string'].includes(typeof amount) && String(amount).trim() && Number.isFinite(Number(amount))) {
      return { value: String(amount), unit: String(raw?.currency ?? raw?.unit ?? unit ?? (/quota|credit/.test(name) ? '额度' : '')) };
    }
  }
  for (const name of ['data', 'result', 'payload', 'user', 'userinfo', 'currentuser', 'account', 'accountinfo',
    'currentaccount', 'profile', 'wallet', 'walletinfo', 'billing', 'balanceinfo', 'summary', 'overview', 'accountsummary', 'usersummary']) {
    const result = balance(field(value, [name]), depth + 1, unit);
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

function parse(category, body, settings, configured = false) {
  if (!successful(body)) return null;
  if (!configured) return ({ keys, balance, models })[category](body);
  if (category === 'keys') {
    const list = resolve(body, settings.keysArrayPath);
    if (!Array.isArray(list) || (Array.isArray(body.data?.items) && Number(body.data.total) > body.data.items.length)) return null;
    const result = list.flatMap((item) => {
      const secret = resolve(item, settings.keySecretPath);
      if (typeof secret !== 'string' || !secret || /\*|…|\.\.\./.test(secret)) return [];
      return [{ name: String(resolve(item, settings.keyNamePath) || '同步密钥').slice(0, 500), secret }];
    });
    return !list.length || result.length ? result : null;
  }
  if (category === 'balance') {
    const amount = resolve(body, settings.balancePath);
    return ['number', 'string'].includes(typeof amount) && Number.isFinite(Number(amount))
      ? { value: String(amount), unit: String(resolve(body, settings.balanceUnitPath) ?? '') } : null;
  }
  const list = resolve(body, settings.modelsArrayPath);
  return Array.isArray(list) ? models(list.map((item) => typeof item === 'string' ? item : resolve(item, settings.modelNamePath))) : null;
}

module.exports = { keys, balance, models, parse, resolve };
