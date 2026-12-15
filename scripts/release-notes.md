API 账号聚合 v1.2.0 同步发布 macOS 与 Windows 版本，并修复 OpenMinds 签到结果误报待确认的问题。

- OpenMinds 返回有效的每日到账金额后，即确认本次签到成功；状态接口稍后更新时不再误报为“签到结果待确认”。
- 签到请求超时或返回无效金额时，仍只查询状态，不会重复提交。
- Windows x64 安装包和便携 ZIP 与 macOS arm64 应用包、Sparkle appcast 一并发布在 v1.2.0 Release。
- Windows 自动更新继续识别历史 `windows-v` 标签，并支持共用的 `v` 标签。
