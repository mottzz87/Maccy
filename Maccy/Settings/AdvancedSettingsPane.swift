import AppKit
import SwiftUI
import Defaults

struct AdvancedSettingsPane: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      SettingsCard(padding: 0) {
        VStack(spacing: 0) {
          HStack {
            Defaults.Toggle(key: .clearOnQuit) {
              Text("ClearHistoryOnQuit", tableName: "AdvancedSettings")
                .font(.system(size: 13, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(Text("ClearHistoryOnQuitTooltip", tableName: "AdvancedSettings"))
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)

          SettingsRowDivider()
            .padding(.horizontal, 16)

          HStack {
            Defaults.Toggle(key: .clearSystemClipboard) {
              Text("ClearSystemClipboard", tableName: "AdvancedSettings")
                .font(.system(size: 13, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(Text("ClearSystemClipboardTooltip", tableName: "AdvancedSettings"))
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
      }

      // Single clean config.jsonc card (ISS-476 / T-1237)
      SettingsCard(padding: 16) {
        HStack(alignment: .center, spacing: 14) {
          ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(Color.accentColor.opacity(0.14))
              .frame(width: 44, height: 44)
            Image(systemName: "doc.badge.gearshape.fill")
              .font(.system(size: 18, weight: .semibold))
              .foregroundStyle(Color.accentColor)
              .accessibilityHidden(true)
          }

          VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "config.jsonc")
              .font(.system(size: 13.5, weight: .semibold))
            Text(ExternalConfig.fileURL.path)
              .font(.system(size: 10.5, design: .monospaced))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
              .textSelection(.enabled)

            HStack(spacing: 8) {
              Button("打开配置文件") {
                NSWorkspace.shared.open(ExternalConfig.fileURL)
              }
              .buttonStyle(.borderedProminent)
              .buttonBorderShape(.capsule)
              .controlSize(.small)

              Button("导出…") {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "config.jsonc"
                if panel.runModal() == .OK, let url = panel.url {
                  ExternalConfig.shared.exportConfig(to: url)
                }
              }
              .buttonStyle(.bordered)
              .buttonBorderShape(.capsule)
              .controlSize(.small)

              Button("导入…") {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                  ExternalConfig.shared.importConfig(from: url)
                }
              }
              .buttonStyle(.bordered)
              .buttonBorderShape(.capsule)
              .controlSize(.small)
            }
            .padding(.top, 2)
          }

          Spacer(minLength: 0)
        }
      }
    }
  }
}

#Preview {
  AdvancedSettingsPane()
    .frame(width: 520)
    .padding()
    .environment(\.locale, .init(identifier: "en"))
}
