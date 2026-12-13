---
name: APIAccountHub Windows
description: 延续 macOS 版蓝白视觉的本地 API 账号工作台
colors:
  accent: "#295cc7"
  accent-hover: "#1d49a5"
  accent-soft: "#e9f0fc"
  ink: "#20334c"
  muted: "#52677f"
  line: "#d5e0ee"
  canvas: "#f2f7fc"
  surface: "#ffffff"
  success: "#226743"
  danger: "#b33535"
  focus-ring: "#80a9f0"
  selection: "#cbdcfa"
  selection-ink: "#142a50"
  interaction-hover: "#f0f5fc"
  interaction-pressed: "#e3edfa"
  menu-background: "#f2f6fd"
  border-hover: "#afc2df"
  input-border: "#bacbdf"
  placeholder: "#62758c"
  scrollbar: "#bdcee3"
  provider-border: "#c8d8ef"
  local-status: "#39845a"
  update-border: "#a9c4eb"
  update-background: "#edf4ff"
  update-heading: "#244b8e"
  update-copy: "#405b7d"
  badge-background: "#f0f4f9"
  empty-background: "#f8fbff"
  table-border: "#e7edf6"
  warning: "#88500c"
  warning-border: "#e2c89e"
  warning-background: "#fff9ef"
  success-background: "#edf6ef"
  warning-badge-background: "#fff3df"
  danger-text: "#9b2e2e"
  danger-border: "#d5a5a5"
  danger-background: "#fff0ef"
  dialog-border: "#c5d3e6"
  dialog-shadow: "#183a6533"
  backdrop: "#14294359"
  notice-border: "#bdcfe9"
  notice-shadow: "#27456720"
typography:
  headline:
    fontFamily: "Segoe UI Variable, Segoe UI, Microsoft YaHei UI, PingFang SC, sans-serif"
    fontSize: "27px"
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: "-0.025em"
  title:
    fontSize: "19px"
    fontWeight: 650
    lineHeight: 1.5
  body:
    fontSize: "14px"
    fontWeight: 400
  label:
    fontSize: "12px"
    fontWeight: 400
  code:
    fontFamily: "Cascadia Code, Consolas, monospace"
    fontSize: "11px"
  scale:
    caption: "10px"
    table: "11px"
    label: "12px"
    helper: "13px"
    body: "14px"
    subtitle: "16px"
    metric: "17px"
    title: "19px"
    icon-large: "21px"
    empty-title: "23px"
    headline: "27px"
    metric-large: "29px"
rounded:
  input: "6px"
  button: "7px"
  panel: "10px"
  tag: "5px"
spacing:
  action-gap: "8px"
  dialog-padding: "26px"
components:
  button-primary:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.surface}"
    rounded: "{rounded.button}"
    padding: "7px 13px"
  button-primary-hover:
    backgroundColor: "{colors.accent-hover}"
  account-panel:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.panel}"
---

# Design System: APIAccountHub Windows

## Overview

沿用既有 macOS 版的蓝白配色、iApi 图标和站点 → 账号 → Key 层级，以本地桌面工具的可扫描性和明确操作反馈为中心。侧栏负责定位，主区域负责操作，账号面板聚合相应的登录、同步、签到和密钥。

## Colors

蓝色用于主操作、当前导航和执行中状态。正文、辅助文本、分隔线分别使用 `ink`、`muted`、`line`；画布为浅蓝，账号内容为白色。成功、错误和 HTTP 提示使用独立语义色，不能仅靠颜色说明结果。

## Typography

使用 Windows 系统字体与中文字体回退。页面标题 27px，账号/区块标题 19px，正文 14px，辅助说明和表格 11–13px。地址、模型名称使用等宽字体；数量和时间使用等宽数字。长地址与模型名称允许换行。

## Layout

固定侧栏与可滚动主区域组成桌面布局。常规侧栏宽 244px，主区域间距为 38px / 40px；1050px 以下侧栏缩为 210px、主区域水平间距缩为 25px。页面操作、账号操作和筛选区在不足一行时换行。密钥表格在自身容器内水平滚动，外层保持无横向溢出。应用最小窗口为 820 × 600。

## Elevation & Depth

账号面板依靠白色表面和 1px 分隔线划分。阴影只用于对话框和短暂通知，避免让常规操作区域产生浮动感。

## Shapes

操作按钮使用 7px 圆角，输入框使用 6px，账号面板使用 10px。状态标签为 4px，模型标签为 5px。SVG 图标统一为 18px、1.7px 描边；应用图标复用现有 iApi 位图。

## Components

- 主按钮为蓝底白字；次级按钮为白底细边；复制等辅助操作使用低强调按钮。禁用状态保留文本并降低透明度。
- 账号面板使用原生 `details/summary`，保留用户折叠状态；标题右侧显示签到或执行状态。
- Key 表格保持掩码，复制、测试为直接操作，其他操作渐进展开；模型权限与站点模型分别展示。
- 编辑与加密备份使用原生对话框，表单错误在对话框内说明，操作结果通过可读通知反馈。
- 键盘焦点为 3px 浅蓝外轮廓；输入光标使用主色；减少动画偏好会关闭过渡。

## Do's and Don'ts

- 保持站点、账号和 Key 的关系清晰，执行中、失败和空状态都要有明确文字。
- 在同一操作层级复用按钮、输入框和 SVG 描边规则。
- 不在列表或通知中显示明文密码和 Key。
- 不将单 Key 的模型权限混入站点模型目录。
- 不为移植版增加独立品牌配色、展示字体或装饰动画。
