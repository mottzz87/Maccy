import Defaults
import SwiftUI

@Observable
class Footer: ItemsContainer {
  var items: [FooterItem] = []

  var selectedItem: FooterItem? {
    willSet {
      selectedItem?.isSelected = false
      newValue?.isSelected = true
    }
  }

  var suppressClearAlert = Binding<Bool>(
    get: { Defaults[.suppressClearAlert] },
    set: { Defaults[.suppressClearAlert] = $0 }
  )

  private var showFooter: Bool {
    return Defaults[.showFooter]
  }
  var containerVisible: Bool {
    return showFooter
  }

  init() { // swiftlint:disable:this function_body_length
    items = [
      FooterItem(
        title: "clear",
        shortcuts: [KeyShortcut(key: .delete, modifierFlags: [.command, .option])],
        help: "clear_tooltip",
        confirmation: .init(
          message: "clear_alert_message",
          comment: "clear_alert_comment",
          confirm: "clear_alert_confirm",
          cancel: "clear_alert_cancel"
        ),
        dynamicConfirmationMessage: { Footer.clearConfirmationMessage(includePinned: false) },
        suppressConfirmation: suppressClearAlert
      ) {
        Task { @MainActor in
          // Bottom-right clear follows the active tag: a tag scope only
          // deletes that tag's unpinned items, the default clipboard
          // scope deletes every unpinned item (ISS-454 / T-1163).
          if let board = Footer.activeBoard() {
            await AppState.shared.history.clear(board: board)
          } else {
            AppState.shared.history.clear()
          }
        }
      },
      FooterItem(
        title: "clear_all",
        shortcuts: [KeyShortcut(key: .delete, modifierFlags: [.command, .option, .shift])],
        help: "clear_all_tooltip",
        confirmation: .init(
          message: "clear_alert_message",
          comment: "clear_alert_comment",
          confirm: "clear_alert_confirm",
          cancel: "clear_alert_cancel"
        ),
        dynamicConfirmationMessage: { Footer.clearConfirmationMessage(includePinned: true) },
        suppressConfirmation: suppressClearAlert
      ) {
        Task { @MainActor in
          AppState.shared.history.clearAll()
        }
      },
      FooterItem(
        title: "preferences",
        shortcuts: [KeyShortcut(key: .comma)]
      ) {
        Task { @MainActor in
          AppState.shared.openPreferences()
        }
      },
      FooterItem(
        title: "about",
        help: "about_tooltip"
      ) {
        AppState.shared.openAbout()
      },
      FooterItem(
        title: "quit",
        shortcuts: [KeyShortcut(key: .q)],
        help: "quit_tooltip"
      ) {
        AppState.shared.quit()
      }
    ]
  }

  /// Tag currently filtering the card strip, if any.
  static func activeBoard() -> Pinboard? {
    guard let pinboardID = CardStripState.shared.pinboardID else { return nil }
    return PinboardStore.shared.board(withID: pinboardID)
  }

  /// Confirmation text naming the clear scope and item count, with
  /// pinned items called out as preserved (except clear-all).
  /// Called from the confirmation dialog on the main actor.
  static func clearConfirmationMessage(includePinned: Bool) -> String {
    MainActor.assumeIsolated {
      let board = includePinned ? nil : activeBoard()
      let scope = AppState.shared.history.clearScope(board: board, includePinned: includePinned)
      if scope.includesPinned {
        return String(
          format: NSLocalizedString("clear_all_alert_message_format", comment: ""),
          scope.count
        )
      }
      if let boardName = scope.boardName {
        return String(
          format: NSLocalizedString("clear_board_alert_message_format", comment: ""),
          boardName,
          scope.count,
          scope.pinnedPreserved
        )
      }
      return String(
        format: NSLocalizedString("clear_alert_message_format", comment: ""),
        scope.count,
        scope.pinnedPreserved
      )
    }
  }
}
