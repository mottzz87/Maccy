import AppKit
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Lightweight in-memory cache of video poster frames shown on video cards.
///
/// - Only visible video cards request a frame (`.task(id: url)`).
/// - Frames are extracted off the main actor with `AVAssetImageGenerator`
///   (480×320 cap, preferred track transform, infinite keyframe tolerance so it
///   returns fast), encoded as PNG (`Data` is `Sendable`) and turned into an
///   `NSImage` back on the main actor — keeping Swift 6 strict concurrency
///   happy without sending non-Sendable types across actors.
/// - Successful results are kept in an `NSCache` (`countLimit = 120`) so
///   scrolling back to a card never re-extracts its frame.
/// - Missing / moved files and decode failures return `nil` silently; the card
///   keeps showing its static placeholder icon.
@MainActor
final class VideoThumbnailCache {
  static let shared = VideoThumbnailCache()

  private let cache = NSCache<NSURL, NSImage>()
  private var inFlight: [URL: Task<Data?, Never>] = [:]

  private init() {
    cache.countLimit = 120
  }

  /// Returns the cached thumbnail for `url`, extracting it on demand. Returns
  /// `nil` when the file is missing or cannot be decoded.
  func thumbnail(for url: URL) async -> NSImage? {
    let key = url as NSURL
    if let cached = cache.object(forKey: key) {
      return cached
    }

    let task: Task<Data?, Never>
    let isCreator: Bool
    if let existing = inFlight[url] {
      task = existing
      isCreator = false
    } else {
      task = Task<Data?, Never> {
        await Self.generateThumbnailData(for: url)
      }
      inFlight[url] = task
      isCreator = true
    }

    let data = await task.value
    if isCreator {
      inFlight[url] = nil
    }
    guard let data, let image = NSImage(data: data) else {
      return nil
    }
    cache.setObject(image, forKey: key, cost: 1)
    return image
  }

  /// Extracts a poster frame at 0.1s–0.5s (avoiding an all-black first frame)
  /// and downsizes it to at most 480×320. Runs off the main actor; only
  /// Sendable values (`URL`, `Data`) cross the actor boundary.
  nonisolated static func generateThumbnailData(for url: URL) async -> Data? {
    guard FileManager.default.fileExists(atPath: url.path) else {
      return nil
    }

    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 480, height: 320)
    generator.requestedTimeToleranceBefore = .positiveInfinity
    generator.requestedTimeToleranceAfter = .positiveInfinity

    let duration = try? await asset.load(.duration)
    let seconds = duration?.seconds ?? 0
    let targetSeconds: Double
    if seconds.isFinite, seconds > 0.5 {
      targetSeconds = 0.3
    } else if seconds.isFinite, seconds > 0.1 {
      targetSeconds = seconds / 2
    } else {
      targetSeconds = 0.1
    }
    let time = CMTime(seconds: targetSeconds, preferredTimescale: 600)

    do {
      let (cgImage, _) = try await generator.image(at: time)
      return pngData(from: cgImage)
    } catch {
      return nil
    }
  }

  nonisolated private static func pngData(from image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      data as CFMutableData,
      UTType.png.identifier as CFString,
      1,
      nil
    ) else {
      return nil
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
      return nil
    }
    return data as Data
  }
}
