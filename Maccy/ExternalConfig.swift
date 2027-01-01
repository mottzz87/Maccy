import AppKit
import Defaults
import Foundation
import KeyboardShortcuts
import os

/// External, script-editable configuration (ISS-476 / T-1237).
///
/// The file lives at `~/Library/Application Support/Maccy/config.jsonc`
/// (JSONC: `//` and `/* */` comments plus trailing commas are allowed).
/// On first launch a fully commented default config is written with the
/// current values. Editing the file hot-reloads into `Defaults` (which the
/// settings panes and the rest of the app already observe); changing a
/// setting in the UI rewrites the file with the same commented template, so
/// the two stay in sync without fighting. Unknown keys are ignored, invalid
/// values are skipped (the previous value is kept), and a file that fails to
/// parse is left untouched.
@MainActor
final class ExternalConfig {
  static let shared = ExternalConfig()

  // os.Logger (same convention as StartupLog/SearchPerfLog); swift-log's
  // `Logger(label:)` is not available in this target (T-1237 merged with a
  // compile error that broke master CI, fixed here in T-1239).
  private let logger = Logger(subsystem: "org.p0deje.Maccy", category: "ExternalConfig")

  /// `~/Library/Application Support/Maccy/config.jsonc`
  nonisolated static var fileURL: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    return base.appendingPathComponent("Maccy", isDirectory: true)
      .appendingPathComponent("config.jsonc")
  }

  private var fileSource: DispatchSourceFileSystemObject?
  private var directorySource: DispatchSourceFileSystemObject?
  private var reloadWork: DispatchWorkItem?
  private var writeBackWork: DispatchWorkItem?
  private var isApplying = false
  private var lastWrittenContent: String?
  private var observers: [Task<Void, Never>] = []

  private init() {}

  // MARK: - Lifecycle

  func start() {
    let url = Self.fileURL
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    if FileManager.default.fileExists(atPath: url.path) {
      reload()
    } else {
      writeTemplate()
    }
    watch()
    observeDefaults()
  }

  /// Re-read the file and apply every recognised key to `Defaults`.
  func reload() {
    guard let text = try? String(contentsOf: Self.fileURL, encoding: .utf8),
          let values = Self.parse(text) else {
      logger.error("config.jsonc unreadable or invalid JSONC; keeping current settings")
      return
    }
    apply(values)
  }

  /// Copy an imported config over ours and reload it.
  func importConfig(from source: URL) {
    guard let text = try? String(contentsOf: source, encoding: .utf8),
          Self.parse(text) != nil else { return }
    try? FileManager.default.createDirectory(
      at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try? text.write(to: Self.fileURL, atomically: true, encoding: .utf8)
    lastWrittenContent = text
    reload()
  }

  /// Write the current values (commented template) to `destination`.
  func exportConfig(to destination: URL) {
    try? Self.renderTemplate().write(to: destination, atomically: true, encoding: .utf8)
  }

  // MARK: - Watching

  private func watch() {
    fileSource?.cancel()
    directorySource?.cancel()
    // Watch the file for in-place edits and the directory for atomic
    // replace (most editors / scripts write-temp-then-rename).
    fileSource = makeSource(path: Self.fileURL.path)
    directorySource = makeSource(path: Self.fileURL.deletingLastPathComponent().path)
  }

  private func makeSource(path: String) -> DispatchSourceFileSystemObject? {
    let fd = open(path, O_EVTONLY)
    guard fd >= 0 else { return nil }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main
    )
    source.setEventHandler { [weak self] in
      guard let self else { return }
      // Our own write-back also fires here; ignore identical content.
      if let text = try? String(contentsOf: Self.fileURL, encoding: .utf8),
         text == self.lastWrittenContent {
        return
      }
      self.reloadWork?.cancel()
      let work = DispatchWorkItem { [weak self] in
        self?.reload()
        self?.watch()
      }
      self.reloadWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
    source.setCancelHandler { close(fd) }
    source.resume()
    return source
  }

  // MARK: - Defaults -> file (settings UI changes)

  private func observeDefaults() {
    func observe<T: Equatable & Sendable>(_ key: Defaults.Key<T>) {
      observers.append(Task { [weak self] in
        for await _ in Defaults.updates(key, initial: false) {
          self?.scheduleWriteBack()
        }
      })
    }
    observe(.size); observe(.maxDisplayedItems); observe(.searchResultLimit)
    observe(.historyRetention); observe(.sortBy); observe(.clipboardCheckInterval)
    observe(.pasteByDefault); observe(.removeFormattingByDefault)
    observe(.quickPasteModifier); observe(.plainTextModifier)
    observe(.searchMode); observe(.highlightMatch); observe(.pinTo)
    observe(.popupPosition); observe(.popupScreen); observe(.previewDelay)
    observe(.openPreviewAutomatically); observe(.previewWidth); observe(.imageMaxHeight)
    observe(.showSearch); observe(.searchVisibility); observe(.showTitle)
    observe(.showFooter); observe(.showInStatusBar); observe(.showRecentCopyInMenuBar)
    observe(.menuIcon); observe(.showSpecialSymbols); observe(.showApplicationIcons)
    observe(.showHexColorSwatch); observe(.clearOnQuit); observe(.clearSystemClipboard)
    observe(.suppressClearAlert); observe(.ignoreAllAppsExceptListed)
    observe(.ignoredApps); observe(.ignoreRegexp)
    observe(.smartCategorySettings); observe(.pinboards)
  }

  private func scheduleWriteBack() {
    guard !isApplying else { return }
    writeBackWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.writeTemplate() }
    writeBackWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
  }

  private func writeTemplate() {
    let content = Self.renderTemplate()
    guard content != lastWrittenContent else { return }
    lastWrittenContent = content
    try? content.write(to: Self.fileURL, atomically: true, encoding: .utf8)
  }

  // MARK: - File -> Defaults

  private func apply(_ values: [String: Any]) {
    isApplying = true
    defer { isApplying = false }

    func bool(_ name: String, _ set: (Bool) -> Void) {
      if let value = values[name] as? Bool { set(value) }
    }
    func int(_ name: String, range: ClosedRange<Int>, _ set: (Int) -> Void) {
      if let value = (values[name] as? NSNumber)?.intValue {
        set(min(max(value, range.lowerBound), range.upperBound))
      }
    }
    func double(_ name: String, range: ClosedRange<Double>, _ set: (Double) -> Void) {
      if let value = (values[name] as? NSNumber)?.doubleValue {
        set(min(max(value, range.lowerBound), range.upperBound))
      }
    }
    func raw<T: RawRepresentable>(_ name: String, _ set: (T) -> Void) where T.RawValue == String {
      if let value = values[name] as? String, let parsed = T(rawValue: value) { set(parsed) }
    }
    func strings(_ name: String, _ set: ([String]) -> Void) {
      if let value = values[name] as? [String] { set(value) }
    }

    int("historySize", range: 1...1_000_000) { Defaults[.size] = $0 }
    int("maxDisplayedItems", range: 20...100_000) { Defaults[.maxDisplayedItems] = $0 }
    int("searchResultLimit", range: 50...5_000) { Defaults[.searchResultLimit] = $0 }
    raw("historyRetention") { Defaults[.historyRetention] = $0 }
    raw("sortBy") { Defaults[.sortBy] = $0 }
    double("clipboardCheckInterval", range: 0.1...10) { Defaults[.clipboardCheckInterval] = $0 }
    bool("pasteByDefault") { Defaults[.pasteByDefault] = $0 }
    bool("removeFormattingByDefault") { Defaults[.removeFormattingByDefault] = $0 }
    raw("quickPasteModifier") { Defaults[.quickPasteModifier] = $0 }
    raw("plainTextModifier") { Defaults[.plainTextModifier] = $0 }
    raw("searchMode") { Defaults[.searchMode] = $0 }
    raw("highlightMatch") { Defaults[.highlightMatch] = $0 }
    raw("pinTo") { Defaults[.pinTo] = $0 }
    raw("popupPosition") { Defaults[.popupPosition] = $0 }
    int("popupScreen", range: 0...32) { Defaults[.popupScreen] = $0 }
    int("previewDelay", range: 0...10_000) { Defaults[.previewDelay] = $0 }
    bool("openPreviewAutomatically") { Defaults[.openPreviewAutomatically] = $0 }
    double("previewWidth", range: 100...2_000) { Defaults[.previewWidth] = CGFloat($0) }
    int("imageMaxHeight", range: 10...1_000) { Defaults[.imageMaxHeight] = $0 }
    if let size = values["windowSize"] as? [String: Any],
       let width = (size["width"] as? NSNumber)?.doubleValue,
       let height = (size["height"] as? NSNumber)?.doubleValue {
      Defaults[.windowSize] = NSSize(
        width: min(max(width, 200), 4_000), height: min(max(height, 200), 4_000)
      )
    }
    bool("showSearch") { Defaults[.showSearch] = $0 }
    raw("searchVisibility") { Defaults[.searchVisibility] = $0 }
    bool("showTitle") { Defaults[.showTitle] = $0 }
    bool("showFooter") { Defaults[.showFooter] = $0 }
    bool("showInStatusBar") { Defaults[.showInStatusBar] = $0 }
    bool("showRecentCopyInMenuBar") { Defaults[.showRecentCopyInMenuBar] = $0 }
    raw("menuIcon") { Defaults[.menuIcon] = $0 }
    bool("showSpecialSymbols") { Defaults[.showSpecialSymbols] = $0 }
    bool("showApplicationIcons") { Defaults[.showApplicationIcons] = $0 }
    bool("showHexColorSwatch") { Defaults[.showHexColorSwatch] = $0 }
    bool("clearOnQuit") { Defaults[.clearOnQuit] = $0 }
    bool("clearSystemClipboard") { Defaults[.clearSystemClipboard] = $0 }
    bool("suppressClearAlert") { Defaults[.suppressClearAlert] = $0 }
    bool("ignoreAllAppsExceptListed") { Defaults[.ignoreAllAppsExceptListed] = $0 }
    strings("ignoredApps") { Defaults[.ignoredApps] = $0 }
    strings("ignoreRegexp") { Defaults[.ignoreRegexp] = $0 }
    strings("ignoredPasteboardTypes") { Defaults[.ignoredPasteboardTypes] = Set($0) }
    strings("enabledPasteboardTypes") {
      Defaults[.enabledPasteboardTypes] = Set($0.map { NSPasteboard.PasteboardType($0) })
    }

    if let categories = values["smartCategories"],
       let data = try? JSONSerialization.data(withJSONObject: categories),
       let decoded = try? JSONDecoder().decode(SmartCategorySettings.self, from: data) {
      var settings = decoded.normalized()
      if (categories as? [String: Any])?["categoryOrder"] == nil {
        // Older/partial files without categoryOrder keep the in-app drag
        // order instead of resetting the pills to the default order.
        settings = SmartCategorySettings(
          enabledCategories: settings.enabledCategories,
          customNames: settings.customNames,
          secretMinLength: settings.secretMinLength,
          secretMinEntropy: settings.secretMinEntropy,
          rules: settings.rules,
          categoryOrder: Defaults[.smartCategorySettings].categoryOrder
        ).normalized()
      }
      Defaults[.smartCategorySettings] = settings
      SmartCategoryStore.shared.reloadFromDefaults()
    }

    // Tag definitions ({name, color}) in display order; membership is never
    // touched and boards missing from the file are kept after the listed ones,
    // so editing can't lose tags. The array order becomes the pill order in
    // the header and in Settings (ISS-477 / T-1239).
    if let boards = values["pinboards"] as? [[String: Any]] {
      let current = Defaults[.pinboards]
      var ordered: [Pinboard] = []
      for entry in boards {
        guard let name = entry["name"] as? String, !name.isEmpty else { continue }
        let color = (entry["color"] as? String).flatMap(PinboardColor.init(rawValue:)) ?? .blue
        if let existing = current.boards.first(where: { $0.name == name }) {
          guard !ordered.contains(where: { $0.id == existing.id }) else { continue }
          var updated = existing
          updated.color = color
          ordered.append(updated)
        } else {
          guard !ordered.contains(where: { $0.name == name }) else { continue }
          ordered.append(Pinboard(name: name, color: color))
        }
      }
      for board in current.boards where !ordered.contains(where: { $0.id == board.id }) {
        ordered.append(board)
      }
      var data = current
      data.boards = ordered
      Defaults[.pinboards] = data
      PinboardStore.shared.reloadFromDefaults()
    }

    if let shortcuts = values["shortcuts"] as? [String: String] {
      let names: [String: KeyboardShortcuts.Name] = [
        "popup": .popup, "pin": .pin, "delete": .delete,
        "togglePreview": .togglePreview,
        "nextCategory": .nextCategory, "previousCategory": .previousCategory
      ]
      for (name, text) in shortcuts {
        guard let shortcutName = names[name] else { continue }
        if text.isEmpty {
          shortcutName.shortcut = nil
        } else if let shortcut = Self.parseShortcut(text) {
          shortcutName.shortcut = shortcut
        }
      }
    }
  }

  // MARK: - JSONC parsing (pure, unit-tested)

  nonisolated static func parse(_ text: String) -> [String: Any]? {
    let stripped = stripTrailingCommas(stripComments(text))
    guard let data = stripped.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let values = object as? [String: Any] else { return nil }
    return values
  }

  /// Remove `//` and `/* */` comments outside string literals.
  nonisolated static func stripComments(_ text: String) -> String {
    var result = ""
    var index = text.startIndex
    var inString = false
    var escaped = false
    while index < text.endIndex {
      let char = text[index]
      let next = text.index(after: index)
      if inString {
        result.append(char)
        if escaped { escaped = false }
        else if char == "\\" { escaped = true }
        else if char == "\"" { inString = false }
        index = next
        continue
      }
      if char == "\"" {
        inString = true
        result.append(char)
        index = next
      } else if char == "/", next < text.endIndex, text[next] == "/" {
        while index < text.endIndex, text[index] != "\n" { index = text.index(after: index) }
      } else if char == "/", next < text.endIndex, text[next] == "*" {
        index = text.index(after: next)
        while index < text.endIndex {
          let after = text.index(after: index)
          if text[index] == "*", after < text.endIndex, text[after] == "/" {
            index = text.index(after: after)
            break
          }
          index = after
        }
        result.append(" ")
      } else {
        result.append(char)
        index = next
      }
    }
    return result
  }

  nonisolated static func stripTrailingCommas(_ text: String) -> String {
    var result = ""
    var inString = false
    var escaped = false
    let chars = Array(text)
    for (offset, char) in chars.enumerated() {
      if inString {
        result.append(char)
        if escaped { escaped = false }
        else if char == "\\" { escaped = true }
        else if char == "\"" { inString = false }
        continue
      }
      if char == "\"" { inString = true; result.append(char); continue }
      if char == "," {
        var lookahead = offset + 1
        while lookahead < chars.count, chars[lookahead].isWhitespace { lookahead += 1 }
        if lookahead < chars.count, chars[lookahead] == "}" || chars[lookahead] == "]" {
          continue
        }
      }
      result.append(char)
    }
    return result
  }

  // MARK: - Shortcuts ("cmd+shift+c", "⌘⇧C", "option+delete", "" = none)

  nonisolated static let keyNames: [String: KeyboardShortcuts.Key] = {
    var map: [String: KeyboardShortcuts.Key] = [
      "space": .space, "delete": .delete, "backspace": .delete,
      "forwarddelete": .deleteForward, "tab": .tab, "return": .return,
      "enter": .return, "escape": .escape, "esc": .escape,
      "left": .leftArrow, "right": .rightArrow, "up": .upArrow, "down": .downArrow,
      "home": .home, "end": .end, "pageup": .pageUp, "pagedown": .pageDown,
      "comma": .comma, "period": .period, "slash": .slash, "backslash": .backslash,
      "semicolon": .semicolon, "quote": .quote, "minus": .minus, "equal": .equal,
      "leftbracket": .leftBracket, "rightbracket": .rightBracket, "backtick": .backtick
    ]
    let letters: [KeyboardShortcuts.Key] = [
      .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m,
      .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z
    ]
    for (offset, key) in letters.enumerated() {
      map[String(UnicodeScalar(UInt8(97 + offset)))] = key
    }
    let digits: [KeyboardShortcuts.Key] = [
      .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine
    ]
    for (offset, key) in digits.enumerated() { map[String(offset)] = key }
    let functions: [KeyboardShortcuts.Key] = [
      .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12
    ]
    for (offset, key) in functions.enumerated() { map["f\(offset + 1)"] = key }
    return map
  }()

  nonisolated static func parseShortcut(_ text: String) -> KeyboardShortcuts.Shortcut? {
    var modifiers: NSEvent.ModifierFlags = []
    var key: KeyboardShortcuts.Key?
    let normalized = text.lowercased()
      .replacingOccurrences(of: "⌘", with: "cmd+")
      .replacingOccurrences(of: "⇧", with: "shift+")
      .replacingOccurrences(of: "⌥", with: "option+")
      .replacingOccurrences(of: "⌃", with: "control+")
    for part in normalized.split(separator: "+") {
      switch part.trimmingCharacters(in: .whitespaces) {
      case "cmd", "command", "meta": modifiers.insert(.command)
      case "shift": modifiers.insert(.shift)
      case "option", "alt", "opt": modifiers.insert(.option)
      case "control", "ctrl": modifiers.insert(.control)
      case let name: key = keyNames[name]
      }
    }
    guard let key else { return nil }
    return KeyboardShortcuts.Shortcut(key, modifiers: modifiers)
  }

  nonisolated static func describeShortcut(_ shortcut: KeyboardShortcuts.Shortcut?) -> String {
    guard let shortcut else { return "" }
    var parts: [String] = []
    if shortcut.modifiers.contains(.control) { parts.append("control") }
    if shortcut.modifiers.contains(.option) { parts.append("option") }
    if shortcut.modifiers.contains(.shift) { parts.append("shift") }
    if shortcut.modifiers.contains(.command) { parts.append("cmd") }
    if let name = keyNames.first(where: { $0.value == shortcut.key })?.key {
      parts.append(name)
    }
    return parts.joined(separator: "+")
  }

  // MARK: - Commented template (all basic parameters)

  /// Every key the config file understands, in template order.
  nonisolated static let fieldNames = [
    "historySize", "maxDisplayedItems", "searchResultLimit", "historyRetention",
    "sortBy", "clipboardCheckInterval", "pasteByDefault", "removeFormattingByDefault",
    "quickPasteModifier", "plainTextModifier", "searchMode", "highlightMatch",
    "pinTo", "popupPosition", "popupScreen", "previewDelay", "openPreviewAutomatically",
    "previewWidth", "imageMaxHeight", "windowSize", "showSearch", "searchVisibility",
    "showTitle", "showFooter", "showInStatusBar", "showRecentCopyInMenuBar", "menuIcon",
    "showSpecialSymbols", "showApplicationIcons", "showHexColorSwatch", "clearOnQuit",
    "clearSystemClipboard", "suppressClearAlert", "ignoreAllAppsExceptListed",
    "ignoredApps", "ignoreRegexp", "ignoredPasteboardTypes", "enabledPasteboardTypes",
    "smartCategories", "pinboards", "shortcuts"
  ]

  @MainActor
  static func renderTemplate() -> String {
    func json(_ value: Any) -> String {
      guard JSONSerialization.isValidJSONObject([value]),
            let data = try? JSONSerialization.data(withJSONObject: [value]),
            let text = String(data: data, encoding: .utf8) else { return "null" }
      return String(text.dropFirst().dropLast())
    }
    func pretty(_ value: Any) -> String {
      guard let data = try? JSONSerialization.data(
        withJSONObject: value, options: [.prettyPrinted, .sortedKeys]
      ), let text = String(data: data, encoding: .utf8) else { return "{}" }
      return text.replacingOccurrences(of: "\n", with: "\n  ")
    }
    let categories = (try? JSONSerialization.jsonObject(
      with: JSONEncoder().encode(Defaults[.smartCategorySettings])
    )) ?? [:]
    let boards = Defaults[.pinboards].boards.map { ["name": $0.name, "color": $0.color.rawValue] }

    return """
    {
      // Maccy 基础配置 (JSONC: 支持 // 与 /* */ 注释、尾随逗号)
      // 路径: ~/Library/Application Support/Maccy/config.jsonc
      // 改完保存即热重载生效, 无需重启; 在设置页改动也会同步回写到这里。
      // 只写想改的项也可以, 缺省项保持当前值; 写错的值会被忽略, 不会清空设置。

      // 历史容量: 最多保留多少条 (置顶不计)
      "historySize": \(Defaults[.size]),
      // 托盘里浏览时最多展示多少条最近记录 (20-100000, 搜索仍覆盖全库)
      "maxDisplayedItems": \(Defaults[.maxDisplayedItems]),
      // 搜索上限: 一次搜索最多物化多少条结果 (50-5000)
      "searchResultLimit": \(Defaults[.searchResultLimit]),
      // 历史保留时长: day | week | month | year | unlimited
      "historyRetention": \(json(Defaults[.historyRetention].rawValue)),
      // 排序: lastCopiedAt | firstCopiedAt | numberOfCopies
      "sortBy": \(json(Defaults[.sortBy].rawValue)),
      // 剪贴板轮询间隔秒数 (0.1-10)
      "clipboardCheckInterval": \(Defaults[.clipboardCheckInterval]),

      // 单击/回车默认直接粘贴 (false = 只复制)
      "pasteByDefault": \(Defaults[.pasteByDefault]),
      // 默认去除格式粘贴
      "removeFormattingByDefault": \(Defaults[.removeFormattingByDefault]),
      // 快速粘贴修饰键: command | option | control | shift
      "quickPasteModifier": \(json(Defaults[.quickPasteModifier].rawValue)),
      // 纯文本粘贴修饰键: command | option | control | shift
      "plainTextModifier": \(json(Defaults[.plainTextModifier].rawValue)),

      // 搜索模式: exact | fuzzy | regexp | mixed
      "searchMode": \(json(Defaults[.searchMode].rawValue)),
      // 搜索高亮: bold | color | italic | underline
      "highlightMatch": \(json(Defaults[.highlightMatch].rawValue)),
      // 置顶位置: top | bottom
      "pinTo": \(json(Defaults[.pinTo].rawValue)),
      // 托盘弹出位置: cursor | statusItem | window | center | lastPosition
      "popupPosition": \(json(Defaults[.popupPosition].rawValue)),
      // 托盘所在屏幕序号 (0 = 主屏)
      "popupScreen": \(Defaults[.popupScreen]),
      // 预览自动打开延迟毫秒
      "previewDelay": \(Defaults[.previewDelay]),
      // 自动打开预览
      "openPreviewAutomatically": \(Defaults[.openPreviewAutomatically]),
      // 预览宽度
      "previewWidth": \(Int(Defaults[.previewWidth])),
      // 图片卡片最大高度
      "imageMaxHeight": \(Defaults[.imageMaxHeight]),
      // 托盘窗口尺寸
      "windowSize": { "width": \(Int(Defaults[.windowSize].width)), "height": \(Int(Defaults[.windowSize].height)) },

      // 显示搜索框
      "showSearch": \(Defaults[.showSearch]),
      // 搜索框可见性: always | duringSearch
      "searchVisibility": \(json(Defaults[.searchVisibility].rawValue)),
      // 显示标题
      "showTitle": \(Defaults[.showTitle]),
      // 显示底栏
      "showFooter": \(Defaults[.showFooter]),
      // 在菜单栏显示图标
      "showInStatusBar": \(Defaults[.showInStatusBar]),
      // 菜单栏图标旁显示最近复制内容
      "showRecentCopyInMenuBar": \(Defaults[.showRecentCopyInMenuBar]),
      // 菜单栏图标: maccy | clipboard | scissors | paperclip
      "menuIcon": \(json(Defaults[.menuIcon].rawValue)),
      // 显示特殊符号 (换行/制表等)
      "showSpecialSymbols": \(Defaults[.showSpecialSymbols]),
      // 显示来源 App 图标
      "showApplicationIcons": \(Defaults[.showApplicationIcons]),
      // 显示颜色色块
      "showHexColorSwatch": \(Defaults[.showHexColorSwatch]),

      // 退出时清空历史
      "clearOnQuit": \(Defaults[.clearOnQuit]),
      // 清空时同时清系统剪贴板
      "clearSystemClipboard": \(Defaults[.clearSystemClipboard]),
      // 清空前不再弹确认
      "suppressClearAlert": \(Defaults[.suppressClearAlert]),

      // 只记录下面列出的 App (false = 记录除忽略列表外的全部)
      "ignoreAllAppsExceptListed": \(Defaults[.ignoreAllAppsExceptListed]),
      // 忽略的 App bundle id 列表
      "ignoredApps": \(json(Defaults[.ignoredApps])),
      // 忽略匹配这些正则的内容
      "ignoreRegexp": \(json(Defaults[.ignoreRegexp])),
      // 忽略的剪贴板类型
      "ignoredPasteboardTypes": \(json(Array(Defaults[.ignoredPasteboardTypes]).sorted())),
      // 启用的剪贴板类型 (空数组 = 暂停记录)
      "enabledPasteboardTypes": \(json(Defaults[.enabledPasteboardTypes].map(\.rawValue).sorted())),

      // 智能分类: enabledCategories 启用的默认分类, categoryOrder 默认分类显示顺序,
      // customNames 默认分类改名, secretMinLength/secretMinEntropy 密钥识别阈值, rules 自定义分类规则
      "smartCategories": \(pretty(categories)),
      // 标签定义 (只增改不删, 成员关系不受影响; 数组顺序即主界面顶栏与设置页的标签显示顺序): color 可选
      // red | orange | yellow | green | blue | purple | pink | gray
      "pinboards": \(pretty(boards)),

      // 快捷键: 写法如 "cmd+shift+c" / "option+delete" / "control+space", 空字符串 = 无
      "shortcuts": {
        "popup": \(json(describeShortcut(KeyboardShortcuts.Name.popup.shortcut))),
        "pin": \(json(describeShortcut(KeyboardShortcuts.Name.pin.shortcut))),
        "delete": \(json(describeShortcut(KeyboardShortcuts.Name.delete.shortcut))),
        "togglePreview": \(json(describeShortcut(KeyboardShortcuts.Name.togglePreview.shortcut))),
        "nextCategory": \(json(describeShortcut(KeyboardShortcuts.Name.nextCategory.shortcut))),
        "previousCategory": \(json(describeShortcut(KeyboardShortcuts.Name.previousCategory.shortcut)))
      }
    }
    """
  }
}
