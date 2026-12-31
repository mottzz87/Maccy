import Sauce
import Defaults
import SwiftUI

struct KeyHandlingView<Content: View>: View {
  @Binding var searchQuery: String
  @FocusState.Binding var searchFocused: Bool
  @ViewBuilder let content: () -> Content

  @Environment(AppState.self) private var appState

  /// Left/right arrow key codes (macOS virtual key codes).
  private var isHorizontalArrowKey: Bool {
    guard let event = NSApp.currentEvent else { return false }
    return event.keyCode == 123 || event.keyCode == 124
  }

  var body: some View {
    content()
      .onKeyPress { _ in
        guard !appState.isEditingItem else { return .ignored }

        // Unfortunately, key presses don't allow access to
        // key code and don't properly work with multiple inputs,
        // so pressing ⌘, on non-English layout doesn't open
        // preferences. Stick to NSEvent to fix this behavior.

        if searchFocused {
          // Ignore input when candidate window is open
          // https://stackoverflow.com/questions/73677444/how-to-detect-the-candidate-window-when-using-japanese-keyboard
          if let inputClient = NSApp.keyWindow?.firstResponder as? NSTextInputClient,
             inputClient.hasMarkedText() {
            return .ignored
          }
        }

        switch KeyChord(NSApp.currentEvent) {
        case .clearHistory:
          if let item = appState.footer.items.first(where: { $0.title == "clear" }),
             item.confirmation != nil,
             let suppressConfirmation = item.suppressConfirmation {
            if suppressConfirmation.wrappedValue {
              item.action()
            } else {
              item.showConfirmation = true
            }
            return .handled
          } else {
            return .ignored
          }
        case .clearHistoryAll:
          if let item = appState.footer.items.first(where: { $0.title == "clear_all" }),
             item.confirmation != nil,
             let suppressConfirmation = item.suppressConfirmation {
            if suppressConfirmation.wrappedValue {
              item.action()
            } else {
              item.showConfirmation = true
            }
            return .handled
          } else {
            return .ignored
          }
        case .clearSearch:
          searchQuery = ""
          return .handled
        case .deleteCurrentItem:
          if appState.navigator.pasteStackSelected {
            appState.removePasteStack()
          } else {
            appState.deleteSelection()
          }
          return .handled
        case .deleteOneCharFromSearch:
          searchFocused = true
          _ = searchQuery.popLast()
          return .handled
        case .deleteLastWordFromSearch:
          searchFocused = true
          let newQuery = searchQuery.split(separator: " ").dropLast().joined(separator: " ")
          if newQuery.isEmpty {
            searchQuery = ""
          } else {
            searchQuery = "\(newQuery) "
          }

          return .handled
        case .moveToNext:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          // Keep arrow keys usable for cursor movement while editing a search query.
          if isHorizontalArrowKey && searchFocused && !searchQuery.isEmpty {
            return .ignored
          }

          if isHorizontalArrowKey || CardStripState.shared.category != .all || CardStripState.shared.pinboardID != nil {
            CardStripState.shared.stepSelection(delta: 1, appState: appState)
          } else {
            appState.navigator.highlightNext()
          }
          return .handled
        case .moveToLast:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }

          appState.navigator.highlightLast()
          return .handled
        case .moveToPrevious:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          if isHorizontalArrowKey && searchFocused && !searchQuery.isEmpty {
            return .ignored
          }

          if isHorizontalArrowKey || CardStripState.shared.category != .all || CardStripState.shared.pinboardID != nil {
            CardStripState.shared.stepSelection(delta: -1, appState: appState)
          } else {
            appState.navigator.highlightPrevious()
          }
          return .handled
        case .moveToFirst:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }

          appState.navigator.highlightFirst()
          return .handled
        case .extendToNext:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToNext()
          return .handled
        case .extendToLast:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToLast()
          return .handled
        case .extendToPrevious:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToPrevious()
          return .handled
        case .extendToFirst:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToFirst()
          return .handled
        case .openPreferences:
          appState.openPreferences()
          return .handled
        case .pinOrUnpin:
          appState.togglePin()
          return .handled
        case .selectCurrentItem:
          appState.select(flags: .currentModifierFlags, source: .returnKey)
          return .handled
        case .close:
          if !searchQuery.isEmpty {
            searchQuery = ""
          } else {
            appState.popup.close()
          }
          return .handled
        case .editTags:
          if let lead = appState.navigator.leadHistoryItem {
            CardStripState.shared.tagEditorItemID = lead.id
          }
          return .handled
        case .togglePreview:
          appState.preview.togglePreview()
          return .handled
        case .nextCategory:
          CardStripState.shared.stepCategory(delta: 1)
          return .handled
        case .previousCategory:
          CardStripState.shared.stepCategory(delta: -1)
          return .handled
        default:
          ()
        }

        if let item = appState.history.pressedShortcutItem {
          appState.navigator.select(item: item)
          let flags = NSEvent.ModifierFlags.currentModifierFlags
          Task {
            try? await Task.sleep(for: .milliseconds(50))
            appState.history.select(item, flags: flags, source: .quickPaste)
          }
          return .handled
        }

        return .ignored
      }
  }
}

extension CardStripState {
  /// Switches to the next/previous category tab ("clipboard"),
  /// wrapping around. Selection is clamped to the new list by
  /// HistoryListView when the category changes.
  func stepCategory(delta: Int) {
    let categories = CardCategory.allCases
    guard let index = categories.firstIndex(of: category) else { return }
    pinboardID = nil
    category = categories[(index + delta + categories.count) % categories.count]
  }
}
