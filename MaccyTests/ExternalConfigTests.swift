import XCTest
@testable import Maccy

final class ExternalConfigTests: XCTestCase {
  func testParseJSONCWithCommentsAndTrailingCommas() {
    let text = """
    {
      // 历史容量
      "historySize": 500,
      /* 块注释 */
      "pasteByDefault": false,
      "ignoredApps": ["com.example.app",],
      "note": "http://not-a-comment",
    }
    """
    let values = ExternalConfig.parse(text)
    XCTAssertEqual((values?["historySize"] as? NSNumber)?.intValue, 500)
    XCTAssertEqual(values?["pasteByDefault"] as? Bool, false)
    XCTAssertEqual(values?["ignoredApps"] as? [String], ["com.example.app"])
    XCTAssertEqual(values?["note"] as? String, "http://not-a-comment")
  }

  func testParseInvalidReturnsNil() {
    XCTAssertNil(ExternalConfig.parse("{ not json"))
    XCTAssertNil(ExternalConfig.parse("[1,2]"))
  }

  func testShortcutParsingAndDescription() {
    let shortcut = ExternalConfig.parseShortcut("cmd+shift+c")
    XCTAssertNotNil(shortcut)
    XCTAssertEqual(ExternalConfig.describeShortcut(shortcut), "shift+cmd+c")
    XCTAssertNotNil(ExternalConfig.parseShortcut("⌥⌫".replacingOccurrences(of: "⌫", with: "delete")))
    XCTAssertNotNil(ExternalConfig.parseShortcut("control+space"))
    XCTAssertNil(ExternalConfig.parseShortcut("cmd+shift"))
    XCTAssertNil(ExternalConfig.parseShortcut(""))
    XCTAssertEqual(ExternalConfig.describeShortcut(nil), "")
  }

  @MainActor
  func testTemplateCoversAllFieldsWithComments() {
    let template = ExternalConfig.renderTemplate()
    for field in ExternalConfig.fieldNames {
      XCTAssertTrue(template.contains("\"\(field)\""), "template missing \(field)")
    }
    XCTAssertTrue(template.contains("//"))
    // The rendered template must itself parse as JSONC.
    let values = ExternalConfig.parse(template)
    XCTAssertNotNil(values)
    XCTAssertNotNil(values?["shortcuts"] as? [String: String])
    XCTAssertNotNil(values?["smartCategories"])
    XCTAssertNotNil(values?["pinboards"])
  }
}
