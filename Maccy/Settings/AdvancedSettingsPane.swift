import AppKit
import SwiftUI
import Defaults

struct AdvancedSettingsPane: View {
  var body: some View {
    VStack(alignment: .leading) {
      Defaults.Toggle(key: .clearOnQuit) {
        Text("ClearHistoryOnQuit", tableName: "AdvancedSettings")
      }.help(Text("ClearHistoryOnQuitTooltip", tableName: "AdvancedSettings"))

      Defaults.Toggle(key: .clearSystemClipboard) {
        Text("ClearSystemClipboard", tableName: "AdvancedSettings")
      }.help(Text("ClearSystemClipboardTooltip", tableName: "AdvancedSettings"))

      Divider()

      // External config file (ISS-476 / T-1237): commented JSONC, hot-reloaded.
      Text("外部配置文件 config.jsonc（改完保存即生效）")
        .font(.headline)
      Text(ExternalConfig.fileURL.path)
        .font(.caption)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
      HStack {
        Button("打开配置文件") {
          NSWorkspace.shared.open(ExternalConfig.fileURL)
        }
        Button("导出…") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = "config.jsonc"
          if panel.runModal() == .OK, let url = panel.url {
            ExternalConfig.shared.exportConfig(to: url)
          }
        }
        Button("导入…") {
          let panel = NSOpenPanel()
          panel.allowsMultipleSelection = false
          if panel.runModal() == .OK, let url = panel.url {
            ExternalConfig.shared.importConfig(from: url)
          }
        }
      }
    }
    .frame(minWidth: 350, maxWidth: 450)
    .padding()
  }
}

#Preview {
  AdvancedSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
