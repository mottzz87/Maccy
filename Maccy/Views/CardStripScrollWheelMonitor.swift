import AppKit
import SwiftUI

/// Drives the horizontal card strip with a vertical mouse wheel (ISS-436 / T-1139).
///
/// Behaviour:
/// - A vertical-dominant scroll while the pointer hovers over the card strip scrolls
///   the strip horizontally (wheel down reveals the later cards to the right).
/// - Horizontal-dominant gestures (trackpad / Magic Mouse sideways swipe) are returned
///   untouched so native horizontal scrolling, inertia and rubber-banding keep working.
/// - Events from any other window (Settings, menus, sheets, alerts) are ignored, as are
///   events while the popup panel is not visible/key or the pointer is outside the
///   strip's scroll view.
///
/// A single local `scrollWheel` monitor is registered only while the hosting panel is
/// key; it is removed when the panel resigns key, closes, or the view is dismantled, so
/// monitors cannot leak or be registered twice.
struct CardStripScrollWheelMonitor: NSViewRepresentable {
  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> HostView {
    let view = HostView()
    view.coordinator = context.coordinator
    return view
  }

  func updateNSView(_ nsView: HostView, context: Context) {
    nsView.coordinator = context.coordinator
  }

  static func dismantleNSView(_ nsView: HostView, coordinator: Coordinator) {
    coordinator.detach()
  }

  /// Anchor view only: its sole purpose is to tell the coordinator which window hosts
  /// the popup (the `FloatingPanel`).
  final class HostView: NSView {
    weak var coordinator: Coordinator?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      coordinator?.attach(to: window)
    }
  }

  final class Coordinator: NSObject {
    /// Points travelled horizontally per line of a discrete mouse wheel notch.
    /// Non-precise wheels report `scrollingDeltaY` in lines (typically ±1 per notch),
    /// so one notch advances roughly half a card (`Popup.cardWidth` is 256pt).
    private let pointsPerWheelLine: CGFloat = 120
    /// Maximum view-hierarchy depth searched for the strip's NSScrollView.
    private let maxSearchDepth = 32

    private var monitor: Any?
    private weak var observedWindow: NSWindow?

    func attach(to window: NSWindow?) {
      guard window !== observedWindow else {
        syncMonitorWithWindow()
        return
      }

      detach()
      guard let window else { return }
      observedWindow = window

      let center = NotificationCenter.default
      center.addObserver(
        self,
        selector: #selector(windowDidBecomeKey(_:)),
        name: NSWindow.didBecomeKeyNotification,
        object: window
      )
      center.addObserver(
        self,
        selector: #selector(windowDidResignKey(_:)),
        name: NSWindow.didResignKeyNotification,
        object: window
      )
      center.addObserver(
        self,
        selector: #selector(windowWillClose(_:)),
        name: NSWindow.willCloseNotification,
        object: window
      )
      // ISS-445 / T-1150: the dock is no longer key when it opens, so also sync
      // when the window actually appears on screen (occlusion state changes).
      center.addObserver(
        self,
        selector: #selector(windowDidChangeOcclusionState(_:)),
        name: NSWindow.didChangeOcclusionStateNotification,
        object: window
      )
      syncMonitorWithWindow()
    }

    func detach() {
      NotificationCenter.default.removeObserver(self)
      observedWindow = nil
      removeMonitor()
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
      syncMonitorWithWindow()
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
      removeMonitor()
    }

    @objc private func windowWillClose(_ notification: Notification) {
      removeMonitor()
    }

    @objc private func windowDidChangeOcclusionState(_ notification: Notification) {
      syncMonitorWithWindow()
    }

    private func syncMonitorWithWindow() {
      // ISS-445 / T-1150: the dock no longer becomes key when it opens, but
      // scroll-wheel events are delivered to the window under the pointer even
      // when it is not key, so the strip keeps scrolling while the dock is
      // visible.
      if let window = observedWindow, window.isVisible {
        installMonitor()
      } else {
        removeMonitor()
      }
    }

    private func installMonitor() {
      guard monitor == nil else { return }

      monitor = NSEvent.addLocalMonitorForEvents(
        matching: .scrollWheel,
        handler: handleScrollWheel
      )
    }

    private func removeMonitor() {
      guard let monitor else { return }

      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }

    private func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
      guard let window = observedWindow,
            event.window === window,
            window.isVisible else {
        return event
      }

      let deltaX = event.scrollingDeltaX
      let deltaY = event.scrollingDeltaY

      // Horizontal-dominant gestures (trackpad / Magic Mouse sideways swipe) and zero
      // deltas stay native: pass the event through untouched.
      guard deltaY != 0, abs(deltaY) > abs(deltaX) else {
        return event
      }

      guard let scrollView = horizontalScrollView(in: window, at: event.locationInWindow),
            let documentView = scrollView.documentView else {
        return event
      }

      let clipView = scrollView.contentView
      let visibleWidth = clipView.bounds.width
      let contentWidth = max(documentView.frame.width, documentView.bounds.width)
      let maxX = max(0, contentWidth - visibleWidth)
      // Empty list or content fits on one screen: nothing to scroll horizontally.
      guard maxX > 0.5 else { return event }

      // `scrollingDeltaY` already honours the user's natural/traditional scrolling
      // preference: negative means "scroll toward the end" (like scrolling down a
      // document), which maps to revealing cards further to the right (larger x).
      let horizontalDelta: CGFloat
      if event.hasPreciseScrollingDeltas {
        // Trackpad / Magic Mouse: deltas are in points → 1:1 smooth scrolling,
        // including momentum events that keep arriving after the fingers lift.
        horizontalDelta = -deltaY
      } else {
        // Discrete mouse wheel: deltas are in lines → step roughly half a card per
        // notch.
        horizontalDelta = -deltaY * pointsPerWheelLine
      }
      guard horizontalDelta != 0 else { return event }

      let currentX = clipView.bounds.origin.x
      let targetX = min(max(currentX + horizontalDelta, 0), maxX)
      if abs(targetX - currentX) > 0.01 {
        clipView.scroll(to: NSPoint(x: targetX, y: clipView.bounds.origin.y))
        scrollView.reflectScrolledClipView(clipView)
      }
      // Swallow the vertical wheel even at either end of the strip so it cannot fall
      // through to the vertical host hierarchy.
      return nil
    }

    /// Finds the horizontally scrollable NSScrollView whose frame contains the pointer.
    private func horizontalScrollView(
      in window: NSWindow,
      at locationInWindow: NSPoint
    ) -> NSScrollView? {
      guard let root = window.contentView else { return nil }
      return findScrollView(in: root, at: locationInWindow, depth: 0)
    }

    private func findScrollView(
      in view: NSView,
      at locationInWindow: NSPoint,
      depth: Int
    ) -> NSScrollView? {
      if depth > maxSearchDepth { return nil }

      if let scrollView = view as? NSScrollView,
         isHorizontalStripCandidate(scrollView, at: locationInWindow) {
        return scrollView
      }

      for subview in view.subviews {
        if let found = findScrollView(in: subview, at: locationInWindow, depth: depth + 1) {
          return found
        }
      }
      return nil
    }

    private func isHorizontalStripCandidate(
      _ scrollView: NSScrollView,
      at locationInWindow: NSPoint
    ) -> Bool {
      guard let documentView = scrollView.documentView else { return false }

      let point = scrollView.convert(locationInWindow, from: nil)
      guard scrollView.bounds.contains(point) else { return false }

      let visibleWidth = scrollView.contentView.bounds.width
      let contentWidth = max(documentView.frame.width, documentView.bounds.width)
      return contentWidth - visibleWidth > 0.5
    }
  }
}
