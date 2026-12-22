'use strict';
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
for (const name of ['PortalCheckIn.js', 'PortalLogin.js', 'AgentRouterGitHubLogin.js', 'PortalAnnouncements.js', 'egg-handoff-loading.mp4', 'egg-handoff-loading-poster.jpg', 'api-queue-checkin.mp4', 'api-queue-checkin-poster.jpg', 'egg-loading-credits.txt']) {
  const source = path.join(root, '..', 'Sources', 'APIAccountHub', 'Resources', name);
  const target = path.join(root, 'assets', name);
  fs.copyFileSync(source, target);
  if (!fs.readFileSync(source).equals(fs.readFileSync(target))) throw new Error(`资源复制校验失败：${name}`);
}
for (const name of ['icon.png', 'icon.ico']) {
  if (!fs.existsSync(path.join(root, 'assets', name))) throw new Error(`缺少应用图标：${name}`);
}
console.log('Windows 资源已准备，共享脚本、签到动画与封面和 macOS 源文件一致。');
