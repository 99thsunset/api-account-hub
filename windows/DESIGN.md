---
name: APIAccountHub Windows
description: 与 macOS 共用橙白视觉层级的本地 API 账号工作台
colors:
  primary: "#ff820b"
  primary-end: "#ff941a"
  accent: "#c74f04"
  accent-dark: "#ffad68"
  accent-hover: "#f37804"
  accent-soft: "#fff0e3"
  accent-soft-dark: "#483125"
  ink: "#232428"
  ink-dark: "#f4f4f6"
  muted: "#767880"
  muted-dark: "#bfc0c6"
  canvas: "#f8f8fa"
  canvas-dark: "#1f2022"
  surface: "#fefeff"
  surface-dark: "#2a2b2f"
  sidebar: "#f4f4f6"
  sidebar-dark: "#222329"
  line: "#20232b10"
  line-dark: "#edeff31c"
  background-accent: "#ffe0c86b"
  background-accent-dark: "#ff9e5217"
  success: "#1c6844"
  warning: "#7e4700"
  danger: "#ab2d29"
  focus: "#c4510e"
  icon-back-start: "#ffb32f"
  icon-back-middle: "#ff711a"
  icon-back-end: "#f55002"
  icon-front-start: "#ffa643"
  icon-front-end: "#ffc785"
typography:
  headline:
    fontFamily: "Segoe UI Variable, Segoe UI, Microsoft YaHei UI, PingFang SC, sans-serif"
    fontSize: "25px"
    fontWeight: 700
    lineHeight: 1.35
    letterSpacing: "-0.025em"
  body:
    fontSize: "14px"
    fontWeight: 400
  code:
    fontFamily: "Cascadia Code, Consolas, monospace"
    fontSize: "13px"
  scale:
    caption: "12px"
    helper: "13px"
    body: "14px"
    announcement-title: "15px"
    subtitle: "16px"
    amount: "15px"
    card-title: "15px"
    section-title: "19px"
    dialog-title: "21px"
    empty-title: "23px"
    metric: "22px"
    headline: "25px"
rounded:
  heading-line: "2px"
  tag: "5px"
  notice: "6px"
  model: "10px"
  input: "12px"
  navigation: "14px"
  control: "18px"
  account-heading: "20px"
  panel: "20px"
spacing:
  control-gap: "10px"
  card-gap: "16px"
  provider-gap: "16px"
  panel-padding: "18px"
  dialog-padding: "28px"
  section-gap: "24px"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "#ffffff"
    rounded: "{rounded.control}"
    height: "36px"
    padding: "7px 16px"
  text-field:
    rounded: "{rounded.input}"
    height: "36px"
  provider-card:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.panel}"
    padding: "18px"
    height: "108px"
---

# Design System — APIAccountHub Windows

## Overview

以用户提供的橙白工作台为视觉依据。浅灰画布、白色柔阴影卡片、橙色主按钮与淡橙余额标签用于区分页面层级。画布顶部和右下角保留两块被视口裁切的淡橙椭圆，暗色外观下改为低透明度的暖色。工作台、中转站详情、公益站目录、公告、模型目录、设置和编辑弹窗共用这些组件。

## Colors

主操作和当前标签使用 primary，余额与复制操作使用 accent。正文、辅助说明、分隔线分别使用 ink、muted、line。暗色外观使用对应的 dark 色值。成功、待处理和失败状态同时提供图标或文字。

## Typography

沿用 Windows 系统字体及中文回退字体。页面标题、统计数值、卡片标题及按钮采用紧凑字号；页面标题下方使用短橙线，站点名称比状态统计更醒目，数量和余额使用等宽数字。地址、模型与密钥内容使用等宽字体。

## Layout

固定侧栏与可滚动主区域组成桌面布局。站点卡片采用两行结构，上行放图标、站名和进入箭头，下行放账号、Key、签到统计及余额标签，卡片高度控制在 108px 左右。工作台内容宽度达到 1128px 时显示三列，小于 1128px 时显示两列，小于 744px 时显示一列。账号列表在主内容宽度达到 736px 时显示双列，小于 736px 时显示单列。API 和官网地址在详情页查看和复制。筛选栏、页面操作、余额标签和账号操作在空间不足时换行。表格在自身容器内横向滚动。应用最小窗口为 820 × 600。

## Elevation & Depth

白色卡片依靠向下偏移的柔和阴影与画布区分，边缘使用很淡的描边。悬停时轻微增强阴影及橙色边缘。对话框使用更深的阴影，背景遮罩保留页面上下文。

## Shapes

卡片使用 panel 圆角，按钮、搜索框和余额标签采用胶囊形状。表单字段使用 input 圆角。站点图标使用重叠的橙色圆角方块，导航图标使用统一描边的橙色图形。

## Components

- 标签页使用独立圆角按钮，当前标签为橙色填充。
- 余额使用淡橙色胶囊，缺少数据时使用中性灰标签；长余额不截断，空间不足时换行。
- 账号面板使用原生 details/summary，并保留折叠状态。
- Key 保持掩码，复制、测试和编辑操作沿用既有入口。
- 编辑表单和备份使用原生对话框，错误显示在相应表单内。
- 批量签到使用现有文字动画和逐账号进度反馈，减少动态效果时关闭动画。
- 键盘焦点、选区、光标及滚动条使用主题色，强制颜色模式使用系统高对比度颜色。

## Do's and Don'ts

- 保持站点、账号和 Key 的上下文清晰，执行状态通过文字反馈。
- 复用公共卡片、按钮、搜索框及余额标签。
- 公益站邀请链接和凭据按现有交互规则显示或复制。
- 密钥和登录密码在列表中使用掩码。
