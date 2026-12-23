# 项目约定

## 架构

- 纯原生 macOS 应用：SwiftUI + AppKit 主窗口、Swift 进程内数据层、WidgetKit 桌面小组件。不引入 Node.js、Electron 或本地 Web 服务器子进程。

## UI 设计

Avoid unnecessary secondary labels and descriptions. Let the layout do the explaining.

- 未经用户明确要求，不更改页面布局或正常状态文案；协议、HTTP 回退、历史兜底等调试信息保留在诊断日志中。
- 鼠标点击或触屏点按后不给控件或容器加聚焦描边、光环或高亮边框；键盘导航采用底色或专属焦点反馈。
- 新组件和动效优先从 [UI 选型清单](docs/ui-reference.md) 选现成示例，用 SwiftUI / AppKit 原生实现。

## 发布

- macOS 版：使用 Sparkle 提供应用内检查、下载、安装及重启更新。发布上传 DMG 安装包和签名的 `appcast.xml` 更新元数据，不生成 ZIP 或 delta；更新包与 feed 必须签名并验证，安装由用户确认。
- 发布前核实 GitHub Releases 的实际状态；本地 VERSION 不代表已经发布。

## 应用图标

- 使用 `desktop/assets/campus-balance-icon.svg` 作为应用图标源文件，保留原始 SVG。
- 打包时从此源文件生成 macOS `.icns`，接入应用资源及 `CFBundleIconFile`，发布前验证实际图标。
