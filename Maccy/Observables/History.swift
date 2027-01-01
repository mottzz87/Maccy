// swiftlint:disable file_length
import AppKit.NSRunningApplication
import Defaults
import Foundation
import Logging
import Observation
import Sauce
import Settings
import SwiftData
import os

/// Startup diagnostics (ISS-451 / T-1157). Inspect with:
/// `log stream --predicate 'subsystem == "org.p0deje.Maccy" AND category == "Startup"'`
/// or Console.app → filter category `Startup`.
enum StartupLog {
  static let logger = os.Logger(subsystem: "org.p0deje.Maccy", category: "Startup")
}

/// Value-type snapshot of one stored `HistoryItem`, used by the full-history
/// index (ISS-451 / T-1157). Building it reads only scalar columns, never the
/// `contents` relationship, so an index over 50k rows can be built in chunks
/// without faulting 50k content rows on the main thread.
nonisolated struct HistoryIndexEntry: Hashable, Sendable {
  let persistentID: PersistentIdentifier
  let title: String
  let pin: String?
  let firstCopiedAt: Date
  let lastCopiedAt: Date
  let numberOfCopies: Int

  /// Metadata anchor used by the full-history tag filter (ISS-453 / T-1162).
  var anchorKey: String { PinboardStore.anchor(for: firstCopiedAt) }
}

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

/// What a clear action covers, resolved from the active category / tag filter
/// right before the confirmation dialog is shown.
enum ClearScope: Equatable {
  /// Whole clipboard: all unpinned items, pinned preserved.
  case all
  /// A built-in default category: only matching unpinned items are deleted.
  case category(CardCategory)
  /// A custom pinboard tag id: only that tag's unpinned items are deleted.
  case pinboard(String)
  /// Explicit clear-all: every item including pinned.
  case allIncludingPinned
}

/// Resolved scope/count shown in the clear confirmation dialog.
struct HistoryClearScope: Equatable {
  var scope: ClearScope
  /// Tag name or localized category name shown in the confirmation dialog.
  var scopeName: String?
  /// Items the clear would delete.
  var count: Int
  /// Pinned items kept by this clear (0 for clear-all).
  var pinnedPreserved: Int
  var includesPinned: Bool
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

  /// Upper bound for the decorators materialized by a single `load()`.
  /// `ContentView`'s `.task` calls `load()` while the tray is being created,
  /// so the work has to stay bounded no matter how many rows are stored
  /// (50,730 imported rows were fetched, decorated and trimmed in one go on
  /// the main actor before ISS-451 / T-1157).
  static let maxStartupWindow = 2_000
  /// Upper bound for the decorators materialized for one search. The search
  /// itself always runs over the full history, but match collection stops
  /// at this many results (ISS-471 / T-1228): every materialized decorator
  /// is a SwiftData fetch on cache miss, and 1,000 of those per keystroke
  /// was the search-render jank on a 50k library. 300 is >12 render batches
  /// of scrolling/keyboard navigation; narrowing the query reaches the rest.
  static let maxSearchResultDecorators = 300
  /// Rows per page while the full-history index is built.
  static let indexPageSize = 1_000
  /// Items per delete transaction while trimming / pruning.
  static let trimChunkSize = 200
  /// How many items one synchronous trim pass (inside `add()`) may delete
  /// before the remainder is handed to the chunked background trim.
  static let maxSynchronousTrim = 500
  /// Bound for cached decorators kept for search hits.
  static let maxCachedDecorators = 4_000

  let logger = Logger(label: "org.p0deje.Maccy")

  var pasteStack: PasteStack?

  /// Items shown in the popup list, in display order. This is also the
  /// collection keyboard navigation traverses, so navigation can never
  /// land on an item that is not rendered. With no active search the
  /// unpinned part is capped at `maxRenderedUnpinnedItems` most recent
  /// items; during search it contains the matches from the full history
  /// (at most `maxSearchResultDecorators` materialized, ISS-451 / T-1157).
  var items: ConcatenatedCollection<HistoryItemDecorator> {
    switch Defaults[.pinTo] {
    case .top:
      ConcatenatedCollection(pinnedItems, unpinnedItems)
    case .bottom:
      ConcatenatedCollection(unpinnedItems, pinnedItems)
    }
  }
  /// Same ordering and search filtering as `items`, but without the render
  /// cap. For non-UI consumers that must address every loaded item
  /// (App Intents) or update every item; not for rendering or navigation.
  /// Since ISS-451 / T-1157 only the bounded startup window (plus newly
  /// copied items) is materialized in memory, so this is not the whole
  /// stored history any more.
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
    pressedShortcutItem(for: NSApp.currentEvent)
  }

  /// Event-based variant used both by the local key monitor (key dock) and by
  /// `KeyboardFlowTap` (non-key dock, ISS-453 / T-1162): the session-level
  /// event tap has no `NSApp.currentEvent`, so the NSEvent built from the
  /// CGEvent is passed in explicitly.
  func pressedShortcutItem(for event: NSEvent?) -> HistoryItemDecorator? {
    guard let event else {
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
  private let throttler = Throttler(minimumDelay: 0.06)
  private let pinManager = PinManager()
  private var allPinnedItems: [HistoryItemDecorator] { pinManager.pinnedItems }
  private var allUnpinnedItems: [HistoryItemDecorator] = []
  private var filteredPinnedItems: [HistoryItemDecorator] = []
  private var filteredUnpinnedItems: [HistoryItemDecorator] = []

  // MARK: Full-history index and decorator cache (ISS-451 / T-1157)

  /// Metadata for every stored unpinned item, in display order. Built in
  /// pages after the window is on screen; full-history search runs over it.
  @ObservationIgnored
  private var unpinnedIndex: [HistoryIndexEntry] = [] {
    didSet { indexVersion += 1 }
  }
  /// Bumped on every index mutation; `indexTitlesCache` rebuilds lazily on
  /// the next search instead of mapping 50k titles on every keystroke.
  @ObservationIgnored
  private var indexVersion = 0
  @ObservationIgnored
  private var indexTitlesCache: [String] = []
  @ObservationIgnored
  private var indexTitlesCacheVersion = -1
  /// The `loadGeneration` the index was built for; `-1` until it is ready.
  /// Observed (not @ObservationIgnored) so an active tag filter re-resolves
  /// from the full-history index as soon as the background build finishes
  /// (ISS-453 / T-1162).
  private(set) var indexGeneration = -1
  @ObservationIgnored
  private var indexBuildTask: Task<Void, Never>?
  @ObservationIgnored
  private var indexDirty = false
  /// Decorators already created for stored items (window, pinned, search hits).
  @ObservationIgnored
  private var decoratorCache: [PersistentIdentifier: HistoryItemDecorator] = [:]

  /// Whether `unpinnedIndex` covers the history loaded by the last `load()`.
  var isFullHistoryIndexReady: Bool { indexGeneration == loadGeneration }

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

    // ISS-451 / T-1157: lowering the size cap in Settings trims the stored
    // history in bounded chunks with yields instead of one main-thread burst.
    Task {
      for await _ in Defaults.updates(.size, initial: false) {
        await limitHistorySizeToStoredCount(Defaults[.size])
      }
    }

    Task {
      for await _ in Defaults.updates(.maxDisplayedItems, initial: false) {
        try? await load()
      }
    }
  }

  /// Loads the history into memory in bounded form (ISS-451 / T-1157).
  ///
  /// Before, this fetched every stored `HistoryItem`, built a decorator for
  /// each one (which faulted every `contents` relationship), and then deleted
  /// everything beyond `Defaults[.size]` (default 200) one item at a time on
  /// the main actor. With 50,730 imported rows that blocked the main thread
  /// for minutes and would have discarded 50,530 of them.
  ///
  /// Now:
  /// 1. only counts are read to apply the size cap (which is raised, never
  ///    enforced by mass deletion at launch),
  /// 2. pinned items and the most recent window (`maxRenderedUnpinnedItems`,
  ///    capped at `maxStartupWindow`) are materialized as *light* decorators
  ///    that do not touch `contents` until a card appears,
  /// 3. retention is pruned through a storage query in bounded chunks,
  /// 4. a full-history metadata index is built afterwards in pages, yielding
  ///    between pages, so search still covers every stored item.
  @MainActor
  func load() async throws {
    let startedAt = Date()
    let context = Storage.shared.context
    let sortBy = Defaults[.sortBy]

    let totalItems = try context.fetchCount(FetchDescriptor<HistoryItem>())
    let pinnedCount = try context.fetchCount(
      FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin != nil })
    )
    let storedUnpinned = max(0, totalItems - pinnedCount)

    let raisedCap = reconcileSizeCap(storedUnpinned: storedUnpinned)

    // Pinned items are rendered in full and are few in practice (the imported
    // rows all have pin = null).
    let pinnedModels = try context.fetch(
      FetchDescriptor<HistoryItem>(
        predicate: #Predicate<HistoryItem> { $0.pin != nil },
        sortBy: [SortDescriptor(\HistoryItem.lastCopiedAt, order: .reverse)]
      )
    )
    let pinnedDecorators = pinnedModels.map { HistoryItemDecorator($0, light: true) }

    // Only the most recent window is materialized at launch.
    let windowSize = min(Self.maxRenderedUnpinnedItems, Self.maxStartupWindow)
    var windowDescriptor = FetchDescriptor<HistoryItem>(
      predicate: #Predicate<HistoryItem> { $0.pin == nil },
      sortBy: [Self.unpinnedSortDescriptor(sortBy)]
    )
    windowDescriptor.fetchLimit = windowSize
    let windowModels = try context.fetch(windowDescriptor)
    let windowDecorators = windowModels.map { HistoryItemDecorator($0, light: true) }

    decoratorCache.removeAll(keepingCapacity: true)
    for decorator in pinnedDecorators {
      decoratorCache[decorator.item.persistentModelID] = decorator
    }
    for decorator in windowDecorators {
      decoratorCache[decorator.item.persistentModelID] = decorator
    }

    pinManager.load(from: pinnedDecorators)
    allUnpinnedItems = windowDecorators
    filteredPinnedItems = allPinnedItems
    // While searchQuery is non-empty, unpinnedItems reads filteredUnpinnedItems
    // before the search debounce fires. Keep that fallback render-capped too,
    // so the first keystroke never renders the full history.
    filteredUnpinnedItems = Array(allUnpinnedItems.prefix(Self.maxRenderedUnpinnedItems))
    unpinnedIndex.removeAll()
    indexGeneration = -1
    indexDirty = false

    pruneExpiredItems()

    updateShortcuts()
    loadGeneration += 1
    // The optional menu bar "recent copy" text reads the first item's text.
    allUnpinnedItems.first?.ensurePreviewTextLoaded()
    startFullHistoryIndexBuild(generation: loadGeneration)

    let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
    StartupLog.logger.notice(
      "load window=\(windowDecorators.count, privacy: .public) pinned=\(pinnedDecorators.count, privacy: .public) stored=\(totalItems, privacy: .public) storedUnpinned=\(storedUnpinned, privacy: .public) size=\(Defaults[.size], privacy: .public) raisedCap=\(raisedCap, privacy: .public) elapsedMs=\(elapsedMs, privacy: .public)"
    )

    // Ensure that panel size is proper *after* loading all items.
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  /// Sort order of unpinned items, matching `Sorter.bySortingAlgorithm`
  /// (newest / most copied first).
  @MainActor
  private static func unpinnedSortDescriptor(_ by: Sorter.By) -> SortDescriptor<HistoryItem> {
    switch by {
    case .firstCopiedAt:
      return SortDescriptor(\HistoryItem.firstCopiedAt, order: .reverse)
    case .numberOfCopies:
      return SortDescriptor(\HistoryItem.numberOfCopies, order: .reverse)
    default:
      return SortDescriptor(\HistoryItem.lastCopiedAt, order: .reverse)
    }
  }

  /// The opposite order: what a size trim / retention prune removes first.
  @MainActor
  private static func unpinnedTrimSortDescriptor(_ by: Sorter.By) -> SortDescriptor<HistoryItem> {
    switch by {
    case .firstCopiedAt:
      return SortDescriptor(\HistoryItem.firstCopiedAt, order: .forward)
    case .numberOfCopies:
      return SortDescriptor(\HistoryItem.numberOfCopies, order: .forward)
    default:
      return SortDescriptor(\HistoryItem.lastCopiedAt, order: .forward)
    }
  }

  /// Keeps an already stored history instead of trimming it at launch
  /// (ISS-451 / T-1157). `Defaults[.size]` defaults to 200; with 50,730
  /// imported rows the old `load()` deleted 50,530 items one by one on the
  /// main thread. The cap is raised to what is already stored (up to the
  /// 100,000 maximum) and logged; the user can lower it again in
  /// Settings → Storage, which trims in bounded chunks.
  @MainActor
  @discardableResult
  private func reconcileSizeCap(storedUnpinned: Int) -> Bool {
    let configured = max(1, Defaults[.size])
    guard storedUnpinned > configured else { return false }

    let raised = min(storedUnpinned, Self.maxDisplayedItemsLimit)
    Defaults[.size] = raised
    StartupLog.logger.notice(
      "sizeCap historySize=\(configured, privacy: .public) raised=\(raised, privacy: .public) storedUnpinned=\(storedUnpinned, privacy: .public) reason=keep-existing-history"
    )

    if storedUnpinned > raised {
      // More than the hard 100k ceiling: trim the overflow with yields.
      Task { await self.limitHistorySizeToStoredCount(raised) }
    }
    return true
  }

  /// Deletes up to `limit` unpinned items in one transaction. With a `cutoff`,
  /// only items last copied before it (retention prune); otherwise the oldest
  /// items in the current sort order (size cap).
  @MainActor
  @discardableResult
  private func deleteUnpinnedChunk(
    cutoff: Date? = nil,
    ascending: SortDescriptor<HistoryItem>,
    limit: Int
  ) -> Int {
    guard limit > 0 else { return 0 }
    let context = Storage.shared.context
    let descriptor: FetchDescriptor<HistoryItem>
    if let cutoff {
      descriptor = FetchDescriptor<HistoryItem>(
        predicate: #Predicate<HistoryItem> { $0.pin == nil && $0.lastCopiedAt < cutoff },
        sortBy: [ascending]
      )
    } else {
      descriptor = FetchDescriptor<HistoryItem>(
        predicate: #Predicate<HistoryItem> { $0.pin == nil },
        sortBy: [ascending]
      )
    }
    var limited = descriptor
    limited.fetchLimit = limit
    guard let models = try? context.fetch(limited), !models.isEmpty else { return 0 }

    let deletedIDs = Set(models.map(\.persistentModelID))
    for model in models {
      model.contents.forEach(context.delete)
      context.delete(model)
    }
    context.processPendingChanges()
    try? context.save()
    forgetInMemory(ids: deletedIDs)
    return models.count
  }

  /// Drops deleted items from the in-memory window, the search index and the
  /// decorator cache.
  @MainActor
  private func forgetInMemory(ids: Set<PersistentIdentifier>) {
    guard !ids.isEmpty else { return }
    allUnpinnedItems.removeAll { ids.contains($0.item.persistentModelID) }
    filteredUnpinnedItems.removeAll { ids.contains($0.item.persistentModelID) }
    for id in ids {
      decoratorCache.removeValue(forKey: id)
    }
    if !unpinnedIndex.isEmpty {
      unpinnedIndex.removeAll { ids.contains($0.persistentID) }
    }
  }

  /// Brings the stored unpinned history down to `maxSize` items, oldest in the
  /// current sort order first, in bounded chunks that yield between chunks so
  /// the tray stays responsive (ISS-451 / T-1157).
  @MainActor
  func limitHistorySizeToStoredCount(_ maxSize: Int) async {
    let target = max(0, maxSize)
    let context = Storage.shared.context
    let countDescriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
    guard var stored = try? context.fetchCount(countDescriptor), stored > target else { return }

    let ascending = Self.unpinnedTrimSortDescriptor(Defaults[.sortBy])
    var removed = 0
    var nextProgressLog = 5_000
    while stored > target {
      if Task.isCancelled { break }
      let chunk = min(stored - target, Self.trimChunkSize)
      let deleted = deleteUnpinnedChunk(ascending: ascending, limit: chunk)
      if deleted == 0 { break }
      stored -= deleted
      removed += deleted
      if removed >= nextProgressLog {
        StartupLog.logger.notice(
          "sizeTrim progress removed=\(removed, privacy: .public) remaining=\(stored, privacy: .public) target=\(target, privacy: .public)"
        )
        nextProgressLog += 5_000
      }
      await Task.yield()
    }
    if removed > 0 {
      StartupLog.logger.notice(
        "sizeTrim removed=\(removed, privacy: .public) target=\(target, privacy: .public) remaining=\(stored, privacy: .public)"
      )
    }
  }

  /// Enforces the size cap after a new item was copied. Only a handful of
  /// items above the cap is removed synchronously; anything larger is handed
  /// to `limitHistorySizeToStoredCount`.
  @MainActor
  private func limitHistorySize(to maxSize: Int) {
    let target = max(0, maxSize)
    let context = Storage.shared.context
    let countDescriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
    guard var stored = try? context.fetchCount(countDescriptor), stored > target else { return }

    let ascending = Self.unpinnedTrimSortDescriptor(Defaults[.sortBy])
    var removed = 0
    while stored > target, removed < Self.maxSynchronousTrim {
      let chunk = min(stored - target, Self.trimChunkSize)
      let deleted = deleteUnpinnedChunk(ascending: ascending, limit: chunk)
      if deleted == 0 { break }
      stored -= deleted
      removed += deleted
    }
    if removed > 0 {
      StartupLog.logger.notice(
        "sizeTrim removed=\(removed, privacy: .public) target=\(target, privacy: .public) remaining=\(stored, privacy: .public)"
      )
    }
    if stored > target {
      Task { await self.limitHistorySizeToStoredCount(target) }
    }
  }

  /// Deletes unpinned items older than the configured retention
  /// (Paste-style day/week/month/year). Pinned items never expire.
  /// Works on a storage query rather than the in-memory window so items that
  /// were never materialized expire as well (ISS-451 / T-1157).
  @MainActor
  func pruneExpiredItems(now: Date = .now) {
    let retention = Defaults[.historyRetention]
    guard let maxAge = retention.maxAge else { return }
    let cutoff = now.addingTimeInterval(-maxAge)
    let ascending = SortDescriptor(\HistoryItem.lastCopiedAt, order: .forward)

    var removed = 0
    while removed < Self.maxSynchronousTrim {
      let deleted = deleteUnpinnedChunk(cutoff: cutoff, ascending: ascending, limit: Self.trimChunkSize)
      if deleted == 0 { break }
      removed += deleted
    }
    if removed > 0 {
      StartupLog.logger.notice("retentionPrune removed=\(removed, privacy: .public)")
    }
    if hasExpiredUnpinned(cutoff: cutoff) {
      // Huge history with a very short retention: continue with yields.
      Task { await self.pruneExpiredItemsChunked(cutoff: cutoff) }
    }
  }

  private func hasExpiredUnpinned(cutoff: Date) -> Bool {
    let descriptor = FetchDescriptor<HistoryItem>(
      predicate: #Predicate<HistoryItem> { $0.pin == nil && $0.lastCopiedAt < cutoff }
    )
    return ((try? Storage.shared.context.fetchCount(descriptor)) ?? 0) > 0
  }

  @MainActor
  private func pruneExpiredItemsChunked(cutoff: Date) async {
    let ascending = SortDescriptor(\HistoryItem.lastCopiedAt, order: .forward)
    while !Task.isCancelled {
      let deleted = deleteUnpinnedChunk(cutoff: cutoff, ascending: ascending, limit: Self.trimChunkSize)
      if deleted == 0 { break }
      await Task.yield()
    }
  }

  // MARK: - Full-history index (ISS-451 / T-1157)

  /// Builds the metadata index used for full-history search in pages after
  /// the window is on screen. A private `ModelContext` per page keeps the
  /// placeholder objects out of `mainContext`.
  @MainActor
  private func startFullHistoryIndexBuild(generation: Int) {
    indexBuildTask?.cancel()
    indexBuildTask = Task { [weak self] in
      await self?.buildFullHistoryIndex(generation: generation)
    }
  }

  @MainActor
  private func buildFullHistoryIndex(generation: Int) async {
    let startedAt = Date()
    var entries: [HistoryIndexEntry] = []
    var offset = 0

    // Pages are read in storage order (no ORDER BY: sorting every 1,000-row
    // page over 50k rows is ~30x slower than one in-memory sort at the end)
    // and only metadata columns are materialized: no `contents` is faulted.
    while !Task.isCancelled {
      var descriptor = FetchDescriptor<HistoryItem>(
        predicate: #Predicate<HistoryItem> { $0.pin == nil }
      )
      descriptor.fetchOffset = offset
      descriptor.fetchLimit = Self.indexPageSize
      let pageContext = ModelContext(Storage.shared.container)
      let page = (try? pageContext.fetch(descriptor)) ?? []
      if page.isEmpty { break }
      for item in page {
        entries.append(HistoryIndexEntry(
          persistentID: item.persistentModelID,
          title: item.title,
          pin: item.pin,
          firstCopiedAt: item.firstCopiedAt,
          lastCopiedAt: item.lastCopiedAt,
          numberOfCopies: item.numberOfCopies
        ))
      }
      offset += page.count
      if page.count < Self.indexPageSize { break }
      await Task.yield()
    }

    guard !Task.isCancelled, loadGeneration == generation else { return }
    if indexDirty {
      // Items were added or removed while the index was building.
      indexDirty = false
      startFullHistoryIndexBuild(generation: generation)
      return
    }
    unpinnedIndex = sorter.sort(entries)
    indexGeneration = generation
    let indexedCount = unpinnedIndex.count
    StartupLog.logger.notice(
      "indexReady entries=\(indexedCount, privacy: .public) elapsedMs=\(Int(Date().timeIntervalSince(startedAt) * 1000), privacy: .public)"
    )
    if !searchQuery.isEmpty {
      updateSearchResults()
    }
  }

  /// Materializes the decorator for an index entry on demand (ISS-451 /
  /// T-1157). Window items and pinned items are already in the cache.
  @MainActor
  private func decorator(for entry: HistoryIndexEntry) -> HistoryItemDecorator? {
    if let cached = decoratorCache[entry.persistentID] {
      return cached
    }
    let wantedID = entry.persistentID
    var descriptor = FetchDescriptor<HistoryItem>(
      predicate: #Predicate<HistoryItem> { $0.persistentModelID == wantedID }
    )
    descriptor.fetchLimit = 1
    guard let model = try? Storage.shared.context.fetch(descriptor).first else {
      return nil
    }
    let decorator = HistoryItemDecorator(model, light: true)
    decoratorCache[entry.persistentID] = decorator
    return decorator
  }

  @MainActor
  private func insertIndexEntry(for item: HistoryItem) {
    guard item.pin == nil else { return }
    guard isFullHistoryIndexReady else {
      indexDirty = true
      return
    }
    let entry = HistoryIndexEntry(
      persistentID: item.persistentModelID,
      title: item.title,
      pin: item.pin,
      firstCopiedAt: item.firstCopiedAt,
      lastCopiedAt: item.lastCopiedAt,
      numberOfCopies: item.numberOfCopies
    )
    // Binary-search insertion in the already sorted index instead of
    // re-sorting all 50k entries on every clipboard copy (ISS-453 / T-1162;
    // T-1161 flagged the full re-sort as both slow and pointless here).
    let position = Self.insertionIndex(for: entry, in: unpinnedIndex, sortBy: Defaults[.sortBy])
    unpinnedIndex.insert(entry, at: position)
  }

  /// Index where `entry` belongs in `sorted` (descending, same comparator as
  /// `Sorter.sort(_ entries:by:)`). Pure so it can be unit-tested.
  @MainActor
  static func insertionIndex(
    for entry: HistoryIndexEntry,
    in sorted: [HistoryIndexEntry],
    sortBy: Sorter.By
  ) -> Int {
    var low = 0
    var high = sorted.count
    while low < high {
      let mid = low + (high - low) / 2
      if sortsBefore(entry, sorted[mid], by: sortBy) {
        high = mid
      } else {
        low = mid + 1
      }
    }
    return low
  }

  @MainActor
  static func sortsBefore(_ lhs: HistoryIndexEntry, _ rhs: HistoryIndexEntry, by sortBy: Sorter.By) -> Bool {
    switch sortBy {
    case .firstCopiedAt:
      return lhs.firstCopiedAt > rhs.firstCopiedAt
    case .numberOfCopies:
      return lhs.numberOfCopies > rhs.numberOfCopies
    default:
      return lhs.lastCopiedAt > rhs.lastCopiedAt
    }
  }

  /// Returns the pinned + unpinned cards tagged with the selected board,
  /// matching the whole stored history rather than only the materialized
  /// window (T-1161 defect ①: the view-side filter only looked at the last
  /// 500 cards, so an old tagged card could never be found).
  ///
  /// Membership is stored on the tag as a content fingerprint
  /// (`Pinboard.itemIDs`). Cards tagged by this build also carry a cheap
  /// anchor (`Pinboard.itemAnchors`, derived from the immutable
  /// `firstCopiedAt`), so the scan runs over the in-memory `unpinnedIndex`
  /// metadata — 50k dictionary-free string comparisons, zero content reads,
  /// no extra fetches for non-matching rows. Only matched entries are
  /// materialized (already-materialized window cards come straight from
  /// `decoratorCache`). Tags written by an older build without anchors fall
  /// back to a fingerprint scan of the materialized cards.
  @MainActor
  func taggedItems(fingerprints: Set<String>, anchors: [String: String]) -> [HistoryItemDecorator] {
    guard !fingerprints.isEmpty else { return [] }
    var seen = Set<UUID>()
    var pinnedMatches: [HistoryItemDecorator] = []
    var unpinnedMatches: [HistoryItemDecorator] = []

    func appendPinned(_ decorator: HistoryItemDecorator) {
      if seen.insert(decorator.id).inserted {
        pinnedMatches.append(decorator)
      }
    }
    func appendUnpinned(_ decorator: HistoryItemDecorator) {
      if seen.insert(decorator.id).inserted {
        unpinnedMatches.append(decorator)
      }
    }

    // Pinned items are materialized in full (few in practice).
    for decorator in allPinnedItems where fingerprints.contains(PinboardStore.fingerprint(for: decorator.item)) {
      appendPinned(decorator)
    }

    // Full history (50,730 rows in the owner's store): match the metadata
    // index by anchor; nothing is read from storage unless it matched.
    if isFullHistoryIndexReady {
      let anchorSet = Set(anchors.values)
      if !anchorSet.isEmpty {
        var materialized = 0
        for entry in unpinnedIndex where anchorSet.contains(entry.anchorKey) {
          guard materialized < Self.maxSearchResultDecorators else { break }
          guard let decorator = decorator(for: entry) else { continue }
          appendUnpinned(decorator)
          materialized += 1
        }
      }
    }

    // Legacy tags without anchors (or an index that is still being built):
    // resolve against the materialized window by content fingerprint.
    for decorator in allUnpinnedItems {
      guard seen.contains(decorator.id) == false else { continue }
      if fingerprints.contains(PinboardStore.fingerprint(for: decorator.item)) {
        appendUnpinned(decorator)
      }
    }

    switch Defaults[.pinTo] {
    case .top:
      return pinnedMatches + unpinnedMatches
    case .bottom:
      return unpinnedMatches + pinnedMatches
    }
  }

  @MainActor
  private func removeIndexEntry(for item: HistoryItem) {
    guard isFullHistoryIndexReady else {
      // A build is in flight over a snapshot that may still contain the item.
      indexDirty = true
      return
    }
    guard !unpinnedIndex.isEmpty else { return }
    let id = item.persistentModelID
    unpinnedIndex.removeAll { $0.persistentID == id }
  }

  /// The item no longer exists in storage (deleted or merged as a duplicate).
  @MainActor
  private func forgetStoredItem(_ item: HistoryItem) {
    let id = item.persistentModelID
    removeIndexEntry(for: item)
    decoratorCache.removeValue(forKey: id)
  }

  @MainActor
  private func trimDecoratorCache() {
    guard decoratorCache.count > Self.maxCachedDecorators else { return }
    var keep = Set<PersistentIdentifier>()
    for item in allUnpinnedItems { keep.insert(item.item.persistentModelID) }
    for item in allPinnedItems { keep.insert(item.item.persistentModelID) }
    for item in filteredUnpinnedItems { keep.insert(item.item.persistentModelID) }
    for item in filteredPinnedItems { keep.insert(item.item.persistentModelID) }
    decoratorCache = decoratorCache.filter { keep.contains($0.key) }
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
      forgetStoredItem(existingHistoryItem)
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
      insertIndexEntry(for: item)
    }
    decoratorCache[item.persistentModelID] = itemDecorator

    if searchQuery.isEmpty {
      updateUnpinnedShortcuts()
    } else {
      updateSearchResults()
    }
    AppState.shared.popup.needsResize = true
    // Custom rules targeting pinboards tag the card as soon as it enters
    // history; category-target rules are evaluated live by the filter.
    SmartCategoryStore.shared.applyPinboardRules(to: itemDecorator)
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

  /// Resolves the scope/count a clear would affect, for the confirmation
  /// dialog. `.all` and `.allIncludingPinned` use cheap storage counts; a
  /// category scans the stored unpinned history (the same set the clear
  /// itself scans); a tag uses its membership list minus pinned members.
  @MainActor
  func clearScope(scope: ClearScope) -> HistoryClearScope {
    let context = Storage.shared.context
    switch scope {
    case .allIncludingPinned:
      let total = (try? context.fetchCount(FetchDescriptor<HistoryItem>())) ?? 0
      return HistoryClearScope(
        scope: scope,
        scopeName: nil,
        count: total,
        pinnedPreserved: 0,
        includesPinned: true
      )
    case .all:
      let unpinned = (try? context.fetchCount(
        FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
      )) ?? 0
      let pinned = (try? context.fetchCount(
        FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin != nil })
      )) ?? 0
      return HistoryClearScope(
        scope: scope,
        scopeName: nil,
        count: unpinned,
        pinnedPreserved: pinned,
        includesPinned: false
      )
    case .pinboard(let boardID):
      guard let board = PinboardStore.shared.board(withID: boardID) else {
        return HistoryClearScope(
          scope: scope, scopeName: nil, count: 0, pinnedPreserved: 0, includesPinned: false
        )
      }
      let fingerprints = Set(board.itemIDs)
      let pinnedPreserved = allPinnedItems.filter {
        fingerprints.contains(PinboardStore.shared.fingerprint(for: $0))
      }.count
      return HistoryClearScope(
        scope: scope,
        scopeName: board.name,
        count: max(0, fingerprints.count - pinnedPreserved),
        pinnedPreserved: pinnedPreserved,
        includesPinned: false
      )
    case .category(let category):
      let store = SmartCategoryStore.shared
      if category == .pinned || category == .all {
        let pinned = allPinnedItems.count
        return HistoryClearScope(
          scope: scope,
          scopeName: store.displayTitle(for: category),
          count: 0,
          pinnedPreserved: pinned,
          includesPinned: false
        )
      }
      let pinnedPreserved = allPinnedItems.filter {
        store.matches(category: category, item: $0.item)
      }.count
      let models = (try? context.fetch(
        FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
      )) ?? []
      let count = models.reduce(0) { partial, model in
        partial + (store.matches(category: category, item: model) ? 1 : 0)
      }
      return HistoryClearScope(
        scope: scope,
        scopeName: store.displayTitle(for: category),
        count: count,
        pinnedPreserved: pinnedPreserved,
        includesPinned: false
      )
    }
  }

  /// Unified scoped clear entry point used by the footer clear action.
  /// Returns how many items were deleted.
  @MainActor
  @discardableResult
  func clear(scope: ClearScope) async -> Int {
    switch scope {
    case .allIncludingPinned:
      let total = (try? Storage.shared.context.fetchCount(FetchDescriptor<HistoryItem>())) ?? 0
      clearAll()
      return total
    case .all:
      let unpinned = (try? Storage.shared.context.fetchCount(
        FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
      )) ?? 0
      clear()
      return unpinned
    case .category(let category):
      return await clear(category: category)
    case .pinboard(let boardID):
      guard let board = PinboardStore.shared.board(withID: boardID) else { return 0 }
      return await clear(board: board)
    }
  }

  /// Deletes only the unpinned items matching a built-in category (including
  /// items matched by custom rules targeting that category) across the whole
  /// stored history. Pinned items and every other item are kept.
  /// Returns how many items were deleted.
  @MainActor
  @discardableResult
  func clear(category: CardCategory) async -> Int {
    guard category != .all, category != .pinned else { return 0 }
    let store = SmartCategoryStore.shared
    let context = Storage.shared.context
    guard let models = try? context.fetch(
      FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
    ) else { return 0 }

    var deleted = 0
    var deletedFingerprints: Set<String> = []
    var batch: [(model: HistoryItem, fingerprint: String)] = []

    for (index, model) in models.enumerated() {
      if store.matches(category: category, item: model) {
        batch.append((model: model, fingerprint: PinboardStore.fingerprint(for: model)))
        if batch.count >= Self.trimChunkSize {
          let result = deleteScopedBatch(batch)
          deleted += result.count
          deletedFingerprints.formUnion(result.fingerprints)
          batch.removeAll()
        }
      }
      if index % Self.trimChunkSize == Self.trimChunkSize - 1 {
        await Task.yield()
      }
    }
    let result = deleteScopedBatch(batch)
    deleted += result.count
    deletedFingerprints.formUnion(result.fingerprints)

    if !deletedFingerprints.isEmpty {
      PinboardStore.shared.removeFromAllBoards(fingerprints: deletedFingerprints)
    }
    if deleted > 0 {
      updateUnpinnedShortcuts()
      logger.info("Cleared category scope category=\(category.rawValue) deleted=\(deleted)")
      Task {
        AppState.shared.popup.needsResize = true
      }
    }
    return deleted
  }

  /// Deletes only the given tag's unpinned items, across the whole stored
  /// history (not just the rendered window). Pinned members and every
  /// other item are kept; the tag itself stays. Scanning hashes stored
  /// contents to match membership fingerprints, so it runs in chunks that
  /// yield instead of blocking the tray on a large history.
  /// Returns how many items were deleted.
  @MainActor
  @discardableResult
  func clear(board: Pinboard) async -> Int {
    let fingerprints = Set(board.itemIDs)
    guard !fingerprints.isEmpty else { return 0 }

    let pinnedFingerprints = Set(
      allPinnedItems.map { PinboardStore.shared.fingerprint(for: $0) }
    ).intersection(fingerprints)

    let context = Storage.shared.context
    guard let models = try? context.fetch(
      FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin == nil })
    ) else { return 0 }

    var deleted = 0
    var deletedFingerprints: Set<String> = []
    var batch: [(model: HistoryItem, fingerprint: String)] = []

    for (index, model) in models.enumerated() {
      let fingerprint = PinboardStore.fingerprint(for: model)
      if fingerprints.contains(fingerprint) {
        batch.append((model: model, fingerprint: fingerprint))
        if batch.count >= Self.trimChunkSize {
          let result = deleteScopedBatch(batch)
          deleted += result.count
          deletedFingerprints.formUnion(result.fingerprints)
          batch.removeAll()
        }
      }
      if index % Self.trimChunkSize == Self.trimChunkSize - 1 {
        await Task.yield()
      }
    }
    let result = deleteScopedBatch(batch)
    deleted += result.count
    deletedFingerprints.formUnion(result.fingerprints)

    // Deleted cards leave every tag; stale memberships of this tag
    // (items already gone) are pruned so its count stays truthful.
    PinboardStore.shared.removeFromAllBoards(fingerprints: deletedFingerprints)
    let stale = fingerprints.subtracting(deletedFingerprints).subtracting(pinnedFingerprints)
    PinboardStore.shared.remove(fingerprints: stale, fromBoard: board.id)
    if deleted > 0 {
      updateUnpinnedShortcuts()
      logger.info("Cleared pinboard scope board=\(board.name) deleted=\(deleted)")
      Task {
        AppState.shared.popup.needsResize = true
      }
    }
    return deleted
  }

  /// Deletes one chunk of a scoped clear. The pin is re-checked at delete
  /// time: an item pinned while the scan was yielding must survive.
  @MainActor
  private func deleteScopedBatch(
    _ batch: [(model: HistoryItem, fingerprint: String)]
  ) -> (count: Int, fingerprints: Set<String>) {
    let victims = batch.filter { $0.model.pin == nil }
    guard !victims.isEmpty else { return (count: 0, fingerprints: []) }
    let context = Storage.shared.context
    let ids = Set(victims.map { $0.model.persistentModelID })
    for decorator in allUnpinnedItems where ids.contains(decorator.item.persistentModelID) {
      cleanup(decorator)
    }
    for victim in victims {
      deleteFromStorage(victim.model)
    }
    context.processPendingChanges()
    try? context.save()
    sessionLog.removeValues { ids.contains($0.persistentModelID) }
    forgetInMemory(ids: ids)
    return (count: victims.count, fingerprints: Set(victims.map { $0.fingerprint }))
  }

  @MainActor
  func clear() {
    // Tag memberships of the deleted unpinned items go with them; pinned
    // items (and their memberships) are preserved by the default clear.
    let pinnedModels = (try? Storage.shared.context.fetch(
      FetchDescriptor<HistoryItem>(predicate: #Predicate<HistoryItem> { $0.pin != nil })
    )) ?? []
    let pinnedFingerprints = Set(pinnedModels.map { PinboardStore.fingerprint(for: $0) })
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
    unpinnedIndex.removeAll()
    decoratorCache.removeAll()
    PinboardStore.shared.retainOnly(fingerprints: pinnedFingerprints)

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
    unpinnedIndex.removeAll()
    decoratorCache.removeAll()
    PinboardStore.shared.retainOnly(fingerprints: [])

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func delete(_ item: HistoryItemDecorator?) {
    guard let item else { return }

    // Single-card delete also drops the card's tag memberships.
    let fingerprint = PinboardStore.shared.fingerprint(for: item)
    cleanup(item)
    withLogging("Removing history item") {
      deleteFromStorage(item.item)
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
    }
    forgetStoredItem(item.item)

    pinManager.remove(item)
    allUnpinnedItems.removeAll { $0 == item }
    filteredPinnedItems.removeAll { $0 == item }
    filteredUnpinnedItems.removeAll { $0 == item }
    sessionLog.removeValues { $0 == item.item }
    PinboardStore.shared.removeFromAllBoards(fingerprint: fingerprint)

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
      insertIndexEntry(for: item.item)
    } else {
      allUnpinnedItems.removeAll { $0 == item }
      removeIndexEntry(for: item.item)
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
      removeIndexEntry(for: item)
    }
    updateShortcuts()
  }

  @MainActor
  private func findSimilarItem(_ item: HistoryItem) -> HistoryItem? {
    // Same title is required for `supersedes` to be true for text items (the
    // title is derived from the content) and keeps the duplicate scan from
    // faulting the `contents` of every loaded card on each copy (ISS-451 /
    // T-1157). Image items whose title is still empty are compared as before.
    if let duplicate = firstStoredItem(where: {
      $0.item != item && ($0.item.title == item.title || $0.item.title.isEmpty || item.title.isEmpty)
        && $0.item.supersedes(item)
    }) {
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
    } else if isFullHistoryIndexReady {
      // Full history: match the lightweight index built by load(), then
      // materialize decorators only for the matches that can be shown
      // (ISS-451 / T-1157).
      filteredUnpinnedItems = filteredUnpinnedFromIndex(
        from: search.match(
          string: searchQuery,
          titles: cachedIndexTitles(),
          limit: Self.maxSearchResultDecorators
        )
      )
    } else {
      // Index still building (first seconds after launch): search whatever is
      // materialized in the window so far.
      filteredUnpinnedItems = filteredItems(
        from: search.search(string: searchQuery, within: allUnpinnedItems)
      )
    }

    updateUnpinnedShortcuts()
  }

  private func cachedIndexTitles() -> [String] {
    if indexTitlesCacheVersion != indexVersion {
      indexTitlesCache = unpinnedIndex.map(\.title)
      indexTitlesCacheVersion = indexVersion
    }
    return indexTitlesCache
  }

  /// Maps full-history index matches to decorators, capped at
  /// `maxSearchResultDecorators`. Highlighting stays lazy past the first
  /// screenful, like `filteredItems(from:)`.
  private func filteredUnpinnedFromIndex(from matches: [Search.TitleMatch]) -> [HistoryItemDecorator] {
    let shown = matches.prefix(Self.maxSearchResultDecorators)
    var items: [HistoryItemDecorator] = []
    items.reserveCapacity(shown.count)

    for (position, match) in shown.enumerated() {
      guard unpinnedIndex.indices.contains(match.index) else { continue }
      let entry = unpinnedIndex[match.index]
      guard let item = decorator(for: entry) else { continue }
      if position < CardStripState.initialRenderCount {
        item.clearDeferredHighlight()
        item.highlight(searchQuery, match.ranges)
      } else {
        item.deferHighlight(searchQuery, ranges: match.ranges)
        deferredHighlightItems.append(item)
      }
      items.append(item)
    }

    if matches.count > items.count {
      StartupLog.logger.notice(
        "search matched=\(matches.count, privacy: .public) materialized=\(items.count, privacy: .public) reason=result-limit"
      )
    }
    trimDecoratorCache()
    return items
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
