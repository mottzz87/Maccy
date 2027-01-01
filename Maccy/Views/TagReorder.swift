import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Which group of pills a tag drag belongs to (ISS-477 / T-1239).
enum TagReorderGroup: String {
  case category
  case pinboard

  /// One private pasteboard type per group: a default-category pill only
  /// accepts category drags, a custom tag pill only accepts tag drags, and
  /// neither ever mistakes a dragged history card (`HistoryCardDrag`) for a
  /// tag, so dragging a card onto a tag still tags it.
  var contentType: UTType {
    switch self {
    case .category: return TagReorderDrag.categoryType
    case .pinboard: return TagReorderDrag.pinboardType
    }
  }
}

/// Drag payload for reordering tags in the header bar and in Settings.
enum TagReorderDrag {
  static let categoryType = UTType(exportedAs: "org.p0deje.Maccy.tag-reorder.category")
  static let pinboardType = UTType(exportedAs: "org.p0deje.Maccy.tag-reorder.pinboard")

  static func provider(group: TagReorderGroup, id: String) -> NSItemProvider {
    let provider = NSItemProvider()
    let data = Data(id.utf8)
    provider.registerDataRepresentation(
      forTypeIdentifier: group.contentType.identifier,
      visibility: .ownProcess
    ) { completion in
      completion(data, nil)
      return nil
    }
    return provider
  }
}

enum TagReorderEdge: Equatable {
  case before
  case after
}

/// Horizontal pills (header bar) decide before/after from the left/right half
/// of the hovered target; vertical Settings rows use the top/bottom half.
enum TagReorderAxis {
  case horizontal
  case vertical
}

/// Single entry point the drop delegates call on the main actor. Keeping this
/// static avoids capturing non-Sendable closures in the item-provider
/// completion handler.
@MainActor
enum TagReorderCoordinator {
  static func move(group: TagReorderGroup, draggedID: String, targetID: String, after: Bool) {
    switch group {
    case .category:
      SmartCategoryStore.shared.moveCategory(id: draggedID, relativeTo: targetID, after: after)
    case .pinboard:
      PinboardStore.shared.moveBoard(id: draggedID, relativeTo: targetID, after: after)
    }
  }
}

/// Drop target shared by header pills and Settings rows.
///
/// A tag drag of `group` reorders the dragged tag relative to `targetID` and
/// drives the `insertionEdge` indicator. Custom tag pills also pass
/// `acceptsCards: true`: a dragged history card (`HistoryCardDrag`) then tags
/// the card instead of reordering (`isCardTargeted` highlights the pill).
struct TagReorderDropDelegate: DropDelegate {
  let group: TagReorderGroup
  let targetID: String
  let axis: TagReorderAxis
  let size: CGSize
  @Binding var insertionEdge: TagReorderEdge?
  var isCardTargeted: Binding<Bool>?
  var acceptsCards: Bool

  init(
    group: TagReorderGroup,
    targetID: String,
    axis: TagReorderAxis,
    size: CGSize,
    insertionEdge: Binding<TagReorderEdge?>,
    isCardTargeted: Binding<Bool>? = nil,
    acceptsCards: Bool = false
  ) {
    self.group = group
    self.targetID = targetID
    self.axis = axis
    self.size = size
    self._insertionEdge = insertionEdge
    self.isCardTargeted = isCardTargeted
    self.acceptsCards = acceptsCards
  }

  private var tagType: UTType { group.contentType }

  private func isCardDrag(_ info: DropInfo) -> Bool {
    acceptsCards && info.hasItemsConforming(to: [HistoryCardDrag.fingerprintType])
  }

  private func setCardTargeted(_ value: Bool) {
    guard let isCardTargeted else { return }
    if isCardTargeted.wrappedValue != value {
      isCardTargeted.wrappedValue = value
    }
  }

  func validateDrop(info: DropInfo) -> Bool {
    info.hasItemsConforming(to: [tagType]) || isCardDrag(info)
  }

  func dropEntered(info: DropInfo) {
    updateHover(info)
  }

  func dropUpdated(info: DropInfo) -> DropProposal? {
    updateHover(info)
    if isCardDrag(info) {
      return DropProposal(operation: .copy)
    }
    return DropProposal(operation: .move)
  }

  func dropExited(info: DropInfo) {
    insertionEdge = nil
    setCardTargeted(false)
  }

  func performDrop(info: DropInfo) -> Bool {
    let after = insertionEdge == .after
    insertionEdge = nil
    setCardTargeted(false)

    if isCardDrag(info) {
      guard let provider = info.itemProviders(for: [HistoryCardDrag.fingerprintType]).first else {
        return false
      }
      let boardID = targetID
      provider.loadDataRepresentation(
        forTypeIdentifier: HistoryCardDrag.fingerprintType.identifier
      ) { data, _ in
        guard let data,
              let raw = String(data: data, encoding: .utf8),
              let payload = HistoryCardDrag.parsePayload(raw) else { return }
        let fingerprint = payload.fingerprint
        let anchor = payload.anchor
        Task { @MainActor in
          PinboardStore.shared.assign(fingerprint: fingerprint, anchor: anchor, toBoard: boardID)
        }
      }
      return true
    }

    guard info.hasItemsConforming(to: [tagType]),
          let provider = info.itemProviders(for: [tagType]).first else {
      return false
    }
    let groupRaw = group.rawValue
    let target = targetID
    let typeIdentifier = tagType.identifier
    provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
      guard let data,
            let draggedID = String(data: data, encoding: .utf8),
            !draggedID.isEmpty else { return }
      Task { @MainActor in
        guard let draggedGroup = TagReorderGroup(rawValue: groupRaw) else { return }
        TagReorderCoordinator.move(
          group: draggedGroup, draggedID: draggedID, targetID: target, after: after
        )
      }
    }
    return true
  }

  private func updateHover(_ info: DropInfo) {
    if isCardDrag(info) {
      insertionEdge = nil
      setCardTargeted(true)
      return
    }
    setCardTargeted(false)
    guard info.hasItemsConforming(to: [tagType]) else {
      insertionEdge = nil
      return
    }
    let isAfter: Bool
    switch axis {
    case .horizontal:
      isAfter = size.width > 0 ? info.location.x > size.width / 2 : false
    case .vertical:
      isAfter = size.height > 0 ? info.location.y > size.height / 2 : true
    }
    let edge: TagReorderEdge = isAfter ? .after : .before
    if insertionEdge != edge {
      insertionEdge = edge
    }
  }
}
