import SwiftUI
import Defaults
import KeyboardShortcuts
import LaunchAtLogin

struct GeneralSettingsPane: View {
  private let notificationsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.notifications?id=\(Bundle.main.bundleIdentifier ?? "")"
  )

  @Default(.searchMode) private var searchMode
  @Default(.quickPasteModifier) private var quickPasteModifier
  @Default(.plainTextModifier) private var plainTextModifier

  @State private var updater = SoftwareUpdater()
  @State private var accessibilityStatus: AccessibilityStatus = GeneralSettingsPane.currentAccessibilityStatus()

  private enum AccessibilityStatus {
    case granted
    case notGranted
    case needsRelaunch

    var isGranted: Bool { self == .granted }
  }

  private static func currentAccessibilityStatus() -> AccessibilityStatus {
    if Accessibility.isTrusted { return .granted }
    if Accessibility.isAXTrusted { return .needsRelaunch }
    return .notGranted
  }

  private func refreshAccessibilityStatus() {
    accessibilityStatus = Self.currentAccessibilityStatus()
  }

  private var accessibilityStatusTitle: String {
    switch accessibilityStatus {
    case .granted: return AccessibilityStrings.settingsGranted
    case .notGranted: return AccessibilityStrings.settingsNotGranted
    case .needsRelaunch: return AccessibilityStrings.settingsNeedsRelaunch
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      // Single-line status pill (verbose detail text removed)
      accessibilityStatusPill

      // System toggles
      SettingsCard(padding: 0) {
        VStack(spacing: 0) {
          HStack {
            LaunchAtLogin.Toggle {
              Text("LaunchAtLogin", tableName: "GeneralSettings")
                .font(.system(size: 13, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)

          SettingsRowDivider()
            .padding(.horizontal, 16)

          HStack(spacing: 10) {
            Toggle(isOn: $updater.automaticallyChecksForUpdates) {
              Text("CheckForUpdates", tableName: "GeneralSettings")
                .font(.system(size: 13, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Spacer(minLength: 8)

            Button {
              updater.checkForUpdates()
            } label: {
              Text("CheckNow", tableName: "GeneralSettings")
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
      }

      // 2x3 shortcut keycap grid
      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 10),
          GridItem(.flexible(), spacing: 10),
          GridItem(.flexible(), spacing: 10)
        ],
        spacing: 10
      ) {
        shortcutTile(titleKey: "Open", tooltipKey: "OpenTooltip", name: .popup) { newShortcut in
          if newShortcut == nil {
            AppState.shared.popup.deinitEventsMonitor()
          } else {
            AppState.shared.popup.initEventsMonitor()
          }
        }
        shortcutTile(titleKey: "Pin", tooltipKey: "PinTooltip", name: .pin)
        shortcutTile(titleKey: "Delete", tooltipKey: "DeleteTooltip", name: .delete)
        shortcutTile(titleKey: "ShowPreview", tooltipKey: "ShowPreviewTooltip", name: .togglePreview)
        shortcutTile(titleKey: "NextCategory", tooltipKey: "NextCategoryTooltip", name: .nextCategory)
        shortcutTile(titleKey: "PreviousCategory", tooltipKey: "PreviousCategoryTooltip", name: .previousCategory)
      }

      // Search mode segmented control
      VStack(alignment: .leading, spacing: 8) {
        SettingsSectionHeader(verbatim: NSLocalizedString("Search", tableName: "GeneralSettings", comment: ""))
        SettingsCard(padding: 10) {
          Picker("", selection: $searchMode) {
            ForEach(Search.Mode.allCases) { mode in
              Text(mode.description).tag(mode)
            }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .accessibilityLabel(Text("Search", tableName: "GeneralSettings"))
        }
      }

      // Behavior toggles + inline modifier badges (verbose Modifiers paragraph removed)
      VStack(alignment: .leading, spacing: 8) {
        SettingsSectionHeader(verbatim: NSLocalizedString("Behavior", tableName: "GeneralSettings", comment: ""))
        SettingsCard(padding: 0) {
          VStack(spacing: 0) {
            HStack(spacing: 10) {
              Defaults.Toggle(key: .pasteByDefault) {
                Text("PasteAutomatically", tableName: "GeneralSettings")
                  .font(.system(size: 13, weight: .medium))
              }
              .toggleStyle(.switch)
              .controlSize(.small)

              Spacer(minLength: 8)

              Picker("", selection: $quickPasteModifier) {
                ForEach(ShortcutModifier.quickPasteChoices) { modifier in
                  Text("\(modifier.flags.description)1…9").tag(modifier)
                }
              }
              .labelsHidden()
              .frame(width: 82)
              .controlSize(.small)
              .accessibilityLabel(Text("QuickPaste", tableName: "GeneralSettings"))
              .onChange(of: quickPasteModifier) { _, _ in
                normalizeModifiers()
              }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            SettingsRowDivider()
              .padding(.horizontal, 16)

            HStack(spacing: 10) {
              Defaults.Toggle(key: .removeFormattingByDefault) {
                Text("PasteWithoutFormatting", tableName: "GeneralSettings")
                  .font(.system(size: 13, weight: .medium))
              }
              .toggleStyle(.switch)
              .controlSize(.small)

              Spacer(minLength: 8)

              Picker("", selection: $plainTextModifier) {
                ForEach(ShortcutModifier.plainTextChoices) { modifier in
                  Text(modifier.flags.description).tag(modifier)
                }
              }
              .labelsHidden()
              .frame(width: 82)
              .controlSize(.small)
              .accessibilityLabel(Text("PlainTextModifier", tableName: "GeneralSettings"))
              .onChange(of: plainTextModifier) { _, _ in
                normalizeModifiers()
              }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
          }
        }
      }

      if let notificationsURL {
        HStack {
          Spacer(minLength: 0)
          Link(destination: notificationsURL) {
            HStack(spacing: 4) {
              Image(systemName: "bell")
                .font(.system(size: 11))
              Text("NotificationsAndSounds", tableName: "GeneralSettings")
                .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
          }
        }
        .padding(.top, -4)
      }
    }
  }

  private var accessibilityStatusPill: some View {
    let tint: Color = accessibilityStatus.isGranted ? .green : .orange
    return HStack(spacing: 10) {
      Image(systemName: accessibilityStatus.isGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(tint)
        .accessibilityHidden(true)

      Text(verbatim: accessibilityStatusTitle)
        .font(.system(size: 13, weight: .medium))
        .lineLimit(1)

      Spacer(minLength: 8)

      Button(AccessibilityStrings.settingsOpenButton) {
        Accessibility.openSystemSettings()
        refreshAccessibilityStatus()
      }
      .buttonStyle(.bordered)
      .buttonBorderShape(.capsule)
      .controlSize(.small)
      .accessibilityIdentifier("accessibility-open-settings")
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(tint.opacity(0.11))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
    )
    .onAppear { refreshAccessibilityStatus() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refreshAccessibilityStatus()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      refreshAccessibilityStatus()
    }
  }

  private func shortcutTile(
    titleKey: LocalizedStringKey,
    tooltipKey: LocalizedStringKey,
    name: KeyboardShortcuts.Name,
    onChange: ((KeyboardShortcuts.Shortcut?) -> Void)? = nil
  ) -> some View {
    SettingsCard(cornerRadius: 12, padding: 11) {
      VStack(alignment: .leading, spacing: 8) {
        Text(titleKey, tableName: "GeneralSettings")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)

        KeyboardShortcuts.Recorder(for: name, onChange: onChange)
          .controlSize(.small)
          .help(Text(tooltipKey, tableName: "GeneralSettings"))
          .accessibilityLabel(Text(titleKey, tableName: "GeneralSettings"))
      }
    }
  }

  private func normalizeModifiers() {
    if quickPasteModifier == .control, plainTextModifier == .control {
      plainTextModifier = .shift
    }
  }
}

#Preview {
  GeneralSettingsPane()
    .frame(width: 520)
    .padding()
    .environment(\.locale, .init(identifier: "en"))
}
