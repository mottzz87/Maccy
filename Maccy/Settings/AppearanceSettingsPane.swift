import AppKit
import SwiftUI
import Defaults

struct AppearanceSettingsPane: View {
  @Default(.popupPosition) private var popupAt
  @Default(.popupScreen) private var popupScreen
  @Default(.pinTo) private var pinTo
  @Default(.imageMaxHeight) private var imageHeight
  @Default(.openPreviewAutomatically) private var openPreviewAutomatically
  @Default(.previewDelay) private var previewDelay
  @Default(.highlightMatch) private var highlightMatch
  @Default(.menuIcon) private var menuIcon
  @Default(.showInStatusBar) private var showInStatusBar
  @Default(.showSearch) private var showSearch
  @Default(.searchVisibility) private var searchVisibility
  @Default(.showFooter) private var showFooter
  @Default(.windowPosition) private var windowPosition

  @State private var screens = NSScreen.screens

  private let imageHeightFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 1
    formatter.maximum = 200
    return formatter
  }()

  private let previewDelayFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 200
    formatter.maximum = 100_000
    return formatter
  }()

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      // Popup position selector card
      VStack(alignment: .leading, spacing: 8) {
        SettingsSectionHeader(verbatim: "Popup")
        SettingsCard(padding: 14) {
          VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(
              columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
              ],
              spacing: 8
            ) {
              ForEach(PopupPosition.allCases) { position in
                positionChip(for: position)
              }
            }

            if (popupAt == .center || popupAt == .lastPosition), screens.count > 1 {
              HStack {
                screenPicker(for: popupAt)
                Spacer(minLength: 8)
                if popupAt == .lastPosition {
                  Button {
                    _windowPosition.reset()
                  } label: {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                      .imageScale(.large)
                  }
                  .buttonStyle(.borderless)
                  .help(Text("PopupAtLastLocationReset", tableName: "AppearanceSettings"))
                  .disabled(windowPosition == _windowPosition.defaultValue)
                }
              }
            } else if popupAt == .lastPosition {
              HStack {
                Spacer(minLength: 0)
                Button {
                  _windowPosition.reset()
                } label: {
                  Label {
                    Text("PopupAtLastLocationReset", tableName: "AppearanceSettings")
                  } icon: {
                    Image(systemName: "arrow.uturn.backward")
                  }
                  .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(windowPosition == _windowPosition.defaultValue)
              }
            }
          }
        }
      }

      // Pin position, preview & highlight card
      SettingsCard(padding: 0) {
        VStack(spacing: 0) {
          HStack {
            Text("PinTo", tableName: "AppearanceSettings")
              .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            Picker("", selection: $pinTo) {
              ForEach(PinsPosition.allCases) { position in
                Text(position.description)
              }
            }
            .labelsHidden()
            .frame(width: 146)
            .help(Text("PinToTooltip", tableName: "AppearanceSettings"))
            .accessibilityLabel(Text("PinTo", tableName: "AppearanceSettings"))
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 11)

          SettingsRowDivider().padding(.horizontal, 16)

          HStack {
            Text("HighlightMatches", tableName: "AppearanceSettings")
              .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            Picker("", selection: $highlightMatch) {
              ForEach(HighlightMatch.allCases) { match in
                Text(match.description)
              }
            }
            .labelsHidden()
            .frame(width: 146)
            .help(Text("HighlightMatchesTooltip", tableName: "AppearanceSettings"))
            .accessibilityLabel(Text("HighlightMatches", tableName: "AppearanceSettings"))
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 11)

          SettingsRowDivider().padding(.horizontal, 16)

          HStack {
            Text("ImageHeight", tableName: "AppearanceSettings")
              .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            TextField("", value: $imageHeight, formatter: imageHeightFormatter)
              .frame(width: 72)
              .multilineTextAlignment(.trailing)
              .monospacedDigit()
              .help(Text("ImageHeightTooltip", tableName: "AppearanceSettings"))
              .accessibilityLabel(Text("ImageHeight", tableName: "AppearanceSettings"))
            Stepper("", value: $imageHeight, in: 1...200)
              .labelsHidden()
              .controlSize(.small)
              .accessibilityLabel(Text("ImageHeight", tableName: "AppearanceSettings"))
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 11)

          SettingsRowDivider().padding(.horizontal, 16)

          HStack(spacing: 10) {
            Defaults.Toggle(key: .openPreviewAutomatically) {
              Text("OpenPreviewAutomatically", tableName: "AppearanceSettings")
                .font(.system(size: 13, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
              TextField("", value: $previewDelay, formatter: previewDelayFormatter)
                .frame(width: 68)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .help(Text("PreviewDelayTooltip", tableName: "AppearanceSettings"))
                .accessibilityLabel(Text("PreviewDelay", tableName: "AppearanceSettings"))
              Stepper("", value: $previewDelay, in: 200...100_000)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(Text("PreviewDelay", tableName: "AppearanceSettings"))
            }
            .disabled(!openPreviewAutomatically)
            .opacity(openPreviewAutomatically ? 1 : 0.45)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 11)
        }
      }

      // Display toggles grouped card
      VStack(alignment: .leading, spacing: 8) {
        SettingsSectionHeader(verbatim: "Display")
        SettingsCard(padding: 0) {
          VStack(spacing: 0) {
            HStack(spacing: 10) {
              Defaults.Toggle(key: .showInStatusBar) {
                Text("ShowMenuIcon", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
              .toggleStyle(.switch)
              .controlSize(.small)

              Spacer(minLength: 8)

              Picker("", selection: $menuIcon) {
                ForEach(MenuIcon.allCases) { icon in
                  Image(nsImage: icon.image)
                }
              }
              .labelsHidden()
              .scaledToFit()
              .disabled(!showInStatusBar)
              .controlSize(.small)
              .accessibilityLabel(Text("ShowMenuIcon", tableName: "AppearanceSettings"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            SettingsRowDivider().padding(.horizontal, 16)

            HStack(spacing: 10) {
              Defaults.Toggle(key: .showSearch) {
                Text("ShowSearchField", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
              .toggleStyle(.switch)
              .controlSize(.small)

              Spacer(minLength: 8)

              Picker("", selection: $searchVisibility) {
                ForEach(SearchVisibility.allCases) { type in
                  Text(type.description)
                }
              }
              .labelsHidden()
              .scaledToFit()
              .disabled(!showSearch)
              .controlSize(.small)
              .accessibilityLabel(Text("ShowSearchField", tableName: "AppearanceSettings"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            SettingsRowDivider().padding(.horizontal, 16)

            toggleRow {
              Defaults.Toggle(key: .showSpecialSymbols) {
                Text("ShowSpecialSymbols", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
              .help(Text("ShowSpecialSymbolsTooltip", tableName: "AppearanceSettings"))
            }

            SettingsRowDivider().padding(.horizontal, 16)

            toggleRow {
              Defaults.Toggle(key: .showRecentCopyInMenuBar) {
                Text("ShowRecentCopyInMenuBar", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
            }

            SettingsRowDivider().padding(.horizontal, 16)

            toggleRow {
              Defaults.Toggle(key: .showTitle) {
                Text("ShowTitleBeforeSearchField", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
            }

            SettingsRowDivider().padding(.horizontal, 16)

            toggleRow {
              Defaults.Toggle(key: .showApplicationIcons) {
                Text("ShowApplicationIcons", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
            }

            SettingsRowDivider().padding(.horizontal, 16)

            toggleRow {
              Defaults.Toggle(key: .showHexColorSwatch) {
                Text("ShowHexColorSwatch", tableName: "AppearanceSettings")
                  .font(.system(size: 13, weight: .medium))
              }
              .help(Text("ShowHexColorSwatchTooltip", tableName: "AppearanceSettings"))
            }

            SettingsRowDivider().padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Defaults.Toggle(key: .showFooter) {
                  Text("ShowFooter", tableName: "AppearanceSettings")
                    .font(.system(size: 13, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                Spacer(minLength: 0)
              }

              if !showFooter {
                Text("OpenPreferencesWarning", tableName: "AppearanceSettings")
                  .font(.system(size: 11))
                  .foregroundStyle(.orange)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
          }
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
      screens = NSScreen.screens
    }
  }

  private func positionChip(for position: PopupPosition) -> some View {
    let isSelected = popupAt == position
    return Button {
      withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
        popupAt = position
      }
    } label: {
      VStack(spacing: 6) {
        Image(systemName: iconName(for: position))
          .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        Text(position.description)
          .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? Color.primary : Color.secondary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 10)
      .padding(.horizontal, 6)
      .background(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
      )
    }
    .buttonStyle(SettingsPressButtonStyle(scale: 0.96))
    .help(Text("PopupAtTooltip", tableName: "AppearanceSettings"))
  }

  private func iconName(for position: PopupPosition) -> String {
    switch position {
    case .cursor: return "cursorarrow.click"
    case .statusItem: return "menubar.rectangle"
    case .window: return "macwindow"
    case .center: return "rectangle.center.inset.filled"
    case .lastPosition: return "arrow.up.left.and.arrow.down.right"
    }
  }

  private func toggleRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    HStack {
      content()
        .toggleStyle(.switch)
        .controlSize(.small)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
  }

  @ViewBuilder
  private func screenPicker(for position: PopupPosition) -> some View {
    let screenBinding: Binding<Int> = Binding {
      return popupScreen
    } set: {
      popupScreen = $0
      popupAt = position
    }

    Picker(selection: screenBinding) {
      Text(labelForScreen(index: 0)).tag(0)
      ForEach(screens.indices, id: \.self) { index in
        Text(labelForScreen(index: index + 1)).tag(index + 1)
      }
    } label: {
      Text("\(position.description) (\(labelForScreen(index: popupScreen)))")
        .font(.system(size: 12))
    }
  }

  private func labelForScreen(index screenIndex: Int) -> String {
    switch screenIndex {
    case 0:
      return String(localized: "ActiveScreen", table: "AppearanceSettings")
    case _:
      return screens[screenIndex - 1].localizedName
    }
  }
}

#Preview {
  AppearanceSettingsPane()
    .frame(width: 520)
    .padding()
    .environment(\.locale, .init(identifier: "en"))
}
