# macOS 开发交接

本文档描述纯原生 Swift 版「校园余额」的目录结构、进程模型、构建、测试与发布方式。

## 架构概览

| 项目 | 实现 |
| --- | --- |
| 主界面 | 纯 SwiftUI + AppKit（`desktop/ui/*.swift`、`desktop/main.swift`） |
| 数据层 | 进程内 Swift actor（`desktop/native/*.swift`），无本地 HTTP 服务器子进程 |
| 学校统一认证 | 按需弹出的 `.nonPersistent()` `WKWebView` Sheet，严格限制官方 HTTPS 域名白名单 |
| 小组件 | SwiftUI WidgetKit 扩展 + `CampusWidgetBridge` + `CampusWidgetRefresh` + `CampusWidgetSnapshot` |
| 缓存与凭据 | 脱敏 JSON 文件 + 本机 AES-256-GCM 加密凭据（权限 600，不依赖 macOS 钥匙串） |
| 构建要求 | Apple 芯片 Mac，完整版 Xcode，目标系统 macOS 13.5+（小组件 macOS 14+） |

## 目录结构

```
desktop/
  main.swift                     AppKit 入口、窗口、菜单栏、Sparkle 更新、URL Scheme、快捷键
  Info.plist                     Bundle 元数据、URL Scheme、Sparkle 公钥、ATS 最小例外
  build.sh                       构建主应用 + CampusWidgetRefresh
  make-icon.swift                SVG -> AppIcon.icns
  prepare-sparkle.sh             下载并校验 Sparkle 2.10.1
  verify-update.swift            验证 appcast 与 DMG 签名
  assets/campus-balance-icon.svg 图标唯一源文件
  native/
    Models.swift                 MetricKind / MetricState / DashboardState / LoginChallenge
    CampusHistory.swift          校园卡/校园网分页累加器与商户用途分类
    SchoolHTTP.swift             URLSession、HTTPS 域名白名单与重定向保护
    SchoolHTML.swift             CAS 登录表单、验证码、校园网流量表/分页解析
    SchoolClient.swift           学校账号登录、cookie 导入与余额/流水抓取
    Electricity.swift            电表 HTTPS->HTTP 回退与本机 ElectricityFallback 每日记录
    CardFallback.swift           校园卡流水失败时的本机余额差估算
    DashboardCache.swift         首屏秒开本地缓存（按账号隔离、权限 600）
    NativeDashboard.swift        actor 并发抓取 + 合并去重自动重登
    LocalSettings.swift          账号隔离电表设置 + LocalCredentials（AES-256-GCM 本机凭据）
    Diagnostics.swift            脱敏诊断日志（256 KiB 轮转）
    WidgetAgents.swift           LaunchAgent 异步安装/校验/卸载
    WidgetSnapshots.swift        调用 CampusWidgetSnapshot 写快照
    WidgetRefresh.swift          后台定时/手动刷新 worker
    WidgetBridge.swift           小组件 loopback 桥接服务（127.0.0.1:49771）
  ui/
    Theme.swift                  浅/深色配色、无点击聚焦描边与弹簧按钮样式
    PurposeAnalysis.swift        消费用途聚合、食堂名精简、Top4+其他合并、niceMax
    AppStore.swift               @MainActor 应用状态机
    LoginView.swift              原生登录卡片与按需 SSOLoginSheet
    TrendChartView.swift         柱状/堆叠柱与平滑贝塞尔折线图、悬停 Tooltip、日期点选
    DashboardView.swift          滑动胶囊侧栏、用途下钻、统计与可展开明细抽屉
    SettingsSheet.swift          电表号设置弹窗
  widget/
    CampusBalanceWidget.swift    SwiftUI 桌面小组件
    build-with-widget.sh         完整发布构建脚本
tests/
  native/main.swift              核心解析、用途聚合、本机电费记录、缓存、并发重登测试
  native/captcha.swift           验证码登录与重试测试
  native/bridge.swift            WidgetBridge 鉴权、合并刷新与故障恢复集成测试
  run-native.sh                  一键运行全部纯 Swift 测试
  run-update.sh                  Sparkle 签名与防篡改测试
```

## 常用命令

```sh
# 跑全量纯 Swift 测试
./tests/run-native.sh

# 重建并启动主应用（不含小组件）
rm -rf ../校园余额-v$(cat VERSION).app && ./desktop/build.sh && open ../校园余额-v$(cat VERSION).app

# 完整发布形态（含小组件与签名校验）
rm -rf ../校园余额-v$(cat VERSION).app && ./desktop/widget/build-with-widget.sh

# 验证 Sparkle 更新签名流程
sh tests/run-update.sh ../校园余额-v$(cat VERSION).app
```

## CI 与发布

- `.github/workflows/ci.yml`：每次推送到 `main` 或 PR 自动执行 `./tests/run-native.sh`、完整 `build-with-widget.sh`、`codesign --verify --deep --strict` 以及 `tests/run-update.sh`。
- `.github/workflows/release.yml`：推送 `v*.*.*` tag 后自动测试、打包签名 DMG + `appcast.xml` 并发布到 GitHub Releases。
