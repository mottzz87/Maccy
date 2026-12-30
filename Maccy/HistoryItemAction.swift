import AppKit.NSEvent
import Defaults

enum HistoryItemAction {
  case unknown
  case copy
  case paste
  case pasteWithoutFormatting

  /// Modifier for Quick Paste (modifier + 1...9) and for selecting an
  /// item with Enter. Configurable in settings; Command by default.
  static var quickPasteFlags: NSEvent.ModifierFlags {
    Defaults[.quickPasteModifier].flags
  }

  /// The other base modifier: whichever of Command/Option is not the
  /// Quick Paste modifier (Command when Quick Paste is Control).
  static var alternateFlags: NSEvent.ModifierFlags {
    quickPasteFlags == .command ? .option : .command
  }

  /// Base modifier that pastes (the other one copies), depending on
  /// the "paste automatically" setting.
  static var pasteBaseFlags: NSEvent.ModifierFlags {
    Defaults[.pasteByDefault] ? quickPasteFlags : alternateFlags
  }

  static var copyFlags: NSEvent.ModifierFlags {
    Defaults[.pasteByDefault] ? alternateFlags : quickPasteFlags
  }

  /// Extra modifier that toggles formatting when added to the paste
  /// base modifier. Configurable in settings; Shift by default.
  static var plainTextFlags: NSEvent.ModifierFlags {
    Defaults[.plainTextModifier].flags
  }

  init(_ modifierFlags: NSEvent.ModifierFlags) {
    let pasteBase = Self.pasteBaseFlags
    let plainCombo = pasteBase.union(Self.plainTextFlags)

    switch modifierFlags {
    case Self.copyFlags:
      self = .copy
    case pasteBase:
      self = Defaults[.removeFormattingByDefault] ? .pasteWithoutFormatting : .paste
    case plainCombo:
      self = Defaults[.removeFormattingByDefault] ? .paste : .pasteWithoutFormatting
    default:
      self = .unknown
    }
  }

  var modifierFlags: NSEvent.ModifierFlags {
    let pasteBase = Self.pasteBaseFlags
    let plainCombo = pasteBase.union(Self.plainTextFlags)

    switch self {
    case .copy:
      return Self.copyFlags
    case .paste:
      return Defaults[.removeFormattingByDefault] ? plainCombo : pasteBase
    case .pasteWithoutFormatting:
      return Defaults[.removeFormattingByDefault] ? pasteBase : plainCombo
    case .unknown:
      return []
    }
  }
}
