import Cocoa

class About {
  // This build is the mottzz87 fork of Maccy. Links point to the fork's own
  // repository/releases; upstream is credited below (T-1232 / ISS-473).
  private let forkCredits = NSAttributedString(
    string: "Fork by mottzz87 · based on Maccy by Alexey Rodionov (p0deje), MIT License",
    attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor]
  )

  private let familyCredits = NSAttributedString(
    string: "Special thank you to Tonia, Anna & Guy! ❤️",
    attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor]
  )

  private var kossCredits: NSMutableAttributedString {
    let string = NSMutableAttributedString(string: "Kudos to Sasha Koss for help! 🏂",
                                           attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    string.addAttribute(.link, value: "https://koss.nocorp.me", range: NSRange(location: 9, length: 10))
    return string
  }

  private var links: NSMutableAttributedString {
    let string = NSMutableAttributedString(string: "GitHub│Releases│Upstream",
                                           attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    string.addAttribute(.link, value: "https://github.com/mottzz87/Maccy", range: NSRange(location: 0, length: 6))
    string.addAttribute(.link, value: "https://github.com/mottzz87/Maccy/releases/latest",
                        range: NSRange(location: 7, length: 8))
    string.addAttribute(.link, value: "https://github.com/p0deje/Maccy", range: NSRange(location: 16, length: 8))
    return string
  }

  private var credits: NSMutableAttributedString {
    let credits = NSMutableAttributedString(string: "",
                                            attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    credits.append(links)
    credits.append(NSAttributedString(string: "\n\n"))
    credits.append(forkCredits)
    credits.append(NSAttributedString(string: "\n"))
    credits.append(kossCredits)
    credits.append(NSAttributedString(string: "\n"))
    credits.append(familyCredits)
    credits.setAlignment(.center, range: NSRange(location: 0, length: credits.length))
    return credits
  }

  @objc
  func openAbout(_ sender: NSMenuItem?) {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.orderFrontStandardAboutPanel(options: [NSApplication.AboutPanelOptionKey.credits: credits])
  }
}
