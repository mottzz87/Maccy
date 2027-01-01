import SwiftUI

/// Top category entry row: the built-in default categories ("剪贴板 / Clipboard"
/// plus Images, Video, Bank Card, Secrets, Links, Pinned when enabled in
/// Settings). Clicking a category filters the card strip; clicking the active
/// category again returns to the whole clipboard. Categories cannot be deleted.
struct CategoryBarView: View {
  @Environment(\.colorScheme) private var colorScheme
  @State private var store = SmartCategoryStore.shared
  @State private var stripState = CardStripState.shared

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(store.enabledCategories) { category in
          CategoryPillView(
            category: category,
            isActive: stripState.pinboardID == nil && stripState.category == category,
            colorScheme: colorScheme,
            onSelect: { select(category) }
          )
        }
      }
      .padding(.vertical, 2)
      .padding(.trailing, 4)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: 24)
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
  let isActive: Bool
  let colorScheme: ColorScheme
  let onSelect: () -> Void

  private var dotColor: Color {
    DockPalette.categoryDot(category)
  }

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 5) {
        Circle()
          .fill(dotColor)
          .frame(width: 8, height: 8)
        Text(LocalizedStringKey(category.titleKey))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(
            isActive ? DockPalette.fgPrimary(colorScheme) : DockPalette.fgSecondary(colorScheme)
          )
          .lineLimit(1)
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 3)
      .background(
        isActive
          ? DockPalette.pillActiveBackground(colorScheme)
          : DockPalette.pillBackground(colorScheme),
        in: Capsule()
      )
      .overlay {
        if isActive {
          Capsule().strokeBorder(dotColor, lineWidth: 1.3)
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isActive ? .isSelected : [])
    .accessibilityIdentifier("category-pill-\(category.rawValue)")
    .excludeFromWindowMovableByBackground()
  }
}
