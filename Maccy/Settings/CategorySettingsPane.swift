import Defaults
import SwiftUI

/// Settings → Categories (ISS-488 / T-1257 / T-1260):
/// Unified soft-rounded Apple HIG layout with all secondary labels & footnotes
/// removed so the grid, pills, aligned sliders, and rule rows speak for themselves.
struct CategorySettingsPane: View {
  @Environment(\.colorScheme) private var colorScheme
  @State private var store = SmartCategoryStore.shared
  @State private var pinboardStore = PinboardStore.shared
  @State private var editingRule: RuleEditorTarget?
  @State private var applyResult: String?

  private var builtInCategories: [CardCategory] {
    store.orderedCategories
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      defaultCategoriesSection
      pinboardsSection
      secretSection
      rulesSection
    }
    .sheet(item: $editingRule) { target in
      RuleEditorView(target: target, store: store, pinboardStore: pinboardStore)
    }
  }

  // MARK: Default categories (real 7 CardCategory items; .all always on)

  private var defaultCategoriesSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      SettingsSectionHeader(
        "category_settings_builtin_title",
        trailing: AnyView(
          Button("category_settings_reset_defaults") {
            store.resetDefaultCategorySettings()
          }
          .buttonStyle(.bordered)
          .buttonBorderShape(.capsule)
          .controlSize(.small)
        )
      )

      SettingsCard(padding: 12) {
        LazyVGrid(
          columns: [
            GridItem(.flexible(minimum: 180), spacing: 9),
            GridItem(.flexible(minimum: 180), spacing: 9)
          ],
          spacing: 9
        ) {
          ForEach(builtInCategories) { category in
            CategoryToggleCard(
              category: category,
              isOn: Binding(
                get: { store.isCategoryEnabled(category) },
                set: { store.setCategoryEnabled(category, $0) }
              ),
              name: Binding(
                get: { store.settings.customNames[category.rawValue] ?? "" },
                set: { store.setCategoryName(category, $0) }
              ),
              defaultName: category.localizedTitle
            )
          }
        }
      }
    }
  }

  // MARK: Custom tags (horizontal pill flow mirroring header order)

  private var pinboardsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      SettingsSectionHeader("pinboard_settings_title")
      SettingsCard(padding: 12) {
        if pinboardStore.boards.isEmpty {
          Text("pinboard_settings_empty")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        } else {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(pinboardStore.boards) { board in
                PinboardPill(board: board)
              }
            }
            .padding(.vertical, 2)
          }
          .animation(.spring(response: 0.24, dampingFraction: 0.8), value: pinboardStore.boards.map(\.id))
        }
      }
    }
  }

  // MARK: Secret thresholds

  private var lengthBinding: Binding<Double> {
    Binding(
      get: { Double(store.settings.secretMinLength) },
      set: { store.setSecretMinLength(Int($0.rounded())) }
    )
  }

  private var entropyBinding: Binding<Double> {
    Binding(
      get: { store.settings.secretMinEntropy },
      set: { store.setSecretMinEntropy(($0 * 10).rounded() / 10) }
    )
  }

  private var secretSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      SettingsSectionHeader("category_settings_secret_title")
      SettingsCard(padding: 14) {
        HStack(spacing: 18) {
          compactThreshold(
            labelKey: "category_settings_secret_min_length_label",
            valueText: String(
              format: NSLocalizedString("category_settings_secret_length_value_format", comment: ""),
              store.settings.secretMinLength
            ),
            value: lengthBinding,
            range: 8...128,
            step: 1
          )
          compactThreshold(
            labelKey: "category_settings_secret_min_entropy_label",
            valueText: String(
              format: NSLocalizedString("category_settings_secret_entropy_value_format", comment: ""),
              store.settings.secretMinEntropy
            ),
            value: entropyBinding,
            range: 0...8,
            step: 0.1
          )
        }
      }
    }
  }

  private func compactThreshold(
    labelKey: LocalizedStringKey,
    valueText: String,
    value: Binding<Double>,
    range: ClosedRange<Double>,
    step: Double
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text(labelKey)
          .font(.system(size: 12, weight: .medium))
          .lineLimit(1)
        Spacer(minLength: 6)
        Text(verbatim: valueText)
          .font(.system(size: 11.5, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(.secondary)
      }
      Slider(value: value, in: range, step: step)
    }
  }

  // MARK: Custom rules

  private var rulesSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      SettingsSectionHeader(
        "category_settings_rules_title",
        trailing: AnyView(
          HStack(spacing: 8) {
            Button {
              applyRules()
            } label: {
              Label("category_settings_apply_button", systemImage: "bolt.fill")
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)

            Button {
              editingRule = RuleEditorTarget(mode: .create)
            } label: {
              Label("category_settings_add_rule", systemImage: "plus")
                .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
          }
        )
      )

      SettingsCard(padding: 12) {
        VStack(alignment: .leading, spacing: 8) {
          if store.settings.rules.isEmpty {
            emptyRulesView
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

          if let applyResult {
            HStack(spacing: 5) {
              Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
              Text(verbatim: applyResult)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
          }
        }
      }
    }
  }

  private var emptyRulesView: some View {
    HStack(spacing: 10) {
      Image(systemName: "tray")
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 32, height: 32)
        .background(Color.primary.opacity(0.05), in: Circle())
      Text("category_settings_rules_empty")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
    }
    .padding(.vertical, 6)
    .padding(.horizontal, 4)
  }

  private func applyRules() {
    let added = store.applyPinboardRulesToLoadedHistory()
    applyResult = String(
      format: NSLocalizedString("category_settings_apply_result_format", comment: ""),
      added
    )
  }
}

// MARK: - Default category pill card

private struct CategoryToggleCard: View {
  let category: CardCategory
  @Binding var isOn: Bool
  @Binding var name: String
  let defaultName: String

  private var accent: Color {
    DockPalette.categoryDot(category)
  }

  private var iconName: String {
    switch category {
    case .all: return "square.stack.3d.up.fill"
    case .images: return "photo.fill"
    case .video: return "film.fill"
    case .bankCard: return "creditcard.fill"
    case .secrets: return "key.fill"
    case .links: return "link"
    case .pinned: return "pin.fill"
    }
  }

  var body: some View {
    HStack(spacing: 8) {
      Circle()
        .fill(accent)
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)

      Image(systemName: iconName)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(accent)
        .frame(width: 16)
        .accessibilityHidden(true)

      TextField(defaultName, text: $name)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(Text("category_settings_rename_help"))
        .accessibilityLabel(Text("category_settings_rename_label"))

      if category != .all {
        Toggle("", isOn: $isOn)
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.mini)
          .accessibilityLabel(Text(verbatim: defaultName))
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(accent.opacity(isOn ? 0.08 : 0.03))
    )
    .opacity(isOn ? 1 : 0.62)
    .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isOn)
  }
}

// MARK: - Custom tag pill

private struct PinboardPill: View {
  let board: Pinboard

  var body: some View {
    HStack(spacing: 6) {
      Circle()
        .fill(DockPalette.color(board.color.hex))
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
      Text(verbatim: board.name)
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
      Text(verbatim: "\(board.itemIDs.count)")
        .font(.system(size: 10.5, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Color.primary.opacity(0.045), in: Capsule())
    .accessibilityLabel(Text(verbatim: board.name))
  }
}

// MARK: - Rule row

private struct RuleRowView: View {
  let rule: ClassificationRule
  let store: SmartCategoryStore
  let pinboardStore: PinboardStore
  let onEdit: () -> Void

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Toggle("", isOn: Binding(
        get: { rule.enabled },
        set: { store.setRuleEnabled(id: rule.id, $0) }
      ))
      .labelsHidden()
      .toggleStyle(.switch)
      .controlSize(.mini)
      .accessibilityLabel(Text("category_settings_rule_enabled_label"))

      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: rule.name.isEmpty ? "—" : rule.name)
          .font(.system(size: 12.5, weight: .semibold))
          .lineLimit(1)

        HStack(spacing: 5) {
          badge(
            text: NSLocalizedString(rule.matchType.titleKey, comment: ""),
            tint: DockPalette.accent(colorScheme),
            systemImage: "line.3.horizontal.decrease"
          )
          Text(verbatim: rule.pattern)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(DockPalette.fgSecondary(colorScheme))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(DockPalette.pillBackground(colorScheme), in: Capsule())
          Image(systemName: "arrow.right")
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          badge(text: targetTitle, tint: targetColor, systemImage: nil)
        }
      }

      Spacer(minLength: 6)

      Button(action: onEdit) {
        Image(systemName: "pencil")
          .font(.system(size: 10.5, weight: .semibold))
          .frame(width: 24, height: 24)
          .background(Color.primary.opacity(0.06), in: Circle())
          .contentShape(Circle())
      }
      .buttonStyle(SettingsPressButtonStyle(scale: 0.92))
      .help(Text("category_settings_edit_rule"))
      .accessibilityLabel(Text("category_settings_edit_rule"))

      Button(role: .destructive) {
        store.deleteRule(id: rule.id)
      } label: {
        Image(systemName: "trash")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(Color.red.opacity(0.85))
          .frame(width: 24, height: 24)
          .background(Color.red.opacity(0.09), in: Circle())
          .contentShape(Circle())
      }
      .buttonStyle(SettingsPressButtonStyle(scale: 0.92))
      .help(Text("category_settings_delete_rule"))
      .accessibilityLabel(Text("category_settings_delete_rule"))
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(Color.primary.opacity(rule.enabled ? 0.04 : 0.02))
    )
    .opacity(rule.enabled ? 1 : 0.6)
  }

  private func badge(text: String, tint: Color, systemImage: String?) -> some View {
    HStack(spacing: 3) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(.system(size: 8.5, weight: .semibold))
      } else {
        Circle()
          .fill(tint)
          .frame(width: 5.5, height: 5.5)
      }
      Text(verbatim: text)
        .font(.system(size: 10, weight: .semibold))
        .lineLimit(1)
    }
    .foregroundStyle(tint)
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(tint.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
  }

  private var targetTitle: String {
    switch rule.targetKind {
    case .category:
      if let category = CardCategory(rawValue: rule.targetID) {
        return category.localizedTitle
      }
      return NSLocalizedString("category_settings_unknown_target", comment: "")
    case .pinboard:
      return pinboardStore.board(withID: rule.targetID)?.name
        ?? NSLocalizedString("category_settings_missing_pinboard", comment: "")
    }
  }

  private var targetColor: Color {
    switch rule.targetKind {
    case .category:
      guard let category = CardCategory(rawValue: rule.targetID) else { return .gray }
      return DockPalette.categoryDot(category)
    case .pinboard:
      if let board = pinboardStore.board(withID: rule.targetID) {
        return DockPalette.color(board.color.hex)
      }
      return .gray
    }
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
  @Environment(\.colorScheme) private var colorScheme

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

  private func fieldLabel(_ key: LocalizedStringKey) -> some View {
    Text(key)
      .font(.system(size: 11.5, weight: .medium))
      .foregroundStyle(.secondary)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 10) {
        Image(systemName: "wand.and.stars")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(DockPalette.accent(colorScheme))
          .frame(width: 32, height: 32)
          .background(
            DockPalette.accent(colorScheme).opacity(0.14),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
          )
        VStack(alignment: .leading, spacing: 2) {
          Text(LocalizedStringKey(
            isCreate ? "category_settings_new_rule_title" : "category_settings_edit_rule_title"
          ))
          .font(.system(size: 15, weight: .semibold))
          Text("category_settings_rule_editor_subtitle")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }

      Divider()

      VStack(alignment: .leading, spacing: 6) {
        fieldLabel("category_settings_rule_name_label")
        TextField("category_settings_rule_name_placeholder", text: $name)
          .textFieldStyle(.roundedBorder)
      }

      VStack(alignment: .leading, spacing: 6) {
        fieldLabel("category_settings_rule_match_label")
        Picker("", selection: $matchType) {
          ForEach(RuleMatchType.allCases) { type in
            Text(LocalizedStringKey(type.titleKey)).tag(type)
          }
        }
        .labelsHidden()
        .frame(maxWidth: 280, alignment: .leading)
      }

      VStack(alignment: .leading, spacing: 6) {
        fieldLabel("category_settings_rule_pattern_label")
        TextField("category_settings_rule_pattern_placeholder", text: $pattern)
          .textFieldStyle(.roundedBorder)
        if matchType == .regex, !trimmedPattern.isEmpty {
          if let regexError {
            HStack(alignment: .top, spacing: 4) {
              Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
              Text(String(
                format: NSLocalizedString("category_settings_regex_invalid_format", comment: ""),
                regexError
              ))
              .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
            .foregroundStyle(.red)
          } else {
            HStack(spacing: 4) {
              Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10))
              Text("category_settings_regex_valid")
            }
            .font(.system(size: 11))
            .foregroundStyle(.green)
          }
        }
      }

      VStack(alignment: .leading, spacing: 8) {
        fieldLabel("category_settings_rule_target_label")
        Picker("", selection: $targetKind) {
          ForEach(RuleTargetKind.allCases) { kind in
            Text(LocalizedStringKey(kind.titleKey)).tag(kind)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 280, alignment: .leading)

        if targetKind == .category {
          Picker("", selection: $targetID) {
            ForEach(ClassificationRule.targetableCategories) { category in
              Text(LocalizedStringKey(category.titleKey)).tag(category.rawValue)
            }
          }
          .labelsHidden()
          .frame(maxWidth: 280, alignment: .leading)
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
          .frame(maxWidth: 280, alignment: .leading)
        }
      }

      Divider()

      HStack(spacing: 12) {
        Toggle("category_settings_rule_enabled_label", isOn: $enabled)
          .controlSize(.small)
        Spacer(minLength: 8)
        Button("pinboard_cancel", role: .cancel) {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button("category_settings_save_rule") {
          save()
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(!canSave)
      }
    }
    .padding(22)
    .frame(width: 440)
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
