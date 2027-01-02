import SwiftUI

struct IgnoreSettingsPane: View {
  private enum IgnoreTab: Int, CaseIterable, Identifiable {
    case applications
    case pasteboardTypes
    case regexps

    var id: Int { rawValue }

    var titleKey: LocalizedStringKey {
      switch self {
      case .applications: return "ApplicationsTab"
      case .pasteboardTypes: return "PasteboardTypesTab"
      case .regexps: return "RegexpTab"
      }
    }
  }

  @State private var activeTab: IgnoreTab = .applications

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      // Flat Segmented Control replacing nested TabView
      Picker("", selection: $activeTab) {
        ForEach(IgnoreTab.allCases) { tab in
          Text(tab.titleKey, tableName: "IgnoreSettings").tag(tab)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()

      SettingsCard(padding: 12) {
        Group {
          switch activeTab {
          case .applications:
            IgnoreApplicationsSettingsView()
          case .pasteboardTypes:
            IgnorePasteboardTypesSettingsView()
          case .regexps:
            IgnoreRegexpsSettingsView()
          }
        }
        .frame(maxWidth: .infinity, minHeight: 380, alignment: .topLeading)
      }
    }
  }
}

#Preview {
  IgnoreSettingsPane()
    .frame(width: 520)
    .padding()
    .environment(\.locale, .init(identifier: "en"))
}
