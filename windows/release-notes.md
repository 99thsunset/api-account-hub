Windows v0.1.1 首次加入安装版自动更新。

- NSIS 安装版启动后及每 12 小时检查 Windows 专属 GitHub Release；唤醒后会按需补查。
- 用户选择下载更新，下载完成后确认重启安装。
- 便携版 ZIP 继续通过 GitHub Release 手动更新。
- v0.1.0 安装版需手动安装 v0.1.1 一次，后续版本才可自动更新。
- 更新包使用 HTTPS 传输并校验 Release 元数据中的 SHA-512。安装包目前未进行 Authenticode 代码签名。

本版同时包含此前 Windows 版的账号管理、签到、加密备份和跨 macOS / Windows 备份迁移功能。
