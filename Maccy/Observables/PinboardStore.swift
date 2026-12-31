import AppKit
import CryptoKit
import Defaults
import Foundation
import Observation

/// The eight tag colors offered by the pinboard context menu (Paste style).
nonisolated enum PinboardColor: String, Codable, CaseIterable, Identifiable, Sendable {
  case red
  case orange
  case yellow
  case green
  case blue
  case purple
  case pink
  case gray

  var id: String { rawValue }

  var hex: UInt32 {
    switch self {
    case .red: return 0xF25555
    case .orange: return 0xF59E0B
    case .yellow: return 0xF7C948
    case .green: return 0x34C759
    case .blue: return 0x5B9CF6
    case .purple: return 0xA855F7
    case .pink: return 0xF06292
    case .gray: return 0x8E8E93
    }
  }

  var titleKey: String { "pinboard_color_\(rawValue)" }
}

/// A named, color-coded tag that groups clipboard cards ("pinboard").
///
/// Cards are referenced by their stable content fingerprint (see
/// `PinboardStore.fingerprint(for:)`), never by a SwiftData attribute, so
/// membership survives restarts and Maccy's duplicate-merge logic without
/// touching the existing SwiftData schema.
nonisolated struct Pinboard: Codable, Equatable, Identifiable, Sendable {
  var id: String
  var name: String
  var color: PinboardColor
  var itemIDs: [String]

  init(
    id: String = UUID().uuidString,
    name: String,
    color: PinboardColor,
    itemIDs: [String] = []
  ) {
    self.id = id
    self.name = name
    self.color = color
    self.itemIDs = itemIDs
  }
}

/// Persisted container so `Defaults` stores one JSON blob (same pattern as
/// `PinOrder`).
nonisolated struct PinboardData: Codable, Equatable, Defaults.Serializable {
  var boards: [Pinboard]

  init(boards: [Pinboard] = []) {
    self.boards = boards
  }
}

/// User-created pinboard tags: CRUD, color, persistence and card membership.
/// Lightweight `Defaults` storage only – history items are never modified.
@Observable
final class PinboardStore {
  static let shared = PinboardStore()

  private(set) var boards: [Pinboard] = []

  /// In-memory indexes (ISS-452 / T-1160): board -> member fingerprints and
  /// fingerprint -> board ids, so filtering and per-card tag lookup are O(1)
  /// instead of rebuilding sets / scanning every board per card per frame.
  @ObservationIgnored
  private var boardFingerprintSets: [String: Set<String>] = [:]
  @ObservationIgnored
  private var fingerprintToBoardIDs: [String: [String]] = [:]

  @ObservationIgnored
  private var fingerprintCache: [ObjectIdentifier: String] = [:]

  /// Pasteboard types dropped before hashing because they change on every
  /// copy (`modified`) or are app metadata – mirrors `HistoryItem.supersedes`.
  nonisolated private static let transientTypeValues: Set<String> = [
    NSPasteboard.PasteboardType.modified.rawValue,
    NSPasteboard.PasteboardType.fromMaccy.rawValue,
    NSPasteboard.PasteboardType.linkPresentationMetadata.rawValue,
    NSPasteboard.PasteboardType.source.rawValue,
    NSPasteboard.PasteboardType.customWebKitPasteboardData.rawValue,
    NSPasteboard.PasteboardType.customChromiumWebData.rawValue,
    NSPasteboard.PasteboardType.chromiumSourceUrl.rawValue,
    NSPasteboard.PasteboardType.chromiumSourceToken.rawValue,
    NSPasteboard.PasteboardType.notesRichText.rawValue
  ]

  init() {
    boards = Defaults[.pinboards].boards
    rebuildIndexes()
  }

  private func rebuildIndexes() {
    boardFingerprintSets = [:]
    fingerprintToBoardIDs = [:]
    for board in boards {
      boardFingerprintSets[board.id] = Set(board.itemIDs)
      for fingerprint in board.itemIDs {
        fingerprintToBoardIDs[fingerprint, default: []].append(board.id)
      }
    }
  }

  /// Case-insensitive duplicate-name check (excluding the board being edited).
  func isDuplicateName(_ name: String, excludingBoardID: String? = nil) -> Bool {
    let normalized = Self.normalizedName(name).lowercased()
    guard !normalized.isEmpty else { return false }
    return boards.contains {
      $0.id != excludingBoardID && $0.name.lowercased() == normalized
    }
  }

  /// All tags attached to a card, in board order. O(1) via reverse index.
  func boards(forFingerprint fingerprint: String) -> [Pinboard] {
    guard let ids = fingerprintToBoardIDs[fingerprint] else { return [] }
    let byID = Dictionary(uniqueKeysWithValues: boards.map { ($0.id, $0) })
    return ids.compactMap { byID[$0] }
  }

  // MARK: - Tag CRUD

  @discardableResult
  func addBoard(name: String, color: PinboardColor) -> Pinboard? {
    let trimmed = Self.normalizedName(name)
    guard !trimmed.isEmpty, !isDuplicateName(trimmed) else { return nil }
    let board = Pinboard(name: trimmed, color: color)
    boards.append(board)
    persist()
    return board
  }

  func renameBoard(id: String, to name: String) {
    updateBoard(id: id, name: name, color: nil)
  }

  /// Rename and/or recolor in one edit (the editor sheet edits both).
  func updateBoard(id: String, name: String, color: PinboardColor?) {
    let trimmed = Self.normalizedName(name)
    guard !trimmed.isEmpty,
          !isDuplicateName(trimmed, excludingBoardID: id),
          let index = boards.firstIndex(where: { $0.id == id }) else { return }
    boards[index].name = trimmed
    if let color {
      boards[index].color = color
    }
    persist()
  }

  func setColor(_ color: PinboardColor, forBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    boards[index].color = color
    persist()
  }

  /// Deletes only the tag itself. Clipboard history cards are left untouched.
  func deleteBoard(id: String) {
    guard boards.contains(where: { $0.id == id }) else { return }
    boards.removeAll { $0.id == id }
    persist()
  }

  // MARK: - Card membership

  func board(withID id: String) -> Pinboard? {
    boards.first { $0.id == id }
  }

  func fingerprints(forBoard id: String) -> Set<String> {
    boardFingerprintSets[id] ?? []
  }

  func contains(fingerprint: String, inBoard id: String) -> Bool {
    boardFingerprintSets[id]?.contains(fingerprint) ?? false
  }

  func isInAnyBoard(fingerprint: String) -> Bool {
    fingerprintToBoardIDs[fingerprint]?.isEmpty == false
  }

  func assign(fingerprint: String, toBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    guard !boards[index].itemIDs.contains(fingerprint) else { return }
    boards[index].itemIDs.append(fingerprint)
    persist()
  }

  func toggle(fingerprint: String, inBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    if let existing = boards[index].itemIDs.firstIndex(of: fingerprint) {
      boards[index].itemIDs.remove(at: existing)
    } else {
      boards[index].itemIDs.append(fingerprint)
    }
    persist()
  }

  func remove(fingerprint: String, fromBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    guard boards[index].itemIDs.contains(fingerprint) else { return }
    boards[index].itemIDs.removeAll { $0 == fingerprint }
    persist()
  }

  func removeFromAllBoards(fingerprint: String) {
    var changed = false
    for index in boards.indices where boards[index].itemIDs.contains(fingerprint) {
      boards[index].itemIDs.removeAll { $0 == fingerprint }
      changed = true
    }
    if changed {
      persist()
    }
  }

  // MARK: - Stable content fingerprint

  /// Fingerprint of the card's stored contents, cached per live `HistoryItem`
  /// instance (the decorator is recreated on every history load).
  func fingerprint(for decorator: HistoryItemDecorator) -> String {
    let key = ObjectIdentifier(decorator.item)
    if let cached = fingerprintCache[key] {
      return cached
    }
    let value = Self.fingerprint(for: decorator.item)
    fingerprintCache[key] = value
    return value
  }

  /// SHA-256 over the item's non-transient `(type, value)` contents sorted
  /// deterministically. Purely derived from persisted content – no schema
  /// change and no stored attribute – so it is identical across launches and
  /// matches Maccy's duplicate-detection identity.
  static func fingerprint(for item: HistoryItem) -> String {
    var hasher = SHA256()
    let contents = item.contents
      .filter { !transientTypeValues.contains($0.type) }
      .sorted { lhs, rhs in
        if lhs.type != rhs.type {
          return lhs.type < rhs.type
        }
        let lhsData = lhs.value ?? Data()
        let rhsData = rhs.value ?? Data()
        if lhsData.count != rhsData.count {
          return lhsData.count < rhsData.count
        }
        return lhsData.lexicographicallyPrecedes(rhsData)
      }
    for content in contents {
      hasher.update(data: Data(content.type.utf8))
      hasher.update(data: Data([0]))
      if let value = content.value {
        hasher.update(data: value)
      }
      hasher.update(data: Data([0xFF]))
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  // MARK: - Persistence

  private func persist() {
    rebuildIndexes()
    Defaults[.pinboards] = PinboardData(boards: boards)
  }

  private static func normalizedName(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
