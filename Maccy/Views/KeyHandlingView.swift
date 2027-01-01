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
  /// Switches to the next/previous category tab, wrapping around. Only the
  /// categories enabled in Settings participate (`.all` is always present).
  /// Selection is clamped to the new list by HistoryListView when the
  /// category changes.
  func stepCategory(delta: Int) {
    let categories = SmartCategoryStore.shared.enabledCategories
    guard let first = categories.first else { return }
    guard let index = categories.firstIndex(of: category) else {
      pinboardID = nil
      category = first
      return
    }
    pinboardID = nil
    category = categories[(index + delta + categories.count) % categories.count]
  }
}

/// KeyChord actions for the dock while it is on screen but NOT key — routed
/// here by `KeyboardFlowTap` (ISS-453 / T-1162). Mirrors the subset of
/// `KeyHandlingView.onKeyPress` that makes sense without a focused text field:
/// arrows move the card selection, Return pastes, Esc clears the search (or
/// closes), plus the app-level toggles. Returns true when the chord was
/// consumed (the tap then drops the event so it never reaches the target app).
@MainActor
enum DockChordHandler {
  static func handle(_ chord: KeyChord, appState: AppState) -> Bool {
    switch chord {
    case .clearSearch:
      appState.history.searchQuery = ""
    case .deleteCurrentItem:
      if appState.navigator.pasteStackSelected {
        appState.removePasteStack()
      } else {
        appState.deleteSelection()
      }
    case .deleteOneCharFromSearch:
      appState.appDelegate?.panel?.becomeKeyForSearchInput()
      appState.history.searchQuery = String(appState.history.searchQuery.dropLast())
    case .deleteLastWordFromSearch:
      appState.appDelegate?.panel?.becomeKeyForSearchInput()
      let newQuery = appState.history.searchQuery.split(separator: " ").dropLast().joined(separator: " ")
      if newQuery.isEmpty {
        appState.history.searchQuery = ""
      } else {
        appState.history.searchQuery = "\(newQuery) "
      }
    case .moveToNext:
      guard NSApp.characterPickerWindow == nil else { return false }
      // The dock is a horizontal strip of the currently visible cards (search,
      // tag filter or the normal list), so every arrow key steps through that
      // same strip and wraps like a carousel.
      CardStripState.shared.stepSelection(delta: 1, appState: appState)
    case .moveToLast:
      guard NSApp.characterPickerWindow == nil else { return false }
      if CardStripState.shared.category != .all || CardStripState.shared.pinboardID != nil {
        DockChordHandler.selectVisibleEdge(appState: appState, last: true)
      } else {
        appState.navigator.highlightLast()
      }
    case .moveToPrevious:
      guard NSApp.characterPickerWindow == nil else { return false }
      CardStripState.shared.stepSelection(delta: -1, appState: appState)
    case .moveToFirst:
      guard NSApp.characterPickerWindow == nil else { return false }
      if CardStripState.shared.category != .all || CardStripState.shared.pinboardID != nil {
        DockChordHandler.selectVisibleEdge(appState: appState, last: false)
      } else {
        appState.navigator.highlightFirst()
      }
    case .openPreferences:
      appState.openPreferences()
    case .pinOrUnpin:
      appState.togglePin()
    case .selectCurrentItem:
      appState.select(flags: .currentModifierFlags, source: .returnKey)
    case .close:
      if !appState.history.searchQuery.isEmpty {
        appState.history.searchQuery = ""
      } else {
        appState.popup.close()
      }
    case .editTags:
      if let lead = appState.navigator.leadHistoryItem {
        CardStripState.shared.tagEditorItemID = lead.id
      }
    case .togglePreview:
      appState.preview.togglePreview()
    case .clearHistory, .clearHistoryAll, .extendToNext, .extendToLast,
         .extendToPrevious, .extendToFirst, .nextCategory, .previousCategory,
         .ignored, .unknown:
      return false
    }
    return true
  }

  /// Home/End while a filter (tag, search, type) is active: move the selection
  /// to the first/last card of the strip's visible list.
  static func selectVisibleEdge(appState: AppState, last: Bool) {
    let strip = CardStripState.shared
    let items = strip.visibleItems
    guard let item = last ? items.last : items.first else { return }
    if last {
      strip.ensureRendered(through: items.count - 1)
    }
    appState.navigator.isKeyboardNavigating = true
    appState.navigator.select(item: item)
  }
}
