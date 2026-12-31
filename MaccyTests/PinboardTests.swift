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

struct TrayKeyClassifierTests {
  @Test("Tray keys classified, target-app keys pass")
  func classify() {
    #expect(TrayKeyClassifier.action(keyCode: 53, flags: [], characters: nil, charactersIgnoringModifiers: nil) == .closeOrClearSearch)
    #expect(TrayKeyClassifier.action(keyCode: 36, flags: [], characters: "\r", charactersIgnoringModifiers: "\r") == .selectCurrent)
    #expect(TrayKeyClassifier.action(keyCode: 124, flags: [], characters: nil, charactersIgnoringModifiers: nil) == .moveNext)
    #expect(TrayKeyClassifier.action(keyCode: 123, flags: [], characters: nil, charactersIgnoringModifiers: nil) == .movePrevious)
    #expect(TrayKeyClassifier.action(keyCode: 17, flags: [.command], characters: "t", charactersIgnoringModifiers: "t") == .editTags)
    #expect(TrayKeyClassifier.action(keyCode: 18, flags: [.command], characters: "1", charactersIgnoringModifiers: "1") == .quickPaste(1))
    #expect(TrayKeyClassifier.action(keyCode: 25, flags: [.option, .shift], characters: "9", charactersIgnoringModifiers: "9") == .quickPaste(9))
    #expect(TrayKeyClassifier.action(keyCode: 0, flags: [], characters: "a", charactersIgnoringModifiers: "a") == .typeSearch("a"))
    #expect(TrayKeyClassifier.action(keyCode: 51, flags: [], characters: nil, charactersIgnoringModifiers: nil) == .deleteSearchChar)
    // ⌘Q / ⌘C / global-hotkey style combos pass through untouched.
    #expect(TrayKeyClassifier.action(keyCode: 12, flags: [.command], characters: "q", charactersIgnoringModifiers: "q") == .pass)
    #expect(TrayKeyClassifier.action(keyCode: 8, flags: [.command], characters: "c", charactersIgnoringModifiers: "c") == .pass)
    #expect(TrayKeyClassifier.action(keyCode: 9, flags: [.command, .shift], characters: "V", charactersIgnoringModifiers: "v") == .pass)
  }
}
