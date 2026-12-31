import AppKit
import Defaults
import KeyboardShortcuts
import Observation

enum PopupState {
  // Default; shortcut will toggle the popup
  case toggle
  // In this mode, every additional press of the main key
  // will cycle to the next item in the paste history list.
  // Releasing the modifier keys will accept selection and close the popup
  case cycle
  // Transition state when the shortcut is first pressed and
  // we don't know whether we are in "toggle" or "cycle" mode.
  case opening
}

@Observable
class Popup {
  static let verticalSeparatorPadding = 6.0
  static let horizontalSeparatorPadding = 6.0
  static let verticalPadding: CGFloat = 5
  static let horizontalPadding: CGFloat = 5
  static let minimumPreviewHeight: CGFloat = 150

  // Radius used for items inset by the padding. Ensures they visually have the same curvature
  // as the menu.
  static let cornerRadius: CGFloat = if #available(macOS 26.0, *) {
    7
  } else {
    4
  }

  static let itemHeight: CGFloat = if #available(macOS 26.0, *) {
    24
  } else {
    22
  }

  // Paste-style bottom card dock (ISS-425 / T-1121, docs/design-maccy-paste-ui.md).
  static let dockCornerRadius: CGFloat = 24
  static let dockDefaultHeight: CGFloat = 312
  static let dockMinimumHeight: CGFloat = 280
  static let dockMaximumHeight: CGFloat = 360
  static let dockMinimumWidth: CGFloat = 720
  static let cardWidth: CGFloat = 256
  static let cardHeight: CGFloat = 224
  static let cardHeaderHeight: CGFloat = 46
  static let cardFooterHeight: CGFloat = 48
  static let cardBodyHeight: CGFloat = cardHeight - cardHeaderHeight - cardFooterHeight
  static let cardCornerRadius: CGFloat = 16
  static let cardSpacing: CGFloat = 12
  static let cardSelectedLift: CGFloat = 5
  /// Card strip metrics shared by the card row, the loading skeleton and the
  /// empty / no-match placeholder so all three occupy exactly one card row
  /// (ISS-432 / T-1133: the dock height must not change when the list empties).
  static let cardStripTopPadding: CGFloat = cardSelectedLift + 2
  static let cardStripBottomPadding: CGFloat = 10
  static let cardStripHeight: CGFloat = cardHeight + cardStripTopPadding + cardStripBottomPadding

  /// Bottom-docked width: the dock spans the full width of the screen's visible
  /// frame (ISS-432 / T-1133). No side margin or upper cap.
  static func dockWidth(forScreenWidth screenWidth: CGFloat) -> CGFloat {
    max(screenWidth, 1)
  }

  var needsResize = false
  var height: CGFloat = 0
  var headerHeight: CGFloat = 0
  var extraTopHeight: CGFloat = 0
  var extraBottomHeight: CGFloat = 0
  var footerHeight: CGFloat = 0

  var minimumHeight: CGFloat {
    // Always reserve a full card row: the empty state, the loading skeleton and
    // a search with no matches must keep the same dock height as a full row of
    // cards (ISS-432 / T-1133).
    return max(suitableHeight(for: Popup.cardStripHeight), Popup.dockMinimumHeight)
  }

  private var eventsMonitor: Any?

  private var state: PopupState = .toggle

  /// The application that was frontmost right before the popup opened.
  /// Clicking a card pastes into this app once the panel has closed
  /// (ISS-438 / T-1141).
  var previousApplication: NSRunningApplication?

  /// Timestamp of the selection that already started for this popup session.
  /// A double-click delivers two taps; the second one must not copy/paste a
  /// second time or interfere with the first paste.
  private var selectionGuardStartedAt: Date?
  private static let selectionReentryWindow: TimeInterval = 2.0

  /// Set by `FloatingPanel.close()`: whether the dock was key when it closed
  /// (the user had clicked the search field). Only then does closing need to
  /// hand activation/key back to the previous app before ⌘V (ISS-445 / T-1150).
  var lastClosePanelWasKey = false

  /// When the dock was last opened, used to ignore hotkey auto-repeat that
  /// would otherwise close a non-key dock right after it appeared.
  private var lastOpenedAt: Date?
  private static let reopenToggleGuard: TimeInterval = 0.35

  init() {
    Self.migrateWindowSizeToDock()
    KeyboardShortcuts.onKeyDown(for: .popup, action: handleFirstKeyDown)
    initEventsMonitor()
  }

  /// One-time geometry migration to the bottom card dock. Rewrites only the UI
  /// window-size preference; history data is untouched.
  private static func migrateWindowSizeToDock() {
    let screenWidth = (NSScreen.forPopup ?? NSScreen.main)?.visibleFrame.width ?? dockMinimumWidth
    let width = dockWidth(forScreenWidth: screenWidth)
    var size = Defaults[.windowSize]
    if abs(size.width - width) > 1 || size.height < dockMinimumHeight || size.height > dockMaximumHeight {
      size = NSSize(width: width, height: dockMaximumHeight)
      Defaults[.windowSize] = size
    }
  }

  isolated deinit {
      deinitEventsMonitor()
  }

  func initEventsMonitor() {
    guard eventsMonitor == nil else { return }

    self.eventsMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.flagsChanged, .keyDown],
      handler: handleEvent
    )
  }

  func deinitEventsMonitor() {
    guard let eventsMonitor else { return }

    NSEvent.removeMonitor(eventsMonitor)
  }

  func open(height: CGFloat, at popupPosition: PopupPosition = Defaults[.popupPosition]) {
    AppState.shared.appDelegate?.panel.open(height: height, at: popupPosition)
  }

  /// Marks the start of a selection (copy / paste). Returns `false` when a
  /// selection already started moments ago in the same popup session, so a
  /// double-click's second tap is ignored (ISS-438 / T-1141).
  func beginSelection() -> Bool {
    if let startedAt = selectionGuardStartedAt,
       Date().timeIntervalSince(startedAt) < Self.selectionReentryWindow {
      return false
    }
    selectionGuardStartedAt = Date()
    return true
  }

  /// Clears the re-entrancy guard when the popup is opened again.
  func resetSelectionGuard() {
    selectionGuardStartedAt = nil
  }

  func reset() {
    state = .toggle
    KeyboardShortcuts.enable(.popup)
  }

  /// Called from `FloatingPanel.open()` whenever the panel is shown (hotkey,
  /// status item or reopen).
  func notePopupOpened() {
    resetSelectionGuard()
    lastOpenedAt = Date()
  }

  func close() {
    AppState.shared.appDelegate?.panel.close()  // close() calls reset
  }

  func isClosed() -> Bool {
    AppState.shared.appDelegate?.panel.isPresented != true
  }

  func preferredHeight(for newHeight: CGFloat) -> CGFloat {
    let minHeight = max(headerHeight + Self.verticalPadding, self.minimumHeight)
    let maxHeight = max(Defaults[.windowSize].height, minHeight)
    let height = max(newHeight, minHeight)
    return min(height, maxHeight)
  }

  private func suitableHeight(for historyListHeight: CGFloat) -> CGFloat {
    return historyListHeight + headerHeight + extraTopHeight + extraBottomHeight + footerHeight
  }

  func resize(height: CGFloat) {
    // Never let an empty list (or a transient zero geometry while the panel is
    // closed) shrink the dock below one full card row.
    let contentHeight = max(height, Popup.cardStripHeight)
    self.height = suitableHeight(for: contentHeight)
    AppState.shared.appDelegate?.panel.verticallyResize(to: preferredHeight(for: self.height))
    needsResize = false
  }

  private func handleFirstKeyDown() {
    guard !AppState.shared.isEditingItem else { return }

    if isClosed() {
      open(height: height)
      // ISS-445 / T-1150: the dock no longer calls makeKey() when it opens so
      // it never steals focus from the target app. key events therefore don't
      // reach the local monitor.
      //
      // ISS-453 / T-1162: with the dock presented non-key, `KeyboardFlowTap`
      // takes over the keyboard for the dock (arrows / Return / Esc / typing /
      // ⌘1-9 / press-and-hold cycle) and is removed again in FloatingPanel
      // close(). When the tap is active we can keep the original press-and-
      // hold cycle state machine: the global hotkey is disabled so repeats go
      // through the tap into handleKeyDown, exactly as they used to through
      // the local monitor. If Accessibility is not granted (tap inactive) we
      // fall back to plain toggle mode so the hotkey still closes the dock.
      if AppState.shared.appDelegate?.panel.isKeyWindow == true || KeyboardFlowTap.shared.isActive {
        state = .opening
        KeyboardShortcuts.disable(.popup)  // Handle events via eventsMonitor. Re-enable on popup close
      } else {
        state = .toggle
      }
      return
    }

    // Ignore hotkey auto-repeat (or a bounce) right after the dock opened.
    if let lastOpenedAt, Date().timeIntervalSince(lastOpenedAt) < Self.reopenToggleGuard {
      return
    }

    // Maccy was not opened via shortcut. We assume toggle mode and close it
    close()
  }

  private func handleEvent(_ event: NSEvent) -> NSEvent? {
    guard !AppState.shared.isEditingItem else { return event }

    switch event.type {
    case .keyDown:
      return handleKeyDown(event)
    case .flagsChanged:
      return handleFlagsChanged(event)
    default:
      return event
    }
  }

  /// Entry point for `KeyboardFlowTap` while the dock is on screen but not key
  /// (ISS-453 / T-1162). Runs the same press-and-hold cycle / ⌘1-9 logic the
  /// local monitor runs when the dock is key. Returns true when the event was
  /// consumed and must not reach the target app.
  func handleExternalKeyEvent(_ event: NSEvent) -> Bool {
    guard !AppState.shared.isEditingItem else { return false }

    switch event.type {
    case .keyDown:
      return handleKeyDown(event) == nil
    case .flagsChanged:
      return handleFlagsChanged(event) == nil
    default:
      return false
    }
  }

  private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
    if isHotKeyCode(Int(event.keyCode)) {
      if let item = History.shared.pressedShortcutItem(for: event) {
        AppState.shared.navigator.select(item: item)
        let modifierFlags = NSEvent.ModifierFlags.currentModifierFlags
        Task { @MainActor in
          AppState.shared.history.select(item, flags: modifierFlags, source: .quickPaste)
        }
        return nil
      }

      if state == .opening {
        state = .cycle
        // Next 'if' will highlight next item and then return nil
      }

      if state == .cycle {
        AppState.shared.navigator.highlightNext(allowCycle: true)
        return nil
      }

      if state == .toggle && isHotKeyModifiers(event.modifierFlags) {
        close()
        return nil
      }
    }

    return event
  }

  private func handleFlagsChanged(_ event: NSEvent) -> NSEvent? {
    // If we are in cycle mode, releasing modifiers triggers a selection
    if state == .cycle && allModifiersReleased(event) {
      let modifierFlags = NSEvent.ModifierFlags.currentModifierFlags
      DispatchQueue.main.async {
        AppState.shared.select(flags: modifierFlags, source: .hotkeyRelease)
      }
      return nil
    }

    // Otherwise if in opening mode, enter toggle mode
    if state == .opening && allModifiersReleased(event) {
      state = .toggle
      return event
    }

    return event
  }

  private func isHotKeyCode(_ keyCode: Int) -> Bool {
    guard let shortcut = KeyboardShortcuts.Name.popup.shortcut else {
      return false
    }

    return shortcut.key?.rawValue == keyCode
  }

  private func isHotKeyModifiers(_ modifiers: NSEvent.ModifierFlags) -> Bool {
    guard let shortcut = KeyboardShortcuts.Name.popup.shortcut else {
      return false
    }

    return modifiers.intersection(.deviceIndependentFlagsMask) ==
      shortcut.modifiers.intersection(.deviceIndependentFlagsMask)
  }

  private func allModifiersReleased(_ event: NSEvent) -> Bool {
    return event.modifierFlags.isDisjoint(with: .deviceIndependentFlagsMask)
  }
}
