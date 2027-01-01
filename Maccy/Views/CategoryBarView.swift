import SwiftUI

/// Built-in default category pills (「全部」 plus Images, Video, Bank Card,
/// Secrets, Links, Pinned when enabled in Settings). They live in the single
/// header row together with the custom tag pills, always before the custom
/// tags and separated from them by a hairline divider. Clicking a category
/// filters the card strip; clicking the active category again returns to
/// 「全部」. Categories are built-in and cannot be deleted.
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

  private var dotColor: Color {
    DockPalette.categoryDot(category)
  }

  var body: some View {
    Button(action: onSelect) {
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
      .scaleEffect(isActive ? 1.03 : 1)
      .shadow(
        color: isActive ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10) : .clear,
        radius: 4,
        y: 2
      )
      .animation(.spring(response: 0.24, dampingFraction: 0.84), value: isActive)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .help(Text(verbatim: title))
    .accessibilityAddTraits(isActive ? .isSelected : [])
    .accessibilityIdentifier("category-pill-\(category.rawValue)")
    .excludeFromWindowMovableByBackground()
  }
}
