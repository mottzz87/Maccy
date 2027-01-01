import Defaults
import SwiftUI

/// Settings → Categories: a grouped-card redesign with a short intro, a tidy
/// two-column switch grid for the built-in default categories, aligned sliders
/// for the secret-detection thresholds, and rounded row cards for the custom
/// classification rules (with the primary Add Rule button in the section bar).
struct CategorySettingsPane: View {
  @Environment(\.colorScheme) private var colorScheme
  @State private var store = SmartCategoryStore.shared
  @State private var pinboardStore = PinboardStore.shared
  @State private var editingRule: RuleEditorTarget?
  @State private var applyResult: String?

  /// All built-in categories including 「全部」 in the shared persisted
  /// display order (hidden ones keep their slot): every default category can
  /// be renamed here (T-1226) and dragged to reorder (T-1239); only
  /// non-`.all` ones can be hidden.
  private var builtInCategories: [CardCategory] {
    store.orderedCategories
  }

  var body: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: 22) {
        header
        defaultCategoriesSection
        pinboardsSection
        secretSection
        rulesSection
      }
      .padding(.horizontal, 28)
      .padding(.top, 22)
      .padding(.bottom, 28)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(width: 700, height: 580)
    .sheet(item: $editingRule) { target in
      RuleEditorView(target: target, store: store, pinboardStore: pinboardStore)
    }
  }

  // MARK: Header

  private var header: some View {
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: "square.grid.2x2.fill")
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(DockPalette.categoryDot(.all))
        .frame(width: 38, height: 38)
        .background(
          DockPalette.categoryDot(.all).opacity(0.14),
          in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
      VStack(alignment: .leading, spacing: 3) {
        Text("category_settings_title")
          .font(.system(size: 20, weight: .bold))
        Text("category_settings_page_subtitle")
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
  }

  private func sectionTitle(_ titleKey: LocalizedStringKey, systemImage: String) -> some View {
    HStack(spacing: 7) {
      Image(systemName: systemImage)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(width: 16)
      Text(titleKey)
        .font(.system(size: 13, weight: .semibold))
    }
  }

  // MARK: Default categories

  private var defaultCategoriesSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("category_settings_builtin_title", systemImage: "square.grid.2x2")
      VStack(alignment: .leading, spacing: 14) {
        LazyVGrid(
          columns: [
            GridItem(.flexible(minimum: 200), spacing: 10),
            GridItem(.flexible(minimum: 200), spacing: 10)
          ],
          spacing: 10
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

        Divider()

        HStack(spacing: 5) {
          Image(systemName: "line.3.horizontal")
            .font(.system(size: 10, weight: .semibold))
          Text("tag_reorder_hint")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }

        HStack(alignment: .top, spacing: 12) {
          Text("category_settings_builtin_footnote")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 8)
          Button("category_settings_reset_defaults") {
            store.resetDefaultCategorySettings()
          }
          .controlSize(.small)
        }
      }
      .modifier(SettingsCardModifier())
    }
  }

  // MARK: Custom tag order

  /// Custom tag list in the same persisted order as the header tag bar
  /// (ISS-477 / T-1239); dragging a row (grip/whole row) reorders the shared
  /// `PinboardStore.boards` array and both surfaces update live.
  private var pinboardsSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("pinboard_settings_title", systemImage: "tag")
      VStack(alignment: .leading, spacing: 12) {
        if pinboardStore.boards.isEmpty {
          Text("pinboard_settings_empty")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } else {
          VStack(spacing: 6) {
            ForEach(pinboardStore.boards) { board in
              PinboardOrderRow(board: board)
            }
          }
          .animation(.easeInOut(duration: 0.16), value: pinboardStore.boards.map(\.id))
        }

        Text("pinboard_settings_footnote")
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .modifier(SettingsCardModifier())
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
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("category_settings_secret_title", systemImage: "key.horizontal")
      VStack(alignment: .leading, spacing: 16) {
        thresholdRow(
          labelKey: "category_settings_secret_min_length_label",
          valueText: String(
            format: NSLocalizedString("category_settings_secret_length_value_format", comment: ""),
            store.settings.secretMinLength
          ),
          value: lengthBinding,
          range: 8...128,
          step: 1
        )

        thresholdRow(
          labelKey: "category_settings_secret_min_entropy_label",
          valueText: String(
            format: NSLocalizedString("category_settings_secret_entropy_value_format", comment: ""),
            store.settings.secretMinEntropy
          ),
          value: entropyBinding,
          range: 0...8,
          step: 0.1
        )

        Text("category_settings_secret_footnote")
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .modifier(SettingsCardModifier())
    }
  }

  private func thresholdRow(
    labelKey: LocalizedStringKey,
    valueText: String,
    value: Binding<Double>,
    range: ClosedRange<Double>,
    step: Double
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text(labelKey)
          .font(.system(size: 12.5, weight: .medium))
        Spacer(minLength: 8)
        Text(verbatim: valueText)
          .font(.system(size: 12, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(.secondary)
      }
      HStack(spacing: 8) {
        Slider(value: value, in: range, step: step)
        Stepper("", value: value, in: range, step: step)
          .labelsHidden()
          .controlSize(.small)
      }
    }
  }

  // MARK: Custom rules

  private var rulesSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        sectionTitle("category_settings_rules_title", systemImage: "wand.and.stars")
        Spacer(minLength: 8)
        Button {
          applyRules()
        } label: {
          Label("category_settings_apply_button", systemImage: "bolt.fill")
        }
        .controlSize(.small)

        Button {
          editingRule = RuleEditorTarget(mode: .create)
        } label: {
          Label("category_settings_add_rule", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
      }

      VStack(alignment: .leading, spacing: 12) {
        if store.settings.rules.isEmpty {
          emptyRulesView
        } else {
          VStack(spacing: 8) {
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
        }

        Text("category_settings_apply_footnote")
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .modifier(SettingsCardModifier())
    }
  }

  private var emptyRulesView: some View {
    HStack(spacing: 12) {
      Image(systemName: "tray")
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 40, height: 40)
        .background(Color.primary.opacity(0.05), in: Circle())
      Text("category_settings_rules_empty")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.vertical, 8)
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

// MARK: - Shared card styling

private struct SettingsCardModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(Color.primary.opacity(0.045))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
      )
  }
}

// MARK: - Default category toggle card

private struct CategoryToggleCard: View {
  let category: CardCategory
  @Binding var isOn: Bool
  /// Owner rename for this default category; empty = localized default.
  @Binding var name: String
  let defaultName: String

  @State private var insertionEdge: TagReorderEdge?
  @State private var cardSize: CGSize = .zero

  private var accent: Color {
    DockPalette.categoryDot(category)
  }

  private var iconName: String {
    switch category {
    case .all:
      return "square.stack.3d.up.fill"
    case .images:
      return "photo.fill"
    case .video:
      return "film.fill"
    case .bankCard:
      return "creditcard.fill"
    case .secrets:
      return "key.fill"
    case .links:
      return "link"
    case .pinned:
      return "pin.fill"
    }
  }

  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: "line.3.horizontal")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(width: 12, height: 22)
        .contentShape(Rectangle())
        .help(Text("tag_reorder_handle_help"))
        .accessibilityLabel(Text("tag_reorder_handle_help"))
        .onDrag {
          TagReorderDrag.provider(group: .category, id: category.rawValue)
        }
      ZStack {
        Circle()
          .fill(accent.opacity(0.16))
          .frame(width: 26, height: 26)
        Image(systemName: iconName)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(accent)
          .accessibilityHidden(true)
      }
      Circle()
        .fill(accent)
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
      TextField(defaultName, text: $name)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
        .frame(maxWidth: 130, alignment: .leading)
        .help(Text("category_settings_rename_help"))
        .accessibilityLabel(Text("category_settings_rename_label"))
      Spacer(minLength: 6)
      if category != .all {
        Toggle("", isOn: $isOn)
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
          .accessibilityLabel(Text(verbatim: defaultName))
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(Color.primary.opacity(isOn ? 0.05 : 0.02))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(accent.opacity(isOn ? 0.26 : 0.08), lineWidth: 1)
    )
    .overlay(alignment: .leading) { insertionBar(.before) }
    .overlay(alignment: .trailing) { insertionBar(.after) }
    .opacity(isOn ? 1 : 0.68)
    .animation(.easeInOut(duration: 0.16), value: isOn)
    .animation(.easeInOut(duration: 0.1), value: insertionEdge)
    .onGeometryChange(for: CGSize.self) { proxy in
      proxy.size
    } action: { size in
      cardSize = size
    }
    .onDrop(
      of: [TagReorderDrag.categoryType],
      delegate: TagReorderDropDelegate(
        group: .category,
        targetID: category.rawValue,
        axis: .horizontal,
        size: cardSize,
        insertionEdge: $insertionEdge
      )
    )
  }

  /// Insertion indicator on the left/right edge of the card.
  private func insertionBar(_ edge: TagReorderEdge) -> some View {
    RoundedRectangle(cornerRadius: 1.5)
      .fill(accent)
      .frame(width: 2.5, height: 26)
      .offset(x: edge == .before ? -2 : 2)
      .opacity(insertionEdge == edge ? 1 : 0)
      .allowsHitTesting(false)
  }
}

// MARK: - Custom tag order row

/// One custom tag row in Settings → Categories; drag anywhere on the row to
/// reorder it in the shared `PinboardStore.boards` order.
private struct PinboardOrderRow: View {
  let board: Pinboard

  @State private var insertionEdge: TagReorderEdge?
  @State private var rowSize: CGSize = .zero

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "line.3.horizontal")
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(width: 14, height: 22)
        .accessibilityHidden(true)
      Circle()
        .fill(DockPalette.color(board.color.hex))
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
      Text(verbatim: board.name)
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
      Spacer(minLength: 6)
      Text(verbatim: "\(board.itemIDs.count)")
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(Color.primary.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
    )
    .overlay(alignment: .top) { insertionBar(.before) }
    .overlay(alignment: .bottom) { insertionBar(.after) }
    .contentShape(Rectangle())
    .help(Text("tag_reorder_handle_help"))
    .accessibilityLabel(Text(verbatim: board.name))
    .onDrag {
      TagReorderDrag.provider(group: .pinboard, id: board.id)
    }
    .onGeometryChange(for: CGSize.self) { proxy in
      proxy.size
    } action: { size in
      rowSize = size
    }
    .onDrop(
      of: [TagReorderDrag.pinboardType],
      delegate: TagReorderDropDelegate(
        group: .pinboard,
        targetID: board.id,
        axis: .vertical,
        size: rowSize,
        insertionEdge: $insertionEdge
      )
    )
  }

  /// Insertion indicator on the top/bottom edge of the row.
  private func insertionBar(_ edge: TagReorderEdge) -> some View {
    RoundedRectangle(cornerRadius: 1.5)
      .fill(DockPalette.color(board.color.hex))
      .frame(height: 2.5)
      .offset(y: edge == .before ? -2 : 2)
      .opacity(insertionEdge == edge ? 1 : 0)
      .allowsHitTesting(false)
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

      VStack(alignment: .leading, spacing: 5) {
        Text(verbatim: rule.name.isEmpty ? "—" : rule.name)
          .font(.system(size: 12.5, weight: .semibold))
          .lineLimit(1)
          .truncationMode(.tail)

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
      .buttonStyle(.plain)
      .help(Text("category_settings_edit_rule"))
      .accessibilityLabel(Text("category_settings_edit_rule"))

      Button(role: .destructive) {
        store.deleteRule(id: rule.id)
      } label: {
        Image(systemName: "trash")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(Color.red.opacity(0.85))
          .frame(width: 24, height: 24)
          .background(Color.red.opacity(0.08), in: Circle())
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .help(Text("category_settings_delete_rule"))
      .accessibilityLabel(Text("category_settings_delete_rule"))
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.primary.opacity(rule.enabled ? 0.04 : 0.02))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
    )
    .opacity(rule.enabled ? 1 : 0.62)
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
    .padding(.vertical, 2.5)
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
      guard let category = CardCategory(rawValue: rule.targetID) else {
        return Color.gray
      }
      return DockPalette.categoryDot(category)
    case .pinboard:
      if let board = pinboardStore.board(withID: rule.targetID) {
        return DockPalette.color(board.color.hex)
      }
      return Color.gray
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
