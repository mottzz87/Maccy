import AppKit
import SwiftUI

// MARK: - Sidebar sections

enum SettingsSectionID: String, CaseIterable, Identifiable {
  case general
  case categories
  case appearance
  case storage
  case ignore
  case advanced

  var id: String { rawValue }

  var title: String {
    switch self {
    case .general:
      return NSLocalizedString("Title", tableName: "GeneralSettings", comment: "")
    case .categories:
      return NSLocalizedString("category_settings_title", comment: "")
    case .appearance:
      return NSLocalizedString("Title", tableName: "AppearanceSettings", comment: "")
    case .storage:
      return NSLocalizedString("Title", tableName: "StorageSettings", comment: "")
    case .ignore:
      return NSLocalizedString("Title", tableName: "IgnoreSettings", comment: "")
    case .advanced:
      return NSLocalizedString("Title", tableName: "AdvancedSettings", comment: "")
    }
  }

  var systemImage: String {
    switch self {
    case .general:
      return "slider.horizontal.3"
    case .categories:
      return "tag"
    case .appearance:
      return "paintpalette"
    case .storage:
      return "externaldrive"
    case .ignore:
      return "nosign"
    case .advanced:
      return "gearshape.2"
    }
  }
}

// MARK: - Main 760x560 double-column frosted sidebar shell

struct SettingsWindowShell: View {
  @State private var selectedSection: SettingsSectionID = .general
  @Namespace private var navSelectionNamespace
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    HStack(spacing: 0) {
      sidebar
        .frame(width: 200)
        .frame(maxHeight: .infinity)

      Divider()
        .opacity(colorScheme == .dark ? 0.25 : 0.45)

      contentArea
        .frame(width: 559)
        .frame(maxHeight: .infinity)
    }
    .frame(width: 760, height: 560)
  }

  private var sidebar: some View {
    ZStack(alignment: .topLeading) {
      SettingsSidebarVisualEffect()
        .ignoresSafeArea()

      VStack(alignment: .leading, spacing: 4) {
        // Reserve top breathing room for traffic lights
        Spacer()
          .frame(height: 36)

        ForEach(SettingsSectionID.allCases) { section in
          sidebarButton(for: section)
        }

        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 16)
    }
  }

  private func sidebarButton(for section: SettingsSectionID) -> some View {
    let isSelected = selectedSection == section
    return Button {
      withAnimation(selectionAnimation) {
        selectedSection = section
      }
    } label: {
      HStack(spacing: 9) {
        Image(systemName: section.systemImage)
          .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
          .frame(width: 18)
          .accessibilityHidden(true)

        Text(verbatim: section.title)
          .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? Color.primary : Color.secondary)
          .lineLimit(1)

        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background {
        if isSelected {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
            .matchedGeometryEffect(id: "settings-sidebar-pill", in: navSelectionNamespace)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    .buttonStyle(SettingsPressButtonStyle(scale: 0.98))
    .accessibilityIdentifier("settings-nav-\(section.rawValue)")
  }

  private var contentArea: some View {
    ZStack(alignment: .topLeading) {
      contentBackground
        .ignoresSafeArea()

      VStack(alignment: .leading, spacing: 0) {
        // Single bold page heading, no subtitle clutter
        Text(verbatim: selectedSection.title)
          .font(.system(size: 20, weight: .bold))
          .tracking(-0.3)
          .padding(.horizontal, 26)
          .padding(.top, 22)
          .padding(.bottom, 14)

        ScrollView(.vertical, showsIndicators: true) {
          paneView(for: selectedSection)
            .id(selectedSection)
            .padding(.horizontal, 26)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(paneTransition)
        }
      }
    }
  }

  private var contentBackground: Color {
    colorScheme == .dark
      ? Color(nsColor: .windowBackgroundColor)
      : Color(nsColor: .controlBackgroundColor).opacity(0.62)
  }

  private var selectionAnimation: Animation {
    reduceMotion
      ? .easeInOut(duration: 0.12)
      : .spring(response: 0.24, dampingFraction: 0.80)
  }

  private var paneTransition: AnyTransition {
    if reduceMotion {
      return .opacity
    }
    return .asymmetric(
      insertion: .opacity.combined(with: .offset(y: 4)),
      removal: .opacity
    )
  }

  @ViewBuilder
  private func paneView(for section: SettingsSectionID) -> some View {
    switch section {
    case .general:
      GeneralSettingsPane()
    case .categories:
      CategorySettingsPane()
    case .appearance:
      AppearanceSettingsPane()
    case .storage:
      StorageSettingsPane()
    case .ignore:
      IgnoreSettingsPane()
    case .advanced:
      AdvancedSettingsPane()
    }
  }
}

// MARK: - Native frosted sidebar backdrop

struct SettingsSidebarVisualEffect: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = .sidebar
    view.blendingMode = .behindWindow
    view.state = .active
    return view
  }

  func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Shared design-system tokens & components

struct SettingsSectionHeader: View {
  let title: LocalizedStringKey
  var verbatim: String?
  var trailing: AnyView?

  init(_ title: LocalizedStringKey, trailing: AnyView? = nil) {
    self.title = title
    self.verbatim = nil
    self.trailing = trailing
  }

  init(verbatim: String, trailing: AnyView? = nil) {
    self.title = ""
    self.verbatim = verbatim
    self.trailing = trailing
  }

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      if let verbatim {
        Text(verbatim: verbatim)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(.secondary)
      } else {
        Text(title)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      if let trailing {
        trailing
      }
    }
    .padding(.horizontal, 4)
  }
}

struct SettingsCard<Content: View>: View {
  @Environment(\.colorScheme) private var colorScheme
  var cornerRadius: CGFloat = 16
  var padding: CGFloat = 14
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .fill(cardFill)
          .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.045),
            radius: colorScheme == .dark ? 6 : 8,
            x: 0,
            y: 2
          )
      }
      .overlay {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
            lineWidth: 0.75
          )
      }
  }

  private var cardFill: Color {
    colorScheme == .dark
      ? Color.white.opacity(0.065)
      : Color(nsColor: .textBackgroundColor)
  }
}

struct SettingsRowDivider: View {
  var body: some View {
    Divider()
      .opacity(0.45)
  }
}

struct SettingsPressButtonStyle: ButtonStyle {
  var scale: CGFloat = 0.97
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(!reduceMotion && configuration.isPressed ? scale : 1.0)
      .opacity(configuration.isPressed ? 0.88 : 1.0)
      .animation(
        reduceMotion ? .easeInOut(duration: 0.08) : .spring(response: 0.20, dampingFraction: 0.76),
        value: configuration.isPressed
      )
  }
}
