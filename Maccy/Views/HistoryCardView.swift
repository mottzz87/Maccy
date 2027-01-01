import AppKit
import Defaults
import SwiftHEXColors
import SwiftUI

// MARK: - Design tokens (docs/design-maccy-paste-ui.md §3)

enum DockPalette {
  static func color(_ hex: UInt32, opacity: Double = 1) -> Color {
    Color(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255.0,
      green: Double((hex >> 8) & 0xFF) / 255.0,
      blue: Double(hex & 0xFF) / 255.0,
      opacity: opacity
    )
  }

  static func cardSurface(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0x252A33) : color(0xFFFFFF)
  }

  static func cardBorder(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xFFFFFF, opacity: 0.08) : color(0x192337, opacity: 0.08)
  }

  static func fgPrimary(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xEEF1F6) : color(0x1B2029)
  }

  static func fgSecondary(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xAEB7C4) : color(0x535D6C)
  }

  static func fgMuted(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0x8F99A8) : color(0x747E8C)
  }

  static func accent(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0x5596F7) : color(0x2B7CF6)
  }

  static func selectionRing(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0x5B9BFF) : color(0x2B7CF6)
  }

  static func pillBackground(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xFFFFFF, opacity: 0.08) : color(0x192337, opacity: 0.06)
  }

  static func pillActiveBackground(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xFFFFFF, opacity: 0.16) : color(0xFFFFFF)
  }

  static func linkColor(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0x54D1C8) : color(0x127D77)
  }

  static func danger(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xF06C64) : color(0xC93B34)
  }

  static func dangerSoft(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? color(0xF06C64, opacity: 0.16) : color(0xC93B34, opacity: 0.12)
  }

  static func headerColor(for kind: CardKind, scheme: ColorScheme) -> Color {
    switch kind {
    case .text:
      return color(0x2B7CF6)
    case .link:
      return color(0x169C94)
    case .code, .file:
      return color(0x3B5B92)
    case .secret:
      return scheme == .dark ? color(0xC76B08) : color(0xD97706)
    case .image:
      return scheme == .dark ? color(0x654DC4) : color(0x6E56CF)
    case .video:
      return scheme == .dark ? color(0xBE185D) : color(0xDB2777)
    }
  }

  static func pinFlag() -> Color {
    color(0xFFE09E)
  }

  static func categoryDot(_ category: CardCategory) -> Color {
    switch category {
    case .all:
      return color(0x2B7CF6)
    case .pinned:
      return color(0xE0911E)
    case .links:
      return color(0x169C94)
    case .secrets:
      return color(0xD97706)
    case .images:
      return color(0x6E56CF)
    case .video:
      return color(0xDB2777)
    case .bankCard:
      return color(0x16A34A)
    }
  }
}

// MARK: - Pure UI card classification

enum CardKind: String, Sendable {
  case text
  case link
  case code
  case secret
  case image
  case video
  case file

  var titleKey: String {
    switch self {
    case .text:
      return "card_kind_text"
    case .link:
      return "card_kind_link"
    case .code:
      return "card_kind_code"
    case .secret:
      return "card_kind_secret"
    case .image:
      return "card_kind_image"
    case .video:
      return "card_kind_video"
    case .file:
      return "card_kind_file"
    }
  }
}

/// Classifies a clipboard entry into a card kind from existing decorator data only.
/// No persisted fields are added and no regexes are compiled per item.
enum CardClassifier {
  private static let secretPrefixes = [
    "ghp_", "gho_", "ghu_", "ghs_", "github_pat_", "glpat-",
    "sk-", "sk_live_", "sk_test_", "pk_live_", "pk_test_",
    "eyJ", "ssh-rsa", "ssh-ed25519", "ecdsa-sha2-", "AKIA",
    "xoxb-", "xoxp-", "AIza"
  ]

  private static let commandPrefixes = [
    "$ ", "#!/", "sudo ", "ssh ", "scp ", "curl ", "wget ",
    "docker ", "kubectl ", "git ", "npm ", "pnpm ", "yarn ",
    "brew ", "systemctl ", "python ", "python3 ", "node "
  ]

  private static let codeMarkers = [
    "{", "}", "=>", "==", "!=", "func ", "def ", "class ", "struct ",
    "import ", "const ", "let ", "var ", "return ", "();", "</"
  ]

  static func classify(_ item: HistoryItemDecorator) -> CardKind {
    if item.hasImage {
      return .image
    }
    if item.hasFileURLs {
      return VideoFileDetector.isVideo(item.item) ? .video : .file
    }
    let preview = item.previewText.string
    let kind = preview.isEmpty
      ? classify(text: item.title[...])
      : classify(text: preview[...])
    if let assigned = SmartCategoryStore.shared.ruleAssignedCategory(for: item.item) {
      switch assigned {
      case .secrets:
        return .secret
      case .links:
        return .link
      case .video where item.hasFileURLs:
        return .video
      default:
        break
      }
    }
    return kind
  }

  static func classify(text raw: Substring) -> CardKind {
    let trimmed = raw.drop(while: { $0.isWhitespace })
    guard !trimmed.isEmpty else {
      return .text
    }
    let prefix = trimmed.prefix(512)
    let firstLine = prefix.prefix(while: { !$0.isNewline }).drop(while: { $0 == " " || $0 == "\t" })

    if firstLine.hasPrefix("http://") || firstLine.hasPrefix("https://") {
      return .link
    }

    for token in secretPrefixes where firstLine.hasPrefix(token) || prefix.hasPrefix(token) {
      return .secret
    }

    if SecretDetector.isSecret(String(firstLine)) {
      return .secret
    }

    for command in commandPrefixes where firstLine.hasPrefix(command) {
      return .code
    }

    if prefix.contains(where: \.isNewline) {
      for marker in codeMarkers where prefix.contains(marker) {
        return .code
      }
    }

    return .text
  }
}

// MARK: - Category filter state (pure UI, never persisted)

nonisolated enum CardCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
  case all
  case images
  case video
  case bankCard
  case secrets
  case links
  case pinned

  var id: String { rawValue }

  var titleKey: String {
    switch self {
    case .all:
      return "card_category_all"
    case .images:
      return "card_category_images"
    case .video:
      return "card_category_video"
    case .bankCard:
      return "card_category_bank_card"
    case .secrets:
      return "card_category_secrets"
    case .links:
      return "card_category_links"
    case .pinned:
      return "card_category_pinned"
    }
  }

  var localizedTitle: String {
    NSLocalizedString(titleKey, comment: "")
  }

  /// Unified built-in matcher (ISS-454 successor): every built-in category
  /// answers membership for a stored item from its content. Custom rules that
  /// target a category are layered on top by `SmartCategorySettings`.
  @MainActor
  func matches(_ item: HistoryItem) -> Bool {
    matches(item, settings: .default)
  }

  @MainActor
  func matches(_ item: HistoryItem, settings: SmartCategorySettings) -> Bool {
    switch self {
    case .all:
      return true
    case .pinned:
      return item.pin != nil
    case .images:
      return item.imageData != nil
    case .video:
      return VideoFileDetector.isVideo(item)
    case .bankCard:
      return BankCardDetector.isValid(Self.plainText(of: item))
    case .secrets:
      return SecretDetector.isSecret(
        Self.plainText(of: item),
        minLength: settings.secretMinLength,
        minEntropy: settings.secretMinEntropy
      )
    case .links:
      return Self.looksLikeLink(Self.plainText(of: item))
    }
  }

  @MainActor
  static func plainText(of item: HistoryItem) -> String {
    if let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return text
    }
    return item.title
  }

  nonisolated static func looksLikeLink(_ text: String) -> Bool {
    let trimmed = text.drop(while: { $0.isWhitespace })
    let firstLine = trimmed.prefix(while: { !$0.isNewline }).drop(while: { $0 == " " || $0 == "\t" })
    return firstLine.hasPrefix("http://") || firstLine.hasPrefix("https://")
  }
}

struct CardListSignature: Hashable {
  var category: CardCategory
  var pinboardID: String?
  var pinboardItems: [String]
  var pinboardAnchors: [String: String]
  var query: String
  /// Changes when the full-history index finishes building, so a tag filter
  /// recomputes from the 50k index instead of the window fallback (ISS-453 /
  /// T-1162).
  var indexGeneration: Int
  /// Changes when smart category toggles or custom rules are edited in
  /// Settings, so a category filter / rule-based category re-resolves.
  var categoryGeneration: Int
  var categoryRulesSignature: String
  var pinnedCount: Int
  var unpinnedCount: Int
  var pinnedFirst: UUID?
  var pinnedLast: UUID?
  var unpinnedFirst: UUID?
  var unpinnedLast: UUID?

  init(
    category: CardCategory,
    pinboardID: String?,
    pinboardItems: [String],
    pinboardAnchors: [String: String],
    query: String,
    indexGeneration: Int,
    categoryGeneration: Int = 0,
    categoryRulesSignature: String = "",
    pinned: [HistoryItemDecorator],
    unpinned: [HistoryItemDecorator]
  ) {
    self.category = category
    self.pinboardID = pinboardID
    self.pinboardItems = pinboardItems
    self.pinboardAnchors = pinboardAnchors
    self.query = query
    self.indexGeneration = indexGeneration
    self.categoryGeneration = categoryGeneration
    self.categoryRulesSignature = categoryRulesSignature
    self.pinnedCount = pinned.count
    self.unpinnedCount = unpinned.count
    self.pinnedFirst = pinned.first?.id
    self.pinnedLast = pinned.last?.id
    self.unpinnedFirst = unpinned.first?.id
    self.unpinnedLast = unpinned.last?.id
  }
}

/// Memoizes the category-filtered card list so the filter only runs when the
/// category, query, or rendered history snapshot changes — never inside `body`
/// for every re-render of a 40,000-item search result.
final class CardFilterCache {
  private var lastSignature: CardListSignature?
  private var cached: [HistoryItemDecorator] = []

  func resolve(
    _ signature: CardListSignature,
    build: () -> [HistoryItemDecorator]
  ) -> [HistoryItemDecorator] {
    if lastSignature == signature {
      return cached
    }
    let result = build()
    lastSignature = signature
    cached = result
    return result
  }
}

enum CardListBuilder {
  static func build(
    pinned: [HistoryItemDecorator],
    unpinned: [HistoryItemDecorator],
    category: CardCategory
  ) -> [HistoryItemDecorator] {
    switch category {
    case .all:
      return pinned + unpinned
    case .pinned:
      return pinned
    case .links, .secrets, .images, .video, .bankCard:
      let store = SmartCategoryStore.shared
      return filter(pinned: pinned, unpinned: unpinned) {
        store.matches(category: category, item: $0.item)
      }
    }
  }

  private static func filter(
    pinned: [HistoryItemDecorator],
    unpinned: [HistoryItemDecorator],
    where predicate: (HistoryItemDecorator) -> Bool
  ) -> [HistoryItemDecorator] {
    pinned.filter(predicate) + unpinned.filter(predicate)
  }
}

/// Shared, view-only state for the dock: category filter, search-in-flight flag,
/// storage error banner and the snapshot used for horizontal keyboard navigation.
@Observable
final class CardStripState {
  static let shared = CardStripState()

  /// First screenful rendered when the list or a search result is shown.
  static let initialRenderCount = 100
  /// Cards appended each time the user scrolls close to the rendered end.
  static let renderBatchSize = 20
  /// How many cards before the rendered end trigger the next batch.
  static let preloadThreshold = 6

  var category: CardCategory = .all
  /// Active pinboard tag filter (`nil` = no tag filter).
  var pinboardID: String?
  /// Card whose tag editor popover should open (⌘T / hover tag button).
  var tagEditorItemID: UUID?
  var isSearching = false
  var storageError: String?

  private(set) var visibleItems: [HistoryItemDecorator] = []
  /// Total number of candidates (search matches or display-limited history).
  private(set) var visibleCount = 0
  /// Number of cards currently materialized in the strip: starts at 100 and
  /// grows by 20 while scrolling (ISS-438 / T-1141).
  private(set) var renderedCount = 0

  private var windowKey = ""

  /// Updates the candidate list. The incremental render window resets to the
  /// first 100 cards whenever the window key changes (query, category,
  /// display limit or a reload of the history).
  func updateVisible(items: [HistoryItemDecorator], windowKey: String) {
    visibleItems = items
    visibleCount = items.count
    let initial = min(Self.initialRenderCount, items.count)
    if windowKey != self.windowKey {
      self.windowKey = windowKey
      renderedCount = initial
    } else {
      renderedCount = min(max(renderedCount, initial), items.count)
    }
  }

  /// Resets the incremental render window back to the first 100 cards
  /// (called when the popup reopens).
  func resetRenderWindow() {
    renderedCount = min(Self.initialRenderCount, visibleCount)
  }

  /// Called when a card appears while scrolling: silently appends the next
  /// batch once the user gets close to the end of the rendered window.
  func loadMoreIfNeeded(currentIndex: Int, total: Int) {
    guard total > renderedCount else { return }
    let threshold = max(0, renderedCount - Self.preloadThreshold)
    guard currentIndex >= threshold else { return }
    renderedCount = min(renderedCount + Self.renderBatchSize, total)
  }

  /// Expands the render window so the card at `index` is materialized; used
  /// when keyboard navigation moves beyond the rendered window.
  func ensureRendered(through index: Int) {
    guard index >= 0, index < visibleCount, index >= renderedCount else { return }
    let target = min(index + 1 + Self.renderBatchSize, visibleCount)
    renderedCount = target
  }

  /// Moves the selection to the next/previous card in the currently visible
  /// (category-filtered) strip, wrapping around like a horizontal carousel.
  func stepSelection(delta: Int, appState: AppState) {
    let items = visibleItems
    guard !items.isEmpty else {
      return
    }
    let navigator = appState.navigator
    navigator.isKeyboardNavigating = true
    if let lead = navigator.leadHistoryItem,
       let index = items.firstIndex(where: { $0.id == lead.id }) {
      let nextIndex = (index + delta + items.count) % items.count
      ensureRendered(through: nextIndex)
      navigator.select(item: items[nextIndex])
    } else {
      let index = delta >= 0 ? 0 : items.count - 1
      ensureRendered(through: index)
      navigator.select(item: items[index])
    }
  }
}

// MARK: - Single card

struct HistoryCardView: View {
  let item: HistoryItemDecorator

  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Default(.showHexColorSwatch) private var showHexColorSwatch

  @State private var isHovering = false
  @State private var videoThumbnail: NSImage?
  @State private var pinboardStore = PinboardStore.shared
  @State private var stripState = CardStripState.shared
  @State private var showTagPopover = false
  @State private var showNewTagSheet = false

  /// Static absolute timestamp formatter for card metadata. It only consumes the
  /// item's stored dates (never `Date()`), so card text is rendered once and is
  /// never refreshed by a timer (ISS-432 / T-1133).
  private static let cardDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("MdHm")
    return formatter
  }()
  private static let fullDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .medium
    return formatter
  }()
  private static let bodyCharacterLimit = 600

  private var hasTags: Bool {
    !pinboardStore.boards(forFingerprint: cardFingerprint).isEmpty
  }

  private var kind: CardKind {
    CardClassifier.classify(item)
  }

  /// Static "first copied" timestamp, formatted from the stored date only.
  private var firstCopyText: String {
    Self.cardDateFormatter.string(from: item.item.firstCopiedAt)
  }

  /// Static "last copied" timestamp, formatted from the stored date only.
  private var lastCopyText: String {
    Self.cardDateFormatter.string(from: item.item.lastCopiedAt)
  }

  private var firstCopyTextLabeled: String {
    String(format: NSLocalizedString("card_first_copy_format", comment: ""), firstCopyText)
  }

  private var lastCopyTextLabeled: String {
    String(format: NSLocalizedString("card_last_copy_format", comment: ""), lastCopyText)
  }

  private var copiesText: String {
    String(format: NSLocalizedString("card_copies_format", comment: ""), item.item.numberOfCopies)
  }

  /// Full first/last copy timestamps and copy count for the hover tooltip.
  private var copyTooltip: String {
    let first = item.item.firstCopiedAt
    let last = item.item.lastCopiedAt
    let count = item.item.numberOfCopies
    if abs(last.timeIntervalSince(first)) < 1 {
      return String(
        format: NSLocalizedString("card_copy_tooltip_single_format", comment: ""),
        Self.fullDateFormatter.string(from: last),
        count
      )
    }
    return String(
      format: NSLocalizedString("card_copy_tooltip_first_last_format", comment: ""),
      Self.fullDateFormatter.string(from: first),
      Self.fullDateFormatter.string(from: last),
      count
    )
  }

  private var bodyText: String {
    let preview = item.previewText.string
    if !preview.isEmpty {
      return String(preview.prefix(Self.bodyCharacterLimit))
    }
    return item.title
  }

  private var hexSwatchColor: NSColor? {
    guard showHexColorSwatch, !item.hasImage, !item.hasFileURLs else {
      return nil
    }
    return NSColor(hexString: item.title.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  private var maskedSecretText: String {
    let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return "••••••••"
    }
    if isHovering || trimmed.count <= 8 {
      return trimmed
    }
    return "\(trimmed.prefix(4))••••••••••••••••\(trimmed.suffix(4))"
  }

  private var visibleShortcut: String? {
    let shortcuts = item.shortcuts
    guard !shortcuts.isEmpty else {
      return nil
    }
    let flags = modifierFlags.flags
    let shortcut = shortcuts.first(where: { $0.isVisible(shortcuts, flags) }) ?? shortcuts.first
    guard let description = shortcut?.description, !description.isEmpty else {
      return nil
    }
    return description
  }

  var body: some View {
    let kind = self.kind
    let selected = item.isSelected
    let shape = RoundedRectangle(cornerRadius: Popup.cardCornerRadius, style: .continuous)

    VStack(spacing: 0) {
      header(kind: kind).zIndex(1)
      cardBody(kind: kind)
      footer(kind: kind)
    }
    .frame(width: Popup.cardWidth, height: Popup.cardHeight)
    .background(DockPalette.cardSurface(colorScheme))
    .clipShape(shape)
    .overlay {
      shape.strokeBorder(
        selected ? DockPalette.selectionRing(colorScheme) : DockPalette.cardBorder(colorScheme),
        lineWidth: selected ? 2.5 : 1
      )
    }
    .shadow(
      color: selected
        ? DockPalette.accent(colorScheme).opacity(colorScheme == .dark ? 0.34 : 0.24)
        : Color.black.opacity(colorScheme == .dark ? 0.34 : 0.09),
      radius: selected ? 14 : 9,
      x: 0,
      y: selected ? 12 : 6
    )
    .scaleEffect(selected && !reduceMotion ? 1.015 : 1, anchor: .bottom)
    .offset(y: selected && !reduceMotion ? -5 : 0)
    .animation(
      reduceMotion
        ? Animation.easeOut(duration: 0.12)
        : Animation.spring(response: 0.28, dampingFraction: 0.84),
      value: selected
    )
    .contentShape(shape)
    .onHover { hovering in
      isHovering = hovering
    }
    .onAppear {
      // ISS-451 / T-1157: the startup window and search hits are light
      // decorators whose text is loaded when their card is actually shown.
      item.ensurePreviewTextLoaded()
      item.ensureThumbnailImage()
      item.applyDeferredHighlightIfNeeded()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityIdentifier("copy-history-item")
    .accessibilityLabel(Text(item.accessibilityLabel))
    .accessibilityValue(Text(verbatim: accessibilityMetaText(kind: kind)))
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityAction(named: Text(item.isPinned ? "history_item_unpin_action" : "history_item_pin_action")) {
      appState.history.togglePin(item)
    }
    .accessibilityAction(named: Text("history_item_delete_action")) {
      appState.history.delete(item)
    }
    .buttonAction(performSelect)
    // Paste-style drag-to-paste: dragging a card offers its real content
    // (files / image / rich text / plain text) to any app. Keep the card
    // excluded from window background dragging so a drag never moves the HUD.
    .onDrag {
      HistoryCardDrag.makeProvider(for: item)
    }
    .excludeFromWindowMovableByBackground()
    .contextMenu {
      cardContextMenu
    }
    .popover(isPresented: $showTagPopover, arrowEdge: .top) {
      tagPopover
    }
    .sheet(isPresented: $showNewTagSheet, onDismiss: {
      appState.isEditingItem = false
    }) {
      PinboardEditorView(target: PinboardEditorTarget(mode: .create), store: pinboardStore)
    }
    .onChange(of: stripState.tagEditorItemID) { _, newValue in
      if newValue == item.id {
        showTagPopover = true
        stripState.tagEditorItemID = nil
      }
    }
    .hoverSelectionId(item.id)
  }

  // MARK: Card context menu (pinboard tagging)

  private var cardFingerprint: String {
    pinboardStore.fingerprint(for: item)
  }

  /// Metadata anchor stored alongside the tag so the full-history tag filter
  /// can match this card in the 50k-row index without hashing contents
  /// (ISS-453 / T-1162).
  private var cardAnchor: String {
    PinboardStore.anchor(for: item.item.firstCopiedAt)
  }

  @ViewBuilder
  private var cardContextMenu: some View {
    let fingerprint = cardFingerprint
    let anchor = cardAnchor
    Menu {
      if pinboardStore.boards.isEmpty {
        Button(LocalizedStringKey("pinboard_no_boards")) {}
          .disabled(true)
      } else {
        ForEach(pinboardStore.boards) { board in
          Button {
            pinboardStore.toggle(fingerprint: fingerprint, anchor: anchor, inBoard: board.id)
          } label: {
            Text(
              verbatim: pinboardStore.contains(fingerprint: fingerprint, inBoard: board.id)
                ? "✓ \(board.name)"
                : board.name
            )
          }
        }
      }
    } label: {
      Text(LocalizedStringKey("pinboard_move_to"))
    }

    Button(LocalizedStringKey("pinboard_new_board")) {
      appState.isEditingItem = true
      showNewTagSheet = true
    }

    Button(LocalizedStringKey("pinboard_remove_from_all")) {
      pinboardStore.removeFromAllBoards(fingerprint: fingerprint)
    }
    .disabled(!pinboardStore.isInAnyBoard(fingerprint: fingerprint))

    Divider()

    // Every card can be deleted on its own, not only via the keyboard or
    // VoiceOver action. Deleting also drops the card's tag memberships.
    Button(role: .destructive) {
      appState.history.delete(item)
    } label: {
      Text(LocalizedStringKey("history_item_delete_action"))
    }
    .accessibilityIdentifier("history-item-delete")
  }

  private var tagPopover: some View {
    let fingerprint = cardFingerprint
    let anchor = cardAnchor
    return VStack(alignment: .leading, spacing: 2) {
      if pinboardStore.boards.isEmpty {
        Text(LocalizedStringKey("pinboard_no_boards"))
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
      }
      ForEach(pinboardStore.boards) { board in
        Button {
          pinboardStore.toggle(fingerprint: fingerprint, anchor: anchor, inBoard: board.id)
        } label: {
          HStack(spacing: 7) {
            Circle()
              .fill(DockPalette.color(board.color.hex))
              .frame(width: 8, height: 8)
            Text(verbatim: board.name)
              .font(.system(size: 12))
              .lineLimit(1)
            Spacer(minLength: 12)
            if pinboardStore.contains(fingerprint: fingerprint, inBoard: board.id) {
              Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .semibold))
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      Divider()
      Button {
        showTagPopover = false
        appState.isEditingItem = true
        showNewTagSheet = true
      } label: {
        Text(LocalizedStringKey("pinboard_new_board"))
          .font(.system(size: 12))
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
      }
      .buttonStyle(.plain)
    }
    .padding(6)
    .frame(minWidth: 180)
  }

  /// Compact multi-tag strip: 0 tags renders nothing, 1-3 shown, 4+ = 2 + "+N".
  @ViewBuilder
  private var tagStrip: some View {
    let boards = pinboardStore.boards(forFingerprint: cardFingerprint)
    if !boards.isEmpty {
      let shown = boards.count > 3 ? Array(boards.prefix(2)) : boards
      HStack(spacing: 4) {
        ForEach(shown) { board in
          HStack(spacing: 3) {
            Circle()
              .fill(DockPalette.color(board.color.hex))
              .frame(width: 6, height: 6)
            Text(verbatim: board.name)
              .font(.system(size: 10, weight: .medium))
              .lineLimit(1)
              .truncationMode(.tail)
          }
          .foregroundStyle(DockPalette.fgPrimary(colorScheme))
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            DockPalette.color(board.color.hex, opacity: colorScheme == .dark ? 0.22 : 0.14),
            in: Capsule()
          )
        }
        if boards.count > 3 {
          Text(verbatim: "+\(boards.count - 2)")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(DockPalette.fgSecondary(colorScheme))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(DockPalette.pillBackground(colorScheme), in: Capsule())
            .help(Text(verbatim: boards.map(\.name).joined(separator: ", ")))
        }
        Spacer(minLength: 0)
      }
      .frame(height: 18)
    }
  }

  private func performSelect() {
    if NSEvent.modifierFlags.contains(.command) && appState.multiSelectionEnabled {
      appState.navigator.addToSelection(item: item)
    } else {
      let flags = NSEvent.ModifierFlags.currentModifierFlags
      // A double click arrives as two taps; the click count only labels the log
      // line — the selection guard in `History.select` makes sure the item is
      // copied and pasted once (ISS-438 / T-1141).
      let source: SelectionSource = (NSApp.currentEvent?.clickCount ?? 1) >= 2
        ? .doubleClick
        : .singleClick
      // Run synchronously in the tap handler so the panel does not close (or a
      // double-click's second tap re-enter) before the selection starts
      // (ISS-438 / T-1141). Click, double-click and Return all go through the
      // same `History.select` → `Clipboard.copyAndPaste` path (ISS-440 / T-1144).
      MainActor.assumeIsolated {
        appState.history.select(item, flags: flags, source: source)
      }
    }
  }

  /// Copy count, first/last copy time and size summary exposed to VoiceOver.
  private func accessibilityMetaText(kind: CardKind) -> String {
    let parts = [
      firstCopyTextLabeled,
      lastCopyTextLabeled,
      copiesText,
      footerCountText(kind: kind)
    ]
    return parts.joined(separator: ", ")
  }

  // MARK: Header

  private func header(kind: CardKind) -> some View {
    HStack(spacing: 8) {
      if item.application != nil {
        Image(nsImage: item.applicationImage.nsImage)
          .resizable()
          .interpolation(.high)
          .frame(width: 26, height: 26)
          .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
          }
          .shadow(color: Color.black.opacity(0.18), radius: 3, y: 2)
          .accessibilityHidden(true)
      }

      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          if item.isPinned {
            Circle()
              .fill(DockPalette.pinFlag())
              .frame(width: 7, height: 7)
              .shadow(color: Color.black.opacity(0.14), radius: 0.75)
          }
          if kind == .video {
            Image(systemName: "film")
              .font(.system(size: 10, weight: .semibold))
              .accessibilityHidden(true)
          }
          Text(LocalizedStringKey(kind.titleKey))
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 4)
          if isHovering {
            Button {
              showTagPopover = true
            } label: {
              Image(systemName: "tag")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .background(Color.white.opacity(0.22), in: Circle())
            }
            .buttonStyle(.plain)
            .help(Text(LocalizedStringKey("pinboard_tag_action")))
            .accessibilityLabel(Text(LocalizedStringKey("pinboard_tag_action")))
          }
          Text(verbatim: lastCopyText)
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .opacity(0.9)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
        }
        if let application = item.application {
          Text(verbatim: application)
            .font(.system(size: 11))
            .opacity(0.92)
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 12)
    .frame(height: Popup.cardHeaderHeight)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(DockPalette.headerColor(for: kind, scheme: colorScheme))
  }

  // MARK: Body

  @ViewBuilder
  private func cardBody(kind: CardKind) -> some View {
    ZStack(alignment: .topLeading) {
      switch kind {
      case .image:
        imageBody
      case .video:
        videoBody
      case .secret:
        secretBody
          .padding(.horizontal, 12)
          .padding(.top, 15)
          .padding(.bottom, 8)
      default:
        if let hexColor = hexSwatchColor {
          colorSwatchBody(hexColor)
            .padding(.horizontal, 12)
            .padding(.top, 15)
            .padding(.bottom, 8)
        } else {
          textBody(kind: kind)
            .padding(.horizontal, 12)
            .padding(.top, 15)
            .padding(.bottom, 8)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .frame(height: Popup.cardBodyHeight - (hasTags ? 21 : 0))
    .clipped()
  }

  private var videoDisplayName: String {
    if let url = item.item.fileURLs.first {
      return url.lastPathComponent
    }
    return item.title
  }

  /// File URL used to extract the video poster frame (prefers the first movie
  /// URL; falls back to the first file URL of the card).
  private var videoURL: URL? {
    let urls = item.item.fileURLs
    return urls.first(where: { VideoFileDetector.isVideo(url: $0) }) ?? urls.first
  }

  private var videoFileExtension: String? {
    guard let ext = videoURL?.pathExtension, !ext.isEmpty else {
      return nil
    }
    return ext
  }

  /// Video cards never store video bytes: they show a cached poster frame
  /// (extracted on demand while the card is visible) with a centered play
  /// badge, the file extension in the top-right corner and the file name along
  /// the bottom. When the file was moved / deleted or decoding fails, the card
  /// smoothly falls back to the static play/film placeholder.
  @ViewBuilder
  private var videoBody: some View {
    Group {
      if let thumbnail = videoThumbnail {
        videoThumbnailBody(thumbnail)
      } else {
        videoFallbackBody
      }
    }
    .task(id: videoURL) {
      await loadVideoThumbnail()
    }
  }

  @MainActor
  private func loadVideoThumbnail() async {
    guard let url = videoURL else {
      videoThumbnail = nil
      return
    }
    let image = await VideoThumbnailCache.shared.thumbnail(for: url)
    guard !Task.isCancelled else { return }
    videoThumbnail = image
  }

  private func videoThumbnailBody(_ thumbnail: NSImage) -> some View {
    ZStack {
      Image(nsImage: thumbnail)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: Popup.cardWidth, height: Popup.cardBodyHeight)
        .clipped()

      LinearGradient(
        colors: [
          Color.black.opacity(0.0),
          Color.black.opacity(0.16),
          Color.black.opacity(0.64)
        ],
        startPoint: .top,
        endPoint: .bottom
      )

      Image(systemName: "play.circle.fill")
        .font(.system(size: 38, weight: .semibold))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(.white.opacity(0.95))
        .shadow(color: .black.opacity(0.36), radius: 6, y: 2)
        .accessibilityHidden(true)

      VStack(spacing: 0) {
        HStack {
          Spacer(minLength: 0)
          if let videoFileExtension {
            Text(verbatim: videoFileExtension.uppercased())
              .font(.system(size: 9.5, weight: .bold))
              .foregroundStyle(.white)
              .padding(.horizontal, 6)
              .padding(.vertical, 2.5)
              .background(Color.black.opacity(0.55), in: Capsule())
              .overlay(
                Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
              )
          }
        }

        Spacer(minLength: 0)

        HStack(spacing: 5) {
          Image(systemName: "film")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .accessibilityHidden(true)
          Text(verbatim: videoDisplayName)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.middle)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
          Spacer(minLength: 0)
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 8)
      .padding(.bottom, 8)
    }
    .frame(width: Popup.cardWidth, height: Popup.cardBodyHeight)
    .clipped()
  }

  private var videoFallbackBody: some View {
    VStack(spacing: 8) {
      Image(systemName: "play.rectangle.fill")
        .font(.system(size: 32, weight: .medium))
        .foregroundStyle(DockPalette.fgSecondary(colorScheme))
        .accessibilityHidden(true)
      Text(verbatim: videoDisplayName)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(DockPalette.fgPrimary(colorScheme))
        .lineLimit(2)
        .multilineTextAlignment(.center)
        .truncationMode(.middle)
    }
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder
  private var imageBody: some View {
    if let image = item.thumbnailImage {
      Image(nsImage: image)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: Popup.cardWidth, height: Popup.cardBodyHeight)
        .clipped()
    } else {
      ZStack {
        DockPalette.pillBackground(colorScheme)
        Image(systemName: "photo")
          .font(.system(size: 20, weight: .medium))
          .foregroundStyle(DockPalette.fgMuted(colorScheme))
      }
      .frame(width: Popup.cardWidth, height: Popup.cardBodyHeight)
    }
  }

  private var secretBody: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: maskedSecretText)
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(DockPalette.fgPrimary(colorScheme))
        .lineLimit(isHovering ? 4 : 2)
        .truncationMode(.tail)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          DockPalette.pillBackground(colorScheme),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
      if !isHovering {
        Text(LocalizedStringKey("card_secret_note"))
          .font(.system(size: 10.5))
          .foregroundStyle(DockPalette.fgMuted(colorScheme))
          .lineLimit(2)
      }
    }
  }

  private func textBody(kind: CardKind) -> some View {
    let base: Text
    if let attributed = item.attributedTitle {
      base = Text(attributed)
    } else {
      base = Text(verbatim: bodyText)
    }
    return base
      .font(kind == .code ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5))
      .foregroundStyle(DockPalette.fgPrimary(colorScheme))
      .lineSpacing(2)
      .lineLimit(6)
      .truncationMode(.tail)
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func colorSwatchBody(_ color: NSColor) -> some View {
    let lines = bodyText.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    let rest = lines.count > 1 ? String(lines[1]) : ""
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 9) {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color(nsColor: color))
          .frame(width: 28, height: 28)
          .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(Color.black.opacity(0.12), lineWidth: 1)
          }
        Text(verbatim: item.title)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(DockPalette.fgPrimary(colorScheme))
          .lineLimit(1)
      }
      if !rest.isEmpty {
        Text(verbatim: rest)
          .font(.system(size: 12.5))
          .foregroundStyle(DockPalette.fgPrimary(colorScheme))
          .lineLimit(4)
      }
    }
  }

  // MARK: Footer

  private func footer(kind: CardKind) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      tagStrip
      HStack(spacing: 5) {
        Image(systemName: "clock")
          .font(.system(size: 9.5, weight: .medium))
          .foregroundStyle(DockPalette.fgMuted(colorScheme))
          .accessibilityHidden(true)
        Text(verbatim: firstCopyTextLabeled)
          .font(.system(size: 10.5))
          .monospacedDigit()
          .foregroundStyle(DockPalette.fgSecondary(colorScheme))
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 2)
        Text(verbatim: copiesText)
          .font(.system(size: 10.5, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(DockPalette.fgSecondary(colorScheme))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 5)
          .padding(.vertical, 1.5)
          .background(DockPalette.pillBackground(colorScheme), in: Capsule())
      }
      .help(Text(verbatim: copyTooltip))

      HStack(spacing: 6) {
        Text(verbatim: footerCountText(kind: kind))
          .font(.system(size: 11))
          .monospacedDigit()
          .foregroundStyle(DockPalette.fgMuted(colorScheme))
          .lineLimit(1)
        Spacer(minLength: 0)
        if let shortcut = visibleShortcut {
          Text(verbatim: shortcut)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(
              item.isSelected ? DockPalette.accent(colorScheme) : DockPalette.fgSecondary(colorScheme)
            )
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
              item.isSelected
                ? DockPalette.accent(colorScheme).opacity(0.14)
                : DockPalette.pillBackground(colorScheme),
              in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 3)
    .padding(.bottom, 5)
    .frame(height: Popup.cardFooterHeight + (hasTags ? 21 : 0), alignment: .top)
  }

  private func footerCountText(kind: CardKind) -> String {
    switch kind {
    case .image:
      return item.imageSize ?? NSLocalizedString("card_kind_image", comment: "")
    case .video:
      return videoDisplayName
    case .file:
      let count = item.item.fileURLs.count
      return String(format: NSLocalizedString("card_files_format", comment: ""), count)
    default:
      let count = item.text.count
      return String(format: NSLocalizedString("card_chars_format", comment: ""), count)
    }
  }
}

// MARK: - Loading skeleton

struct CardSkeletonView: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var shimmer = false

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: Popup.cardCornerRadius, style: .continuous)
  }

  var body: some View {
    ZStack {
      shape.fill(DockPalette.pillBackground(colorScheme))
      if !reduceMotion {
        shape
          .fill(
            LinearGradient(
              colors: [
                Color.clear,
                DockPalette.cardSurface(colorScheme).opacity(0.75),
                Color.clear
              ],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
          .offset(x: shimmer ? Popup.cardWidth : -Popup.cardWidth)
      }
    }
    .frame(width: Popup.cardWidth, height: Popup.cardHeight)
    .clipShape(shape)
    .onAppear {
      guard !reduceMotion else { return }
      withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
        shimmer = true
      }
    }
    .accessibilityHidden(true)
  }
}
