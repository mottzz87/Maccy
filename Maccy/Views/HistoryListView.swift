import Defaults
import SwiftUI

private struct StripTaskID: Hashable {
  var signature: CardListSignature
  var searching: Bool
}

struct HistoryListView: View {
  @Binding var searchQuery: String
  @FocusState.Binding var searchFocused: Bool

  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var stripState = CardStripState.shared
  @State private var filterCache = CardFilterCache()
  @State private var pinboardStore = PinboardStore.shared
  @State private var smartStore = SmartCategoryStore.shared
  @Default(.maxDisplayedItems) private var maxDisplayedItems

  private var pinnedItems: [HistoryItemDecorator] {
    appState.history.pinnedItems
  }

  private var unpinnedItems: [HistoryItemDecorator] {
    appState.history.unpinnedItems
  }

  var body: some View {
    let pinned = pinnedItems
    let unpinned = unpinnedItems
    let activeBoard = stripState.pinboardID.flatMap { pinboardStore.board(withID: $0) }
    let pinboardItems = activeBoard?.itemIDs ?? []
    let pinboardAnchors = activeBoard?.itemAnchors ?? [:]
    let indexGeneration = appState.history.indexGeneration
    let signature = CardListSignature(
      category: stripState.category,
      pinboardID: stripState.pinboardID,
      pinboardItems: pinboardItems,
      pinboardAnchors: pinboardAnchors,
      query: searchQuery,
      indexGeneration: indexGeneration,
      categoryGeneration: smartStore.generation,
      pinned: pinned,
      unpinned: unpinned
    )
    let items = filterCache.resolve(signature) {
      if let activeBoard {
        guard !searchQuery.isEmpty else {
          // Tag filter over the WHOLE stored history (50k rows): answered from
          // the metadata index, not just the recent render window (T-1161
          // defect ①; ISS-453 / T-1162).
          return appState.history.taggedItems(
            fingerprints: Set(activeBoard.itemIDs),
            anchors: activeBoard.itemAnchors ?? [:]
          )
        }
        // Search already covers the full history through the index; the tag
        // filter narrows those matches by content fingerprint.
        let base = CardListBuilder.build(pinned: pinned, unpinned: unpinned, category: .all)
        let members = Set(activeBoard.itemIDs)
        return base.filter { members.contains(pinboardStore.fingerprint(for: $0)) }
      }
      return CardListBuilder.build(pinned: pinned, unpinned: unpinned, category: stripState.category)
    }
    let taskID = StripTaskID(signature: signature, searching: stripState.isSearching)
    let pinboardKey = activeBoard.map { "\($0.id):\($0.itemIDs.joined(separator: ","))" } ?? ""
    let windowKey = "\(stripState.category.rawValue)|\(pinboardKey)|\(searchQuery)|\(appState.history.loadGeneration)|\(maxDisplayedItems)|\(smartStore.generation)"
    let renderedItems = Array(items.prefix(min(stripState.renderedCount, items.count)))

    ScrollView(.horizontal, showsIndicators: false) {
      ScrollViewReader { proxy in
        Group {
          if stripState.isSearching {
            skeletonRow
          } else if items.isEmpty {
            emptyState
          } else {
            LazyHStack(alignment: .bottom, spacing: Popup.cardSpacing) {
              ForEach(Array(renderedItems.enumerated()), id: \.element.id) { index, item in
                HistoryCardView(item: item)
                  .id(item.id)
                  .onAppear {
                    stripState.loadMoreIfNeeded(currentIndex: index, total: items.count)
                  }
              }
            }
            .padding(.horizontal, 18)
            .padding(.top, Popup.cardStripTopPadding)
            .padding(.bottom, Popup.cardStripBottomPadding)
          }
        }
        .frame(maxWidth: .infinity)
        // Pin every state (card row, skeleton row, empty / no-match) to the same
        // card-strip height so the dock never collapses when the list empties
        // (ISS-432 / T-1133).
        .frame(height: Popup.cardStripHeight, alignment: .top)
        .background {
          GeometryReader { geo in
            Color.clear
              .task(id: appState.popup.needsResize) {
                try? await Task.sleep(for: .milliseconds(10))
                guard !Task.isCancelled else { return }

                if appState.popup.needsResize {
                  appState.popup.resize(height: geo.size.height)
                }
              }
          }
        }
        .task(id: appState.navigator.scrollTarget) {
          guard let scrollTarget = appState.navigator.scrollTarget else { return }

          // Keyboard navigation can move past the incrementally rendered
          // window: expand it first so the target card exists for scrollTo.
          let targetIndex = stripState.visibleItems.firstIndex(where: { $0.id == scrollTarget })
          var needsExtraRenderTick = false
          if let targetIndex, targetIndex >= stripState.renderedCount {
            stripState.ensureRendered(through: targetIndex)
            needsExtraRenderTick = true
          }

          try? await Task.sleep(for: .milliseconds(needsExtraRenderTick ? 40 : 10))
          guard !Task.isCancelled else { return }

          if let selection = appState.navigator.scrollTarget {
            if reduceMotion {
              proxy.scrollTo(selection, anchor: .center)
            } else {
              withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                proxy.scrollTo(selection, anchor: .center)
              }
            }
            appState.navigator.scrollTarget = nil
          }
        }
        .task(id: taskID) {
          if stripState.isSearching {
            stripState.updateVisible(items: [], windowKey: windowKey)
            return
          }
          stripState.updateVisible(items: items, windowKey: windowKey)
          clampSelection(to: items)
        }
        .onChange(of: appState.navigator.leadSelection) { _, newLead in
          // Expand the render window when the lead selection moves past it
          // (keyboard navigation), so the selected card is always rendered.
          if let newLead,
             let index = items.firstIndex(where: { $0.id == newLead }) {
            stripState.ensureRendered(through: index)
          }
          guard !stripState.isSearching, stripState.category != .all else { return }
          clampSelection(to: stripState.visibleItems)
        }
        .onChange(of: scenePhase) {
          if scenePhase == .active {
            // Popup (re)opened: show the first screenful again.
            stripState.resetRenderWindow()
            searchFocused = true
            appState.navigator.isKeyboardNavigating = true
            let firstCard = stripState.visibleItems.first
              ?? appState.history.firstUnpinnedItem
              ?? appState.history.firstPinnedItem
            appState.navigator.select(item: firstCard)
          } else {
            modifierFlags.flags = []
            appState.navigator.isKeyboardNavigating = true
          }
        }
        .onChange(of: searchQuery) { _, newValue in
          stripState.isSearching = !newValue.isEmpty
          stripState.resetRenderWindow()
        }
        .onChange(of: stripState.category) { _, _ in
          stripState.resetRenderWindow()
        }
        .onChange(of: stripState.pinboardID) { _, _ in
          stripState.resetRenderWindow()
        }
        .onChange(of: maxDisplayedItems) { _, _ in
          stripState.resetRenderWindow()
        }
        .task(id: searchQuery) {
          guard !searchQuery.isEmpty else { return }
          try? await Task.sleep(for: .milliseconds(320))
          guard !Task.isCancelled else { return }
          stripState.isSearching = false
        }
      }
    }
    .accessibilityIdentifier("history-scroll-view")
  }

  private var skeletonRow: some View {
    HStack(spacing: Popup.cardSpacing) {
      CardSkeletonView()
      CardSkeletonView()
      CardSkeletonView()
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 18)
    .padding(.top, Popup.cardStripTopPadding)
    .padding(.bottom, Popup.cardStripBottomPadding)
    .containerRelativeFrame(.horizontal, alignment: .leading)
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Text(LocalizedStringKey(
        stripState.pinboardID != nil && searchQuery.isEmpty
          ? "pinboard_empty_title" : "card_empty_no_match"
      ))
        .font(.system(size: 13))
        .foregroundStyle(DockPalette.fgSecondary(colorScheme))
      Button {
        resetFilters()
      } label: {
        Text(LocalizedStringKey("card_empty_reset"))
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(DockPalette.fgPrimary(colorScheme))
          .padding(.horizontal, 14)
          .padding(.vertical, 7)
          .background(DockPalette.cardSurface(colorScheme), in: Capsule())
          .overlay {
            Capsule().strokeBorder(DockPalette.cardBorder(colorScheme), lineWidth: 1)
          }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("card-empty-reset")
    }
    .frame(maxWidth: .infinity)
    .frame(height: Popup.cardHeight)
    .padding(.top, Popup.cardStripTopPadding)
    .padding(.bottom, Popup.cardStripBottomPadding)
    .containerRelativeFrame(.horizontal)
  }

  private func clampSelection(to items: [HistoryItemDecorator]) {
    guard let lead = appState.navigator.leadHistoryItem else { return }
    if items.contains(where: { $0.id == lead.id }) {
      return
    }
    appState.navigator.select(item: items.first)
  }

  private func resetFilters() {
    searchQuery = ""
    stripState.category = .all
    stripState.pinboardID = nil
    searchFocused = true
  }
}
