import SwiftUI
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Settings

struct GeneralSettingsPane: View {
  private let notificationsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.notifications?id=\(Bundle.main.bundleIdentifier ?? "")"
  )

  @Default(.searchMode) private var searchMode
  @Default(.quickPasteModifier) private var quickPasteModifier
  @Default(.plainTextModifier) private var plainTextModifier

  @State private var copyModifier = HistoryItemAction.copy.modifierFlags.description
  @State private var pasteModifier = HistoryItemAction.paste.modifierFlags.description
  @State private var pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description

  @State private var updater = SoftwareUpdater()

  var body: some View {
    Settings.Container(contentWidth: 450) {
      Settings.Section(title: "", bottomDivider: true) {
        LaunchAtLogin.Toggle {
          Text("LaunchAtLogin", tableName: "GeneralSettings")
        }
        Toggle(isOn: $updater.automaticallyChecksForUpdates) {
          Text("CheckForUpdates", tableName: "GeneralSettings")
        }
        Button(
          action: { updater.checkForUpdates() },
          label: { Text("CheckNow", tableName: "GeneralSettings") }
        )
      }

      Settings.Section(label: { Text("Open", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .popup, onChange: { newShortcut in
          if newShortcut == nil {
            // No shortcut is recorded. Remove keys monitor
            AppState.shared.popup.deinitEventsMonitor()
          } else {
            // User is using shortcut. Ensure keys monitor is initialized
            AppState.shared.popup.initEventsMonitor()
          }
        })
          .help(Text("OpenTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Open", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Pin", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .pin)
          .help(Text("PinTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Pin", tableName: "GeneralSettings"))
      }
      Settings.Section(label: { Text("Delete", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .delete)
          .help(Text("DeleteTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Delete", tableName: "GeneralSettings"))
      }
      Settings.Section(
        bottomDivider: true,
        label: { Text("ShowPreview", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .togglePreview)
          .help(Text("ShowPreviewTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("ShowPreview", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("NextCategory", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .nextCategory)
          .help(Text("NextCategoryTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("NextCategory", tableName: "GeneralSettings"))
      }
      Settings.Section(
        bottomDivider: true,
        label: { Text("PreviousCategory", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .previousCategory)
          .help(Text("PreviousCategoryTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("PreviousCategory", tableName: "GeneralSettings"))
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Search", tableName: "GeneralSettings") }
      ) {
        Picker("", selection: $searchMode) {
          ForEach(Search.Mode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .accessibilityLabel(Text("Search", tableName: "GeneralSettings"))
        .frame(width: 180, alignment: .leading)
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Behavior", tableName: "GeneralSettings") }
      ) {
        Defaults.Toggle(key: .pasteByDefault) {
          Text("PasteAutomatically", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .fixedSize()

        Defaults.Toggle(key: .removeFormattingByDefault) {
          Text("PasteWithoutFormatting", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .fixedSize()

        HStack {
          Text("QuickPaste", tableName: "GeneralSettings")
          Picker("", selection: $quickPasteModifier) {
            ForEach(ShortcutModifier.quickPasteChoices) { modifier in
              Text("\(modifier.flags.description)1…9").tag(modifier)
            }
          }
          .labelsHidden()
          .frame(width: 90, alignment: .leading)
          .accessibilityLabel(Text("QuickPaste", tableName: "GeneralSettings"))
          .onChange(of: quickPasteModifier) { _, _ in
            normalizeModifiers()
          }
        }

        HStack {
          Text("PlainTextModifier", tableName: "GeneralSettings")
          Picker("", selection: $plainTextModifier) {
            ForEach(ShortcutModifier.plainTextChoices) { modifier in
              Text(modifier.flags.description).tag(modifier)
            }
          }
          .labelsHidden()
          .frame(width: 90, alignment: .leading)
          .accessibilityLabel(Text("PlainTextModifier", tableName: "GeneralSettings"))
          .onChange(of: plainTextModifier) { _, _ in
            normalizeModifiers()
          }
        }

        Text(String(
          format: NSLocalizedString("Modifiers", tableName: "GeneralSettings", comment: ""),
          copyModifier, pasteModifier, pasteWithoutFormatting
        ))
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.gray)
        .controlSize(.small)
      }

      Settings.Section(title: "") {
        if let notificationsURL = notificationsURL {
          Link(destination: notificationsURL, label: {
            Text("NotificationsAndSounds", tableName: "GeneralSettings")
          })
        }
      }
    }
  }

  private func normalizeModifiers() {
    // Control cannot be both the Quick Paste modifier and the extra
    // plain-text modifier, or the plain-text combination collapses
    // into the base shortcut.
    if quickPasteModifier == .control, plainTextModifier == .control {
      plainTextModifier = .shift
    }
    refreshModifierDescriptions()
  }

  private func refreshModifiers(_ sender: Sendable) {
    refreshModifierDescriptions()
  }

  private func refreshModifierDescriptions() {
    copyModifier = HistoryItemAction.copy.modifierFlags.description
    pasteModifier = HistoryItemAction.paste.modifierFlags.description
    pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description
  }
}

#Preview {
  GeneralSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
