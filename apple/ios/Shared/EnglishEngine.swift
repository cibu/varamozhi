import Foundation

/// Pure-Swift English language engine for bilingual typing: prefix auto-complete, SymSpell
/// delete-1, repeat-collapse, and phonetic/orthographic skeleton spell correction (with QWERTY
/// spatial distance), contraction peer lookup, bigram next-word prediction and disambiguation,
/// loanword/pronunciation/abbreviation resource loading, and safe sentence-start capitalization.
///
/// The usual words (`english_common_words.txt` and the loanwords) are kept apart from the long
/// list (`english_spell_words.txt`): words of the long list can be glided, and slips are corrected
/// to them, but none is suggested out of the blue. Each list uses sorted packed 64-bit primitive
/// tables (`(hash45 << 18) | freqRank`) and compact flat arrays to keep iOS Keyboard Extension RAM
/// well inside Jetsam limits.
final class EnglishEngine: EnglishEndingsLists {
  /// Sentinel matching `FormChooser.NONE`.
  static let noneCost: Int = 1 << 20
  /// Maximum key length matching `GlideDecoder.MAX_KEY_LEN`.
  static let maxKeyLen: Int = 28
  /// Frequency score of the commonest word, `the`, in `english_common_words.txt`.
  static let englishTopF: Int = 222
  /// Score assumed for a curated loanword that `english_common_words.txt` does not list (`apk`).
  static let englishCuratedF: Int = 120

  /// Everyday English SMS / chat shorthand kept Latin in English and neutral runs.
  static let smsShorthand: [String] = [
    "ur", "tmrw", "gud", "mrng", "pls", "thx", "ty", "brb", "idk", "imo", "tbh", "fyi",
    "msg", "pic", "pics", "bro", "sis", "okie", "yep", "nope", "gonna", "wanna", "kinda",
    "dunno", "omg", "lol", "lmao", "asap", "btw", "nvm", "rn", "gn", "gm", "tc", "wdym",
  ]

  private static let maxDeleteBucket = 8
  private static let maxSkelBucket = 6
  private static let maxOrthBucket = 12
  private static let maxIndexedLen = 24
  private static let idBits = 18
  private static let idMask = (1 << 18) - 1
  private static let spellIdBit = 1 << 20
  private static let hash45Mask: UInt64 = (1 << 45) - 1
  private static let fnvOffset: UInt64 = 0xcbf29ce484222325
  private static let fnvPrime: UInt64 = 0x100000001b3

  // Default normalized QWERTY key centers matching GlideDecoder baseKeyX ({0.5, 1.0, 2.0}).
  private static let defaultKeyX: [Float] = {
    var xs = [Float](repeating: 0, count: 26)
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let offX: [Float] = [0.5, 1.0, 2.0]
    for r in 0..<rows.count {
      var col: Float = 0
      for b in rows[r].utf8 {
        xs[Int(b - 97)] = offX[r] + col
        col += 1
      }
    }
    return xs
  }()

  private static let defaultKeyY: [Float] = {
    var ys = [Float](repeating: 0, count: 26)
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    for r in 0..<rows.count {
      for b in rows[r].utf8 {
        ys[Int(b - 97)] = Float(r)
      }
    }
    return ys
  }()

  // Real English words whose bare letters match a common contraction (offered as peers, never
  // forced over the real word).
  private static let contractionPeers: [String: String] = [
    "its": "it's",
    "ill": "I'll",
    "were": "we're",
    "well": "we'll",
    "id": "I'd",
    "lets": "let's",
    "hell": "he'll",
    "shell": "she'll",
    "wed": "we'd",
    "shed": "she'd",
    "hed": "he'd",
    "wont": "won't",
    "cant": "can't",
  ]

  /// All that stands before the apostrophe in two-in-one contractions: `don't`, `we're`.
  private static let beforeApostrophe: Set<String> = [
    "don", "doesn", "didn", "isn", "aren", "wasn", "weren", "won", "wouldn", "couldn", "shouldn",
    "can", "hasn", "haven", "hadn", "mustn", "needn", "mightn", "ain", "i", "you", "he", "she",
    "it", "we", "they", "that", "this", "there", "here", "who", "what", "where", "when", "how",
    "why", "let", "y", "ma", "o",
  ]

  /// Flat CSR storage for static English bigrams (avoids thousands of per-key heap arrays).
  private struct BigramStore {
    static let empty = BigramStore(
      prevs: [],
      starts: [0],
      nextDisplay: [],
      nextLower: [],
      bonus16: []
    )

    let prevs: [String]
    let starts: [Int32]
    let nextDisplay: [String]
    let nextLower: [String]
    let bonus16: [UInt8]

    func range(for prevLower: String) -> Range<Int>? {
      guard !prevs.isEmpty else { return nil }
      let idx = EnglishPersonal.binarySearch(prevs, prevLower)
      guard idx >= 0 else { return nil }
      return Int(starts[idx])..<Int(starts[idx + 1])
    }
  }

  /// One spell-correction or prefix-completion candidate with ranking and auto-correct flags.
  struct Suggestion: Equatable {
    let word: String
    let prior16: Int
    let editCost16: Int
    let safeAutoInEnglish: Bool
    let safeAutoNeutral: Bool

    var score: Int {
      prior16 + editCost16
    }
  }

  /// Compact immutable word tier indexed alphabetically for exact/prefix search and via sorted
  /// packed `(hash45 << 18) | freqRank` primitive arrays for delete-1, repeat-collapse, and
  /// orthographic/phonetic lookup.
  final class WordIndex {
    static let empty = WordIndex(
      lowers: [],
      displays: [],
      priors: [],
      rankToId: [],
      deleteEntries: [],
      skelEntries: [],
      orthEntries: [],
      bareToContraction: [:]
    )

    let lowers: [String]
    let displays: [String]
    let priors: [Int32]
    let rankToId: [Int32]
    let deleteEntries: [UInt64]
    let skelEntries: [UInt64]
    let orthEntries: [UInt64]
    let bareToContraction: [String: String]
    /// What the commonest word of the list costs.
    let leastPrior: Int

    init(
      lowers: [String],
      displays: [String],
      priors: [Int32],
      rankToId: [Int32],
      deleteEntries: [UInt64],
      skelEntries: [UInt64],
      orthEntries: [UInt64],
      bareToContraction: [String: String]
    ) {
      self.lowers = lowers
      self.displays = displays
      self.priors = priors
      self.rankToId = rankToId
      self.deleteEntries = deleteEntries
      self.skelEntries = skelEntries
      self.orthEntries = orthEntries
      self.bareToContraction = bareToContraction
      self.leastPrior = rankToId.isEmpty ? 0 : Int(priors[Int(rankToId[0])])
    }

    func indexOf(_ lower: String) -> Int {
      lowers.isEmpty ? -1 : EnglishPersonal.binarySearch(lowers, lower)
    }

    func hasPrefix(_ prefixLower: String) -> Bool {
      if lowers.isEmpty {
        return false
      }
      let i = EnglishPersonal.binarySearch(lowers, prefixLower)
      if i >= 0 {
        return true
      }
      let ins = -i - 1
      return ins < lowers.count && EnglishEngine.hasAsciiPrefix(lowers[ins], prefixLower)
    }

    func collect(table: [UInt64], hash45: UInt64, cap: Int, idTag: Int, into out: inout Set<Int>) {
      if table.isEmpty {
        return
      }
      let target = hash45 << EnglishEngine.idBits
      var lo = 0
      var hi = table.count
      while lo < hi {
        let mid = (lo + hi) >> 1
        if table[mid] < target {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      var pos = lo
      var taken = 0
      while pos < table.count && (table[pos] >> EnglishEngine.idBits) == hash45 && taken < cap {
        let rank = Int(table[pos] & UInt64(EnglishEngine.idMask))
        out.insert(Int(rankToId[rank]) | idTag)
        taken += 1
        pos += 1
      }
    }

    static func build(
      lowers: [String],
      displays: [String],
      priors: [Int],
      collectContractions: Bool
    ) -> WordIndex {
      let n = min(lowers.count, EnglishEngine.idMask)
      if n == 0 {
        return .empty
      }
      var order = [Int](0..<n)
      order.sort { EnglishPersonal.compareCodeUnits(lowers[$0], lowers[$1]) < 0 }

      var sLow = [String]()
      sLow.reserveCapacity(n)
      var sDisp = [String]()
      sDisp.reserveCapacity(n)
      var sPri = [Int32](repeating: 0, count: n)
      var delTotal = 0

      for i in 0..<n {
        let src = order[i]
        let w = lowers[src]
        sLow.append(w)
        sDisp.append(displays[src])
        sPri[i] = Int32(priors[src])
        let bytes = Array(w.utf8)
        let wLen = bytes.count
        if wLen >= 3 && wLen <= EnglishEngine.maxIndexedLen && !bytes.contains(39) {
          for j in 0..<wLen {
            if j == 0 || bytes[j] != bytes[j - 1] {
              delTotal += 1
            }
          }
        }
      }

      var byFreqPacked = [Int64](repeating: 0, count: n)
      for i in 0..<n {
        byFreqPacked[i] = (Int64(sPri[i]) << 32) | Int64(UInt32(i))
      }
      byFreqPacked.sort()

      var rankToId = [Int32](repeating: 0, count: n)
      var delArr = [UInt64]()
      delArr.reserveCapacity(delTotal)
      var skelArr = [UInt64]()
      skelArr.reserveCapacity(n / 3)
      var orthArr = [UInt64]()
      orthArr.reserveCapacity(n)
      var bareMap = [String: String]()
      if collectContractions {
        bareMap.reserveCapacity(128)
      }
      var scratch = [UInt8]()
      scratch.reserveCapacity(32)

      for rank in 0..<n {
        let id = Int(UInt32(truncatingIfNeeded: byFreqPacked[rank]))
        rankToId[rank] = Int32(id)
        let w = sLow[id]
        let bytes = Array(w.utf8)
        let wLen = bytes.count
        if bytes.contains(39) { // '\''
          if collectContractions {
            let bareBytes = bytes.filter { $0 != 39 }
            if bareBytes.count >= 2 {
              let bare = String(decoding: bareBytes, as: UTF8.self)
              if EnglishPersonal.binarySearch(sLow, bare) < 0 && bareMap[bare] == nil {
                bareMap[bare] = sDisp[id]
              }
            }
          }
          continue
        }
        if wLen < 3 || wLen > EnglishEngine.maxIndexedLen {
          continue
        }
        let rankBits = UInt64(rank)
        EnglishEngine.collapseRepeatsBytes(bytes, into: &scratch)
        if scratch.count < wLen && scratch.count >= 2 {
          skelArr.append((EnglishEngine.hash45Bytes(scratch) << EnglishEngine.idBits) | rankBits)
        }
        for j in 0..<wLen {
          if j == 0 || bytes[j] != bytes[j - 1] {
            delArr.append((EnglishEngine.hash45SkipBytes(bytes, skip: j) << EnglishEngine.idBits) | rankBits)
          }
        }
        if wLen >= 5 {
          EnglishEngine.orthKeyBytes(bytes, into: &scratch)
          if scratch.count >= 4 {
            orthArr.append((EnglishEngine.hash45Bytes(scratch) << EnglishEngine.idBits) | rankBits)
          }
        }
      }

      delArr.sort()
      skelArr.sort()
      orthArr.sort()
      return WordIndex(
        lowers: sLow,
        displays: sDisp,
        priors: sPri,
        rankToId: rankToId,
        deleteEntries: delArr,
        skelEntries: skelArr,
        orthEntries: orthArr,
        bareToContraction: bareMap
      )
    }
  }

  private let lock = NSLock()
  private var _coreIndex: WordIndex = .empty
  private var _spellIndex: WordIndex = .empty
  private var _lazySpellLoader: (() -> Void)?
  private var _spellLoadStarted = false
  private var _spellLoaded = false
  private var _bigrams: BigramStore = .empty
  private var _quietWords: [Int32] = []
  private var _personal: EnglishPersonal.Snapshot = .empty
  private var _keyX: [Float] = EnglishEngine.defaultKeyX
  private var _keyY: [Float] = EnglishEngine.defaultKeyY
  private var _letters: EnglishLetters?

  // Bundled curated loanword, pronunciation, and abbreviation resources.
  private var _hasCommonWords = false
  private var _curatedOnlyWords: Set<String> = []
  private var _loanwords: [String: [String]] = [:]
  private var _loanToEnglish: [String: String] = [:]
  private var _curatedLoanForms: Set<String> = []
  private var _rarityInMalayalam: [String: Int32] = [:]
  private var _pronunciations: [String: String] = [:]
  private var _abbreviations: [String: Int32] = [:]

  init() {}

  // MARK: - Cost / key utilities

  /// Cost of an English word with frequency score `f`: `the` (222) -> 0, `village` (155) -> 92.
  static func englishPrior(_ f: Int) -> Int {
    // 8 steps of f double the frequency, and a doubling is 16 ln 2 = 11 sixteenths of a nat.
    max(0, englishTopF - f) * 11 / 8
  }

  /// Collapsed lowercase ASCII glide keys (`0...25`), or empty if fewer than 2 or over `maxKeyLen`.
  static func keysOfEnglish(_ word: String) -> [UInt8] {
    var keys = [UInt8]()
    keys.reserveCapacity(word.utf8.count)
    for raw in word.utf8 {
      var c = raw
      if c >= 65 && c <= 90 {
        c += 32
      }
      if c < 97 || c > 122 {
        continue
      }
      let k = c - 97
      if keys.isEmpty || keys[keys.count - 1] != k {
        keys.append(k)
      }
    }
    if keys.count < 2 || keys.count > maxKeyLen {
      return []
    }
    return keys
  }

  // MARK: - Lifecycle & lazy spell loading

  func setLazySpellLoader(_ loader: (() -> Void)?) {
    lock.lock()
    _lazySpellLoader = loader
    lock.unlock()
  }

  var isSpellLoaded: Bool {
    lock.lock()
    let v = _spellLoaded
    lock.unlock()
    return v
  }

  var isReady: Bool {
    lock.lock()
    let v = !_coreIndex.lowers.isEmpty
    lock.unlock()
    return v
  }

  /// Loads the long word list unless that was done or is under way: it takes a fraction of a second
  /// on a phone, so the keyboard triggers it beforehand in the background while answering queries
  /// from the short list.
  func ensureSpellLoaded() {
    lock.lock()
    if _spellLoadStarted {
      lock.unlock()
      return
    }
    guard let loader = _lazySpellLoader else {
      lock.unlock()
      return
    }
    _spellLoadStarted = true
    lock.unlock()

    loader()

    lock.lock()
    _spellLoaded = true
    lock.unlock()
  }

  /// The long list in alphabetical order; empty until it is loaded.
  func longList() -> WordIndex {
    lock.lock()
    let s = _spellIndex
    lock.unlock()
    return s
  }

  /// The core list in alphabetical order.
  func coreList() -> WordIndex {
    lock.lock()
    let c = _coreIndex
    lock.unlock()
    return c
  }

  func setKeyPosition(_ idx: Int, x: Float, y: Float) {
    if idx < 0 || idx >= 26 {
      return
    }
    lock.lock()
    _keyX[idx] = x
    _keyY[idx] = y
    lock.unlock()
  }

  func setKeyPositions(xs: [Float], ys: [Float]) {
    if xs.count < 26 || ys.count < 26 {
      return
    }
    lock.lock()
    _keyX = Array(xs.prefix(26))
    _keyY = Array(ys.prefix(26))
    lock.unlock()
  }

  func setPersonal(_ snapshot: EnglishPersonal.Snapshot?) {
    lock.lock()
    _personal = snapshot ?? .empty
    lock.unlock()
  }

  func personal() -> EnglishPersonal.Snapshot {
    lock.lock()
    let p = _personal
    lock.unlock()
    return p
  }

  /// Returns a configured `EnglishEndings` backed by this engine's lists.
  func makeEndings() -> EnglishEndings {
    EnglishEndings(lists: self)
  }

  // MARK: - Direct Indexing API (matching EnglishEngine.java)

  /// Builds prefix, delete-1, repeat-collapse, and orthographic indexes for the core word list.
  func index(lowers: [String], displays: [String], priors: [Int]) {
    let built = WordIndex.build(
      lowers: lowers,
      displays: displays,
      priors: priors,
      collectContractions: true
    )
    lock.lock()
    _coreIndex = built
    lock.unlock()
  }

  /// Builds indexes for the extended spell-check-only vocabulary (never alters `contains`).
  func indexSpell(lowers: [String], displays: [String], priors: [Int]) {
    lock.lock()
    let coreLowers = _coreIndex.lowers
    lock.unlock()

    let seen = EnglishLetters()
    for w in coreLowers {
      seen.add(w)
    }
    for w in lowers {
      seen.add(w)
    }
    let built = WordIndex.build(
      lowers: lowers,
      displays: displays,
      priors: priors,
      collectContractions: false
    )
    lock.lock()
    _letters = seen
    _spellIndex = built
    _spellLoaded = true
    lock.unlock()
  }

  // MARK: - Bundled Resource Loaders (URL / Data / String / MappedFile)

  /// Convenience loader for all 7 bundled English resources from a directory URL.
  ///
  /// When `loadExtendedImmediately` is `false` (default), `english_spell_words.txt` and
  /// `english_quiet_words.bin` are wired as a lazy loader so cold start stays fast and lean.
  func loadBundledResources(fromDirectory dir: URL, loadExtendedImmediately: Bool = false) throws {
    let fm = FileManager.default
    let glideURL = dir.appendingPathComponent("english_glide_words.txt")
    if fm.fileExists(atPath: glideURL.path) {
      try loadGlideWords(contentsOf: glideURL)
    }
    let commonURL = dir.appendingPathComponent("english_common_words.txt")
    if fm.fileExists(atPath: commonURL.path) {
      try loadCommonWords(contentsOf: commonURL)
    }
    let bigramsURL = dir.appendingPathComponent("english_bigrams.tsv")
    if fm.fileExists(atPath: bigramsURL.path) {
      try loadBigrams(contentsOf: bigramsURL)
    }
    let pronURL = dir.appendingPathComponent("english_pronunciations.tsv")
    if fm.fileExists(atPath: pronURL.path) {
      try loadPronunciations(contentsOf: pronURL)
    }
    let abbrURL = dir.appendingPathComponent("abbreviations.txt")
    if fm.fileExists(atPath: abbrURL.path) {
      try loadAbbreviations(contentsOf: abbrURL)
    }
    let spellURL = dir.appendingPathComponent("english_spell_words.txt")
    let quietURL = dir.appendingPathComponent("english_quiet_words.bin")
    let loadExtended: () -> Void = { [weak self] in
      guard let self = self else { return }
      if fm.fileExists(atPath: spellURL.path) {
        try? self.loadSpellWords(contentsOf: spellURL)
      }
      if fm.fileExists(atPath: quietURL.path) {
        try? self.loadQuietWords(contentsOf: quietURL)
      }
    }
    if loadExtendedImmediately {
      loadExtended()
    } else {
      setLazySpellLoader(loadExtended)
    }
  }

  /// Convenience loader for all 7 bundled English resources from an app/extension `Bundle`.
  func loadBundledResources(
    from bundle: Bundle = .main,
    subdirectory: String? = nil,
    loadExtendedImmediately: Bool = false
  ) throws {
    if let url = bundle.url(forResource: "english_glide_words", withExtension: "txt", subdirectory: subdirectory) {
      try loadGlideWords(contentsOf: url)
    }
    if let url = bundle.url(forResource: "english_common_words", withExtension: "txt", subdirectory: subdirectory) {
      try loadCommonWords(contentsOf: url)
    }
    if let url = bundle.url(forResource: "english_bigrams", withExtension: "tsv", subdirectory: subdirectory) {
      try loadBigrams(contentsOf: url)
    }
    if let url = bundle.url(forResource: "english_pronunciations", withExtension: "tsv", subdirectory: subdirectory) {
      try loadPronunciations(contentsOf: url)
    }
    if let url = bundle.url(forResource: "abbreviations", withExtension: "txt", subdirectory: subdirectory) {
      try loadAbbreviations(contentsOf: url)
    }
    let spellURL = bundle.url(forResource: "english_spell_words", withExtension: "txt", subdirectory: subdirectory)
    let quietURL = bundle.url(forResource: "english_quiet_words", withExtension: "bin", subdirectory: subdirectory)
    let loadExtended: () -> Void = { [weak self] in
      guard let self = self else { return }
      if let u = spellURL {
        try? self.loadSpellWords(contentsOf: u)
      }
      if let u = quietURL {
        try? self.loadQuietWords(contentsOf: u)
      }
    }
    if loadExtendedImmediately {
      loadExtended()
    } else {
      setLazySpellLoader(loadExtended)
    }
  }

  /// Loads `english_common_words.txt` (`word\tf` lines plus built-in SMS shorthand), merging with
  /// any previously loaded curated loanwords from `english_glide_words.txt`.
  func loadCommonWords(contentsOf url: URL) throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    loadCommonWords(text: text)
  }

  func loadCommonWords(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadCommonWords(text: text)
    }
  }

  func loadCommonWords(text: String) {
    var seen = Set<String>()
    seen.reserveCapacity(28_000)
    var lowers = [String]()
    lowers.reserveCapacity(28_000)
    var displays = [String]()
    displays.reserveCapacity(28_000)
    var priors = [Int]()
    priors.reserveCapacity(28_000)

    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { // '#'
        return
      }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else {
        return
      }
      let word = String(line[..<tab])
      guard let f = Self.parseTrimmedInt(line[line.utf8.index(after: tab)...]) else {
        return
      }
      guard !Self.keysOfEnglish(word).isEmpty else {
        return
      }
      let lower = Self.asciiLower(word)
      if seen.insert(lower).inserted {
        lowers.append(lower)
        displays.append(word)
        priors.append(Self.englishPrior(f))
      }
    }

    let shorthandPrior = Self.englishPrior(172)
    for sh in Self.smsShorthand {
      if !Self.keysOfEnglish(sh).isEmpty && seen.insert(sh).inserted {
        lowers.append(sh)
        displays.append(sh)
        priors.append(shorthandPrior)
      }
    }

    lock.lock()
    let loanKeys = Array(_loanwords.keys)
    lock.unlock()

    let curatedPrior = Self.englishPrior(Self.englishCuratedF)
    var curatedOnly = Set<String>()
    for en in loanKeys {
      if !Self.keysOfEnglish(en).isEmpty && seen.insert(en).inserted {
        lowers.append(en)
        displays.append(en)
        priors.append(curatedPrior)
        curatedOnly.insert(en)
      }
    }

    let built = WordIndex.build(
      lowers: lowers,
      displays: displays,
      priors: priors,
      collectContractions: true
    )
    lock.lock()
    _coreIndex = built
    _hasCommonWords = true
    _curatedOnlyWords = curatedOnly
    lock.unlock()
  }

  /// Loads `english_spell_words.txt` (`word\tf` extended vocabulary) into `spellIndex` and
  /// rebuilds `EnglishLetters` character trigram statistics.
  func loadSpellWords(contentsOf url: URL) throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    loadSpellWords(text: text)
  }

  func loadSpellWords(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadSpellWords(text: text)
    }
  }

  func loadSpellWords(text: String) {
    lock.lock()
    let core = _coreIndex
    lock.unlock()

    var lowers = [String]()
    lowers.reserveCapacity(52_000)
    var displays = [String]()
    displays.reserveCapacity(52_000)
    var priors = [Int]()
    priors.reserveCapacity(52_000)

    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { // '#'
        return
      }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else {
        return
      }
      let word = String(line[..<tab])
      guard let f = Self.parseTrimmedInt(line[line.utf8.index(after: tab)...]) else {
        return
      }
      let lower = Self.asciiLower(word)
      if core.indexOf(lower) >= 0 {
        return
      }
      lowers.append(lower)
      displays.append(word)
      priors.append(Self.englishPrior(f))
    }

    indexSpell(lowers: lowers, displays: displays, priors: priors)
  }

  /// Loads `english_glide_words.txt` (`dedupedKeys\tenglish\tml1[\tml2...]\trarity` loanwords).
  func loadGlideWords(contentsOf url: URL) throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    loadGlideWords(text: text)
  }

  func loadGlideWords(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadGlideWords(text: text)
    }
  }

  func loadGlideWords(text: String) {
    var exact = [String: [String]]()
    exact.reserveCapacity(2048)
    var reverse = [String: String]()
    reverse.reserveCapacity(2048)
    var loanForms = Set<String>()
    loanForms.reserveCapacity(4096)
    var rarity = [String: Int32]()
    rarity.reserveCapacity(2048)

    Self.forEachLine(in: text) { line in
      if line.isEmpty {
        return
      }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
      if parts.count < 3 {
        return
      }
      let en = Self.asciiLower(String(parts[1]))
      var end = parts.count
      if let lastFirst = parts[end - 1].utf8.first, lastFirst >= 48 && lastFirst <= 57 {
        end -= 1
        if let r = Self.parseTrimmedInt(parts[end]) {
          rarity[en] = Int32(r)
        }
      }
      guard end > 2 else {
        return
      }
      var mls = [String]()
      mls.reserveCapacity(end - 2)
      for i in 2..<end {
        let ml = String(parts[i])
        mls.append(ml)
        loanForms.insert(ml)
      }
      if exact[en] == nil {
        exact[en] = mls
        if en.utf16.count >= 3 {
          for ml in mls {
            if ml.isEmpty || EnglishEndings.isAcronym(ml) {
              continue
            }
            Self.addLoanReverse(&reverse, ml: ml, en: en)
          }
        }
      }
    }

    lock.lock()
    _loanwords = exact
    _loanToEnglish = reverse
    _curatedLoanForms = loanForms
    _rarityInMalayalam = rarity
    let hasCommon = _hasCommonWords
    let existingCore = _coreIndex
    lock.unlock()

    let curatedPrior = Self.englishPrior(Self.englishCuratedF)
    if !hasCommon {
      var lowers = [String]()
      var displays = [String]()
      var priors = [Int]()
      var curatedOnly = Set<String>()
      lowers.reserveCapacity(exact.count)
      displays.reserveCapacity(exact.count)
      priors.reserveCapacity(exact.count)
      for en in exact.keys {
        if !Self.keysOfEnglish(en).isEmpty {
          lowers.append(en)
          displays.append(en)
          priors.append(curatedPrior)
          curatedOnly.insert(en)
        }
      }
      let built = WordIndex.build(
        lowers: lowers,
        displays: displays,
        priors: priors,
        collectContractions: true
      )
      lock.lock()
      _coreIndex = built
      _curatedOnlyWords = curatedOnly
      lock.unlock()
    } else {
      // Merge any curated loanwords not already present in the loaded common word list.
      var missing = [String]()
      for en in exact.keys {
        if !Self.keysOfEnglish(en).isEmpty && existingCore.indexOf(en) < 0 {
          missing.append(en)
        }
      }
      if !missing.isEmpty {
        var lowers = existingCore.lowers
        var displays = existingCore.displays
        var priors = existingCore.priors.map { Int($0) }
        lowers.reserveCapacity(lowers.count + missing.count)
        displays.reserveCapacity(displays.count + missing.count)
        priors.reserveCapacity(priors.count + missing.count)
        var curatedOnly = Set<String>()
        for en in missing {
          lowers.append(en)
          displays.append(en)
          priors.append(curatedPrior)
          curatedOnly.insert(en)
        }
        let built = WordIndex.build(
          lowers: lowers,
          displays: displays,
          priors: priors,
          collectContractions: true
        )
        lock.lock()
        _coreIndex = built
        _curatedOnlyWords.formUnion(curatedOnly)
        lock.unlock()
      }
    }
  }

  /// Loads `english_pronunciations.tsv` (`word\tml`).
  func loadPronunciations(contentsOf url: URL) throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    loadPronunciations(text: text)
  }

  func loadPronunciations(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadPronunciations(text: text)
    }
  }

  func loadPronunciations(text: String) {
    var loaded = [String: String]()
    loaded.reserveCapacity(128)
    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { // '#'
        return
      }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else {
        return
      }
      let next = line.utf8.index(after: tab)
      guard next < line.endIndex else {
        return
      }
      loaded[String(line[..<tab])] = String(line[next...])
    }
    lock.lock()
    _pronunciations = loaded
    lock.unlock()
  }

  /// Loads `abbreviations.txt` (`abbr cost16`).
  func loadAbbreviations(contentsOf url: URL) throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    loadAbbreviations(text: text)
  }

  func loadAbbreviations(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadAbbreviations(text: text)
    }
  }

  func loadAbbreviations(text: String) {
    var loaded = [String: Int32]()
    loaded.reserveCapacity(1536)
    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 {
        return
      }
      guard let space = line.utf8.firstIndex(of: 32), space > line.startIndex else {
        return
      }
      let after = line.utf8.index(after: space)
      guard let cost = Self.parseTrimmedInt(line[after...]) else {
        return
      }
      loaded[String(line[..<space])] = Int32(cost)
    }
    lock.lock()
    _abbreviations = loaded
    lock.unlock()
  }

  /// Loads `english_bigrams.tsv` (`prev\tnext:bonus16,...`) into compact flat sorted CSR arrays.
  func loadBigrams(contentsOf url: URL) throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    loadBigrams(text: text)
  }

  func loadBigrams(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadBigrams(text: text)
    }
  }

  func loadBigrams(text: String) {
    var parsed = [String: [(disp: String, lower: String, bonus: UInt8)]]()
    parsed.reserveCapacity(9200)
    var totalPairs = 0

    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { // '#'
        return
      }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else {
        return
      }
      let restStart = line.utf8.index(after: tab)
      guard restStart < line.endIndex else {
        return
      }
      let prev = Self.asciiLower(String(line[..<tab]))
      let rest = line[restStart...]
      var entries = [(disp: String, lower: String, bonus: UInt8)]()

      var segStart = rest.startIndex
      while segStart < rest.endIndex {
        let segEnd = rest[segStart...].firstIndex(of: ",") ?? rest.endIndex
        let part = rest[segStart..<segEnd]
        segStart = segEnd < rest.endIndex ? rest.index(after: segEnd) : rest.endIndex

        if let col = part.lastIndex(of: ":"), col > part.startIndex {
          let afterCol = part.index(after: col)
          if afterCol < part.endIndex, let b = Self.parseTrimmedInt(part[afterCol...]), b > 0 {
            let nw = String(part[..<col])
            entries.append((nw, Self.asciiLower(nw), UInt8(min(32, b))))
          }
        }
      }
      if !entries.isEmpty {
        if let old = parsed[prev] {
          totalPairs -= old.count
        }
        parsed[prev] = entries
        totalPairs += entries.count
      }
    }

    var sortedPrevs = Array(parsed.keys)
    sortedPrevs.sort { EnglishPersonal.compareCodeUnits($0, $1) < 0 }

    var starts = [Int32]()
    starts.reserveCapacity(sortedPrevs.count + 1)
    var nextDisplay = [String]()
    nextDisplay.reserveCapacity(totalPairs)
    var nextLower = [String]()
    nextLower.reserveCapacity(totalPairs)
    var bonus16 = [UInt8]()
    bonus16.reserveCapacity(totalPairs)

    for prev in sortedPrevs {
      starts.append(Int32(nextDisplay.count))
      if let list = parsed[prev] {
        for item in list {
          nextDisplay.append(item.disp)
          nextLower.append(item.lower)
          bonus16.append(item.bonus)
        }
      }
    }
    starts.append(Int32(nextDisplay.count))

    let store = BigramStore(
      prevs: sortedPrevs,
      starts: starts,
      nextDisplay: nextDisplay,
      nextLower: nextLower,
      bonus16: bonus16
    )
    lock.lock()
    _bigrams = store
    lock.unlock()
  }

  /// Loads `english_quiet_words.bin` (`VQW1`) via `MappedFile` / `BinaryCursor`: real English
  /// words that must not be corrected into others although they are never suggested.
  func loadQuietWords(contentsOf url: URL) throws {
    let file = try MappedFile(contentsOf: url)
    try loadQuietWords(from: file)
  }

  func loadQuietWords(data: Data) throws {
    let file = MappedFile(data: data)
    try loadQuietWords(from: file)
  }

  func loadQuietWords(from file: MappedFile) throws {
    var cursor = BinaryCursor(file: file)
    guard cursor.remaining >= 8,
      try cursor.readU8() == 0x56, // 'V'
      try cursor.readU8() == 0x51, // 'Q'
      try cursor.readU8() == 0x57, // 'W'
      try cursor.readU8() == 0x31  // '1'
    else {
      throw BinaryCursor.ReadError.invalidFormat("Not a VQW1 quiet words list")
    }
    let count = Int(try cursor.readI32())
    guard count >= 0 else {
      throw BinaryCursor.ReadError.invalidFormat("Negative quiet words count")
    }
    var marks = [Int32](repeating: 0, count: count)
    var last: Int32 = 0
    for i in 0..<count {
      var shift: Int32 = 0
      var b: UInt8
      repeat {
        if shift >= 32 {
          throw BinaryCursor.ReadError.invalidFormat("Corrupt varint in quiet words list")
        }
        b = try cursor.readU8()
        last &+= Int32(b & 0x7F) << shift
        shift += 7
      } while b >= 0x80
      marks[i] = last
    }
    lock.lock()
    _quietWords = marks
    lock.unlock()
  }

  // MARK: - Quiet words & letter model

  /// 24-bit FNV-1a fingerprint matching `EnglishEngine.fingerprint` and `write_quiet_words`.
  static func fingerprint(_ lower: String) -> Int32 {
    var h: UInt32 = 0x811C_9DC5
    for u in lower.utf16 {
      h = (h ^ UInt32(u)) &* 0x0100_0193
    }
    return Int32((h >> 24) ^ (h & 0x00FF_FFFF))
  }

  /// True for a real word that is never suggested (`jam`, `hay`, `pregnancy`).
  func isQuietWord(_ lower: String) -> Bool {
    ensureSpellLoaded()
    lock.lock()
    let marks = _quietWords
    lock.unlock()
    if marks.isEmpty {
      return false
    }
    let target = Self.fingerprint(lower)
    var lo = 0
    var hi = marks.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let v = marks[mid]
      if v == target {
        return true
      }
      if v < target {
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    return false
  }

  /// How unlike English the letters of a word look, in nats.
  func lettersCost(_ lower: String) -> Float {
    ensureSpellLoaded()
    lock.lock()
    let seen = _letters
    lock.unlock()
    if let seen = seen {
      return seen.cost(lower)
    }
    return 2.6 * Float(lower.utf16.count + 1)
  }

  // MARK: - Loanword / pronunciation / abbreviation queries & EnglishEndingsLists

  func cost(_ word: String) -> Int {
    let lower = Self.asciiLower(word)
    lock.lock()
    let core = _coreIndex
    lock.unlock()
    let id = core.indexOf(lower)
    return id >= 0 ? Int(core.priors[id]) : Self.noneCost
  }

  func isCommon(_ word: String) -> Bool {
    let lower = Self.asciiLower(word)
    lock.lock()
    let core = _coreIndex
    let curatedOnly = _curatedOnlyWords
    lock.unlock()
    return core.indexOf(lower) >= 0 && !curatedOnly.contains(lower)
  }

  func isBorrowed(_ word: String) -> Bool {
    let lower = Self.asciiLower(word)
    lock.lock()
    let found = _loanwords[lower] != nil
    lock.unlock()
    return found
  }

  func inMalayalam(_ word: String) -> [String]? {
    let lower = Self.asciiLower(word)
    lock.lock()
    let forms = _loanwords[lower]
    lock.unlock()
    return forms
  }

  func pronounced(_ word: String) -> String? {
    let lower = Self.asciiLower(word)
    lock.lock()
    let p = _pronunciations[lower]
    lock.unlock()
    return p
  }

  func englishForLoan(_ malayalamWord: String) -> String? {
    lock.lock()
    let en = _loanToEnglish[malayalamWord]
    lock.unlock()
    return en
  }

  func isCuratedLoanForm(_ malayalamWord: String) -> Bool {
    lock.lock()
    let ok = _curatedLoanForms.contains(malayalamWord)
    lock.unlock()
    return ok
  }

  func rarityInMalayalam(_ englishWord: String) -> Int? {
    let lower = Self.asciiLower(englishWord)
    lock.lock()
    let r = _rarityInMalayalam[lower]
    lock.unlock()
    return r.map { Int($0) }
  }

  func abbreviationCost(_ letters: String) -> Int? {
    let lower = Self.asciiLower(letters)
    lock.lock()
    let c = _abbreviations[lower]
    lock.unlock()
    return c.map { Int($0) }
  }

  func isAbbreviation(_ letters: String) -> Bool {
    abbreviationCost(letters) != nil
  }

  // MARK: - Vocabulary queries

  /// Returns the canonical display casing from the core static English list, or `nil`.
  func staticDisplayOf(_ word: String?) -> String? {
    guard let word = word, !word.isEmpty else {
      return nil
    }
    lock.lock()
    let core = _coreIndex
    lock.unlock()
    let id = core.indexOf(Self.asciiLower(word))
    return id >= 0 ? core.displays[id] : nil
  }

  func isPersonalWord(_ word: String?) -> Bool {
    guard let word = word, !word.isEmpty else {
      return false
    }
    lock.lock()
    let ps = _personal
    lock.unlock()
    return ps.indexOf(Self.asciiLower(word)) >= 0
  }

  func contains(_ word: String?) -> Bool {
    guard let word = word, !word.isEmpty else {
      return false
    }
    let lower = Self.asciiLower(word)
    lock.lock()
    let core = _coreIndex
    let ps = _personal
    lock.unlock()
    return core.indexOf(lower) >= 0 || ps.indexOf(lower) >= 0 || lower == "a" || lower == "i"
  }

  /// True when `word` is a valid English spelling in the core list, personal vocabulary, or
  /// extended spell-check list (e.g. `ibuprofen`, `weird`, `cheque`).
  func isKnownSpelling(_ word: String?) -> Bool {
    guard let word = word, !word.isEmpty else {
      return false
    }
    let lower = Self.asciiLower(word)
    lock.lock()
    let core = _coreIndex
    let ps = _personal
    lock.unlock()
    if core.indexOf(lower) >= 0 || ps.indexOf(lower) >= 0 || lower == "a" || lower == "i" {
      return true
    }
    ensureSpellLoaded()
    lock.lock()
    let spell = _spellIndex
    lock.unlock()
    return spell.indexOf(lower) >= 0
  }

  /// True when at least one built-in core English word, bare contraction key, or learned personal
  /// English word equals or starts with `prefixLower`.
  func hasPrefix(_ prefixLower: String?) -> Bool {
    guard let prefixLower = prefixLower, !prefixLower.isEmpty else {
      return false
    }
    lock.lock()
    let core = _coreIndex
    let ps = _personal
    lock.unlock()
    if core.lowers.isEmpty {
      return false
    }
    if core.bareToContraction[prefixLower] != nil || core.hasPrefix(prefixLower) {
      return true
    }
    if !ps.lowers.isEmpty {
      let pi = EnglishPersonal.binarySearch(ps.lowers, prefixLower)
      if pi >= 0 {
        return true
      }
      let pins = -pi - 1
      if pins < ps.lowers.count && Self.hasAsciiPrefix(ps.lowers[pins], prefixLower) {
        return true
      }
    }
    return false
  }

  func priorOf(_ word: String?) -> Int {
    guard let word = word, !word.isEmpty else {
      return Self.noneCost
    }
    let lower = Self.asciiLower(word)
    lock.lock()
    let core = _coreIndex
    let ps = _personal
    lock.unlock()
    let id = core.indexOf(lower)
    if id >= 0 {
      return Int(core.priors[id])
    }
    let pi = ps.indexOf(lower)
    if pi >= 0 {
      return ps.prior16[pi]
    }
    if lower == "a" {
      return 16
    }
    if lower == "i" {
      return 24
    }
    return Self.noneCost
  }

  func contractionPeer(_ lower: String?) -> String? {
    guard let lower = lower, !lower.isEmpty else {
      return nil
    }
    if let peer = Self.contractionPeers[lower] {
      return peer
    }
    lock.lock()
    let core = _coreIndex
    lock.unlock()
    return core.bareToContraction[lower]
  }

  // MARK: - Bigrams & next-word prediction

  /// Combined static + personal bigram bonus (0 to 32) in sixteenths of a nat.
  func bigramBonus16(prevWord: String?, nextWord: String?) -> Int {
    guard let prevWord = prevWord, !prevWord.isEmpty,
      let nextWord = nextWord, !nextWord.isEmpty
    else {
      return 0
    }
    let pl = Self.asciiLower(prevWord)
    let nl = Self.asciiLower(nextWord)
    lock.lock()
    let ps = _personal
    let bg = _bigrams
    lock.unlock()

    var bonus = ps.bigramBonusOf(pl, nl)
    if let range = bg.range(for: pl) {
      for i in range {
        if bg.nextLower[i] == nl {
          bonus = max(bonus, Int(bg.bonus16[i]))
          break
        }
      }
    }
    return min(32, bonus)
  }

  /// Predicts up to `maxResults` likely next English words following `prevWord`.
  func predictNext(_ prevWord: String?, maxResults: Int) -> [String] {
    guard let prevWord = prevWord, !prevWord.isEmpty, maxResults > 0 else {
      return []
    }
    let pl = Self.asciiLower(prevWord)
    lock.lock()
    let ps = _personal
    let bg = _bigrams
    let core = _coreIndex
    lock.unlock()

    var out = [String]()
    out.reserveCapacity(maxResults)
    var seen = Set<String>()
    seen.reserveCapacity(maxResults * 2)

    // 1. Personal English bigrams first (ranked by bonus).
    if !ps.bigramKeys.isEmpty {
      let pfx = pl + EnglishPersonal.pairSep
      var idx = EnglishPersonal.binarySearch(ps.bigramKeys, pfx)
      if idx < 0 {
        idx = -idx - 1
      }
      var hits = [Int]()
      while idx < ps.bigramKeys.count && Self.hasAsciiPrefix(ps.bigramKeys[idx], pfx) {
        hits.append(idx)
        idx += 1
      }
      hits.sort { ps.bigramBonus[$0] > ps.bigramBonus[$1] }
      for h in hits {
        if out.count >= maxResults {
          break
        }
        let key = ps.bigramKeys[h]
        let nl = String(key[key.utf8.index(key.startIndex, offsetBy: pfx.utf8.count)...])
        if seen.insert(nl).inserted {
          out.append(Self.canonicalDisplay(nl, personal: ps, core: core))
        }
      }
    }

    // 2. Static bigrams.
    if let range = bg.range(for: pl) {
      for i in range {
        if out.count >= maxResults {
          break
        }
        if seen.insert(bg.nextLower[i]).inserted {
          out.append(bg.nextDisplay[i])
        }
      }
    }
    return out
  }

  // MARK: - Prefix completion

  /// Returns up to `maxResults` English words strictly longer than `prefixLower` (or apostrophe
  /// contractions whose bare letters match `prefixLower`), ranked by frequency.
  func completePrefix(_ prefixLower: String?, rawKeys: String, maxResults: Int) -> [Suggestion] {
    guard let prefixLower = prefixLower, prefixLower.utf16.count >= 2, maxResults > 0 else {
      return []
    }
    lock.lock()
    let core = _coreIndex
    let ps = _personal
    lock.unlock()

    var out = [Suggestion]()
    out.reserveCapacity(maxResults + 4)
    var seen = Set<String>()
    seen.reserveCapacity(maxResults * 2)

    // Contraction match for bare prefix (e.g. dont -> don't, youve -> you've).
    if let bare = core.bareToContraction[prefixLower],
      seen.insert(Self.asciiLower(bare)).inserted
    {
      out.append(
        Suggestion(
          word: Self.preserveCase(rawKeys, bare),
          prior16: priorOf(bare),
          editCost16: 0,
          safeAutoInEnglish: true,
          safeAutoNeutral: false
        )
      )
    }

    // Personal English prefix hits.
    if !ps.lowers.isEmpty {
      var pi = EnglishPersonal.binarySearch(ps.lowers, prefixLower)
      if pi < 0 {
        pi = -pi - 1
      }
      var scanned = 0
      while pi < ps.lowers.count && Self.hasAsciiPrefix(ps.lowers[pi], prefixLower) && scanned < 64 {
        let w = ps.lowers[pi]
        if w.utf16.count > prefixLower.utf16.count && seen.insert(w).inserted {
          out.append(
            Suggestion(
              word: Self.preserveCase(rawKeys, ps.displays[pi]),
              prior16: ps.prior16[pi],
              editCost16: 0,
              safeAutoInEnglish: false,
              safeAutoNeutral: false
            )
          )
        }
        pi += 1
        scanned += 1
      }
    }

    Self.appendPrefixTopK(
      tier: core,
      prefixLower: prefixLower,
      rawKeys: rawKeys,
      seen: &seen,
      limit: maxResults,
      out: &out
    )
    // Top up 4+ letter prefixes from the extended spell list so long words like ibupro -> ibuprofen
    // complete without crowding short 2 to 3 letter prefixes with rare vocabulary.
    if prefixLower.utf16.count >= 4 && out.count < maxResults {
      ensureSpellLoaded()
      lock.lock()
      let spell = _spellIndex
      lock.unlock()
      if !spell.lowers.isEmpty {
        Self.appendPrefixTopK(
          tier: spell,
          prefixLower: prefixLower,
          rawKeys: rawKeys,
          seen: &seen,
          limit: maxResults - out.count,
          out: &out
        )
      }
    }

    if out.isEmpty {
      return []
    }
    out.sort { a, b in
      if a.prior16 != b.prior16 { return a.prior16 < b.prior16 }
      return a.word.utf16.count < b.word.utf16.count
    }
    return out.count > maxResults ? Array(out.prefix(maxResults)) : out
  }

  private static func appendPrefixTopK(
    tier: WordIndex,
    prefixLower: String,
    rawKeys: String,
    seen: inout Set<String>,
    limit: Int,
    out: inout [Suggestion]
  ) {
    let lows = tier.lowers
    if lows.isEmpty || limit <= 0 {
      return
    }
    let disps = tier.displays
    let pris = tier.priors
    let pfxLen = prefixLower.utf16.count
    var idx = EnglishPersonal.binarySearch(lows, prefixLower)
    if idx < 0 {
      idx = -idx - 1
    }
    var bestIds = [Int](repeating: 0, count: limit)
    var bestPris = [Int](repeating: 0, count: limit)
    var bestLen = 0
    var worstSlot = 0
    var worstPri = Int.min

    while idx < lows.count && hasAsciiPrefix(lows[idx], prefixLower) {
      let w = lows[idx]
      if w.utf16.count > pfxLen && !seen.contains(w) {
        let pri = Int(pris[idx])
        if bestLen < limit {
          bestIds[bestLen] = idx
          bestPris[bestLen] = pri
          if pri > worstPri
            || (pri == worstPri && w.utf16.count > lows[bestIds[worstSlot]].utf16.count)
          {
            worstPri = pri
            worstSlot = bestLen
          }
          bestLen += 1
        } else if pri < worstPri
          || (pri == worstPri && w.utf16.count < lows[bestIds[worstSlot]].utf16.count)
        {
          bestIds[worstSlot] = idx
          bestPris[worstSlot] = pri
          worstPri = bestPris[0]
          worstSlot = 0
          for k in 1..<bestLen {
            if bestPris[k] > worstPri
              || (bestPris[k] == worstPri
                && lows[bestIds[k]].utf16.count > lows[bestIds[worstSlot]].utf16.count)
            {
              worstPri = bestPris[k]
              worstSlot = k
            }
          }
        }
      }
      idx += 1
    }
    for k in 0..<bestLen {
      let id = bestIds[k]
      if seen.insert(lows[id]).inserted {
        out.append(
          Suggestion(
            word: preserveCase(rawKeys, disps[id]),
            prior16: Int(pris[id]),
            editCost16: 0,
            safeAutoInEnglish: false,
            safeAutoNeutral: false
          )
        )
      }
    }
  }

  // MARK: - Spell correction (SymSpell delete-1 + repeat-collapse + orthographic skeleton)

  /// Finds close English spelling corrections for an unknown lowercase word `queryLower` across
  /// both the core and extended spell-check tiers using SymSpell delete-1, repeat-collapse
  /// skeletons (e.g. `tommorow -> tomorrow`), orthographic/phonetic skeletons (e.g.
  /// `ibuprophen -> ibuprofen`, `maintainance -> maintenance`), and QWERTY spatial distance
  /// (using `tapX`/`tapY` when provided).
  func correctSpelling(
    _ queryLower: String?,
    rawKeys: String,
    tapX: [Float]? = nil,
    tapY: [Float]? = nil,
    tapCount: Int = 0,
    maxResults: Int
  ) -> [Suggestion] {
    ensureSpellLoaded()
    lock.lock()
    let core = _coreIndex
    let spell = _spellIndex
    let kx = _keyX
    let ky = _keyY
    lock.unlock()

    guard let queryLower = queryLower else {
      return []
    }
    let qBytes = Array(queryLower.utf8)
    let qLen = qBytes.count
    if qLen < 3 || qLen > Self.maxIndexedLen + 2 || maxResults <= 0 || core.lowers.isEmpty {
      return []
    }
    if isKnownSpelling(queryLower) {
      if let peer = contractionPeer(queryLower), Self.asciiLower(peer) != queryLower {
        return [
          Suggestion(
            word: Self.preserveCase(rawKeys, peer),
            prior16: priorOf(peer),
            editCost16: 4,
            safeAutoInEnglish: false,
            safeAutoNeutral: false
          ),
        ]
      }
      return []
    }
    let quiet = isQuietWord(queryLower)
    if quiet && qLen < 6 {
      return [] // jam is not am
    }

    var candIds = Set<Int>()
    candIds.reserveCapacity(32)
    var scratch = [UInt8]()
    scratch.reserveCapacity(qLen + 4)

    // 1. Repeat-collapse skeleton (catches edit-2 double-letter typos like tommorow, commitee).
    Self.collapseRepeatsBytes(qBytes, into: &scratch)
    let qSkelBytes = scratch
    let qSkel = String(decoding: qSkelBytes, as: UTF8.self)
    let skelHash = Self.hash45Bytes(qSkelBytes)
    core.collect(table: core.skelEntries, hash45: skelHash, cap: Self.maxSkelBucket, idTag: 0, into: &candIds)
    spell.collect(
      table: spell.skelEntries,
      hash45: skelHash,
      cap: Self.maxSkelBucket,
      idTag: Self.spellIdBit,
      into: &candIds
    )
    let exactSkelCore = core.indexOf(qSkel)
    if exactSkelCore >= 0 {
      candIds.insert(exactSkelCore)
    }
    let exactSkelSpell = spell.indexOf(qSkel)
    if exactSkelSpell >= 0 {
      candIds.insert(exactSkelSpell | Self.spellIdBit)
    }

    // 2. Delete-1 lookup for a dropped letter in query (e.g. paracetmol -> paracetamol).
    let qHash = Self.hash45Bytes(qBytes)
    core.collect(table: core.deleteEntries, hash45: qHash, cap: Self.maxDeleteBucket, idTag: 0, into: &candIds)
    spell.collect(
      table: spell.deleteEntries,
      hash45: qHash,
      cap: Self.maxDeleteBucket,
      idTag: Self.spellIdBit,
      into: &candIds
    )

    // 3. Delete-1 lookup for insertions, substitutions, and adjacent transpositions.
    var delBuf = [UInt8]()
    delBuf.reserveCapacity(qLen)
    for i in 0..<qLen {
      if i > 0 && qBytes[i] == qBytes[i - 1] {
        continue
      }
      delBuf.removeAll(keepingCapacity: true)
      if i > 0 {
        delBuf.append(contentsOf: qBytes[0..<i])
      }
      if i + 1 < qLen {
        delBuf.append(contentsOf: qBytes[(i + 1)..<qLen])
      }
      let del = String(decoding: delBuf, as: UTF8.self)
      let directCore = core.indexOf(del)
      if directCore >= 0 {
        candIds.insert(directCore)
      }
      let directSpell = spell.indexOf(del)
      if directSpell >= 0 {
        candIds.insert(directSpell | Self.spellIdBit)
      }
      let delHash = Self.hash45Bytes(delBuf)
      core.collect(table: core.deleteEntries, hash45: delHash, cap: Self.maxDeleteBucket, idTag: 0, into: &candIds)
      spell.collect(
        table: spell.deleteEntries,
        hash45: delHash,
        cap: Self.maxDeleteBucket,
        idTag: Self.spellIdBit,
        into: &candIds
      )
    }

    // 4. Orthographic/phonetic skeleton for 5+ letter words (e.g. ibuprophen -> ibuprofen,
    //    restaraunt -> restaurant, maintainance -> maintenance, spageti -> spaghetti).
    var qOrthBytes = [UInt8]()
    if qLen >= 5 {
      Self.orthKeyBytes(qBytes, into: &qOrthBytes)
    }
    if qOrthBytes.count >= 4 {
      let orthHash = Self.hash45Bytes(qOrthBytes)
      core.collect(table: core.orthEntries, hash45: orthHash, cap: Self.maxOrthBucket, idTag: 0, into: &candIds)
      spell.collect(
        table: spell.orthEntries,
        hash45: orthHash,
        cap: Self.maxOrthBucket,
        idTag: Self.spellIdBit,
        into: &candIds
      )
    }

    if candIds.isEmpty {
      return []
    }

    var scored = [Suggestion]()
    scored.reserveCapacity(candIds.count)
    let hasCoords = tapX != nil
      && tapY != nil
      && tapCount >= qLen
      && (tapX?.count ?? 0) >= qLen
      && (tapY?.count ?? 0) >= qLen
    let txArr = tapX ?? []
    let tyArr = tapY ?? []
    var dp0 = [Int](repeating: 0, count: Self.maxIndexedLen + 4)
    var dp1 = [Int](repeating: 0, count: Self.maxIndexedLen + 4)
    var dp2 = [Int](repeating: 0, count: Self.maxIndexedLen + 4)
    var wSkelBuf = [UInt8]()
    wSkelBuf.reserveCapacity(Self.maxIndexedLen + 2)
    var wOrthBuf = [UInt8]()
    wOrthBuf.reserveCapacity(Self.maxIndexedLen + 2)

    for tagged in candIds {
      let isCore = (tagged & Self.spellIdBit) == 0
      let tier = isCore ? core : spell
      let id = tagged & Self.idMask
      let w = tier.lowers[id]
      let wBytes = Array(w.utf8)
      let prior = Int(tier.priors[id])
      var editCost = Self.scoreTypo(
        qBytes,
        qSkel: qSkelBytes,
        wBytes,
        tapX: txArr,
        tapY: tyArr,
        hasCoords: hasCoords,
        kx: kx,
        ky: ky,
        scratch: &wSkelBuf
      )
      var fromOrth = false
      if editCost < 0 && qOrthBytes.count >= 4 && wBytes.count >= 5 {
        Self.orthKeyBytes(wBytes, into: &wOrthBuf)
        if qOrthBytes == wOrthBuf {
          let dl = Self.damerauLevenshtein(
            qBytes,
            wBytes,
            limit: 3,
            prev2: &dp0,
            prev1: &dp1,
            cur: &dp2
          )
          if dl == 2 {
            let qHasPh = Self.containsPh(qBytes)
            let wHasPh = Self.containsPh(wBytes)
            let phSwap = (qHasPh && wBytes.contains(102) && !wHasPh)
              || (wHasPh && qBytes.contains(102) && !qHasPh) // 'f'
            editCost = phSwap ? 28 : 40
            fromOrth = true
          } else if dl == 3 && qLen >= 7 {
            editCost = 52
            fromOrth = true
          }
        }
      }
      if editCost < 0 {
        continue
      }
      Self.collapseRepeatsBytes(wBytes, into: &wSkelBuf)
      let isSkel = !fromOrth && qSkelBytes == wSkelBuf
      let safeEn = isCore
        && !quiet
        && !fromOrth
        && ((isSkel && prior <= 168) || (editCost <= 24 && prior <= 154))
      let safeNeutral = isCore
        && !quiet
        && !fromOrth
        && qLen >= 4
        && ((isSkel && prior <= 154)
          || (editCost <= 18 && prior <= 120)
          || (qLen >= 6 && editCost <= 18 && prior <= 134))
      scored.append(
        Suggestion(
          word: Self.preserveCase(rawKeys, tier.displays[id]),
          prior16: prior,
          editCost16: editCost,
          safeAutoInEnglish: safeEn,
          safeAutoNeutral: safeNeutral
        )
      )
    }

    if scored.isEmpty {
      return []
    }
    scored.sort { a, b in
      let sa = a.score
      let sb = b.score
      if sa != sb { return sa < sb }
      return a.prior16 < b.prior16
    }
    return scored.count > maxResults ? Array(scored.prefix(maxResults)) : scored
  }

  // MARK: - Typo scoring & orthographic/phonetic skeleton

  private static func scoreTypo(
    _ q: [UInt8],
    qSkel: [UInt8],
    _ w: [UInt8],
    tapX: [Float],
    tapY: [Float],
    hasCoords: Bool,
    kx: [Float],
    ky: [Float],
    scratch: inout [UInt8]
  ) -> Int {
    let ql = q.count
    let wl = w.count
    if q == w {
      return 0
    }
    // Single substitution or adjacent transposition.
    if ql == wl {
      var firstDiff = -1
      var secondDiff = -1
      for i in 0..<ql {
        if q[i] != w[i] {
          if firstDiff < 0 {
            firstDiff = i
          } else if secondDiff < 0 {
            secondDiff = i
          } else {
            return -1
          }
        }
      }
      if firstDiff >= 0 && secondDiff < 0 {
        let qc = q[firstDiff]
        let wc = w[firstDiff]
        let d = hasCoords
          ? coordDistToKey(tapX[firstDiff], tapY[firstDiff], target: wc, kx: kx, ky: ky)
          : keyDist(qc, wc, kx: kx, ky: ky)
        if d <= 1.25 {
          return 12
        }
        if d <= 2.15 {
          return 24
        }
        return isPhoneticOrVowelPair(qc, wc) ? 32 : 38
      }
      if secondDiff == firstDiff + 1 && q[firstDiff] == w[secondDiff] && q[secondDiff] == w[firstDiff] {
        return 14
      }
      collapseRepeatsBytes(w, into: &scratch)
      return qSkel == scratch ? 10 : -1
    }
    // Single deletion or insertion.
    if abs(ql - wl) == 1 {
      let shorter = ql < wl ? q : w
      let longer = ql < wl ? w : q
      var i = 0
      var j = 0
      var skipped = false
      while i < shorter.count && j < longer.count {
        if shorter[i] == longer[j] {
          i += 1
          j += 1
        } else if !skipped {
          skipped = true
          j += 1
        } else {
          return -1
        }
      }
      collapseRepeatsBytes(w, into: &scratch)
      if qSkel == scratch {
        return 8
      }
      return ql < wl ? 18 : 22
    }
    // Multi-char repeat-collapse match (hellllo -> hello, committe -> committee).
    if abs(ql - wl) <= 2 {
      collapseRepeatsBytes(w, into: &scratch)
      if qSkel == scratch {
        return 12
      }
    }
    return -1
  }

  @inline(__always)
  private static func isVowelByte(_ c: UInt8) -> Bool {
    c == 97 || c == 101 || c == 105 || c == 111 || c == 117 || c == 121 // a e i o u y
  }

  @inline(__always)
  private static func isPhoneticOrVowelPair(_ a: UInt8, _ b: UInt8) -> Bool {
    if isVowelByte(a) && isVowelByte(b) {
      return true
    }
    let lo = a < b ? a : b
    let hi = a < b ? b : a
    return (lo == 98 && hi == 112)                         // b, p
      || (lo == 99 && (hi == 107 || hi == 115))            // c, k/s
      || (lo == 100 && hi == 116)                          // d, t
      || (lo == 102 && hi == 118)                          // f, v
      || (lo == 103 && (hi == 106 || hi == 107))           // g, j/k
      || (lo == 115 && hi == 122)                          // s, z
      || (lo == 118 && hi == 119)                          // v, w
  }

  /// Compact orthographic/phonetic key for an ASCII lowercase word of 5+ letters so edit-2/3
  /// spelling errors (`ibuprophen -> ibuprofen`, `spageti -> spaghetti`, `restaraunt -> restaurant`,
  /// `maintainance -> maintenance`) collide in one bucket.
  private static func orthKeyBytes(_ w: [UInt8], into out: inout [UInt8]) {
    out.removeAll(keepingCapacity: true)
    let n = w.count
    if n < 4 {
      return
    }
    var start = 0
    if n >= 5 {
      let c0 = w[0]
      let c1 = w[1]
      if (c1 == 110 && (c0 == 107 || c0 == 103 || c0 == 112)) // kn, gn, pn
        || (c0 == 112 && c1 == 115)                           // ps
        || (c0 == 119 && c1 == 114)                           // wr
      {
        start = 1
      }
    }
    var i = start
    while i < n {
      let c = w[i]
      let nxt: UInt8 = i + 1 < n ? w[i + 1] : 0
      let nxt2: UInt8 = i + 2 < n ? w[i + 2] : 0
      if c == 112 && nxt == 104 { // ph
        appendCollapsedByte(&out, 102) // 'f'
        i += 2
      } else if c == 99 && nxt == 107 { // ck
        appendCollapsedByte(&out, 107) // 'k'
        i += 2
      } else if c == 116 && nxt == 99 && nxt2 == 104 { // tch
        appendCollapsedByte(&out, 67) // 'C'
        i += 3
      } else if c == 99 && nxt == 104 { // ch
        let hard = (i > start && w[i - 1] == 99) || nxt2 == 114 || nxt2 == 108 || nxt2 == 110
        appendCollapsedByte(&out, hard ? 107 : 67) // 'k' : 'C'
        i += 2
      } else if c == 115 && nxt == 104 { // sh
        appendCollapsedByte(&out, 83) // 'S'
        i += 2
      } else if c == 116 && nxt == 104 { // th
        appendCollapsedByte(&out, 84) // 'T'
        i += 2
      } else if c == 113 && nxt == 117 { // qu
        appendCollapsedByte(&out, 107) // 'k'
        appendCollapsedByte(&out, 119) // 'w'
        i += 2
      } else if c == 100 && nxt == 103 && (nxt2 == 101 || nxt2 == 105 || nxt2 == 121) { // dg + e/i/y
        appendCollapsedByte(&out, 106) // 'j'
        i += 2
      } else if (c == 116 || c == 99 || c == 115) && nxt == 105 && (nxt2 == 111 || nxt2 == 97) {
        // t/c/s + i + o/a
        appendCollapsedByte(&out, 83) // 'S'
        i += 2
      } else if c == 103 && nxt == 104 { // gh
        if nxt2 != 116 && i + 2 != n {
          appendCollapsedByte(&out, 103) // 'g'
        }
        i += 2
      } else if c == 104 && i > start && (w[i - 1] == 114 || w[i - 1] == 119) { // rh, wh
        i += 1
      } else if c == 115 && nxt == 99 && (nxt2 == 101 || nxt2 == 105 || nxt2 == 121) { // sc + e/i/y
        appendCollapsedByte(&out, 115) // 's'
        i += 2
      } else if c == 99 { // c
        appendCollapsedByte(&out, (nxt == 101 || nxt == 105 || nxt == 121) ? 115 : 107)
        i += 1
      } else if c == 122 { // z
        appendCollapsedByte(&out, 115) // 's'
        i += 1
      } else if c == 120 { // x
        appendCollapsedByte(&out, 107) // 'k'
        appendCollapsedByte(&out, 115) // 's'
        i += 1
      } else if isVowelByte(c) {
        appendCollapsedByte(&out, 86) // 'V'
        i += 1
      } else {
        appendCollapsedByte(&out, c)
        i += 1
      }
    }
    if out.count >= 4 && out[out.count - 1] == 86 && w[n - 1] == 101 && w[n - 2] != 101 {
      out.removeLast()
    }
  }

  @inline(__always)
  private static func appendCollapsedByte(_ out: inout [UInt8], _ c: UInt8) {
    if out.isEmpty || out[out.count - 1] != c {
      out.append(c)
    }
  }

  /// Bounded optimal-string-alignment distance (returns `limit + 1` if exceeded).
  private static func damerauLevenshtein(
    _ a: [UInt8],
    _ b: [UInt8],
    limit: Int,
    prev2: inout [Int],
    prev1: inout [Int],
    cur: inout [Int]
  ) -> Int {
    let la = a.count
    let lb = b.count
    if la == 0 {
      return lb
    }
    if lb == 0 {
      return la
    }
    if abs(la - lb) > limit {
      return limit + 1
    }
    for j in 0...lb {
      prev1[j] = j
    }
    for i in 1...la {
      cur[0] = i
      var rowMin = i
      let ca = a[i - 1]
      for j in 1...lb {
        let cb = b[j - 1]
        let cost = ca == cb ? 0 : 1
        var v = min(min(prev1[j] + 1, cur[j - 1] + 1), prev1[j - 1] + cost)
        if i > 1 && j > 1 && ca == b[j - 2] && a[i - 2] == cb {
          v = min(v, prev2[j - 2] + 1)
        }
        cur[j] = v
        if v < rowMin {
          rowMin = v
        }
      }
      if rowMin > limit {
        return limit + 1
      }
      swap(&prev2, &prev1)
      swap(&prev1, &cur)
    }
    return prev1[lb]
  }

  // MARK: - Hashing & geometry helpers

  @inline(__always)
  private static func mix45(_ hIn: UInt64) -> UInt64 {
    var h = hIn
    h ^= h >> 30
    h = h &* 0xbf58476d1ce4e5b9
    h ^= h >> 27
    return h & hash45Mask
  }

  @inline(__always)
  private static func hash45Bytes(_ bytes: [UInt8]) -> UInt64 {
    var h = fnvOffset
    for b in bytes {
      h ^= UInt64(b)
      h = h &* fnvPrime
    }
    return mix45(h)
  }

  @inline(__always)
  private static func hash45SkipBytes(_ bytes: [UInt8], skip: Int) -> UInt64 {
    var h = fnvOffset
    for i in 0..<bytes.count {
      if i == skip {
        continue
      }
      h ^= UInt64(bytes[i])
      h = h &* fnvPrime
    }
    return mix45(h)
  }

  @inline(__always)
  private static func keyDist(_ a: UInt8, _ b: UInt8, kx: [Float], ky: [Float]) -> Float {
    if a < 97 || a > 122 || b < 97 || b > 122 {
      return 3.0
    }
    let dx = kx[Int(a - 97)] - kx[Int(b - 97)]
    let dy = ky[Int(a - 97)] - ky[Int(b - 97)]
    return Float(hypot(Double(dx), Double(dy)))
  }

  @inline(__always)
  private static func coordDistToKey(
    _ tx: Float,
    _ ty: Float,
    target: UInt8,
    kx: [Float],
    ky: [Float]
  ) -> Float {
    if tx.isNaN || ty.isNaN || target < 97 || target > 122 {
      return 2.0
    }
    let dx = tx - kx[Int(target - 97)]
    let dy = ty - ky[Int(target - 97)]
    return Float(hypot(Double(dx), Double(dy)))
  }

  private static func canonicalDisplay(
    _ lower: String,
    personal ps: EnglishPersonal.Snapshot,
    core: WordIndex
  ) -> String {
    let pi = ps.indexOf(lower)
    if pi >= 0 {
      return ps.displays[pi]
    }
    let id = core.indexOf(lower)
    if id >= 0 {
      return core.displays[id]
    }
    return lower == "i" ? "I" : lower
  }

  // MARK: - Case & contraction utilities

  static func preserveCase(_ rawKeys: String?, _ canonical: String) -> String {
    guard !canonical.isEmpty, let rawKeys = rawKeys, !rawKeys.isEmpty else {
      return canonical
    }
    let rawUnits = Array(rawKeys.utf16)
    var allUpper = rawUnits.count >= 2
    let firstUpper = rawUnits[0] >= 65 && rawUnits[0] <= 90
    for c in rawUnits {
      if c < 65 || c > 90 {
        allUpper = false
        break
      }
    }
    if allUpper {
      return asciiUpper(canonical)
    }
    if firstUpper, let first = canonical.utf16.first, first >= 97 && first <= 122 {
      return capitalizeFirst(canonical)
    }
    return canonical
  }

  /// True when a committed lowercase Latin word starting at the end of `beforeWord` should be
  /// sentence-capitalized (without ever toggling Shift, so Mozhi letters stay unaffected).
  static func shouldAutoCapitalize(
    beforeWord: String?,
    capSentences: Bool,
    capWords: Bool,
    word: String?
  ) -> Bool {
    guard (capSentences || capWords), let word = word, !word.isEmpty else {
      return false
    }
    let wUnits = Array(word.utf16)
    if wUnits[0] < 97 || wUnits[0] > 122 {
      return false
    }
    // Preserve intentional mixed-case brands/identifiers (e.g. iPhone, eBay, macOS).
    for i in 1..<wUnits.count {
      if wUnits[i] >= 65 && wUnits[i] <= 90 {
        return false
      }
    }
    guard let beforeWord = beforeWord, !beforeWord.isEmpty else {
      return true
    }
    let bUnits = Array(beforeWord.utf16)
    if capWords {
      let prev = bUnits[bUnits.count - 1]
      return isJavaWhitespace(prev) || prev == 40 || prev == 91 || prev == 34 // ( [ "
    }
    var i = bUnits.count - 1
    var sawSpaceOrNewline = false
    while i >= 0 {
      let c = bUnits[i]
      if c == 10 || c == 13 { // \n \r
        return true
      }
      if c == 32 || c == 9 || c == 0x00A0 { // space, tab, NBSP
        sawSpaceOrNewline = true
        i -= 1
      } else {
        break
      }
    }
    if i < 0 {
      return true
    }
    if !sawSpaceOrNewline {
      return false
    }
    while i >= 0 {
      let c = bUnits[i]
      if c == 34 || c == 39 || c == 41 || c == 93 { // " ' ) ]
        i -= 1
      } else {
        break
      }
    }
    if i < 0 {
      return true
    }
    let end = bUnits[i]
    return end == 46 || end == 33 || end == 63 // . ! ?
  }

  static func capitalizeFirst(_ word: String) -> String {
    guard let first = word.utf8.first, first >= 97 && first <= 122 else {
      return word
    }
    var bytes = Array(word.utf8)
    bytes[0] -= 32
    return String(decoding: bytes, as: UTF8.self)
  }

  static func capitalizeFirst(_ word: String?) -> String? {
    word.map { capitalizeFirst($0) }
  }

  /// True when `rawKeys` is a standard English apostrophe contraction/possessive clitic following
  /// a Latin word plus `'` (e.g. `don' + t`, `it' + s`, `you' + re`).
  static func isApostropheClitic(_ rawKeys: String?) -> Bool {
    guard let rawKeys = rawKeys, !rawKeys.isEmpty, rawKeys.utf16.count <= 2 else {
      return false
    }
    switch asciiLower(rawKeys) {
    case "t", "s", "m", "d", "ll", "re", "ve":
      return true
    default:
      return false
    }
  }

  /// True when an apostrophe after these letters goes on with the word: `don't`, not `'njan'`.
  static func beginsContraction(_ letters: String) -> Bool {
    beforeApostrophe.contains(asciiLower(letters))
  }

  /// True for the small words that are two in one: `don't`, `we're`, `that's`; not for `John's`.
  static func isContraction(_ word: String) -> Bool {
    guard let sign = word.firstIndex(of: "'"), sign > word.startIndex else {
      return false
    }
    let after = word.index(after: sign)
    return isApostropheClitic(String(word[after...])) && beginsContraction(String(word[..<sign]))
  }

  static func endsWithLatinApostrophe(_ beforeWord: String?) -> Bool {
    guard let beforeWord = beforeWord else {
      return false
    }
    let u = Array(beforeWord.utf16)
    if u.count < 2 || u[u.count - 1] != 39 { // '\''
      return false
    }
    let prev = u[u.count - 2]
    return (prev >= 97 && prev <= 122) || (prev >= 65 && prev <= 90)
  }

  // MARK: - Private helpers

  private static func collapseRepeatsBytes(_ bytes: [UInt8], into out: inout [UInt8]) {
    out.removeAll(keepingCapacity: true)
    var prev: UInt8 = 0
    for i in 0..<bytes.count {
      let c = bytes[i]
      if i == 0 || c != prev {
        out.append(c)
        prev = c
      }
    }
  }

  @inline(__always)
  private static func containsPh(_ bytes: [UInt8]) -> Bool {
    if bytes.count < 2 {
      return false
    }
    for i in 0..<(bytes.count - 1) {
      if bytes[i] == 112 && bytes[i + 1] == 104 { // p, h
        return true
      }
    }
    return false
  }

  /// Maps a Malayalam loanword and its standard `-ിങ്`/`-ിംഗ്` and `ൻ്റ`/`ന്റ` variants back to English.
  private static func addLoanReverse(_ reverse: inout [String: String], ml: String, en: String) {
    let ingFull = "\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}" // ◌ിംഗ്
    let ingShort = "\u{0D3F}\u{0D19}\u{0D4D}"        // ◌ിങ്
    let ntaOld = "\u{0D28}\u{0D4D}\u{0D31}"          // ന്റ
    let ntaNew = "\u{0D7B}\u{0D4D}\u{0D31}"          // ൻ്റ

    if reverse[ml] == nil { reverse[ml] = en }
    if ml.hasSuffix(ingFull) {
      let alt = utf16DropLast(ml, 4) + ingShort
      if reverse[alt] == nil { reverse[alt] = en }
    } else if ml.hasSuffix(ingShort) {
      let alt = utf16DropLast(ml, 3) + ingFull
      if reverse[alt] == nil { reverse[alt] = en }
    }
    if ml.contains(ntaOld) {
      let alt = ml.replacingOccurrences(of: ntaOld, with: ntaNew)
      if reverse[alt] == nil { reverse[alt] = en }
      if alt.hasSuffix(ingFull) {
        let alt2 = utf16DropLast(alt, 4) + ingShort
        if reverse[alt2] == nil { reverse[alt2] = en }
      }
    } else if ml.contains(ntaNew) {
      let alt = ml.replacingOccurrences(of: ntaNew, with: ntaOld)
      if reverse[alt] == nil { reverse[alt] = en }
      if alt.hasSuffix(ingFull) {
        let alt2 = utf16DropLast(alt, 4) + ingShort
        if reverse[alt2] == nil { reverse[alt2] = en }
      }
    }
  }

  @inline(__always)
  private static func utf16DropLast(_ s: String, _ k: Int) -> String {
    let u = s.utf16
    guard k <= u.count else { return "" }
    let idx = u.index(u.endIndex, offsetBy: -k)
    return String(s[..<idx])
  }

  private static func forEachLine(in text: String, _ body: (Substring) -> Void) {
    let utf8 = text.utf8
    var pos = utf8.startIndex
    let end = utf8.endIndex
    while pos < end {
      let nl = utf8[pos...].firstIndex(of: 10) ?? end
      var lineEnd = nl
      if lineEnd > pos {
        let prev = utf8.index(before: lineEnd)
        if utf8[prev] == 13 { // '\r'
          lineEnd = prev
        }
      }
      body(text[pos..<lineEnd])
      pos = nl < end ? utf8.index(after: nl) : end
    }
  }

  private static func parseTrimmedInt(_ s: Substring) -> Int? {
    let bytes = s.utf8
    var i = bytes.startIndex
    var j = bytes.endIndex
    while i < j && (bytes[i] == 32 || bytes[i] == 9 || bytes[i] == 13) {
      bytes.formIndex(after: &i)
    }
    while j > i {
      let p = bytes.index(before: j)
      if bytes[p] == 32 || bytes[p] == 9 || bytes[p] == 13 {
        j = p
      } else {
        break
      }
    }
    guard i < j else { return nil }
    var neg = false
    if bytes[i] == 45 { // '-'
      neg = true
      bytes.formIndex(after: &i)
      guard i < j else { return nil }
    }
    var val = 0
    while i < j {
      let c = bytes[i]
      if c < 48 || c > 57 {
        return nil
      }
      val = val * 10 + Int(c - 48)
      bytes.formIndex(after: &i)
    }
    return neg ? -val : val
  }

  @inline(__always)
  private static func hasAsciiPrefix(_ s: String, _ prefix: String) -> Bool {
    s.utf8.starts(with: prefix.utf8)
  }

  private static func asciiLower(_ s: String) -> String {
    var needs = false
    for b in s.utf8 {
      if b >= 65 && b <= 90 {
        needs = true
        break
      }
    }
    if !needs {
      return s
    }
    var bytes = Array(s.utf8)
    for i in 0..<bytes.count {
      if bytes[i] >= 65 && bytes[i] <= 90 {
        bytes[i] += 32
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  private static func asciiUpper(_ s: String) -> String {
    var needs = false
    for b in s.utf8 {
      if b >= 97 && b <= 122 {
        needs = true
        break
      }
    }
    if !needs {
      return s
    }
    var bytes = Array(s.utf8)
    for i in 0..<bytes.count {
      if bytes[i] >= 97 && bytes[i] <= 122 {
        bytes[i] -= 32
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  @inline(__always)
  private static func isJavaWhitespace(_ c: UInt16) -> Bool {
    if c == 32 || (c >= 9 && c <= 13) || (c >= 0x1C && c <= 0x1F) {
      return true
    }
    if c < 0x80 || c == 0x00A0 || c == 0x2007 || c == 0x202F {
      return false
    }
    if let scalar = UnicodeScalar(c) {
      return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
    return false
  }
}
