import AppKit
import Defaults
import Fuse

class Search {
  enum Mode: String, CaseIterable, Identifiable, CustomStringConvertible, Defaults.Serializable {
    case exact
    case fuzzy
    case regexp
    case mixed

    var id: Self { self }

    var description: String {
      switch self {
      case .exact:
        return NSLocalizedString("Exact", tableName: "GeneralSettings", comment: "")
      case .fuzzy:
        return NSLocalizedString("Fuzzy", tableName: "GeneralSettings", comment: "")
      case .regexp:
        return NSLocalizedString("Regex", tableName: "GeneralSettings", comment: "")
      case .mixed:
        return NSLocalizedString("Mixed", tableName: "GeneralSettings", comment: "")
      }
    }
  }

  struct SearchResult: Equatable {
    var score: Double?
    var object: Searchable
    var ranges: [Range<String.Index>] = []
  }

  /// One match against a plain title. Used for the full-history index path
  /// (ISS-451 / T-1157): titles are matched first, decorators are materialized
  /// only for the matches that are actually shown.
  struct TitleMatch: Equatable {
    var index: Int
    var score: Double?
    var ranges: [Range<String.Index>] = []
  }

  typealias Searchable = HistoryItemDecorator

  private let fuse = Fuse(threshold: 0.7) // threshold found by trial-and-error
  private let fuzzySearchLimit = 5_000

  func search(string: String, within: [Searchable]) -> [SearchResult] {
    let titles = within.map(\.title)
    return match(string: string, titles: titles).map { match in
      SearchResult(score: match.score, object: within[match.index], ranges: match.ranges)
    }
  }

  /// Runs the configured search mode over plain titles and returns the
  /// matching positions in result order (fuzzy results sorted by score).
  func match(string: String, titles: [String]) -> [TitleMatch] {
    guard !string.isEmpty else {
      return titles.enumerated().map { TitleMatch(index: $0.offset, score: nil, ranges: []) }
    }

    switch Defaults[.searchMode] {
    case .mixed:
      return mixedMatch(string: string, titles: titles)
    case .regexp:
      return simpleMatch(string: string, titles: titles, options: .regularExpression)
    case .fuzzy:
      return fuzzyMatch(string: string, titles: titles)
    default:
      return simpleMatch(string: string, titles: titles, options: .caseInsensitive)
    }
  }

  private func fuzzyMatch(string: String, titles: [String]) -> [TitleMatch] {
    let pattern = fuse.createPattern(from: string)
    let searchResults: [TitleMatch] = titles.enumerated().compactMap { index, title in
      fuzzyMatch(for: pattern, in: title, index: index)
    }
    return searchResults.sorted(by: { ($0.score ?? 0) < ($1.score ?? 0) })
  }

  private func fuzzyMatch(for pattern: Fuse.Pattern?, in searchString: String, index: Int) -> TitleMatch? {
    var searchString = searchString
    if searchString.count > fuzzySearchLimit {
      // shortcut to avoid slow search
      let stopIndex = searchString.index(searchString.startIndex, offsetBy: fuzzySearchLimit)
      searchString = "\(searchString[...stopIndex])"
    }

    if let fuzzyResult = fuse.search(pattern, in: searchString) {
      return TitleMatch(
        index: index,
        score: fuzzyResult.score,
        ranges: fuzzyResult.ranges.map {
          let startIndex = searchString.startIndex
          let lowerBound = searchString.index(startIndex, offsetBy: $0.lowerBound)
          let upperBound = searchString.index(startIndex, offsetBy: $0.upperBound + 1)

          return lowerBound..<upperBound
        }
      )
    } else {
      return nil
    }
  }

  private func simpleMatch(
    string: String,
    titles: [String],
    options: NSString.CompareOptions
  ) -> [TitleMatch] {
    return titles.enumerated().compactMap { index, title in
      if let range = title.range(of: string, options: options, range: nil, locale: nil) {
        return TitleMatch(index: index, score: nil, ranges: [range])
      } else {
        return nil
      }
    }
  }

  private func mixedMatch(string: String, titles: [String]) -> [TitleMatch] {
    var results = simpleMatch(string: string, titles: titles, options: .caseInsensitive)
    guard results.isEmpty else {
      return results
    }

    results = simpleMatch(string: string, titles: titles, options: .regularExpression)
    guard results.isEmpty else {
      return results
    }

    results = fuzzyMatch(string: string, titles: titles)
    guard results.isEmpty else {
      return results
    }

    return []
  }
}
