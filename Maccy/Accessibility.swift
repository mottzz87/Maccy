import AppKit
import os

/// Accessibility (TCC) trust state for synthetic paste events.
///
/// Root-cause evidence (ISS-442 / T-1147): `check()` used to be an empty
/// stub — it evaluated `AXIsProcessTrustedWithOptions(nil)` and discarded
/// the result. When the running process is not trusted (for example after
/// installing a freshly ad-hoc-signed CI build, whose code identity differs
/// from the build the user granted in System Settings), macOS silently
/// drops the synthetic ⌘V posted by `Clipboard.paste()`. The clipboard was
/// written, so a manual ⌘V worked, but auto-paste appeared to do nothing
/// and there was no log, prompt, or visible hint to explain why.
///
/// `check()` now logs the trust state on every paste attempt and, when
/// untrusted, asks macOS to show the system prompt (which also registers
/// the *current* binary in the Accessibility list) instead of failing
/// silently.
struct Accessibility {
  private static let logger = Logger(subsystem: "org.p0deje.Maccy", category: "Accessibility")

  /// Whether the current process may post synthetic keyboard events.
  static var isTrusted: Bool { AXIsProcessTrustedWithOptions(nil) }

  /// Logs trust state; prompts via the system dialog when untrusted.
  /// Returns the trust state so callers can surface a visible hint.
  @discardableResult
  static func check() -> Bool {
    let trusted = isTrusted
    logger.info("Accessibility trust check: trusted=\(trusted, privacy: .public)")
    guard !trusted else {
      return true
    }
    // Show the system prompt and register this exact binary in
    // System Settings → Privacy & Security → Accessibility.
    // kAXTrustedCheckOptionPrompt is not concurrency-safe in Swift 6;
    // its value is the literal below.
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    let trustedAfterPrompt = AXIsProcessTrustedWithOptions(options)
    logger.warning(
      "Accessibility not trusted; system prompt requested, trustedAfterPrompt=\(trustedAfterPrompt, privacy: .public)"
    )
    return trustedAfterPrompt
  }
}
