import SwiftUI
import Defaults
import Settings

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
    formatter.maximum = 999
    return formatter
  }()

  var body: some View {
    Settings.Container(contentWidth: 450) {
      Settings.Section(
        bottomDivider: true,
        label: { Text("Save", tableName: "StorageSettings") }
      ) {
        Toggle(
          isOn: $viewModel.saveFiles,
          label: { Text("Files", tableName: "StorageSettings") }
        )
        Toggle(
          isOn: $viewModel.saveImages,
          label: { Text("Images", tableName: "StorageSettings") }
        )
        Toggle(
          isOn: $viewModel.saveText,
          label: { Text("Text", tableName: "StorageSettings") }
        )
        Text("SaveDescription", tableName: "StorageSettings")
          .controlSize(.small)
          .foregroundStyle(.gray)
      }

      Settings.Section(label: { Text("Size", tableName: "StorageSettings") }) {
        HStack {
          TextField("", value: $size, formatter: sizeFormatter)
            .frame(width: 80)
            .help(Text("SizeTooltip", tableName: "StorageSettings"))
            .accessibilityLabel(Text("Size", tableName: "StorageSettings"))
          Stepper("", value: $size, in: 1...999)
            .labelsHidden()
            .accessibilityLabel(Text("Size", tableName: "StorageSettings"))
          Text(storageSize)
            .controlSize(.small)
            .foregroundStyle(.gray)
            .help(Text("CurrentSizeTooltip", tableName: "StorageSettings"))
            .onAppear {
              storageSize = Storage.shared.size
            }
        }
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Retention", tableName: "StorageSettings") }
      ) {
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Slider(value: retentionSlider, in: 0...4, step: 1)
              .frame(width: 200)
              .accessibilityLabel(Text("Retention", tableName: "StorageSettings"))
              .accessibilityValue(Text(historyRetention.description))
            Text(historyRetention.description)
              .frame(width: 70, alignment: .leading)
          }
          HStack {
            ForEach(HistoryRetention.allCases) { retention in
              Text(retention.description)
                .frame(maxWidth: .infinity, alignment: retention == .day ? .leading : .center)
            }
          }
          .frame(width: 200)
          .controlSize(.small)
          .foregroundStyle(.gray)
          Text("RetentionDescription", tableName: "StorageSettings")
            .controlSize(.small)
            .foregroundStyle(.gray)
            .fixedSize(horizontal: false, vertical: true)
          if historyRetention == .unlimited {
            Label {
              Text("RetentionUnlimitedWarning", tableName: "StorageSettings")
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
              Image(systemName: "exclamationmark.triangle.fill")
            }
            .controlSize(.small)
            .foregroundStyle(.orange)
          }
          Button(role: .destructive) {
            showClearConfirmation = true
          } label: {
            Text("ClearHistory", tableName: "StorageSettings")
          }
          .padding(.top, 4)
        }
      }

      Settings.Section(label: { Text("SortBy", tableName: "StorageSettings") }) {
        Picker("", selection: $sortBy) {
          ForEach(Sorter.By.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .frame(width: 160, alignment: .leading)
        .help(Text("SortByTooltip", tableName: "StorageSettings"))
        .accessibilityLabel(Text("SortBy", tableName: "StorageSettings"))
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
}

#Preview {
  StorageSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
