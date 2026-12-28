import Foundation

/// Visual emoji catalog (8 categories) and incognito-safe personalized frecency usage table.
///
/// Seeds everyday favorites at row 1 of each category and optionally merges additional
/// `E\t<shortcode>\t<emoji>` rows from bundled rules or `(shortcode, emoji)` pairs.
/// Port of Android `EmojiPickerData.java` with exact category mapping and frecency math.
enum EmojiPickerData {
  static let prefRecents = "emoji_recents_v1"
  static let prefUsage = "emoji_usage_v2"
  static let maxRecents = 36
  static let maxTracked = 64

  private static let usageTag = "V2"
  private static let decayNum = 97
  private static let decayDen = 100
  private static let pickGain = 100
  private static let minScore = 10

  static let catRecent = 0
  static let catSmileys = 1
  static let catPeople = 2
  static let catHearts = 3
  static let catNature = 4
  static let catFood = 5
  static let catTravel = 6
  static let catSymbols = 7
  static let categoryCount = 8

  static let categoryIcons: [String] = [
    "\u{1F552}", // 🕒 Recent
    "\u{1F600}", // 😀 Smileys
    "\u{1F44D}", // 👍 People & gestures
    "\u{2764}\u{FE0F}", // ❤️ Hearts & celebration
    "\u{1F33F}", // 🌿 Nature & animals
    "\u{2615}", // ☕ Food & drink
    "\u{1F697}", // 🚗 Travel & places
    "\u{2728}", // ✨ Objects & symbols
  ]

  static let categoryNames: [String] = [
    "Recent",
    "Smileys",
    "Gestures & people",
    "Hearts & celebration",
    "Animals & nature",
    "Food & drink",
    "Travel & places",
    "Objects & symbols",
  ]

  /// Curated everyday favorites seeded at the top of each category so common emojis appear on row 1.
  static let seedFavorites: [[String]] = [
    // 0: Recent (popular ones that come after the owner's own)
    [
      "\u{1F602}", "\u{2764}\u{FE0F}", "\u{1F64F}", "\u{1F44D}", "\u{1F60A}",
      "\u{1F60D}", "\u{1F923}", "\u{1F525}", "\u{1F389}", "\u{1F44C}",
      "\u{1F62D}", "\u{1F605}", "\u{1F914}", "\u{1F64C}", "\u{1F44F}",
      "\u{1F618}", "\u{2728}", "\u{1F60E}", "\u{1F917}", "\u{1F4AF}",
      "\u{1F339}", "\u{2615}", "\u{1F382}", "\u{1F490}",
    ],
    // 1: Smileys
    [
      "\u{1F600}", "\u{1F603}", "\u{1F604}", "\u{1F601}", "\u{1F606}",
      "\u{1F605}", "\u{1F602}", "\u{1F923}", "\u{1F60A}", "\u{1F607}",
      "\u{1F642}", "\u{1F609}", "\u{1F60C}", "\u{1F60D}", "\u{1F970}",
      "\u{1F618}", "\u{1F60B}", "\u{1F61C}", "\u{1F914}", "\u{1F917}",
      "\u{1F60E}", "\u{1F614}", "\u{1F622}", "\u{1F62D}", "\u{1F621}",
      "\u{1F631}", "\u{1F634}", "\u{1F92F}", "\u{1F973}", "\u{1F643}",
    ],
    // 2: People & gestures
    [
      "\u{1F44D}", "\u{1F44E}", "\u{1F44F}", "\u{1F64C}", "\u{1F91D}",
      "\u{1F64F}", "\u{1F44C}", "\u{270C}\u{FE0F}", "\u{1F91E}", "\u{1F4AA}",
      "\u{1F44B}", "\u{270B}", "\u{1F448}", "\u{1F449}", "\u{1F446}",
      "\u{1F447}", "\u{261D}\u{FE0F}", "\u{1F937}", "\u{1F926}", "\u{1F483}",
    ],
    // 3: Hearts & celebration
    [
      "\u{2764}\u{FE0F}", "\u{1F9E1}", "\u{1F49B}", "\u{1F49A}", "\u{1F499}",
      "\u{1F49C}", "\u{1F5A4}", "\u{1F90D}", "\u{1F494}", "\u{1F495}",
      "\u{1F496}", "\u{1F497}", "\u{1F389}", "\u{1F38A}", "\u{1F388}",
      "\u{1F381}", "\u{1F382}", "\u{1F3C6}", "\u{1F31F}", "\u{1F525}",
    ],
    // 4: Animals & nature
    [
      "\u{1F339}", "\u{1F33A}", "\u{1F33B}", "\u{1F33C}", "\u{1F490}",
      "\u{1F33F}", "\u{1F334}", "\u{1F333}", "\u{1F340}", "\u{2600}\u{FE0F}",
      "\u{1F319}", "\u{2B50}", "\u{1F308}", "\u{1F327}\u{FE0F}", "\u{1F436}",
      "\u{1F431}", "\u{1F418}", "\u{1F98B}", "\u{1F426}", "\u{1F99A}",
    ],
    // 5: Food & drink
    [
      "\u{2615}", "\u{1F375}", "\u{1F35A}", "\u{1F35B}", "\u{1F355}",
      "\u{1F354}", "\u{1F35F}", "\u{1F370}", "\u{1F366}", "\u{1F36B}",
      "\u{1F34E}", "\u{1F34C}", "\u{1F96D}", "\u{1F965}", "\u{1F37D}\u{FE0F}",
    ],
    // 6: Travel & places
    [
      "\u{1F697}", "\u{1F68C}", "\u{1F686}", "\u{2708}\u{FE0F}", "\u{1F6F5}",
      "\u{1F6B2}", "\u{1F3E0}", "\u{1F3EB}", "\u{1F3E5}", "\u{1F6D5}",
      "\u{26EA}", "\u{1F54C}", "\u{1F3D6}\u{FE0F}", "\u{26F0}\u{FE0F}", "\u{1F30D}",
    ],
    // 7: Objects & symbols
    [
      "\u{2728}", "\u{1F4AF}", "\u{2705}", "\u{274C}", "\u{2757}",
      "\u{2753}", "\u{1F4A1}", "\u{1F4F1}", "\u{1F4BB}", "\u{1F4DA}",
      "\u{1F4DD}", "\u{1F4C5}", "\u{23F0}", "\u{1F3B5}", "\u{1F3B6}",
      "\u{1F4F7}", "\u{1F3A4}", "\u{1F514}", "\u{1F512}", "\u{1F511}",
    ],
  ]

  private static let cacheLock = NSLock()
  private static var cachedCategories: [[String]]? = nil

  /// Pure frequency + recency ("frecency") usage table so favorite emojis rise to the front of
  /// both the chat Suggest bar and the Emoji picker while gently adapting when habits change.
  final class UsageState {
    private var seq = 0
    private var scores: [String: Int] = [:]
    private var lastSeq: [String: Int] = [:]

    init() {}

    var isEmpty: Bool { scores.isEmpty }

    func record(_ emoji: String?) {
      guard let emoji, !emoji.isEmpty else { return }
      seq += 1
      for (k, v) in scores {
        scores[k] = max(EmojiPickerData.minScore, (v * EmojiPickerData.decayNum) / EmojiPickerData.decayDen)
      }
      scores[emoji] = (scores[emoji] ?? 0) + EmojiPickerData.pickGain
      lastSeq[emoji] = seq
      if scores.count > EmojiPickerData.maxTracked {
        let all = ranked(limit: scores.count)
        for i in EmojiPickerData.maxTracked..<all.count {
          let drop = all[i]
          scores.removeValue(forKey: drop)
          lastSeq.removeValue(forKey: drop)
        }
      }
    }

    func scoreOf(_ emoji: String?) -> Int {
      guard let emoji else { return 0 }
      return scores[emoji] ?? 0
    }

    func scoreSnapshot() -> [String: Int] {
      return scores
    }

    func ranked(limit: Int) -> [String] {
      if scores.isEmpty || limit <= 0 {
        return []
      }
      let keys = scores.keys.sorted { a, b in
        let sa = scores[a] ?? 0
        let sb = scores[b] ?? 0
        if sa != sb {
          return sa > sb
        }
        let qa = lastSeq[a] ?? 0
        let qb = lastSeq[b] ?? 0
        return qa > qb
      }
      return keys.count <= limit ? keys : Array(keys.prefix(limit))
    }

    func serialize() -> String {
      if scores.isEmpty {
        return ""
      }
      let ordered = ranked(limit: EmojiPickerData.maxTracked)
      var out = "\(EmojiPickerData.usageTag)\t\(seq)"
      for e in ordered {
        let sc = scores[e] ?? EmojiPickerData.pickGain
        let ls = lastSeq[e] ?? 0
        out += "\t\(e)|\(sc)|\(ls)"
      }
      return out
    }

    /// Legacy V1 tab-separated recents string (top `maxRecents`).
    func serializeRecentsV1() -> String {
      return ranked(limit: EmojiPickerData.maxRecents).joined(separator: "\t")
    }

    func toData() -> Data {
      return Data(serialize().utf8)
    }

    static func fromData(_ data: Data?) -> UsageState {
      guard let data, !data.isEmpty else { return UsageState() }
      return load(rawV2: String(decoding: data, as: UTF8.self), legacyRecentsV1: nil)
    }

    static func load(rawV2: String?, legacyRecentsV1: String?) -> UsageState {
      let st = UsageState()
      if let rawV2, rawV2.hasPrefix(EmojiPickerData.usageTag + "\t") {
        let parts = rawV2.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 2 {
          if let parsedSeq = Int(parts[1]) {
            st.seq = max(0, parsedSeq)
          }
          for i in 2..<parts.count {
            if st.scores.count >= EmojiPickerData.maxTracked { break }
            let rec = parts[i]
            guard let p1 = rec.firstIndex(of: "|"),
              p1 > rec.startIndex,
              let p2 = rec[rec.index(after: p1)...].firstIndex(of: "|"),
              p2 > rec.index(after: p1),
              rec.index(after: p2) < rec.endIndex
            else {
              continue
            }
            let emoji = String(rec[..<p1])
            let scStr = String(rec[rec.index(after: p1)..<p2])
            let lsStr = String(rec[rec.index(after: p2)...])
            if let scRaw = Int(scStr), let lsRaw = Int(lsStr) {
              let sc = max(EmojiPickerData.minScore, scRaw)
              let ls = max(0, lsRaw)
              st.scores[emoji] = sc
              st.lastSeq[emoji] = ls
              if ls > st.seq {
                st.seq = ls
              }
            }
          }
          if !st.scores.isEmpty {
            return st
          }
        }
      }
      if let legacyRecentsV1, !legacyRecentsV1.isEmpty {
        let parts = legacyRecentsV1.split(separator: "\t", omittingEmptySubsequences: false)
          .map(String.init)
        let n = min(EmojiPickerData.maxRecents, parts.count)
        st.seq = n
        for i in 0..<n {
          let emoji = parts[i]
          if emoji.isEmpty || st.scores[emoji] != nil {
            continue
          }
          st.scores[emoji] = max(20, 120 - i * 4)
          st.lastSeq[emoji] = n - i
        }
      }
      return st
    }
  }

  /// Returns the emoji list for `category` (`0` = Recent, `1...7` = visual categories).
  static func emojisForCategory(
    _ category: Int,
    recents: [String]? = nil,
    defaults: UserDefaults = .standard
  ) -> [String] {
    if category == catRecent {
      let ownRecents = recents ?? loadRecents(defaults: defaults)
      var shown: [String] = []
      var seen = Set<String>()
      for e in ownRecents {
        if !e.isEmpty && seen.insert(e).inserted {
          shown.append(e)
        }
      }
      for e in seedFavorites[catRecent] {
        if seen.insert(e).inserted {
          shown.append(e)
        }
      }
      return shown.count <= maxRecents ? shown : Array(shown.prefix(maxRecents))
    }
    let cats = ensureLoaded()
    if category >= 1 && category < cats.count {
      return cats[category]
    }
    return []
  }

  static func loadUsage(defaults: UserDefaults = .standard) -> UsageState {
    let v2 = defaults.string(forKey: prefUsage)
    let v1 = defaults.string(forKey: prefRecents)
    return UsageState.load(rawV2: v2, legacyRecentsV1: v1)
  }

  /// Returns personalized emojis ordered by combined user frequency and recency.
  static func loadRecents(defaults: UserDefaults = .standard) -> [String] {
    return loadUsage(defaults: defaults).ranked(limit: maxRecents)
  }

  /// Returns per-emoji usage scores for ranking contextual Suggest-bar matches.
  static func loadUsageScores(defaults: UserDefaults = .standard) -> [String: Int] {
    return loadUsage(defaults: defaults).scoreSnapshot()
  }

  /// Records a picked emoji into personalized usage (strictly no-op when `allowLearning == false`).
  static func recordRecent(
    _ emoji: String?, allowLearning: Bool, defaults: UserDefaults = .standard
  ) {
    guard allowLearning, let emoji, !emoji.isEmpty else { return }
    let st = loadUsage(defaults: defaults)
    st.record(emoji)
    defaults.set(st.serialize(), forKey: prefUsage)
    defaults.set(st.serializeRecentsV1(), forKey: prefRecents)
  }

  /// Clears stored emoji usage from `defaults`.
  static func clearUsage(defaults: UserDefaults = .standard) {
    defaults.removeObject(forKey: prefUsage)
    defaults.removeObject(forKey: prefRecents)
  }

  /// Ensures the 8-category catalog is loaded (optionally merging a bundled `mozhi_v2_rules.txt`
  /// resource if present, otherwise using the built-in curated catalog).
  static func ensureLoaded(bundle: Bundle = .main) -> [[String]] {
    cacheLock.lock()
    if let existing = cachedCategories {
      cacheLock.unlock()
      return existing
    }
    cacheLock.unlock()

    let built: [[String]]
    if let url = bundle.url(forResource: "mozhi_v2_rules", withExtension: "txt"),
      let text = try? String(contentsOf: url, encoding: .utf8)
    {
      built = buildFromRulesText(text)
    } else {
      built = buildFromRulesText(nil)
    }
    cacheLock.lock()
    cachedCategories = built
    cacheLock.unlock()
    return built
  }

  /// Installs a custom prebuilt catalog (for example loaded from embedded shortcodes or tests).
  static func installCatalog(_ categories: [[String]]) {
    guard categories.count == categoryCount else { return }
    cacheLock.lock()
    cachedCategories = categories
    cacheLock.unlock()
  }

  /// Builds all 8 categories from `mozhi_v2_rules.txt`-style `E\t<shortcode>\t<emoji>` text.
  static func buildFromRulesText(_ text: String?) -> [[String]] {
    var pairs: [(shortcode: String, emoji: String)] = []
    if let text {
      for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
        var line = String(rawLine)
        if line.hasSuffix("\r") {
          line.removeLast()
        }
        guard line.hasPrefix("E\t") else { continue }
        let rest = line.dropFirst(2)
        guard let tab = rest.firstIndex(of: "\t") else { continue }
        let name = String(rest[..<tab])
        let emoji = String(rest[rest.index(after: tab)...]).trimmingCharacters(in: .whitespaces)
        if !emoji.isEmpty {
          pairs.append((shortcode: name, emoji: emoji))
        }
      }
    }
    return buildFromShortcodes(pairs)
  }

  /// Builds all 8 categories from a rules file `URL`.
  static func buildFromURL(_ url: URL?) -> [[String]] {
    guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else {
      return buildFromRulesText(nil)
    }
    return buildFromRulesText(text)
  }

  /// Builds all 8 categories from seeded favorites plus additional `(shortcode, emoji)` pairs.
  static func buildFromShortcodes(_ pairs: [(shortcode: String, emoji: String)]) -> [[String]] {
    var lists: [[String]] = []
    var seenSets: [Set<String>] = []
    lists.reserveCapacity(categoryCount)
    seenSets.reserveCapacity(categoryCount)
    for i in 0..<categoryCount {
      var list: [String] = []
      var seen = Set<String>()
      for e in seedFavorites[i] {
        if seen.insert(e).inserted {
          list.append(e)
        }
      }
      lists.append(list)
      seenSets.append(seen)
    }
    for pair in pairs {
      let emoji = pair.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !emoji.isEmpty else { continue }
      let cat = classifyEmoji(emoji, shortcode: pair.shortcode)
      if seenSets[cat].insert(emoji).inserted {
        lists[cat].append(emoji)
      }
    }
    return lists
  }

  static func classifyEmoji(_ emoji: String, shortcode: String = "") -> Int {
    guard let first = emoji.unicodeScalars.first else { return catSymbols }
    let cp = first.value
    // Hearts & celebration
    if cp == 0x2764
      || cp == 0x1F9E1
      || cp == 0x1F90D
      || cp == 0x1F90E
      || cp == 0x1FA75
      || cp == 0x1FA76
      || cp == 0x1FA77
      || (cp >= 0x1F48B && cp <= 0x1F49F)
      || (cp >= 0x1F380 && cp <= 0x1F38F)
    {
      return catHearts
    }
    // Smileys & emotion faces
    if (cp >= 0x1F600 && cp <= 0x1F644)
      || (cp >= 0x1F910 && cp <= 0x1F917)
      || (cp >= 0x1F920 && cp <= 0x1F92F)
      || (cp >= 0x1F970 && cp <= 0x1F97A)
      || (cp >= 0x1FAE0 && cp <= 0x1FAEF)
      || cp == 0x263A
      || cp == 0x2639
    {
      return catSmileys
    }
    // People, hands & gestures
    if (cp >= 0x1F440 && cp <= 0x1F48A)
      || (cp >= 0x1F574 && cp <= 0x1F596)
      || (cp >= 0x1F645 && cp <= 0x1F64F)
      || (cp >= 0x1F918 && cp <= 0x1F91F)
      || (cp >= 0x1F930 && cp <= 0x1F93F)
      || (cp >= 0x1F9B0 && cp <= 0x1F9DF)
      || (cp >= 0x1FAF0 && cp <= 0x1FAF8)
      || cp == 0x261D
      || cp == 0x270A
      || cp == 0x270B
      || cp == 0x270C
      || cp == 0x270D
    {
      return catPeople
    }
    // Food & drink
    if (cp >= 0x1F32D && cp <= 0x1F37F)
      || (cp >= 0x1F950 && cp <= 0x1F96F)
      || (cp >= 0x1F9C0 && cp <= 0x1F9CB)
      || (cp >= 0x1FAD0 && cp <= 0x1FADF)
      || cp == 0x2615
    {
      return catFood
    }
    // Animals & nature
    if (cp >= 0x1F300 && cp <= 0x1F32C)
      || (cp >= 0x1F330 && cp <= 0x1F344)
      || (cp >= 0x1F400 && cp <= 0x1F43F)
      || (cp >= 0x1F980 && cp <= 0x1F9AE)
      || (cp >= 0x1FAB0 && cp <= 0x1FABF)
      || cp == 0x2600
      || cp == 0x2601
      || cp == 0x2614
      || cp == 0x26A1
      || cp == 0x2744
    {
      return catNature
    }
    // Travel & places
    if (cp >= 0x1F680 && cp <= 0x1F6FF)
      || (cp >= 0x1F3D4 && cp <= 0x1F3F0)
      || (cp >= 0x1F5FA && cp <= 0x1F5FF)
      || (cp >= 0x1F6D0 && cp <= 0x1F6DF)
      || cp == 0x2708
      || cp == 0x26EA
      || cp == 0x26F0
      || cp == 0x26F5
    {
      return catTravel
    }
    return catSymbols
  }
}
