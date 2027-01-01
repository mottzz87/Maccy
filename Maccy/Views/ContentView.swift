import SwiftData
import SwiftUI

struct ContentView: View {
  @State private var appState = AppState.shared
  @State private var modifierFlags = ModifierFlags()
  @State private var scenePhase: ScenePhase = .background

  @FocusState private var searchFocused: Bool

  var body: some View {
    ZStack {
      if #available(macOS 26.0, *) {
        GlassEffectView()
      } else {
        VisualEffectView()
      }

      KeyHandlingView(searchQuery: $appState.history.searchQuery, searchFocused: $searchFocused) {
        VStack(spacing: 0) {
          HeaderView(searchFocused: $searchFocused)

          VStack(alignment: .leading, spacing: 0) {
            HistoryListView(
              searchQuery: $appState.history.searchQuery,
              searchFocused: $searchFocused
            )

            FooterView(footer: appState.footer)
          }
          // Driving the strip with an implicit animation while a search query
          // changes re-diffs/animates every visible card on each keystroke;
          // keep it for idle add/delete only (ISS-474 / T-1234).
          .animation(
            appState.history.searchQuery.isEmpty ? .default.speed(3) : nil,
            value: appState.history.items
          )
          .animation(
            .default.speed(3),
            value: appState.history.pasteStack?.id
          )
          .onMouseMove {
            appState.navigator.isKeyboardNavigating = false
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(minHeight: 0)
        .layoutPriority(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .task {
        do {
          try await appState.history.load()
        } catch {
          CardStripState.shared.storageError = error.localizedDescription
        }
      }
    }
    .animation(.easeInOut(duration: 0.2), value: appState.searchVisible)
    .environment(appState)
    .environment(modifierFlags)
    .environment(\.scenePhase, scenePhase)
    .onChange(of: searchFocused) { _, isFocused in
      // ISS-445 / T-1150: the dock must not become key just because it opened
      // (that stole focus from the app the user was typing in). It becomes key
      // only when the user explicitly asks for text input by clicking the
      // search field — SwiftUI then sets `searchFocused`, and we make the
      // panel key from there.
      if isFocused {
        AppState.shared.appDelegate?.panel?.becomeKeyForSearchInput()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .maccyFocusSearch)) { _ in
      searchFocused = true
    }
    .onChange(of: appState.isEditingItem) { _, isEditingItem in
      // A sheet's text controls otherwise remain the logical focus target after
      // dismissal, preventing the popup's key handler from receiving shortcuts.
      searchFocused = !isEditingItem
    }
    // FloatingPanel is not a scene, so let's implement custom scenePhase..
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
      guard !appState.isEditingItem else { return }

      if let window = $0.object as? NSWindow,
         let bundleIdentifier = Bundle.main.bundleIdentifier,
         window.identifier == NSUserInterfaceItemIdentifier(bundleIdentifier) {
        scenePhase = .active
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) {
      guard !appState.isEditingItem else { return }

      if let window = $0.object as? NSWindow,
         let bundleIdentifier = Bundle.main.bundleIdentifier,
         window.identifier == NSUserInterfaceItemIdentifier(bundleIdentifier) {
        scenePhase = .background
      }
    }
    // Vertical mouse-wheel scroll drives the horizontal card strip (ISS-436 / T-1139).
    .background(CardStripScrollWheelMonitor())
  }
}

#Preview {
  ContentView()
    .environment(\.locale, .init(identifier: "en"))
    .modelContainer(Storage.shared.container)
}
