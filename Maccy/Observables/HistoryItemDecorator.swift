import AppKit.NSWorkspace
import Defaults
import Foundation
import Observation
import Sauce

@Observable
class HistoryItemDecorator: Identifiable, Hashable, HasVisibility {
  private static let previewMaxParagraphSize = 10_000

  static func == (lhs: HistoryItemDecorator, rhs: HistoryItemDecorator) -> Bool {
    return lhs.id == rhs.id
  }

  static var previewImageSize: NSSize { NSScreen.forPopup?.visibleFrame.size ?? NSSize(width: 2048, height: 1536) }
  static var thumbnailImageSize: NSSize { NSSize(width: 340, height: Defaults[.imageMaxHeight]) }

  let id = UUID()

  var title: String = ""
  var attributedTitle: AttributedString?

  var isVisible: Bool = true
  var selectionIndex: Int = -1
  var isSelected: Bool {
    return selectionIndex != -1
  }
  var shortcuts: [KeyShortcut] = []

  /// Resolved once and cached (ISS-471 / T-1228): the card body reads this
  /// several times per render and `urlForApplication` is a LaunchServices
  /// lookup — 24 cards × every search keystroke added up.
  @ObservationIgnored
  private var cachedApplication: String??
  var application: String? {
    if let cachedApplication {
      return cachedApplication
    }
    let resolved: String?
    if item.universalClipboard {
      resolved = "iCloud"
    } else if let bundle = item.application,
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
      resolved = url.deletingPathExtension().lastPathComponent
    } else {
      resolved = nil
    }
    cachedApplication = resolved
    return resolved
  }

  /// Card classification cached per decorator (ISS-471 / T-1228): classify
  /// runs secret/entropy and smart-rule checks, and the card body asked for
  /// it on every render. Recomputed once after the preview text loads,
  /// since classification prefers the preview over the title.
  @ObservationIgnored
  private var cachedKind: CardKind?
  @ObservationIgnored
  private var cachedKindPreviewLoaded = false
  var cardKind: CardKind {
    if let cachedKind, cachedKindPreviewLoaded == previewTextLoaded {
      return cachedKind
    }
    let kind = CardClassifier.classify(self)
    cachedKind = kind
    cachedKindPreviewLoaded = previewTextLoaded
    return kind
  }

  var hasImage: Bool { item.image != nil }
  var hasFileURLs: Bool { !item.fileURLs.isEmpty }
  var hasPlainText: Bool { item.text != nil }
  var hasRichText: Bool { item.rtf != nil || item.html != nil }

  var previewImageGenerationTask: Task<(), Error>?
  var thumbnailImageGenerationTask: Task<(), Error>?
  var previewImage: NSImage?
  private(set) var previewText = SizedString("")
  var thumbnailImage: NSImage?
  var applicationImage: ApplicationImage

  @ObservationIgnored
  private(set) lazy var imageSize: String? = item.imageData.map {
    ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file)
  }

  // 10k characters seems to be more than enough on large displays
  var text: String { previewText.string.shortened(to: 10_000) }

  var isPinned: Bool { item.pin != nil }
  var isUnpinned: Bool { item.pin == nil }

  func hash(into hasher: inout Hasher) {
    // We need to hash title and attributedTitle, so SwiftUI knows it needs to update the view if they chage
    hasher.combine(id)
    hasher.combine(title)
    hasher.combine(attributedTitle)
  }

  private(set) var item: HistoryItem

  var multiSelectionIndex: Int? {
    guard selectionIndex >= 0, AppState.shared.navigator.isMultiSelectInProgress else {
      return nil
    }
    return selectionIndex
  }

  // Describe the complete item independently of its potentially truncated visual content.
  var accessibilityLabel: String {
    var parts: [String] = []
    if hasImage, let image = item.image {
      let size = image.pixelSize
      parts.append(
        String(
          format: NSLocalizedString("history_item_image_accessibility_label_no_app", comment: ""),
          Int(size.width),
          Int(size.height)
        )
      )
    } else {
      parts.append(title)
    }
    if let application = application {
      parts.append(application)
    }
    if isPinned {
      parts.append(NSLocalizedString("history_item_pinned_accessibility_value", comment: ""))
    }
    if let index = multiSelectionIndex {
      parts.append(
        String(
          format: NSLocalizedString("history_item_selected_accessibility_value", comment: ""),
          index + 1,
          AppState.shared.navigator.selection.count
        )
      )
    }
    return parts.joined(separator: ", ")
  }

  /// Creates a decorator for one stored item.
  ///
  /// With `light: true` the item's `contents` relationship is not faulted.
  /// Used for the bounded startup window and for search matches coming from
  /// the full-history index (ISS-451 / T-1157): `load()` used to fault the
  /// contents of every stored item (50,730 imported rows) on the main thread
  /// at launch. `HistoryCardView` calls `ensurePreviewTextLoaded()` from
  /// `onAppear`, so only cards that are actually rendered read their text.
  init(_ item: HistoryItem, light: Bool = false, shortcuts: [KeyShortcut] = []) {
    self.item = item
    self.shortcuts = shortcuts
    self.title = item.title
    previewTextLoaded = !light
    if light {
      self.applicationImage = ApplicationImageCache.shared.getImage(application: item.application)
    } else {
      self.applicationImage = ApplicationImageCache.shared.getImage(item: item)
    }

    synchronizeItemPin()
    synchronizeItemTitle()
    if !light {
      synchronizeItemText()
    }
  }

  @ObservationIgnored
  private var previewTextLoaded = false

  /// Loads the item's text (and universal-clipboard application icon) the
  /// first time its card is about to be shown. Idempotent.
  func ensurePreviewTextLoaded() {
    guard !previewTextLoaded else { return }
    previewTextLoaded = true
    synchronizeItemText()
    applicationImage = ApplicationImageCache.shared.getImage(item: item)
  }

  @MainActor
  func ensureThumbnailImage() {
    guard item.image != nil else {
      return
    }
    guard thumbnailImage == nil else {
      return
    }
    guard thumbnailImageGenerationTask == nil else {
      return
    }
    thumbnailImageGenerationTask = Task { [weak self] in
      self?.generateThumbnailImage()
    }
  }

  @MainActor
  func ensurePreviewImage() {
    guard item.image != nil else {
      return
    }
    guard previewImage == nil else {
      return
    }
    guard previewImageGenerationTask == nil else {
      return
    }
    previewImageGenerationTask = Task { [weak self] in
      self?.generatePreviewImage()
    }
  }

  @MainActor
  func asyncGetPreviewImage() async -> NSImage? {
    if let image = previewImage {
      return image
    }
    ensurePreviewImage()
    _ = await previewImageGenerationTask?.result
    return previewImage
  }

  @MainActor
  func cleanupImages() {
    thumbnailImageGenerationTask?.cancel()
    previewImageGenerationTask?.cancel()
    thumbnailImage?.recache()
    previewImage?.recache()
    thumbnailImage = nil
    previewImage = nil
    item.clearDecodedImageCache()
  }

  @MainActor
  private func generateThumbnailImage() {
    guard let image = item.image else {
      return
    }
    thumbnailImage = image.resized(to: HistoryItemDecorator.thumbnailImageSize)
  }

  @MainActor
  private func generatePreviewImage() {
    guard let image = item.image else {
      return
    }
    previewImage = image.resized(to: HistoryItemDecorator.previewImageSize)
  }

  @MainActor
  func sizeImages() {
    generatePreviewImage()
    generateThumbnailImage()
  }

  @ObservationIgnored
  private var deferredHighlight: (query: String, ranges: [Range<String.Index>])?

  /// Stores highlight ranges to be applied when the card is actually rendered
  /// (used for search results past the first screenful, ISS-438 / T-1141).
  func deferHighlight(_ query: String, ranges: [Range<String.Index>]) {
    deferredHighlight = (query: query, ranges: ranges)
    if attributedTitle != nil {
      attributedTitle = nil
    }
  }

  /// Called when the card view appears: applies a deferred highlight if any.
  func applyDeferredHighlightIfNeeded() {
    guard let pending = deferredHighlight else { return }
    deferredHighlight = nil
    highlight(pending.query, pending.ranges)
  }

  /// Drops any deferred highlight and returns the title to plain text.
  func clearDeferredHighlight() {
    guard deferredHighlight != nil else { return }
    deferredHighlight = nil
    if attributedTitle != nil {
      attributedTitle = nil
    }
  }

  func highlight(_ query: String, _ ranges: [Range<String.Index>]) {
    guard !query.isEmpty, !title.isEmpty else {
      attributedTitle = nil
      return
    }

    var attributedString = AttributedString(title.shortened(to: 500))
    for range in ranges {
      if let lowerBound = AttributedString.Index(range.lowerBound, within: attributedString),
         let upperBound = AttributedString.Index(range.upperBound, within: attributedString) {
        switch Defaults[.highlightMatch] {
        case .bold:
          attributedString[lowerBound..<upperBound].font = .bold(.body)()
        case .italic:
          attributedString[lowerBound..<upperBound].font = .italic(.body)()
        case .underline:
          attributedString[lowerBound..<upperBound].underlineStyle = .single
        default:
          attributedString[lowerBound..<upperBound].backgroundColor = .findHighlightColor
          attributedString[lowerBound..<upperBound].foregroundColor = .black
        }
      }
    }

    attributedTitle = attributedString
  }

  private func synchronizeItemPin() {
    _ = withObservationTracking {
      item.pin
    } onChange: { [weak self] in
      DispatchQueue.main.async {
        guard let self else { return }
        if let pin = self.item.pin {
          self.shortcuts = KeyShortcut.create(character: pin)
        }
        // History assigns numeric shortcuts when unpinning. Preserve them when
        // this observation callback runs after the history has been updated.
        self.synchronizeItemPin()
      }
    }
  }

  private func synchronizeItemTitle() {
    _ = withObservationTracking {
      item.title
    } onChange: { [weak self] in
      DispatchQueue.main.async {
        guard let self else { return }
        self.title = self.item.title
        self.synchronizeItemTitle()
      }
    }
  }

  private func synchronizeItemText() {
    previewText = withObservationTracking {
      SizedString(item.previewableText, maxParagraphBytes: Self.previewMaxParagraphSize)
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        self?.synchronizeItemText()
      }
    }
  }
}
