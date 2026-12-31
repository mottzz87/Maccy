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
