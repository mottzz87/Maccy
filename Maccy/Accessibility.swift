import AppKit
import ApplicationServices
import CoreGraphics
import Defaults
import os

/// Auto-paste diagnostics (ISS-440 / T-1144).
///
/// Every step between "the user picked a card" and "the synthetic ⌘V was posted
/// (or refused)" is logged to this channel so a paste problem can be traced in
/// Console.app:
///
///     log stream --predicate 'subsystem == "org.p0deje.Maccy" AND category == "AutoPaste"'
///
/// In Console.app filter by  subsystem: org.p0deje.Maccy  category: AutoPaste.
/// Logged fields: `selection` (source=singleClick/doubleClick/returnKey/...),
/// `axTrusted`, `postEventAccess`, `previousApp`, `panelClosed`,
/// `pasteDispatched` / `pasteBlocked`.
enum AutoPasteLog {
  static let logger = Logger(subsystem: "org.p0deje.Maccy", category: "AutoPaste")
}

/// Accessibility (TCC) state required to paste into other applications.
///
/// `Clipboard.paste()` posts a synthetic ⌘V with `CGEvent.post`. macOS only
/// delivers synthetic keyboard events to other apps when the app is granted
/// Accessibility (System Settings → Privacy & Security → Accessibility);
/// without the grant `CGEvent.post` silently drops the event — no error and
/// nothing happens. macOS 26 also gates the post-event right separately
/// (`CGPreflightPostEventAccess()`).
///
/// Up to T-1141 `Accessibility.check()` was an empty no-op, so a missing grant
/// made auto-paste fail without any hint (ISS-440). This type checks both
/// grants, can ask the system for them, and tells the user when a paste is
/// blocked instead of failing silently. Note that the CI builds are ad-hoc
/// signed: the Accessibility grant is tied to the build's code hash (cdhash),
/// so installing a new build usually requires ticking Maccy again.
struct Accessibility {
  /// App is trusted for Accessibility (may control other apps).
  static var isAXTrusted: Bool { AXIsProcessTrusted() }

  /// `CGEvent.post` is allowed to deliver synthetic key events (macOS 10.15+).
  static var canPostEvents: Bool { CGPreflightPostEventAccess() }

  /// Accessibility role of the element that currently has keyboard focus in the
  /// given process — e.g. `AXTextField` / `AXTextArea` / `AXWebArea` (an input
  /// really has focus) versus `AXWindow` (no input focused). Used as read-only
  /// evidence in the `AutoPaste` log so Console.app shows whether the target
  /// app's input regained focus before ⌘V (ISS-445 / T-1150).
  ///
  /// Returns nil when Accessibility is not trusted, no process is given, or the
  /// query fails. The messaging timeout keeps a hung target from stalling the paste.
  static func focusedElementRole(processIdentifier: pid_t?) -> String? {
    guard isAXTrusted, let processIdentifier else { return nil }
    let application = AXUIElementCreateApplication(processIdentifier)
    AXUIElementSetMessagingTimeout(application, 0.1)
    var focused: CFTypeRef?
    let focusedError = AXUIElementCopyAttributeValue(
      application, kAXFocusedUIElementAttribute as CFString, &focused
    )
    guard focusedError == .success, let focused else { return nil }
    // swiftlint:disable:next force_cast
    let element = focused as! AXUIElement
    var role: CFTypeRef?
    let roleError = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
    guard roleError == .success else { return nil }
    return role as? String
  }

  /// Auto-paste can work: both grants are in place.
  static var isTrusted: Bool { isAXTrusted && canPostEvents }

  /// Logs the current trust state and, when a grant is missing, asks macOS to
  /// show the Accessibility prompt (which registers this exact binary in
  /// System Settings → Privacy & Security → Accessibility).
  ///
  /// Kept from ISS-442 / T-1147 (PR #11) so callers can get the trust state in
  /// one call while the logging and prompting stay in this single place.
  @discardableResult
  static func check() -> Bool {
    let trusted = isTrusted
    AutoPasteLog.logger.notice(
      "Accessibility trust check: axTrusted=\(isAXTrusted, privacy: .public) postEventAccess=\(canPostEvents, privacy: .public) trusted=\(trusted, privacy: .public)"
    )
    guard !trusted else {
      return true
    }
    if !isAXTrusted {
      _ = requestAccess()
    } else {
      AutoPasteLog.logger.warning(
        "Accessibility ticked but post-event access missing; relaunch Maccy after ticking it"
      )
    }
    return isTrusted
  }

  /// System Settings → Privacy & Security → Accessibility.
  static let settingsURLString =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

  /// Minimum time between two "permission missing" alerts.
  static let alertCooldown: TimeInterval = 600

  /// Asks the system to prompt for Accessibility. The prompt adds Maccy to the
  /// Accessibility list (once per code identity); prompting is asynchronous and
  /// does not change the return value.
  @discardableResult
  static func requestAccess() -> Bool {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    let trusted = AXIsProcessTrustedWithOptions(options)
    AutoPasteLog.logger.notice(
      "requestAccess prompted axTrusted=\(trusted, privacy: .public) postEventAccess=\(canPostEvents, privacy: .public)"
    )
    return trusted
  }

  /// Opens System Settings on the Accessibility list, registering Maccy there
  /// first so it can be ticked.
  @MainActor
  static func openSystemSettings() {
    _ = requestAccess()
    if let url = URL(string: settingsURLString) {
      NSWorkspace.shared.open(url)
    }
  }

  /// Called when a paste could not be dispatched because a grant is missing.
  /// Shows a clear alert (rate limited, can be silenced with its checkbox)
  /// instead of failing silently. The item is already on the clipboard, so the
  /// alert tells the user to press ⌘V once and how to re-enable auto-paste.
  @MainActor
  static func reportBlockedPaste() {
    let axTrusted = isAXTrusted
    let postEvent = canPostEvents

    guard !Defaults[.accessibilityAlertSuppressed] else {
      AutoPasteLog.logger.notice(
        "permissionAlert skipped reason=suppressedByUser axTrusted=\(axTrusted, privacy: .public) postEventAccess=\(postEvent, privacy: .public)"
      )
      return
    }

    let now = Date()
    let sinceLast = now.timeIntervalSince(Defaults[.accessibilityAlertLastShownAt])
    guard sinceLast >= alertCooldown else {
      AutoPasteLog.logger.notice(
        "permissionAlert skipped reason=cooldown secondsSinceLast=\(Int(sinceLast), privacy: .public)"
      )
      return
    }
    Defaults[.accessibilityAlertLastShownAt] = now

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = AccessibilityStrings.blockedTitle
    alert.informativeText = axTrusted
      ? AccessibilityStrings.blockedPostEventMessage
      : AccessibilityStrings.blockedMessage
    alert.addButton(withTitle: AccessibilityStrings.openSettings)
    alert.addButton(withTitle: AccessibilityStrings.dismiss)
    alert.showsSuppressionButton = true
    alert.suppressionButton?.title = AccessibilityStrings.doNotShowAgain

    AutoPasteLog.logger.notice(
      "permissionAlert shown axTrusted=\(axTrusted, privacy: .public) postEventAccess=\(postEvent, privacy: .public)"
    )
    NSApp.activate(ignoringOtherApps: true)
    let response = alert.runModal()
    if alert.suppressionButton?.state == .on {
      Defaults[.accessibilityAlertSuppressed] = true
      AutoPasteLog.logger.notice("permissionAlert suppressedByUser=true")
    }
    if response == .alertFirstButtonReturn {
      AutoPasteLog.logger.notice("permissionAlert openSystemSettings")
      openSystemSettings()
    } else if let previous = AppState.shared.popup.previousApplication, !previous.isTerminated {
      // Hand focus back to the app the user was typing in so ⌘V works right away.
      // macOS 14+ cooperative activation: yield first, then activate without
      // the deprecated `.activateIgnoringOtherApps` option (ISS-445 / T-1150).
      NSApp.yieldActivation(to: previous)
      _ = previous.activate(options: [])
    }
  }
}

/// User-facing text for the Accessibility status row and the blocked-paste
/// alert. English fallbacks are inline so every language shows readable text
/// even when a translation is missing; en / zh-Hans translations live in
/// `Localizable.strings` and `GeneralSettings.strings`.
enum AccessibilityStrings {
  private static func localized(_ key: String, _ fallback: String, table: String) -> String {
    NSLocalizedString(key, tableName: table, bundle: .main, value: fallback, comment: "")
  }

  // Blocked-paste alert (Localizable.strings)
  static var blockedTitle: String {
    localized(
      "auto_paste_blocked_title",
      "Maccy cannot auto-paste yet: Accessibility permission is missing",
      table: "Localizable"
    )
  }

  static var blockedMessage: String {
    localized(
      "auto_paste_blocked_message",
      "The item has been copied to the clipboard — press ⌘V to paste it.\n\nTo turn auto-paste back on, open System Settings → Privacy & Security → Accessibility and tick Maccy. If Maccy is already ticked but auto-paste still does not work, remove it with “−” and add it again.\n\nNote: this build is ad-hoc signed, so macOS treats every update as a new app and may ask you to tick Maccy again.",
      table: "Localizable"
    )
  }

  static var blockedPostEventMessage: String {
    localized(
      "auto_paste_blocked_post_event_message",
      "The item has been copied to the clipboard — press ⌘V to paste it.\n\nMaccy is ticked in System Settings → Privacy & Security → Accessibility, but macOS has not yet allowed it to send keystrokes. Quit and reopen Maccy, then try again.",
      table: "Localizable"
    )
  }

  static var openSettings: String {
    localized("auto_paste_open_settings", "Open System Settings", table: "Localizable")
  }

  static var dismiss: String {
    localized("auto_paste_dismiss", "OK", table: "Localizable")
  }

  static var doNotShowAgain: String {
    localized("auto_paste_do_not_show_again", "Don't remind me again", table: "Localizable")
  }

  // Settings → General row (GeneralSettings.strings)
  static var settingsSectionTitle: String {
    localized("AccessibilityPermission", "Auto-paste permission:", table: "GeneralSettings")
  }

  static var settingsGranted: String {
    localized(
      "AccessibilityGranted",
      "Granted — ⌘V is pasted automatically",
      table: "GeneralSettings"
    )
  }

  static var settingsGrantedDetail: String {
    localized(
      "AccessibilityGrantedDetail",
      "macOS allows Maccy to send ⌘V to the app in front. After installing a new ad-hoc signed build, tick Maccy here again if auto-paste stops working.",
      table: "GeneralSettings"
    )
  }

  static var settingsNotGranted: String {
    localized(
      "AccessibilityNotGranted",
      "Not granted — auto-paste cannot work",
      table: "GeneralSettings"
    )
  }

  static var settingsNotGrantedDetail: String {
    localized(
      "AccessibilityNotGrantedDetail",
      "Selecting a card still copies it, but macOS drops the synthetic ⌘V until Maccy is ticked in System Settings → Privacy & Security → Accessibility. Every update replaces the app and may need to be ticked again.",
      table: "GeneralSettings"
    )
  }

  static var settingsNeedsRelaunch: String {
    localized(
      "AccessibilityNeedsRelaunch",
      "Granted, but Maccy must be relaunched",
      table: "GeneralSettings"
    )
  }

  static var settingsNeedsRelaunchDetail: String {
    localized(
      "AccessibilityNeedsRelaunchDetail",
      "Maccy is ticked in System Settings → Privacy & Security → Accessibility, but macOS has not yet allowed it to send keystrokes in this session. Quit and reopen Maccy.",
      table: "GeneralSettings"
    )
  }

  static var settingsOpenButton: String {
    localized("AccessibilityOpenSettings", "Open Accessibility Settings…", table: "GeneralSettings")
  }
}
