import Defaults
import Settings
import SwiftUI

/// Settings → Categories: toggle the built-in default categories, tune the
/// secret detection thresholds, and manage custom classification rules that
/// auto-tag new copies into a built-in category or a custom pinboard tag.
struct CategorySettingsPane: View {
  @State private var store = SmartCategoryStore.shared
  @State private var pinboardStore = PinboardStore.shared
  @State private var editingRule: RuleEditorTarget?
  @State private var applyResult: String?

  private var builtInCategories: [CardCategory] {
    CardCategory.allCases.filter { $0 != .all }
  }

  var body: some View {
    Settings.Container(contentWidth: 620) {
      Settings.Section(label: { Text("category_settings_builtin_title") }) {
        VStack(alignment: .leading, spacing: 7) {
          ForEach(builtInCategories) { category in
            HStack(spacing: 8) {
              Circle()
                .fill(DockPalette.categoryDot(category))
                .frame(width: 9, height: 9)
              Text(LocalizedStringKey(category.titleKey))
                .font(.system(size: 12))
              Spacer()
              Toggle("", isOn: Binding(
                get: { store.isCategoryEnabled(category) },
                set: { store.setCategoryEnabled(category, $0) }
              ))
              .labelsHidden()
              .toggleStyle(.switch)
              .controlSize(.small)
              .accessibilityLabel(Text(LocalizedStringKey(category.titleKey)))
            }
          }
          Text("category_settings_builtin_footnote")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      Settings.Section(label: { Text("category_settings_secret_title") }) {
        VStack(alignment: .leading, spacing: 8) {
          Stepper(
            value: Binding(
              get: { store.settings.secretMinLength },
              set: { store.setSecretMinLength($0) }
            ),
            in: 8...128
          ) {
            Text(String(
              format: NSLocalizedString("category_settings_secret_min_length_format", comment: ""),
              store.settings.secretMinLength
            ))
            .font(.system(size: 12))
          }

          Stepper(
            value: Binding(
              get: { store.settings.secretMinEntropy },
              set: { store.setSecretMinEntropy($0) }
            ),
            in: 1.0...8.0,
            step: 0.1
          ) {
            Text(String(
              format: NSLocalizedString("category_settings_secret_min_entropy_format", comment: ""),
              store.settings.secretMinEntropy
            ))
            .font(.system(size: 12))
          }

          Text("category_settings_secret_footnote")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

          Button("category_settings_reset_defaults") {
            store.resetDefaultCategorySettings()
          }
          .controlSize(.small)
        }
      }

      Settings.Section(label: { Text("category_settings_rules_title") }) {
        VStack(alignment: .leading, spacing: 8) {
          if store.settings.rules.isEmpty {
            Text("category_settings_rules_empty")
              .font(.system(size: 11))
              .foregroundStyle(.secondary)
          } else {
            ForEach(store.settings.rules) { rule in
              RuleRowView(
                rule: rule,
                store: store,
                pinboardStore: pinboardStore,
                onEdit: {
                  editingRule = RuleEditorTarget(mode: .edit(rule))
                }
              )
            }
          }

          HStack(spacing: 8) {
            Button {
              editingRule = RuleEditorTarget(mode: .create)
            } label: {
              Label("category_settings_add_rule", systemImage: "plus")
            }
            .controlSize(.small)

            Button {
              applyRules()
            } label: {
              Label("category_settings_apply_button", systemImage: "wand.and.stars")
            }
            .controlSize(.small)

            if let applyResult {
              Text(verbatim: applyResult)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }

          Text("category_settings_apply_footnote")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .sheet(item: $editingRule) { target in
      RuleEditorView(target: target, store: store, pinboardStore: pinboardStore)
    }
  }

  private func applyRules() {
    let added = store.applyPinboardRulesToLoadedHistory()
    applyResult = String(
      format: NSLocalizedString("category_settings_apply_result_format", comment: ""),
      added
    )
  }
}

// MARK: - Rule row

private struct RuleRowView: View {
  let rule: ClassificationRule
  let store: SmartCategoryStore
  let pinboardStore: PinboardStore
  let onEdit: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Toggle("", isOn: Binding(
        get: { rule.enabled },
        set: { store.setRuleEnabled(id: rule.id, $0) }
      ))
      .labelsHidden()
      .toggleStyle(.checkbox)

      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: rule.name.isEmpty ? "—" : rule.name)
          .font(.system(size: 12, weight: .semibold))
          .lineLimit(1)
        Text(verbatim: summary)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.tail)
      }

      Spacer(minLength: 8)

      Button {
        onEdit()
      } label: {
        Image(systemName: "pencil")
      }
      .buttonStyle(.borderless)
      .help(Text("category_settings_edit_rule"))
      .accessibilityLabel(Text("category_settings_edit_rule"))

      Button(role: .destructive) {
        store.deleteRule(id: rule.id)
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .help(Text("category_settings_delete_rule"))
      .accessibilityLabel(Text("category_settings_delete_rule"))
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color.secondary.opacity(0.08))
    )
  }

  private var summary: String {
    let match = NSLocalizedString(rule.matchType.titleKey, comment: "")
    let target: String
    switch rule.targetKind {
    case .category:
      if let category = CardCategory(rawValue: rule.targetID) {
        target = category.localizedTitle
      } else {
        target = NSLocalizedString("category_settings_unknown_target", comment: "")
      }
    case .pinboard:
      target = pinboardStore.board(withID: rule.targetID)?.name
        ?? NSLocalizedString("category_settings_missing_pinboard", comment: "")
    }
    return "\(match) · \(rule.pattern) → \(target)"
  }
}

// MARK: - Rule editor sheet

private struct RuleEditorTarget: Identifiable {
  enum Mode {
    case create
    case edit(ClassificationRule)
  }

  let id = UUID()
  let mode: Mode
}

private struct RuleEditorView: View {
  @Environment(\.dismiss) private var dismiss

  let target: RuleEditorTarget
  let store: SmartCategoryStore
  let pinboardStore: PinboardStore

  @State private var name: String
  @State private var enabled: Bool
  @State private var matchType: RuleMatchType
  @State private var pattern: String
  @State private var targetKind: RuleTargetKind
  @State private var targetID: String
  private let ruleID: String
  private let isCreate: Bool

  init(target: RuleEditorTarget, store: SmartCategoryStore, pinboardStore: PinboardStore) {
    self.target = target
    self.store = store
    self.pinboardStore = pinboardStore

    switch target.mode {
    case .create:
      isCreate = true
      ruleID = UUID().uuidString
      _name = State(initialValue: "")
      _enabled = State(initialValue: true)
      _matchType = State(initialValue: .contains)
      _pattern = State(initialValue: "")
      if let firstBoard = pinboardStore.boards.first {
        _targetKind = State(initialValue: .pinboard)
        _targetID = State(initialValue: firstBoard.id)
      } else {
        _targetKind = State(initialValue: .category)
        _targetID = State(initialValue: CardCategory.secrets.rawValue)
      }
    case .edit(let rule):
      isCreate = false
      ruleID = rule.id
      _name = State(initialValue: rule.name)
      _enabled = State(initialValue: rule.enabled)
      _matchType = State(initialValue: rule.matchType)
      _pattern = State(initialValue: rule.pattern)
      _targetKind = State(initialValue: rule.targetKind)
      _targetID = State(initialValue: rule.targetID)
    }
  }

  private var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var trimmedPattern: String {
    pattern.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var regexError: String? {
    guard matchType == .regex, !trimmedPattern.isEmpty else {
      return nil
    }
    return store.regexError(for: trimmedPattern)
  }

  private var targetIsValid: Bool {
    switch targetKind {
    case .category:
      return ClassificationRule.targetableCategories.contains {
        $0.rawValue == targetID
      }
    case .pinboard:
      return pinboardStore.board(withID: targetID) != nil
    }
  }

  private var canSave: Bool {
    !trimmedName.isEmpty
      && !trimmedPattern.isEmpty
      && regexError == nil
      && targetIsValid
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(LocalizedStringKey(isCreate ? "category_settings_new_rule_title" : "category_settings_edit_rule_title"))
        .font(.system(size: 15, weight: .semibold))

      VStack(alignment: .leading, spacing: 4) {
        Text("category_settings_rule_name_label")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
        TextField("category_settings_rule_name_placeholder", text: $name)
          .textFieldStyle(.roundedBorder)
      }

      VStack(alignment: .leading, spacing: 4) {
        Text("category_settings_rule_match_label")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
        Picker("", selection: $matchType) {
          ForEach(RuleMatchType.allCases) { type in
            Text(LocalizedStringKey(type.titleKey)).tag(type)
          }
        }
        .labelsHidden()
        .frame(maxWidth: 260, alignment: .leading)
      }

      VStack(alignment: .leading, spacing: 4) {
        Text("category_settings_rule_pattern_label")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
        TextField("category_settings_rule_pattern_placeholder", text: $pattern)
          .textFieldStyle(.roundedBorder)
        if matchType == .regex, !trimmedPattern.isEmpty {
          if let regexError {
            Text(String(
              format: NSLocalizedString("category_settings_regex_invalid_format", comment: ""),
              regexError
            ))
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
          } else {
            Text("category_settings_regex_valid")
              .font(.system(size: 11))
              .foregroundStyle(.green)
          }
        }
      }

      VStack(alignment: .leading, spacing: 4) {
        Text("category_settings_rule_target_label")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
        Picker("", selection: $targetKind) {
          ForEach(RuleTargetKind.allCases) { kind in
            Text(LocalizedStringKey(kind.titleKey)).tag(kind)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 260, alignment: .leading)

        if targetKind == .category {
          Picker("", selection: $targetID) {
            ForEach(ClassificationRule.targetableCategories) { category in
              Text(LocalizedStringKey(category.titleKey)).tag(category.rawValue)
            }
          }
          .labelsHidden()
          .frame(maxWidth: 260, alignment: .leading)
        } else if pinboardStore.boards.isEmpty {
          Text("category_settings_no_pinboard_hint")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        } else {
          Picker("", selection: $targetID) {
            ForEach(pinboardStore.boards) { board in
              Text(verbatim: board.name).tag(board.id)
            }
          }
          .labelsHidden()
          .frame(maxWidth: 260, alignment: .leading)
        }
      }

      Toggle("category_settings_rule_enabled_label", isOn: $enabled)
        .controlSize(.small)

      HStack {
        Spacer()
        Button("pinboard_cancel", role: .cancel) {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button("category_settings_save_rule") {
          save()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!canSave)
      }
    }
    .padding(18)
    .frame(width: 400)
    .onAppear {
      normalizeTarget()
    }
    .onChange(of: targetKind) { _, _ in
      normalizeTarget()
    }
  }

  private func normalizeTarget() {
    switch targetKind {
    case .category:
      if !ClassificationRule.targetableCategories.contains(where: { $0.rawValue == targetID }) {
        targetID = CardCategory.secrets.rawValue
      }
    case .pinboard:
      if pinboardStore.board(withID: targetID) == nil {
        targetID = pinboardStore.boards.first?.id ?? ""
      }
    }
  }

  private func save() {
    guard canSave else {
      return
    }
    let rule = ClassificationRule(
      id: ruleID,
      name: trimmedName,
      enabled: enabled,
      matchType: matchType,
      pattern: trimmedPattern,
      targetKind: targetKind,
      targetID: targetID
    )
    if isCreate {
      store.addRule(rule)
    } else {
      store.updateRule(rule)
    }
    dismiss()
  }
}

#Preview {
  CategorySettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
