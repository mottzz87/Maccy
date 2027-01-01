# DESIGN.md — mottzz87/Maccy UI 改版视觉规范

> 适用范围：`mottzz87/Maccy` 弹窗与预览面板（`ui-redesign` 分支，待主人拍板后合入实现）
> 规范依据：`mottzz87/profiles/ui-design.md`（2026-12-25）

## 0. 设计声明（必填）

```text
设计声明
- Skill：frontend-design（确立桌面工具克制美学与信息层级）/ mobile-design（状态完备与 5 态/触控间距下限意识）/ frontend-design-deslop（去紫蓝渐变/去卡片汤/OKLCH token/单一记忆点审查）
- 主参考：Apple Human Interface Guidelines（macOS Popover / NSVisualEffectView .popover / macOS 26 NSGlassEffectView / SF Pro 排版层级 / 弹簧动画惯例）
- 辅参考：Microsoft Fluent 2（桌面生产力工具的层级密度、弱分割线、轻表面抬升与焦点轮廓）
- 独特风格点：「云朵 = Q 弹动效语言，而不是云朵图形」。不使用任何云朵图标或装饰插画；全部“软弹感”落在弹簧曲线（response: 0.24–0.32, dampingFraction: 0.78–0.84）、连续圆角（continuous squircle）、选中胶囊微弹与预览抽屉弹性展开上。
- Token：窗体圆角 16 / 选中项与搜索胶囊 10 / 徽章 999 / 预览内块 12；主色跟随系统 `Color.accentColor`（默认克制海盐蓝 `oklch(0.60 0.14 245)`）；语义色 Pin=琥珀 `oklch(0.72 0.14 70)`、搜索全量=青绿 `oklch(0.66 0.11 190)`、危险=珊瑚红 `oklch(0.62 0.18 25)`；字号 3 级梯度（13.5px 标题/正文、12px 预览辅助、11px 快捷键/元数据）。
- 与参考体系故意不同：
  1. 相比原版 Maccy 极紧凑的 22–24px 行高与小圆角（4/7px），适当放宽至 34px（单行紧凑）与 10px 连续圆角，以容纳 4 万条迁入历史下更舒适的扫视密度与双行摘要预览，同时仍保留一屏可见 10+ 条的高效率。
  2. Pins 置顶区不靠单条分割线混排，而是独立微抬升浅底容器 + 琥珀微标，与下方「最近 1000 条」历史一眼区分。
  3. 明确区分「默认视图（最近 1,000 / 共 40,000）」与「搜索视图（全量 40,000 命中）」——用一颗静默的右上角数据胶囊表达范围，避免用户误以为旧历史丢失，且无多余解释小字。
- 设计稿 / 原型：`docs/design-maccy-ui-redesign.md`、`docs/maccy-ui-redesign-mockup.html`（分支 `ui-redesign`）
```

## 1. 定位与三词美学本质

- **这是什么**：高频快捷键唤起的 macOS 菜单栏剪贴板历史弹窗（桌面效率工具，4 万条文本历史场景）。
- **核心任务**：0.2 秒打开 → 扫视/搜索 → 回车粘贴，不被多余说明打断，同时一眼分清 Pin 与最近历史、清楚当前看的是「最近 1000」还是「全量搜索」。
- **品牌形容词**：`利落`、`通透`、`软弹`、`克制`、`原生`。
- **三词美学本质**：`Glass · Crisp · Spring`（毛玻璃通透 / 排版利落 / 交互软弹）。

## 2. 色彩系统（OKLCH 语义 Token）

深浅双模式独立校准，正文对比度 ≥ 4.5:1；不硬编码紫蓝渐变或刺眼纯黑纯白。

| Token | 浅色模式 (Light) | 深色模式 (Dark) | SwiftUI 对应 | 用途 |
| --- | --- | --- | --- | --- |
| `--surface-glass` | `oklch(0.98 0.005 240 / 0.78)` | `oklch(0.20 0.01 250 / 0.76)` | `GlassEffectView` / `VisualEffectView(.popover)` | 弹窗主体毛玻璃底 |
| `--surface-elevated` | `oklch(1.0 0 0 / 0.58)` | `oklch(0.28 0.01 250 / 0.52)` | `.white.opacity(0.55)` / `.white.opacity(0.07)` | 搜索栏、Pin 分组底、预览面板内块 |
| `--fg-primary` | `oklch(0.22 0.01 250)` | `oklch(0.95 0.005 250)` | `.primary` | 列表主文本、输入字 |
| `--fg-secondary` | `oklch(0.48 0.015 250)` | `oklch(0.72 0.01 250)` | `.secondary` | 应用名、时间戳、元信息 |
| `--fg-muted` | `oklch(0.60 0.012 250)` | `oklch(0.56 0.01 250)` | `.tertiary` | 占位符、无焦点快捷键 |
| `--border-hairline` | `oklch(0.25 0.01 250 / 0.08)` | `oklch(0.95 0.005 250 / 0.10)` | `Color.primary.opacity(0.08)` | 极细内描边与分隔 |
| `--accent` | `oklch(0.57 0.15 248)` | `oklch(0.66 0.15 245)` | `Color.accentColor` | 选中行高亮、搜索焦点环 |
| `--accent-soft` | `oklch(0.57 0.15 248 / 0.14)` | `oklch(0.66 0.15 245 / 0.24)` | `Color.accentColor.opacity(...)` | 悬停/次级选中 |
| `--pin` | `oklch(0.70 0.14 72)` | `oklch(0.76 0.13 76)` | 自定义 `Color("PinAmber")` | Pin 置顶微标与分组点缀 |
| `--pin-soft` | `oklch(0.78 0.10 76 / 0.14)` | `oklch(0.74 0.12 74 / 0.14)` | `PinAmber.opacity(0.14)` | Pin 容器轻底色 |
| `--scope-all` | `oklch(0.58 0.11 190)` | `oklch(0.72 0.11 190)` | 自定义 `Color("ScopeTeal")` | 搜索「全量 40k」范围胶囊 |
| `--danger` | `oklch(0.58 0.19 25)` | `oklch(0.68 0.17 25)` | `.red` | 清空/错误状态 |

## 3. 排版层级（最多 3 级）

使用系统 SF Pro / PingFang SC / Hiragino Sans 混排栈（macOS 原生，零额外字体包体积）；等宽数字用于序号、计数与时间。

| 层级 | 字号 / 行高 | 字重 | 特性 | 用途 |
| --- | --- | --- | --- | --- |
| Primary | `13.5px / 1.38` | 400（选中/Pin 500） | 单行截断 `...` | 列表剪贴板标题、搜索框输入 |
| Secondary | `12px / 1.45` | 400 | `tabular-nums` | 预览正文辅助、分组小标题、空/错提示 |
| Meta | `11px / 1.2` | 500 | `tabular-nums` | 快捷键徽章（`⌘1`）、范围胶囊（`1,000 / 40k`）、时间戳 |

代码/JSON 预览正文单独使用 `SF Mono / ui-monospace` `12px / 1.5`，不用于普通 UI 标签。

## 4. 间距、圆角与密度 Token

| Token | 数值 | 说明 |
| --- | --- | --- |
| `windowRadius` | `16px` (`continuous`) | 弹窗外框（`FloatingPanel`） |
| `itemRadius` | `10px` (`continuous`) | 搜索框、列表选中项、Pin 容器 |
| `previewBlockRadius` | `12px` (`continuous`) | 预览面板图片/代码块内框 |
| `capsuleRadius` | `999px` | 范围胶囊、快捷键键帽、状态微标 |
| `outerPadding` | `10px` | 窗体四周内边距 |
| `rowHeight` | `34px`（紧凑模式可选 `28px`） | 列表默认行高，含上下留白 |
| `rowGap` | `2px` | 相邻行间距，连续多选时合并为 `0` |
| `iconSize` | `16px` | 应用图标尺寸（居中对齐） |
| `popoverWidth` | `380px`（展开预览后 `+340px = 720px`） | 主列表宽度 + 侧滑预览宽度 |

## 5. 云朵 = Q 弹动效语言（非图形）

- **核心纪律**：绝不画云朵 icon、波浪边框或漂浮云背景。所谓「云朵」仅指触感与物理曲线：**轻盈启动、微过冲回弹、迅速落定**。
- **主弹簧（选中切换 / Pin 移动 / 焦点胶囊）**：
  - SwiftUI：`.spring(response: 0.24, dampingFraction: 0.80)`
  - CSS 原型：`cubic-bezier(0.22, 1.22, 0.36, 1)`，时长 `240ms`
- **面板弹簧（预览侧栏展开/收起、弹窗出现）**：
  - SwiftUI：`.spring(response: 0.32, dampingFraction: 0.84)`
  - CSS 原型：`cubic-bezier(0.22, 1.15, 0.36, 1)`，时长 `300ms`
- **按压反馈（复制/Pin/清空按钮）**：`scale(0.96)` → `1.0` 瞬时回弹 `120ms`。
- **Reduce Motion 兜底**：开启系统「减弱动态效果」时自动退化为 `120ms` 纯透明度淡入淡出，无位移缩放。

## 6. 五态完备契约

1. **Normal（默认态）**：显示 Pin 置顶组 + 最近 `1,000` 条滚动列表；搜索栏右侧静默胶囊显示 `最近 1,000`（悬停/tooltip 提示总库 `40,000` 条）。
2. **Search（全量搜索态）**：输入任意关键字即切换为全量 `40,000` 检索，胶囊变为青绿 `全量 · N 条命中`；高亮命中词；无 Pin 分组打扰或仅保留命中 Pin。
3. **Empty（空 / 无匹配态）**：居中文案简洁直接（如「无匹配结果」+「清除搜索」按钮 / 「剪贴板历史为空」），不写长篇说教。
4. **Loading（加载 / 全量检索中态）**：仅在耗时 >120ms 时于搜索栏内右侧显示轻量 spinner 与微弱脉冲骨架行（3 行），避免闪烁。
5. **Error（只读/数据库异常态）**：顶部一行珊瑚红轻提示条（「历史库只读，新复制暂不保存」+「重试」），列表仍可浏览粘贴，不阻塞工作流。

## 7. 明确禁止（反模式清单）

- 禁止紫蓝渐变背景、彩虹光晕、AI 模板式重阴影大卡片堆叠。
- 禁止用多余副标题/解释句填满每行（不要在每行下面写「来源：Chrome · 复制于 3 分钟前 · 共 2 次」——这些属于右侧预览区）。
- 禁止把 Pin 与普通历史仅靠一个极小图标混排；必须用独立容器 + 琥珀微标形成空间隔离。
- 禁止在 4 万条全量搜索时让界面假死或丢失 `⌘1..9` / `↑↓` / `Enter` 键盘导航。
