import Foundation
import Testing

/// Regression guard for the mottzz87 fork branding (T-1232 / ISS-473):
/// the update feed must never point back at upstream, or Sparkle would
/// overwrite this fork with the upstream build.
struct BrandingTests {
  private var info: [String: Any] {
    Bundle.main.infoDictionary ?? [:]
  }

  @Test
  func updateFeedPointsToOwnFork() {
    #expect(info["SUFeedURL"] as? String
      == "https://raw.githubusercontent.com/mottzz87/Maccy/master/appcast.xml")
  }

  @Test
  func versionAlignedWithV30() {
    #expect(info["CFBundleShortVersionString"] as? String == "3.0.0")
    #expect(info["CFBundleVersion"] as? String == "64")
  }

  @Test
  func copyrightCreditsUpstreamAndFork() {
    let copyright = info["NSHumanReadableCopyright"] as? String ?? ""
    #expect(copyright.contains("Alexey Rodionov"))
    #expect(copyright.contains("mottzz87"))
  }
}
