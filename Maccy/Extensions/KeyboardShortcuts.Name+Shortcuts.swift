import KeyboardShortcuts

extension KeyboardShortcuts.Name {
  static let popup = Self("popup", initial: Shortcut(.c, modifiers: [.command, .shift]))
  static let pin = Self("pin", initial: Shortcut(.p, modifiers: [.option]))
  static let delete = Self("delete", initial: Shortcut(.delete, modifiers: [.option]))
  static let togglePreview = Self("togglePreview", initial: Shortcut(.space, modifiers: [.control]))
  // Next/previous category ("clipboard") while the popup is open,
  // Paste-style. Handled inside the popup, never registered globally.
  static let nextCategory = Self("nextCategory", initial: Shortcut(.tab, modifiers: [.control]))
  static let previousCategory = Self("previousCategory", initial: Shortcut(.tab, modifiers: [.control, .shift]))
}
