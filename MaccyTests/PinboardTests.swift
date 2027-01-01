import AppKit
import Defaults
import Testing
@testable import Maccy

@MainActor
struct PinboardTests {
  private func item(_ value: String, modified: String? = nil) -> HistoryItem {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: modified?.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    item.contents = contents
    item.title = value
    return item
  }

  @Test("Fingerprint ignores transient types")
  func fingerprintStability() {
    let first = item("hello", modified: "1")
    let second = item("hello", modified: "2")
    let different = item("different")

    #expect(PinboardStore.fingerprint(for: first) == PinboardStore.fingerprint(for: second))
    #expect(PinboardStore.fingerprint(for: first) != PinboardStore.fingerprint(for: different))
  }

  @Test("Pinboard CRUD, membership and persistence")
  func crudAndPersistence() {
    let saved = Defaults[.pinboards]
    defer { Defaults[.pinboards] = saved }

    Defaults[.pinboards] = PinboardData()
    let store = PinboardStore()

    #expect(store.addBoard(name: "   ", color: .red) == nil)

    let board = store.addBoard(name: "  实用链接 ", color: .red)
    #expect(board?.name == "实用链接")
    #expect(store.boards.count == 1)

    let id = board!.id
    store.renameBoard(id: id, to: "秘钥")
    #expect(store.board(withID: id)?.name == "秘钥")

    store.renameBoard(id: id, to: "   ")
    #expect(store.board(withID: id)?.name == "秘钥")

    store.setColor(.blue, forBoard: id)
    #expect(store.board(withID: id)?.color == .blue)

    store.assign(fingerprint: "fp-1", toBoard: id)
    store.assign(fingerprint: "fp-1", toBoard: id)
    #expect(store.board(withID: id)?.itemIDs == ["fp-1"])
    #expect(store.isInAnyBoard(fingerprint: "fp-1"))

    // Persisted: a fresh store reads the same boards back.
    let reloaded = PinboardStore()
    #expect(reloaded.board(withID: id)?.name == "秘钥")
    #expect(reloaded.board(withID: id)?.color == .blue)
    #expect(reloaded.fingerprints(forBoard: id) == ["fp-1"])

    reloaded.removeFromAllBoards(fingerprint: "fp-1")
    #expect(reloaded.board(withID: id)?.itemIDs.isEmpty == true)

    reloaded.deleteBoard(id: id)
    #expect(reloaded.boards.isEmpty)
    #expect(PinboardStore().boards.isEmpty)
  }

  @Test("Tag anchors survive reload, duplicate names are rejected, edit keeps color")
  func anchorsDuplicateAndEdit() {
    let saved = Defaults[.pinboards]
    defer { Defaults[.pinboards] = saved }

    Defaults[.pinboards] = PinboardData()
    let store = PinboardStore()

    let red = store.addBoard(name: "Work", color: .red)!
    #expect(store.addBoard(name: "work", color: .blue) == nil)
    let blue = store.addBoard(name: "Links", color: .blue)!
    #expect(store.addBoard(name: " links ", color: .green) == nil)

    let anchor = PinboardStore.anchor(for: Date(timeIntervalSinceReferenceDate: 12_345.6789))
    store.toggle(fingerprint: "fp-a", anchor: anchor, inBoard: red.id)
    #expect(store.anchorMap(forBoard: red.id) == ["fp-a": anchor])
    #expect(store.contains(fingerprint: "fp-a", inBoard: red.id))

    // Editing keeps the original color when only the name changes.
    store.updateBoard(id: red.id, name: "工作", color: red.color)
    #expect(store.board(withID: red.id)?.name == "工作")
    #expect(store.board(withID: red.id)?.color == .red)
    // Duplicate edit is rejected and leaves the tag untouched.
    store.updateBoard(id: red.id, name: "links", color: .pink)
    #expect(store.board(withID: red.id)?.name == "工作")
    #expect(store.board(withID: red.id)?.color == .red)
    // Recolor works.
    store.updateBoard(id: blue.id, name: "Links", color: .purple)
    #expect(store.board(withID: blue.id)?.color == .purple)

    let reloaded = PinboardStore()
    #expect(reloaded.anchorMap(forBoard: red.id) == ["fp-a": anchor])
    #expect(reloaded.board(withID: red.id)?.name == "工作")

    // Untagging removes the anchor; the tag itself stays.
    reloaded.toggle(fingerprint: "fp-a", anchor: anchor, inBoard: red.id)
    #expect(reloaded.anchorMap(forBoard: red.id).isEmpty)
    #expect(reloaded.contains(fingerprint: "fp-a", inBoard: red.id) == false)
    #expect(reloaded.board(withID: red.id) != nil)
  }

  @Test("Drag payload round-trips fingerprint and anchor")
  func dragPayload() {
    let payload = HistoryCardDrag.payload(fingerprint: "abc123", anchor: "789")
    let parsed = HistoryCardDrag.parsePayload(payload)
    #expect(parsed?.fingerprint == "abc123")
    #expect(parsed?.anchor == "789")
    let legacy = HistoryCardDrag.parsePayload("legacy-fp")
    #expect(legacy?.fingerprint == "legacy-fp")
    #expect(legacy?.anchor == nil)
    #expect(HistoryCardDrag.parsePayload("") == nil)
  }

  @Test("Tray keyboard policy: only intercepts a presented non-key dock")
  func trayKeyPolicy() {
    #expect(
      TrayKeyPolicy.decision(
        isPresented: false, isDockKey: false, isEditingItem: false,
        hasModalWindow: false, isMenuTracking: false
      ) == .passThrough(.dockNotPresented)
    )
    #expect(
      TrayKeyPolicy.decision(
        isPresented: true, isDockKey: true, isEditingItem: false,
        hasModalWindow: false, isMenuTracking: false
      ) == .passThrough(.dockIsKey)
    )
    #expect(
      TrayKeyPolicy.decision(
        isPresented: true, isDockKey: false, isEditingItem: true,
        hasModalWindow: false, isMenuTracking: false
      ) == .passThrough(.editingItem)
    )
    #expect(
      TrayKeyPolicy.decision(
        isPresented: true, isDockKey: false, isEditingItem: false,
        hasModalWindow: true, isMenuTracking: false
      ) == .passThrough(.modalActive)
    )
    #expect(
      TrayKeyPolicy.decision(
        isPresented: true, isDockKey: false, isEditingItem: false,
        hasModalWindow: false, isMenuTracking: true
      ) == .passThrough(.menuTracking)
    )
    #expect(
      TrayKeyPolicy.decision(
        isPresented: true, isDockKey: false, isEditingItem: false,
        hasModalWindow: false, isMenuTracking: false
      ) == .dockOwnsKeyboard
    )

    // Typing: plain printable characters only.
    #expect(TrayKeyPolicy.isTypeToSearch(characters: "a", modifierFlags: []))
    #expect(TrayKeyPolicy.isTypeToSearch(characters: "あ", modifierFlags: [.shift]))
    #expect(!TrayKeyPolicy.isTypeToSearch(characters: "c", modifierFlags: [.command]))
    #expect(!TrayKeyPolicy.isTypeToSearch(characters: "\u{1B}", modifierFlags: []))
    #expect(!TrayKeyPolicy.isTypeToSearch(characters: nil, modifierFlags: []))

    // ⌘1-9 slots never leak, with or without a card in the slot.
    #expect(TrayKeyPolicy.isQuickPasteSlot(characters: "1", modifierFlags: [.command]))
    #expect(TrayKeyPolicy.isQuickPasteSlot(characters: "9", modifierFlags: [.command, .numericPad]))
    #expect(!TrayKeyPolicy.isQuickPasteSlot(characters: "0", modifierFlags: [.command]))
    #expect(!TrayKeyPolicy.isQuickPasteSlot(characters: "1", modifierFlags: []))

    // Plain Backspace / forward delete edit the search, ⌘⌫ is not plain.
    #expect(TrayKeyPolicy.isPlainDelete(keyCode: 51, modifierFlags: []))
    #expect(TrayKeyPolicy.isPlainDelete(keyCode: 117, modifierFlags: [.shift]))
    #expect(!TrayKeyPolicy.isPlainDelete(keyCode: 51, modifierFlags: [.command]))
    #expect(!TrayKeyPolicy.isPlainDelete(keyCode: 36, modifierFlags: []))
  }
}

@MainActor
struct PinboardIndexTests {
  @Test("Duplicate names rejected case-insensitively, rename+recolor together")
  func duplicateAndUpdate() {
    let saved = Defaults[.pinboards]
    defer { Defaults[.pinboards] = saved }
    Defaults[.pinboards] = PinboardData()
    let store = PinboardStore()

    let board = store.addBoard(name: "Work", color: .red)!
    #expect(store.addBoard(name: " work ", color: .blue) == nil)
    #expect(store.isDuplicateName("WORK"))
    #expect(!store.isDuplicateName("Work", excludingBoardID: board.id))

    let other = store.addBoard(name: "命令", color: .green)!
    store.updateBoard(id: other.id, name: "work", color: .purple)
    #expect(store.board(withID: other.id)?.name == "命令")

    store.updateBoard(id: board.id, name: "工作", color: .blue)
    #expect(store.board(withID: board.id)?.name == "工作")
    #expect(store.board(withID: board.id)?.color == .blue)
  }

  @Test("Reverse index returns all tags of a card")
  func reverseIndex() {
    let saved = Defaults[.pinboards]
    defer { Defaults[.pinboards] = saved }
    Defaults[.pinboards] = PinboardData()
    let store = PinboardStore()

    let a = store.addBoard(name: "A", color: .red)!
    let b = store.addBoard(name: "B", color: .blue)!
    store.assign(fingerprint: "fp-1", toBoard: a.id)
    store.assign(fingerprint: "fp-1", toBoard: b.id)
    store.assign(fingerprint: "fp-2", toBoard: a.id)

    #expect(store.boards(forFingerprint: "fp-1").map(\.name) == ["A", "B"])
    #expect(store.boards(forFingerprint: "fp-2").map(\.name) == ["A"])
    #expect(store.boards(forFingerprint: "none").isEmpty)
    #expect(store.fingerprints(forBoard: a.id) == ["fp-1", "fp-2"])

    store.toggle(fingerprint: "fp-1", inBoard: a.id)
    #expect(store.boards(forFingerprint: "fp-1").map(\.name) == ["B"])
    store.deleteBoard(id: b.id)
    #expect(store.boards(forFingerprint: "fp-1").isEmpty)
  }
}

@MainActor
struct PinboardOrderTests {
  @Test("Tag reorder moves relative to target and persists without losing members or anchors")
  func reorderTags() {
    let saved = Defaults[.pinboards]
    defer { Defaults[.pinboards] = saved }
    Defaults[.pinboards] = PinboardData()
    let store = PinboardStore()

    let a = store.addBoard(name: "A", color: .red)!
    let b = store.addBoard(name: "B", color: .blue)!
    let c = store.addBoard(name: "C", color: .green)!
    store.assign(fingerprint: "fp-a", anchor: "111", toBoard: a.id)
    #expect(store.boards.map(\.name) == ["A", "B", "C"])

    // Drag C onto the left half of A: before A.
    store.moveBoard(id: c.id, relativeTo: a.id, after: false)
    #expect(store.boards.map(\.name) == ["C", "A", "B"])

    // Drag A onto the right half of B: after B (to the end).
    store.moveBoard(id: a.id, relativeTo: b.id, after: true)
    #expect(store.boards.map(\.name) == ["C", "B", "A"])

    // Drag A onto the left half of C: to the front.
    store.moveBoard(id: a.id, relativeTo: c.id, after: false)
    #expect(store.boards.map(\.name) == ["A", "C", "B"])

    // Self-drop and unknown ids are no-ops.
    store.moveBoard(id: b.id, relativeTo: b.id, after: true)
    store.moveBoard(id: "missing", relativeTo: a.id, after: false)
    store.moveBoard(id: c.id, relativeTo: "missing", after: true)
    #expect(store.boards.map(\.name) == ["A", "C", "B"])

    // Tag membership, anchors and colors stay attached to each tag.
    #expect(store.board(withID: a.id)?.itemIDs == ["fp-a"])
    #expect(store.anchorMap(forBoard: a.id) == ["fp-a": "111"])
    #expect(store.board(withID: a.id)?.color == .red)
    #expect(store.board(withID: c.id)?.color == .green)
    #expect(store.boards(forFingerprint: "fp-a").map(\.name) == ["A"])

    // Persisted: a fresh store reads the same order after a restart.
    #expect(PinboardStore().boards.map(\.name) == ["A", "C", "B"])

    // IndexSet form (ForEach.onMove): move the last tag to the front.
    store.moveBoards(from: IndexSet(integer: 2), to: 0)
    #expect(store.boards.map(\.name) == ["B", "A", "C"])
    #expect(PinboardStore().boards.map(\.name) == ["B", "A", "C"])

    // Adding a new tag appends it to the end of the persisted order.
    let d = store.addBoard(name: "D", color: .purple)!
    #expect(store.boards.map(\.name) == ["B", "A", "C", "D"])
    #expect(PinboardStore().board(withID: d.id)?.name == "D")
    #expect(store.boards(forFingerprint: "fp-a").map(\.name) == ["A"])
  }
}
