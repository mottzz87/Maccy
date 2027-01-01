import SwiftUI

/// Built-in default category pills (「全部」 plus Images, Video, Bank Card,
/// Secrets, Links, Pinned when enabled in Settings). They live in the single
/// header row together with the custom tag pills, always before the custom
/// tags and separated from them by a hairline divider. Clicking a category
/// filters the card strip; clicking the active category again returns to
/// 「全部」. Categories are built-in and cannot be deleted.
///
/// The pill order is the persisted `SmartCategorySettings.categoryOrder`
/// (ISS-477 / T-1239), the single source of truth shared with Settings; pills
/// can be dragged here to reorder (drop on the left/right half of another pill
/// to land before/after it), and Settings mirrors the order read-only
/// (T-1243). Dragging a history card is not accepted here, so card-to-tag
/// drops on the custom tag pills keep working.
struct CategoryBarView: View {
  @Environment(\.colorScheme) private var colorScheme
  @State private var store = SmartCategoryStore.shared
  @State private var stripState = CardStripState.shared

  var body: some View {
    HStack(spacing: 6) {
      ForEach(store.enabledCategories) { category in
        CategoryPillView(
          category: category,
          title: store.displayTitle(for: category),
          isActive: stripState.pinboardID == nil && stripState.category == category,
          colorScheme: colorScheme,
          onSelect: { select(category) }
        )
      }
    }
    .animation(.easeInOut(duration: 0.16), value: store.enabledCategories.map(\.rawValue))
    .excludeFromWindowMovableByBackground()
  }

  private func select(_ category: CardCategory) {
    stripState.pinboardID = nil
    if category == .all || stripState.category == category {
      stripState.category = .all
    } else {
      stripState.category = category
    }
  }
}

private struct CategoryPillView: View {
  let category: CardCategory
  let title: String
  let isActive: Bool
  let colorScheme: ColorScheme
  let onSelect: () -> Void

  @State private var insertionEdge: TagReorderEdge?
  @State private var pillSize: CGSize = .zero

  private var dotColor: Color {
    DockPalette.categoryDot(category)
  }

  var body: some View {
    HStack(spacing: 6) {
      Circle()
        .fill(dotColor)
        .frame(width: 9, height: 9)
      Text(verbatim: title)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(
          isActive ? DockPalette.fgPrimary(colorScheme) : DockPalette.fgSecondary(colorScheme)
        )
        .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 4)
    .background(
      isActive
        ? DockPalette.pillActiveBackground(colorScheme)
        : DockPalette.pillBackground(colorScheme),
      in: Capsule()
    )
    .overlay {
      if isActive {
        Capsule().strokeBorder(dotColor, lineWidth: 1.4)
      }
    }
    .overlay(alignment: .leading) { insertionBar(.before) }
    .overlay(alignment: .trailing) { insertionBar(.after) }
    .scaleEffect(isActive ? 1.03 : 1)
    .shadow(
      color: isActive ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10) : .clear,
      radius: 4,
      y: 2
    )
    .animation(.spring(response: 0.24, dampingFraction: 0.84), value: isActive)
    .animation(.easeInOut(duration: 0.1), value: insertionEdge)
    .contentShape(Capsule())
    .help(Text(verbatim: title))
    .accessibilityAddTraits(isActive ? .isSelected : [])
    .accessibilityIdentifier("category-pill-\(category.rawValue)")
    // Tap + VoiceOver activation (was a plain Button); a tap gesture instead
    // of a Button lets .onDrag start the reorder drag.
    .buttonAction(onSelect)
    .onGeometryChange(for: CGSize.self) { proxy in
      proxy.size
    } action: { size in
      pillSize = size
    }
    .onDrag {
      TagReorderDrag.provider(group: .category, id: category.rawValue)
    }
    .excludeFromWindowMovableByBackground()
    .onDrop(
      of: [TagReorderDrag.categoryType],
      delegate: TagReorderDropDelegate(
        group: .category,
        targetID: category.rawValue,
        size: pillSize,
        insertionEdge: $insertionEdge
      )
    )
  }

  /// Insertion indicator shown on the edge the dragged category would land on.
  private func insertionBar(_ edge: TagReorderEdge) -> some View {
    RoundedRectangle(cornerRadius: 1.5)
      .fill(dotColor)
      .frame(width: 2.5, height: 18)
      .offset(x: edge == .before ? -2 : 2)
      .opacity(insertionEdge == edge ? 1 : 0)
      .allowsHitTesting(false)
  }
}
