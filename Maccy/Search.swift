import AppKit
import Defaults
import Dispatch
import Fuse

/// Search mode persisted in preferences. Declared outside `Search` and
/// `nonisolated` so the background matcher (ISS-474 / T-1234) can use it
/// without hopping to the main actor.
nonisolated enum SearchMode: String, CaseIterable, Identifiable, CustomStringConvertible, Defaults.Serializable, Sendable {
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

/// One match against a plain title (ISS-451 / T-1157): titles are matched
/// first, decorators are materialized only for the matches that are actually
/// shown.
nonisolated struct SearchTitleMatch: Equatable, Sendable {
  var index: Int
  var score: Double?
  var ranges: [Range<String.Index>] = []
}

/// Result of one match pass over plain titles (ISS-474 / T-1234).
///
/// - `matches`: at most `limit` matches in display order, with highlight
///   ranges, ready to be materialized on the main actor.
/// - `fullHits`: every matching title index in order when the mode supports
///   incremental narrowing (exact / mixed substring phase) and the caller
///   asked for it (`collectAllHits`). The next appended character then only
///   has to filter this subset instead of all 50k titles.
/// - `hitCount`: total number of hits found (complete when `fullHits` is
///   present, otherwise capped at `matches.count`).
/// - `incremental`: whether a previous prefix hit set was used as candidates.
/// - `matchMs` / `sortMs`: stage timings for the `SearchPerf` log.
nonisolated struct SearchOutcome: Sendable {
  var matches: [SearchTitleMatch]
  var fullHits: [Int]?
  var hitCount: Int
  var incremental: Bool
  var matchMs: Int
  var sortMs: Int
}

/// Pure title matching that can run off the main actor (ISS-474 / T-1234).
///
/// Everything here is a value type and each call creates its own `Fuse`
/// instance, so nothing non-Sendable crosses an actor boundary. Loops check
/// `Task.isCancelled` every `cancelCheckStride` titles so a superseded
/// background query stops almost immediately instead of finishing a stale
/// 50,730-title scan.
nonisolated enum SearchEngine {
  static let fuzzyThreshold = 0.7 // threshold found by trial-and-error
  static let fuzzySearchLimit = 5_000
  static let cancelCheckStride = 256

  static func run(
    string: String,
    titles: [String],
    mode: SearchMode,
    candidates: [Int]? = nil,
    limit: Int = .max,
    collectAllHits: Bool = false
  ) -> SearchOutcome {
    let started = DispatchTime.now().uptimeNanoseconds

    if string.isEmpty {
      let count = min(limit, titles.count)
      let matches = (0..<count).map { SearchTitleMatch(index: $0, score: nil, ranges: []) }
      return SearchOutcome(
        matches: matches,
        fullHits: collectAllHits ? Array(0..<titles.count) : nil,
        hitCount: titles.count,
        incremental: false,
        matchMs: elapsedMs(since: started),
        sortMs: 0
      )
    }

    switch mode {
    case .exact:
      return simpleOutcome(
        string: string,
        titles: titles,
        options: .caseInsensitive,
        candidates: collectAllHits ? candidates : nil,
        limit: limit,
        collectAllHits: collectAllHits,
        stopAtLimit: !collectAllHits,
        incremental: collectAllHits && candidates != nil,
        started: started
      )
    case .regexp:
      return simpleOutcome(
        string: string,
        titles: titles,
        options: .regularExpression,
        candidates: nil,
        limit: limit,
        collectAllHits: false,
        stopAtLimit: true,
        incremental: false,
        started: started
      )
    case .fuzzy:
      return fuzzyOutcome(string: string, titles: titles, limit: limit, started: started)
    case .mixed:
      return mixedOutcome(
        string: string,
        titles: titles,
        candidates: candidates,
        limit: limit,
        collectAllHits: collectAllHits,
        started: started
      )
    }
  }

  /// Substring / regexp scan. `candidates` narrows the scan to a known hit
  /// set (incremental); `collectAllHits` keeps the complete ordered hit list
  /// for the next incremental step while only the first `limit` matches get
  /// highlight ranges.
  private static func simpleOutcome(
    string: String,
    titles: [String],
    options: NSString.CompareOptions,
    candidates: [Int]?,
    limit: Int,
    collectAllHits: Bool,
    stopAtLimit: Bool,
    incremental: Bool,
    started: UInt64
  ) -> SearchOutcome {
    var hits: [Int] = []
    var matches: [SearchTitleMatch] = []
    matches.reserveCapacity(min(limit == Int.max ? 0 : limit, 512))
    var totalHits = 0

    func check(_ index: Int) -> Bool {
      let title = titles[index]
      guard let range = title.range(of: string, options: options, range: nil, locale: nil) else {
        return false
      }
      totalHits += 1
      if collectAllHits {
        hits.append(index)
      }
      if matches.count < limit {
        matches.append(SearchTitleMatch(index: index, score: nil, ranges: [range]))
      }
      return stopAtLimit && matches.count >= limit
    }

    if let candidates {
      for (offset, index) in candidates.enumerated() {
        if offset % cancelCheckStride == 0, Task.isCancelled { break }
        guard index >= 0, index < titles.count else { continue }
        if check(index) { break }
      }
    } else {
      for index in titles.indices {
        if index % cancelCheckStride == 0, Task.isCancelled { break }
        if check(index) { break }
      }
    }

    return SearchOutcome(
      matches: matches,
      fullHits: collectAllHits ? hits : nil,
      hitCount: collectAllHits ? totalHits : matches.count,
      incremental: incremental,
      matchMs: elapsedMs(since: started),
      sortMs: 0
    )
  }

  private static func mixedOutcome(
    string: String,
    titles: [String],
    candidates: [Int]?,
    limit: Int,
    collectAllHits: Bool,
    started: UInt64
  ) -> SearchOutcome {
    // Phase 1: plain case-insensitive substring. When a complete prefix hit
    // list is available, narrow only that subset first.
    let incrementalCandidates = collectAllHits ? candidates : nil
    let simple = simpleOutcome(
      string: string,
      titles: titles,
      options: .caseInsensitive,
      candidates: incrementalCandidates,
      limit: limit,
      collectAllHits: collectAllHits,
      stopAtLimit: !collectAllHits,
      incremental: incrementalCandidates != nil,
      started: started
    )
    if !simple.matches.isEmpty || Task.isCancelled {
      return simple
    }

    if incrementalCandidates != nil {
      // The narrowed set has no substring hit, but the extended query may
      // still match via regex / fuzzy over the whole history.
      let fullSimple = simpleOutcome(
        string: string,
        titles: titles,
        options: .caseInsensitive,
        candidates: nil,
        limit: limit,
        collectAllHits: collectAllHits,
        stopAtLimit: !collectAllHits,
        incremental: false,
        started: started
      )
      if !fullSimple.matches.isEmpty || Task.isCancelled {
        return fullSimple
      }
    }

    let regex = simpleOutcome(
      string: string,
      titles: titles,
      options: .regularExpression,
      candidates: nil,
      limit: limit,
      collectAllHits: false,
      stopAtLimit: true,
      incremental: false,
      started: started
    )
    if !regex.matches.isEmpty || Task.isCancelled {
      return regex
    }

    return fuzzyOutcome(string: string, titles: titles, limit: limit, started: started)
  }

  /// Fuse fuzzy scan. Only the top `limit` candidates are retained and their
  /// raw ranges are converted to `String.Index` ranges at the end, instead of
  /// building ranges for every match encountered in a 50k scan (ISS-474).
  private static func fuzzyOutcome(
    string: String,
    titles: [String],
    limit: Int,
    started: UInt64
  ) -> SearchOutcome {
    struct Candidate {
      let index: Int
      let score: Double
      let rawRanges: [ClosedRange<Int>]
    }

    let fuse = Fuse(threshold: fuzzyThreshold)
    let pattern = fuse.createPattern(from: string)
    var best: [Candidate] = []
    best.reserveCapacity(limit < Int.max / 2 ? min(limit * 2, 1_024) : 0)
    var worstKeptScore = Double.greatestFiniteMagnitude
    var totalHits = 0

    for (index, title) in titles.enumerated() {
      if index % cancelCheckStride == 0, Task.isCancelled { break }
      guard let result = fuse.search(pattern, in: truncatedForFuzzy(title)) else { continue }
      totalHits += 1
      let score = result.score
      if best.count >= limit, score >= worstKeptScore {
        continue
      }
      best.append(Candidate(index: index, score: score, rawRanges: result.ranges))
      if limit < Int.max / 2, best.count >= limit * 2 {
        best.sort { $0.score < $1.score }
        best.removeLast(best.count - limit)
        worstKeptScore = best.last?.score ?? .greatestFiniteMagnitude
      }
    }

    let sortStart = DispatchTime.now().uptimeNanoseconds
    best.sort { $0.score < $1.score }
    let sorted = Array(best.prefix(limit))
    let sortMs = elapsedMs(since: sortStart)

    let matches: [SearchTitleMatch] = sorted.map { candidate in
      let searchString = truncatedForFuzzy(titles[candidate.index])
      let startIndex = searchString.startIndex
      let ranges: [Range<String.Index>] = candidate.rawRanges.map { raw in
        let lowerBound = searchString.index(startIndex, offsetBy: raw.lowerBound)
        let upperBound = searchString.index(startIndex, offsetBy: raw.upperBound + 1)
        return lowerBound..<upperBound
      }
      return SearchTitleMatch(index: candidate.index, score: candidate.score, ranges: ranges)
    }

    return SearchOutcome(
      matches: matches,
      fullHits: nil,
      hitCount: totalHits,
      incremental: false,
      matchMs: elapsedMs(since: started),
      sortMs: sortMs
    )
  }

  private static func truncatedForFuzzy(_ title: String) -> String {
    if title.count > fuzzySearchLimit {
      // shortcut to avoid slow search
      let stopIndex = title.index(title.startIndex, offsetBy: fuzzySearchLimit)
      return String(title[...stopIndex])
    }
    return title
  }

  private static func elapsedMs(since start: UInt64) -> Int {
    let now = DispatchTime.now().uptimeNanoseconds
    return now >= start ? Int((now - start) / 1_000_000) : 0
  }
}

class Search {
  typealias Mode = SearchMode
  typealias TitleMatch = SearchTitleMatch

  struct SearchResult: Equatable {
    var score: Double?
    var object: Searchable
    var ranges: [Range<String.Index>] = []
  }

  typealias Searchable = HistoryItemDecorator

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
    SearchEngine.run(
      string: string,
      titles: titles,
      mode: Defaults[.searchMode],
      candidates: nil,
      limit: limit,
      collectAllHits: false
    ).matches
  }
}
