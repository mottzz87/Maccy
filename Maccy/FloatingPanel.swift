import AppKit
import Defaults
import SwiftUI

/// Pure focus-ownership rules for the tray dock (ISS-445 / T-1150).
///
/// Root cause of "clicking a card makes the input I was typing in lose focus
/// and auto-paste stops working":
/// 1. `FloatingPanel.open()` called `makeKey()` on the `.nonactivatingPanel`
///    and `ContentView` focused the search field on appear, so every open took
///    key-window status away from the previously active app's window. Because
///    Maccy itself was never the active app, AppKit had no activation
///    transition to give key-window status back to that window when the dock
///    closed — the user's input field stayed unfocused and ⌘V went nowhere.
/// 2. `Clipboard.pasteAfterPopupCloses()` called the deprecated
///    `activate(options: .activateIgnoringOtherApps)` without yielding
///    activation, which macOS 14+ cooperative activation can ignore, and then
///    posted ⌘V without checking which app was actually frontmost.
///
/// The rules below are pure so they can be unit-tested without a window server.
enum TrayFocusPolicy {
  /// Opening the dock must never make it key (it only becomes key when the
  /// user explicitly clicks the search field).
  static let requestsKeyOnOpen = false
  /// The dock is an auxiliary panel, never a main window.
  static let canBecomeMain = false
  /// Poll interval while waiting for the target app to become frontmost again.
  static let restorePollIntervalMilliseconds = 20
  /// Upper bound for the wait for `frontmostApplication == target`.
  static let restoreTimeoutMilliseconds = 500
  /// Extra time after the target is frontmost for its key window / first
  /// responder (the user's input field) to come back before ⌘V is posted.
  static let focusSettleMilliseconds = 100
  /// Settle used when the target app is unknown.
  static let unknownTargetSettleMilliseconds = 60

  /// The app that was frontmost when the dock opened is a usable paste target
  /// unless it is Maccy itself (or nothing).
  static func isUsableTarget(frontmostPID: pid_t?, ownPID: pid_t) -> Bool {
    guard let frontmostPID else { return false }
    return frontmostPID != ownPID
  }

  /// Whether we have to hand activation back to the target before pasting.
  static func needsActivation(targetPID: pid_t?, frontmostPID: pid_t?) -> Bool {
    guard let targetPID else { return false }
    return frontmostPID != targetPID
  }

  /// Why posting ⌘V must be aborted (`nil` means it is safe to post).
  /// Never post into Maccy itself, and never paste into a different app than
  /// the one the card was selected for.
  static func abortReason(frontmostPID: pid_t?, ownPID: pid_t, targetPID: pid_t?) -> String? {
    guard let frontmostPID else { return "noFrontmostApplication" }
    if frontmostPID == ownPID { return "frontmostIsMaccy" }
    if let targetPID, frontmostPID != targetPID { return "targetNotFrontmost" }
    return nil
  }

  /// `bundle(PID)` for the AutoPaste evidence log.
  static func describe(_ app: NSRunningApplication?) -> String {
    guard let app else { return "nil(-1)" }
    return "\(app.bundleIdentifier ?? "unknown")(\(app.processIdentifier))"
  }

  static func describePID(_ pid: pid_t?) -> String {
    guard let pid else { return "nil(-1)" }
    return "pid(\(pid))"
  }
}

// An NSPanel subclass that implements floating panel traits.
// https://stackoverflow.com/questions/46023769/how-to-show-a-window-without-stealing-focus-on-macos
class FloatingPanel<Content: View>: NSPanel, NSWindowDelegate {
  var isPresented: Bool = false
  var statusBarButton: NSStatusBarButton?
  let onClose: () -> Void
  /// Global mouse-down monitor that dismisses the non-key dock when the user
  /// clicks into another app (ISS-445 / T-1150). Without it a dock that never
  /// becomes key would have no `resignKey()` to close it.
  private var outsideClickMonitor: Any?
  /// Keyboard interceptor active only while presented (ISS-452 / T-1160).
  private let keyboardTap = TrayKeyboardTap()

  // Explicit (nonisolated) deinit works around a Swift 6.3.3 / Xcode 26.6 compiler crash
  // in the SIL EarlyPerfInliner pass on the synthesized MainActor-isolated deinit of this
  // generic class when MACOSX_DEPLOYMENT_TARGET < 15.4 (swiftlang/swift#88173).
  deinit {}

  override var isMovable: Bool {
    get { Defaults[.popupPosition] != .statusItem }
    set {}
  }

  init(
    contentRect: NSRect,
    identifier: String = "",
    statusBarButton: NSStatusBarButton? = nil,
    onClose: @escaping () -> Void,
    view: () -> Content
  ) {
    self.onClose = onClose

    super.init(
        contentRect: contentRect,
        styleMask: [.nonactivatingPanel, .resizable, .closable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )

    self.statusBarButton = statusBarButton
    self.identifier = NSUserInterfaceItemIdentifier(identifier)

    Defaults[.windowSize] = contentRect.size
    delegate = self

    animationBehavior = .none
    isFloatingPanel = true
    // ISS-445 / T-1150: only become key when a control that needs text input
    // (the search field) is clicked — not when the dock is shown or a card is
    // clicked.
    becomesKeyOnlyIfNeeded = true
    // TODO: Automatically detect Chrome autofill that uses window layer 999 and set to screenSaver (1000). See #1403.
    level = .statusBar
    collectionBehavior = [.auxiliary, .stationary, .moveToActiveSpace, .fullScreenAuxiliary]
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    hidesOnDeactivate = false
    backgroundColor = .clear
    titlebarSeparatorStyle = .none

    // Hide all traffic light buttons
    standardWindowButton(.closeButton)?.isHidden = true
    standardWindowButton(.miniaturizeButton)?.isHidden = true
    standardWindowButton(.zoomButton)?.isHidden = true

    contentView = FirstMouseHostingView(
      rootView: FloatingPanelRootView(
        content: view(),
        onWindowDragEnded: { [weak self] in
          self?.saveWindowPosition()
        }
      )
    )
    applyRoundedCorners()
  }

  private func applyRoundedCorners() {
    let radius = Popup.dockCornerRadius

    for view in [contentView, contentView?.superview].compactMap({ $0 }) {
      view.wantsLayer = true
      view.layer?.cornerRadius = radius
      view.layer?.cornerCurve = .continuous
      view.layer?.masksToBounds = true
    }
  }

  func toggle(height: CGFloat, at popupPosition: PopupPosition = Defaults[.popupPosition]) {
    if isPresented {
      close()
    } else {
      open(height: height, at: popupPosition)
    }
  }

  func open(height: CGFloat, at popupPosition: PopupPosition = Defaults[.popupPosition]) {
    let ownPID = ProcessInfo.processInfo.processIdentifier
    let frontmostBefore = NSWorkspace.shared.frontmostApplication
    AutoPasteLog.logger.notice(
      "openBefore frontmost=\(TrayFocusPolicy.describe(frontmostBefore), privacy: .public) maccyActive=\(NSApp.isActive, privacy: .public) keyWindow=\(self.isKeyWindow, privacy: .public) panelKey=\(self.isKeyWindow, privacy: .public)"
    )

    // Remember which application had focus before the popup opened, so the
    // paste after a card click can be delivered to it (ISS-438 / T-1141).
    // Never overwrite the target with Maccy itself.
    if let frontmostBefore,
       TrayFocusPolicy.isUsableTarget(frontmostPID: frontmostBefore.processIdentifier, ownPID: ownPID) {
      AppState.shared.popup.previousApplication = frontmostBefore
    }
    AppState.shared.popup.notePopupOpened()

    let visibleFrame = (NSScreen.forPopup ?? NSScreen.main)?.visibleFrame
    let dockWidth = visibleFrame.map { Popup.dockWidth(forScreenWidth: $0.width) } ?? Defaults[.windowSize].width
    var size = Defaults[.windowSize]
    size.width = dockWidth
    if size.height < Popup.dockMinimumHeight || size.height > Popup.dockMaximumHeight {
      size.height = Popup.dockMaximumHeight
    }
    Defaults[.windowSize] = size

    let miniumHeight: CGFloat = AppState.shared.popup.minimumHeight
    let finalWidth = min(dockWidth, visibleFrame?.width ?? dockWidth)
    let finalHeight = max(min(height, size.height), miniumHeight)
    setContentSize(NSSize(width: finalWidth, height: finalHeight))
    if let visibleFrame {
      // Paste-style dock: pinned to the bottom edge of the screen and centered
      // horizontally; the card strip owns the full dock width (no preview sidebar).
      let originX = visibleFrame.midX - finalWidth / 2
      setFrameOrigin(NSPoint(x: originX, y: visibleFrame.minY))
    } else {
      setFrameOrigin(popupPosition.origin(size: frame.size, statusBarButton: statusBarButton))
    }
    // ISS-445 / T-1150: show the dock without activating Maccy and WITHOUT
    // `makeKey()`. The dock stays a non-key, non-activating panel so the app
    // the user was typing in keeps its key window and its input focus. The
    // panel only becomes key when the user clicks the search field
    // (`becomeKeyForSearchInput()`).
    orderFrontRegardless()
    startOutsideClickMonitor()
    isPresented = true
    if let concrete = self as? FloatingPanel<ContentView> {
      keyboardTap.start(panel: concrete)
    }

    AutoPasteLog.logger.notice(
      "openAfter frontmost=\(TrayFocusPolicy.describe(NSWorkspace.shared.frontmostApplication), privacy: .public) isKeyWindow=\(self.isKeyWindow, privacy: .public) maccyActive=\(NSApp.isActive, privacy: .public) panelMain=\(self.isMainWindow, privacy: .public) requestsKeyOnOpen=\(TrayFocusPolicy.requestsKeyOnOpen, privacy: .public)"
    )

    if popupPosition == .statusItem {
      DispatchQueue.main.async {
        self.statusBarButton?.isHighlighted = true
      }
    }
  }

  /// Makes the dock key — ONLY for explicit text input (a click on the search
  /// field). Everything else keeps the dock non-key (ISS-445 / T-1150).
  func becomeKeyForSearchInput() {
    guard isPresented, !isKeyWindow else { return }
    AutoPasteLog.logger.notice(
      "dockKeyForSearch frontmost=\(TrayFocusPolicy.describe(NSWorkspace.shared.frontmostApplication), privacy: .public) maccyActive=\(NSApp.isActive, privacy: .public)"
    )
    makeKey()
  }

  private func startOutsideClickMonitor() {
    guard outsideClickMonitor == nil else { return }
    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.isPresented else { return }
        self.close()
      }
    }
  }

  private func stopOutsideClickMonitor() {
    guard let outsideClickMonitor else { return }
    NSEvent.removeMonitor(outsideClickMonitor)
    self.outsideClickMonitor = nil
  }

  func verticallyResize(to newHeight: CGFloat) {
    var newSize = frame.size
    newSize.height = newHeight
    var newOrigin = frame.origin
    if let visibleFrame = (screen ?? NSScreen.forPopup ?? NSScreen.main)?.visibleFrame {
      // Keep the dock's bottom edge pinned to the bottom of the screen.
      newOrigin.y = visibleFrame.minY
    } else {
      newOrigin.y += (frame.height - newSize.height)
    }

    NSAnimationContext.runAnimationGroup { (context) in
      context.duration = 0.2
      animator().setFrame(NSRect(origin: newOrigin, size: newSize), display: true)
    }
  }

  func determinePreviewPlacement() {
    let preview = AppState.shared.preview
    guard !preview.state.isOpen else { return }
    let newSize = preview.computeSizeWithPreview(frame.size, state: .open)
    preview.placement = preview.computePlacement(window: self, for: newSize)
  }

  func saveWindowPosition() {
    if let screenFrame = screen?.visibleFrame {
      let width = frame.width

      let anchorX = frame.minX + width / 2 - screenFrame.minX
      let anchorY = frame.maxY - screenFrame.minY
      Defaults[.windowPosition] = NSPoint(x: anchorX / screenFrame.width, y: anchorY / screenFrame.height)
    }
  }

  func saveWindowFrame(frame: NSRect) {
    Defaults[.windowSize] = frame.size
    saveWindowPosition()
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    var finalFrameSize = frameSize
    finalFrameSize.width = max(finalFrameSize.width, Popup.dockMinimumWidth)

    if !AppState.shared.preview.state.isAnimating {
      saveWindowFrame(frame: NSRect(origin: frame.origin, size: frame.size))
    }

    let minimumHeight = AppState.shared.popup.minimumHeight
    finalFrameSize.height = max(finalFrameSize.height, minimumHeight)

    return finalFrameSize
  }

  func windowWillMove(_ notification: Notification) {
    determinePreviewPlacement()
  }

  func windowDidMove(_ notification: Notification) {
    determinePreviewPlacement()
  }

  func windowWillStartLiveResize(_ notification: Notification) {
    AppState.shared.preview.cancelAutoOpen()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    AppState.shared.preview.startAutoOpen()
    AppState.shared.preview.endResize()
  }

  func windowDidBecomeKey(_ notification: Notification) {
    AppState.shared.preview.enableAutoOpen()

    if AppState.shared.navigator.leadHistoryItem != nil {
      AppState.shared.preview.startAutoOpen()
    }
  }

  func windowDidResignKey(_ notification: Notification) {
    AppState.shared.preview.disableAutoOpen()
  }

  // Close automatically when out of focus, e.g. outside click.
  override func resignKey() {
    super.resignKey()
    // Don't hide while a modal interaction from this panel is active.
    if NSApp.alertWindow == nil && !AppState.shared.suppressPopupAutoClose {
      close()
    }
  }

  override func close() {
    // `resignKey()` also calls `close()`; make close idempotent so the close
    // triggered by a selection is not reset/called twice (ISS-438 / T-1141).
    guard isPresented else { return }
    isPresented = false
    keyboardTap.stop()
    stopOutsideClickMonitor()
    let wasKey = isKeyWindow
    AppState.shared.popup.lastClosePanelWasKey = wasKey
    if wasKey {
      // ISS-445 / T-1150: drop the search field as first responder and resign
      // key BEFORE ordering out, so AppKit can hand key-window status back to
      // the still-active target app's window.
      _ = makeFirstResponder(nil)
      resignKey()
    }
    super.close()
    let appState = AppState.shared
    appState.preview.state = .closed
    appState.isEditingItem = false
    appState.navigator.isDragAndDropInProgress = false
    appState.navigator.isManualMultiSelect = false
    statusBarButton?.isHighlighted = false
    onClose()
  }

  // Allow text inputs inside the panel can receive focus
  override var canBecomeKey: Bool {
    return true
  }

  // The dock is an auxiliary panel, never a main window (ISS-445 / T-1150).
  override var canBecomeMain: Bool {
    return TrayFocusPolicy.canBecomeMain
  }
}

/// Hosting view that delivers the very first click even when the panel is not
/// key yet. Without this the click was sometimes swallowed just to make the
/// window key, so a single click needed a second click to paste
/// (ISS-438 / T-1141). `NSWindow` itself has no `acceptsFirstMouse`, so the
/// override belongs on the content view that receives the mouse event.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    return true
  }
}

private struct FloatingPanelRootView<Content: View>: View {
  @State private var appState = AppState.shared

  let content: Content
  let onWindowDragEnded: () -> Void

  var body: some View {
    content
      // The safe area is ignored because the title bar still interferes with the geometry
      .ignoresSafeArea()
      .gesture(
        DragGesture()
          .onEnded { _ in
            onWindowDragEnded()
          }
      )
  }
}

// MARK: - Tray keyboard flow while non-key (ISS-452 / T-1160)

extension Notification.Name {
  /// Posted when direct typing routes into search: ContentView focuses the
  /// search field so IME composition works from then on.
  static let maccyFocusSearch = Notification.Name("maccyFocusSearch")
}

/// Pure classification of tray keys, unit-testable without an event tap.
enum TrayKeyAction: Equatable {
  case pass
  case moveNext
  case movePrevious
  case selectCurrent
  case closeOrClearSearch
  case editTags
  case quickPaste(Int)
  case typeSearch(String)
  case deleteSearchChar
  case focusSearch
  case swallow
}

enum TrayKeyClassifier {
  static func action(
    keyCode: Int64,
    flags: NSEvent.ModifierFlags,
    characters: String?,
    charactersIgnoringModifiers: String?
  ) -> TrayKeyAction {
    let mods = flags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
    switch keyCode {
    case 53 where mods.isEmpty: // esc
      return .closeOrClearSearch
    case 36, 76: // return / keypad enter
      return mods.isDisjoint(with: [.control, .option]) ? .selectCurrent : .pass
    case 124, 125: // right / down
      return mods.isEmpty ? .moveNext : .pass
    case 123, 126: // left / up
      return mods.isEmpty ? .movePrevious : .pass
    case 48: // tab
      return mods.isEmpty ? .moveNext : .pass
    case 51: // delete (backspace)
      return mods.isEmpty ? .deleteSearchChar : .pass
    default:
      break
    }
    // ⌘T tags, ⌘V/⌘A route into search instead of the target app.
    if mods == [.command], let chars = charactersIgnoringModifiers?.lowercased() {
      if chars == "t" { return .editTags }
      if chars == "v" || chars == "a" { return .focusSearch }
      if let digit = Int(chars), (1...9).contains(digit) {
        return .quickPaste(digit)
      }
    }
    // Quick-paste modifier may be configured to Option/Control (+Shift plain).
    if !mods.isDisjoint(with: [.command, .option, .control]),
       let chars = charactersIgnoringModifiers,
       let digit = Int(chars), (1...9).contains(digit),
       mods.isSubset(of: [.command, .option, .control, .shift]) {
      return .quickPaste(digit)
    }
    // Direct typing (no command/control/option) goes to search.
    if mods.isDisjoint(with: [.command, .control, .option]),
       let characters, !characters.isEmpty,
       characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
      return .typeSearch(characters)
    }
    return .pass
  }
}

/// Scope-strict keyboard interceptor: enabled only while the tray is
/// presented and non-key, so ←/→/⏎/Esc/⌘1-9/⌘T/typing work without clicking
/// the search field and never land in the target app (ISS-452 / T-1160).
/// Disabled the moment the tray closes (zero swallowed keys afterwards) and
/// bypassed while the panel is key (SwiftUI onKeyPress owns keys then, IME
/// included) or a sheet/alert is editing. Without Accessibility trust the
/// tap simply fails to create and the tray degrades to click-to-focus.
final class TrayKeyboardTap {
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  weak var panel: FloatingPanel<ContentView>?

  func start(panel: FloatingPanel<ContentView>) {
    self.panel = panel
    guard tap == nil else {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return
    }
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
    let callback: CGEventTapCallBack = { _, type, event, refcon in
      guard let refcon else { return Unmanaged.passUnretained(event) }
      let tap = Unmanaged<TrayKeyboardTap>.fromOpaque(refcon).takeUnretainedValue()
      return tap.handle(type: type, event: event)
    }
    guard let created = CGEvent.tapCreate(
      tap: .cgSessionEventTap,
      place: .headInsertEventTap,
      options: .defaultTap,
      eventsOfInterest: mask,
      callback: callback,
      userInfo: Unmanaged.passUnretained(self).toOpaque()
    ) else {
      AutoPasteLog.logger.notice("trayKeyboardTap unavailable (no Accessibility trust?)")
      return
    }
    tap = created
    source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
    if let source {
      CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
    CGEvent.tapEnable(tap: created, enable: true)
  }

  func stop() {
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
    }
  }

  private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap, panel?.isPresented == true {
        CGEvent.tapEnable(tap: tap, enable: true)
      }
      return Unmanaged.passUnretained(event)
    }
    guard type == .keyDown, let panel, panel.isPresented, !panel.isKeyWindow,
          NSApp.alertWindow == nil else {
      return Unmanaged.passUnretained(event)
    }
    // Synthetic ⌘V we post ourselves must never be intercepted.
    if event.getIntegerValueField(.eventSourceUnixProcessID)
        == Int64(ProcessInfo.processInfo.processIdentifier) {
      return Unmanaged.passUnretained(event)
    }
    let handled = MainActor.assumeIsolated { () -> Bool in
      guard !AppState.shared.isEditingItem else { return false }
      guard let nsEvent = NSEvent(cgEvent: event) else { return false }
      return TrayKeyboardActions.handle(nsEvent, panel: panel)
    }
    return handled ? nil : Unmanaged.passUnretained(event)
  }
}

@MainActor
enum TrayKeyboardActions {
  static func handle(_ event: NSEvent, panel: FloatingPanel<ContentView>) -> Bool {
    let appState = AppState.shared
    let action = TrayKeyClassifier.action(
      keyCode: Int64(event.keyCode),
      flags: event.modifierFlags,
      characters: event.characters,
      charactersIgnoringModifiers: event.charactersIgnoringModifiers
    )
    switch action {
    case .pass:
      return handleChord(event, appState: appState)
    case .swallow:
      return true
    case .moveNext:
      CardStripState.shared.stepSelection(delta: 1, appState: appState)
    case .movePrevious:
      CardStripState.shared.stepSelection(delta: -1, appState: appState)
    case .selectCurrent:
      appState.select(flags: event.modifierFlags, source: .returnKey)
    case .closeOrClearSearch:
      if !appState.history.searchQuery.isEmpty {
        appState.history.searchQuery = ""
      } else {
        appState.popup.close()
      }
    case .editTags:
      if let lead = appState.navigator.leadHistoryItem {
        CardStripState.shared.tagEditorItemID = lead.id
      }
    case .quickPaste(let digit):
      return quickPaste(digit: digit, flags: event.modifierFlags, appState: appState)
    case .typeSearch(let text):
      appState.history.searchQuery += text
      panel.becomeKeyForSearchInput()
      NotificationCenter.default.post(name: .maccyFocusSearch, object: nil)
    case .deleteSearchChar:
      if !appState.history.searchQuery.isEmpty {
        _ = appState.history.searchQuery.popLast()
      }
    case .focusSearch:
      panel.becomeKeyForSearchInput()
      NotificationCenter.default.post(name: .maccyFocusSearch, object: nil)
    }
    return true
  }

  private static func quickPaste(
    digit: Int,
    flags: NSEvent.ModifierFlags,
    appState: AppState
  ) -> Bool {
    let mods = flags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
    let visible = CardStripState.shared.visibleItems
    // Prefer the card actually showing ⌘<digit> in the current strip.
    let item = visible.first { candidate in
      candidate.shortcuts.contains {
        $0.modifierFlags == mods
          && SauceKey.digit(for: $0) == digit
      }
    } ?? (visible.indices.contains(digit - 1) && mods == HistoryItemAction.quickPasteFlags
      ? visible[digit - 1] : nil)
    guard let item else { return true }
    appState.navigator.select(item: item)
    appState.history.select(item, flags: mods, source: .quickPaste)
    return true
  }

  /// Remaining configured chords (pin, preview, category, delete, …).
  private static func handleChord(_ event: NSEvent, appState: AppState) -> Bool {
    switch KeyChord(event) {
    case .pinOrUnpin:
      appState.togglePin()
    case .togglePreview:
      appState.preview.togglePreview()
    case .nextCategory:
      CardStripState.shared.stepCategory(delta: 1)
    case .previousCategory:
      CardStripState.shared.stepCategory(delta: -1)
    case .openPreferences:
      appState.openPreferences()
    case .deleteCurrentItem:
      appState.deleteSelection()
    case .clearSearch:
      appState.history.searchQuery = ""
    case .moveToFirst:
      appState.navigator.highlightFirst()
    case .moveToLast:
      appState.navigator.highlightLast()
    default:
      return false
    }
    return true
  }
}

/// Digit shown by a shortcut (Sauce `Key` cases are named one...nine).
enum SauceKey {
  private static let digits: [String: Int] = [
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
    "six": 6, "seven": 7, "eight": 8, "nine": 9
  ]

  static func digit(for shortcut: KeyShortcut) -> Int? {
    guard let key = shortcut.key else { return nil }
    return digits[String(describing: key)]
  }
}
