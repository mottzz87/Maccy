# Maccy 自定义标签分类、标签编辑与键盘流回归设计（ISS-452 / T-1159）

> 基线分支：`mottzz87/Maccy@origin/master`（`8e08c5e`，已合入 PR #14 非抢焦点自动粘贴、PR #15 Pinboard 基础设施、PR #16 5 万条有界窗口与全库索引）  
> 目标仓库：`mottzz87/Maccy`（仅 `arm64`，**不推上游**）  
> 下游对接：`T-1160`（实现）、`T-1161`（QA 验收）

---

## 设计声明（ui-design.md §5 必填）

```text
设计声明
- Skill：frontend-design（信息架构与克制视觉）/ mobile-design（五态与触控/键盘可达）/ frontend-design-deslop（砍掉双「全部」与多余说明小字）/ better-*（typography / colors / motion / layout）
- 主参考：Apple Human Interface Guidelines（半透明材质、胶囊筛选、SF 排版层级、原生 NSMenu/Popover、克制 spring 动效）
- 辅参考：Microsoft Fluent 2（桌面生产力工具的紧凑密度与中性灰阶边界）
- 独特风格点：沿用 Maccy 贴底 Dock 卡片流语言，标签只用「彩色圆点 + 短名」表达，靠布局与颜色层级说话，零多余次要标签说明
- Token：沿用现有 DockPalette（圆角：卡片 14 / 胶囊 999 / 内块 6–8 / 弹层 12；8 色标签色盘 PinboardColor；字号：标题 13 / 胶囊与正文 12 / 元数据 10.5–11；动效：spring(0.28, 0.84)）
- 与参考体系故意不同：
  1) 取消顶部两行重复的「全部」胶囊，合并认知层级（左内置类型，右分隔线 + 自定义标签）；
  2) 卡片多标签采用「最多 3 枚紧凑色点胶囊 + +N」，不把完整标签名堆满卡片底部，避免视觉噪音；
  3) 保持 PR #14 托盘打开时不抢目标 App 视觉焦点，键盘接管仅在托盘展示期生效。
- 交互原型：docs/maccy-tags-mockup.html（仓库同分支）
- 关联任务：ISS-452 / T-1159（上游设计） → T-1160（实现） → T-1161（QA）
```

---

## 1. 现状诊断（基于 `origin/master@8e08c5e`）

仓库里**已经存在**标签持久化与基础交互，不需要推倒重做或改 SwiftData schema：

| 能力 | 现状文件 | 当前状态 | 缺口 |
| --- | --- | --- | --- |
| 标签数据模型 & 持久化 | `Observables/PinboardStore.swift` | 已用 `Defaults[.pinboards]` + 内容 SHA-256 指纹存储，多标签支持，重启不丢，不碰 SwiftData | `fingerprints(forBoard:)` 每次调用都 `Set(...)` 临时构建，5 万条筛选需加内存索引缓存 |
| 标签 CRUD & 8 色色盘 | `Views/PinboardBarView.swift` | 已实现新建/重命名 Sheet、删除确认 Alert、右键 `NSMenu` 8 色点选择器、拖拽卡片到胶囊打标 | 顶部 `HeaderView` 与 `PinboardBarView` **各有一个「全部」胶囊**，层级重复 |
| 卡片打标签入口 | `Views/HistoryCardView.swift` | 已支持右键菜单 `pinboard_move_to` 多选（`✓` 勾）与 `remove_from_all` | 1) **卡片本身不显示已贴标签**，不右键就看不出属于哪个标签；2) 无 hover/键盘快捷入口（如 `⌘T`） |
| 键盘流（PR #14 后） | `FloatingPanel.swift` / `KeyHandlingView.swift` | 托盘打开时 `requestsKeyOnOpen = false`，只有点击搜索框才 `becomeKeyForSearchInput()` | 不点搜索框时，`←/→/⏎/Esc/⌘1-9/打字搜索` 会落入目标 App |

---

## 2. 信息架构与视觉方案（克制、布局自己说话）

### 2.1 顶部栏：消除双「全部」

保留双行结构（避免窄屏截断），但职责彻底分开，**去掉 `PinboardBarView` 中重复的「全部」胶囊**：

```text
Row 1（搜索 + 内置类型 + 范围/操作）
[ 🔍 搜索...          ]  [● 全部] [● 置顶] [● 链接] [● 秘钥] [● 图片]      [最近 1,000 / 50,730]  [⚙] [⏻]

Row 2（仅用户自定义标签区；无标签时仅显示轻量的「+ 标签」胶囊）
[● 工作] [● 常用命令] [● 灵感] [● 待整理]  ···（横向滚动，无滚动条）···   [+]
```

- **单选互斥高亮**：
  - 点击 Row 1 任意内置类型（含「全部」）→ 清空 `pinboardID`，激活对应类型胶囊。
  - 点击 Row 2 任意自定义标签 → 保持 `category = .all`，高亮该标签胶囊（`isActive`：白/亮底 + `0.5px` 描边 + 轻阴影），并显示与标签色一致的圆点。
  - **再点一次已激活的自定义标签胶囊** → 取消筛选回到「全部」（降低往返移动光标成本）。
- **无多余说明文字**：不加「自定义标签：」「拖卡片到这里」等常驻副标题；只在空态下让 `+` 按钮旁边显示短词 `+ 标签`，有至少 1 个标签后收敛为纯圆形 `+` 图标按钮（tooltip 显示「新建标签」）。
- **计数可选克制**：标签胶囊默认只放 `[色点] 名称`，不堆数字角标；悬停 tooltip 展示「标签名 · N 条」。

### 2.2 标签新建 / 重命名 / 改色 / 删除

沿用并打磨现有 `PinboardBarView`：
- **新建**：点 `+` 打开轻量 Popover/Sheet（宽 `280–320pt`，`input` 自动聚焦 + 8 色圆点单选 + 取消/创建，`⏎` 提交、`Esc` 取消）。**重名校验**：trim 后忽略大小写判重，重复时输入框下方单行红字提示「已存在同名标签」，禁用提交。
- **右键菜单**（标签胶囊）：
  - `重命名…`（打开同一编辑器，预填原名与当前色，支持**同时改名和改色**——现状 `init` 硬编码了 `.red`，实现单顺手修掉）
  - `删除标签…`（危险色，二次确认 Alert，文案明确「仅删除标签，剪贴板卡片不会丢失」；若删除的是当前激活标签，自动退回「全部」）
  - 分隔线
  - 一行 8 色圆点（选中态带外圈 ring），点击即刻生效并关闭菜单
- **拖拽打标**：卡片拖至某标签胶囊上方时，胶囊边框切为该标签色 `1.5px` 高亮并轻微放大（`scale 1.03`），松手写入并给胶囊一次轻脉冲动效（spring `0.25s`）。

### 2.3 卡片多标签展示（本次核心视觉补齐）

在 `HistoryCardView.footer` **现有复制时间行与字符数行之间**，仅当该卡片有至少 1 个标签时，渲染一行极紧凑的标签条（高度 `18pt`，卡片总高度保持不变，压缩 `body` 底部留白或收紧 `footer` 内部间距 `2px`，不拉高整个 Dock）：

```text
┌──────────────────────────┐
│ [App] 文本         21:04 │  ← Header（保持不变）
├──────────────────────────┤
│                          │
│  git status --short      │  ← Body（保持不变）
│                          │
├──────────────────────────┤
│ ● 工作  ● 常用命令  +1   │  ← 新增：最多 3 枚紧凑胶囊（仅在有标签时出现）
│ 12/31 20:10   21 字符 ⌘1 │  ← 现有 Footer（无标签时布局 0 变化）
└──────────────────────────┘
```

- **展示规则**：
  - `0` 个标签：**不渲染标签行，不留空白占位**，卡片视觉与现在完全一致。
  - `1–3` 个标签：单行紧凑胶囊（圆点 `6pt` + 标签名 `10pt` `medium`，`maxWidth` 自动截断），底色用该标签色 `opacity(0.14)`（深色 `0.22`），文字用 `fgPrimary`（确保对比度 ≥ 4.5:1）。
  - `> 3` 个标签：显示前 `2` 枚 + 灰色 `+N` 胶囊（tooltip 列出全部标签名）。
- **克制的打标签入口（无需学右键）**：
  - **入口 A（Hover 可发现）**：鼠标悬停卡片时，在卡片 Header 右上角（时间戳位置平滑淡入替换，或紧贴左侧）出现一个轻量 `tag` 图标按钮（`20×20pt`，半透明白底）；点击弹出原生标签多选 Popover。
  - **入口 B（右键菜单，保留）**：右键卡片 → `标签` 子菜单 → 多选勾选（`✓ 色点 名称`） / 底部 `+ 新建标签…` / `移除全部标签`。
  - **入口 C（键盘流）**：托盘打开且有选中卡片时，按 **`⌘T`** 直接在选中卡片旁弹出标签多选 Popover（支持输入过滤、方向键、`Space`/`⏎` 勾选/取消、`Esc` 关闭）。
  - **入口 D（拖拽，保留）**：卡片拖放到顶部任意标签胶囊。

---

## 3. 五态契约

| 状态 | 表现 | 行动出口 |
| --- | --- | --- |
| 空态（无任何自定义标签） | Row 2 仅显示 `[+ 标签]` 胶囊 | 点击直接新建 |
| 某标签下 0 张卡片（空标签） | 卡片区居中轻量图标 + 「此标签暂无卡片」 | 悬停顶部标签可删/改名，或拖卡片进来 |
| 筛选/搜索无结果 | 居中轻量图标 + 「没有匹配项」 + `[清除筛选]` 胶囊按钮 | 一键回到「全部」 |
| 新建/重命名重名或空名 | 输入框红框 + 单行提示，主按钮 disabled | 修改后自动恢复 |
| 删除标签确认 | 原生 Alert：明确仅删标签、不删卡片历史 | 取消 / 红色删除 |

---

## 4. 5 万条性能与零定时器护栏

1. **禁止任何 `Timer` 刷新**（沿用 ISS-432 铁律，所有时间戳保持静态格式化）。
2. **`PinboardStore` 内存索引**：
   - 维护 `private var boardFingerprintSets: [String: Set<String>] = [:]`，仅在 `init` / `addBoard` / `deleteBoard` / `assign` / `toggle` / `remove` 时增量同步。
   - 新增 `func boardSummaries(for item: HistoryItem) -> [Pinboard]`（或反向索引 `fingerprintToBoardIDs: [String: [String]]`）：卡片渲染时 **O(1)** 查出该卡片的所有标签，绝不每帧遍历全部 `boards`。
   - 仅对**当前可视卡片**（`CardStripState` 的增量渲染窗口 100 条起）惰性计算并缓存 `SHA-256` 指纹；5 万条库启动时不预热全库指纹。
3. **标签筛选链路**：
   - 按 `pinboardID` 筛选时，直接拿 `boardFingerprintSets[id]`（`Set<String>`，O(1) 查询）。
   - 如果后续需要跨 5 万条全库按标签筛选（超越近期 1,000 条渲染窗口），在后台 Task 依据 `itemsWithoutRenderLimit` 匹配指纹集合，结果回填前 `stripState.isSearching = true`，绝不阻塞主线程。

---

## 5. 键盘流回归契约（给 `T-1160` 实现）

> 背景：`PR #14 / ISS-445` 为了不抢目标 App 焦点让自动粘贴可靠，将 `FloatingPanel` 改为打开时不 `makeKey()`（`TrayFocusPolicy.requestsKeyOnOpen = false`）。副作用是用户不点搜索框时，`←/→/↑/↓/⏎/Esc/⌘1-9/打字搜索` 直接落进目标 App。

### UX 契约（必须同时满足）
1. **托盘打开期间**（`panel.isPresented == true`）：
   - `← / →`（或 `↑ / ↓`）：在当前卡片流中移动选中项（不触发目标 App 光标移动）
   - `⏎`：粘贴当前选中卡片到打开前的目标 App（自动粘贴流程与 `PR #14` 一致）
   - `Esc`：若搜索框非空先清空搜索，否则关闭托盘（**不触发目标 App 的 Esc**）
   - `⌘1` – `⌘9`：快速粘贴对应槽位卡片
   - `⌘T`：为当前选中卡片弹出标签多选 Popover
   - **直接打字**：立即路由进搜索框（此时允许按需 `becomeKeyForSearchInput()` 进入文本输入态，支持中文/日文 IME 候选窗）
2. **托盘关闭后**（`panel.isPresented == false`）：
   - **零吞键**：所有键盘事件 100% 透传给目标 App
   - **不重新抢焦点**：关闭时立即卸载键盘拦截，保持 `PR #14` 的 cooperative activation 回交目标 App，确保浏览器输入框与原生 App 自动粘贴均不回归。
3. **推荐实现边界（供 `T-1160` 选用）**：
   - 使用**作用域严格的 `CGEvent.tapCreate(.cgSessionEventTap, .headInsertEventTap, .defaultTap, ...)`**（或 `NSEvent.addGlobalMonitor` 不可吞键，故吞键必须用 event tap），**只在 `panel.isPresented == true` 时 enable**，`onClose()` 第一行立即 disable 并清理；
   - 若用户尚未授予辅助功能权限（`AXIsProcessTrusted() == false`），优雅降级为保持非抢焦点提示 + 点击搜索框即获焦，**绝不卡死或吞键**。
   - **IME 安全**：当搜索框已成为 `firstResponder` 且 `hasMarkedText() == true` 时，`Esc/⏎/方向键` 全部放行给输入法候选窗。
   - **新建/重命名 Sheet 或标签 Popover 打开时**（`appState.isEditingItem == true`）：暂停托盘级按键拦截，保证对话框内正常打字与 `⏎/Esc`。

---

## 6. SwiftUI 文件改动映射表（供 `T-1160` 对照）

| 文件 | 改动内容 |
| --- | --- |
| `Maccy/Observables/PinboardStore.swift` | 增加 `boardFingerprintSets` 与反向索引 `fingerprintToBoards`（O(1) 查卡片标签）；`renameBoard` 支持同时改色 |
| `Maccy/Views/PinboardBarView.swift` | 移除重复「全部」胶囊；空态显示 `+ 标签` 轻量入口；点击已激活标签可反选；重名校验 + 编辑时保留原色 |
| `Maccy/Views/HistoryCardView.swift` | `footer` 增加条件渲染的多标签紧凑条（≤3 枚 / `+N`）；Header hover 增加 `tag` 图标按钮弹出多选 Popover；右键菜单补 `+ 新建标签…` |
| `Maccy/Views/KeyHandlingView.swift` | 新增 `⌘T` 触发当前选中卡片标签编辑 Popover；保持 IME 与 `isEditingItem` 保护 |
| `Maccy/FloatingPanel.swift` | 实现仅在 `isPresented` 生命周期内启用的键盘流拦截器（`←/→/⏎/Esc/⌘1-9/⌘T/直接打字`），关闭即销毁，不破坏 `TrayFocusPolicy` 自动粘贴 |
| `Maccy/Views/HeaderView.swift` | 配合 Row 2 标签条间距微调，确保 Row 1「全部」与 Row 2 自定义标签视觉主次分明 |
| 本地化 `*.lproj/Localizable.strings` | 补齐 `pinboard_add_label`、`pinboard_empty_title`、`pinboard_duplicate_name`、`pinboard_tag_action` 等文案（中/英/日） |

---

## 7. 验收要点（对齐 `T-1161`）

1. 标签新建（含重名拦截）、重命名（含保留原色/同时改色）、删标（不删卡片且若当前激活自动回退「全部」）。
2. 单卡打标（hover 按钮 / 右键菜单 / 拖拽 / `⌘T`）、去标、多标签展示（0/1/3/4+ 枚溢出 `+N`）、多标签筛选及点击反选。
3. 重启 App 后自定义标签与卡片绑定关系完整保留。
4. 5 万条库下打开、切换标签胶囊、搜索筛选无明显卡顿，代码无新增 `Timer`。
5. 键盘流逐项实证：托盘打开后不点搜索框即可用 `←/→/⏎/Esc/⌘1-9/直接打字` 且**不落入目标 App**；关闭后打字/快捷键 100% 正常不吞键；浏览器输入框 + 原生 App 自动粘贴均正常。
