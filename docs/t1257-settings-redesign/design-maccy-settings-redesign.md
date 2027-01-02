# Maccy 设置页重新设计（ISS-488 / T-1257）

> 状态：**设计预览稿（Draft PR）——待主人批准后才开始 SwiftUI 实现**
> 基线：`mottzz87/Maccy` `origin/master@0eaa4dc`
> 依据：`mottzz87/profiles/ui-design.md` + `DESIGN.md` + 主人原话（2027-01-02）

## 0. 设计声明（必填）

```text
设计声明
- Skill：frontend-design（确立桌面工具克制美学与双栏信息架构）/ mobile-design（状态完备与触控/点击间距意识）/ frontend-design-deslop（删次要标签、去硬描边卡片汤、统一圆角与色彩 Token）
- 主参考：Apple Human Interface Guidelines（macOS 26 Glass Sidebar 双栏设置窗、Inset Grouped 软圆角组、SF Pro 排版层级、Segmented Control、spring 曲线）
- 辅参考：Microsoft Fluent 2（桌面生产力控件密度、弱分层、焦点轮廓）
- 独特风格点：「云朵 = Q 弹动效语言，而不是云朵图形」。不使用任何云朵图标或插画；软弹感落在连续圆角（20/12/999px）、无硬边轻阴影抬升、侧栏选中胶囊微弹与按压缩放（scale 0.97）上。
- Token：窗体固定 760×560（左侧毛玻璃侧栏 200px / 右侧内容 560px）；分组外卡圆角 20px（continuous）、内卡 12px、胶囊 999px；主色跟随 Color.accentColor（默认海盐蓝 oklch(0.57 0.15 248) / 深色 oklch(0.66 0.15 245)）；语义色 granted=绿、warning=琥珀、danger=珊瑚红；字号 3 级（标题 20pt bold、正文 13pt medium、元信息 11pt monospacedDigit）。
- 与参考体系故意不同：
  1. 废除旧版 macOS Settings 窗口各页宽度乱跳（450 / 700 / 650 / 500 / 350–450），统一固定 760×560 玻璃侧栏双栏。
  2. 彻底删掉次要标签、页眉副标题与表单脚注，让「键帽网格 / 开关分组 / 徽章数字 / 分段控件」自己说话。
  3. 忽略页去掉嵌套 TabView，改为顶部单行 Segmented Control；高级页把 config.jsonc 收进一张干净单卡。
- 预览图：
  - settings-general-light.png（通用 · 浅色）
  - settings-categories-light.png（分类 · 浅色）
  - settings-other-panes-dark.png（外观 / 存储 / 忽略 / 高级 · 深色 2×2 总览）
```

## 1. 现状问题 vs 重设计对比

| 页面 | 现状问题（基于 `origin/master@0eaa4dc`） | 重设计方案 |
| --- | --- | --- |
| **窗口壳层** | 顶部旧工具栏，各页宽度不一致（450/700/650/500/350–450） | 统一 `760×560` 玻璃侧栏双栏（左 `200px` 6 胶囊导航，右 `560px` 滚动内容） |
| **通用 `GeneralSettingsPane`** | 辅助功能状态一大段文字；6 个快捷键竖排拖得很长；底部还有一段 `Modifiers` 灰小字 | 顶部**一行状态胶囊**（✅ 已授权 / ⚠️ 需授权 + `打开`）；`开机自启`/`自动更新`+`检查` 单组；**快捷键 2×3 键帽网格**；搜索模式 Segmented Control；行为开关 + 行内修饰键胶囊 |
| **分类 `CategorySettingsPane`** | 顶部副标题 + `tag_reorder_hint` + 4 条长脚注；1px 硬边灰框；风格与其他页割裂 | **删除全部 6 处次要说明/脚注**；内置分类 2×4 软弹卡（彩色圆点+SF 图标+行内改名+开关）；自定义标签横排胶囊（带数量徽章）；密钥双滑块等宽读数右对齐；规则列表单行卡 + 右上 `应用`/`+ 新建` |
| **外观 `AppearanceSettingsPane`** | `Settings.Container(contentWidth: 650)` 表单平铺 | 弹窗位置 3×3 可视化网格选择器 + 显示开关分组 + 预览高度单滑块 |
| **存储 `StorageSettingsPane`** | 450px 窄表单，容量和类型开关零散堆放 | 顶部**单行容量胶囊条**（已用空间 + 红色 `清空`）；`文本/图片/文件` 3 张图标开关卡；保留期限刻度滑块 |
| **忽略 `IgnoreSettingsPane`** | 设置窗 Tab 里又嵌一层 `TabView` | 改为顶部单行 **Segmented Control**（`应用` / `类型` / `正则`）+ 圆角列表卡 + 左下 `+ / -` |
| **高级 `AdvancedSettingsPane`** | 裸 `VStack` + `Divider()` + 硬编码标题，未接任何视觉规范 | 双开关单组（退出清空历史 / 清空系统剪贴板）+ `config.jsonc` 单卡（等宽路径 + `打开/导出/导入` 三胶囊） |

## 2. 本次明确删除的次要说明文案

- `GeneralSettingsPane`：辅助功能长段 `accessibilityStatusDetail`（已授权时完全隐藏，仅未授权/需重启时保留短胶囊提示）与底部 `Modifiers` 解释段落。
- `CategorySettingsPane`：`category_settings_page_subtitle`、`tag_reorder_hint`、`category_settings_builtin_footnote`、`pinboard_settings_footnote`、`category_settings_secret_footnote`、`category_settings_apply_footnote`。
- 其余页：所有默认常驻的长 tooltip 文本改为悬停 `.help(...)` 或由控件布局本身表达。

## 3. 预览图（AI 渲染示意图，实现以真实数据为准）

![通用设置 · 浅色](settings-general-light.png)
![分类设置 · 浅色](settings-categories-light.png)
![外观 / 存储 / 忽略 / 高级 · 深色总览](settings-other-panes-dark.png)

> 示意图与真实实现的两点诚实差异说明：
> 1. `settings-categories-light.png` 中 AI 多画了一张 `Documents` 卡片；真实 `CardCategory` 共有 **7** 个内置分类（`全部 / 图片 / 视频 / 银行卡 / 密钥 / 链接 / 置顶`），且 `全部` **常开无开关**。
> 2. `settings-other-panes-dark.png` 中 4 个小窗的占位侧栏文字各自不同；真实实现统一共用 6 项侧栏（`通用 / 分类 / 外观 / 存储 / 忽略 / 高级`），开关主色统一跟随 `Color.accentColor`。

## 4. 云朵软弹动效 Token（非图形）

- 侧栏选中胶囊切换：`.spring(response: 0.24, dampingFraction: 0.80)`
- 内容页切换：交叉淡入 + `4pt` 轻上浮回弹（`220ms`）
- 分类卡/按钮按压：`scale(0.97) → 1.0`（`120ms`）
- `accessibilityReduceMotion` 开启时全部退化为 `120ms` 纯淡入淡出。

## 5. 五态完备契约

- **正常态**：如预览图所示。
- **空态**：自定义标签为空 / 自动规则为空 / 忽略列表为空时，居中轻量图标 + 单行短句 + 主操作按钮（如 `+ 新建`）。
- **加载态**：计算磁盘占用 / 应用规则到 5 万条历史时，在对应胶囊按钮内显示轻量 spinner，不阻塞界面。
- **错误态**：辅助功能未授权 / `config.jsonc` 解析失败时，顶部出现一行语义色状态胶囊 + 直达修复按钮（`打开系统设置` / `打开配置文件`）。
- **深色模式**：独立校准背景层级与描边对比度，正文对比度 ≥ 4.5:1。

## 6. 实现文件映射（批准后执行）

1. 新增 `Maccy/Settings/SettingsWindowShell.swift`（统一 `760×560` 玻璃侧栏双栏容器 + `SettingsCard` / `SettingsPillButton` 共享组件）
2. 重构 `Maccy/Settings/GeneralSettingsPane.swift`、`CategorySettingsPane.swift`、`AppearanceSettingsPane.swift`、`StorageSettingsPane.swift`、`IgnoreSettingsPane.swift`、`AdvancedSettingsPane.swift`
3. 保持全部既有 `Defaults` key、`KeyboardShortcuts`、`SmartCategoryStore`、`PinboardStore`、`ExternalConfig`、`Accessibility` 逻辑 100% 不变（仅改表现层与删除冗余文案）
