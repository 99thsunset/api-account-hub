'use strict';
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const asar = require('@electron/asar');
const { NtExecutable, NtExecutableResource, Resource } = require('resedit');
const root = path.resolve(__dirname, '..');
const output = path.join(root, 'dist');
const unpacked = path.join(output, 'win-unpacked');
const executable = fs.readFileSync(path.join(unpacked, 'APIAccountHub.exe'));
assert.equal(executable.toString('ascii', 0, 2), 'MZ');
const pe = executable.readUInt32LE(0x3c);
assert.equal(executable.toString('ascii', pe, pe + 4), 'PE\0\0');
assert.equal(executable.readUInt16LE(pe + 4), 0x8664, '可执行文件必须是 Windows x64');
const resources = NtExecutableResource.from(NtExecutable.from(executable));
const version = Resource.VersionInfo.fromEntries(resources.entries)[0];
assert.ok(version, '可执行文件缺少版本资源');
assert.equal(version.getStringValues(version.getAllLanguagesForStringValues()[0]).ProductName, 'API账号聚合');
const appVersion = require(path.join(root, 'package.json')).version;
const portableOnly = process.argv.includes('--portable-only');
const archive = path.join(unpacked, 'resources', 'app.asar');
let count = 0;
function compare(directory) {
  for (const entry of fs.readdirSync(path.join(root, directory), { withFileTypes: true })) {
    const relative = path.join(directory, entry.name);
    if (entry.isDirectory()) compare(relative);
    else { assert.ok(asar.extractFile(archive, relative).equals(fs.readFileSync(path.join(root, relative))), `打包资源过期：${relative}`); count++; }
  }
}
for (const file of ['main.cjs', 'preload.cjs']) {
  assert.ok(asar.extractFile(archive, file).equals(fs.readFileSync(path.join(root, file))), `打包代码过期：${file}`); count++;
}
for (const directory of ['lib', 'renderer', 'assets']) compare(directory);
for (const name of ['PortalCheckIn.js', 'PortalLogin.js', 'AgentRouterGitHubLogin.js', 'PortalAnnouncements.js', 'egg-handoff-loading.mp4', 'egg-handoff-loading-poster.jpg', 'api-queue-checkin.mp4', 'api-queue-checkin-poster.jpg', 'egg-loading-credits.txt']) {
  const source = path.join(root, '..', 'Sources', 'APIAccountHub', 'Resources', name);
  assert.ok(asar.extractFile(archive, `assets/${name}`).equals(fs.readFileSync(source)), `共享脚本不一致：${name}`);
}
const installer = `APIAccountHub-${appVersion}-windows-x64-setup.exe`;
const updateMetadata = path.join(output, 'latest.yml');
if (portableOnly) {
  const portableArchive = `APIAccountHub-${appVersion}-windows-x64.zip`;
  assert.ok(fs.existsSync(path.join(output, portableArchive)), '缺少当前版本便携版 ZIP');
  console.log(`Windows PE x64 架构通过；${count} 个应用文件及共享脚本与源代码一致。`);
  console.log(`便携包已生成：${portableArchive}`);
} else {
  assert.ok(fs.existsSync(path.join(output, installer)), '缺少 NSIS 安装包');
  assert.ok(fs.existsSync(`${path.join(output, installer)}.blockmap`), '缺少 NSIS 差分更新 blockmap');
  assert.ok(fs.existsSync(updateMetadata), '缺少 electron-updater 的 latest.yml');
  const metadataText = fs.readFileSync(updateMetadata, 'utf8');
  assert.match(metadataText, new RegExp(`^version: ${appVersion.replaceAll('.', '\\.')}\\s*$`, 'm'));
  assert.ok(metadataText.includes(`url: ${installer}`), 'latest.yml 未指向当前版本安装包');
  assert.match(metadataText, /^\s+sha512: [A-Za-z0-9+/]+=*\s*$/m, 'latest.yml 缺少安装包 SHA-512');
  const artifacts = fs.readdirSync(output).filter((name) => /\.zip$|setup\.exe$|\.exe\.blockmap$|^latest\.yml$/.test(name)).sort();
  assert.ok(artifacts.some((name) => name.endsWith('.zip')), '缺少便携版 ZIP');
  const hashes = artifacts.map((name) => `${createHash('sha256').update(fs.readFileSync(path.join(output, name))).digest('hex')}  ${name}`);
  fs.writeFileSync(path.join(output, 'SHA256SUMS.txt'), hashes.join('\n') + '\n');
  console.log(`Windows PE x64 架构通过；${count} 个应用文件及共享脚本与源代码一致。`);
  console.log(hashes.join('\n'));
}
