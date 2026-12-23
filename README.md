# 校园余额

在 Mac 上查看北航校园卡、校园网流量和宿舍电费。纯原生 SwiftUI + Swift 实现，启动即出缓存、后台静默更新，不依赖 Node.js、Electron 或任何外部字体资源。

[下载 macOS 版](https://github.com/fyzzzz05/buaa-campus-balance/releases/latest) · [查看更新记录](https://github.com/fyzzzz05/buaa-campus-balance/releases)

![校园余额使用界面](docs/images/dashboard.png)

## 功能

- **校园卡**：查看余额、近 14 天消费趋势、消费用途分类与食堂下钻，支持点击任意日期查看当日消费明细。
- **校园网**：查看流量余额、本期用量与按学校结算日汇总的流量明细。
- **电费**：分别查看照明与空调余额，本机自动记录每日电表余额并估算每日用电费。
- **趋势与交互**：左侧滑动胶囊切换指标，支持 `↑ / ↓` 切换、`R` / `⌘R` 刷新、`Esc` 返回全部用途、柱状图与平滑折线图切换。
- **桌面小组件**：支持 macOS 14+ 小号单卡与中号四项全览组件，支持点击直达对应分类、早晚两次自动更新与手动即时刷新。

## 安装与使用

1. 从 [Releases](https://github.com/fyzzzz05/buaa-campus-balance/releases/latest) 下载 `CampusBalance-v版本号-macOS-arm64.dmg`，拖入「应用程序」。需要 Apple 芯片 Mac 和 macOS 13.5 或更新版本（小组件需 macOS 14+）。
2. 在可访问学校服务的网络中登录。学校要求验证码时，登录页自动展示验证码图片；也可点击「打开学校统一认证」通过官方认证页登录。
3. 点击右上角「电表号」（或 `⌘,`）填写照明和空调电表号。

应用尚未使用 Apple Developer ID 签名与公证，首次打开可能出现 macOS 验证提示。

## 隐私与本机数据

账号密码不会写入项目文件；勾选自动重新登录后，密码使用 AES-256-GCM 加密保存在当前用户私有的 `~/Library/Application Support/CampusBalance` 目录（权限 `600`，不再触发 macOS 钥匙串授权弹窗），退出登录时同步移除。电表设置、本地余额缓存、电费历史记录同样按账号隔离保存于该目录，诊断日志位于 `~/Library/Logs/CampusBalance/diagnostics.ndjson`（256 KiB 自动轮转，不含账号、密码、Cookie 或电表号）。

## 快捷键

- `↑` / `↓`：切换校园卡、校园网、照明、空调
- `R` / `⌘R`：刷新全部数据
- `Esc`：退出用途下钻或取消日期筛选
- `⌘,`：打开电表号设置
- `⌘W`：关闭窗口并保留登录态；`⌘Q`：退出应用

## 本地开发与测试

需要 Apple 芯片 Mac 与完整版 Xcode：

```sh
# 运行纯 Swift 单元与小组件桥接集成测试
./tests/run-native.sh

# 快速构建主应用（无小组件）
./desktop/build.sh

# 完整构建（主应用 + 桌面小组件 + 后台刷新）
./desktop/widget/build-with-widget.sh
```

详细架构与发布流程见 [`docs/macos-development-handoff.md`](docs/macos-development-handoff.md)。

## 许可

[ISC License](LICENSE)
