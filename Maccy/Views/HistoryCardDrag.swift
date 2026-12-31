import AppKit
import UniformTypeIdentifiers

/// Drag payload for a history card (Paste-style drag-to-paste).
///
/// The `NSItemProvider` offers the card's real data in the same priority Maccy
/// copies to the pasteboard: file URLs first, then image (TIFF + PNG), rich
/// text (RTF / HTML) and plain text. A private representation carries the
/// card's pinboard fingerprint so pinboard pills can accept the card without
/// affecting what other apps receive.
enum HistoryCardDrag {
  static let fingerprintType = UTType(exportedAs: "org.p0deje.Maccy.history-card")

  static func makeProvider(for decorator: HistoryItemDecorator) -> NSItemProvider {
    let item = decorator.item
    let provider = NSItemProvider()

    // 1. File URLs (Finder, Mail, editors, …).
    if let firstURL = item.fileURLs.first {
      provider.suggestedName = firstURL.lastPathComponent
      provider.registerFileRepresentation(
        forTypeIdentifier: UTType.fileURL.identifier,
        fileOptions: [],
        visibility: .all
      ) { completion in
        completion(firstURL, false, nil)
        return nil
      }
    }

    // 2. Images as TIFF + PNG so any image drop target can decode them.
    if let image = item.image, let tiff = image.tiffRepresentation {
      provider.registerDataRepresentation(
        forTypeIdentifier: UTType.tiff.identifier,
        visibility: .all
      ) { completion in
        completion(tiff, nil)
        return nil
      }
      if let bitmap = NSBitmapImageRep(data: tiff),
         let png = bitmap.representation(using: .png, properties: [:]) {
        provider.registerDataRepresentation(
          forTypeIdentifier: UTType.png.identifier,
          visibility: .all
        ) { completion in
          completion(png, nil)
          return nil
        }
      }
    }

    // 3. Rich text.
    if let rtf = item.rtfData {
      provider.registerDataRepresentation(
        forTypeIdentifier: UTType.rtf.identifier,
        visibility: .all
      ) { completion in
        completion(rtf, nil)
        return nil
      }
    }
    if let html = item.htmlData {
      provider.registerDataRepresentation(
        forTypeIdentifier: UTType.html.identifier,
        visibility: .all
      ) { completion in
        completion(html, nil)
        return nil
      }
    }

    // 4. Plain text (also the fallback for file lists).
    if let text = plainText(for: item) {
      let data = Data(text.utf8)
      provider.registerDataRepresentation(
        forTypeIdentifier: UTType.utf8PlainText.identifier,
        visibility: .all
      ) { completion in
        completion(data, nil)
        return nil
      }
    }

    // Internal: pinboard fingerprint + metadata anchor (ignored by external
    // apps). The anchor lets a tag filter find the card in the 50k-row
    // full-history index (ISS-453 / T-1162).
    let fingerprint = PinboardStore.shared.fingerprint(for: decorator)
    let anchor = PinboardStore.anchor(for: item.firstCopiedAt)
    let payload = Self.payload(fingerprint: fingerprint, anchor: anchor)
    let payloadData = Data(payload.utf8)
    provider.registerDataRepresentation(
      forTypeIdentifier: fingerprintType.identifier,
      visibility: .all
    ) { completion in
      completion(payloadData, nil)
      return nil
    }

    return provider
  }

  /// Encodes the private drag payload: first line = content fingerprint,
  /// second line = anchor (may be missing for older payloads).
  static func payload(fingerprint: String, anchor: String?) -> String {
    if let anchor {
      return "\(fingerprint)\n\(anchor)"
    }
    return fingerprint
  }

  /// Parses `payload(fingerprint:anchor:)`. Pure so it can be unit-tested.
  static func parsePayload(_ raw: String) -> (fingerprint: String, anchor: String?)? {
    let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
    guard let first = parts.first, !first.isEmpty else { return nil }
    let anchor = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    return (first, anchor)
  }

  private static func plainText(for item: HistoryItem) -> String? {
    if let text = item.text, !text.isEmpty {
      return text
    }
    let urls = item.fileURLs
    if !urls.isEmpty {
      return urls.map(\.path).joined(separator: "\n")
    }
    if let html = item.html, !html.string.isEmpty {
      return html.string
    }
    if let rtf = item.rtf, !rtf.string.isEmpty {
      return rtf.string
    }
    return nil
  }
}
