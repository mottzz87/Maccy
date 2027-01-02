import AppKit
import Testing
import Defaults
import SwiftData
@testable import Maccy

extension SharedStateTests {
  @MainActor
  final class HistoryTests { // swiftlint:disable:this type_body_length
    let savedSize = Defaults[.size]
    let savedSortBy = Defaults[.sortBy]
    let savedPinOrder = Defaults[.pinOrder]
    let savedPinTo = Defaults[.pinTo]
    let history = History.shared

    init() {
      History.shared.clearAll()
      Defaults[.size] = 10
      Defaults[.sortBy] = .firstCopiedAt
      Defaults[.pinOrder] = PinOrder()
      Defaults[.pinTo] = .bottom
    }

    deinit {
      Defaults[.size] = savedSize
      Defaults[.sortBy] = savedSortBy
      Defaults[.pinOrder] = savedPinOrder
      Defaults[.pinTo] = savedPinTo
    }

    @Test("Default is empty")
    func defaultIsEmpty() {
      #expect(history.items.toArray() == [])
    }

    @Test("Adding")
    func adding() {
      let first = history.add(historyItem("foo"))
      let second = history.add(historyItem("bar"))
      #expect(history.items.toArray() == [second, first])
    }

    @Test("Adding persisted duplicate")
    func addingPersistedDuplicate() throws {
      let first = historyItem("foo")
      first.title = "xyz"
      first.application = "iTerm.app"
      history.add(first)
      first.pin = "f"

      let third = historyItem("foo")
      third.application = "Xcode.app"
      let transferredContents = first.contents
      let merged = history.add(third)

      #expect(history.items.toArray() == [merged])
      #expect(Set(merged.item.contents) == Set(transferredContents))
      #expect(merged.item.lastCopiedAt > merged.item.firstCopiedAt)
      #expect(merged.item.numberOfCopies == 2)
      #expect(merged.item.pin == "f")
      #expect(merged.item.title == "xyz")
      #expect(merged.item.application == "iTerm.app")
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Adding unsaved duplicate")
    @available(macOS 15.0, *)
    func addingUnsavedDuplicate() throws {
      let first = historyItem("foo")
      first.title = "xyz"
      first.application = "iTerm.app"
      history.add(first)
      first.pin = "f"

      let second = historyItem("foo", persisted: false)
      second.application = "Xcode.app"
      let transferredContents = first.contents
      let merged = history.add(second)

      #expect(history.items.toArray() == [merged])
      #expect(Set(merged.item.contents) == Set(transferredContents))
      #expect(merged.item.lastCopiedAt > merged.item.firstCopiedAt)
      #expect(merged.item.numberOfCopies == 2)
      #expect(merged.item.pin == "f")
      #expect(merged.item.title == "xyz")
      #expect(merged.item.application == "iTerm.app")
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Adding item that is superseded by existing")
    func addingItemThatIsSupersededByExisting() throws {
      let firstContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.rtf.rawValue,
          value: "two".data(using: .utf8)!
        )
      ]
      let firstItem = HistoryItem()
      Storage.shared.context.insert(firstItem)
      firstItem.application = "Maccy.app"
      firstItem.contents = firstContents
      firstItem.title = firstItem.generateTitle()
      history.add(firstItem)

      let secondContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        )
      ]
      let secondItem = HistoryItem()
      Storage.shared.context.insert(secondItem)
      secondItem.application = "Maccy.app"
      secondItem.contents = secondContents
      secondItem.title = secondItem.generateTitle()
      let second = history.add(secondItem)

      #expect(history.items.toArray() == [second])
      #expect(Set(history.items[0].item.contents) == Set(firstContents))
      try assertStorageCounts(items: 1, contents: firstContents.count)
    }

    @Test("Adding item with different modified type")
    func addingItemWithDifferentModifiedType() {
      let firstContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.modified.rawValue,
          value: "1".data(using: .utf8)!
        )
      ]
      let firstItem = HistoryItem()
      Storage.shared.context.insert(firstItem)
      firstItem.contents = firstContents
      history.add(firstItem)

      let secondContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.modified.rawValue,
          value: "2".data(using: .utf8)!
        )
      ]
      let secondItem = HistoryItem()
      Storage.shared.context.insert(secondItem)
      secondItem.contents = secondContents
      let second = history.add(secondItem)

      #expect(history.items.toArray() == [second])
      #expect(Set(history.items[0].item.contents) == Set(firstContents))
    }

    @Test("Adding item from Maccy")
    func addingItemFromMaccy() {
      let firstContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)
        )
      ]
      let first = HistoryItem()
      Storage.shared.context.insert(first)
      first.application = "Xcode.app"
      first.contents = firstContents
      history.add(first)

      let secondContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.fromMaccy.rawValue,
          value: "".data(using: .utf8)
        )
      ]
      let second = HistoryItem()
      Storage.shared.context.insert(second)
      second.application = "Maccy.app"
      second.contents = secondContents
      let secondDecorator = history.add(second)

      #expect(history.items.toArray() == [secondDecorator])
      #expect(history.items[0].item.application == "Xcode.app")
      #expect(Set(history.items[0].item.contents) == Set(firstContents))
    }

    @Test("Modified after copying")
    func modifiedAfterCopying() {
      history.add(historyItem("foo"))

      let modifiedItem = historyItem("bar")
      modifiedItem.contents.append(HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: String(Clipboard.shared.changeCount).data(using: .utf8)
      ))
      let modifiedItemDecorator = history.add(modifiedItem)

      #expect(history.items.toArray() == [modifiedItemDecorator])
      #expect(history.items[0].text == "bar")
    }

    @Test("Clearing unpinned")
    func clearingUnpinned() throws {
      let pinned = history.add(historyItem("foo"))
      history.togglePin(pinned)
      history.add(historyItem("bar"))
      let orphan = HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "orphan".data(using: .utf8)
      )
      Storage.shared.context.insert(orphan)
      try Storage.shared.context.save()

      history.clear()

      #expect(history.items.toArray() == [pinned])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Clearing all")
    func clearingAll() throws {
      history.add(historyItem("foo"))
      let pinned = history.add(historyItem("bar"))
      history.togglePin(pinned)
      Storage.shared.context.insert(HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "orphan".data(using: .utf8)
      ))
      try Storage.shared.context.save()

      history.clearAll()

      #expect(history.items.toArray() == [])
      try assertStorageCounts(items: 0, contents: 0)
    }

    @Test("Clearing a tag scope keeps pinned and untagged items")
    func clearingBoardScope() async throws {
      let store = PinboardStore.shared
      let board = try #require(store.addBoard(name: "T1163 scope", color: .red))
      defer { store.deleteBoard(id: board.id) }

      let tagged = history.add(historyItem("tagged"))
      let untagged = history.add(historyItem("untagged"))
      let pinned = history.add(historyItem("pinned-tagged"))
      history.togglePin(pinned)
      store.assign(fingerprint: store.fingerprint(for: tagged), toBoard: board.id)
      store.assign(fingerprint: store.fingerprint(for: pinned), toBoard: board.id)
      let current = try #require(store.board(withID: board.id))

      // Confirmation scope: only the unpinned tagged item is counted,
      // the pinned member is reported as preserved.
      let scope = history.clearScope(scope: .pinboard(board.id))
      #expect(scope.scopeName == "T1163 scope")
      #expect(scope.count == 1)
      #expect(scope.pinnedPreserved == 1)
      #expect(!scope.includesPinned)

      let deleted = await history.clear(board: current)
      #expect(deleted == 1)
      #expect(history.items.toArray() == [untagged, pinned])
      try assertStorageCounts(items: 2, contents: 2)
      // The pinned member keeps its membership; the deleted card's is gone.
      #expect(store.board(withID: board.id)?.itemIDs == [store.fingerprint(for: pinned)])
    }

    @Test("Clear scope counts for default and clear-all")
    func clearScopeCounts() {
      history.add(historyItem("foo"))
      history.add(historyItem("bar"))
      let pinned = history.add(historyItem("baz"))
      history.togglePin(pinned)

      let scope = history.clearScope(scope: .all)
      #expect(scope.scopeName == nil)
      #expect(scope.count == 2)
      #expect(scope.pinnedPreserved == 1)

      let all = history.clearScope(scope: .allIncludingPinned)
      #expect(all.count == 3)
      #expect(all.pinnedPreserved == 0)
      #expect(all.includesPinned)
    }

    @Test("Deleting a single card drops its tag memberships")
    func deleteDropsMembership() throws {
      let store = PinboardStore.shared
      let board = try #require(store.addBoard(name: "T1163 single", color: .blue))
      defer { store.deleteBoard(id: board.id) }

      let foo = history.add(historyItem("foo"))
      let bar = history.add(historyItem("bar"))
      store.assign(fingerprint: store.fingerprint(for: foo), toBoard: board.id)
      store.assign(fingerprint: store.fingerprint(for: bar), toBoard: board.id)

      history.delete(foo)

      #expect(history.items.toArray() == [bar])
      #expect(store.board(withID: board.id)?.itemIDs == [store.fingerprint(for: bar)])
    }

    @Test("Max size")
    func maxSize() throws {
      var items: [HistoryItemDecorator] = []
      for index in 0...10 {
        items.append(history.add(historyItem(String(index))))
      }

      #expect(history.items.count == 10)
      #expect(history.items.contains(items[10]))
      #expect(!history.items.contains(items[0]))
      try assertStorageCounts(items: 10, contents: 10)
    }

    @Test("Max size ignores pinned")
    func maxSizeIgnoresPinned() {
      var items: [HistoryItemDecorator] = []

      let item = history.add(historyItem("0"))
      items.append(item)
      history.togglePin(item)

      for index in 1...11 {
        items.append(history.add(historyItem(String(index))))
      }

      #expect(history.items.count == 11)
      #expect(history.items.contains(items[10]))
      #expect(history.items.contains(items[0]))
      #expect(!history.items.contains(items[1]))
    }

    @Test("Pinning updates pin order")
    func pinningUpdatesPinOrder() {
      let item = history.add(historyItem("foo"))
      history.togglePin(item)

      #expect(history.pinnedItems == [item])
      #expect(Defaults[.pinOrder].pins == [item.item.pin].compactMap { $0 })
    }

    @Test("Pins without a free key get no shortcuts")
    func noShortcutsForPinWithoutKey() {
      #expect(KeyShortcut.create(character: "").isEmpty)
      #expect(KeyShortcut.create(character: "b").count == 3)
    }

    @Test("Pinning after all shortcuts are assigned")
    func pinningAfterAllShortcutsAreAssigned() async throws {
      let supportedPins = HistoryItem.supportedPins
      for index in 0..<supportedPins.count {
        let item = history.add(historyItem("keyed \(index)"))
        history.togglePin(item)
      }

      #expect(history.availablePins.isEmpty)
      #expect(Set(history.pinnedItems.compactMap(\.item.pin)) == supportedPins)

      let first = history.add(historyItem("first without shortcut"))
      history.togglePin(first)
      let second = history.add(historyItem("second without shortcut"))
      history.togglePin(second)

      #expect(first.item.pin == "")
      #expect(second.item.pin == "")
      #expect(history.pinnedItems.suffix(2) == [first, second])
      #expect(history.unpinnedItems.isEmpty)

      for index in 0...Defaults[.size] {
        history.add(historyItem("unpinned \(index)"))
      }

      let expectedCount = supportedPins.count + 2
      #expect(history.pinnedItems.count == expectedCount)
      try assertStorageCounts(
        items: expectedCount + Defaults[.size],
        contents: expectedCount + Defaults[.size]
      )

      try await history.load()
      #expect(history.pinnedItems.count == expectedCount)
      #expect(
        Set(history.pinnedItems.filter { $0.item.pin == "" }.map(\.title)) ==
        ["first without shortcut", "second without shortcut"]
      )
    }

    @Test("Unpinning updates pin order")
    func unpinningUpdatesPinOrder() {
      let item = history.add(historyItem("foo"))
      history.togglePin(item)
      history.togglePin(item)

      #expect(history.pinnedItems == [])
      #expect(Defaults[.pinOrder].pins == [])
    }

    @Test("Moving pins updates pin order")
    func movingPinsUpdatesPinOrder() {
      let first = history.add(historyItem("foo"))
      let second = history.add(historyItem("bar"))
      history.togglePin(first)
      history.togglePin(second)

      history.movePin(from: IndexSet(integer: 0), to: 2)

      #expect(history.pinnedItems == [second, first])
      #expect(Defaults[.pinOrder].pins == [second.item.pin, first.item.pin].compactMap { $0 })
    }

    @Test("Max size is changed")
    func maxSizeIsChanged() {
      var items: [HistoryItemDecorator] = []
      for index in 0...10 {
        items.append(history.add(historyItem(String(index))))
      }
      Defaults[.size] = 5
      history.add(historyItem("11"))

      #expect(history.items.count == 5)
      #expect(history.items.contains(items[10]))
      #expect(!history.items.contains(items[5]))
    }

    @Test("Only most recent items are rendered, search covers full history")
    func renderLimitWithFullSearch() async throws {
      let savedSearchMode = Defaults[.searchMode]
      Defaults[.searchMode] = .exact
      defer { Defaults[.searchMode] = savedSearchMode }

      let total = History.maxRenderedUnpinnedItems + 5
      Defaults[.size] = total + 10
      var oldest: HistoryItemDecorator?
      var newest: HistoryItemDecorator?
      for index in 0..<total {
        let item = historyItem(index == 0 ? "needle-oldest" : "item-\(index)")
        item.firstCopiedAt = Date(timeIntervalSince1970: TimeInterval(index))
        item.lastCopiedAt = item.firstCopiedAt
        let decorator = history.add(item)
        if index == 0 { oldest = decorator }
        newest = decorator
      }

      // Default (no search): only the most recent items are rendered /
      // navigable, but the full history is still addressable.
      #expect(history.unpinnedItems.count == History.maxRenderedUnpinnedItems)
      #expect(history.items.count == History.maxRenderedUnpinnedItems)
      #expect(history.unpinnedItems.first == newest)
      #expect(!history.unpinnedItems.contains(oldest!))
      #expect(history.itemsWithoutRenderLimit.count == total)
      #expect(history.itemsWithoutRenderLimit.contains(oldest!))

      // Search filters the full history, including items beyond the cap.
      history.searchQuery = "needle-oldest"
      try await Task.sleep(for: .milliseconds(500))
      #expect(history.unpinnedItems == [oldest!])

      history.searchQuery = ""
      try await Task.sleep(for: .milliseconds(500))
      #expect(history.unpinnedItems.count == History.maxRenderedUnpinnedItems)
    }

    @Test("Displayed items limit is configurable (20...100000) and search covers full history")
    func configurableDisplayLimit() async throws {
      let savedSearchMode = Defaults[.searchMode]
      let savedDisplayLimit = Defaults[.maxDisplayedItems]
      Defaults[.searchMode] = .exact
      Defaults[.maxDisplayedItems] = 20
      defer {
        Defaults[.searchMode] = savedSearchMode
        Defaults[.maxDisplayedItems] = savedDisplayLimit
      }
      Defaults[.size] = 100

      var oldest: HistoryItemDecorator?
      for index in 0..<30 {
        let item = historyItem(index == 0 ? "needle-limit" : "limit-\(index)")
        item.firstCopiedAt = Date(timeIntervalSince1970: TimeInterval(index))
        item.lastCopiedAt = item.firstCopiedAt
        let decorator = history.add(item)
        if index == 0 { oldest = decorator }
      }

      #expect(history.unpinnedItems.count == 20)
      #expect(!history.unpinnedItems.contains(oldest!))
      #expect(history.itemsWithoutRenderLimit.contains(oldest!))

      history.searchQuery = "needle-limit"
      try await Task.sleep(for: .milliseconds(500))
      #expect(history.unpinnedItems == [oldest!])

      history.searchQuery = ""
      try await Task.sleep(for: .milliseconds(500))
      #expect(history.unpinnedItems.count == 20)

      // Bounds are clamped to 20...100000.
      #expect(History.effectiveDisplayedItems(1) == History.minDisplayedItems)
      #expect(History.effectiveDisplayedItems(20) == 20)
      #expect(History.effectiveDisplayedItems(500) == 500)
      #expect(History.effectiveDisplayedItems(100_000) == 100_000)
      #expect(History.effectiveDisplayedItems(999_999) == History.maxDisplayedItemsLimit)
      #expect(History.maxDisplayedItemsLimit == 100_000)
    }

    @Test("Incremental render window starts at 100 and grows by 20")
    func incrementalRenderWindow() {
      let state = CardStripState()
      let items = (0..<250).map { index in
        historyItem("card-\(index)", persisted: false)
      }
      let decorators = items.map { HistoryItemDecorator($0) }

      state.updateVisible(items: decorators, windowKey: "all||0|500")
      #expect(state.visibleCount == 250)
      #expect(state.renderedCount == CardStripState.initialRenderCount)
      #expect(state.renderedCount == 100)

      // Not near the end yet: window stays at 100.
      state.loadMoreIfNeeded(currentIndex: 50, total: 250)
      #expect(state.renderedCount == 100)

      // Scrolling close to the rendered end appends 20 cards.
      state.loadMoreIfNeeded(currentIndex: 94, total: 250)
      #expect(state.renderedCount == 120)
      state.loadMoreIfNeeded(currentIndex: 100, total: 250)
      #expect(state.renderedCount == 120)
      state.loadMoreIfNeeded(currentIndex: 114, total: 250)
      #expect(state.renderedCount == 140)

      // Never exceeds the candidate count.
      state.loadMoreIfNeeded(currentIndex: 240, total: 250)
      #expect(state.renderedCount == 250)
      state.loadMoreIfNeeded(currentIndex: 249, total: 250)
      #expect(state.renderedCount == 250)

      // Changing the window key (query / category / reload) resets to 100.
      state.updateVisible(items: decorators, windowKey: "all|query|0|500")
      #expect(state.renderedCount == 100)

      // Reopening the popup resets to 100 as well.
      state.loadMoreIfNeeded(currentIndex: 94, total: 250)
      #expect(state.renderedCount == 120)
      state.resetRenderWindow()
      #expect(state.renderedCount == 100)

      // Keyboard navigation past the window expands it to include the target.
      state.ensureRendered(through: 130)
      #expect(state.renderedCount > 130)
      #expect(state.renderedCount <= 250)
      state.ensureRendered(through: 10)
      #expect(state.renderedCount > 130)
    }

    @Test("Incremental window never exceeds a short result list")
    func shortResultWindow() {
      let state = CardStripState()
      let decorators = (0..<40).map { index in
        HistoryItemDecorator(historyItem("short-\(index)", persisted: false))
      }
      state.updateVisible(items: decorators, windowKey: "all|q|0|500")
      #expect(state.visibleCount == 40)
      #expect(state.renderedCount == 40)
      state.loadMoreIfNeeded(currentIndex: 39, total: 40)
      #expect(state.renderedCount == 40)
      state.resetRenderWindow()
      #expect(state.renderedCount == 40)
    }

    @Test("Re-adding bottom-most pinned item at full capacity")
    func readdingBottomMostPinnedItemAtFullCapacity() {
      // Regression test for a crash when re-copying (invoking) the bottom-most
      // pinned item while history is at full capacity and pins are sorted to the
      // bottom. The stale insert index used to trap with an out-of-bounds insert.
      // Issue link: https://github.com/p0deje/Maccy/issues/1466
      // `pinTo` is restored to its default value(.top) in `deinit`.
      Defaults[.pinTo] = .bottom

      // Pin an item; `history.togglePin` re-sorts `all`, so with `.bottom` the
      // pinned item ends up as the last element.
      let pinned = history.add(historyItem("pinned"))
      history.togglePin(pinned)

      // Fill unpinned history to full capacity.
      for index in 0..<Defaults[.size] {
        history.add(historyItem(String(index)))
      }

      #expect(history.items.last == pinned)

      // Re-copy the pinned item. It is detected as a duplicate, removed and
      // re-inserted while `limitHistorySize` trims an exceeding unpinned item.
      // Before the fix this inserted at a stale, out-of-bounds index and crashed.
      let readded = history.add(historyItem("pinned"))

      #expect(history.items.contains(readded))
      #expect(history.items.filter(\.isPinned).count == 1)
    }

    @Test("Removing")
    func removing() throws {
      let foo = history.add(historyItem("foo"))
      let bar = history.add(historyItem("bar"))
      history.delete(foo)
      #expect(history.items.toArray() == [bar])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Cleaning up orphaned contents")
    func cleaningUpOrphanedContents() throws {
      let live = history.add(historyItem("live"))
      let liveContent = live.item.contents[0]
      for value in ["orphan-1", "orphan-2"] {
        Storage.shared.context.insert(HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value.data(using: .utf8)
        ))
      }
      try Storage.shared.context.save()

      #expect(try Storage.shared.cleanupOrphanedContents() == 2)
      #expect(try Storage.shared.cleanupOrphanedContents() == 0)
      #expect(live.item.contents == [liveContent])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Removing unpersistable contents")
    func removingUnpersistableContents() throws {
      let live = history.add(historyItem("live"))
      live.item.contents.append(HistoryItemContent(
        type: NSPasteboard.PasteboardType.safariWebArchve.rawValue,
        value: Data(repeating: 0x61, count: 1024)
      ))
      try Storage.shared.context.save()

      #expect(try Storage.shared.removeUnpersistableContents() == 1)
      #expect(try Storage.shared.removeUnpersistableContents() == 0)
      #expect(live.item.contents.map(\.type) == [NSPasteboard.PasteboardType.string.rawValue])
      try assertStorageCounts(items: 1, contents: 1)
    }

    private func assertStorageCounts(
      items: Int,
      contents: Int,
      orphaned: Int = 0,
      fileID: String = #fileID,
      filePath: String = #filePath,
      line: Int = #line,
      column: Int = #column
    ) throws {
      let sourceLocation = SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
      let context = Storage.shared.context
      context.processPendingChanges()
      try context.save()
      #expect(
        try context.fetchCount(FetchDescriptor<HistoryItem>()) == items,
        sourceLocation: sourceLocation
      )
      #expect(
        try context.fetchCount(FetchDescriptor<HistoryItemContent>()) == contents,
        sourceLocation: sourceLocation
      )
      #expect(
        try context.fetchCount(FetchDescriptor<HistoryItemContent>(
          predicate: #Predicate { $0.item == nil }
        )) == orphaned,
        sourceLocation: sourceLocation
      )
    }

    @Test("Retention slider mapping and expiry")
    func retentionExpiry() {
      #expect(HistoryRetention.allCases.map(\.sliderIndex) == [0, 1, 2, 3, 4])
      #expect(HistoryRetention.fromSliderIndex(0) == .day)
      #expect(HistoryRetention.fromSliderIndex(4) == .unlimited)
      #expect(HistoryRetention.fromSliderIndex(99) == .unlimited)
      #expect(HistoryRetention.fromSliderIndex(-1) == .day)

      let now = Date.now
      #expect(HistoryRetention.day.isExpired(lastCopiedAt: now.addingTimeInterval(-25 * 60 * 60), now: now))
      #expect(!HistoryRetention.day.isExpired(lastCopiedAt: now.addingTimeInterval(-23 * 60 * 60), now: now))
      #expect(!HistoryRetention.week.isExpired(lastCopiedAt: now.addingTimeInterval(-6 * 24 * 60 * 60), now: now))
      #expect(!HistoryRetention.unlimited.isExpired(lastCopiedAt: .distantPast, now: now))
    }

    @Test("Pruning expired items keeps pinned and fresh items")
    func pruneExpiredItems() {
      let savedRetention = Defaults[.historyRetention]
      defer { Defaults[.historyRetention] = savedRetention }
      Defaults[.historyRetention] = .unlimited

      let old = historyItem("old")
      old.lastCopiedAt = Date.now.addingTimeInterval(-2 * 24 * 60 * 60)
      history.add(old)

      let pinnedOld = historyItem("pinned-old")
      pinnedOld.lastCopiedAt = Date.now.addingTimeInterval(-2 * 24 * 60 * 60)
      let pinnedDecorator = history.add(pinnedOld)
      history.togglePin(pinnedDecorator)

      let fresh = history.add(historyItem("fresh"))

      Defaults[.historyRetention] = .day
      history.pruneExpiredItems()

      #expect(history.items.toArray() == [fresh, pinnedDecorator])
    }

    @Test("Quick Paste and plain text modifiers are configurable")
    func configurableModifiers() {
      let savedPasteByDefault = Defaults[.pasteByDefault]
      let savedRemoveFormatting = Defaults[.removeFormattingByDefault]
      let savedQuickPaste = Defaults[.quickPasteModifier]
      let savedPlainText = Defaults[.plainTextModifier]
      defer {
        Defaults[.pasteByDefault] = savedPasteByDefault
        Defaults[.removeFormattingByDefault] = savedRemoveFormatting
        Defaults[.quickPasteModifier] = savedQuickPaste
        Defaults[.plainTextModifier] = savedPlainText
      }
      Defaults[.pasteByDefault] = false
      Defaults[.removeFormattingByDefault] = false

      // Defaults preserve the original mapping.
      Defaults[.quickPasteModifier] = .command
      Defaults[.plainTextModifier] = .shift
      #expect(HistoryItemAction([.command]) == .copy)
      #expect(HistoryItemAction([.option]) == .paste)
      #expect(HistoryItemAction([.option, .shift]) == .pasteWithoutFormatting)
      #expect(HistoryItemAction.copy.modifierFlags == [.command])
      #expect(HistoryItemAction.pasteWithoutFormatting.modifierFlags == [.option, .shift])

      // Swapping Quick Paste to Option swaps copy/paste bases.
      Defaults[.quickPasteModifier] = .option
      #expect(HistoryItemAction([.option]) == .copy)
      #expect(HistoryItemAction([.command]) == .paste)
      #expect(HistoryItemAction([.command, .shift]) == .pasteWithoutFormatting)

      // Plain text modifier can be Control instead of Shift.
      Defaults[.quickPasteModifier] = .command
      Defaults[.plainTextModifier] = .control
      #expect(HistoryItemAction([.option, .control]) == .pasteWithoutFormatting)
      #expect(HistoryItemAction([.option, .shift]) == .unknown)
    }

    @Test("Every selection path (click, double-click, Return) resolves to the same auto-paste action")
    func unifiedSelectionAction() {
      let savedPasteByDefault = Defaults[.pasteByDefault]
      let savedRemoveFormatting = Defaults[.removeFormattingByDefault]
      let savedQuickPaste = Defaults[.quickPasteModifier]
      let savedPlainText = Defaults[.plainTextModifier]
      defer {
        Defaults[.pasteByDefault] = savedPasteByDefault
        Defaults[.removeFormattingByDefault] = savedRemoveFormatting
        Defaults[.quickPasteModifier] = savedQuickPaste
        Defaults[.plainTextModifier] = savedPlainText
      }
      Defaults[.pasteByDefault] = true
      Defaults[.removeFormattingByDefault] = false
      Defaults[.quickPasteModifier] = .command
      Defaults[.plainTextModifier] = .shift

      // Plain click, double-click, Return and Quick Paste (no modifier) paste.
      #expect(History.resolveSelectionAction(for: []) == .copyAndPaste)
      // Option is the explicit "copy only" modifier.
      #expect(History.resolveSelectionAction(for: [.option]) == .copyOnly)
      // Command pastes, Command+Shift strips formatting.
      #expect(History.resolveSelectionAction(for: [.command]) == .copyAndPaste)
      #expect(History.resolveSelectionAction(for: [.command, .shift]) == .copyAndPasteWithoutFormatting)
      // Unknown combinations are ignored.
      #expect(History.resolveSelectionAction(for: [.option, .shift]) == nil)

      // "Paste without formatting" by default keeps pasting plain selections.
      Defaults[.removeFormattingByDefault] = true
      #expect(History.resolveSelectionAction(for: []) == .copyAndPasteWithoutFormatting)

      // Turning "Paste automatically" off applies to every plain selection alike.
      Defaults[.removeFormattingByDefault] = false
      Defaults[.pasteByDefault] = false
      #expect(History.resolveSelectionAction(for: []) == .copyOnly)
      #expect(History.resolveSelectionAction(for: [.option]) == .copyAndPaste)
      #expect(History.resolveSelectionAction(for: [.command]) == .copyOnly)
    }

    // ISS-445 / T-1150: focus ownership rules for the tray dock.
    @Test("Tray focus policy never treats Maccy itself as a paste target")
    func trayFocusPolicyTarget() {
      let own: pid_t = 100
      #expect(!TrayFocusPolicy.isUsableTarget(frontmostPID: own, ownPID: own))
      #expect(!TrayFocusPolicy.isUsableTarget(frontmostPID: nil, ownPID: own))
      #expect(TrayFocusPolicy.isUsableTarget(frontmostPID: 200, ownPID: own))
    }

    @Test("Tray focus policy never requests key on open and keeps a settle delay before Cmd+V")
    func trayFocusPolicyTiming() {
      #expect(!TrayFocusPolicy.requestsKeyOnOpen)
      #expect(!TrayFocusPolicy.canBecomeMain)
      #expect((35...50).contains(TrayFocusPolicy.focusSettleMilliseconds))
      #expect(TrayFocusPolicy.restoreTimeoutMilliseconds == 500)
      #expect(TrayFocusPolicy.restorePollIntervalMilliseconds > 0)
      // Above the same-frame 35 ms wait the pre-T-1150 code used, but no
      // longer a perceptible beat (ISS-480 / T-1245).
      #expect(TrayFocusPolicy.focusSettleMilliseconds > 35)
      #expect(TrayFocusPolicy.restorePollIntervalMilliseconds <= 5)
    }

    @Test("Tray focus policy restores activation only when the target is not frontmost")
    func trayFocusPolicyNeedsActivation() {
      #expect(!TrayFocusPolicy.needsActivation(targetPID: 200, frontmostPID: 200))
      #expect(TrayFocusPolicy.needsActivation(targetPID: 200, frontmostPID: 100))
      #expect(TrayFocusPolicy.needsActivation(targetPID: 200, frontmostPID: nil))
      #expect(!TrayFocusPolicy.needsActivation(targetPID: nil, frontmostPID: 200))
    }

    @Test("Tray focus policy aborts Cmd+V instead of pasting into Maccy or the wrong app")
    func trayFocusPolicyAbortReason() {
      let own: pid_t = 100
      #expect(TrayFocusPolicy.abortReason(frontmostPID: own, ownPID: own, targetPID: 200) == "frontmostIsMaccy")
      #expect(TrayFocusPolicy.abortReason(frontmostPID: own, ownPID: own, targetPID: nil) == "frontmostIsMaccy")
      #expect(TrayFocusPolicy.abortReason(frontmostPID: 300, ownPID: own, targetPID: 200) == "targetNotFrontmost")
      #expect(TrayFocusPolicy.abortReason(frontmostPID: nil, ownPID: own, targetPID: 200) == "noFrontmostApplication")
      #expect(TrayFocusPolicy.abortReason(frontmostPID: 200, ownPID: own, targetPID: 200) == nil)
      // Unknown target (e.g. PasteStack path): any non-Maccy app is acceptable.
      #expect(TrayFocusPolicy.abortReason(frontmostPID: 200, ownPID: own, targetPID: nil) == nil)
    }

    @Test("Tag filter covers the full history, not only the materialized window")
    func tagFilterCoversFullHistory() async throws {
      let total = History.maxRenderedUnpinnedItems + 5
      Defaults[.size] = total + 10
      var oldest: HistoryItemDecorator?
      for index in 0..<total {
        let item = historyItem(index == 0 ? "tagged-oldest" : "tag-item-\(index)")
        item.firstCopiedAt = Date(timeIntervalSince1970: TimeInterval(index))
        item.lastCopiedAt = item.firstCopiedAt
        let decorator = history.add(item)
        if index == 0 { oldest = decorator }
      }

      // The oldest card is outside the 500-card startup window (T-1161 defect ①).
      #expect(history.unpinnedItems.count == History.maxRenderedUnpinnedItems)
      #expect(!history.unpinnedItems.contains(oldest!))

      // load() rebuilds the window and starts the background full-history index.
      try await history.load()
      for _ in 0..<200 where !history.isFullHistoryIndexReady {
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(history.isFullHistoryIndexReady)

      let fingerprint = PinboardStore.fingerprint(for: oldest!.item)
      let anchor = PinboardStore.anchor(for: oldest!.item.firstCopiedAt)
      let tagged = history.taggedItems(fingerprints: [fingerprint], anchors: [fingerprint: anchor])
      #expect(tagged.map(\.title) == ["tagged-oldest"])

      // Without an anchor (tag written by an older build) the window fallback
      // finds nothing outside the window — documented legacy limitation.
      let legacy = history.taggedItems(fingerprints: [fingerprint], anchors: [:])
      #expect(legacy.isEmpty)
      #expect(history.taggedItems(fingerprints: [], anchors: [:]).isEmpty)
    }

    @Test("Index insertion keeps sorted order without a full re-sort")
    func indexInsertionKeepsOrder() {
      let dates = [10.0, 30.0, 20.0, 40.0, 5.0]
      let entries = dates.map { offset -> HistoryIndexEntry in
        let item = historyItem("sort-\(offset)")
        let date = Date(timeIntervalSince1970: offset)
        return HistoryIndexEntry(
          persistentID: item.persistentModelID,
          title: item.title,
          pin: nil,
          firstCopiedAt: date,
          lastCopiedAt: date,
          numberOfCopies: 1
        )
      }
      var sorted: [HistoryIndexEntry] = []
      for entry in entries {
        let position = History.insertionIndex(for: entry, in: sorted, sortBy: .firstCopiedAt)
        sorted.insert(entry, at: position)
      }
      #expect(sorted.map(\.firstCopiedAt.timeIntervalSince1970) == [40, 30, 20, 10, 5])
      // An entry equal to a boundary keeps a valid order (goes after equals).
      let duplicate = entries[0]
      #expect(History.insertionIndex(for: duplicate, in: sorted, sortBy: .firstCopiedAt) == 3)
    }

    private func historyItem(_ value: String, persisted: Bool = true) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value.data(using: .utf8)
        )
      ]
      let item = HistoryItem()
      if persisted {
        Storage.shared.context.insert(item)
      }
      item.contents = contents
      item.numberOfCopies = 1
      item.title = item.generateTitle()

      return item
    }
  }
}
