import Defaults
import SwiftUI

struct HeaderView: View {
  @State private var appState = AppState.shared
  @State private var stripState = CardStripState.shared

  @FocusState.Binding var searchFocused: Bool
  @Default(.maxDisplayedItems) private var maxDisplayedItems

  @Environment(\.colorScheme) private var colorScheme

  private static let numberFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    return formatter
  }()

  var body: some View {
    VStack(spacing: 8) {
      if let error = stripState.storageError {
        errorBanner(error)
      }

      HStack(spacing: 12) {
        DockSearchField(
          searchFocused: $searchFocused,
          searchQuery: $appState.history.searchQuery
        )
        .frame(width: 260)

        categoryTabs

        Spacer(minLength: 0)

        scopePill

        headerActions
      }
      .frame(height: 32)

      PinboardBarView()
    }
    .padding(.top, 12)
    .padding(.horizontal, 18)
    .padding(.bottom, 8)
    .background(.clear)
    .opacity(appState.searchVisible ? 1 : 0)
    .accessibilityHidden(!appState.searchVisible)
    .frame(maxHeight: !appState.searchVisible ? 0 : nil, alignment: .top)
    .readHeight(appState, into: \.popup.headerHeight)
  }

  private var categoryTabs: some View {
    HStack(spacing: 6) {
      ForEach(CardCategory.allCases) { category in
        categoryTab(category)
      }
    }
  }

  private func categoryTab(_ category: CardCategory) -> some View {
    let active = stripState.category == category
    return Button {
      stripState.pinboardID = nil
      stripState.category = category
      searchFocused = true
    } label: {
      HStack(spacing: 6) {
        Circle()
          .fill(DockPalette.categoryDot(category))
          .frame(width: 8, height: 8)
        Text(LocalizedStringKey(category.titleKey))
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(active ? DockPalette.fgPrimary(colorScheme) : DockPalette.fgSecondary(colorScheme))
          .lineLimit(1)
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 7)
      .background(
        active ? DockPalette.pillActiveBackground(colorScheme) : DockPalette.pillBackground(colorScheme),
        in: Capsule()
      )
      .overlay {
        if active {
          Capsule().strokeBorder(DockPalette.cardBorder(colorScheme), lineWidth: 0.5)
        }
      }
      .shadow(
        color: active ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10) : .clear,
        radius: 4,
        y: 2
      )
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(active ? .isSelected : [])
    .animation(.spring(response: 0.28, dampingFraction: 0.84), value: active)
  }

  private var scopePill: some View {
    let searching = stripState.isSearching
    let searchActive = !appState.history.searchQuery.isEmpty
    let text: String
    if searching {
      text = NSLocalizedString("card_scope_searching", comment: "")
    } else if searchActive {
      text = String(
        format: NSLocalizedString("card_scope_matches_format", comment: ""),
        stripState.visibleCount
      )
    } else {
      let recent = appState.history.unpinnedItems.count
      let total = appState.history.itemsWithoutRenderLimit.count
      // Reading the preference here makes the pill refresh when the display
      // limit changes in Settings.
      _ = maxDisplayedItems
      let recentText = Self.numberFormatter.string(from: NSNumber(value: recent)) ?? "\(recent)"
      let totalText = Self.numberFormatter.string(from: NSNumber(value: total)) ?? "\(total)"
      text = String(
        format: NSLocalizedString("card_scope_recent_format", comment: ""),
        recentText,
        totalText
      )
    }
    let highlighted = searching || searchActive
    return Text(verbatim: text)
      .font(.system(size: 11, weight: .medium))
      .monospacedDigit()
      .foregroundStyle(highlighted ? DockPalette.linkColor(colorScheme) : DockPalette.fgSecondary(colorScheme))
      .lineLimit(1)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(
        highlighted
          ? DockPalette.linkColor(colorScheme).opacity(0.14)
          : DockPalette.pillBackground(colorScheme),
        in: Capsule()
      )
  }

  private var headerActions: some View {
    HStack(spacing: 6) {
      headerActionButton(
        systemName: "gearshape",
        tooltip: Text("preferences"),
        label: Text("preferences"),
        identifier: "open-settings"
      ) {
        appState.openPreferences()
      }

      headerActionButton(
        systemName: "power",
        tooltip: Text("quit_tooltip"),
        label: Text("quit"),
        identifier: "quit-app"
      ) {
        appState.quit()
      }
    }
  }

  private func headerActionButton(
    systemName: String,
    tooltip: Text,
    label: Text,
    identifier: String,
    action: @escaping @MainActor () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(DockPalette.fgSecondary(colorScheme))
        .frame(width: 28, height: 28)
        .background(DockPalette.pillBackground(colorScheme), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(tooltip)
    .accessibilityLabel(label)
    .accessibilityIdentifier(identifier)
  }

  private func errorBanner(_ message: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: 11))
      Text(LocalizedStringKey("card_error_readonly"))
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
      Spacer(minLength: 8)
      Button {
        retryLoad()
      } label: {
        Text(LocalizedStringKey("card_error_retry"))
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.white)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(DockPalette.danger(colorScheme), in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .foregroundStyle(DockPalette.danger(colorScheme))
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .background(
      DockPalette.dangerSoft(colorScheme),
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .help(Text(verbatim: message))
  }

  private func retryLoad() {
    stripState.storageError = nil
    Task {
      do {
        try await appState.history.load()
      } catch {
        stripState.storageError = error.localizedDescription
      }
    }
  }
}

private struct DockSearchField: View {
  @FocusState.Binding var searchFocused: Bool
  @Binding var searchQuery: String

  @Environment(AppState.self) private var appState
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    HStack(spacing: 7) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(DockPalette.fgMuted(colorScheme))
        .accessibilityHidden(true)

      TextField("search_placeholder", text: $searchQuery)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .foregroundStyle(DockPalette.fgPrimary(colorScheme))
        .focused($searchFocused)
        .disableAutocorrection(true)
        .lineLimit(1)
        .onSubmit {
          appState.select(flags: .currentModifierFlags)
        }

      if !searchQuery.isEmpty {
        Button {
          searchQuery = ""
          searchFocused = true
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 11))
            .foregroundStyle(DockPalette.fgMuted(colorScheme))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("search_clear_accessibility_label"))
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 32)
    .background(DockPalette.pillBackground(colorScheme), in: Capsule())
    .overlay {
      Capsule().strokeBorder(
        searchFocused ? DockPalette.accent(colorScheme) : Color.clear,
        lineWidth: 1
      )
    }
    .animation(.easeInOut(duration: 0.18), value: searchFocused)
    .contentShape(Capsule())
    // ISS-445 / T-1150: the dock opens as a non-key panel so it never steals
    // focus; clicking the search field is the explicit request for text input
    // that makes it key.
    .simultaneousGesture(
      TapGesture().onEnded {
        appState.appDelegate?.panel?.becomeKeyForSearchInput()
        searchFocused = true
      }
    )
    .onChange(of: scenePhase) { _, newPhase in
      if newPhase == .background && !searchQuery.isEmpty {
        searchQuery = ""
      }
    }
  }
}
