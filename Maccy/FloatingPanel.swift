import Defaults
import SwiftUI

// An NSPanel subclass that implements floating panel traits.
// https://stackoverflow.com/questions/46023769/how-to-show-a-window-without-stealing-focus-on-macos
class FloatingPanel<Content: View>: NSPanel, NSWindowDelegate {
  var isPresented: Bool = false
  var statusBarButton: NSStatusBarButton?
  let onClose: () -> Void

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
    // Remember which application had focus before the popup took key, so the
    // paste after a card click can be delivered to it (ISS-438 / T-1141).
    // The panel is non-activating, so frontmost usually stays the target app;
    // never overwrite the target with Maccy itself.
    if let frontmost = NSWorkspace.shared.frontmostApplication,
       frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      AppState.shared.popup.previousApplication = frontmost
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
    orderFrontRegardless()
    makeKey()
    isPresented = true

    if popupPosition == .statusItem {
      DispatchQueue.main.async {
        self.statusBarButton?.isHighlighted = true
      }
    }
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
