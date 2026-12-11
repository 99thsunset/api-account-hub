Windows v0.1.2 新增 OpenMinds 公益站每日领取，并从本版起强制完成后续版本更新。

- OpenMinds 使用 `/claim/api/status` 检查领取状态、`/claim/api/daily` 单次领取并回查确认；余额已满不会记作今日已领取。
- 应用启动时立即检查 Windows 专属 GitHub Release，每 12 小时及唤醒后补查。
- 发现新版本后锁定主界面和主进程操作。NSIS 安装版下载后须重启安装；便携版须下载 ZIP 并替换整个文件夹。
- GitHub 首次检查故障时允许继续使用并可重试；确认有必需版本后，下载或更新元数据故障时继续保留更新门禁。
- v0.1.1 及更早版本不认识强制门禁，所以这次首次安装 v0.1.2 仍须通过旧版更新提示完成；门禁从 v0.1.2 开始生效。
- Release 继续使用 Windows 专属 `windows-v*` 标签并标记为非 Latest，不影响 macOS Release。
- 更新包使用 HTTPS 并校验 Release 元数据中的 SHA-512；安装包目前未进行 Authenticode 代码签名。
