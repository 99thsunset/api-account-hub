# API 账号聚合 · Windows 64 位

独立的 Electron 桌面版本，支持 Windows 10 / 11 x64，复用 macOS 版的签到与 AgentRouter GitHub 登录脚本。现有 SwiftUI 应用继续独立构建。

## 使用

解压 `APIAccountHub-2.0.3-windows-x64.zip` 到固定目录，然后运行 `APIAccountHub.exe`。请保留同一目录内的全部运行时文件，不能单独复制 EXE。便携版会在启动后及每 12 小时检查更新；发现新版本时会提示，可继续使用当前版本；更新时需退出应用、替换整个文件夹后重新启动。

从 [v2.0.3 统一 Release](https://github.com/99thsunset/api-account-hub/releases/tag/v2.0.3) 下载 Windows 安装包或便携 ZIP；同一 Release 包含 macOS arm64 应用和 Sparkle appcast。仍在运行 v0.1.x 的客户端可通过 [Windows v1.2.0 兼容更新](https://github.com/99thsunset/api-account-hub/releases/tag/windows-v1.2.0)自动升级。安装版会在启动时、每 12 小时及电脑唤醒后检查稳定版更新。

v0.1.1 及更早版本未包含强制更新门禁，因此不能通过服务端远程锁定这些旧客户端；首次升级到 v0.1.2 仍须在旧版更新提示中完成安装。已发布的旧版更新器保留其原有更新行为；v1.2.3 及之后的 Windows 新版本提供可选更新。便携版始终需要用户手动下载 ZIP 并替换整个应用目录。

Windows 安装包目前未进行 Authenticode 代码签名。自动更新通过 HTTPS 获取固定 GitHub 仓库的 Release 元数据，并校验安装包 SHA-512；首次下载或运行安装程序时，Windows 仍可能显示来源提示。

1. 添加中转站，填写官网和 API 请求地址，例如 `https://api.example.com/v1`。
2. 添加账号，再添加 API Key；也可打开该账号的“网页登录”，登录后点击主窗口或浏览器菜单的“同步数据”。
3. 使用“测试”检查 `/models`；Key 可搜索、筛选、批量测试、复制、编辑、停用和导出。
4. 在账号设置中配置每日签到。自动签到只在应用运行、系统未休眠时执行；下次启动或唤醒后检查当天到期任务。
5. 在“数据与设置 → 余额探测”统一开启只读余额探测并设置 6 至 168 小时周期；探测复用账号的网页登录会话，失败账号每小时重试，设置和结果会包含在加密备份及全部信息 JSON 中。

也可在工作台上方打开“公益站目录”，刷新目录、复制隐藏的邀请入口或 API 地址，或一键创建中转站。目录由仓库根目录的公开 `community-sites.json` 维护；提交 JSON 文件后客户端会在启动时或手动刷新时读取，无需为目录变更发版。离线时使用本地缓存或内置目录。

工作台以紧凑的两行卡片展示站点与账号统计，卡片底部不显示 API 和官网链接；地址、复制与账号登录入口集中在站点详情。界面采用浅色画布、白色卡片与橙色强调，支持深色模式和窄窗两列或单列布局。余额及合计四舍五入显示整数，原始余额、汇总计算和导出保留完整精度。

## macOS 与 Windows 迁移

在原版本的设置里创建 `.iapibackup` 加密备份，在目标版本的“数据与设置 → 恢复加密备份”中打开，并输入原备份密码。恢复前显示站点、账号和 Key 数量，确认后替换当前资料。浏览器登录会话需要重新建立。

备份协议与现有 Swift `BackupArchive` 一致：PBKDF2-HMAC-SHA256 600,000 次、AES-256-GCM、16 字节盐、12 字节 nonce，以及相同的关联认证数据。可在 macOS 开发机运行双向兼容验证，直接编译仓库现有 Swift 实现：

```sh
node scripts/verify-backup-interop.cjs
```

## 功能与边界

- 多站点、多账号、多 Key；在线公益站目录及一键创建中转站；工作台统计、账号余额和站点模型目录。
- 签到采用应用内轻量动画与签到文案，不再依赖随包视频。批量签到时在下方按顺序显示账号签到记录和当前进度；支持减少动态效果。
- 工作台启动时拉取站点公告，运行期间每 30 分钟刷新，复用网页登录会话。失败时保留上次内容，可手动刷新。
- OpenMinds 领取网络限制提示及 Windows VPN 设置入口；第三方 VPN 需在对应客户端关闭。
- 每账号独立、持久的浏览器 Cookie 与存储。官网密码只在登记官网同源的可见登录表单中填写；自动提交默认关闭，吾爱破解-aiAPI 和贾维斯公益站可按账号启用。应用不会自动同意服务协议或绕过人机验证。浏览器不具备 Node.js 或应用 IPC 权限。
- 登录同步优先解析页面已经成功返回的同源 JSON，再探测已知 Sub2API、New API / One API 接口，包括吾爱破解-aiAPI 的 New API 和贾维斯公益站兼容接口。支持自定义同源相对接口及 JSON 字段路径。Sub2API Key 分页上限 1000 条，分页失败、结果不完整或合并超过 2 MB 时不写入部分列表。
- 可在“数据与设置 → 余额探测”统一开启定时探测，默认每 24 小时一次，可选 6、12、24、48、72 或 168 小时。探测使用账号自己的持久化登录会话，只更新余额；失败账号每小时重试。应用退出或电脑休眠时暂停，启动或唤醒后补查。设置和探测结果会随加密备份与全部信息 JSON 导出迁移。
- Key 的 `/models` 结果和站点模型目录分开展示；测试超时 15 秒、最大响应 2 MB，拒绝重定向。
- 手动、每日和可中止的串行批量签到，复用已知平台的签到脚本。每日先保存尝试记录，自动任务当天只尝试一次。结果不确定时提示核对官网，不自动重复提交。
- 吾爱破解-aiAPI 使用 New API 签到协议，但站点开启 Turnstile 时仍需人工验证。贾维斯公益站暂未确认官方签到接口；仅尝试清晰的网页签到按钮或用户配置的选择器，不猜测并发送写请求。
- 批量签到会明确标记待确认的 AgentRouter 账号，默认勾选为这些账号重新登录领取，并将按钮显示为“签到并重登”。执行时先退出 AgentRouter，再启动 GitHub OAuth；取消勾选后仅核验。仅对已选账号应用重登选项，已确认今日完成的账号仍跳过，其他站点的待确认结果不重复提交。
- AgentRouter GitHub 登录支持按账号启用保存的用户名、密码和可选 Base32 TOTP 密钥。确认额度后会自动关闭网页登录窗口；额度未确认或遇到 CAPTCHA、未支持的验证时保留窗口供用户检查和处理。网页登录只允许登记官网和 GitHub；其他第三方 OAuth 域名尚未适配。
- 加密备份、恢复、单 Key JSON 导出、全部 JSON 导出、登录 Windows 时启动。
- 登录启动依赖应用所在路径；移动便携版后，应关闭再开启该选项。
- 关闭主窗口会退出应用并停止定时任务。

## 本地数据

数据目录为 `%APPDATA%\APIAccountHubWindows`。`state.enc.json` 包含使用 Electron `safeStorage` / Windows DPAPI 加密的资料与凭据，文件先写入临时文件、同步落盘后再原子替换。系统加密不可用或资料无法解密时停止启动，不覆盖原文件。

本地加密与当前 Windows 用户绑定。移动原始资料文件到其他用户或电脑无法解密，应使用加密备份迁移。账号网页登录会话位于同一用户数据目录下的隔离 Chromium 分区；不要将整个目录作为可分享的备份。

明文密码和 API Key 不返回主窗口列表，仅用于用户触发的复制、导出、登录填写、接口测试和备份。复制凭据后，45 秒时若剪贴板仍为原内容，则清除。JSON 导出包含明文凭据，请自行妥善保管。HTTP 站点会在界面提示未加密传输。

## 开发与构建

需要 Node.js 24 和 npm；安装依赖时使用仓库锁定版本。

```sh
cd windows
npm ci
node node_modules/electron/install.js
npm start
npm run check
npm test
npm run smoke
npm run build:win
```

`npm run smoke` 使用临时资料和本机合成门户，验证主窗口 IPC、账号 Cookie 隔离、登录填写、同步、单次签到、批量余额探测、工作台单行统计、公益站卡片密度及宽窄窗口布局；不会读取已有 macOS 或 Windows 账号资料。Windows 上还使用真实 DPAPI 本地存储，macOS 上使用测试凭据适配器以避免访问系统钥匙串。

`build:win` 输出 `dist/APIAccountHub-2.0.3-windows-x64.zip`，可以从 macOS 交叉构建。macOS 上可用 `node scripts/verify-package.cjs --portable-only` 校验便携包；Windows 上还可生成带更新元数据的 NSIS 安装包：

```powershell
npm run build:installer
```

推送 `vMAJOR.MINOR.PATCH` 或 `vMAJOR.MINOR.PATCH-preview.N` 标签会触发 `.github/workflows/release.yml`。Windows 与 macOS 分别完成语法、行为和桌面构建检查后，工作流把两个平台的包、`latest.yml`、差分 blockmap、SHA-256 校验文件及 macOS Sparkle appcast 一起上传到同一个 Release。当前 Windows v0.1.x 的旧更新器只识别 `windows-v` 标签，所以 v1.2.0 另提供一个仅供首次升级的兼容 Release；v1.2.0 及更新版本的客户端直接识别共用 `v` 标签。

资源准备脚本会从 `Sources/APIAccountHub/Resources` 复制共享签到与公告脚本，并核对字节一致性。修改共享脚本后，重新执行 `npm start` 或构建即可更新副本。批量签到动画由应用内代码生成，不再随包附带视频。

Windows 自动构建流程会验证系统凭据加密、桌面交互和安装包生成。实际用户会话中的登录启动、安装与卸载过程，以及真实中转站 OAuth / 签到仍需相应环境验证。macOS 上的桌面测试与 Windows 交叉打包不能替代这些验证。
