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
  /// fingerprint → anchor (`PinboardStore.anchor(for:)`, derived from the
  /// card's immutable `firstCopiedAt`). Added in ISS-453 / T-1162 so a tag
  /// filter can match cards in the 50k-row full-history index by metadata
  /// without hashing contents. Optional so data written by an older build
  /// (no anchors) still decodes.
  var itemAnchors: [String: String]?

  init(
    id: String = UUID().uuidString,
    name: String,
    color: PinboardColor,
    itemIDs: [String] = [],
    itemAnchors: [String: String]? = nil
  ) {
    self.id = id
    self.name = name
    self.color = color
    self.itemIDs = itemIDs
    self.itemAnchors = itemAnchors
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
  }

  // MARK: - Tag CRUD

  /// Case-insensitive duplicate-name check (trimmed). `excluding` skips the
  /// tag being edited so keeping its own name is not a conflict.
  func nameExists(_ name: String, excluding id: String? = nil) -> Bool {
    let trimmed = Self.normalizedName(name)
    guard !trimmed.isEmpty else { return false }
    return boards.contains { board in
      board.id != id && board.name.compare(trimmed, options: [.caseInsensitive]) == .orderedSame
    }
  }

  @discardableResult
  func addBoard(name: String, color: PinboardColor) -> Pinboard? {
    let trimmed = Self.normalizedName(name)
    guard !trimmed.isEmpty, !nameExists(trimmed) else { return nil }
    let board = Pinboard(name: trimmed, color: color)
    boards.append(board)
    persist()
    return board
  }

  func renameBoard(id: String, to name: String) {
    let trimmed = Self.normalizedName(name)
    guard !trimmed.isEmpty,
          !nameExists(trimmed, excluding: id),
          let index = boards.firstIndex(where: { $0.id == id }) else { return }
    boards[index].name = trimmed
    persist()
  }

  /// Edits name and color together (ISS-453 / T-1162: existing tags are fully
  /// editable, keeping their original color unless it is changed on purpose).
  func updateBoard(id: String, name: String, color: PinboardColor) {
    let trimmed = Self.normalizedName(name)
    guard !trimmed.isEmpty,
          !nameExists(trimmed, excluding: id),
          let index = boards.firstIndex(where: { $0.id == id }) else { return }
    boards[index].name = trimmed
    boards[index].color = color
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
    Set(board(withID: id)?.itemIDs ?? [])
  }

  /// fingerprint → anchor map persisted with a tag (may be partial for tags
  /// created before anchors existed).
  func anchorMap(forBoard id: String) -> [String: String] {
    board(withID: id)?.itemAnchors ?? [:]
  }

  func contains(fingerprint: String, inBoard id: String) -> Bool {
    board(withID: id)?.itemIDs.contains(fingerprint) ?? false
  }

  func isInAnyBoard(fingerprint: String) -> Bool {
    boards.contains { $0.itemIDs.contains(fingerprint) }
  }

  /// Cheap, restart-stable metadata anchor for a tagged card: microseconds since
  /// the reference date of `firstCopiedAt`. `firstCopiedAt` survives duplicate
  /// merges (maccy keeps the original value when the same content is copied
  /// again) and is present in `HistoryIndexEntry`, so it can match rows of the
  /// 50k full-history index without touching their contents.
  nonisolated static func anchor(for date: Date) -> String {
    String(Int64((date.timeIntervalSinceReferenceDate * 1_000_000).rounded()))
  }

  func assign(fingerprint: String, anchor: String? = nil, toBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    guard !boards[index].itemIDs.contains(fingerprint) else { return }
    boards[index].itemIDs.append(fingerprint)
    if let anchor {
      var anchors = boards[index].itemAnchors ?? [:]
      anchors[fingerprint] = anchor
      boards[index].itemAnchors = anchors
    }
    persist()
  }

  func toggle(fingerprint: String, anchor: String? = nil, inBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    if let existing = boards[index].itemIDs.firstIndex(of: fingerprint) {
      boards[index].itemIDs.remove(at: existing)
      var anchors = boards[index].itemAnchors ?? [:]
      anchors.removeValue(forKey: fingerprint)
      boards[index].itemAnchors = anchors.isEmpty ? nil : anchors
    } else {
      boards[index].itemIDs.append(fingerprint)
      if let anchor {
        var anchors = boards[index].itemAnchors ?? [:]
        anchors[fingerprint] = anchor
        boards[index].itemAnchors = anchors
      }
    }
    persist()
  }

  func remove(fingerprint: String, fromBoard id: String) {
    guard let index = boards.firstIndex(where: { $0.id == id }) else { return }
    guard boards[index].itemIDs.contains(fingerprint) else { return }
    boards[index].itemIDs.removeAll { $0 == fingerprint }
    var anchors = boards[index].itemAnchors ?? [:]
    anchors.removeValue(forKey: fingerprint)
    boards[index].itemAnchors = anchors.isEmpty ? nil : anchors
    persist()
  }

  func removeFromAllBoards(fingerprint: String) {
    var changed = false
    for index in boards.indices where boards[index].itemIDs.contains(fingerprint) {
      boards[index].itemIDs.removeAll { $0 == fingerprint }
      if var anchors = boards[index].itemAnchors {
        anchors.removeValue(forKey: fingerprint)
        boards[index].itemAnchors = anchors.isEmpty ? nil : anchors
      }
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
    Defaults[.pinboards] = PinboardData(boards: boards)
  }

  private static func normalizedName(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
