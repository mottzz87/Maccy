import Cocoa

class About {
  private var forkCredits: NSMutableAttributedString {
    let string = NSMutableAttributedString(
      string: "Forked from p0deje/Maccy, MIT licensed. Thank you!",
      attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor]
    )
    string.addAttribute(.link, value: "https://github.com/p0deje/Maccy", range: NSRange(location: 12, length: 12))
    return string
  }

  private var links: NSMutableAttributedString {
    let string = NSMutableAttributedString(string: "GitHub│Releases│Issues",
                                           attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    string.addAttribute(.link, value: "https://github.com/mottzz87/Maccy", range: NSRange(location: 0, length: 6))
    string.addAttribute(.link, value: "https://github.com/mottzz87/Maccy/releases", range: NSRange(location: 7, length: 8))
    string.addAttribute(.link, value: "https://github.com/mottzz87/Maccy/issues", range: NSRange(location: 16, length: 6))
    return string
  }

  private var credits: NSMutableAttributedString {
    let credits = NSMutableAttributedString(string: "",
                                            attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    credits.append(links)
    credits.append(NSAttributedString(string: "\n\n"))
    credits.append(forkCredits)
    credits.setAlignment(.center, range: NSRange(location: 0, length: credits.length))
    return credits
  }

  @objc
  func openAbout(_ sender: NSMenuItem?) {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.orderFrontStandardAboutPanel(options: [NSApplication.AboutPanelOptionKey.credits: credits])
  }
}
