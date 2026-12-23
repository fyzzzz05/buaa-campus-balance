# 校园余额 UI 选型清单

## 组件

| 场景 | 优先看的示例 | 可复用的部分 |
| --- | --- | --- |
| 切换校园卡、校园网和电费 | [Radix Primitives · Tabs](https://www.radix-ui.com/primitives/docs/components/tabs) | 选中态、方向键导航和焦点管理 |
| 切换图表类型或深浅色 | [shadcn/ui · Toggle Group](https://ui.shadcn.com/docs/components/base/toggle-group) | 单选切换、紧凑尺寸和相邻按钮样式 |
| 编辑宿舍和电表设置 | [shadcn/ui · Dialog](https://ui.shadcn.com/docs/components/radix/dialog) | 表单弹窗、取消和保存、关闭后回到触发按钮 |

## 动效

| 场景 | 优先看的示例 | 可复用的部分 |
| --- | --- | --- |
| 点下刷新按钮 | [Animate UI · Icon Button](https://animate-ui.com/docs/primitives/animate-ui/icon-button)、[Motion · Spring 可视化](https://motion.dev/docs/spring#visualiser) | 轻微按压回弹，可调速度和回弹幅度 |
| 请求等待中 | [LDRS · The Loaders](https://uiball.com/ldrs/#the-loaders) | 先看 Ring、Tailspin、Dot Pulse，比较小尺寸下的辨识度 |
| 余额扫光 | [Animate UI · Shine](https://animate-ui.com/docs/primitives/animate-ui/shine) | 可配置单次播放、扫过速度和角度，余额保持可读 |
| 新余额出现 | [NumberFlow · Examples](https://number-flow.barvian.me/examples) | 看小数位和单位如何在数值变化时保持稳定 |
| macOS 原生刷新反馈 | [SF Symbols · Animations](https://developer.apple.com/design/human-interface-guidelines/sf-symbols#Animations)、[WidgetKit · 数据更新动效](https://developer.apple.com/documentation/widgetkit/animating-data-updates-in-widgets-and-live-activities) | 先看 Pulse、Rotate 和 SwiftUI 的 `.numericText()`，再按 WidgetKit 的系统版本和两秒动效上限验证 |

在 Web 和 Electron 的现有 HTML、CSS、JS 里复用选中的交互。桌面小组件用 SwiftUI 实现并在实际桌面验证。刷新等待期间保留旧余额，收到新余额后再做数字过渡。
