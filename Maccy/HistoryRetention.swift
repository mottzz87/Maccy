import AppKit.NSEvent
import Defaults
import Foundation

/// How long unpinned clipboard history is kept, Paste-style.
/// Pinned items are never expired by retention. The item-count cap
/// (`Defaults[.size]`) still applies on top of this as a safety limit.
enum HistoryRetention: String, CaseIterable, Identifiable, Defaults.Serializable {
  case day
  case week
  case month
  case year
  case unlimited

  var id: Self { self }

  /// Position on the settings slider (0...4).
  var sliderIndex: Int {
    Self.allCases.firstIndex(of: self) ?? Self.allCases.count - 1
  }

  static func fromSliderIndex(_ index: Int) -> HistoryRetention {
    let clamped = min(max(index, 0), allCases.count - 1)
    return allCases[clamped]
  }

  /// Maximum age of an unpinned item, measured from when it was last
  /// copied. `nil` means items never expire by age. A month is 30 days
  /// and a year is 365 days.
  var maxAge: TimeInterval? {
    switch self {
    case .day:
      return 24 * 60 * 60
    case .week:
      return 7 * 24 * 60 * 60
    case .month:
      return 30 * 24 * 60 * 60
    case .year:
      return 365 * 24 * 60 * 60
    case .unlimited:
      return nil
    }
  }

  func isExpired(lastCopiedAt: Date, now: Date = .now) -> Bool {
    guard let maxAge else { return false }
    return now.timeIntervalSince(lastCopiedAt) > maxAge
  }

  var description: String {
    switch self {
    case .day:
      return NSLocalizedString("RetentionDay", tableName: "StorageSettings", comment: "")
    case .week:
      return NSLocalizedString("RetentionWeek", tableName: "StorageSettings", comment: "")
    case .month:
      return NSLocalizedString("RetentionMonth", tableName: "StorageSettings", comment: "")
    case .year:
      return NSLocalizedString("RetentionYear", tableName: "StorageSettings", comment: "")
    case .unlimited:
      return NSLocalizedString("RetentionUnlimited", tableName: "StorageSettings", comment: "")
    }
  }
}

/// A single modifier key selectable in settings for Quick Paste
/// (modifier + 1...9) and for the plain-text variant.
enum ShortcutModifier: String, CaseIterable, Identifiable, Defaults.Serializable {
  case command
  case option
  case control
  case shift

  var id: Self { self }

  var flags: NSEvent.ModifierFlags {
    switch self {
    case .command:
      return .command
    case .option:
      return .option
    case .control:
      return .control
    case .shift:
      return .shift
    }
  }

  /// Modifiers offered for Quick Paste. Shift is excluded because
  /// Shift+digit is ordinary text input in the search field.
  static var quickPasteChoices: [ShortcutModifier] { [.command, .option, .control] }

  /// Modifiers offered as the extra plain-text modifier. Limited to
  /// Shift/Control so the plain-text combination can never collapse
  /// into one of the Command/Option base shortcuts.
  static var plainTextChoices: [ShortcutModifier] { [.shift, .control] }
}
