# Maccy 弹窗 UI 改版设计方案（`ui-redesign`）

> 对应工单：`ISS-422 / T-1116`（Pickle 设计）
> 状态：**设计稿已交付，未经主人拍板不流转代码实现。**
> 关联文件：根目录 `DESIGN.md` · 可交互原型 `docs/maccy-ui-redesign-mockup.html`

## 1. 现状诊断（基于 `mottzz87/Maccy@master` 实码）

逐一阅读 `Maccy/Views/` 与 `Maccy/Observables/Popup.swift` 后，现版弹窗在迁入 4 万条历史后有 5 个明确体验瓶颈：

1. **视觉过紧、层级平淡**：`Popup.itemHeight` 仅 `22/24px`、`cornerRadius` 仅 `4/7px`、`outerPadding` 仅 `5px`（`Observables/Popup.swift:22-38`）。文本与边界贴得过近，长中文/日文标题与代码片段很难快速扫视。
2. **搜索范围不可见**：`SearchFieldView` 只是 23px 灰色圆角框，无范围状态指示。实施「默认渲染最近 1,000 条 + 搜索全量 40,000 条」后，用户无法一眼确认自己搜到的是全部历史还是最近 1,000 条。
3. **Pin 与普通历史区分太弱**：`PinsView` 与 `HistoryListView` 仅靠一条细 `Divider` 分隔，条目视觉完全相同，置顶内容容易与普通历史混淆。
4. **预览区元数据平铺**：`PreviewItemView` 底部用多个 `HStack(spacing: 3)` 堆叠 `Application / Dimensions / Size / FirstCopyTime / LastCopyTime / NumberOfCopies`，信息噪点较高，挤压正文预览空间。
5. **动效缺乏质感**：`ContentView` 与 `HeaderView` 使用 `.default.speed(3)` 与 `.easeInOut(duration: 0.2)`，切换与侧栏展开略显生硬，缺少 Apple 原生的弹性阻尼反馈。

## 2. 改版核心布局（ASCII 结构草图）

```text
╭────────────────────────────────────╮╭──────────────────────────────────╮
│  🔍 搜索 40,000 条历史...  [最近1k] [◫] ││  代码 · Safari · 2分钟前   [📌] [✎] │
├────────────────────────────────────┤│ ┌──────────────────────────────┐ │
│ ┌─ 📌 置顶 ──────────────────────┐ ││ │ const items = history.slice( │ │
│ │ [App] deploy-prod.sh      ⌥1  │ ││ │   0, MAX_RENDER_COUNT        │ │
│ │ [App] 市川市役所 地址      ⌥2  │ ││ │ );                           │ │
│ └────────────────────────────────┘ ││ └──────────────────────────────┘ │
│                                    ││                                  │
│ 最近                               ││ 复制 4 次 · 首次 12/28 14:22     │
│ │ [App] ▍const items = hist... ⌘1 ││ ──────────────────────────────── │
│ │ [App]  #3B82F6               ⌘2 ││ ⏎ 粘贴  ⌥⏎ 纯文本  ⌘P 置顶  ⌫ 删除 │
│ │ [App]  图片 1280×720          ⌘3 ││                                  │
│ │ [App]  「来週の火曜日に…」     ⌘4 ││                                  │
│ ...                                ││                                  │
├────────────────────────────────────┤╰──────────────────────────────────╯
│ ⏎ 粘贴   ⌘P 置顶   ⌘, 设置   清空▾  │
╰────────────────────────────────────╯
```

### 关键设计决策

- **主/辅体系**：Apple HIG（macOS Popover / Liquid Glass / `NSVisualEffectView`）为主 + Microsoft Fluent 2（生产力列表密度与轻表面抬升）为辅。
- **云朵 = Q 弹动效语言**：不画任何云朵图形。选中胶囊切换、Pin 置顶进出、预览侧栏开关全部改用弹簧曲线（`response: 0.24–0.32`, `dampingFraction: 0.80–0.84`）。
- **少字多空间**：列表行严格单行（左：16px 应用图标 / 色块 / 缩略图；中：单行标题 + Pin 行琥珀细点；右：键盘快捷键键帽）。**不在列表行堆来源、时间、复制次数**——这些统一收进右侧预览区底部 1 行紧凑元信息栏。
- **搜索范围胶囊**：搜索栏内右侧内置一颗 11px 胶囊：
  - 空搜索：`最近 1,000`（中性半透明，静默不抢戏）
  - 有搜索词：`全量 · N`（青绿轻底色，明确已穿透 40,000 条）
  - 搜索中（>120ms）：细 spinner + 轻微骨架行
- **Pin 独立容器**：`PinsView` 包裹在 `RoundedRectangle(cornerRadius: 10, style: .continuous)` 浅琥珀微底容器（`--pin-soft`）+ `0.5px` 细描边中，分组标题仅「置顶」二字与一颗小图钉符号，与下方「最近」滚动列表清晰分层。

## 3. SwiftUI 文件映射表（供主人拍板后交由 Muse 实现）

| 现有文件 | 改动范围 | 对应 Token / 规格 |
| --- | --- | --- |
| `Observables/Popup.swift` | 调整常量 | `outerPadding=10`, `cornerRadius=10`, `windowRadius=16`, `itemHeight=34`（保留紧凑开关 `28`） |
| `FloatingPanel.swift` | 圆角与材质 | `cornerRadius = 16`，连续曲线 `continuous`，保留 `NSGlassEffectView` / `NSVisualEffectView` |
| `Views/SearchFieldView.swift` | 搜索栏升级 | 高度 `36px`，内置范围胶囊（`最近 1,000` / `全量 · N`）与清除按钮回弹 |
| `Views/HeaderView.swift` | 顶栏对齐 | 与列表区统一 `10px` 水平边距，右侧预览按钮使用 `sidebar.right` / `sidebar.left` 胶囊按钮 |
| `Views/PinsView.swift` | 独立容器 | 外层加 `--pin-soft` 圆角容器 + 琥珀细描边 + 极简「置顶」标题行 |
| `Views/HistoryListView.swift` | 分组与 5 态 | 添加「最近」轻量分组头、支持 Empty / Loading / Error 视图；滚动区配合 T-1114 只渲染最近 1,000 条 |
| `Views/ListItemView.swift` | 选中胶囊与动效 | 行高 `34px`，选中态改用弹簧 `matchedGeometryEffect` 或平滑背景过渡，连续多选保持连接圆角 |
| `Views/PreviewItemView.swift` | 预览结构重构 | 顶部 1 行来源+时间+操作按钮（置顶/编辑）；中间弹性正文/代码/图片内块；底部压缩为 1 行紧凑统计 + 快捷键提示 |
| `Views/FooterView.swift` | 底栏精简 | 高度压缩至 `32px`，保留核心快捷提示与清空操作（`⌥` 切换清空全部保持不变） |

## 4. 验收与后续步骤

1. **主人验收**：打开 `docs/maccy-ui-redesign-mockup.html` 检查浅色/深色模式、5 种状态切换、搜索 `40,000` 模拟命中、Pin 视觉区分与 Q 弹弹簧动效。
2. **拍板前不流转**：按 `ISS-422` 要求，**未经主人明确拍板，不创建或流转 UI 实现单**。
3. **拍板后建议拆分**：先与 `T-1114`（只渲染最近 1,000 条）对齐合并到 `main`，再由 Muse 基于 `ui-redesign` 实现 SwiftUI 改动并在 4 万条模拟数据下复测打开耗时与帧率，由 `G_N875` 做 QA 回归。
