# Maccy 仿 Paste 底部横向卡片流 — UI 设计方案（只改 UI）

> 关联工单：`ISS-425` / `T-1120`（仓库：`mottzz87/Maccy`，基线 `origin/master @ 746d768`，不推上游）
> 硬性边界：**只改 UI 层**。不动 `HistoryItem` 数据模型、SwiftData Schema、`Storage.sqlite`、`History.maxRenderedUnpinnedItems = 1_000` 渲染上限及 `Search.swift` 全量搜索逻辑。
> 状态：**设计稿待主人拍板**（拍板后流转 `T-1121` 实现）。

---

## 1. 设计声明（按 `profiles/ui-design.md` §5）

```text
设计声明
- Skill：frontend-design（单一视觉记忆点：贴底横向卡片流 + 语义色卡头）/ frontend-design-deslop（去模板味：不用紫蓝渐变、不堆多余角标）/ mobile-design（空/加载/错误/无匹配/离线只读五态、reduced motion 与无障碍）
- 主参考：Paste for macOS（贴底全宽横向卡片流、顶部搜索 + 彩色圆点分类胶囊、彩色卡头 + 来源 App 图标、底部字符数）+ Apple Human Interface Guidelines（macOS 原生毛玻璃 `GlassEffectView`/`VisualEffectView`、SF 字体体系、弹簧动效、键盘优先）
- 辅参考：Microsoft Fluent 2（生产力工具的轻表面抬升、清晰焦点环与稳定对比度）
- 独特风格点：顶部是极简的「搜索框 + 彩色圆点分类胶囊」一条龙，下方是贴底横向滚动卡片流；每张卡片采用「高亮蓝/语义色头部（类型 + 相对时间 + 骑跨来源 App 图标）+ 干净正文区 + 底部字符数与快捷键」。选中卡用系统强调色描边 + 轻微上浮放大表达焦点。
- Token：面板圆角 24px / 卡片圆角 16px / 胶囊 999px；面板高 312px（可调 280–360px）；卡片 236 × 204px（间距 12px）；卡头高 44px；字号：类型/正文 13px、时间/字符数 11px；动效 `spring(response: 0.28, dampingFraction: 0.84)`。
- 与 Paste 的刻意取舍（因「只改 UI」约束）：
  1. 顶部「剪贴板 / 置顶 / 实用链接 / 秘钥 / 图片」分类标签为**纯 UI 层即时视图筛选**（基于现有 `item.pin` / `hasImage` / `hasFileURLs` / URL 正则 / 密钥特征词），**不新增持久化 Pinboard 表**；如后续需要自定义持久化分组，另立数据层单。
  2. 沿用 `History.swift` 既有 `maxRenderedUnpinnedItems = 1_000` 渲染上限与全量搜索穿透；搜索框非空时显示「全量命中 · N 条」提示。
  3. 不做 iCloud 同步、不改 `HistoryItem.title`、不做 Paste 旧库导入。
- 原型：docs/maccy-paste-ui-mockup.html（浏览器打开可交互切换分类、搜索、←/→ 键导航、深浅色与五态）
```

---

## 2. 布局结构图

```text
┌──────────────────────────────────────────────────────────────────────────────────────────┐
│ [🔍 搜索剪贴板…        ]   (● 剪贴板)  (● 置顶)  (● 实用链接)  (● 秘钥)  (● 图片)  [1k/40k] │ ← 顶部栏 52px
├──────────────────────────────────────────────────────────────────────────────────────────┤
│  ╭──────────────────╮   ╭──────────────────╮   ╭──────────────────╮   ╭──────────────╮   │
│  │ 文本     2 分钟前 │   │ 链接     8 分钟前 │   │ 代码    14 分钟前 │   │ 图片  43分前 │   │ ← 卡头 44px（语义色）
│  │            [App] │   │            [App] │   │            [App] │   │        [App] │   │   来源图标右下压边
│  │                  │   │                  │   │                  │   │              │   │
│  │ 正文摘要区域……    │   │ https://github.  │   │ static let max   │   │  [ 缩略图 ]   │   │ ← 正文区（自适应）
│  │ 支持多行截断、    │   │ com/mottzz87/    │   │ RenderedItems    │   │              │   │
│  │ 代码等宽、色块    │   │ Maccy/actions    │   │ = 1_000          │   │  1280×720    │   │
│  │                  │   │                  │   │                  │   │              │   │
│  │ 148 字符     ⌘1  │   │ 42 字符      ⌘2  │   │ 192 字符     ⌘3  │   │ 412 KB   ⌘4  │   │ ← 底栏 28px
│  ╰──────────────────╯   ╰──────────────────╯   ╰──────────────────╯   ╰──────────────╯   │
│  ←/→ 选择 · ⏎ 粘贴 · ⌥⏎ 纯文本 · ⌘P 置顶 · Space 预览 · Esc 关闭                              │ ← 极简提示条 26px
└──────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. 设计 Token（浅色 / 深色）

| Token | 浅色模式 | 深色模式 | 用途 |
|---|---|---|---|
| `--surface-dock` | `rgba(244, 246, 250, 0.80)` | `rgba(28, 32, 39, 0.80)` | 贴底毛玻璃托盘（`GlassEffectView` / `VisualEffectView` `.popover`） |
| `--surface-card` | `#FFFFFF` | `#252A33` | 卡片正文区背景 |
| `--card-header-text` | `#2B7CF6`（默认蓝头） | `#2B7CF6` | 文本卡片头部，对标 Paste 标志性蓝头 |
| `--card-header-link` | `#169C94` | `#169C94` | 链接卡片头部（青绿） |
| `--card-header-code` | `#3B5B92` | `#3B5B92` | 代码 / 命令卡片头部（钢蓝） |
| `--card-header-secret` | `#D97706` | `#C76B08` | 秘钥 / Token 提示卡片头部（琥珀） |
| `--card-header-image` | `#6E56CF` | `#654DC4` | 图片卡片头部（靛紫） |
| `--card-header-pin` | `#E0911E` | `#D68718` | 置顶条目右上角标 / 置顶圆点 |
| `--selection-ring` | `#2B7CF6`（2.5px） | `#5B9BFF`（2.5px） | 选中卡外描边 |
| `--fg-primary` | `#1B2029` | `#EEF1F6` | 正文主文字 |
| `--fg-muted` | `#747E8C` | `#8F99A8` | 字符数、快捷键、空态说明 |
| `--radius-dock` / `--radius-card` | `24px` / `16px` | 同左 | 面板 / 卡片圆角（`.continuous`） |
| `--motion-spring` | `response: 0.28, damping: 0.84` | 同左 | 选中切换、面板呼出、分类胶囊滑动 |

---

## 4. 只读数据契约（不动数据层）

所有卡片展示字段直接读取现有 `HistoryItemDecorator`：

| UI 展示位 | 读取来源（零新增持久化字段） |
|---|---|
| 卡片类型与头色 | 纯 UI 派生函数：优先 `hasImage` → 图片；`hasFileURLs` → 文件；正则命中 `^https?://` → 链接；命中典型 Token/Key 前缀（`ghp_`/`sk-`/`eyJ`/`ssh-`） → 秘钥（正文默认遮罩，悬停/预览可见）；命中多行代码特征 → 代码；其余 → 文本 |
| 相对时间 | `RelativeDateTimeFormatter` 格式化 `item.item.lastCopiedAt` |
| 来源 App 图标 | 既有 `item.applicationImage.nsImage`（右下角 28×28 圆角压边） |
| 卡片正文 | 图片：`item.thumbnailImage`；文本/代码/链接：`item.attributedTitle ?? item.title`（最多 6–8 行截断） |
| 底部字符数 | 文本：`item.text.count`（`"148 字符"`）；图片：`item.imageSize ?? "图片"`；文件：`"\(item.item.fileURLs.count) 个文件"` |
| 置顶标记 | 既有 `item.isPinned`（`item.pin != nil`） |
| 快捷键角标 | 既有 `item.shortcuts`（`⌘1..⌘9` / `⌥1..⌥9`） |

> 隐私安全细节：纯 UI 识别为「秘钥」类的卡片在卡片流正文默认显示 `••••••••••`（防旁窥），仅保留前后 4 位与总字符数；用户选中后按 Space 预览或 `⏎` 粘贴完全走既有逻辑。

---

## 5. 五态契约

1. **默认态**：展示「置顶」+「最近 1,000 条」横向卡片流；右上胶囊显示 `最近 1,000 / 40,000`。
2. **搜索态**：输入非空时实时沿用 `History.swift` 全量搜索结果，右上胶囊切换为 `全量命中 · N`。
3. **空 / 无匹配态**：居中轻提示 + 「清除搜索 / 切回剪贴板」单按钮。
4. **加载 / 检索中态**：3 张横向卡片骨架屏 shimmer，不阻塞输入焦点。
5. **异常 / 只读态**：顶部细红提示条（如 SwiftData 读取失败时），带「重试」按钮。

---

## 6. SwiftUI 文件映射（对照 `origin/master @ 746d768`）

| 现有文件 | 改动范围 | 说明 |
|---|---|---|
| `Maccy/Observables/Popup.swift` | **小改** | 调整面板尺寸与定位（贴底全宽横向 Dock 高度约 `312pt`、圆角 `24pt`）；保留既有失焦关闭与屏幕边界逻辑 |
| `Maccy/Views/ContentView.swift` | **小改** | 将主容器由竖向窄窗切换为贴底横向托盘容器（保留 `GlassEffectView`/`VisualEffectView` 与 `KeyHandlingView`） |
| `Maccy/Views/HeaderView.swift` | **改 UI** | 重排为单行：左侧紧凑搜索框 + 中部彩色圆点分类胶囊（纯 `@State var selectedCategory`）+ 右侧 `1k / 40k` 范围胶囊与预览开关 |
| `Maccy/Views/HistoryListView.swift` | **改 UI** | `ScrollView(.horizontal)` + `LazyHStack(spacing: 12)` + `ScrollViewReader`；先拼 `pinnedItems` 再拼 `unpinnedItems`（按 UI 分类过滤）；**不改 `appState.history.unpinnedItems` 源逻辑** |
| `Maccy/Views/HistoryCardView.swift` | **新增（UI）** | Paste 式单卡组件：44px 彩色头部（类型 + 相对时间 + 压边来源图标）+ 正文区（文本/代码/URL/色块/图片/秘钥遮罩）+ 底部字符数与快捷键 |
| `Maccy/Views/KeyHandlingView.swift` | **小改** | 保留 `↑/↓` 兼容，新增 `←/→` 横向移动选中索引；其余 `⏎ / ⌥⏎ / ⌘P / Space / Esc` 全部沿用 |
| `Maccy/Views/FooterView.swift` | **改 UI** | 压成 `26pt` 单行极简快捷键提示条，保留「清空」危险操作二次保护 |
| `Maccy/Models/HistoryItem.swift` | **不改** | 保持数据模型与 SwiftData Schema 零改动 |
| `Maccy/Observables/History.swift` | **不改** | 保持 `maxRenderedUnpinnedItems = 1_000` 与全量搜索零改动 |
| `Maccy/Search.swift` | **不改** | 保持现有搜索算法与性能零改动 |

---

## 7. 4 万条性能护栏

- **默认只渲染 1,000 条未置顶 + 全部置顶**（直接复用 `History.swift` 既有逻辑）。
- **`LazyHStack` 视口虚拟化**：macOS 底部一屏仅可见 5–6 张卡，非可见卡不触发 `thumbnailImage` 解码。
- **纯 UI 分类过滤 memoize**：仅在 `selectedCategory` 或 `unpinnedItems` 变化时重算，禁止在 `body` 内对 40,000 条跑正则。
- **减弱动态效果**：读取 `@Environment(\.accessibilityReduceMotion)`，开启时将弹性缩放降级为 120ms 淡入。
