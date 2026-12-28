import Foundation

/// What this phone's owner writes, so that glide suggestions lean towards their own language:
///
/// 1. Words they typed key by key or chose from glide suggestions, with keys and counts.
/// 2. Word and subword transitions (personal language model): pairs of words or stem-to-chunk
///    continuations the owner frequently writes in sequence.
/// 3. Subwords and morphemes: recurring suffixes, stems, and glided chunks.
/// 4. Cluster and akshara frequencies: consonant clusters (with virama) and distinct Malayalam
///    consonants that show up often in the owner's writing.
///
/// Kept on the phone only; this class reads and writes nothing itself. A line-by-line Swift port
/// of the Android keyboard's `GlidePersonal.java` (v1.65.13), kept in the same order and with the
/// same names so the two produce bit-identical snapshots and serialization checksums. Inside, all
/// text is UTF-16 code units (`[UInt16]`), exactly as a Java `String` is.
final class GlidePersonal {
  static let maxWords = 3000
  static let maxBigrams = 2000
  static let maxMorphemes = 1200
  static let maxClusters = 800
  static let maxCount = 64
  /// A word typed key by key counts once; one chosen from glide suggestions counts twice.
  static let weightTyped = 1
  static let weightChosen = 2
  /// Cost in sixteenths of a nat assigned to a word seen once from a single passive tap.
  static let passiveOnceCost = 136
  static let pairSep: UInt16 = 0x0001

  private static let headerV1: [UInt16] = Array("VMP1".utf16)
  private static let headerV2: [UInt16] = Array("VMP2".utf16)
  private static let maxKeys = 28

  final class Entry {
    let text: [UInt16]
    /// Lowercase letters with repeats removed, as a glide passes them; empty when unknown.
    /// Kept as ASCII codes.
    var keys: [UInt8] = []
    var count = 0
    /// Days since 1 January 1970 when the word was last used.
    var day = 0

    init(_ text: [UInt16]) {
      self.text = text
    }
  }

  /// Immutable snapshot of one learned word row for UI listing and TSV export.
  struct WordRecord: Equatable {
    let text: String
    let keys: String
    let count: Int
    let day: Int

    init(text: String, keys: String, count: Int, day: Int) {
      self.text = text
      self.keys = keys
      self.count = count
      self.day = day
    }
  }

  final class CountEntry {
    let key: [UInt16]
    var count = 0
    var day = 0

    init(_ key: [UInt16]) {
      self.key = key
    }
  }

  /// What the decoder reads: sorted personal words, personal LM transitions, subwords/morphemes,
  /// and consonant cluster frequencies.
  struct Snapshot {
    static let empty = Snapshot(
      words: [], cost: [], keys: [],
      bigramKeys: [], bigramBonus: [],
      morphemes: [], morphemeBonus: [],
      clusters: [], clusterBonus: []
    )

    /// The words as UTF-16 code units, in the order Java sorts strings.
    let words: [[UInt16]]
    /// Cost of each word in sixteenths of a nat.
    let cost: [Int]
    /// Keys of each word as letter numbers 0 to 25, or nil when unknown.
    let keys: [[UInt8]?]
    /// Sorted "prev\u{0001}next" personal LM transitions and their bonus in sixteenths of a nat.
    let bigramKeys: [[UInt16]]
    let bigramBonus: [Int]
    /// Sorted personal subwords/morphemes and their bonus in sixteenths of a nat.
    let morphemes: [[UInt16]]
    let morphemeBonus: [Int]
    /// Sorted personal consonant clusters / rare consonants and their bonus in sixteenths of a nat.
    let clusters: [[UInt16]]
    let clusterBonus: [Int]

    var isEmpty: Bool {
      return words.isEmpty && bigramKeys.isEmpty && morphemes.isEmpty && clusters.isEmpty
    }

    /// Cost in sixteenths of a nat for a learned word, or `-1` if absent.
    func wordCostOf(_ word: [UInt16]) -> Int {
      if words.isEmpty || word.isEmpty {
        return -1
      }
      let idx = GlidePersonal.binarySearch(words, word)
      return idx >= 0 ? cost[idx] : -1
    }

    /// Cost in sixteenths of a nat for a learned word, or `-1` if absent.
    func wordCostOf(_ word: String?) -> Int {
      guard let word, !word.isEmpty else { return -1 }
      return wordCostOf(Array(word.utf16))
    }

    func bigramBonusOf(_ prev: [UInt16], _ next: [UInt16]) -> Int {
      if bigramKeys.isEmpty || prev.isEmpty || next.isEmpty {
        return 0
      }
      var key: [UInt16] = []
      key.reserveCapacity(prev.count + 1 + next.count)
      key.append(contentsOf: prev)
      key.append(GlidePersonal.pairSep)
      key.append(contentsOf: next)
      let idx = GlidePersonal.binarySearch(bigramKeys, key)
      return idx >= 0 ? bigramBonus[idx] : 0
    }

    func bigramBonusOf(_ prev: String?, _ next: String?) -> Int {
      guard let prev, !prev.isEmpty, let next, !next.isEmpty else { return 0 }
      return bigramBonusOf(Array(prev.utf16), Array(next.utf16))
    }

    func morphemeBonusOf(_ piece: [UInt16]) -> Int {
      if morphemes.isEmpty || piece.isEmpty {
        return 0
      }
      let idx = GlidePersonal.binarySearch(morphemes, piece)
      return idx >= 0 ? morphemeBonus[idx] : 0
    }

    func morphemeBonusOf(_ piece: String?) -> Int {
      guard let piece, !piece.isEmpty else { return 0 }
      return morphemeBonusOf(Array(piece.utf16))
    }

    func clusterBonusOf(_ cluster: [UInt16]) -> Int {
      if clusters.isEmpty || cluster.isEmpty {
        return 0
      }
      let idx = GlidePersonal.binarySearch(clusters, cluster)
      return idx >= 0 ? clusterBonus[idx] : 0
    }

    func clusterBonusOf(_ cluster: String?) -> Int {
      guard let cluster, !cluster.isEmpty else { return 0 }
      return clusterBonusOf(Array(cluster.utf16))
    }
  }

  private var entries: [[UInt16]: Entry] = [:]
  private var bigrams: [[UInt16]: CountEntry] = [:]
  private var morphemes: [[UInt16]: CountEntry] = [:]
  private var clusters: [[UInt16]: CountEntry] = [:]

  /// Changes whenever anything learned changes, so that a reader knows to take a new snapshot.
  private(set) var version = 0

  init() {}

  /// Number of learned whole words.
  var size: Int {
    return entries.count
  }

  var bigramCount: Int {
    return bigrams.count
  }

  var morphemeCount: Int {
    return morphemes.count
  }

  var clusterCount: Int {
    return clusters.count
  }

  /// Total learned entries across words, LM transitions, morphemes/subwords, and clusters.
  var totalCount: Int {
    return entries.count + bigrams.count + morphemes.count + clusters.count
  }

  var isEmpty: Bool {
    return entries.isEmpty && bigrams.isEmpty && morphemes.isEmpty && clusters.isEmpty
  }

  func countOf(_ text: String?) -> Int {
    guard let text, !text.isEmpty else {
      return 0
    }
    return entries[Array(text.utf16)]?.count ?? 0
  }

  /// Top learned words ranked by count then recency (e.g. for ASR biasing strings).
  func topWords(_ maxResults: Int) -> [String] {
    if entries.isEmpty || maxResults <= 0 {
      return []
    }
    var all = Array(entries.values)
    all.sort { (a: Entry, b: Entry) -> Bool in
      if a.count != b.count { return a.count > b.count }
      if a.day != b.day { return a.day > b.day }
      return Self.compareText(a.text, b.text) < 0
    }
    let n = min(maxResults, all.count)
    var out: [String] = []
    out.reserveCapacity(n)
    for i in 0..<n {
      out.append(String(decoding: all[i].text, as: UTF16.self))
    }
    return out
  }

  /// Learned words within edit distance 2 of `query` (3 for 6+ UTF-16 chars), ranked by distance.
  func fuzzyMatches(_ query: String?, maxResults: Int) -> [String] {
    guard !entries.isEmpty, let query, maxResults > 0 else {
      return []
    }
    let q = Array(query.utf16)
    let qLen = q.count
    if qLen < 2 {
      return []
    }
    let maxDist = qLen >= 6 ? 3 : 2
    var prev = [Int](repeating: 0, count: qLen + 1)
    var curr = [Int](repeating: 0, count: qLen + 1)
    var hits: [(entry: Entry, dist: Int)] = []
    for e in entries.values {
      let w = e.text
      if w == q || abs(w.count - qLen) > maxDist {
        continue
      }
      if w[0] != q[0] {
        continue
      }
      for j in 0...qLen {
        prev[j] = j
      }
      var ok = true
      for i in 1...w.count {
        let ca = w[i - 1]
        curr[0] = i
        var rowMin = i
        for j in 1...qLen {
          let v = min(
            min(prev[j] + 1, curr[j - 1] + 1),
            prev[j - 1] + (ca == q[j - 1] ? 0 : 1)
          )
          curr[j] = v
          if v < rowMin {
            rowMin = v
          }
        }
        if rowMin > maxDist {
          ok = false
          break
        }
        for j in 0...qLen {
          prev[j] = curr[j]
        }
      }
      if ok && prev[qLen] <= maxDist {
        hits.append((entry: e, dist: prev[qLen]))
      }
    }
    if hits.isEmpty {
      return []
    }
    hits.sort { a, b in
      if a.dist != b.dist { return a.dist < b.dist }
      if a.entry.count != b.entry.count { return a.entry.count > b.entry.count }
      return Self.compareText(a.entry.text, b.entry.text) < 0
    }
    let n = min(maxResults, hits.count)
    var out: [String] = []
    out.reserveCapacity(n)
    for i in 0..<n {
      out.append(String(decoding: hits[i].entry.text, as: UTF16.self))
    }
    return out
  }

  /// Cost of a word used `count` times, in sixteenths of a nat. Once is about as likely as
  /// the 3000th commonest word, twenty-five times as the 50th.
  static func costOfCount(_ count: Int) -> Int {
    if count >= 25 { return 60 }
    if count >= 15 { return 68 }
    if count >= 9 { return 76 }
    if count >= 6 { return 84 }
    if count >= 4 { return 92 }
    if count == 3 { return 100 }
    return count == 2 ? 112 : Self.passiveOnceCost
  }

  /// Personal LM transition bonus in sixteenths of a nat (14 to 44).
  static func bigramBonusOfCount(_ count: Int) -> Int {
    if count >= 16 { return 44 }
    if count >= 8 { return 36 }
    if count >= 4 { return 28 }
    if count >= 2 { return 20 }
    return 14
  }

  /// Personal subword/morpheme bonus in sixteenths of a nat (8 to 28).
  static func morphemeBonusOfCount(_ count: Int) -> Int {
    if count >= 16 { return 28 }
    if count >= 8 { return 22 }
    if count >= 4 { return 16 }
    if count >= 2 { return 12 }
    return 8
  }

  /// Personal consonant-cluster / rare-consonant bonus in sixteenths of a nat (4 to 14).
  static func clusterBonusOfCount(_ count: Int) -> Int {
    if count >= 16 { return 14 }
    if count >= 8 { return 11 }
    if count >= 4 { return 8 }
    if count >= 2 { return 6 }
    return 4
  }

  /// True for the characters a glide can write: letters, signs, the virama and chillus.
  /// `c` is one UTF-16 code unit, as a Java `char` is.
  static func isGlideChar(_ c: UInt16) -> Bool {
    if c == 0x0D02 || c == 0x0D03 || c == 0x0D4D || c == 0x0D57 {
      return true
    }
    if c >= 0x0D05 && c <= 0x0D14 {
      return c != 0x0D0C && c != 0x0D0D && c != 0x0D11
    }
    if c >= 0x0D15 && c <= 0x0D39 {
      return c != 0x0D29
    }
    if c >= 0x0D3E && c <= 0x0D4C {
      return c != 0x0D44 && c != 0x0D45 && c != 0x0D49 && c != 0x0D4C
    }
    return c >= 0x0D7A && c <= 0x0D7F
  }

  /// The same for a Unicode scalar.
  static func isGlideChar(_ c: Unicode.Scalar) -> Bool {
    if c.value > 0xFFFF { return false }
    return Self.isGlideChar(UInt16(c.value))
  }

  /// True for a word worth remembering: 2 to 24 glide characters, starting with a letter.
  static func isLearnable(_ text: String?) -> Bool {
    guard let text = text else { return false }
    return Self.isLearnableUnits(Array(text.utf16))
  }

  /// True for a subword, morpheme, or glided chunk (2 to 14 glide characters).
  static func isLearnablePiece(_ text: String?) -> Bool {
    guard let text = text else { return false }
    return Self.isLearnablePieceUnits(Array(text.utf16))
  }

  /// True for a consonant cluster or distinct consonant worth counting.
  static func isLearnableCluster(_ text: String?) -> Bool {
    guard let text = text else { return false }
    return Self.isLearnableClusterUnits(Array(text.utf16))
  }

  private static func isLearnableUnits(_ text: [UInt16]) -> Bool {
    let n = text.count
    if n < 2 || n > 24 { return false }
    let first = text[0]
    if !(first >= 0x0D05 && first <= 0x0D39) { return false }
    for i in 0..<n {
      if !Self.isGlideChar(text[i]) { return false }
    }
    return true
  }

  /// True for a subword, morpheme, or glided chunk (2 to 14 glide characters).
  private static func isLearnablePieceUnits(_ text: [UInt16]) -> Bool {
    let n = text.count
    if n < 2 || n > 14 { return false }
    for i in 0..<n {
      if !Self.isGlideChar(text[i]) { return false }
    }
    return true
  }

  /// True for a consonant cluster or distinct consonant worth counting.
  private static func isLearnableClusterUnits(_ text: [UInt16]) -> Bool {
    let n = text.count
    if n < 1 || n > 8 { return false }
    for i in 0..<n {
      if !Self.isGlideChar(text[i]) { return false }
    }
    return true
  }

  private static func isConsonant(_ c: UInt16) -> Bool {
    return c >= 0x0D15 && c <= 0x0D39 && c != 0x0D29
  }

  private static func isVowelSign(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4C) || c == 0x0D57
  }

  private static func isChillu(_ c: UInt16) -> Bool {
    return c >= 0x0D7A && c <= 0x0D7F
  }

  /// Consonants whose choice often distinguishes personal names and vocabulary.
  private static func isDistinctConsonant(_ c: UInt16) -> Bool {
    switch c {
    case 0x0D16, 0x0D18, 0x0D1B, 0x0D1D, 0x0D20, 0x0D22, 0x0D25, 0x0D27,
         0x0D2B, 0x0D2D, 0x0D36, 0x0D37, 0x0D34:
      return true
    default:
      return false
    }
  }

  /// Splits a Malayalam word into aksharas (`[String]`).
  static func splitAksharas(_ text: String) -> [String] {
    return splitAksharasUnits(Array(text.utf16)).map { String(decoding: $0, as: UTF16.self) }
  }

  /// Splits a Malayalam word into aksharas (`[UInt16]` slices).
  static func splitAksharasUnits(_ text: [UInt16]) -> [[UInt16]] {
    var out: [[UInt16]] = []
    out.reserveCapacity(8)
    let n = text.count
    var i = 0
    while i < n {
      let start = i
      let c = text[i]
      if isConsonant(c) {
        i += 1
        while i + 1 < n && text[i] == 0x0D4D && isConsonant(text[i + 1]) {
          i += 2
        }
        if i < n && (isVowelSign(text[i]) || text[i] == 0x0D4D) {
          i += 1
        }
        if i < n && (text[i] == 0x0D02 || text[i] == 0x0D03) {
          i += 1
        }
      } else if c == 0x0D7B && i + 2 < n && text[i + 1] == 0x0D4D && text[i + 2] == 0x0D31 {
        i += 3
        if i < n && (isVowelSign(text[i]) || text[i] == 0x0D4D) {
          i += 1
        }
        if i < n && (text[i] == 0x0D02 || text[i] == 0x0D03) {
          i += 1
        }
      } else if c >= 0x0D05 && c <= 0x0D14 {
        i += 1
        if i < n && (text[i] == 0x0D02 || text[i] == 0x0D03) {
          i += 1
        }
      } else if isChillu(c) {
        i += 1
      } else {
        i += 1
      }
      out.append(Array(text[start..<i]))
    }
    return out
  }

  /// Extracts consonant clusters (containing virama + consonant) and distinct consonants (`[String]`).
  static func extractClusters(_ text: String) -> [String] {
    return extractClustersUnits(Array(text.utf16)).map { String(decoding: $0, as: UTF16.self) }
  }

  /// Extracts consonant clusters (containing virama + consonant) and distinct consonants.
  static func extractClustersUnits(_ text: [UInt16]) -> [[UInt16]] {
    var out: [[UInt16]] = []
    out.reserveCapacity(4)
    let n = text.count
    var i = 0
    while i < n {
      let c = text[i]
      if isConsonant(c) {
        let start = i
        i += 1
        var hasJoin = false
        while i + 1 < n && text[i] == 0x0D4D && isConsonant(text[i + 1]) {
          i += 2
          hasJoin = true
        }
        if hasJoin && i - start <= 8 {
          out.append(Array(text[start..<i]))
        } else if !hasJoin && isDistinctConsonant(c) {
          out.append([c])
        }
      } else if c == 0x0D7B && i + 2 < n && text[i + 1] == 0x0D4D && text[i + 2] == 0x0D31 {
        out.append([0x0D7B, 0x0D4D, 0x0D31])
        i += 3
      } else {
        i += 1
      }
    }
    return out
  }

  /// The keys of a word as a glide passes them: lowercase letters only, repeats removed.
  static func glideKeys(_ typed: String?) -> String {
    guard let typed = typed else { return "" }
    return String(decoding: Self.glideKeyUnits(Array(typed.utf16)), as: UTF8.self)
  }

  private static func glideKeyUnits(_ typed: [UInt16]) -> [UInt8] {
    var sb: [UInt8] = []
    sb.reserveCapacity(typed.count)
    for i in 0..<typed.count {
      var c = typed[i]
      if c >= 65 && c <= 90 { c += 32 }
      if c < 97 || c > 122 { continue }
      let letter = UInt8(c)
      if sb.isEmpty || sb[sb.count - 1] != letter {
        sb.append(letter)
      }
    }
    return sb
  }

  /// Counts one more use of `text` without preceding-word context.
  @discardableResult
  func learn(_ text: String?, typed: String?, weight: Int, day: Int) -> Bool {
    return learn(text, prevWord: "", typed: typed, weight: weight, day: day)
  }

  /// Counts one more use of `text` following `prevWord`, updating words, personal LM bigrams,
  /// subwords/morphemes, and cluster frequencies.
  @discardableResult
  func learn(_ text: String?, prevWord: String?, typed: String?, weight: Int, day: Int) -> Bool {
    let units = text.map { Array($0.utf16) } ?? []
    if !Self.isLearnableUnits(units) || weight <= 0 {
      return false
    }
    let e: Entry
    if let known = entries[units] {
      e = known
    } else {
      if entries.count >= Self.maxWords {
        evictEntries()
      }
      e = Entry(units)
      entries[units] = e
    }
    e.count = min(Self.maxCount, e.count + weight)
    e.day = day
    let typedUnits = typed.map { Array($0.utf16) } ?? []
    let keys = Self.glideKeyUnits(typedUnits)
    if keys.count >= 2 && keys.count <= Self.maxKeys {
      e.keys = keys
    }

    // 1. Personal LM word bigram transition (prevWord -> text).
    if let prevWord = prevWord {
      let prevUnits = Array(prevWord.utf16)
      if Self.isLearnableUnits(prevUnits) {
        var pair = prevUnits
        pair.append(Self.pairSep)
        pair.append(contentsOf: units)
        Self.addCount(&bigrams, pair, weight, day, Self.maxBigrams)
      }
    }

    // 2. Productive subwords / morphemes and cluster frequencies from the word itself.
    learnDerivedFromWord(units, weight: 1, day: day)

    version += 1
    return true
  }

  private func learnDerivedFromWord(_ units: [UInt16], weight: Int, day: Int) {
    let aks = Self.splitAksharasUnits(units)
    let k = aks.count
    if k >= 3 {
      var tail2 = aks[k - 2]
      tail2.append(contentsOf: aks[k - 1])
      if Self.isLearnablePieceUnits(tail2) && tail2.count < units.count {
        Self.addCount(&morphemes, tail2, weight, day, Self.maxMorphemes)
      }
      var head2 = aks[0]
      head2.append(contentsOf: aks[1])
      if Self.isLearnablePieceUnits(head2) && head2.count < units.count {
        Self.addCount(&morphemes, head2, weight, day, Self.maxMorphemes)
      }
    }
    if k >= 4 {
      var tail3 = aks[k - 3]
      tail3.append(contentsOf: aks[k - 2])
      tail3.append(contentsOf: aks[k - 1])
      if Self.isLearnablePieceUnits(tail3) && tail3.count <= 10 && tail3.count < units.count {
        Self.addCount(&morphemes, tail3, weight, day, Self.maxMorphemes)
      }
    }
    let cls = Self.extractClustersUnits(units)
    for i in 0..<cls.count {
      Self.addCount(&clusters, cls[i], weight, day, Self.maxClusters)
    }
  }

  /// Learns an explicitly attached subword/morpheme continuation (`chunk` joined onto
  /// `leftContext`) and its cluster frequencies.
  @discardableResult
  func learnChunk(_ leftContext: String?, chunk: String?, weight: Int, day: Int) -> Bool {
    let chunkUnits = chunk.map { Array($0.utf16) } ?? []
    if !Self.isLearnablePieceUnits(chunkUnits) || weight <= 0 {
      return false
    }
    Self.addCount(&morphemes, chunkUnits, weight, day, Self.maxMorphemes)
    if let leftContext = leftContext {
      let leftUnits = Array(leftContext.utf16)
      if leftUnits.count >= 2 && leftUnits.count <= 24 && Self.allGlideCharsUnits(leftUnits) {
        var pair = leftUnits
        pair.append(Self.pairSep)
        pair.append(contentsOf: chunkUnits)
        Self.addCount(&bigrams, pair, weight, day, Self.maxBigrams)
      }
    }
    let cls = Self.extractClustersUnits(chunkUnits)
    for i in 0..<cls.count {
      Self.addCount(&clusters, cls[i], 1, day, Self.maxClusters)
    }
    version += 1
    return true
  }

  private static func addCount(
    _ map: inout [[UInt16]: CountEntry], _ key: [UInt16], _ weight: Int, _ day: Int, _ maxSize: Int
  ) {
    let ce: CountEntry
    if let existing = map[key] {
      ce = existing
    } else {
      if map.count >= maxSize {
        evictCounts(&map)
      }
      ce = CountEntry(key)
      map[key] = ce
    }
    ce.count = min(Self.maxCount, ce.count + weight)
    ce.day = day
  }

  func containsWord(_ text: String?) -> Bool {
    guard let text else { return false }
    return entries[Array(text.utf16)] != nil
  }

  /// Returns a snapshot of every learned word entry without exposing internal mutable state.
  func listWords() -> [WordRecord] {
    var out: [WordRecord] = []
    out.reserveCapacity(entries.count)
    for e in entries.values {
      out.append(
        WordRecord(
          text: String(decoding: e.text, as: UTF16.self),
          keys: String(decoding: e.keys, as: UTF8.self),
          count: e.count,
          day: e.day
        )
      )
    }
    return out
  }

  /// Adds or updates one word from the editor or TSV import. Returns `1` when inserted, `0` when
  /// an existing entry was updated, `-2` when already identical, or `-1` when rejected as invalid.
  @discardableResult
  func mergeWord(_ text: String?, typedKeys: String?, count: Int, day: Int) -> Int {
    let units = text.map { Array($0.utf16) } ?? []
    if !Self.isLearnableUnits(units) {
      return -1
    }
    let clamped = max(1, min(Self.maxCount, count))
    var keys = Self.glideKeyUnits(typedKeys.map { Array($0.utf16) } ?? [])
    if keys.count < 2 || keys.count > Self.maxKeys {
      keys = []
    }
    guard let e = entries[units] else {
      if entries.count >= Self.maxWords {
        evictEntries()
      }
      let added = Entry(units)
      added.keys = keys
      added.count = clamped
      added.day = max(0, day)
      entries[units] = added
      learnDerivedFromWord(units, weight: 1, day: added.day)
      version += 1
      return 1
    }
    let nextCount = max(e.count, clamped)
    let nextKeys = !keys.isEmpty ? keys : e.keys
    if nextCount == e.count && nextKeys == e.keys {
      return -2
    }
    e.count = nextCount
    e.keys = nextKeys
    if day > e.day {
      e.day = day
    }
    version += 1
    return 0
  }

  /// Replaces an existing learned word (or edits its keys in place), preserving its use count.
  /// Returns `false` if `newText` is invalid.
  @discardableResult
  func replaceWord(_ oldText: String?, newText: String?, typedKeys: String?, day: Int) -> Bool {
    let newUnits = newText.map { Array($0.utf16) } ?? []
    if !Self.isLearnableUnits(newUnits) {
      return false
    }
    let oldUnits = oldText.map { Array($0.utf16) }
    let old = oldUnits.flatMap { entries[$0] }
    let keepCount = old?.count ?? 1
    var keys = Self.glideKeyUnits(typedKeys.map { Array($0.utf16) } ?? [])
    if keys.count < 2 || keys.count > Self.maxKeys {
      keys = []
    }
    if oldUnits == newUnits, let old = old {
      if old.keys == keys {
        return true
      }
      old.keys = keys
      old.day = max(old.day, day)
      version += 1
      return true
    }
    if let oldText = oldText {
      _ = forget(oldText)
    }
    let target: Entry
    if let existing = entries[newUnits] {
      target = existing
    } else {
      if entries.count >= Self.maxWords {
        evictEntries()
      }
      target = Entry(newUnits)
      entries[newUnits] = target
      learnDerivedFromWord(newUnits, weight: 1, day: max(0, day))
    }
    target.count = min(Self.maxCount, max(target.count, keepCount))
    target.keys = keys
    target.day = max(target.day, max(0, day))
    version += 1
    return true
  }

  /// Removes `text` from learned words and prunes any bigram pair referencing it.
  @discardableResult
  func forget(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else {
      return false
    }
    let units = Array(text.utf16)
    var removed = entries.removeValue(forKey: units) != nil
    if !bigrams.isEmpty {
      var toRemove: [[UInt16]] = []
      for key in bigrams.keys {
        let sep = Self.indexOf(key, Self.pairSep, 0)
        if sep > 0 {
          let matchesLeft = sep == units.count && Self.matchesSlice(key, offset: 0, units: units)
          let matchesRight =
            (key.count - (sep + 1) == units.count)
            && Self.matchesSlice(key, offset: sep + 1, units: units)
          if matchesLeft || matchesRight {
            toRemove.append(key)
          }
        }
      }
      for key in toRemove {
        bigrams.removeValue(forKey: key)
        removed = true
      }
    }
    if removed {
      version += 1
    }
    return removed
  }

  private static func matchesSlice(_ haystack: [UInt16], offset: Int, units: [UInt16]) -> Bool {
    if offset < 0 || offset + units.count > haystack.count { return false }
    for i in 0..<units.count {
      if haystack[offset + i] != units[i] { return false }
    }
    return true
  }

  func clear() {
    if !isEmpty {
      entries.removeAll()
      bigrams.removeAll()
      morphemes.removeAll()
      clusters.removeAll()
      version += 1
    }
  }

  /// Drops the tenth of the words used least and longest ago.
  private func evictEntries() {
    var all = Array(entries.values)
    all.sort { (a: Entry, b: Entry) -> Bool in
      return Self.leastUsedFirst(a, b)
    }
    let drop = min(all.count, max(1, all.count / 10))
    for i in 0..<drop {
      entries.removeValue(forKey: all[i].text)
    }
  }

  private static func evictCounts(_ map: inout [[UInt16]: CountEntry]) {
    var all = Array(map.values)
    all.sort { (a: CountEntry, b: CountEntry) -> Bool in
      return Self.leastUsedCountFirst(a, b)
    }
    let drop = min(all.count, max(1, all.count / 10))
    for i in 0..<drop {
      map.removeValue(forKey: all[i].key)
    }
  }

  private static func leastUsedFirst(_ a: Entry, _ b: Entry) -> Bool {
    if a.count != b.count { return a.count < b.count }
    if a.day != b.day { return a.day < b.day }
    return Self.compareText(a.text, b.text) < 0
  }

  private static func leastUsedCountFirst(_ a: CountEntry, _ b: CountEntry) -> Bool {
    if a.count != b.count { return a.count < b.count }
    if a.day != b.day { return a.day < b.day }
    return Self.compareText(a.key, b.key) < 0
  }

  func snapshot() -> Snapshot {
    if isEmpty {
      return Snapshot.empty
    }
    let words = Self.sortedKeys(entries.keys)
    var cost = [Int](repeating: 0, count: words.count)
    var keys = [[UInt8]?](repeating: nil, count: words.count)
    for i in 0..<words.count {
      guard let e = entries[words[i]] else { continue }
      cost[i] = Self.costOfCount(e.count)
      if e.keys.count >= 2 {
        var k = [UInt8](repeating: 0, count: e.keys.count)
        for j in 0..<k.count {
          k[j] = e.keys[j] &- 97
        }
        keys[i] = k
      }
    }

    let bgKeys = Self.sortedKeys(bigrams.keys)
    var bgBonus = [Int](repeating: 0, count: bgKeys.count)
    for i in 0..<bgKeys.count {
      if let ce = bigrams[bgKeys[i]] {
        bgBonus[i] = Self.bigramBonusOfCount(ce.count)
      }
    }

    let morphKeys = Self.sortedKeys(morphemes.keys)
    var morphBonus = [Int](repeating: 0, count: morphKeys.count)
    for i in 0..<morphKeys.count {
      if let ce = morphemes[morphKeys[i]] {
        morphBonus[i] = Self.morphemeBonusOfCount(ce.count)
      }
    }

    let clKeys = Self.sortedKeys(clusters.keys)
    var clBonus = [Int](repeating: 0, count: clKeys.count)
    for i in 0..<clKeys.count {
      if let ce = clusters[clKeys[i]] {
        clBonus[i] = Self.clusterBonusOfCount(ce.count)
      }
    }

    return Snapshot(
      words: words, cost: cost, keys: keys,
      bigramKeys: bgKeys, bigramBonus: bgBonus,
      morphemes: morphKeys, morphemeBonus: morphBonus,
      clusters: clKeys, clusterBonus: clBonus
    )
  }

  /// VMP2 format: tagged lines, sorted within each section.
  func serialize() -> String {
    let words = Self.sortedKeys(entries.keys)
    let bgKeys = Self.sortedKeys(bigrams.keys)
    let morphKeys = Self.sortedKeys(morphemes.keys)
    let clKeys = Self.sortedKeys(clusters.keys)

    var sb: [UInt16] = []
    sb.reserveCapacity(32 + (words.count + bgKeys.count + morphKeys.count + clKeys.count) * 24)
    sb.append(contentsOf: Self.headerV2)
    sb.append(10)
    for i in 0..<words.count {
      guard let e = entries[words[i]] else { continue }
      sb.append(87) // 'W'
      sb.append(9)
      sb.append(contentsOf: e.text)
      sb.append(9)
      for j in 0..<e.keys.count {
        sb.append(UInt16(e.keys[j]))
      }
      sb.append(9)
      sb.append(contentsOf: Array(String(e.count).utf16))
      sb.append(9)
      sb.append(contentsOf: Array(String(e.day).utf16))
      sb.append(10)
    }
    for i in 0..<bgKeys.count {
      guard let ce = bigrams[bgKeys[i]] else { continue }
      let sep = Self.indexOf(ce.key, Self.pairSep, 0)
      if sep <= 0 { continue }
      sb.append(66) // 'B'
      sb.append(9)
      sb.append(contentsOf: ce.key[0..<sep])
      sb.append(9)
      sb.append(contentsOf: ce.key[(sep + 1)..<ce.key.count])
      sb.append(9)
      sb.append(contentsOf: Array(String(ce.count).utf16))
      sb.append(9)
      sb.append(contentsOf: Array(String(ce.day).utf16))
      sb.append(10)
    }
    for i in 0..<morphKeys.count {
      guard let ce = morphemes[morphKeys[i]] else { continue }
      sb.append(77) // 'M'
      sb.append(9)
      sb.append(contentsOf: ce.key)
      sb.append(9)
      sb.append(contentsOf: Array(String(ce.count).utf16))
      sb.append(9)
      sb.append(contentsOf: Array(String(ce.day).utf16))
      sb.append(10)
    }
    for i in 0..<clKeys.count {
      guard let ce = clusters[clKeys[i]] else { continue }
      sb.append(67) // 'C'
      sb.append(9)
      sb.append(contentsOf: ce.key)
      sb.append(9)
      sb.append(contentsOf: Array(String(ce.count).utf16))
      sb.append(9)
      sb.append(contentsOf: Array(String(ce.day).utf16))
      sb.append(10)
    }
    return String(decoding: sb, as: UTF16.self)
  }

  /// Reads VMP2 or legacy VMP1; lines that make no sense are skipped.
  static func parse(_ data: String?) -> GlidePersonal {
    let p = GlidePersonal()
    guard let text = data else { return p }
    let d = Array(text.utf16)
    let v2 = Self.startsWith(d, Self.headerV2)
    let v1 = !v2 && Self.startsWith(d, Self.headerV1)
    if !v1 && !v2 { return p }
    var pos = Self.indexOf(d, 10, 0) + 1
    while pos > 0 && pos < d.count {
      var end = Self.indexOf(d, 10, pos)
      if end < 0 { end = d.count }
      let line = Array(d[pos..<end])
      pos = end + 1
      if v1 {
        if let added = parseWordFields(p, line, start: 0) {
          p.learnDerivedFromWord(added.text, weight: 1, day: added.day)
        }
        continue
      }
      if line.count < 3 || line[1] != 9 { continue }
      let tag = line[0]
      if tag == 87 { // 'W'
        _ = parseWordFields(p, line, start: 2)
      } else if tag == 66 { // 'B'
        if p.bigrams.count >= Self.maxBigrams { continue }
        let t1 = Self.indexOf(line, 9, 2)
        let t2 = t1 < 0 ? -1 : Self.indexOf(line, 9, t1 + 1)
        let t3 = t2 < 0 ? -1 : Self.indexOf(line, 9, t2 + 1)
        if t3 < 0 { continue }
        let prev = Array(line[2..<t1])
        let next = Array(line[(t1 + 1)..<t2])
        let count = Self.parseInt(Array(line[(t2 + 1)..<t3]))
        let day = Self.parseInt(Array(line[(t3 + 1)..<line.count]))
        if prev.count < 2 || prev.count > 24 || next.count < 2 || next.count > 24
          || count <= 0 || day < 0
          || !Self.allGlideCharsUnits(prev) || !Self.allGlideCharsUnits(next)
        {
          continue
        }
        var pair = prev
        pair.append(Self.pairSep)
        pair.append(contentsOf: next)
        let ce = CountEntry(pair)
        ce.count = min(Self.maxCount, count)
        ce.day = day
        p.bigrams[pair] = ce
      } else if tag == 77 { // 'M'
        if p.morphemes.count >= Self.maxMorphemes { continue }
        let t1 = Self.indexOf(line, 9, 2)
        let t2 = t1 < 0 ? -1 : Self.indexOf(line, 9, t1 + 1)
        if t2 < 0 { continue }
        let piece = Array(line[2..<t1])
        let count = Self.parseInt(Array(line[(t1 + 1)..<t2]))
        let day = Self.parseInt(Array(line[(t2 + 1)..<line.count]))
        if !Self.isLearnablePieceUnits(piece) || count <= 0 || day < 0 { continue }
        let ce = CountEntry(piece)
        ce.count = min(Self.maxCount, count)
        ce.day = day
        p.morphemes[piece] = ce
      } else if tag == 67 { // 'C'
        if p.clusters.count >= Self.maxClusters { continue }
        let t1 = Self.indexOf(line, 9, 2)
        let t2 = t1 < 0 ? -1 : Self.indexOf(line, 9, t1 + 1)
        if t2 < 0 { continue }
        let cl = Array(line[2..<t1])
        let count = Self.parseInt(Array(line[(t1 + 1)..<t2]))
        let day = Self.parseInt(Array(line[(t2 + 1)..<line.count]))
        if !Self.isLearnableClusterUnits(cl) || count <= 0 || day < 0 { continue }
        let ce = CountEntry(cl)
        ce.count = min(Self.maxCount, count)
        ce.day = day
        p.clusters[cl] = ce
      }
    }
    return p
  }

  private static func allGlideCharsUnits(_ s: [UInt16]) -> Bool {
    if s.isEmpty { return false }
    for i in 0..<s.count {
      if !Self.isGlideChar(s[i]) { return false }
    }
    return true
  }

  private static func parseWordFields(_ p: GlidePersonal, _ line: [UInt16], start: Int) -> Entry? {
    if p.entries.count >= Self.maxWords { return nil }
    let t1 = Self.indexOf(line, 9, start)
    let t2 = t1 < 0 ? -1 : Self.indexOf(line, 9, t1 + 1)
    let t3 = t2 < 0 ? -1 : Self.indexOf(line, 9, t2 + 1)
    if t3 < 0 { return nil }
    let word = Array(line[start..<t1])
    let keys = Self.glideKeyUnits(Array(line[(t1 + 1)..<t2]))
    let count = Self.parseInt(Array(line[(t2 + 1)..<t3]))
    let day = Self.parseInt(Array(line[(t3 + 1)..<line.count]))
    if !Self.isLearnableUnits(word) || count <= 0 || day < 0 { return nil }
    let e = Entry(word)
    e.count = min(Self.maxCount, count)
    e.day = day
    if keys.count >= 2 && keys.count <= Self.maxKeys {
      e.keys = keys
    }
    p.entries[word] = e
    return e
  }

  /// A non-negative whole number, or -1.
  private static func parseInt(_ s: [UInt16]) -> Int {
    let n = s.count
    if n == 0 || n > 9 { return -1 }
    var v = 0
    for i in 0..<n {
      let c = s[i]
      if c < 48 || c > 57 { return -1 }
      v = v * 10 + Int(c - 48)
    }
    return v
  }

  // ---------------------------------------------------------------------------------------------
  // What Java does implicitly: String ordering and searching
  // ---------------------------------------------------------------------------------------------

  private static func sortedKeys<C: Collection>(_ keys: C) -> [[UInt16]] where C.Element == [UInt16] {
    var out = Array(keys)
    out.sort { (a: [UInt16], b: [UInt16]) -> Bool in
      return Self.compareText(a, b) < 0
    }
    return out
  }

  /// Java's `Arrays.binarySearch` on sorted `[UInt16]` keys.
  static func binarySearch(_ arr: [[UInt16]], _ target: [UInt16]) -> Int {
    var lo = 0
    var hi = arr.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let c = Self.compareText(arr[mid], target)
      if c == 0 { return mid }
      if c < 0 { lo = mid + 1 } else { hi = mid - 1 }
    }
    return -1
  }

  /// Java's `String.compareTo`: UTF-16 code units compared as numbers, then length.
  static func compareText(_ a: [UInt16], _ b: [UInt16]) -> Int {
    let n = min(a.count, b.count)
    for i in 0..<n {
      if a[i] != b[i] {
        return a[i] < b[i] ? -1 : 1
      }
    }
    return a.count - b.count
  }

  private static func startsWith(_ text: [UInt16], _ start: [UInt16]) -> Bool {
    if text.count < start.count { return false }
    for i in 0..<start.count {
      if text[i] != start[i] { return false }
    }
    return true
  }

  private static func indexOf(_ text: [UInt16], _ ch: UInt16, _ from: Int) -> Int {
    var i = max(0, from)
    while i < text.count {
      if text[i] == ch { return i }
      i += 1
    }
    return -1
  }
}
