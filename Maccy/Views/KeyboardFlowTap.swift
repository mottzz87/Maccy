import AppKit
import ApplicationServices
import CoreGraphics
import os
import Sauce

extension Notification.Name {
  /// Posted when direct typing routes into search: `ContentView` focuses the
  /// search field so IME composition works from then on (ISS-452 / T-1160,
  /// reused by the T-1162 keyboard tap).
  static let maccyFocusSearch = Notification.Name("maccyFocusSearch")
}

/// Diagnostics for the dock keyboard tap (ISS-453 / T-1162). Inspect with:
/// `log stream --predicate 'subsystem == "org.p0deje.Maccy" AND category == "KeyboardFlow"'`
nonisolated enum KeyboardFlowLog {
  static let logger = Logger(subsystem: "org.p0deje.Maccy", category: "KeyboardFlow")
}

/// Why the dock keyboard tap leaves an event alone.
nonisolated enum TrayKeyPassthroughReason: Equatable, Sendable {
  case dockNotPresented
  case dockIsKey
  case editingItem
  case modalActive
  case menuTracking
}

/// What the tap does with a keyboard event while the dock is on screen.
nonisolated enum TrayKeyDecision: Equatable, Sendable {
  /// The event goes to the target app untouched.
  case passThrough(TrayKeyPassthroughReason)
  /// The dock owns the keyboard right now: the tap may consume the event.
  case dockOwnsKeyboard
}

/// Pure interception rules for the non-key dock (ISS-445 / T-1150 kept the dock
/// non-key on open so it never steals focus from the target app). Unit-testable
/// without a window server.
nonisolated enum TrayKeyPolicy {
  /// The tap may only look at keyboard events while the dock is on screen and
  /// NOT key, no editor sheet / alert is up and no menu is tracking. In every
  /// other state every event is passed through unchanged.
  static func decision(
    isPresented: Bool,
    isDockKey: Bool,
    isEditingItem: Bool,
    hasModalWindow: Bool,
    isMenuTracking: Bool
  ) -> TrayKeyDecision {
    if !isPresented { return .passThrough(.dockNotPresented) }
    if isDockKey { return .passThrough(.dockIsKey) }
    if isEditingItem { return .passThrough(.editingItem) }
    if hasModalWindow { return .passThrough(.modalActive) }
    if isMenuTracking { return .passThrough(.menuTracking) }
    return .dockOwnsKeyboard
  }

  /// Printable, un-modified character → type-to-search: the dock becomes key
  /// for text input (the same state a click on the search field produces) and
  /// the character goes into the search field.
  static func isTypeToSearch(
    characters: String?,
    modifierFlags: NSEvent.ModifierFlags
  ) -> Bool {
    let blockers: NSEvent.ModifierFlags = [.command, .control, .option]
    guard modifierFlags.intersection(blockers).isEmpty else { return false }
    guard let characters, !characters.isEmpty else { return false }
    return characters.unicodeScalars.allSatisfy { scalar in
      scalar.value >= 0x20 && scalar.value != 0x7F
    }
  }

  /// ⌘1…⌘9 (quick-paste slots) must never reach the target app while the dock
  /// is open, even when no card occupies that slot.
  static func isQuickPasteSlot(
    characters: String?,
    modifierFlags: NSEvent.ModifierFlags
  ) -> Bool {
    let flags = modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
    guard flags == [.command] else { return false }
    guard let characters, characters.count == 1, let first = characters.first else { return false }
    return "123456789".contains(first)
  }

  /// Plain Backspace / forward-delete (key code 51 / 117) with no command,
  /// control or option modifier: edits the search field instead of reaching
  /// the target app.
  static func isPlainDelete(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Bool {
    guard keyCode == 51 || keyCode == 117 else { return false }
    let blockers: NSEvent.ModifierFlags = [.command, .control, .option]
    return modifierFlags.intersection(blockers).isEmpty
  }
}

/// Nonisolated C entry point for the event tap: the callback runs on the main
/// run loop (`CFRunLoopGetMain`), so hopping to the main actor with
/// `MainActor.assumeIsolated` is synchronous and safe.
private nonisolated func keyboardFlowTapCallback(
  _ proxy: CGEventTapProxy,
  _ type: CGEventType,
  _ event: CGEvent,
  _ refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
  guard let refcon else { return Unmanaged.passUnretained(event) }
  // Swift 6: only Sendable values (addresses / raw value) may cross into the
  // main-actor closure. The pointers are valid for the whole synchronous
  // callback, so rebuilding them inside is safe.
  let refconAddress = UInt(bitPattern: refcon)
  let eventAddress = UInt(bitPattern: Unmanaged.passUnretained(event).toOpaque())
  let typeRaw = type.rawValue
  let consumed: Bool = MainActor.assumeIsolated {
    guard let refconPointer = UnsafeMutableRawPointer(bitPattern: refconAddress),
          let eventPointer = UnsafeMutableRawPointer(bitPattern: eventAddress) else {
      return false
    }
    let tap = Unmanaged<KeyboardFlowTap>.fromOpaque(refconPointer).takeUnretainedValue()
    let cgEvent = Unmanaged<CGEvent>.fromOpaque(eventPointer).takeUnretainedValue()
    return tap.handle(type: CGEventType(rawValue: typeRaw) ?? .null, event: cgEvent)
  }
  return consumed ? nil : Unmanaged.passUnretained(event)
}

/// Session-level keyboard tap that gives the dock its keys while it is on
/// screen but NOT key (ISS-453 / T-1162).
///
/// Background: PR #14 / ISS-445 made the dock open non-key so it never takes
/// key-window status away from the app the user is typing in; that fixed
/// auto-paste but left arrows / Return / Esc / typing / ⌘1-9 going to the
/// target app until the search field was clicked.
///
/// Lifecycle:
/// - installed in `FloatingPanel.open()` (after the panel is on screen);
/// - active only while the panel is presented, not key, no editor sheet /
///   alert is up and no menu is tracking (`TrayKeyPolicy`);
/// - removed synchronously at the top of `FloatingPanel.close()`, before any
///   auto-paste runs, so after close it cannot see or swallow a single key
///   event.
///
/// Why this does not re-introduce the PR #14 focus regression: opening the
/// dock still never calls `makeKey()` and never activates Maccy. The tap only
/// filters keyboard events while the panel is present and never moves focus.
/// The single path that makes the dock key is the user starting to type (an
/// explicit request for text input — the same state a click on the search
/// field already produced, which PR #14's close path already handles with
/// `makeFirstResponder(nil)` / `resignKey()` and the cooperative-activation
/// restore before ⌘V).
@MainActor
final class KeyboardFlowTap {
  static let shared = KeyboardFlowTap()

  private var tap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var menuObservers: [NSObjectProtocol] = []
  private var menuTrackingCount = 0

  private init() {}

  /// True when the tap is installed and enabled.
  var isActive: Bool { tap != nil }

  /// Installs the tap for the lifetime of one dock presentation. Does nothing
  /// when Accessibility is not granted (the dock then falls back to the
  /// pre-existing behaviour: click the search field to give it keys) — it
  /// never blocks or swallows anything without the grant.
  func installIfNeeded() {
    guard tap == nil else { return }
    guard AXIsProcessTrusted() else {
      KeyboardFlowLog.logger.notice("install skipped reason=accessibility-not-granted")
      return
    }
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
      | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
    guard let port = CGEvent.tapCreate(
      tap: .cgSessionEventTap,
      place: .headInsertEventTap,
      options: .defaultTap,
      eventsOfInterest: mask,
      callback: keyboardFlowTapCallback,
      userInfo: Unmanaged.passUnretained(self).toOpaque()
    ) else {
      KeyboardFlowLog.logger.notice("install failed reason=tapCreate-nil axTrusted=true")
      return
    }
    guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
      CFMachPortInvalidate(port)
      KeyboardFlowLog.logger.notice("install failed reason=runloop-source-nil")
      return
    }
    tap = port
    runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    observeMenuTracking()
    KeyboardFlowLog.logger.notice("install ok axTrusted=true")
  }

  /// Removes the tap immediately (`FloatingPanel.close()`).
  func uninstall() {
    if let port = tap {
      CGEvent.tapEnable(tap: port, enable: false)
      if let source = runLoopSource {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
      }
      CFMachPortInvalidate(port)
      KeyboardFlowLog.logger.notice("uninstall ok")
    }
    tap = nil
    runLoopSource = nil
    stopObservingMenuTracking()
    menuTrackingCount = 0
  }

  /// Menus (tag pill right-click menu, card context menu) run their own key
  /// loop; while one is tracking the tap passes every key through so arrows /
  /// Return / Esc still drive the menu.
  private func observeMenuTracking() {
    guard menuObservers.isEmpty else { return }
    let center = NotificationCenter.default
    menuObservers.append(
      center.addObserver(
        forName: NSMenu.didBeginTrackingNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.menuTrackingCount += 1
        }
      }
    )
    menuObservers.append(
      center.addObserver(
        forName: NSMenu.didEndTrackingNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.menuTrackingCount = max(0, self.menuTrackingCount - 1)
        }
      }
    )
  }

  private func stopObservingMenuTracking() {
    let center = NotificationCenter.default
    menuObservers.forEach(center.removeObserver)
    menuObservers.removeAll()
  }

  // MARK: - Event handling (main actor, main thread)

  /// Called from the tap callback on the main thread. Returns true when the
  /// event was consumed by the dock and must be dropped (not reach the target
  /// app).
  func handle(type: CGEventType, event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      // The system disabled the tap (slow callback or user input); re-enable
      // it for the rest of this dock presentation. The event itself passes.
      if let port = tap {
        CGEvent.tapEnable(tap: port, enable: true)
      }
      KeyboardFlowLog.logger.notice("tap re-enabled reason=systemDisabled")
      return false
    }

    guard let panel = AppState.shared.appDelegate?.panel else { return false }
    let decision = TrayKeyPolicy.decision(
      isPresented: panel.isPresented,
      isDockKey: panel.isKeyWindow,
      isEditingItem: AppState.shared.isEditingItem,
      hasModalWindow: NSApp.modalWindow != nil || NSApp.alertWindow != nil,
      isMenuTracking: menuTrackingCount > 0
    )
    guard decision == .dockOwnsKeyboard else { return false }
    // Synthetic events Maccy itself posts (e.g. the auto-paste ⌘V) must never
    // be intercepted, even if one arrives while the dock is still closing.
    if event.getIntegerValueField(.eventSourceUnixProcessID)
        == Int64(ProcessInfo.processInfo.processIdentifier) {
      return false
    }
    guard let nsEvent = NSEvent(cgEvent: event) else { return false }

    switch type {
    case .flagsChanged:
      let consumed = AppState.shared.popup.handleExternalKeyEvent(nsEvent)
      if consumed {
        KeyboardFlowLog.logger.notice("flagsChanged consumed action=hotkey-cycle")
      }
      return consumed
    case .keyDown:
      return handleKeyDown(nsEvent)
    default:
      return false
    }
  }

  private func handleKeyDown(_ nsEvent: NSEvent) -> Bool {
    let appState = AppState.shared

    // 1. Same first pass as the local key monitor when the dock is key:
    //    quick-paste slots (⌘1-9) and the hotkey press-and-hold cycle.
    if appState.popup.handleExternalKeyEvent(nsEvent) {
      logKey(nsEvent, action: "popup-handled")
      return true
    }

    // 2. KeyChord actions (arrows, Return, Esc, ⌘, …) through the same chord
    //    table the key-window path uses.
    let chord = KeyChord(nsEvent)
    if DockChordHandler.handle(chord, appState: appState) {
      logKey(nsEvent, action: "chord")
      return true
    }

    // 3. ⌘1-9 with no card in that slot: still never leak to the target app.
    if TrayKeyPolicy.isQuickPasteSlot(
      characters: nsEvent.charactersIgnoringModifiers,
      modifierFlags: nsEvent.modifierFlags
    ) {
      logKey(nsEvent, action: "quick-paste-empty-slot")
      return true
    }

    // 4. Plain Backspace edits the search field (never reaches the target app).
    if TrayKeyPolicy.isPlainDelete(keyCode: nsEvent.keyCode, modifierFlags: nsEvent.modifierFlags) {
      if !appState.history.searchQuery.isEmpty {
        appState.history.searchQuery = String(appState.history.searchQuery.dropLast())
      }
      logKey(nsEvent, action: "backspace")
      return true
    }

    // 5. Plain typing starts search: make the dock key for text input (the
    //    same state a click on the search field produces) and feed the
    //    character into the search field. Every following keystroke goes
    //    through the regular key-window path (the tap passes through while
    //    the dock is key).
    let typed = typedCharacters(for: nsEvent)
    if TrayKeyPolicy.isTypeToSearch(
      characters: typed,
      modifierFlags: nsEvent.modifierFlags
    ) {
      let text = typed ?? ""
      appState.appDelegate?.panel?.becomeKeyForSearchInput()
      appState.history.searchQuery = appState.history.searchQuery + text
      NotificationCenter.default.post(name: .maccyFocusSearch, object: nil)
      KeyboardFlowLog.logger.notice(
        "keyDown key=\(Int(nsEvent.keyCode), privacy: .public) action=typeToSearch length=\(text.count, privacy: .public)"
      )
      return true
    }

    // 6. Anything else (⌘C, ⌘V, function keys, …) is the user's normal
    //    shortcut: leave it to the target app, exactly as before the tap.
    logKey(nsEvent, action: "passthrough")
    return false
  }

  /// Characters typed by this key event. An NSEvent built from a raw CGEvent
  /// does not always carry the translated characters, so fall back to Sauce's
  /// layout-aware mapping of the virtual key code.
  private func typedCharacters(for event: NSEvent) -> String? {
    if let characters = event.characters, !characters.isEmpty {
      return characters
    }
    return Sauce.shared.character(for: Int(event.keyCode), modifiers: .cocoa([]))
  }

  private func logKey(_ event: NSEvent, action: String) {
    KeyboardFlowLog.logger.notice(
      "keyDown key=\(Int(event.keyCode), privacy: .public) action=\(action, privacy: .public) dockKey=false"
    )
  }
}
