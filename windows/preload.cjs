'use strict';
const { contextBridge, ipcRenderer } = require('electron');
const allowed = new Set(['getState', 'saveProvider', 'deleteProvider',
  'createProviderFromCommunitySite', 'saveAccount', 'deleteAccount', 'saveKey',
  'deleteKey', 'setKeyEnabled', 'openPortal', 'copy', 'probe', 'probeBalance', 'probeAllBalances',
  'updateBalanceProbeSettings', 'sync', 'checkIn', 'backup', 'restore', 'exportJSON',
  'launchAtLogin', 'checkForUpdates', 'downloadUpdate', 'installUpdate', 'openWindowsRelease', 'copyCommunitySite',
  'refreshCommunitySites', 'refreshAnnouncements', 'openVpnSettings']);
contextBridge.exposeInMainWorld('hub', {
  invoke: async (name, input = {}) => {
    if (!allowed.has(name)) throw new Error('不支持的操作。');
    const reply = await ipcRenderer.invoke('hub:action', name, input);
    if (!reply.ok) throw new Error(reply.error);
    return reply.value;
  },
  onState: (callback) => { ipcRenderer.on('hub:state', (_event, value) => callback(value)); },
  onNotice: (callback) => { ipcRenderer.on('hub:notice', (_event, value) => callback(value)); }
});
