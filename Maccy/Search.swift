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

  func search(string: String, within: [Searchable], limit: Int = .max) -> [SearchResult] {
    let titles = within.map(\.title)
    return match(string: string, titles: titles, limit: limit).map { match in
      SearchResult(score: match.score, object: within[match.index], ranges: match.ranges)
    }
  }

  /// Runs the configured search mode over plain titles and returns the
  /// matching positions in result order (fuzzy results sorted by score).
  ///
  /// `limit` caps how many matches are collected (ISS-471 / T-1228): only
  /// the first `limit` results are ever materialized/rendered, so a common
  /// query matching most of a 50k history must not collect tens of thousands
  /// of matches (with highlight ranges) on every keystroke. Exact/regexp
  /// modes stop scanning once the limit is reached — result order is history
  /// order, so the collected prefix is exactly what would be shown. Fuzzy
  /// mode still scans everything (ranking needs it) but keeps only the best
  /// `limit` instead of sorting every match.
  func match(string: String, titles: [String], limit: Int = .max) -> [TitleMatch] {
    guard !string.isEmpty else {
      return titles.prefix(limit).enumerated().map { TitleMatch(index: $0.offset, score: nil, ranges: []) }
    }

    switch Defaults[.searchMode] {
    case .mixed:
      return mixedMatch(string: string, titles: titles, limit: limit)
    case .regexp:
      return simpleMatch(string: string, titles: titles, options: .regularExpression, limit: limit)
    case .fuzzy:
      return fuzzyMatch(string: string, titles: titles, limit: limit)
    default:
      return simpleMatch(string: string, titles: titles, options: .caseInsensitive, limit: limit)
    }
  }

  private func fuzzyMatch(string: String, titles: [String], limit: Int) -> [TitleMatch] {
    let pattern = fuse.createPattern(from: string)
    var best: [TitleMatch] = []
    best.reserveCapacity(min(limit, titles.count))
    // Worst score currently kept; matches that cannot displace it are
    // dropped without being stored.
    var worstKeptScore = Double.greatestFiniteMagnitude
    for (index, title) in titles.enumerated() {
      guard let match = fuzzyMatch(for: pattern, in: title, index: index) else { continue }
      let score = match.score ?? 0
      if best.count >= limit, score >= worstKeptScore {
        continue
      }
      best.append(match)
      if limit < Int.max / 2, best.count >= limit * 2 {
        best.sort(by: { ($0.score ?? 0) < ($1.score ?? 0) })
        best.removeLast(best.count - limit)
        worstKeptScore = best.last?.score ?? .greatestFiniteMagnitude
      }
    }
    return best.sorted(by: { ($0.score ?? 0) < ($1.score ?? 0) }).prefix(limit).map { $0 }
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
    options: NSString.CompareOptions,
    limit: Int
  ) -> [TitleMatch] {
    var results: [TitleMatch] = []
    results.reserveCapacity(min(limit, titles.count))
    for (index, title) in titles.enumerated() {
      if let range = title.range(of: string, options: options, range: nil, locale: nil) {
        results.append(TitleMatch(index: index, score: nil, ranges: [range]))
        if results.count >= limit {
          break
        }
      }
    }
    return results
  }

  private func mixedMatch(string: String, titles: [String], limit: Int) -> [TitleMatch] {
    var results = simpleMatch(string: string, titles: titles, options: .caseInsensitive, limit: limit)
    guard results.isEmpty else {
      return results
    }

    results = simpleMatch(string: string, titles: titles, options: .regularExpression, limit: limit)
    guard results.isEmpty else {
      return results
    }

    results = fuzzyMatch(string: string, titles: titles, limit: limit)
    guard results.isEmpty else {
      return results
    }

    return []
  }
}
