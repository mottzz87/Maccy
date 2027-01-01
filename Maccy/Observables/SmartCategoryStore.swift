import Defaults
import Foundation
import Observation
import UniformTypeIdentifiers

// MARK: - Video / bank card / secret detectors

/// Video files are stored as `.fileURL` references only (Maccy never copies the
/// video bytes). A card counts as a video when any file URL carries a movie /
/// video UTI or one of the common video extensions.
nonisolated enum VideoFileDetector {
  static let extensions: Set<String> = [
    "mp4", "mov", "m4v", "webm", "mkv", "avi", "mpg", "mpeg",
    "flv", "wmv", "ts", "3gp", "ogv"
  ]

  static func isVideo(url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    if extensions.contains(ext) {
      return true
    }
    guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else {
      return false
    }
    return type.conforms(to: .movie) || type.conforms(to: .video)
  }

  @MainActor
  static func isVideo(_ item: HistoryItem) -> Bool {
    item.fileURLs.contains { isVideo(url: $0) }
  }
}

/// Bank card numbers: 13–19 digits (spaces / hyphens allowed) passing the Luhn
/// check, with a payment-card issuer prefix (2–6). The prefix rule keeps
/// 13-digit millisecond timestamps (which start with 1) and 10-digit Unix
/// timestamps (too short) out of the category.
nonisolated enum BankCardDetector {
  static func digits(from text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return nil
    }
    var digits = ""
    for character in trimmed {
      if character == " " || character == "-" || character == "\t" || character == "\n" {
        continue
      }
      guard character.isASCII, character.isNumber else {
        return nil
      }
      digits.append(character)
    }
    guard (13...19).contains(digits.count) else {
      return nil
    }
    guard let first = digits.first,
          let firstDigit = first.wholeNumberValue,
          (2...6).contains(firstDigit) else {
      return nil
    }
    return digits
  }

  static func isValid(_ text: String) -> Bool {
    guard let digits = digits(from: text) else {
      return false
    }
    return luhnValid(digits)
  }

  static func luhnValid(_ digits: String) -> Bool {
    guard !digits.isEmpty else {
      return false
    }
    var sum = 0
    var double = false
    for character in digits.reversed() {
      guard character.isASCII, let value = character.wholeNumberValue else {
        return false
      }
      var digit = value
      if double {
        digit *= 2
        if digit > 9 {
          digit -= 9
        }
      }
      sum += digit
      double.toggle()
    }
    return sum % 10 == 0
  }
}

/// Secrets and passwords: well-known API key / token shapes, private key
/// headers, three-part JWTs, or long random high-entropy strings (configurable
/// minimum length + Shannon entropy). Ordinary URLs, file paths, UUIDs and
/// sentences with whitespace are never treated as secrets.
nonisolated enum SecretDetector {
  private static let tokenPatterns: [String] = [
    "(?:^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{16,}",
    "sk_(?:live|test)_[A-Za-z0-9]{16,}",
    "gh[pousr]_[A-Za-z0-9]{20,}",
    "github_pat_[A-Za-z0-9_]{20,}",
    "AKIA[0-9A-Z]{16}",
    "AIza[0-9A-Za-z_-]{20,}",
    "xox[baprs]-[A-Za-z0-9-]{10,}",
    "-----BEGIN (?:[A-Z0-9 ]+)PRIVATE KEY-----",
    "eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}"
  ]

  static func isSecret(
    _ text: String,
    minLength: Int = SmartCategorySettings.defaultSecretMinLength,
    minEntropy: Double = SmartCategorySettings.defaultSecretMinEntropy
  ) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return false
    }
    if trimmed.contains("-----BEGIN") && trimmed.contains("PRIVATE KEY-----") {
      return true
    }
    for pattern in tokenPatterns where trimmed.range(of: pattern, options: .regularExpression) != nil {
      return true
    }
    return isHighEntropySecret(trimmed, minLength: minLength, minEntropy: minEntropy)
  }

  static func isHighEntropySecret(
    _ trimmed: String,
    minLength: Int,
    minEntropy: Double
  ) -> Bool {
    guard trimmed.count >= max(1, minLength) else {
      return false
    }
    guard !trimmed.contains(where: \.isWhitespace) else {
      return false
    }
    let lowered = trimmed.lowercased()
    if lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
      || lowered.hasPrefix("ftp://") || lowered.hasPrefix("file://")
      || lowered.hasPrefix("www.") || lowered.hasPrefix("mailto:") {
      return false
    }
    if trimmed.contains("://") {
      return false
    }
    if trimmed.hasPrefix("/") || trimmed.hasPrefix("~/")
      || trimmed.hasPrefix("./") || trimmed.hasPrefix("../") {
      return false
    }
    if isUUID(trimmed) {
      return false
    }
    guard characterClassCount(trimmed) >= 3 else {
      return false
    }
    return shannonEntropy(trimmed) >= minEntropy
  }

  static func shannonEntropy(_ text: String) -> Double {
    let scalars = Array(text.unicodeScalars)
    guard !scalars.isEmpty else {
      return 0
    }
    var counts: [Unicode.Scalar: Int] = [:]
    for scalar in scalars {
      counts[scalar, default: 0] += 1
    }
    let total = Double(scalars.count)
    var entropy = 0.0
    for count in counts.values {
      let probability = Double(count) / total
      entropy -= probability * log2(probability)
    }
    return entropy
  }

  private static func characterClassCount(_ text: String) -> Int {
    var hasLower = false
    var hasUpper = false
    var hasDigit = false
    var hasSymbol = false
    for scalar in text.unicodeScalars {
      if CharacterSet.lowercaseLetters.contains(scalar) {
        hasLower = true
      } else if CharacterSet.uppercaseLetters.contains(scalar) {
        hasUpper = true
      } else if CharacterSet.decimalDigits.contains(scalar) {
        hasDigit = true
      } else {
        hasSymbol = true
      }
    }
    return [hasLower, hasUpper, hasDigit, hasSymbol].filter { $0 }.count
  }

  private static func isUUID(_ text: String) -> Bool {
    let pattern = "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
    return text.range(of: pattern, options: .regularExpression) != nil
  }
}

// MARK: - Custom classification rules

nonisolated enum RuleMatchType: String, Codable, CaseIterable, Identifiable, Sendable {
  case contains
  case prefix
  case regex
  case domain
  case fileExtension

  var id: String { rawValue }

  var titleKey: String {
    "category_rule_match_\(rawValue)"
  }
}

nonisolated enum RuleTargetKind: String, Codable, CaseIterable, Identifiable, Sendable {
  case category
  case pinboard

  var id: String { rawValue }

  var titleKey: String {
    "category_rule_target_\(rawValue)"
  }
}

/// One user-defined filter rule: when `pattern` matches an item according to
/// `matchType`, the card is auto-assigned to the built-in `category` or the
/// custom `pinboard` tag named by `targetID`.
nonisolated struct ClassificationRule: Codable, Equatable, Identifiable, Sendable {
  var id: String
  var name: String
  var enabled: Bool
  var matchType: RuleMatchType
  var pattern: String
  var targetKind: RuleTargetKind
  var targetID: String

  init(
    id: String = UUID().uuidString,
    name: String,
    enabled: Bool = true,
    matchType: RuleMatchType = .contains,
    pattern: String,
    targetKind: RuleTargetKind = .pinboard,
    targetID: String
  ) {
    self.id = id
    self.name = name
    self.enabled = enabled
    self.matchType = matchType
    self.pattern = pattern
    self.targetKind = targetKind
    self.targetID = targetID
  }

  /// Categories that can be targeted by a custom rule (`.all` and `.pinned`
  /// are structural views, not content classes).
  static let targetableCategories: [CardCategory] = [
    .images, .video, .bankCard, .secrets, .links
  ]

  nonisolated static func regexError(for pattern: String) -> String? {
    guard !pattern.isEmpty else {
      return nil
    }
    do {
      _ = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  @MainActor
  func matches(_ item: HistoryItem) -> Bool {
    guard enabled else {
      return false
    }
    let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPattern.isEmpty else {
      return false
    }
    switch matchType {
    case .contains:
      return Self.candidateTexts(for: item).contains {
        $0.range(of: trimmedPattern, options: [.caseInsensitive]) != nil
      }
    case .prefix:
      return Self.candidateTexts(for: item).contains {
        $0.range(of: trimmedPattern, options: [.caseInsensitive, .anchored]) != nil
      }
    case .regex:
      guard Self.regexError(for: trimmedPattern) == nil else {
        return false
      }
      return Self.candidateTexts(for: item).contains {
        $0.range(of: trimmedPattern, options: [.regularExpression, .caseInsensitive]) != nil
      }
    case .domain:
      let wanted = Self.normalizedDomain(trimmedPattern)
      guard !wanted.isEmpty else {
        return false
      }
      return Self.candidateHosts(for: item).contains { host in
        host == wanted || host.hasSuffix("." + wanted)
      }
    case .fileExtension:
      var wantedExt = trimmedPattern.lowercased()
      while wantedExt.hasPrefix(".") {
        wantedExt.removeFirst()
      }
      guard !wantedExt.isEmpty else {
        return false
      }
      return item.fileURLs.contains { $0.pathExtension.lowercased() == wantedExt }
    }
  }

  @MainActor
  private static func candidateTexts(for item: HistoryItem) -> [String] {
    var texts: [String] = []
    if let text = item.text, !text.isEmpty {
      texts.append(text)
    }
    let preview = item.previewableText
    if !preview.isEmpty, !texts.contains(preview) {
      texts.append(preview)
    }
    if !item.title.isEmpty, !texts.contains(item.title) {
      texts.append(item.title)
    }
    return texts
  }

  @MainActor
  private static func candidateHosts(for item: HistoryItem) -> [String] {
    var hosts: [String] = []
    for url in item.fileURLs {
      if let host = url.host?.lowercased(), !host.isEmpty {
        hosts.append(host)
      }
    }
    let text = item.text ?? item.previewableText
    let tokens = text.components(separatedBy: CharacterSet.whitespacesAndNewlines)
    for rawToken in tokens {
      var token = rawToken.trimmingCharacters(in: CharacterSet(charactersIn: "\"'<>()[]{}.,;"))
      guard !token.isEmpty else {
        continue
      }
      if !token.contains("://") {
        if token.hasPrefix("/") || token.hasPrefix("~") || !token.contains(".") {
          continue
        }
        token = "https://" + token
      }
      guard let url = URL(string: token),
            let host = url.host?.lowercased(),
            !host.isEmpty else {
        continue
      }
      hosts.append(host)
    }
    return hosts
  }

  private static func normalizedDomain(_ raw: String) -> String {
    var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let range = value.range(of: "://") {
      value = String(value[range.upperBound...])
    }
    if let slash = value.firstIndex(of: "/") {
      value = String(value[..<slash])
    }
    if let colon = value.firstIndex(of: ":") {
      value = String(value[..<colon])
    }
    if value.hasPrefix("www.") {
      value.removeFirst(4)
    }
    return value
  }
}

// MARK: - Persisted settings

/// JSON-serializable smart category configuration stored through `Defaults`
/// (same pattern as `PinboardData`); no SwiftData schema change.
nonisolated struct SmartCategorySettings: Codable, Equatable, Sendable, Defaults.Serializable {
  static let defaultSecretMinLength = 20
  static let defaultSecretMinEntropy = 3.6

  static let defaultEnabledCategories: [String] = CardCategory.allCases
    .filter { $0 != .all }
    .map(\.rawValue)

  var enabledCategories: [String]
  /// Owner-renamed built-in category titles, keyed by `CardCategory.rawValue`.
  /// Missing/empty entries fall back to the localized default title.
  var customNames: [String: String]
  var secretMinLength: Int
  var secretMinEntropy: Double
  var rules: [ClassificationRule]
  /// Display order of every built-in category (including hidden ones), keyed
  /// by `CardCategory.rawValue`. Shared by the header pill bar and Settings
  /// (ISS-477 / T-1239); hidden categories keep their slot so turning one
  /// back on restores its position.
  var categoryOrder: [String]

  init(
    enabledCategories: [String] = SmartCategorySettings.defaultEnabledCategories,
    customNames: [String: String] = [:],
    secretMinLength: Int = SmartCategorySettings.defaultSecretMinLength,
    secretMinEntropy: Double = SmartCategorySettings.defaultSecretMinEntropy,
    rules: [ClassificationRule] = [],
    categoryOrder: [String] = SmartCategorySettings.defaultCategoryOrder
  ) {
    self.enabledCategories = enabledCategories
    self.customNames = customNames
    self.secretMinLength = secretMinLength
    self.secretMinEntropy = secretMinEntropy
    self.rules = rules
    self.categoryOrder = categoryOrder
  }

  private enum CodingKeys: String, CodingKey {
    case enabledCategories
    case customNames
    case secretMinLength
    case secretMinEntropy
    case rules
    case categoryOrder
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    enabledCategories = try container.decodeIfPresent([String].self, forKey: .enabledCategories)
      ?? Self.defaultEnabledCategories
    customNames = try container.decodeIfPresent([String: String].self, forKey: .customNames) ?? [:]
    secretMinLength = try container.decodeIfPresent(Int.self, forKey: .secretMinLength)
      ?? Self.defaultSecretMinLength
    secretMinEntropy = try container.decodeIfPresent(Double.self, forKey: .secretMinEntropy)
      ?? Self.defaultSecretMinEntropy
    rules = try container.decodeIfPresent([ClassificationRule].self, forKey: .rules) ?? []
    categoryOrder = try container.decodeIfPresent([String].self, forKey: .categoryOrder)
      ?? Self.defaultCategoryOrder
  }

  static let `default` = SmartCategorySettings()

  /// Default display order: `.all` first, then the remaining built-in
  /// categories in their declaration order.
  static let defaultCategoryOrder: [String] = CardCategory.allCases.map(\.rawValue)

  func normalized() -> SmartCategorySettings {
    var copy = self
    copy.categoryOrder = Self.normalizedCategoryOrder(categoryOrder)
    copy.enabledCategories = Self.orderedEnabledCategories(
      enabledCategories, order: copy.categoryOrder
    )
    copy.customNames = Self.normalizedNames(customNames)
    copy.secretMinLength = min(max(copy.secretMinLength, 8), 128)
    copy.secretMinEntropy = min(max(copy.secretMinEntropy, 0), 8)
    return copy
  }

  /// Keeps every known built-in category once, in the given order, then
  /// appends any missing ones in default order so upgrades never lose a pill
  /// and unknown raw values are dropped.
  static func normalizedCategoryOrder(_ rawValues: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for raw in rawValues where CardCategory(rawValue: raw) != nil && !seen.contains(raw) {
      seen.insert(raw)
      result.append(raw)
    }
    for raw in defaultCategoryOrder where !seen.contains(raw) {
      result.append(raw)
    }
    return result
  }

  /// Persisted enabled subset (`.all` excluded) kept in the shared display
  /// order.
  private static func orderedEnabledCategories(_ enabled: [String], order: [String]) -> [String] {
    let wanted = Set(enabled)
    return order.filter { $0 != CardCategory.all.rawValue && wanted.contains($0) }
  }

  /// Trims renamed titles, drops blanks and unknown category keys, and
  /// caps length so a rename can never blow up the header pill.
  static func normalizedNames(_ names: [String: String]) -> [String: String] {
    var result: [String: String] = [:]
    for category in CardCategory.allCases {
      guard let raw = names[category.rawValue] else { continue }
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        result[category.rawValue] = String(trimmed.prefix(24))
      }
    }
    return result
  }

  /// Display title for a built-in category: the owner's rename when set,
  /// otherwise the localized default.
  func displayTitle(for category: CardCategory) -> String {
    if let custom = customNames[category.rawValue],
       !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return custom
    }
    return category.localizedTitle
  }

  /// Whether a stored item belongs to a built-in category, taking enabled
  /// custom rules targeting that category into account.
  @MainActor
  func matches(category: CardCategory, item: HistoryItem) -> Bool {
    if category == .all {
      return true
    }
    if category == .pinned {
      return item.pin != nil
    }
    if category.matches(item, settings: self) {
      return true
    }
    return rules.contains { rule in
      rule.enabled
        && rule.targetKind == .category
        && rule.targetID == category.rawValue
        && rule.matches(item)
    }
  }
}

// MARK: - Store

/// Observable owner of smart category settings (enabled built-in categories,
/// secret thresholds, custom rules) and the matching entry points used by the
/// card strip, clear scopes and the copy pipeline.
@Observable
final class SmartCategoryStore {
  static let shared = SmartCategoryStore()

  private(set) var settings: SmartCategorySettings
  /// Bumped on every persisted change so view-level filter caches refresh
  /// when a rule or category toggle is edited in Settings.
  private(set) var generation = 0

  init(settings: SmartCategorySettings? = nil) {
    self.settings = (settings ?? Defaults[.smartCategorySettings]).normalized()
  }

  /// Re-reads the persisted settings (used after tests change `Defaults`).
  func reloadFromDefaults() {
    settings = Defaults[.smartCategorySettings].normalized()
    generation += 1
  }

  // MARK: Built-in category toggles

  func isCategoryEnabled(_ category: CardCategory) -> Bool {
    if category == .all {
      return true
    }
    return settings.enabledCategories.contains(category.rawValue)
  }

  /// Built-in category pills in the persisted display order; hidden
  /// categories are filtered out and `.all` is always present.
  var enabledCategories: [CardCategory] {
    orderedCategories.filter { $0 == .all || isCategoryEnabled($0) }
  }

  /// Every built-in category in the persisted display order, including ones
  /// hidden from the header. Settings lists this so hidden rows keep their
  /// slot when turned back on.
  var orderedCategories: [CardCategory] {
    settings.categoryOrder.compactMap { CardCategory(rawValue: $0) }
  }

  /// Moves a built-in category to sit directly before or after another one in
  /// the shared display order (header pill drag and Settings drag alike).
  /// `.all` can be moved like any other pill; unknown ids are ignored.
  func moveCategory(id: String, relativeTo targetID: String, after: Bool) {
    guard id != targetID,
          let from = settings.categoryOrder.firstIndex(of: id),
          settings.categoryOrder.contains(targetID) else { return }
    var order = settings.categoryOrder
    let moved = order.remove(at: from)
    guard let targetIndex = order.firstIndex(of: targetID) else { return }
    order.insert(moved, at: after ? targetIndex + 1 : targetIndex)
    guard order != settings.categoryOrder else { return }
    settings.categoryOrder = order
    persist()
  }

  /// Same reorder in SwiftUI `ForEach.onMove` form over the full
  /// `orderedCategories` list (list reorder and tests).
  func moveCategories(from source: IndexSet, to destination: Int) {
    var order = settings.categoryOrder
    order.moveElements(from: source, to: destination)
    guard order != settings.categoryOrder else { return }
    settings.categoryOrder = order
    persist()
  }

  func setCategoryEnabled(_ category: CardCategory, _ enabled: Bool) {
    guard category != .all else {
      return
    }
    var wanted = Set(settings.enabledCategories)
    if enabled {
      wanted.insert(category.rawValue)
    } else {
      wanted.remove(category.rawValue)
      if CardStripState.shared.category == category {
        CardStripState.shared.category = .all
      }
    }
    settings.enabledCategories = settings.categoryOrder.filter {
      $0 != CardCategory.all.rawValue && wanted.contains($0)
    }
    persist()
  }

  /// Renamed title for a built-in category (owner rename or localized default).
  func displayTitle(for category: CardCategory) -> String {
    settings.displayTitle(for: category)
  }

  /// Renames a built-in category; an empty/blank name restores the default.
  func setCategoryName(_ category: CardCategory, _ name: String) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      settings.customNames.removeValue(forKey: category.rawValue)
    } else {
      settings.customNames[category.rawValue] = String(trimmed.prefix(24))
    }
    persist()
  }

  func setSecretMinLength(_ value: Int) {
    settings.secretMinLength = min(max(value, 8), 128)
    persist()
  }

  func setSecretMinEntropy(_ value: Double) {
    settings.secretMinEntropy = min(max(value, 0), 8)
    persist()
  }

  /// Restores the built-in category toggles, order and secret thresholds.
  /// User custom rules are left untouched.
  func resetDefaultCategorySettings() {
    settings.enabledCategories = SmartCategorySettings.defaultEnabledCategories
    settings.customNames = [:]
    settings.secretMinLength = SmartCategorySettings.defaultSecretMinLength
    settings.secretMinEntropy = SmartCategorySettings.defaultSecretMinEntropy
    settings.categoryOrder = SmartCategorySettings.defaultCategoryOrder
    persist()
  }

  // MARK: Rule CRUD

  func regexError(for pattern: String) -> String? {
    ClassificationRule.regexError(for: pattern)
  }

  func addRule(_ rule: ClassificationRule) {
    settings.rules.append(rule)
    persist()
  }

  func updateRule(_ rule: ClassificationRule) {
    guard let index = settings.rules.firstIndex(where: { $0.id == rule.id }) else {
      return
    }
    settings.rules[index] = rule
    persist()
  }

  func deleteRule(id: String) {
    settings.rules.removeAll { $0.id == id }
    persist()
  }

  func setRuleEnabled(id: String, _ enabled: Bool) {
    guard let index = settings.rules.firstIndex(where: { $0.id == id }) else {
      return
    }
    settings.rules[index].enabled = enabled
    persist()
  }

  func rule(withID id: String) -> ClassificationRule? {
    settings.rules.first { $0.id == id }
  }

  // MARK: Matching

  func matches(category: CardCategory, item: HistoryItem) -> Bool {
    settings.matches(category: category, item: item)
  }

  /// First enabled category-target rule that matches, if any. Used by the
  /// card header to mask rule-assigned secrets / render rule-assigned links.
  func ruleAssignedCategory(for item: HistoryItem) -> CardCategory? {
    for rule in settings.rules where rule.enabled && rule.targetKind == .category {
      guard let category = CardCategory(rawValue: rule.targetID),
            category != .all,
            category != .pinned else {
        continue
      }
      if rule.matches(item) {
        return category
      }
    }
    return nil
  }

  /// Runs enabled pinboard-target rules against one card and tags it in the
  /// matching custom pinboards. Returns how many new memberships were added.
  @MainActor
  @discardableResult
  func applyPinboardRules(to decorator: HistoryItemDecorator) -> Int {
    let pinboardStore = PinboardStore.shared
    let hasRule = settings.rules.contains { rule in
      rule.enabled && rule.targetKind == .pinboard
        && pinboardStore.board(withID: rule.targetID) != nil
    }
    guard hasRule else {
      return 0
    }
    let item = decorator.item
    let fingerprint = pinboardStore.fingerprint(for: decorator)
    let anchor = PinboardStore.anchor(for: item.firstCopiedAt)
    var assigned = 0
    var handledBoards = Set<String>()
    for rule in settings.rules {
      guard rule.enabled, rule.targetKind == .pinboard else {
        continue
      }
      guard !handledBoards.contains(rule.targetID) else {
        continue
      }
      guard pinboardStore.board(withID: rule.targetID) != nil, rule.matches(item) else {
        continue
      }
      handledBoards.insert(rule.targetID)
      if !pinboardStore.contains(fingerprint: fingerprint, inBoard: rule.targetID) {
        pinboardStore.assign(fingerprint: fingerprint, anchor: anchor, toBoard: rule.targetID)
        assigned += 1
      }
    }
    return assigned
  }

  /// Batch applies enabled pinboard-target rules to the currently loaded /
  /// recent history (pinned items plus the loaded unpinned window). Never
  /// touches SwiftData contents.
  @MainActor
  @discardableResult
  func applyPinboardRulesToLoadedHistory() -> Int {
    let pinboardStore = PinboardStore.shared
    let hasRule = settings.rules.contains { rule in
      rule.enabled && rule.targetKind == .pinboard
        && pinboardStore.board(withID: rule.targetID) != nil
    }
    guard hasRule else {
      return 0
    }
    var assigned = 0
    for decorator in AppState.shared.history.itemsWithoutRenderLimit {
      assigned += applyPinboardRules(to: decorator)
    }
    return assigned
  }

  // MARK: Persistence

  private func persist() {
    settings = settings.normalized()
    Defaults[.smartCategorySettings] = settings
    generation += 1
  }
}
