import AppKit.NSEvent
import Defaults
import Sauce

struct KeyShortcut: Identifiable {
  static func create(character: String) -> [KeyShortcut] {
    // Pins that got no free key have an empty character: give them no shortcut,
    // so that a key Sauce cannot map does not match them.
    guard let key = Key(character: character, virtualKeyCode: nil) else { return [] }

    return [
      KeyShortcut(key: key, modifierFlags: HistoryItemAction.quickPasteFlags),
      KeyShortcut(key: key, modifierFlags: HistoryItemAction.alternateFlags),
      KeyShortcut(
        key: key,
        modifierFlags: HistoryItemAction.pasteBaseFlags.union(HistoryItemAction.plainTextFlags)
      )
    ]
  }

  let id = UUID()

  var key: Key?
  var modifierFlags: NSEvent.ModifierFlags = [.command]

  var description: String {
    guard let key, let character = Sauce.shared.currentASCIICapableCharacter(
      for: Int(Sauce.shared.keyCode(for: key)),
      modifiers: .cocoa([])
    ) else {
      return ""
    }

    return "\(modifierFlags.description)\(character.capitalized)"
  }

  func isVisible(_ all: [KeyShortcut], _ pressedModifierFlags: NSEvent.ModifierFlags) -> Bool {
    if all.count == 1 {
      return true
    }

    // The first shortcut is the primary (Quick Paste) one shown by default.
    let primaryFlags = all.first?.modifierFlags ?? [.command]

    if modifierFlags == primaryFlags, pressedModifierFlags.isEmpty {
      return true
    }

    if modifierFlags == primaryFlags, !pressedModifierFlags.isEmpty,
       !all.contains(where: { $0.id != id && $0.modifierFlags == pressedModifierFlags }) {
      return true
    }

    return modifierFlags == pressedModifierFlags
  }
}
