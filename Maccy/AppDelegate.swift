import Defaults
import KeyboardShortcuts
import Sparkle
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
  nonisolated static let isTesting = CommandLine.arguments.contains("enable-testing")
  var panel: FloatingPanel<ContentView>!

  @objc
  private lazy var statusItem: NSStatusItem = {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.behavior = .removalAllowed
    statusItem.button?.action = #selector(performStatusItemClick)
    // Receive right clicks as well so the status item can show a context menu
    // while a normal left click keeps toggling the dock (ISS-432 / T-1133).
    _ = statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    statusItem.button?.image = Defaults[.menuIcon].image
    statusItem.button?.imagePosition = .imageLeft
    statusItem.button?.target = self
    return statusItem
  }()

  // Base accessibility label for the status item; kept separate from the optional
  // dynamic `title` (recent copy text) so VoiceOver always announces something
  // meaningful even when that preference is off or the app is disabled.
  private func updateStatusItemAccessibilityLabel() {
    var accessibilityLabel = NSLocalizedString("status_item_accessibility_label", comment: "")
    if isStatusItemDisabled {
      accessibilityLabel += " — \(NSLocalizedString("status_item_disabled_accessibility_suffix", comment: ""))"
    }
    statusItem.button?.setAccessibilityLabel(accessibilityLabel)
  }

  private var isStatusItemDisabled: Bool {
    Defaults[.ignoreEvents] || Defaults[.enabledPasteboardTypes].isEmpty
  }

  private var statusItemVisibilityObserver: NSKeyValueObservation?

  func applicationWillFinishLaunching(_ notification: Notification) { // swiftlint:disable:this function_body_length
    #if DEBUG
    if Self.isTesting {
      SPUUpdater(hostBundle: Bundle.main,
                 applicationBundle: Bundle.main,
                 userDriver: SPUStandardUserDriver(hostBundle: Bundle.main, delegate: nil),
                 delegate: nil)
      .automaticallyChecksForUpdates = false
      // Start from a clean slate for the isolated testing preferences.
      UserDefaults.standard.removePersistentDomain(forName: Defaults.Keys.testingSuiteName)
    }
    #endif

    // Bridge FloatingPanel via AppDelegate.
    AppState.shared.appDelegate = self

    Clipboard.shared.onNewCopy { History.shared.add($0) }
    Clipboard.shared.start()

    Task {
      for await _ in Defaults.updates(.clipboardCheckInterval, initial: false) {
        Clipboard.shared.restart()
      }
    }

    statusItemVisibilityObserver = observe(\.statusItem.isVisible, options: .new) { _, change in
      if let newValue = change.newValue, Defaults[.showInStatusBar] != newValue {
        Defaults[.showInStatusBar] = newValue
      }
    }

    Task {
      for await value in Defaults.updates(.showInStatusBar) {
        statusItem.isVisible = value
      }
    }

    Task {
      for await value in Defaults.updates(.menuIcon, initial: false) {
        statusItem.button?.image = value.image
      }
    }

    synchronizeMenuIconText()
    Task {
      for await value in Defaults.updates(.showRecentCopyInMenuBar) {
        if value {
          statusItem.button?.title = AppState.shared.menuIconText
        } else {
          statusItem.button?.title = ""
        }
      }
    }

    updateStatusItemAccessibilityLabel()

    Task {
      for await _ in Defaults.updates(.ignoreEvents) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
        updateStatusItemAccessibilityLabel()
      }
    }

    Task {
      for await _ in Defaults.updates(.enabledPasteboardTypes) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
        updateStatusItemAccessibilityLabel()
      }
    }
  }

  func applicationDidFinishLaunching(_ aNotification: Notification) {
    migrateUserDefaults()
    disableUnusedGlobalHotkeys()

    AutoPasteLog.logger.notice(
      "launch axTrusted=\(Accessibility.isAXTrusted, privacy: .public) postEventAccess=\(Accessibility.canPostEvents, privacy: .public) pasteByDefault=\(Defaults[.pasteByDefault], privacy: .public) version=\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?", privacy: .public) build=\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?", privacy: .public) bundle=\(Bundle.main.bundlePath, privacy: .public)"
    )

    panel = FloatingPanel(
      contentRect: NSRect(origin: .zero, size: Defaults[.windowSize]),
      identifier: Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy",
      statusBarButton: statusItem.button,
      onClose: { AppState.shared.popup.reset() }
    ) {
      ContentView()
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    panel.toggle(height: AppState.shared.popup.height)
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    if Defaults[.clearOnQuit] {
      AppState.shared.history.clear()
    }
  }

  private func ensureMigration(key: String, _ action: () -> Void) {
    if Defaults[.migrations][key] != true {
      action()
      Defaults[.migrations][key] = true
    }
  }

  @MainActor
  private func migrateUserDefaults() {
    ensureMigration(key: "2024-07-01-version-2") {
      // Start 2.x from scratch.
      Defaults.reset(.migrations)

      // Inverse hide* configuration keys.
      Defaults[.showFooter] = !UserDefaults.standard.bool(forKey: "hideFooter")
      Defaults[.showSearch] = !UserDefaults.standard.bool(forKey: "hideSearch")
      Defaults[.showTitle] = !UserDefaults.standard.bool(forKey: "hideTitle")
      UserDefaults.standard.removeObject(forKey: "hideFooter")
      UserDefaults.standard.removeObject(forKey: "hideSearch")
      UserDefaults.standard.removeObject(forKey: "hideTitle")
    }

    ensureMigration(key: "2025-07-04-add-jpeg-heic") {
      var types = Defaults[.enabledPasteboardTypes]
      if !types.isDisjoint(with: StorageType.images.types) {
        types.formUnion(StorageType.images.types)
      }
      Defaults[.enabledPasteboardTypes] = types
    }

    ensureMigration(key: "2026-08-12-cleanup-orphaned-history-item-contents") {
      _ = try? Storage.shared.cleanupOrphanedContents()
    }

    ensureMigration(key: "2026-08-31-sanitize-history-item-titles") {
      _ = try? Storage.shared.sanitizeTitles()
    }

    ensureMigration(key: "2026-09-15-remove-unpersistable-contents") {
      _ = try? Storage.shared.removeUnpersistableContents()
    }

    // ISS-440 / T-1144: every build before T-1141 shipped `pasteByDefault =
    // false`, and a value persisted by such a build survives the default change.
    // A stored `false` from before the unified auto-paste is therefore reset
    // once so that click, double-click and Return all paste out of the box. The
    // toggle in Settings → General still lets the user opt out again.
    ensureMigration(key: "2026-12-31-unified-auto-paste") {
      if !Defaults[.pasteByDefault] {
        Defaults[.pasteByDefault] = true
        AutoPasteLog.logger.notice("migration: stored pasteByDefault=false from an older build reset to true")
      }
    }

    // The following defaults are not used in Maccy 2.x
    // and should be removed in 3.x.
    // - LaunchAtLogin__hasMigrated
    // - avoidTakingFocus
    // - saratovSeparator
    // - maxMenuItemLength
    // - maxMenuItems
  }

  @objc
  private func performStatusItemClick() {
    let event = NSApp.currentEvent
    let modifierFlags = (event?.modifierFlags ?? [])
      .union(NSEvent.modifierFlags)
      .intersection(.deviceIndependentFlagsMask)

    // Right click or Control-click opens the action menu.
    if event?.type == .rightMouseUp || (event?.type == .leftMouseUp && modifierFlags.contains(.control)) {
      showStatusItemMenu()
      return
    }

    if modifierFlags.contains(.option) {
      Defaults[.ignoreEvents].toggle()

      if modifierFlags.contains(.shift) {
        Defaults[.ignoreOnlyNextEvent] = Defaults[.ignoreEvents]
      }

      return
    }

    panel.toggle(height: AppState.shared.popup.height, at: .statusItem)
  }

  // MARK: - Status item right-click menu

  /// Pops up the action menu for the status item. Every action is delegated to
  /// the existing footer items (clear / clear all / preferences / about / quit)
  /// so the menu and the dock footer behave identically.
  private func showStatusItemMenu() {
    let menu = NSMenu()
    menu.autoenablesItems = false

    addMenuItem(to: menu, title: NSLocalizedString("clear", comment: ""), action: #selector(menuClear))
    addMenuItem(to: menu, title: NSLocalizedString("clear_all", comment: ""), action: #selector(menuClearAll))
    menu.addItem(.separator())

    let paused = Defaults[.ignoreEvents]
    let monitoringTitle = paused
      ? NSLocalizedString("menu_resume_monitoring", comment: "")
      : NSLocalizedString("menu_pause_monitoring", comment: "")
    addMenuItem(to: menu, title: monitoringTitle, action: #selector(menuToggleMonitoring))
    menu.addItem(.separator())

    addMenuItem(to: menu, title: NSLocalizedString("preferences", comment: ""), action: #selector(menuPreferences))
    addMenuItem(to: menu, title: NSLocalizedString("about", comment: ""), action: #selector(menuAbout))
    menu.addItem(.separator())
    addMenuItem(to: menu, title: NSLocalizedString("quit", comment: ""), action: #selector(menuQuit))

    guard let button = statusItem.button else { return }
    _ = menu.popUp(
      positioning: nil,
      at: NSPoint(x: 0, y: button.bounds.height + 4),
      in: button
    )
  }

  private func addMenuItem(to menu: NSMenu, title: String, action: Selector) {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    menu.addItem(item)
  }

  /// Looks up the footer item that owns the action, keyed by its title key.
  private func footerItem(named title: String) -> FooterItem? {
    AppState.shared.footer.items.first { $0.title == title }
  }

  @objc
  private func menuClear() {
    clearHistoryWithConfirmation(title: "clear")
  }

  @objc
  private func menuClearAll() {
    clearHistoryWithConfirmation(title: "clear_all")
  }

  @objc
  private func menuPreferences() {
    footerItem(named: "preferences")?.action()
  }

  @objc
  private func menuAbout() {
    footerItem(named: "about")?.action()
  }

  @objc
  private func menuQuit() {
    footerItem(named: "quit")?.action()
  }

  @objc
  private func menuToggleMonitoring() {
    Defaults[.ignoreEvents].toggle()
  }

  /// Runs a destructive footer action, asking for confirmation unless the user
  /// already suppressed the clear alert.
  private func clearHistoryWithConfirmation(title: String) {
    guard let item = footerItem(named: title) else { return }

    if item.confirmation != nil, !Defaults[.suppressClearAlert] {
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = NSLocalizedString("clear_alert_message", comment: "")
      alert.informativeText = NSLocalizedString("clear_alert_comment", comment: "")
      alert.addButton(withTitle: NSLocalizedString("clear_alert_confirm", comment: ""))
      alert.addButton(withTitle: NSLocalizedString("clear_alert_cancel", comment: ""))
      NSApp.activate(ignoringOtherApps: true)
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }

    item.action()
  }

  private func synchronizeMenuIconText() {
    _ = withObservationTracking {
      AppState.shared.menuIconText
    } onChange: {
      DispatchQueue.main.async {
        if Defaults[.showRecentCopyInMenuBar] {
          self.statusItem.button?.title = AppState.shared.menuIconText
        }
        self.synchronizeMenuIconText()
      }
    }
  }

  private func disableUnusedGlobalHotkeys() {
    let names: [KeyboardShortcuts.Name] = [.delete, .pin, .togglePreview, .nextCategory, .previousCategory]
    KeyboardShortcuts.disable(names)

    NotificationCenter.default.addObserver(
      forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
      object: nil,
      queue: nil
    ) { notification in
      guard let name = notification.userInfo?["name"] as? KeyboardShortcuts.Name,
            names.contains(name) else { return }
      MainActor.assumeIsolated {
        KeyboardShortcuts.disable(name)
      }
    }
  }
}
