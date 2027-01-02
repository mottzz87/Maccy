import SwiftUI
import Defaults

struct StorageSettingsPane: View {
  @Observable
  class ViewModel {
    var saveFiles = false {
      didSet {
        Defaults.withoutPropagation {
          if saveFiles {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.files.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.files.types)
          }
        }
      }
    }

    var saveImages = false {
      didSet {
        Defaults.withoutPropagation {
          if saveImages {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.images.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.images.types)
          }
        }
      }
    }

    var saveText = false {
      didSet {
        Defaults.withoutPropagation {
          if saveText {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.text.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.text.types)
          }
        }
      }
    }

    private var observer: Defaults.Observation?

    init() {
      observer = Defaults.observe(.enabledPasteboardTypes) { change in
        self.saveFiles = change.newValue.isSuperset(of: StorageType.files.types)
        self.saveImages = change.newValue.isSuperset(of: StorageType.images.types)
        self.saveText = change.newValue.isSuperset(of: StorageType.text.types)
      }
    }

    isolated deinit {
      observer?.invalidate()
    }
  }

  @Default(.size) private var size
  @Default(.maxDisplayedItems) private var maxDisplayedItems
  @Default(.sortBy) private var sortBy
  @Default(.historyRetention) private var historyRetention

  @State private var viewModel = ViewModel()
  @State private var storageSize = Storage.shared.size
  @State private var showClearConfirmation = false

  private var retentionSlider: Binding<Double> {
    Binding(
      get: { Double(historyRetention.sliderIndex) },
      set: { historyRetention = HistoryRetention.fromSliderIndex(Int($0.rounded())) }
    )
  }

  private let sizeFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 1
    formatter.maximum = 100_000
    return formatter
  }()

  private let displayLimitFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 20
    formatter.maximum = 100_000
    return formatter
  }()

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      // Single-row capacity pill bar
      SettingsCard(cornerRadius: 14, padding: 14) {
        HStack(spacing: 12) {
          Image(systemName: "externaldrive.fill")
            .font(.system(size: 16))
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)

          Text(verbatim: storageSize)
            .font(.system(size: 14, weight: .semibold))
            .monospacedDigit()
            .help(Text("CurrentSizeTooltip", tableName: "StorageSettings"))
            .onAppear {
              storageSize = Storage.shared.size
            }

          Spacer(minLength: 8)

          Button(role: .destructive) {
            showClearConfirmation = true
          } label: {
            Text("ClearHistory", tableName: "StorageSettings")
              .font(.system(size: 11.5, weight: .semibold))
          }
          .buttonStyle(.bordered)
          .buttonBorderShape(.capsule)
          .tint(.red)
          .controlSize(.small)
        }
      }

      // 3-column item type icon toggles (SaveDescription removed)
      VStack(alignment: .leading, spacing: 8) {
        SettingsSectionHeader(verbatim: NSLocalizedString("Save", tableName: "StorageSettings", comment: ""))
        HStack(spacing: 10) {
          typeCard(titleKey: "Text", systemImage: "doc.text.fill", isOn: $viewModel.saveText)
          typeCard(titleKey: "Images", systemImage: "photo.fill", isOn: $viewModel.saveImages)
          typeCard(titleKey: "Files", systemImage: "folder.fill", isOn: $viewModel.saveFiles)
        }
      }

      // Retention slider
      VStack(alignment: .leading, spacing: 8) {
        SettingsSectionHeader(verbatim: NSLocalizedString("Retention", tableName: "StorageSettings", comment: ""))
        SettingsCard(padding: 16) {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text(historyRetention.description)
                .font(.system(size: 13, weight: .semibold))
              Spacer(minLength: 8)
              if historyRetention == .unlimited {
                Label {
                  Text("RetentionUnlimitedWarning", tableName: "StorageSettings")
                    .font(.system(size: 11))
                    .lineLimit(1)
                } icon: {
                  Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                }
                .foregroundStyle(.orange)
              }
            }

            Slider(value: retentionSlider, in: 0...4, step: 1)
              .accessibilityLabel(Text("Retention", tableName: "StorageSettings"))
              .accessibilityValue(Text(historyRetention.description))

            HStack {
              ForEach(HistoryRetention.allCases) { retention in
                Text(retention.description)
                  .font(.system(size: 10.5))
                  .foregroundStyle(retention == historyRetention ? Color.primary : Color.secondary)
                  .frame(maxWidth: .infinity, alignment: retention == .day ? .leading : (retention == .unlimited ? .trailing : .center))
              }
            }
          }
        }
      }

      // Limits & sort order
      VStack(alignment: .leading, spacing: 8) {
        SettingsCard(padding: 0) {
          VStack(spacing: 0) {
            HStack {
              Text("Size", tableName: "StorageSettings")
                .font(.system(size: 13, weight: .medium))
              Spacer(minLength: 8)
              TextField("", value: $size, formatter: sizeFormatter)
                .frame(width: 82)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .help(Text("SizeTooltip", tableName: "StorageSettings"))
                .accessibilityLabel(Text("Size", tableName: "StorageSettings"))
              Stepper("", value: $size, in: 1...100_000)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(Text("Size", tableName: "StorageSettings"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .onChange(of: size) { _, newValue in
              let clamped = min(max(newValue, 1), 100_000)
              if clamped != newValue { size = clamped }
            }

            SettingsRowDivider()
              .padding(.horizontal, 16)

            HStack {
              Text("DisplayLimit", tableName: "StorageSettings")
                .font(.system(size: 13, weight: .medium))
              Spacer(minLength: 8)
              TextField("", value: $maxDisplayedItems, formatter: displayLimitFormatter)
                .frame(width: 82)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .help(Text("DisplayLimitTooltip", tableName: "StorageSettings"))
                .accessibilityLabel(Text("DisplayLimit", tableName: "StorageSettings"))
              Stepper("", value: $maxDisplayedItems, in: 20...100_000)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(Text("DisplayLimit", tableName: "StorageSettings"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .onChange(of: maxDisplayedItems) { _, newValue in
              let clamped = min(max(newValue, 20), 100_000)
              if clamped != newValue { maxDisplayedItems = clamped }
            }

            SettingsRowDivider()
              .padding(.horizontal, 16)

            HStack {
              Text("SortBy", tableName: "StorageSettings")
                .font(.system(size: 13, weight: .medium))
              Spacer(minLength: 8)
              Picker("", selection: $sortBy) {
                ForEach(Sorter.By.allCases) { mode in
                  Text(mode.description)
                }
              }
              .labelsHidden()
              .frame(width: 160)
              .help(Text("SortByTooltip", tableName: "StorageSettings"))
              .accessibilityLabel(Text("SortBy", tableName: "StorageSettings"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
          }
        }
      }
    }
    .alert(Text("clear_alert_message"), isPresented: $showClearConfirmation) {
      Button(role: .destructive) {
        Task { @MainActor in
          History.shared.clear()
          storageSize = Storage.shared.size
        }
      } label: {
        Text("clear_alert_confirm")
      }
      Button(role: .cancel) {} label: {
        Text("clear_alert_cancel")
      }
    } message: {
      Text("clear_alert_comment")
    }
  }

  private func typeCard(titleKey: LocalizedStringKey, systemImage: String, isOn: Binding<Bool>) -> some View {
    SettingsCard(cornerRadius: 13, padding: 12) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
            .accessibilityHidden(true)
          Spacer(minLength: 4)
          Toggle("", isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        Text(titleKey, tableName: "StorageSettings")
          .font(.system(size: 12.5, weight: .medium))
          .lineLimit(1)
      }
    }
    .opacity(isOn.wrappedValue ? 1.0 : 0.65)
    .animation(.easeInOut(duration: 0.16), value: isOn.wrappedValue)
  }
}

#Preview {
  StorageSettingsPane()
    .frame(width: 520)
    .padding()
    .environment(\.locale, .init(identifier: "en"))
}
