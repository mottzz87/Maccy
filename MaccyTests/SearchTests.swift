import AppKit
import Testing
import Defaults
@testable import Maccy

extension SharedStateTests {
  @MainActor
  final class SearchTests {
    let savedSearchMode = Defaults[.searchMode]
    let items: [Search.Searchable]

    init() {
      items = [
        HistoryItemDecorator(Self.historyItemWithTitle("foo bar baz")),
        HistoryItemDecorator(Self.historyItemWithTitle("foo bar zaz")),
        HistoryItemDecorator(Self.historyItemWithTitle("xxx yyy zzz"))
      ]
    }

    deinit {
      Defaults[.searchMode] = savedSearchMode
    }

    @Test("Simple search")
    func simpleSearch() { // swiftlint:disable:this function_body_length
      Defaults[.searchMode] = Search.Mode.exact
      #expect(search("") == [
        Search.SearchResult(score: nil, object: items[0], ranges: []),
        Search.SearchResult(score: nil, object: items[1], ranges: []),
        Search.SearchResult(score: nil, object: items[2], ranges: [])
      ])
      #expect(search("z") == [
        Search.SearchResult(
          score: nil,
          object: items[0],
          ranges: [range(from: 10, to: 10, in: items[0])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[1],
          ranges: [range(from: 8, to: 8, in: items[1])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[2],
          ranges: [range(from: 8, to: 8, in: items[2])]
        )
      ])
      #expect(search("foo") == [
        Search.SearchResult(
          score: nil,
          object: items[0],
          ranges: [range(from: 0, to: 2, in: items[0])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[1],
          ranges: [range(from: 0, to: 2, in: items[1])]
        )
      ])
      #expect(search("za") == [
        Search.SearchResult(
          score: nil,
          object: items[1],
          ranges: [range(from: 8, to: 9, in: items[1])]
        )
      ])
      #expect(search("yyy") == [
        Search.SearchResult(
          score: nil,
          object: items[2],
          ranges: [range(from: 4, to: 6, in: items[2])]
        )
      ])
      #expect(search("fbb") == [])
      #expect(search("m") == [])
    }

    @Test("Fuzzy search")
    func fuzzySearch() { // swiftlint:disable:this function_body_length
      Defaults[.searchMode] = Search.Mode.fuzzy
      #expect(search("") == [
        Search.SearchResult(score: nil, object: items[0], ranges: []),
        Search.SearchResult(score: nil, object: items[1], ranges: []),
        Search.SearchResult(score: nil, object: items[2], ranges: [])
      ])
      #expect(search("z") == [
        Search.SearchResult(
          score: 0.08,
          object: items[1],
          ranges: [range(from: 8, to: 8, in: items[1]), range(from: 10, to: 10, in: items[1])]
        ),
        Search.SearchResult(
          score: 0.08,
          object: items[2],
          ranges: [range(from: 8, to: 10, in: items[2])]
        ),
        Search.SearchResult(
          score: 0.1,
          object: items[0],
          ranges: [range(from: 10, to: 10, in: items[0])]
        )
      ])
      #expect(search("foo") == [
        Search.SearchResult(
          score: 0.0,
          object: items[0],
          ranges: [range(from: 0, to: 2, in: items[0])]
        ),
        Search.SearchResult(
          score: 0.0,
          object: items[1],
          ranges: [range(from: 0, to: 2, in: items[1])]
        )
      ])
      #expect(search("za") == [
        Search.SearchResult(
          score: 0.08,
          object: items[1],
          ranges: [range(from: 5, to: 5, in: items[1]), range(from: 8, to: 9, in: items[1])]
        ),
        Search.SearchResult(
          score: 0.54,
          object: items[0],
          ranges: [range(from: 5, to: 5, in: items[0]), range(from: 9, to: 10, in: items[0])]
        ),
        Search.SearchResult(
          score: 0.58,
          object: items[2],
          ranges: [range(from: 8, to: 10, in: items[2])]
        )
      ])
      #expect(search("yyy") == [
        Search.SearchResult(
          score: 0.04,
          object: items[2],
          ranges: [range(from: 4, to: 6, in: items[2])]
        )
      ])
      #expect(search("fbb") == [
        Search.SearchResult(
          score: 0.6666666666666666,
          object: items[0],
          ranges: [
            range(from: 0, to: 0, in: items[0]),
            range(from: 4, to: 4, in: items[0]),
            range(from: 8, to: 8, in: items[0])
          ]
        ),
        Search.SearchResult(
          score: 0.6666666666666666,
          object: items[1],
          ranges: [range(from: 0, to: 0, in: items[1]), range(from: 4, to: 4, in: items[1])])
      ])
      #expect(search("m") == [])
    }

    @Test("Regexp search")
    func regexpSearch() { // swiftlint:disable:this function_body_length
      Defaults[.searchMode] = Search.Mode.regexp
      #expect(search("") == [
        Search.SearchResult(score: nil, object: items[0], ranges: []),
        Search.SearchResult(score: nil, object: items[1], ranges: []),
        Search.SearchResult(score: nil, object: items[2], ranges: [])
      ])
      #expect(search("z+") == [
        Search.SearchResult(
          score: nil,
          object: items[0],
          ranges: [range(from: 10, to: 10, in: items[0])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[1],
          ranges: [range(from: 8, to: 8, in: items[1])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[2],
          ranges: [range(from: 8, to: 10, in: items[2])]
        )
      ])
      #expect(search("z*") == [
        Search.SearchResult(
          score: nil,
          object: items[0],
          ranges: [range(from: 0, to: -1, in: items[0])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[1],
          ranges: [range(from: 0, to: -1, in: items[1])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[2],
          ranges: [range(from: 0, to: -1, in: items[2])]
        )
      ])
      #expect(search("^foo") == [
        Search.SearchResult(
          score: nil,
          object: items[0], ranges: [range(from: 0, to: 2, in: items[0])]
        ),
        Search.SearchResult(
          score: nil,
          object: items[1], ranges: [range(from: 0, to: 2, in: items[1])]
        )
      ])
      #expect(search(" za") == [
        Search.SearchResult(
          score: nil,
          object: items[1],
          ranges: [range(from: 7, to: 9, in: items[1])]
        )
      ])
      #expect(search("[y]+") == [
        Search.SearchResult(
          score: nil,
          object: items[2],
          ranges: [range(from: 4, to: 6, in: items[2])]
        )
      ])
      #expect(search("fbb") == [])
      #expect(search("m") == [])
    }

    // ISS-451 / T-1157: the full-history index searches plain titles; the
    // title path must return the same matches and ranges as the decorator path.
    @Test("Title matching agrees with decorator search")
    func titleMatchAgreesWithSearch() {
      let titles = items.map(\.title)
      for mode in Search.Mode.allCases {
        Defaults[.searchMode] = mode
        for query in ["", "z", "foo", "za", "zzz"] {
          let byDecorator = search(query).map { result in
            Search.TitleMatch(
              index: items.firstIndex(where: { $0.id == result.object.id }) ?? -1,
              score: result.score,
              ranges: result.ranges
            )
          }
          #expect(Search().match(string: query, titles: titles) == byDecorator)
        }
      }
    }

    // ISS-471 / T-1228: match collection is capped at the materialization
    // limit; the capped result must be the prefix (exact/regexp/mixed) or
    // the best-scored prefix (fuzzy) of the uncapped result.
    @Test("Match limit caps collection")
    func matchLimit() {
      let titles = (0..<1_000).map { "common title \($0)" }
      for mode in Search.Mode.allCases {
        Defaults[.searchMode] = mode
        let uncapped = Search().match(string: "common", titles: titles)
        let capped = Search().match(string: "common", titles: titles, limit: 10)
        #expect(capped.count == 10)
        #expect(capped == Array(uncapped.prefix(10)))
      }
      Defaults[.searchMode] = .exact
      #expect(Search().match(string: "", titles: titles, limit: 5).count == 5)
    }

    // ISS-474 / T-1234: exact search can collect the complete hit-index list
    // and narrow it incrementally; the narrowed result must equal a full scan.
    @Test("Exact search collects full hit list and narrows incrementally")
    func incrementalExactMatchesFullScan() {
      let titles = [
        "alpha beta", "alphabet", "alp", "beta alpha", "gamma",
        "xalpha", "alpha", "alpaca"
      ]
      let full = SearchEngine.run(
        string: "alpha", titles: titles, mode: .exact, limit: 2, collectAllHits: true
      )
      #expect(full.matches.count == 2)
      #expect(full.fullHits == [0, 1, 3, 5, 6])
      #expect(full.hitCount == 5)
      #expect(full.incremental == false)

      guard let hits = full.fullHits else {
        Issue.record("exact search did not collect full hits")
        return
      }
      let narrowed = SearchEngine.run(
        string: "alphab", titles: titles, mode: .exact,
        candidates: hits, limit: 2, collectAllHits: true
      )
      let direct = SearchEngine.run(
        string: "alphab", titles: titles, mode: .exact, limit: 2, collectAllHits: true
      )
      #expect(narrowed.incremental == true)
      #expect(narrowed.matches == direct.matches)
      #expect(narrowed.fullHits == direct.fullHits)
      #expect(narrowed.hitCount == direct.hitCount)
    }

    // ISS-474 / T-1234: mixed mode must still fall back to regex / fuzzy over
    // the whole history when the narrowed candidate set has no substring hit.
    @Test("Mixed search falls back when narrowed set is empty")
    func mixedIncrementalFallback() {
      let titles = ["alpha", "beta", "a-b", "zzz"]
      let first = SearchEngine.run(
        string: "a", titles: titles, mode: .mixed, limit: 10, collectAllHits: true
      )
      #expect(first.fullHits == [0, 1, 2])
      let widened = SearchEngine.run(
        string: "^a.*", titles: titles, mode: .mixed,
        candidates: first.fullHits, limit: 10, collectAllHits: true
      )
      let direct = SearchEngine.run(
        string: "^a.*", titles: titles, mode: .mixed, limit: 10, collectAllHits: true
      )
      #expect(widened.incremental == false)
      #expect(widened.matches == direct.matches)
      #expect(widened.matches.count == 2)
    }

    // ISS-474 / T-1234: fuzzy scan keeps only the best `limit` matches.
    @Test("Fuzzy search keeps top limit matches and counts all hits")
    func fuzzyLimitTopMatches() {
      let titles = (0..<200).map { "item \($0)" }
      let capped = SearchEngine.run(string: "item", titles: titles, mode: .fuzzy, limit: 5)
      let uncapped = SearchEngine.run(string: "item", titles: titles, mode: .fuzzy, limit: .max)
      #expect(capped.matches.count == 5)
      #expect(capped.matches == Array(uncapped.matches.prefix(5)))
      #expect(capped.hitCount == uncapped.matches.count)
    }

    private func search(_ string: String) -> [Search.SearchResult] {
      return Search().search(string: string, within: items)
    }

    // swiftlint:disable:next identifier_name
    private func range(from: Int, to: Int, in item: HistoryItemDecorator) -> Range<String.Index> {
      let startIndex = item.title.startIndex
      let lowerBound = item.title.index(startIndex, offsetBy: from)
      let upperBound = item.title.index(startIndex, offsetBy: to + 1)

      return lowerBound..<upperBound
    }

    private static func historyItemWithTitle(_ value: String?) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value?.data(using: .utf8)
        )
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.title = item.generateTitle()

      return item
    }
  }
}
