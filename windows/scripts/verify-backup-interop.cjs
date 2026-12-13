'use strict';

// Optional macOS check: compile the actual Swift backup implementation, without XCTest.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const d = require('../lib/domain.cjs');
const backup = require('../lib/backup.cjs');

async function main() {
  if (process.platform !== 'darwin') throw new Error('此验证需要 macOS 上的 Swift 和 CryptoKit。');
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-backup-interop-'));
  const root = path.resolve(__dirname, '..', '..', 'Sources', 'APIAccountHub');
  const keyID = d.uuid();
  const snapshot = d.normalizeSnapshot({ version: 1, createdAt: d.now(), providers: [{ id: d.uuid(), name: '互通测试站点',
    websiteURL: 'https://example.test', baseURL: 'https://api.example.test/v1', accounts: [{ id: d.uuid(), name: '互通测试账号',
      balance: '12.75', balanceUnit: 'USD', balanceProbeRecord: { attemptedAt: d.now(), status: 'succeeded' },
      keys: [{ id: keyID, name: '互通测试 Key' }] }] }], balanceProbeSettings: { isEnabled: true, intervalHours: 48 },
  credentials: [{ account: keyID, value: 'synthetic-interop-key' }] });
  const password = 'synthetic-interop-password';
  try {
    fs.writeFileSync(path.join(temporary, 'node.iapibackup'), await backup.encrypt(snapshot, password), { mode: 0o600 });
    fs.writeFileSync(path.join(temporary, 'main.swift'), `
import Foundation
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let input = try Data(contentsOf: directory.appendingPathComponent("node.iapibackup"))
let snapshot = try BackupArchive.decrypt(input, password: "synthetic-interop-password")
guard snapshot.providers.count == 1, snapshot.providers[0].accounts.count == 1,
      snapshot.credentials.count == 1,
      snapshot.balanceProbeSettings.isEnabled, snapshot.balanceProbeSettings.intervalHours == 48,
      snapshot.providers[0].accounts[0].balanceProbeRecord?.status == .succeeded else { fatalError("Unexpected snapshot data") }
let output = try BackupArchive.encrypt(snapshot, password: "synthetic-interop-password")
try output.write(to: directory.appendingPathComponent("swift.iapibackup"))
print("Node -> actual Swift BackupArchive: PASS")
`);
    const executable = path.join(temporary, 'interop');
    execFileSync('swiftc', ['-module-cache-path', path.join(temporary, 'module-cache'),
      path.join(root, 'Domain', 'Models.swift'), path.join(root, 'Domain', 'AccountCheckIn.swift'),
      path.join(root, 'Domain', 'BalanceProbe.swift'),
      path.join(root, 'Infrastructure', 'BackupArchive.swift'), path.join(temporary, 'main.swift'), '-o', executable], { stdio: 'inherit' });
    execFileSync(executable, [temporary], { stdio: 'inherit' });
    const restored = await backup.decrypt(fs.readFileSync(path.join(temporary, 'swift.iapibackup')), password);
    assert.deepEqual(restored, snapshot);
    console.log('Actual Swift BackupArchive -> Node: PASS');
  } finally { fs.rmSync(temporary, { recursive: true, force: true }); }
}

main().catch((error) => { console.error(error.message); process.exitCode = 1; });
