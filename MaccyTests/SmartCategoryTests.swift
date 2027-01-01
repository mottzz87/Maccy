import AppKit
import Defaults
import Testing
@testable import Maccy

@MainActor
struct SmartCategoryTests {
  // MARK: Fixtures

  private func textItem(_ value: String) -> HistoryItem {
    let item = HistoryItem()
    item.contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      )
    ]
    item.title = value
    return item
  }

  private func fileItem(_ path: String) -> HistoryItem {
    let url = URL(fileURLWithPath: path)
    let item = HistoryItem()
    item.contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: url.dataRepresentation
      )
    ]
    item.title = url.absoluteString
    return item
  }

  private func fileItems(_ paths: [String]) -> HistoryItem {
    let item = HistoryItem()
    item.contents = paths.map { path in
      let url = URL(fileURLWithPath: path)
      return HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: url.dataRepresentation
      )
    }
    item.title = paths.first.map { URL(fileURLWithPath: $0).absoluteString } ?? ""
    return item
  }

  // MARK: 1. Video classification

  @Test("Video files are detected by extension or UTType without catching images or documents")
  func videoDetection() {
    for ext in ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpg", "mpeg", "flv", "wmv", "ts", "3gp", "ogv"] {
      let url = URL(fileURLWithPath: "/tmp/clip.\(ext)")
      #expect(VideoFileDetector.isVideo(url: url), "expected .\(ext) to be a video")
    }
    #expect(VideoFileDetector.isVideo(url: URL(fileURLWithPath: "/tmp/clip.MOV")))

    for ext in ["png", "jpg", "jpeg", "heic", "gif", "pdf", "txt", "docx", "zip", ""] {
      let url = URL(fileURLWithPath: "/tmp/\(ext.isEmpty ? "plainfile" : "clip.\(ext)")")
      #expect(!VideoFileDetector.isVideo(url: url), "expected .\(ext) not to be a video")
    }

    #expect(VideoFileDetector.isVideo(fileItem("/tmp/movie.mp4")))
    #expect(!VideoFileDetector.isVideo(fileItem("/tmp/photo.png")))
    #expect(!VideoFileDetector.isVideo(fileItem("/tmp/report.pdf")))
    // Text that merely mentions a video extension is not a video file.
    #expect(!VideoFileDetector.isVideo(textItem("clip.mp4")))

    // Any video URL in a multi-file copy qualifies.
    let mixed = fileItems(["/tmp/photo.png", "/tmp/holiday.mov"])
    #expect(VideoFileDetector.isVideo(mixed))

    // Category matcher agrees and does not put images/documents into video.
    #expect(CardCategory.video.matches(fileItem("/tmp/movie.mp4")))
    #expect(!CardCategory.video.matches(fileItem("/tmp/photo.png")))
    #expect(!CardCategory.video.matches(textItem("https://example.com/video.mp4")))
  }

  // MARK: 2. Bank card Luhn validation

  @Test("Bank card detection accepts Luhn-valid card numbers and rejects phone/timestamp/order numbers")
  func bankCardDetection() {
    let valid = [
      "4111111111111111",
      "4111 1111 1111 1111",
      "4111-1111-1111-1111",
      "5555555555554444",
      "6222021234567894",
      "6222 0212 3456 7894",
      "378282246310005",
      "6228480402564890018"
    ]
    for number in valid {
      #expect(BankCardDetector.isValid(number), "expected \(number) to be valid")
      #expect(CardCategory.bankCard.matches(textItem(number)))
    }

    let invalid = [
      "4111111111111112", // fails Luhn
      "13912345678", // 11-digit phone number
      "1700000000000", // 13-digit millisecond timestamp (starts with 1)
      "1234567890123456", // 16 digits but failing Luhn and starting with 1
      "Order 4111111111111111", // not a pure card number
      "411111111111", // too short
      "41111111111111111111", // too long (20 digits)
      "hello world",
      ""
    ]
    for value in invalid {
      #expect(!BankCardDetector.isValid(value), "expected \(value) not to be valid")
      #expect(!CardCategory.bankCard.matches(textItem(value)))
    }

    // Luhn helper positive/negative checks.
    #expect(BankCardDetector.luhnValid("4111111111111111"))
    #expect(!BankCardDetector.luhnValid("4111111111111112"))
    #expect(!BankCardDetector.luhnValid(""))
  }

  // MARK: 3. Secrets / passwords

  @Test("Secret detection covers common key shapes and high-entropy random strings")
  func secretDetection() {
    let secrets = [
      "sk-proj-ABCdef1234567890XYZ",
      "ghp_1234567890abcdefghijklmnopqrstuvwx",
      "github_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz",
      "AKIAIOSFODNN7EXAMPLE",
      "AIzaSyA1234567890abcdefghijklmnopqr",
      "xoxb-1234567890-abcdefghij",
      "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA",
      "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
      "X7kP9mQ2rT5vW8yB3nL6"
    ]
    for value in secrets {
      #expect(SecretDetector.isSecret(value), "expected secret: \(value)")
    }
    #expect(CardCategory.secrets.matches(textItem("sk-proj-ABCdef1234567890XYZ")))
    #expect(CardCategory.secrets.matches(textItem("X7kP9mQ2rT5vW8yB3nL6")))

    let nonSecrets = [
      "https://example.com/some/very/long/path?token=abcdef123456",
      "http://example.com/eyJhbGciOiJIUzI1NiJ9",
      "www.example.com/abcdefghijklmnopqrstuvwxyz",
      "/Users/me/Documents/very-long-random-file-name-1234",
      "~/Library/Application Support/Maccy/history-store-1234567890",
      "./relative/path/with/random-looking-name-1234567890",
      "123e4567-e89b-12d3-a456-426614174000",
      "The quick brown fox jumps over the lazy dog",
      "userAuthenticationToken",
      "sk-short",
      "hello world 1234567890 ABCdef",
      ""
    ]
    for value in nonSecrets {
      #expect(!SecretDetector.isSecret(value), "expected NOT secret: \(value)")
      #expect(!CardCategory.secrets.matches(textItem(value)))
    }

    // Thresholds are configurable.
    #expect(SecretDetector.isSecret("X7kP9mQ2rT5vW8yB3nL6"))
    #expect(!SecretDetector.isSecret("X7kP9mQ2rT5vW8yB3nL6", minLength: 25))
    #expect(!SecretDetector.isSecret("X7kP9mQ2rT5vW8yB3nL6", minEntropy: 4.9))
    #expect(SecretDetector.shannonEntropy("aaaaaaaa") == 0)
  }

  // MARK: 4. Custom classification rules

  @Test("Custom rules match contains / prefix / regex / domain / fileExtension")
  func customRuleMatching() {
    let contains = ClassificationRule(
      name: "invoice", matchType: .contains, pattern: "Invoice", targetID: "x"
    )
    #expect(contains.matches(textItem("2024 INVOICE #42")))
    #expect(!contains.matches(textItem("receipt #42")))

    let prefix = ClassificationRule(
      name: "work links", matchType: .prefix, pattern: "https://work", targetID: "x"
    )
    #expect(prefix.matches(textItem("https://work.example.com/docs")))
    #expect(!prefix.matches(textItem("see https://work.example.com")))

    let regex = ClassificationRule(
      name: "aws key", matchType: .regex, pattern: "AKIA[0-9A-Z]{16}", targetID: "x"
    )
    #expect(regex.matches(textItem("AKIAIOSFODNN7EXAMPLE")))
    #expect(!regex.matches(textItem("AKIA123")))

    let domain = ClassificationRule(
      name: "github", matchType: .domain, pattern: "github.com", targetID: "x"
    )
    #expect(domain.matches(textItem("https://gist.github.com/abc")))
    #expect(domain.matches(textItem("https://github.com/mottzz87/Maccy")))
    #expect(!domain.matches(textItem("https://notgithub.com/abc")))
    #expect(!domain.matches(textItem("https://example.com/github.com")))

    let ext = ClassificationRule(
      name: "pdfs", matchType: .fileExtension, pattern: ".PDF", targetID: "x"
    )
    #expect(ext.matches(fileItem("/tmp/report.pdf")))
    #expect(!ext.matches(fileItem("/tmp/report.txt")))
    #expect(!ext.matches(textItem("report.pdf")))

    // Invalid regex never crashes and never matches.
    let invalidRegex = ClassificationRule(
      name: "broken", matchType: .regex, pattern: "[unterminated", targetID: "x"
    )
    #expect(!invalidRegex.matches(textItem("[unterminated")))
    #expect(ClassificationRule.regexError(for: "[unterminated") != nil)
    #expect(ClassificationRule.regexError(for: "AKIA[0-9A-Z]{16}") == nil)

    // Disabled rules never match.
    let disabled = ClassificationRule(
      name: "off", enabled: false, matchType: .contains, pattern: "invoice", targetID: "x"
    )
    #expect(!disabled.matches(textItem("invoice")))

    // Rule targeting a default category adds matching items to that category.
    let settings = SmartCategorySettings(
      rules: [
        ClassificationRule(
          name: "order as card", matchType: .contains, pattern: "ORDERPAY",
          targetKind: .category, targetID: CardCategory.bankCard.rawValue
        )
      ]
    )
    let item = textItem("ORDERPAY 12345")
    #expect(settings.matches(category: .bankCard, item: item))
    #expect(!settings.matches(category: .bankCard, item: textItem("plain text")))
    #expect(!CardCategory.bankCard.matches(item))
  }

  @Test("SmartCategorySettings decodes older/partial JSON with defaults")
  func settingsDecodingDefaults() throws {
    let json = Data("{\"secretMinLength\":24}".utf8)
    let decoded = try JSONDecoder().decode(SmartCategorySettings.self, from: json)
    #expect(decoded.secretMinLength == 24)
    #expect(decoded.secretMinEntropy == SmartCategorySettings.defaultSecretMinEntropy)
    #expect(decoded.enabledCategories == SmartCategorySettings.defaultEnabledCategories)
    #expect(decoded.rules.isEmpty)

    let clamped = SmartCategorySettings(
      enabledCategories: ["video", "not-a-category", "secrets"],
      secretMinLength: 1,
      secretMinEntropy: 99
    ).normalized()
    #expect(clamped.secretMinLength == 8)
    #expect(clamped.secretMinEntropy == 8)
    #expect(clamped.enabledCategories == [CardCategory.video.rawValue, CardCategory.secrets.rawValue])
    #expect(decoded.customNames.isEmpty)
  }

  @Test("Default categories can be renamed; blank/unknown names normalize away (T-1226)")
  func categoryRename() {
    let settings = SmartCategorySettings(customNames: [
      CardCategory.all.rawValue: "  全部记录  ",
      CardCategory.images.rawValue: "   ",
      "not-a-category": "ghost"
    ]).normalized()
    #expect(settings.displayTitle(for: .all) == "全部记录")
    #expect(settings.displayTitle(for: .images) == CardCategory.images.localizedTitle)
    #expect(settings.customNames["not-a-category"] == nil)

    let store = SmartCategoryStore(settings: SmartCategorySettings())
    store.setCategoryName(.links, "常用链接")
    #expect(store.displayTitle(for: .links) == "常用链接")
    store.setCategoryName(.links, "  ")
    #expect(store.displayTitle(for: .links) == CardCategory.links.localizedTitle)
    store.setCategoryName(.pinned, "置顶区")
    store.resetDefaultCategorySettings()
    #expect(store.settings.customNames.isEmpty)
  }

  // MARK: - T-1239 tag drag reorder

  @Test("Category order normalizes, persists, survives hidden categories and reset restores default")
  func categoryOrdering() {
    let saved = Defaults[.smartCategorySettings]
    defer {
      Defaults[.smartCategorySettings] = saved
      SmartCategoryStore.shared.reloadFromDefaults()
    }
    Defaults[.smartCategorySettings] = SmartCategorySettings()

    // Normalization: keeps known categories once in the given order, drops
    // unknown raw values and appends missing built-ins in default order.
    let normalized = SmartCategorySettings(
      categoryOrder: ["links", "bogus", "links", "all"]
    ).normalized()
    #expect(Array(normalized.categoryOrder.prefix(3)) == ["links", "all", "images"])
    #expect(Set(normalized.categoryOrder) == Set(SmartCategorySettings.defaultCategoryOrder))
    #expect(normalized.enabledCategories.first == CardCategory.links.rawValue)

    // Old JSON without categoryOrder decodes to the default order.
    let legacy = try? JSONDecoder().decode(
      SmartCategorySettings.self,
      from: Data("{\"enabledCategories\":[\"secrets\"]}".utf8)
    )
    #expect(legacy?.categoryOrder == SmartCategorySettings.defaultCategoryOrder)
    #expect(legacy?.enabledCategories == [CardCategory.secrets.rawValue])

    let store = SmartCategoryStore(settings: SmartCategorySettings())
    #expect(store.orderedCategories == CardCategory.allCases)
    #expect(store.enabledCategories == CardCategory.allCases)

    // Drag .links onto the left half of .images: before images.
    store.moveCategory(id: CardCategory.links.rawValue, relativeTo: CardCategory.images.rawValue, after: false)
    #expect(Array(store.orderedCategories.prefix(3)) == [.all, .links, .images])
    #expect(Array(store.enabledCategories.prefix(3)) == [.all, .links, .images])

    // Drag .pinned onto the right half of .images: after images.
    store.moveCategory(id: CardCategory.pinned.rawValue, relativeTo: CardCategory.images.rawValue, after: true)
    #expect(Array(store.orderedCategories.prefix(5)) == [.all, .links, .images, .pinned, .video])

    // Hidden categories keep their slot in the full order and come back at
    // the same place (filtering does not reshuffle the pills).
    store.setCategoryEnabled(.video, false)
    #expect(!store.enabledCategories.contains(.video))
    #expect(store.orderedCategories.contains(.video))
    store.setCategoryEnabled(.video, true)
    #expect(Array(store.enabledCategories.prefix(5)) == [.all, .links, .images, .pinned, .video])

    // Self-drop and unknown ids are no-ops.
    let before = store.settings.categoryOrder
    store.moveCategory(id: CardCategory.links.rawValue, relativeTo: CardCategory.links.rawValue, after: true)
    store.moveCategory(id: "missing", relativeTo: CardCategory.links.rawValue, after: false)
    store.moveCategory(id: CardCategory.links.rawValue, relativeTo: "missing", after: false)
    #expect(store.settings.categoryOrder == before)

    // Persisted: a fresh store reads the same order back after a restart.
    let reloaded = SmartCategoryStore()
    #expect(reloaded.settings.categoryOrder == store.settings.categoryOrder)
    #expect(Array(reloaded.enabledCategories.prefix(5)) == [.all, .links, .images, .pinned, .video])

    // IndexSet form (ForEach.onMove): move the last pill to the front.
    store.moveCategories(from: IndexSet(integer: store.orderedCategories.count - 1), to: 0)
    #expect(store.orderedCategories.first == .secrets)
    #expect(SmartCategoryStore().orderedCategories.first == .secrets)

    // Restore Defaults puts the pill order back to the default.
    store.resetDefaultCategorySettings()
    #expect(store.settings.categoryOrder == SmartCategorySettings.defaultCategoryOrder)
    #expect(store.orderedCategories == CardCategory.allCases)
    #expect(store.enabledCategories == CardCategory.allCases)
  }
}

// MARK: - History / store integration (serialized with SharedStateTests)

extension SharedStateTests {
  @MainActor
  final class SmartCategoryClearTests {
    let savedSize = Defaults[.size]
    let savedSortBy = Defaults[.sortBy]
    let savedPinTo = Defaults[.pinTo]
    let savedSettings = Defaults[.smartCategorySettings]
    let history = History.shared

    init() {
      History.shared.clearAll()
      Defaults[.size] = 50
      Defaults[.sortBy] = .firstCopiedAt
      Defaults[.pinTo] = .bottom
      Defaults[.smartCategorySettings] = SmartCategorySettings()
      SmartCategoryStore.shared.reloadFromDefaults()
    }

    deinit {
      Defaults[.size] = savedSize
      Defaults[.sortBy] = savedSortBy
      Defaults[.pinTo] = savedPinTo
      Defaults[.smartCategorySettings] = savedSettings
    }

    private func addText(_ value: String) -> HistoryItemDecorator {
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value.data(using: .utf8)
        )
      ]
      item.numberOfCopies = 1
      item.title = value
      return history.add(item)
    }

    private func titleSet() -> Set<String> {
      Set(history.items.toArray().map { $0.item.title })
    }

    private func assertStorageCounts(items: Int, contents: Int) throws {
      let context = Storage.shared.context
      let itemCount = try context.fetchCount(FetchDescriptor<HistoryItem>())
      let contentCount = try context.fetchCount(FetchDescriptor<HistoryItemContent>())
      #expect(itemCount == items)
      #expect(contentCount == contents)
    }

    @Test("Category clear scope counts and deletes only that category's unpinned items")
    func categoryClearScope() async throws {
      let bank = addText("4111 1111 1111 1111")
      let secret = addText("sk-proj-ABCdef1234567890XYZ")
      let plain = addText("hello world")
      let pinnedBank = addText("5555 5555 5555 4444")
      history.togglePin(pinnedBank)

      let scope = history.clearScope(scope: .category(.bankCard))
      #expect(scope.scopeName == CardCategory.bankCard.localizedTitle)
      #expect(scope.count == 1)
      #expect(scope.pinnedPreserved == 1)
      #expect(!scope.includesPinned)

      let deleted = await history.clear(scope: .category(.bankCard))
      #expect(deleted == 1)
      #expect(titleSet() == ["sk-proj-ABCdef1234567890XYZ", "hello world", "5555 5555 5555 4444"])
      #expect(!history.items.toArray().contains { $0.id == bank.id })
      #expect(history.items.toArray().contains { $0.id == secret.id })
      #expect(history.items.toArray().contains { $0.id == plain.id })
      #expect(history.items.toArray().contains { $0.id == pinnedBank.id })
      try assertStorageCounts(items: 3, contents: 3)
    }

    @Test("Rule-matched items are included in category clear scope")
    func ruleCategoryClearScope() async throws {
      defer {
        Defaults[.smartCategorySettings] = SmartCategorySettings()
        SmartCategoryStore.shared.reloadFromDefaults()
      }
      SmartCategoryStore.shared.addRule(
        ClassificationRule(
          name: "order pay",
          matchType: .contains,
          pattern: "ORDERPAY",
          targetKind: .category,
          targetID: CardCategory.bankCard.rawValue
        )
      )
      addText("ORDERPAY 12345")
      addText("plain order")
      let realCard = addText("4111111111111111")

      let scope = history.clearScope(scope: .category(.bankCard))
      #expect(scope.count == 2)

      let deleted = await history.clear(scope: .category(.bankCard))
      #expect(deleted == 2)
      #expect(titleSet() == ["plain order"])
      #expect(!history.items.toArray().contains { $0.id == realCard.id })
    }

    @Test("Pinboard clear scope keeps pinned members and drops deleted memberships")
    func pinboardClearScope() async throws {
      let store = PinboardStore.shared
      let board = try #require(store.addBoard(name: "T-cat scope", color: .red))
      defer { store.deleteBoard(id: board.id) }

      let tagged = addText("tagged")
      let untagged = addText("untagged")
      let pinned = addText("pinned-tagged")
      history.togglePin(pinned)
      store.assign(fingerprint: store.fingerprint(for: tagged), anchor: PinboardStore.anchor(for: tagged.item.firstCopiedAt), toBoard: board.id)
      store.assign(fingerprint: store.fingerprint(for: pinned), anchor: PinboardStore.anchor(for: pinned.item.firstCopiedAt), toBoard: board.id)
      let current = try #require(store.board(withID: board.id))

      let scope = history.clearScope(scope: .pinboard(board.id))
      #expect(scope.scopeName == "T-cat scope")
      #expect(scope.count == 1)
      #expect(scope.pinnedPreserved == 1)
      #expect(!scope.includesPinned)

      let deleted = await history.clear(scope: .pinboard(board.id))
      #expect(deleted == 1)
      #expect(titleSet() == ["untagged", "pinned-tagged"])
      #expect(history.items.toArray().contains { $0.id == untagged.id })
      #expect(history.items.toArray().contains { $0.id == pinned.id })
      #expect(!history.items.toArray().contains { $0.id == tagged.id })
      try assertStorageCounts(items: 2, contents: 2)
      #expect(store.board(withID: board.id)?.itemIDs == [store.fingerprint(for: pinned)])
    }

    @Test("Default and clear-all scope counts")
    func defaultAndAllScopeCounts() {
      addText("foo")
      addText("bar")
      let pinned = addText("baz")
      history.togglePin(pinned)

      let scope = history.clearScope(scope: .all)
      #expect(scope.scopeName == nil)
      #expect(scope.count == 2)
      #expect(scope.pinnedPreserved == 1)
      #expect(!scope.includesPinned)

      let all = history.clearScope(scope: .allIncludingPinned)
      #expect(all.count == 3)
      #expect(all.pinnedPreserved == 0)
      #expect(all.includesPinned)

      // The default clear keeps the pinned item and its tag membership.
      let store = PinboardStore.shared
      let board = store.addBoard(name: "T-cat default", color: .blue)!
      defer { store.deleteBoard(id: board.id) }
      let pinnedFingerprint = store.fingerprint(for: pinned)
      store.assign(fingerprint: pinnedFingerprint, toBoard: board.id)
      history.clear()
      #expect(titleSet() == ["baz"])
      #expect(store.board(withID: board.id)?.itemIDs == [pinnedFingerprint])
    }

    @Test("Deleting a single card drops its tag memberships")
    func singleDeleteDropsMembership() throws {
      let store = PinboardStore.shared
      let board = try #require(store.addBoard(name: "T-cat single", color: .blue))
      defer { store.deleteBoard(id: board.id) }

      let foo = addText("foo")
      let bar = addText("bar")
      store.assign(fingerprint: store.fingerprint(for: foo), toBoard: board.id)
      store.assign(fingerprint: store.fingerprint(for: bar), toBoard: board.id)

      history.delete(foo)

      #expect(titleSet() == ["bar"])
      #expect(store.board(withID: board.id)?.itemIDs == [store.fingerprint(for: bar)])
    }

    @Test("Pinboard-target rule tags new copies and applies to loaded history")
    func pinboardRuleAutoTagging() throws {
      defer {
        Defaults[.smartCategorySettings] = SmartCategorySettings()
        SmartCategoryStore.shared.reloadFromDefaults()
      }
      let store = PinboardStore.shared
      let board = try #require(store.addBoard(name: "T-cat invoices", color: .green))
      defer { store.deleteBoard(id: board.id) }

      let rule = ClassificationRule(
        name: "invoices",
        matchType: .contains,
        pattern: "INVOICE",
        targetKind: .pinboard,
        targetID: board.id
      )
      SmartCategoryStore.shared.addRule(rule)

      let tagged = addText("paid invoice 42")
      let other = addText("lunch receipt")
      let fingerprint = store.fingerprint(for: tagged)
      #expect(store.contains(fingerprint: fingerprint, inBoard: board.id))
      #expect(!store.contains(fingerprint: store.fingerprint(for: other), inBoard: board.id))

      // "Apply to loaded history" tags an existing matching card without
      // modifying its stored contents.
      let preExisting = addText("another invoice from before the rule")
      // add() already runs the rule; remove this membership to simulate a
      // card that existed before the rule was created.
      let preFingerprint = store.fingerprint(for: preExisting)
      store.remove(fingerprint: preFingerprint, fromBoard: board.id)
      #expect(!store.contains(fingerprint: preFingerprint, inBoard: board.id))

      let added = SmartCategoryStore.shared.applyPinboardRulesToLoadedHistory()
      #expect(added >= 1)
      #expect(store.contains(fingerprint: preFingerprint, inBoard: board.id))
    }

    @Test("Store CRUD persists settings and validates regular expressions")
    func storeCRUD() throws {
      Defaults[.smartCategorySettings] = SmartCategorySettings()
      defer {
        Defaults[.smartCategorySettings] = savedSettings
        SmartCategoryStore.shared.reloadFromDefaults()
      }
      let store = SmartCategoryStore()
      #expect(store.isCategoryEnabled(.video))
      #expect(store.isCategoryEnabled(.all))

      store.setCategoryEnabled(.video, false)
      #expect(!store.isCategoryEnabled(.video))
      #expect(!store.enabledCategories.contains(.video))
      #expect(store.enabledCategories.first == .all)
      let reloaded = SmartCategoryStore()
      #expect(!reloaded.isCategoryEnabled(.video))

      store.setCategoryEnabled(.video, true)
      store.setSecretMinLength(30)
      store.setSecretMinEntropy(4.2)
      #expect(store.settings.secretMinLength == 30)
      #expect(store.settings.secretMinEntropy == 4.2)

      let rule = ClassificationRule(
        name: "work", matchType: .contains, pattern: "work", targetID: "board-1"
      )
      store.addRule(rule)
      #expect(store.settings.rules.count == 1)
      var edited = rule
      edited.name = "work links"
      edited.matchType = .prefix
      store.updateRule(edited)
      #expect(store.rule(withID: rule.id)?.name == "work links")
      #expect(store.rule(withID: rule.id)?.matchType == .prefix)

      store.setRuleEnabled(id: rule.id, false)
      #expect(store.rule(withID: rule.id)?.enabled == false)
      let reloadedWithRule = SmartCategoryStore()
      #expect(reloadedWithRule.settings.rules.first?.id == rule.id)
      #expect(reloadedWithRule.settings.rules.first?.enabled == false)

      store.deleteRule(id: rule.id)
      #expect(store.settings.rules.isEmpty)

      store.resetDefaultCategorySettings()
      #expect(store.settings.secretMinLength == SmartCategorySettings.defaultSecretMinLength)
      #expect(store.settings.secretMinEntropy == SmartCategorySettings.defaultSecretMinEntropy)
      #expect(store.settings.enabledCategories == SmartCategorySettings.defaultEnabledCategories)

      #expect(store.regexError(for: "[") != nil)
      #expect(store.regexError(for: "^https?://") == nil)
    }
  }
}
