import Defaults
import SwiftUI

struct FooterView: View {
  @Bindable var footer: Footer

  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.colorScheme) private var colorScheme
  @Default(.showFooter) private var showFooter
  @State private var showClear = true
  @State private var showClearAll = false

  var clearAllModifiersPressed: Bool {
    let clearModifiers = footer.items[0].shortcuts.first?.modifierFlags ?? []
    let clearAllModifiers = footer.items[1].shortcuts.first?.modifierFlags ?? []
    return !modifierFlags.flags.isEmpty
      && !modifierFlags.flags.isSubset(of: clearModifiers)
      && modifierFlags.flags.isSubset(of: clearAllModifiers)
  }

  var body: some View {
    HStack(spacing: 14) {
      hints
      Spacer(minLength: 0)
      clearAction
    }
    .padding(.horizontal, 22)
    .padding(.bottom, 10)
    .frame(height: 26)
    .invisible(!showFooter)
    .frame(maxHeight: showFooter ? nil : 0)
    .onAppear {
      configureVisibility()
    }
    .onChange(of: modifierFlags.flags) {
      if clearAllModifiersPressed {
        showClear = false
        showClearAll = true
        footer.items[0].isVisible = false
        footer.items[1].isVisible = true
        if appState.footer.selectedItem == footer.items[0] {
          appState.navigator.select(footerItem: footer.items[1])
        }
      } else {
        showClear = true
        showClearAll = false
        footer.items[0].isVisible = true
        footer.items[1].isVisible = false
        if appState.footer.selectedItem == footer.items[1] {
          appState.navigator.select(footerItem: footer.items[0])
        }
      }
    }
    .readHeight(appState, into: \.popup.footerHeight)
  }

  private var hints: some View {
    HStack(spacing: 12) {
      hint("card_hint_arrows")
      hint("card_hint_paste")
      hint("card_hint_plain")
      hint("card_hint_pin")
      hint("card_hint_preview")
      hint("card_hint_esc")
    }
  }

  private func hint(_ key: String) -> some View {
    Text(LocalizedStringKey(key))
      .font(.system(size: 11))
      .foregroundStyle(DockPalette.fgMuted(colorScheme))
      .lineLimit(1)
      .fixedSize(horizontal: true, vertical: false)
  }

  private var clearAction: some View {
    ZStack(alignment: .trailing) {
      clearButton(footer.items[0]).invisible(!showClear)
      clearButton(footer.items[1]).invisible(!showClearAll)
    }
  }

  private func clearButton(_ item: FooterItem) -> some View {
    ConfirmationView(item: item) {
      Text(LocalizedStringKey(item.title))
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(
          item.isSelected ? DockPalette.danger(colorScheme) : DockPalette.fgSecondary(colorScheme)
        )
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
          item.isSelected ? DockPalette.dangerSoft(colorScheme) : Color.clear,
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }
    .accessibilityLabel(Text(verbatim: NSLocalizedString(item.title, comment: "")))
  }

  private func configureVisibility() {
    guard footer.items.count > 1 else { return }
    footer.items[0].isVisible = showClear
    footer.items[1].isVisible = showClearAll
    for item in footer.items.dropFirst(2) {
      item.isVisible = false
    }
  }
}
