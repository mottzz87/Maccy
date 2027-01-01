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
          // Bottom-right clear follows the active category or tag filter:
          // only items in that scope are deleted; pinned items are kept.
          await AppState.shared.history.clear(scope: Footer.activeScope())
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
          await AppState.shared.history.clear(scope: .allIncludingPinned)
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

  /// Category / tag currently filtering the card strip, resolved to the
  /// clear scope the bottom-right clear action will delete.
  static func activeScope() -> ClearScope {
    let strip = CardStripState.shared
    if let pinboardID = strip.pinboardID,
       PinboardStore.shared.board(withID: pinboardID) != nil {
      return .pinboard(pinboardID)
    }
    if strip.category != .all {
      return .category(strip.category)
    }
    return .all
  }

  /// Confirmation text naming the clear scope and item count, with pinned
  /// items called out as preserved (except clear-all). Called from the
  /// confirmation dialog on the main actor.
  static func clearConfirmationMessage(includePinned: Bool) -> String {
    MainActor.assumeIsolated {
      let scope: ClearScope = includePinned ? .allIncludingPinned : activeScope()
      let info = AppState.shared.history.clearScope(scope: scope)
      if info.includesPinned {
        return String(
          format: NSLocalizedString("clear_all_alert_message_format", comment: ""),
          info.count
        )
      }
      switch scope {
      case .pinboard:
        return String(
          format: NSLocalizedString("clear_board_alert_message_format", comment: ""),
          info.scopeName ?? "",
          info.count,
          info.pinnedPreserved
        )
      case .category:
        return String(
          format: NSLocalizedString("clear_category_alert_message_format", comment: ""),
          info.scopeName ?? "",
          info.count,
          info.pinnedPreserved
        )
      default:
        return String(
          format: NSLocalizedString("clear_alert_message_format", comment: ""),
          info.count,
          info.pinnedPreserved
        )
      }
    }
  }
}
