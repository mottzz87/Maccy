// swiftlint:disable file_length
import AppKit.NSRunningApplication
import Defaults
import Foundation
import Logging
import Observation
import Sauce
import Settings
import SwiftData

/// Where a selection came from. Only used to label the `AutoPaste` log lines so
/// click, double-click, Return and Quick Paste can be told apart in Console.app
/// (ISS-440 / T-1144).
enum SelectionSource: String {
  case singleClick
  case doubleClick
  case returnKey
  case hotkeyRelease
  case quickPaste
  case unknown
}

/// What a selection does. Resolved in one place by
/// `History.resolveSelectionAction(for:)` for every selection path.
enum SelectionAction: String {
  case copyOnly
  case copyAndPaste
  case copyAndPasteWithoutFormatting
}

@Observable
class History: ItemsContainer { // swiftlint:disable:this type_body_length
  static let shared = History()
  /// Lower/upper bounds for the "displayed cards" preference. The default is
  /// 500 most recent unpinned items (ISS-438 / T-1141).
  static let minDisplayedItems = 20
  static let maxDisplayedItemsLimit = 100_000

  /// Maximum number of unpinned items rendered (and keyboard-navigable) when
  /// no search is active. Configurable in Settings (`maxDisplayedItems`,
  /// default 500, range 20...100_000). Storage may hold far more items than
  /// this (e.g. `historySize` raised up to 100_000); rendering all of them
  /// makes opening the popup slow. Searching still filters the full history,
  /// and pinned items are always rendered in full.
  static var maxRenderedUnpinnedItems: Int {
    effectiveDisplayedItems(Defaults[.maxDisplayedItems])
  }

  static func effectiveDisplayedItems(_ value: Int) -> Int {
    min(max(value, minDisplayedItems), maxDisplayedItemsLimit)
  }

  /// Incremented whenever the full history is (re)loaded from storage, so the
  /// card strip can reset its incremental render window.
  private(set) var loadGeneration = 0

  let logger = Logger(label: "org.p0deje.Maccy")

  var pasteStack: PasteStack?

  /// Items shown in the popup list, in display order. This is also the
  /// collection keyboard navigation traverses, so navigation can never
  /// land on an item that is not rendered. With no active search the
  /// unpinned part is capped at `maxRenderedUnpinnedItems` most recent
  /// items; during search it contains every match from the full history.
  var items: ConcatenatedCollection<HistoryItemDecorator> {
    switch Defaults[.pinTo] {
    case .top:
      ConcatenatedCollection(pinnedItems, unpinnedItems)
    case .bottom:
      ConcatenatedCollection(unpinnedItems, pinnedItems)
    }
  }
  /// Same ordering and search filtering as `items`, but without the render
  /// cap. For non-UI consumers that must address the whole history
  /// (App Intents) or update every item; not for rendering or navigation.
  var itemsWithoutRenderLimit: ConcatenatedCollection<HistoryItemDecorator> {
    switch Defaults[.pinTo] {
    case .top:
      ConcatenatedCollection(pinnedItems, unpinnedItemsWithoutRenderLimit)
    case .bottom:
      ConcatenatedCollection(unpinnedItemsWithoutRenderLimit, pinnedItems)
    }
  }
  var pinnedItems: [HistoryItemDecorator] {
    searchQuery.isEmpty ? allPinnedItems : filteredPinnedItems
  }
  var unpinnedItems: [HistoryItemDecorator] {
    if searchQuery.isEmpty {
      Array(allUnpinnedItems.prefix(Self.maxRenderedUnpinnedItems))
    } else {
      filteredUnpinnedItems
    }
  }
  private var unpinnedItemsWithoutRenderLimit: [HistoryItemDecorator] {
    searchQuery.isEmpty ? allUnpinnedItems : filteredUnpinnedItems
  }
  var availablePins: [String] { pinManager.availablePins }

  var firstPinnedItem: HistoryItemDecorator? { pinnedItems.first }
  var firstUnpinnedItem: HistoryItemDecorator? { unpinnedItems.first }

  var searchQuery: String = "" {
    didSet(previousSearchQuery) {
      guard searchQuery != previousSearchQuery else { return }
      throttler.throttle { [self] in
        updateSearchResults()

        if searchQuery.isEmpty {
          AppState.shared.navigator.select(item: firstUnpinnedItem)
        } else {
          AppState.shared.navigator.highlightFirst()
        }

        AppState.shared.popup.needsResize = true
      }
    }
  }

  var pressedShortcutItem: HistoryItemDecorator? {
    guard let event = NSApp.currentEvent else {
      return nil
    }

    let modifierFlags = event.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting(.capsLock)

    guard HistoryItemAction(modifierFlags) != .unknown else {
      return nil
    }

    let key = Sauce.shared.key(for: Int(event.keyCode))
    return items.first { $0.shortcuts.contains(where: { $0.key == key }) }
  }

  private let search = Search()
  private let sorter = Sorter()
  private let throttler = Throttler(minimumDelay: 0.2)
  private let pinManager = PinManager()
  private var allPinnedItems: [HistoryItemDecorator] { pinManager.pinnedItems }
  private var allUnpinnedItems: [HistoryItemDecorator] = []
  private var filteredPinnedItems: [HistoryItemDecorator] = []
  private var filteredUnpinnedItems: [HistoryItemDecorator] = []

  @ObservationIgnored
  private var deferredHighlightItems: [HistoryItemDecorator] = []

  @ObservationIgnored
  private var sessionLog: [Int: HistoryItem] = [:]

#if DEBUG
  static let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
#endif

  init() {
    #if DEBUG
    guard !Self.isRunningUnitTests else { return }
    #endif

    Task {
      for await _ in Defaults.updates(.pasteByDefault, initial: false) {
        updateShortcuts()
      }
    }

    Task {
      for await _ in Defaults.updates(.quickPasteModifier, initial: false) {
        updateShortcuts()
      }
    }

    Task {
      for await _ in Defaults.updates(.plainTextModifier, initial: false) {
        updateShortcuts()
      }
    }

    Task {
      for await _ in Defaults.updates(.historyRetention, initial: false) {
        await pruneExpiredItems()
      }
    }

    Task {
      for await _ in Defaults.updates(.sortBy, initial: false) {
        try? await load()
      }
    }

    Task {
      for await _ in Defaults.updates(.pinTo, initial: false) {
        try? await load()
      }
    }

    Task {
      for await _ in Defaults.updates(.showSpecialSymbols, initial: false) {
        updateTitlesForSpecialSymbols()
      }
    }

    Task {
      for await _ in Defaults.updates(.imageMaxHeight, initial: false) {
        for item in itemsWithoutRenderLimit {
          item.cleanupImages()
        }
      }
    }
  }

  @MainActor
  func load() async throws {
    let descriptor = FetchDescriptor<HistoryItem>()
    let results = try Storage.shared.context.fetch(descriptor)
    let decorators = sorter.sort(results).map { HistoryItemDecorator($0) }
    pinManager.load(from: decorators)
    allUnpinnedItems = decorators.filter(\.isUnpinned)
    filteredPinnedItems = allPinnedItems
    // While searchQuery is non-empty, unpinnedItems reads filteredUnpinnedItems
    // before the search debounce fires. Keep that fallback render-capped too,
    // so the first keystroke never renders the full history.
    filteredUnpinnedItems = Array(allUnpinnedItems.prefix(Self.maxRenderedUnpinnedItems))

    limitHistorySize(to: Defaults[.size])
    pruneExpiredItems()

    updateShortcuts()
    loadGeneration += 1
    // Ensure that panel size is proper *after* loading all items.
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  private func limitHistorySize(to maxSize: Int) {
    if allUnpinnedItems.count >= maxSize {
      allUnpinnedItems[maxSize...].forEach(delete)
    }
  }

  /// Deletes unpinned items older than the configured retention
  /// (Paste-style day/week/month/year). Pinned items never expire.
  @MainActor
  func pruneExpiredItems(now: Date = .now) {
    let retention = Defaults[.historyRetention]
    guard retention.maxAge != nil else { return }

    let expired = allUnpinnedItems.filter {
      retention.isExpired(lastCopiedAt: $0.item.lastCopiedAt, now: now)
    }
    expired.forEach(delete)
  }

  @MainActor
  func insertIntoStorage(_ item: HistoryItem) throws {
    logger.info("Inserting item with id '\(item.title)'")
    Storage.shared.context.insert(item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @discardableResult
  @MainActor
  func add(_ item: HistoryItem) -> HistoryItemDecorator {
    if #available(macOS 15.0, *) {
      try? History.shared.insertIntoStorage(item)
    } else {
      // On macOS 14 the history item needs to be inserted into storage directly after creating it.
      // It was already inserted after creation in Clipboard.swift
    }

    var replacedPinnedItem: HistoryItemDecorator?
    if let existingHistoryItem = findSimilarItem(item) {
      if isModified(item) == nil {
        transferContents(from: existingHistoryItem, to: item)
      }
      item.firstCopiedAt = existingHistoryItem.firstCopiedAt
      item.numberOfCopies += existingHistoryItem.numberOfCopies
      item.pin = existingHistoryItem.pin
      item.title = existingHistoryItem.title
      if !item.fromMaccy {
        item.application = existingHistoryItem.application
      }
      logger.info("Removing duplicate item '\(item.title)'")
      if let existingDecorator = firstStoredItem(where: { $0.item == existingHistoryItem }) {
        cleanup(existingDecorator)
        allUnpinnedItems.removeAll { $0 == existingDecorator }
        if existingDecorator.isPinned {
          replacedPinnedItem = existingDecorator
        }
      }
      deleteFromStorage(existingHistoryItem)
    } else {
      Task {
        Notifier.notify(body: item.title, sound: .write)
      }
    }

    // Remove exceeding items. Do this after the item is added to avoid removing something
    // if a duplicate was found as then the size already stayed the same.
    pruneExpiredItems()
    limitHistorySize(to: item.pin == nil ? Defaults[.size] - 1 : Defaults[.size])

    sessionLog[Clipboard.shared.changeCount] = item

    let itemDecorator: HistoryItemDecorator
    if let pin = item.pin {
      itemDecorator = HistoryItemDecorator(item, shortcuts: KeyShortcut.create(character: pin))
      if let replacedPinnedItem {
        pinManager.replace(replacedPinnedItem, with: itemDecorator)
      } else {
        pinManager.add(itemDecorator)
      }
    } else {
      itemDecorator = HistoryItemDecorator(item)
      insertUnpinned(itemDecorator)
    }

    if searchQuery.isEmpty {
      updateUnpinnedShortcuts()
    } else {
      updateSearchResults()
    }
    AppState.shared.popup.needsResize = true
    return itemDecorator
  }

  @MainActor
  private func withLogging(_ msg: String, _ block: () throws -> Void) rethrows {
    func dataCounts() -> String {
      let historyItemCount = try? Storage.shared.context.fetchCount(FetchDescriptor<HistoryItem>())
      let historyContentCount = try? Storage.shared.context.fetchCount(FetchDescriptor<HistoryItemContent>())
      return "HistoryItem=\(historyItemCount ?? 0) HistoryItemContent=\(historyContentCount ?? 0)"
    }

    logger.info("\(msg) Before: \(dataCounts())")
    try? block()
    logger.info("\(msg) After: \(dataCounts())")
  }

  @MainActor
  func clear() {
    withLogging("Clearing history") {
      allUnpinnedItems.forEach(cleanup)
      allUnpinnedItems.removeAll()
      filteredUnpinnedItems.removeAll()
      sessionLog.removeValues { $0.pin == nil }

      try? Storage.shared.context.transaction {
        try? Storage.shared.context.delete(
          model: HistoryItem.self,
          where: #Predicate { $0.pin == nil }
        )
        try? Storage.shared.context.delete(
          model: HistoryItemContent.self,
          where: #Predicate { $0.item?.pin == nil }
        )
      }
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
    }

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func clearAll() {
    withLogging("Clearing all history") {
      allPinnedItems.forEach(cleanup)
      allUnpinnedItems.forEach(cleanup)
      allUnpinnedItems.removeAll()
      filteredPinnedItems.removeAll()
      filteredUnpinnedItems.removeAll()
      pinManager.removeAll()
      sessionLog.removeAll()

      do {
        let context = Storage.shared.context
        try context.transaction {
          // Bulk deletion cannot remove children with live inverse relationships.
          try context.delete(
            model: HistoryItemContent.self,
            where: #Predicate { $0.item == nil }
          )
          try context.delete(model: HistoryItem.self)
          try context.delete(model: HistoryItemContent.self)
        }
      } catch {
        logger.error("Failed to clear storage: \(String(reflecting: error))")
      }
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
    }

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func delete(_ item: HistoryItemDecorator?) {
    guard let item else { return }

    cleanup(item)
    withLogging("Removing history item") {
      deleteFromStorage(item.item)
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
    }

    pinManager.remove(item)
    allUnpinnedItems.removeAll { $0 == item }
    filteredPinnedItems.removeAll { $0 == item }
    filteredUnpinnedItems.removeAll { $0 == item }
    sessionLog.removeValues { $0 == item.item }

    updateUnpinnedShortcuts()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  private func transferContents(from existingItem: HistoryItem, to newItem: HistoryItem) {
    deleteContents(of: newItem)
    newItem.contents = existingItem.contents
    existingItem.contents = []
  }

  @MainActor
  private func deleteFromStorage(_ item: HistoryItem) {
    deleteContents(of: item)
    Storage.shared.context.delete(item)
  }

  @MainActor
  private func deleteContents(of item: HistoryItem) {
    item.contents.forEach(Storage.shared.context.delete)
  }

  @MainActor
  private func cleanup(_ item: HistoryItemDecorator) {
    item.cleanupImages()
  }

  @MainActor
  func select(
    _ item: HistoryItemDecorator?,
    flags modifierFlags: NSEvent.ModifierFlags,
    source: SelectionSource = .unknown
  ) {
    guard let item else {
      return
    }

    // One decision for every path: single click, double click, Return/Enter and
    // Quick Paste (ISS-440 / T-1144). Unknown modifier combinations are ignored
    // before the re-entrancy guard is taken so they can never lock it.
    guard let action = Self.resolveSelectionAction(for: modifierFlags) else {
      AutoPasteLog.logger.notice(
        "selectionIgnored source=\(source.rawValue, privacy: .public) reason=unknownModifiers flags=\(modifierFlags.rawValue, privacy: .public)"
      )
      return
    }

    // A double-click delivers two taps: ignore any tap that arrives after a
    // selection for this popup session has already started, so the item is
    // copied and pasted exactly once (ISS-438 / T-1141).
    guard AppState.shared.popup.beginSelection() else {
      AutoPasteLog.logger.notice(
        "selectionIgnored source=\(source.rawValue, privacy: .public) reason=secondTapOfDoubleClick"
      )
      return
    }

    // Capture the previously focused application before the panel closes; the
    // paste is scheduled against it once the panel is gone.
    let ownPID = ProcessInfo.processInfo.processIdentifier
    let frontmostBeforeClose = NSWorkspace.shared.frontmostApplication
    let panel = AppState.shared.appDelegate?.panel
    var targetApplication = AppState.shared.popup.previousApplication
    if targetApplication == nil
        || targetApplication?.isTerminated == true
        || targetApplication?.processIdentifier == ownPID {
      if let frontmostBeforeClose,
         TrayFocusPolicy.isUsableTarget(frontmostPID: frontmostBeforeClose.processIdentifier, ownPID: ownPID) {
        targetApplication = frontmostBeforeClose
      }
    }

    // Focus-ownership evidence (ISS-445 / T-1150): what was frontmost, whether
    // the dock had taken key/main or Maccy had become active before we close.
    AutoPasteLog.logger.notice(
      "selectBeforeClose source=\(source.rawValue, privacy: .public) action=\(action.rawValue, privacy: .public) frontmost=\(TrayFocusPolicy.describe(frontmostBeforeClose), privacy: .public) previousApp=\(TrayFocusPolicy.describe(targetApplication), privacy: .public) panelWasKey=\(panel?.isKeyWindow ?? false, privacy: .public) maccyWasActive=\(NSApp.isActive, privacy: .public) panelClosed=\(AppState.shared.popup.isClosed(), privacy: .public)"
    )

    AppState.shared.popup.close()

    AutoPasteLog.logger.notice(
      "selection source=\(source.rawValue, privacy: .public) action=\(action.rawValue, privacy: .public) flags=\(modifierFlags.rawValue, privacy: .public) pasteByDefault=\(Defaults[.pasteByDefault], privacy: .public) previousApp=\(TrayFocusPolicy.describe(targetApplication), privacy: .public) panelClosed=\(AppState.shared.popup.isClosed(), privacy: .public)"
    )

    switch action {
    case .copyOnly:
      Clipboard.shared.copy(item.item, removeFormatting: false)
    case .copyAndPaste:
      Clipboard.shared.copyAndPaste(
        item.item,
        removeFormatting: false,
        targetApplication: targetApplication,
        source: source
      )
    case .copyAndPasteWithoutFormatting:
      Clipboard.shared.copyAndPaste(
        item.item,
        removeFormatting: true,
        targetApplication: targetApplication,
        source: source
      )
    }

    Task {
      searchQuery = ""
    }
  }

  /// The single copy/paste decision shared by click, double-click, Return/Enter
  /// and Quick Paste (ISS-440 / T-1144):
  /// - no modifier → copy and auto-paste (copy only if the user turned
  ///   "Paste automatically" off in Settings → General)
  /// - the copy modifier (Option by default) → copy only
  /// - the paste modifier (Command by default) → copy and auto-paste
  /// - paste modifier + plain-text modifier (Shift by default) → copy without
  ///   formatting and auto-paste
  /// - anything else → nil (ignore)
  static func resolveSelectionAction(for modifierFlags: NSEvent.ModifierFlags) -> SelectionAction? {
    if modifierFlags.isEmpty {
      if Defaults[.pasteByDefault] {
        return Defaults[.removeFormattingByDefault] ? .copyAndPasteWithoutFormatting : .copyAndPaste
      }
      return .copyOnly
    }

    switch HistoryItemAction(modifierFlags) {
    case .copy:
      return .copyOnly
    case .paste:
      return .copyAndPaste
    case .pasteWithoutFormatting:
      return .copyAndPasteWithoutFormatting
    case .unknown:
      return nil
    }
  }

  @MainActor
  func startPasteStack(selection: inout Selection<HistoryItemDecorator>, flags modifierFlags: NSEvent.ModifierFlags) {
    guard AppState.shared.multiSelectionEnabled else { return }
    guard let item = selection.first else { return }
    PasteStack.initializeIfNeeded()

    let stack = PasteStack(items: selection.items, modifierFlags: modifierFlags)
    pasteStack = stack

    logger.info("Initialising PasteStack with \(stack.items.count) items")
    logger.info("Copying \(item.item.title) from PasteStack")

    if modifierFlags.isEmpty {
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
    } else {
      switch HistoryItemAction(modifierFlags) {
      case .copy:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item)
      case .paste:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item)
      case .pasteWithoutFormatting:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item, removeFormatting: true)
        Clipboard.shared.paste(source: .quickPaste)
      case .unknown:
        return
      }
    }

    Task {
      searchQuery = ""
    }
  }

  func handlePasteStack() {
    guard let stack = pasteStack else {
      return
    }

    guard let pasted = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.info("PasteStack pasted \(pasted.item.title)")

    stack.items.removeFirst()

    guard let item = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.info("Copying \(item.item.title) from PasteStack. \(stack.items.count) items remaining in stack.")

    Task {
      if stack.modifierFlags.isEmpty {
        Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
      } else {
        switch HistoryItemAction(stack.modifierFlags) {
        case .copy:
          Clipboard.shared.copy(item.item)
        case .paste:
          Clipboard.shared.copy(item.item)
        case .pasteWithoutFormatting:
          Clipboard.shared.copy(item.item, removeFormatting: true)
        case .unknown:
          return
        }
      }
    }
  }

  func interruptPasteStack() {
    guard pasteStack != nil else {
      return
    }
    logger.info("Interrupting PasteStack")
    pasteStack = nil
  }

  @MainActor
  func togglePin(_ item: HistoryItemDecorator?) {
    guard let item else { return }

    let wasPinned = item.isPinned
    pinManager.toggle(item)
    guard item.isPinned != wasPinned else { return }

    if wasPinned {
      insertUnpinned(item)
    } else {
      allUnpinnedItems.removeAll { $0 == item }
    }

    searchQuery = ""
    updateUnpinnedShortcuts()
    if item.isUnpinned {
      AppState.shared.navigator.scrollTarget = item.id
    }
  }

  @MainActor
  func movePin(from source: IndexSet, to destination: Int) {
    guard searchQuery.isEmpty else { return }
    pinManager.move(from: source, to: destination)
  }

  @MainActor
  func updatePin(_ item: HistoryItem, to pin: String) {
    guard let itemDecorator = firstStoredItem(where: { $0.item.id == item.id }) else { return }

    let wasPinned = itemDecorator.isPinned
    pinManager.updatePin(of: itemDecorator, to: pin)
    if !wasPinned && itemDecorator.isPinned {
      allUnpinnedItems.removeAll { $0 == itemDecorator }
    }
    updateShortcuts()
  }

  @MainActor
  private func findSimilarItem(_ item: HistoryItem) -> HistoryItem? {
    if let duplicate = firstStoredItem(where: { $0.item != item && $0.item.supersedes(item) }) {
      return duplicate.item
    }

    return isModified(item)
  }

  private func isModified(_ item: HistoryItem) -> HistoryItem? {
    if let modified = item.modified, sessionLog.keys.contains(modified) {
      return sessionLog[modified]
    }

    return nil
  }

  private func updateSearchResults() {
    // Drop any highlight deferred for the previous query's off-screen results.
    clearDeferredHighlights()

    filteredPinnedItems = filteredItems(
      from: search.search(string: searchQuery, within: allPinnedItems)
    )
    if searchQuery.isEmpty {
      // Clear highlights from the previous query's matches (search() used to do
      // this by returning every item for an empty string), then restore the
      // same capped fallback as load() so the next search keystroke's debounce
      // window does not render the full unpinned history either.
      filteredUnpinnedItems.forEach { $0.highlight("", []) }
      filteredUnpinnedItems = Array(allUnpinnedItems.prefix(Self.maxRenderedUnpinnedItems))
    } else {
      filteredUnpinnedItems = filteredItems(
        from: search.search(string: searchQuery, within: allUnpinnedItems)
      )
    }

    updateUnpinnedShortcuts()
  }

  private func clearDeferredHighlights() {
    deferredHighlightItems.forEach { $0.clearDeferredHighlight() }
    deferredHighlightItems.removeAll(keepingCapacity: true)
  }

  /// Maps search results to decorators. Title highlighting is applied eagerly
  /// only for the first screenful of cards; the rest is highlighted lazily when
  /// the card enters the incremental render window, so a common query matching
  /// tens of thousands of items does not build tens of thousands of attributed
  /// strings on the main thread up front (ISS-438 / T-1141).
  private func filteredItems(from results: [Search.SearchResult]) -> [HistoryItemDecorator] {
    var items: [HistoryItemDecorator] = []
    items.reserveCapacity(results.count)

    for (index, result) in results.enumerated() {
      let item = result.object
      if searchQuery.isEmpty {
        item.clearDeferredHighlight()
        item.highlight("", [])
      } else if index < CardStripState.initialRenderCount {
        item.clearDeferredHighlight()
        item.highlight(searchQuery, result.ranges)
      } else {
        item.deferHighlight(searchQuery, ranges: result.ranges)
        deferredHighlightItems.append(item)
      }
      items.append(item)
    }

    return items
  }

  private func firstStoredItem(
    where predicate: (HistoryItemDecorator) -> Bool
  ) -> HistoryItemDecorator? {
    allPinnedItems.first(where: predicate) ?? allUnpinnedItems.first(where: predicate)
  }

  private func insertUnpinned(_ item: HistoryItemDecorator) {
    let sortedItems = sorter.sort(allUnpinnedItems.map(\.item) + [item.item])
    guard let index = sortedItems.firstIndex(of: item.item) else { return }
    allUnpinnedItems.insert(item, at: index)
  }

  private func updateShortcuts() {
    for item in pinManager.pinnedItems {
      if let pin = item.item.pin {
        item.shortcuts = KeyShortcut.create(character: pin)
      }
    }

    updateUnpinnedShortcuts()
  }

  @MainActor
  private func updateTitlesForSpecialSymbols() {
    for item in itemsWithoutRenderLimit where item.item.imageData == nil {
      updateTitle(item: item, title: item.item.generateTitle())
    }
  }

  @MainActor
  private func updateTitle(item: HistoryItemDecorator, title: String) {
    item.title = title
    item.item.title = title
  }

  private func updateUnpinnedShortcuts() {
    let shortcutItems = unpinnedItems.filter(\.isVisible)
    for item in shortcutItems {
      item.shortcuts = []
    }

    var index = 1
    for item in shortcutItems.prefix(9) {
      item.shortcuts = KeyShortcut.create(character: String(index))
      index += 1
    }
  }
}
