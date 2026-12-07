修复 AgentRouter 签到未自动启动 GitHub 重新登录的问题。现在会先尝试该账号内置浏览器的 GitHub 会话，账号资料中的开关只控制是否自动填写已保存的 GitHub 凭据。AgentRouter 未确认当日额度时会显示“额度未确认”，不会误报签到完成。

所有账号资料、登录密码、API Key、GitHub 登录凭据及 TOTP 密钥均保存在本机，不会随应用更新上传或覆盖。
