class ApplicationImageCache {
  static let shared = ApplicationImageCache()

  private let universalClipboardIdentifier: String =
  "com.apple.finder.Open-iCloudDrive"
  private let fallback = ApplicationImage(bundleIdentifier: nil)
  private var cache: [String: ApplicationImage] = [:]

  func getImage(item: HistoryItem) -> ApplicationImage {
    if item.universalClipboard {
      return image(for: universalClipboardIdentifier)
    }

    if let bundleIdentifier = item.application {
      return image(for: bundleIdentifier)
    }

    return fallback
  }

  /// Icon for an application bundle identifier without reading the item's
  /// clipboard contents (ISS-451 / T-1157). Used by `HistoryItemDecorator`'s
  /// light init; the universal-clipboard check happens once contents are
  /// loaded (`ensurePreviewTextLoaded()`).
  func getImage(application bundleIdentifier: String?) -> ApplicationImage {
    guard let bundleIdentifier else {
      return fallback
    }

    return image(for: bundleIdentifier)
  }

  private func image(for bundleIdentifier: String) -> ApplicationImage {
    if let image = cache[bundleIdentifier] {
      return image
    }

    let image = ApplicationImage(bundleIdentifier: bundleIdentifier)
    cache[bundleIdentifier] = image

    return image
  }
}
