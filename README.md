# API 账号聚合

一个本地 macOS 桌面工具，用来整理 API 中转站、多个登录账号及其 API Key。

macOS 下载：[v2.0.3 应用包](https://github.com/99thsunset/api-account-hub/releases/download/v2.0.3/APIAccountHub-2.0.3-arm64.zip) · [Windows 安装包](https://github.com/99thsunset/api-account-hub/releases/download/v2.0.3/APIAccountHub-2.0.3-windows-x64-setup.exe) · [Windows 便携 ZIP](https://github.com/99thsunset/api-account-hub/releases/download/v2.0.3/APIAccountHub-2.0.3-windows-x64.zip) · [v2.0.3 统一版本说明](https://github.com/99thsunset/api-account-hub/releases/tag/v2.0.3)。需要 Apple Silicon Mac 与 macOS 14 或更新版本。

批量签到期间在应用内显示轻量动画与签到文案，下方账号记录按签到顺序逐项出现，显示当前账号与结果。

Windows 10 / 11 64 位版本位于 [`windows/`](windows/README.md)，使用独立的 Electron 应用，支持多站点、多账号、多 Key、网页登录同步、签到和加密备份迁移。构建便携版使用 `cd windows && npm ci && npm run build:win`，默认产物为 `windows/dist/APIAccountHub-2.0.3-windows-x64.zip`；解压全部文件后运行 `APIAccountHub.exe`。两个平台可通过 `.iapibackup` 加密备份交换资料，网页登录会话需要重新登录。

Windows 下载：[v2.0.3 安装包](https://github.com/99thsunset/api-account-hub/releases/download/v2.0.3/APIAccountHub-2.0.3-windows-x64-setup.exe) · [便携 ZIP](https://github.com/99thsunset/api-account-hub/releases/download/v2.0.3/APIAccountHub-2.0.3-windows-x64.zip)。Windows 安装版启动时、每 12 小时及唤醒后检查更新，新版更新提示为可选。旧版 Windows 更新器只识别 `windows-v` 标签，因此 v0.1.x 到 v1.2.0 通过 [兼容更新](https://github.com/99thsunset/api-account-hub/releases/tag/windows-v1.2.0)完成首次升级。v1.2.0 及之后使用新版更新器，可直接检查共用 `v` 标签版本。两个平台的正式安装包、macOS appcast 与校验文件位于同一个 GitHub Release。

## 运行

需要 Apple Silicon Mac、macOS 14 或更新版本，以及 Swift 6。

```sh
swift run APIAccountHub
```

构建可从 Finder 启动的应用包

```sh
sh scripts/build-app.sh
```

应用包会生成在 `build/API账号聚合.app`。默认版本为 2.0.3（本地构建号 20），发布构建可设置 `APP_VERSION` 和 `APP_BUILD`；需要指定本机 SDK 时可设置 `MACOS_SDK_PATH`。

## 在线更新与发布

应用内置 Sparkle 2.10.1，默认每天检查 GitHub Releases 的签名 appcast。也可从应用菜单或 macOS“设置”的“软件更新”中手动检查。下载更新后，Sparkle 会显示发行说明并在用户确认后安装。更新使用独立 Ed25519 密钥签名，并要求签名 appcast、验证下载包和匹配应用 Bundle ID。

v1.1.3 发布时标记为 Sparkle 关键更新，不提供“跳过此版本”，旧版仍可选择稍后安装。此标记不会远程锁定旧版客户端；Windows 的应用功能门禁由独立更新器实现。v2.0.3 不添加关键更新标记，继续沿用稳定版更新通道。

早期尚未内置 Sparkle 的版本不能在线更新。首次升级到带更新器的版本需要从 GitHub Releases 手动下载一次，之后即可在线检查和安装新版本。

公开源码和发布仓库位于 https://github.com/99thsunset/api-account-hub。推送 `vMAJOR.MINOR.PATCH` 或 `vMAJOR.MINOR.PATCH-preview.N` 标签会触发 `.github/workflows/release.yml`：macOS 与 Windows 分别运行测试并打包，二者成功后再把两个平台的安装包、便携包、签名 appcast 和校验文件上传到同一个 GitHub Release。预览标签会创建 GitHub 预发布，不覆盖稳定版 Latest。版本号来自标签中的稳定版本部分，macOS 构建号来自 GitHub Actions 运行序号。

## 维护公益站目录

编辑仓库根目录的 [`community-sites.json`](community-sites.json)，在 GitHub 网页上点“编辑”并提交到 `main` 即可维护目录。每项包含稳定的 `id`、显示名称 `name`、邀请地址 `invitationURL` 和 API 地址 `apiBaseURL`；新增项复制一个对象并换成唯一 UUID，删除项则移除对应对象。保留 `version: 1`，地址必须是 HTTP 或 HTTPS。应用启动时会拉取目录，“公益站目录”页面也可手动刷新；校验通过的目录会缓存到本机，网络异常时依次使用缓存和内置目录。

目录文件提交到 `main` 不会触发应用发版；只有推送符合版本格式的发布标签才会构建新版本。目录中的链接对所有能访问公开仓库的人可见，应用界面隐藏链接只是避免直接展示，不提供访问控制。创建中转站后，链接会成为该站点资料的一部分。

发布时先更新 macOS 与 Windows 版本号及发行说明，再创建并推送同名 `vMAJOR.MINOR.PATCH` 标签。仓库的 Actions Secret `SPARKLE_EDDSA_PRIVATE_KEY` 在初始化发布仓库时设置一次。不要用 `git push --tags` 推送本机其他未发布标签。

Sparkle 私钥保存在该仓库的 Actions Secret `SPARKLE_EDDSA_PRIVATE_KEY` 中，公钥位于 `scripts/sparkle-public-key.txt`。私钥仅通过标准输入传给 Sparkle 签名工具，不进入仓库、日志或发布包。不要轮换或删除该密钥，否则现有安装无法验证后续更新。

当前打包使用本机 ad-hoc 代码签名，Sparkle 更新归档仍使用 Ed25519 签名。首次从网页下载时 macOS 可能需要用户在“隐私与安全性”中批准打开。要免除此提示并公证应用，需要 Developer ID 证书与 Apple 公证配置，再将签名与公证凭据加入发布流程。

## 功能

- 默认打开工作台看板，汇总中转站、账号、API Key 与已启用密钥数量，并可直接进入站点详情。
- 批量签到期间使用应用内轻量动画逐字展示签到文案；下方逐项显示当前账号、进度和结果，开启减少动态效果时停止动画。
- 工作台汇总站点公告：启动时拉取，运行期间每 30 分钟检查刷新，也可手动刷新。支持同源公告接口并复用网页登录会话；失败保留上次成功内容，未适配接口会明确提示。
- OpenMinds 公益站提供同网络领取限制指引和 VPN 设置入口；第三方 VPN 请在对应客户端中断开后重试。
- 工作台提供在线公益站目录（星驰 API、AgentRouter、APIfuli、OpenMinds、吾爱破解-aiAPI、贾维斯公益站、OmniAi、PIRten）入口，支持刷新、复制邀请入口或 API 地址，以及一键创建中转站。目录从公开 JSON 更新并在本机缓存，日常增删改目录无需应用发版；地址在目录界面隐藏，复制后粘贴查看。
- 工作台以紧凑的两行卡片展示站点与账号统计，卡片底部不显示 API 和官网链接；地址、复制和账号登录入口集中在站点详情。余额及合计四舍五入显示整数，原始余额、汇总计算和导出保留完整精度。
- 添加、编辑和删除多个中转站，每个中转站维护一个官网地址和一个 API 请求地址。
- 在每个中转站下创建多个账号，维护账号名称、登录账号和登录密码。
- 每个账号可复制登录账号和登录密码。选择账号打开官网后，登录页面会等待输入框可用再填入已保存凭据；自动提交默认关闭。吾爱破解-aiAPI 和贾维斯公益站可按账号开启自动登录，但不会替用户勾选服务协议或绕过 CAPTCHA、Turnstile。
- 每个账号可在独立的应用内浏览器会话登录服务商官网，账号之间的 Cookie 与站点存储相互隔离。
- 为每个账号添加多个具名 API Key，支持编辑、启用、停用、复制和删除。
- 账号列表以紧凑卡片呈现，可展开查看登录资料、API Key、余额和模型目录，并可直接网页登录或添加 Key。
- 可在“设置 → 余额探测”统一开启或关闭定时余额探测，默认每 24 小时一次，可选 6、12、24、48、72 或 168 小时。探测复用各账号独立的官网登录会话，只更新余额；失败后每小时重试。应用退出或 Mac 休眠时暂停，重新启动或唤醒后补查。探测周期和账号结果包含在加密备份及全部信息 JSON 中。
- 每个账号可立即签到或开启每日自动签到，支持自动选择、网页点击和后台接口三种方式，卡片与详情中显示签到结果。已知接口适配 New API（包括吾爱破解-aiAPI）、星驰 API、Sub2API Pro、APIfuli 和 OpenMinds。贾维斯公益站目前没有已确认的签到接口，应用不会猜测并发送写请求；仍可使用网页按钮识别或配置明确的页面路径/选择器，找不到签到入口时会报告不支持。吾爱破解-aiAPI 开启 Turnstile 时仍需人工完成页面验证。AgentRouter 可按账号启用自动 GitHub 重新登录，先退出 AgentRouter，再通过站点登录页进入 GitHub OAuth；可选保存 GitHub TOTP Base32 密钥以自动填写 Google Authenticator 验证码。遇到额外验证或授权确认时会暂停并提示手动完成。每日自动签到默认关闭，开启后默认每天 09:00 按系统时区执行，时间可修改。
- 签到状态会区分站点未开放、接口未识别、登录失效、需要人工验证和结果待确认。网页登录同步后会显示检测到的 New API / One API 或 Sub2API 接口特征，以及成功读取的 Key、余额和站点模型能力；特征识别不代表所有平台部署均使用相同接口。
- 工作台和站点账号区提供“批量签到”，可勾选跨站点或当前站点的账号，按顺序执行、查看逐项结果并中途停止。已完成今日签到的账号会自动跳过。
- 从详情页打开服务商官网，复制账号、登录密码、API 地址或 API Key。
- 逐个使用 `GET /models` 检查 OpenAI 兼容接口；Key 列表可按名称搜索、按启用状态筛选，选中多个 Key 后可串行批量测试。每条 Key 会保存最近一次测试的成功/失败结果和时间。
- 登录官网后点击“同步数据”，应用优先读取当前管理页面已成功返回的同源 JSON 请求响应，自动同步 API Key、账户余额和模型目录，不需要预先配置接口。标准 Sub2API 可读取 `/api/v1/keys`、`/api/v1/user/profile`，并尝试读取启用时提供的 `/api/v1/model-plaza`；API Key 分页最多检查 1000 条，超过上限时不会写入不完整列表。兼容版本的 `/api/v1/auth/me` 也会探测。New API / One API 使用常见站点接口。所有回退接口均通过网页登录会话发起只读 GET。其他站点可选填“同步设置”。
- 工作台汇总显示各账号余额和模型目录，账号详情展示对应同步信息。
- 可同时管理多个 API 中转站，各站点的官网、API 请求地址、账号、同步设置和密钥相互独立。一个账号可维护多条 API Key。
- 官网同步按 API Key、余额和模型目录分别报告结果。未出现在最近一次成功密钥列表中的已同步 Key 会被标记，不会自动删除。
- 同步按同一账号下的 Key 实际值更新原记录及官网名称，保留本地启用状态和测试记录；已有的相同 Key 会合并。New API / AgentRouter 的 `/api/token/` 返回值会按站点规则补齐 `sk-` 前缀，其他 Key 接口保持原格式。同名但实际值不同的 Key 分别保存。
- 余额同步会重新请求已识别的余额接口。New API / AgentRouter 开启金额显示时，按同源 `/api/status` 返回的 `quota_per_unit` 将原始额度换算为 USD；缺少有效换算配置时保留原始额度和单位。
- 定时余额探测只调用同源只读余额接口，不同步 API Key 或模型目录；每个账号会显示最近探测时间与失败原因。
- 工作台的“模型目录”展示各账号同步的模型并按名称汇总来源站点；每个 API Key 的 `/models` 权限结果单独显示在账号详情中。
- 自动将旧版中转站资料迁入该站点的“默认账号”。登录密码和 API Key 需要在本地凭据库中重新保存。
- 密钥列表保持掩码，复制和导出操作会按选择的范围读取凭据。
- 可在 macOS“设置”中创建加密备份并恢复。备份包含站点资料和关联凭据，使用 AES-GCM 与 PBKDF2-HMAC-SHA256 加密；恢复前会校验密码和备份内容，并提示将替换当前资料。
- 每条密钥操作菜单可导出单个 API Key 的 JSON 文件，包含站点名称、官网、API 地址、账号名称和选中的 Key。主窗口工具栏可“导出全部信息”，按站点、账号和 Key 的层级保存本地资料及登录密码、GitHub 密码和 TOTP 密钥。JSON 中的凭据以明文保存，保存面板会注明导出范围，文件从创建时即设为仅当前用户可读写的 `600` 权限，未保存的凭据表示为 `null`。
- 可选择让打包后的应用在登录 macOS 时启动，便于运行期间执行每日自动签到。首次启用时如 macOS 要求批准，可前往系统设置的“登录项”完成授权。
- Sparkle 更新器通过 GitHub Releases 下载带 Ed25519 签名的应用压缩包；应用更新会保留当前 macOS 用户 Application Support 内的账号数据。

## 本地数据与密钥

中转站名称、官网地址、API 请求地址、可选同步接口设置、账号名称、登录账号、自动登录开关和 Key 标签保存在 `~/Library/Application Support/APIAccountHub/providers.json`。公益站目录从公开仓库的 `community-sites.json` 读取，最近一次有效结果缓存在 macOS 用户默认设置中；旧版本创建的 `community-sites.json` 文件会保留但不再读取。登录密码、GitHub 密码、TOTP 密钥和 API Key 实际值保存在 `~/Library/Application Support/APIAccountHub/Credentials/credentials.json`，该目录权限为 `700`，文件权限为 `600`。这些凭据未加密，同一 macOS 用户运行的其他程序仍可能读取，建议开启 FileVault。加密备份使用独立密码保护，不会改变日常凭据文件的存储格式。AgentRouter 登录模块只会在精确的 `https://github.com` 页面填入为该账号保存的 GitHub 凭据；普通服务商网页登录仅对吾爱破解-aiAPI 和贾维斯公益站支持显式启用的自动提交，且不会自动处理服务协议或人机验证。

应用不会读取或修改 macOS 钥匙串。升级前保存在钥匙串中的登录密码和 API Key 不会自动载入，请在账号资料和 API Key 编辑界面重新保存。原钥匙串条目会保留。

连通测试会把选中密钥通过 `Authorization: Bearer` 请求头发送到该地址的 `/models` 路径，超时为 15 秒，最多读取 2 MB 响应体，并拒绝 HTTP 重定向。建议使用 HTTPS。HTTP 地址会在编辑界面显示登录凭据或 API Key 的明文传输提示。

应用包声明了局域网访问用途，并仅为局域网连接配置 ATS 例外。macOS 可能在首次访问局域网服务时询问网络权限。

该版本仅管理本机凭据，不提供代理转发、密钥轮换服务或云同步。备份是用户主动触发的加密文件导出与恢复，不会自动上传。

网页登录同步没有跨中转站统一协议。内置浏览器会短暂检查官网同源 API 的 JSON `fetch` 和 XHR 响应路径及余额字段，只把符合 API Key、余额或模型特征的响应放入应用内存，优先解析网页已成功获取的数据；单条响应最多 2 MB，内存缓存最多 8 MB，并在同步成功后清除。这样可以识别路径名称不含“余额”关键词、但响应包含 `balance`、`quota` 等字段的账户接口，不会把 Key 列表中的单 Key 额度当成账号余额。Sub2API 的 `/api/v1/user/profile` 和兼容部署的 `/api/v1/auth/me` 仅在包含余额字段时用于余额同步；登录、令牌、会话和密码相关路径仍会排除。若管理页面没有加载相关数据，应用会尝试 Sub2API、New API / One API 的常见路径，或读取可选配置的同源相对接口。Sub2API Key 列表最多分页同步 1000 条，超过上限、分页失败或汇总超过 2 MB 时不会写入部分列表。回退及手动配置接口使用带当前网页登录 Cookie 的只读 GET，响应体上限为 2 MB。应用不会读取网页表单或浏览器本地存储中的凭据，也不会将捕获的响应写入磁盘或日志。HTTP 404 表示接口路径不存在，不代表登录失败。站点目录接口返回全站模型，已有 API Key 的 `/models` 检查结果只代表该 Key 可访问的模型，两者分开展示。站点若不公开完整 API Key，自动同步无法恢复其明文值。

窗口支持缩放布局，工作台概览与站点卡片会按可用宽度排列，宽屏为三列、较窄窗口为两列或单列。主要界面字体跟随系统文字缩放。界面采用浅色画布、白色柔阴影卡片与橙色强调，并保留深色外观；顶部和右下角有浅橙背景点缀。应用图标使用橙色底板与白色 `Api` 字标，并在打包时自动生成。

## 自动签到

在账号卡片点击“签到”可以立即执行，点击旁边的齿轮可设置每日开关、时间和执行方式。也可以先打开该账号的“网页登录”，完成登录后在窗口工具栏点击“签到”。各账号复用各自独立的登录会话。

- 自动选择会先查询已知的 New API、星驰 API、Sub2API Pro 或 APIfuli 签到状态接口，确认功能启用且当天未签到后提交一次。APIfuli 使用 `/api/v1/redeem/checkin`，通过 `checked_in` 状态确认签到结果。星驰 API 使用 Sub2API 分支协议 `/api/v1/user/checkin`，需在网页登录以建立 Bearer 会话，API Key 不能用于该管理接口。接口不适配时尝试网页操作。
- 标准 Sub2API 官方版本没有统一的签到接口。基于它的中转站可能自定义签到路径和返回字段，应用只会自动调用已识别的协议，其他站点可用网页点击方式或配置按钮选择器。状态会区分“站点未开放签到”和“未识别签到方式”。
- AgentRouter 通过重新登录发放额度，直接启动登录流程，不查询通用签到接口。签到会调用站点注销接口并启动 GitHub OAuth，优先复用该账号内置浏览器的 GitHub 会话。账号资料中的开关控制是否自动填写已保存的 GitHub 用户名、密码和可选 TOTP 密钥。需要密码但未启用自动填写，或遇到 CAPTCHA、其他安全验证时，请在该账号的网页登录窗口完成操作。应用不会绕过 CAPTCHA。仅在官网成功登录响应明确返回 `checked_in` 时，在该账号浏览器内保存用户 ID、当天日期和领取结果；已确认到账的记录可在页面刷新或应用重启后核验，过期或其他用户的回执不会复用。旧版未记录回执的待确认结果仍需在官网核对，不会根据缓存的登录标记推断今日已到账。回调未确认当日额度时会显示“额度未确认”，不会标记为签到成功。
- OpenMinds 公益站（`openminds.one`）使用独立的每日领取规则：先以 `GET /claim/api/status` 读取 `enabled`、`claimed_today`、`available`，确认可领后仅提交一次 `POST /claim/api/daily`。官网返回有效正数到账金额时即确认为成功；状态接口随后用于读取最新 USD 余额和恢复中断请求。自动选择、后台接口和网页点击均支持；网页点击仅操作 `/claim/` 的每日领取按钮，不领取邀请奖励。复用该账号浏览器的登录会话，适配脚本不会将登录凭据返回应用或写入导航地址。每日额度按站点规则在北京时间 0 点刷新、补足而不累积。余额已满时单独提示，不记作今日已领；使用额度后可手动重试。提交超时只回查，不重放请求、不回退网页重复点击。当天结果待确认或额度未确认时，再次签到只调用只读状态接口核验，不重新提交领取请求。
- 网页点击会查找官网中明确的签到按钮与入口，并检查点击后的已签到状态。特殊站点可填写官网内的相对页面路径和按钮 CSS 选择器。
- AgentRouter 账号若当天结果待确认，可在账号操作菜单选择“重新登录领取额度…”，确认此前未到账后显式重试。普通点击和自动任务仍只核验待确认结果。批量窗口对所选待确认 AgentRouter 账号显示并默认勾选重新登录选项，开始按钮会显示“签到并重登”；执行时先退出官网，再重新登录领取。取消勾选后只核验，不重新登录。其他站点的待确认结果不会重复提交，已确认今日成功的账号会跳过。
- 后台接口通过账号的隐藏浏览器会话执行同源请求。页面已发出的有效管理请求中，认证与 CSRF 请求头只在该 WebView 内存中复用，不传回应用或写入元数据。
- 应用运行期间每分钟检查到期账号。关闭应用或电脑休眠期间会暂停，错过时间会在下次启动或唤醒后补执行当天任务。同一账号同一天只自动尝试一次，成功、失败及结果待确认状态都会持久化，手动签到可用于处理登录或验证后重试。可在 macOS“设置”中启用登录时启动应用，是否按时运行仍取决于 Mac 已登录、应用未退出且设备未休眠。
- 提交超时后只查询状态，不自动重复提交。人机验证需要在网页登录窗口完成。当天已完成签到的账号会跳过后续提交。接口返回明确的新余额时会一并更新账号余额。

签到设置、执行时间和结果存入现有账号元数据。旧版数据无需迁移，自动签到默认关闭。

可独立运行签到脚本回归测试

```sh
node --test Tests/PortalCheckInJavaScriptTests/PortalCheckIn.test.cjs Tests/PortalCheckInJavaScriptTests/AgentRouterGitHubLogin.test.cjs
swift test
```

打包脚本会对生成的 `.app` 执行本机 ad-hoc 签名并验证。该签名用于本机完整性检查，不包含 Developer ID 分发签名或公证。
