import Foundation

/// Reads Latin keystrokes as Mozhi Malayalam. The decoder knows the words of the language, not
/// the transliteration scheme itself.
protocol MozhiReader: AnyObject {
  func read(_ keys: String) -> String
}

/// Closure adapter for `MozhiReader`.
final class ClosureMozhiReader: MozhiReader {
  private let block: (String) -> String

  init(_ block: @escaping (String) -> String) {
    self.block = block
  }

  func read(_ keys: String) -> String {
    block(keys)
  }
}

/// Offline Malayalam glide, tap, and next-word decoder ported to full Android v1.65.13 parity.
///
/// All large read-only `VMG4` model tables (`lmKeys`, `lmCost`, `lmBow`, `wPool`, `wOff`, `wCost`,
/// `wInfl`, `wFlags`, `tKeys`, `tLen`, `tPen`, `tWord`, and `WordPieces`) remain zero-copy inside
/// clean `mmap` pages backed by `MappedFile` so the 24.3 MB 300k-word model uses ~4 to 5 MB of
/// dirty heap RAM inside an iOS Keyboard Extension.
///
/// Split cleanly across four files:
/// - `GlideDecoder.swift`: types, storage, zero-copy `VMG4` + English loaders, personal & LM
///   priors, handwriting/language adapters, and beam search.
/// - `GlideDecoder+Decode.swift`: glide `decode`, `decodeWithPrefix`, `prioritizeGlide`, known-word
///   and `SpelledWords` walks, English/abbreviation glide scoring, and `EqualizerScorer`.
/// - `GlideDecoder+Predict.swift`: `predictNextList`, sandhi/verbal morphology, starters, and
///   `PrefixGroupClusterer` delegation.
/// - `GlideDecoder+Tap.swift`: `suggestForTap`, `chooseTappedWord`, `formEvidence`, typo/prefix
///   scans, and `TapReader` / `FormChooser` integration.
final class GlideDecoder {
  static let maxKeyLen = 28
  static let intMax = Int(Int32.max)

  // Unit types and flags, as written by scripts/build_glide_model.mjs.
  static let uOnset = 0
  static let uVsign = 1
  static let uVindep = 2
  static let uCoda = 3
  static let uVfinal = 4
  static let uTypes = 5
  static let ufNotInitial = 1

  static let pieceLeft = 1
  static let pieceRight = 2

  // Word flags, as written by scripts/build_glide_model.mjs.
  static let wfOpensRra = 1 // a final ർ opens as റ (യാസറിൻ്റെ), not ര (അവരുടെ)
  static let wfNoEndings = 2 // particles and verb forms take no case endings
  static let wfVerbInfinitive = 4 // -ാൻ infinitive paired with an attested verb stem
  static let wfVerbNam = 8 // -ണം modal form paired with an attested verb stem
  static let brokenChilluLPen16 = 24 // prefer canonical ൽ over ZWJ-less corpus ല്

  // How a word ends decides which endings it takes and how they attach.
  static let kNone = 0
  static let kM = 1 // കേരളം -> കേരള + ത്തിൽ
  static let kChillu = 2 // യാസർ -> യാസറ + ിൻ്റെ
  static let kChilluN = 3 // അവൻ -> അവൻ + ്റെ, or അവന + ോട്
  static let kVirama = 4 // പാട്ട് -> പാട്ട + ിൽ
  static let kViramaT = 5 // വീട് -> വീട്ട + ിൽ
  static let kI = 6 // വഴി -> വഴി + യിൽ
  static let kU = 7 // ഗുരു -> ഗുരു + വിൽ
  static let kA = 8 // അമ്മ -> അമ്മ + യുടെ
  static let classLetters: [UInt8] = Array("MCNTIUAVP".utf8)
  static let unusualOpening16 = 24 // ർ opened the less likely way
  static let unknownInflect16 = 22 // an unlisted word taking an ending

  // Costs in sixteenths of a nat.
  static let oov16 = 40 // a reading that is not a known word
  static let fragment16 = 20 // a reading meant as part of a longer word
  static let chunk16 = 48 // starting a word with a stroke that stops partway
  static let compound16 = 48 // a whole word joined to the text before it
  static let l2_16 = 11
  static let nameParts16 = 88
  static let lmUnseen16 = 192
  static let lmFloorPen16 = 28
  static let cAliasMinPen16 = 36
  static let window16 = 144 // candidates this much worse than the best are hidden
  static let oovWindow16 = 136 // the same, for loose readings no word backs
  static let tightFitOov16 = 24 // exact-key unlisted readings use window16
  static let sandhiAlt16 = 8 // the less usual of two sandhi consonants
  static let endAlpha: Double = 2e-6 // pseudo-count when judging if a word is finished
  static let rejectFit16 = 448 // the stroke and the keys clearly differ
  static let beamWindow16 = 224
  static let beamWidth = 56
  static let minBeamWidth = 18
  static let maxReadings = 64

  // Reading the stroke. A key counts as a possible first or last one from this chance on.
  static let maxEdgeKeys = 6
  static let edgeKeyMin: Float = 0.01
  static let minStroke: Float = 0.45 // a shorter path is a tap that slid
  static let longestStroke: Float = 1000.0 // a hundred times across the keyboard
  // Moments at which a letter may be meant, for spelling out words no list has.
  static let maxMoments = 64
  static let momentMin: Float = 0.12
  static let momentAgree: Float = 0.35 // two steps are one moment if this alike
  static let momentLetters: Float = 1.3 // with more letters it is not one moment
  static let momentLetterMax16 = 64
  static let skipMax16 = 72 // leaving out moments as sure as this is a misreading
  static let longStrokeLetters = 9

  // Space-flick prediction gates.
  static let predictNextMaxCost16 = 54
  static let predictNextListMaxCost16 = 82
  static let predictNextHighConf16 = 32
  static let predictNextMinLift16 = 28
  static let predictGenericMaxCost16 = 30
  static let predictSuffixMaxCost16 = 192
  static let predictSuffixListMaxCost16 = 236
  static let maxSpacePredictions = 64

  // What may follow a partial reading.
  static let stStart = 0
  static let stOnset = 1
  static let stVowel = 2
  static let stCoda = 3
  static let stEnd = 4
  static let stJoinVirama = 5
  static let stNeedSign = 6
  static let stAfterM = 7

  static let lmBase = 84
  static let symEos = 1
  static let pow84: [Int] = [1, 84, 7056, 592704, 49787136]

  static let virama: UInt16 = 0x0D4D
  static let anusvara: UInt16 = 0x0D02
  static let visarga: UInt16 = 0x0D03
  static let chilluN: UInt16 = 0x0D7B
  static let rraGeminate = "\u{0D31}\u{0D4D}\u{0D31}"
  static let viramaRra = "\u{0D4D}\u{0D31}"
  /// What usually replaces a dropped ം: മ, വ, ങ്ങ, and the doubled stops of compounds.
  static let afterMOnsets: [String] = [
    "\u{0D2E}", "\u{0D35}", "\u{0D19}\u{0D4D}\u{0D19}", "\u{0D24}\u{0D4D}\u{0D24}",
    "\u{0D15}\u{0D4D}\u{0D15}", "\u{0D1A}\u{0D4D}\u{0D1A}", "\u{0D2A}\u{0D4D}\u{0D2A}",
  ]
  static let afterMOther16 = 16
  static let lmJunkPerChar16 = 46
  static let personalJoin16 = 12
  static let personalMore16 = 8
  static let personalClusterCap16 = 18
  static let passiveOnceCost = GlidePersonal.costOfCount(1) // 136

  // Subword 3-gram LM rescoring weights (exact integer ratios for bit-identical Java/Swift parity).
  static let swLmNum = 45
  static let swLmDen = 100
  static let swIntraNum = 30
  static let swIntraDen = 100

  // Auto-accept gates.
  static let autoAcceptMinKeys = 3
  static let autoAcceptMaxFit16 = 150
  static let autoAcceptMinMargin16 = 28

  // Calibrated L2 stem+suffix penalty and unlisted OOV SWNG-marginal blend (integer ratios).
  static let l2Bias16 = 48
  static let l2SmNum = 20
  static let oovLmNum = 60
  static let oovSmNum = 30
  static let oovBias16 = 40
  static let oovSwMinLen = 5
  static let rescorePool = 48

  // English glide ranking constants.
  static let englishCloseFit16 = 200
  static let englishWindow16 = 112
  static let maxEnglishHits = 6
  static let englishGlide16 = -44
  static let repeatWindow16 = 96
  static let englishOverJoin16 = 32
  static let autoAcceptShare: Float = 0.6
  static let englishTopF = 222
  static let englishCuratedF = 120
  static let smsShorthand: [String] = EnglishEngine.smsShorthand

  // Modal verb glide specs shared between `initVerbMorphologyIndex`, `scoreModalVerbForms`, and
  // `modalVerbCost`.
  static let modalNaGlideSpecs: [[String]] = [
    ["\u{0D2E}\u{0D46}\u{0D28}\u{0D4D}\u{0D28}\u{0D4D}", "amenu", "amen"],
    ["\u{0D4B}", "o"],
    ["\u{0D2E}\u{0D46}\u{0D28}\u{0D4D}\u{0D28}", "amena"],
    ["\u{0D2E}\u{0D46}\u{0D19}\u{0D4D}\u{0D15}\u{0D3F}\u{0D7D}", "amenkil"],
    ["\u{0D2E}\u{0D32}\u{0D4D}\u{0D32}\u{0D4B}", "amalo"],
    ["\u{0D32}\u{0D4D}\u{0D32}\u{0D4B}", "alo"],
    ["\u{0D47}", "e"],
    ["\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}", "ila"],
    ["\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", "ale"],
    ["\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", "ile"],
    ["\u{0D2E}\u{0D3E}\u{0D2F}\u{0D3F}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}", "amayirunu"],
  ]
  static let modalNaGlidePen: [Int] = [34, 34, 42, 42, 46, 44, 38, 38, 48, 44, 54]

  // Checkpointing strides for compact dirty RAM with bit-identical results.
  static let wCumStride = 16
  static let tOffShift = 2 // stride 4

  // MARK: - Public Result Types

  /// One suggestion: what to insert and how it attaches to the text before the cursor.
  struct Candidate: Equatable {
    /// So many other words come first on the bar next to a guess.
    static let othersOfGuess = 5

    /// Text to insert.
    let text: String
    /// Characters to delete before the cursor first (UTF-16 code units).
    let deleteLeft: Int
    /// True to attach to the previous text, false to start a new word after a space.
    let attach: Bool
    /// The keys this reading of the stroke passes, as lowercase letters (`yasarinte`).
    let keys: String
    /// How many related spellings should remain reachable on the bar after accepting this word.
    let inlineReadings: Int
    /// True to surface this attach option inline on the collapsed bar when space mode won.
    let promoteJoin: Bool
    /// True when the word is entered although it may well be wrong.
    let isGuess: Bool

    init(
      text: String,
      deleteLeft: Int,
      attach: Bool,
      keys: String = "",
      inlineReadings: Int = 0,
      promoteJoin: Bool = false,
      isGuess: Bool = false
    ) {
      self.text = text
      self.deleteLeft = deleteLeft
      self.attach = attach
      self.keys = keys
      self.inlineReadings = inlineReadings
      self.promoteJoin = promoteJoin
      self.isGuess = isGuess
    }

    /// The same word as a guess: more of the other words stand next to it on the bar.
    func asGuess() -> Candidate {
      Candidate(
        text: text,
        deleteLeft: deleteLeft,
        attach: attach,
        keys: keys,
        inlineReadings: max(Self.othersOfGuess, inlineReadings),
        promoteJoin: promoteJoin,
        isGuess: true
      )
    }
  }

  /// Both readings of one stroke.
  struct Result {
    static let empty = Result(space: [], join: [], preferJoin: false, autoAccept: false)

    private static let likely: Float = 0.3
    /// Strokes this far from every word are mostly none.
    private static let fitsNothing16 = 300

    /// Suggestions that start a new word.
    let space: [Candidate]
    /// Suggestions that continue the text before the cursor; empty when there is none.
    let join: [Candidate]
    /// True when continuing is the more probable reading.
    let preferJoin: Bool
    /// True when the top candidate fits the stroke and context with high certainty.
    let autoAccept: Bool
    /// Confidence metadata of the winning candidate.
    let bestKnown: Bool
    let bestFit16: Int
    let bestMargin16: Int
    let bestKeyLen: Int
    /// How likely the first word is the one that was meant, among all that fit: 0 to 1.
    let chance: Float

    var isEmpty: Bool { space.isEmpty && join.isEmpty }

    init(
      space: [Candidate],
      join: [Candidate],
      preferJoin: Bool,
      autoAccept: Bool = false
    ) {
      self.init(
        space: space,
        join: join,
        preferJoin: preferJoin,
        autoAccept: autoAccept,
        bestKnown: !space.isEmpty || !join.isEmpty,
        bestFit16: 80,
        bestMargin16: 999,
        bestKeyLen: Self.defaultKeyLen(space: space, join: join, preferJoin: preferJoin),
        chance: autoAccept ? 1.0 : 0.0
      )
    }

    init(
      space: [Candidate],
      join: [Candidate],
      preferJoin: Bool,
      autoAccept: Bool,
      bestKnown: Bool,
      bestFit16: Int,
      bestMargin16: Int,
      bestKeyLen: Int,
      chance: Float
    ) {
      self.space = space
      self.join = join
      self.preferJoin = preferJoin
      self.autoAccept = autoAccept
      self.bestKnown = bestKnown
      self.bestFit16 = bestFit16
      self.bestMargin16 = bestMargin16
      self.bestKeyLen = bestKeyLen
      self.chance = chance
    }

    /// True when the first word may be entered unasked.
    func entersFirst() -> Bool {
      autoAccept || (chance >= Self.likely && bestFit16 <= Self.fitsNothing16)
    }

    private static func defaultKeyLen(
      space: [Candidate], join: [Candidate], preferJoin: Bool
    ) -> Int {
      let win = (space.isEmpty || (preferJoin && !join.isEmpty)) ? join : space
      return win.first?.keys.utf16.count ?? 0
    }
  }

  enum LoadError: Error {
    case badModel(String)
  }

  // MARK: - Internal Model & Decoding Helper Types

  struct Stem {
    let keys: [UInt8]
    let ml: String
    let cls: UInt8
    let cost: Int
  }

  struct Suffix {
    let keys: [UInt8]
    let ml: String
    let cls: UInt8
    let cost: Int
  }

  struct Piece {
    let keys: [UInt8]
    let ml: String
    let cost: Int
  }

  struct ModalStem {
    let wordIdx: Int
    let keys: [UInt8]
    let pen: Int
  }

  struct ModalTail {
    let ml: String
    let keys: [UInt8]
    let pen: Int
  }

  /// A partial reading in the beam.
  final class Hyp {
    var parent: Hyp?
    var unit = -1
    var ml = ""
    /// The moment its last letter was read at.
    var at = -1
    var state = 0
    var lastKey = -1
    var hist = 0
    var cost = 0
    var lm = 0
    var pen = 0
    var deleteLeft = 0
    var hash: Int64 = 0
    var seq = 0
    /// Seed only: the text before the cursor ends in ൻ, so the key `t` writes `്റ` (`ൻ്റ`).
    var afterChilluN = false
  }

  /// A finished reading with everything needed to price it.
  struct Reading {
    var text = ""
    var keys: [UInt8] = []
    var deleteLeft = 0
    var lm = 0
    var endPen = 0
    var pen = 0
    var beamCost = 0
    var seq = 0
  }

  final class Scored {
    let text: String
    let deleteLeft: Int
    /// How well the keys fit the stroke.
    let fit: Int
    /// `fit` plus how probable the text is.
    var cost: Int
    /// True when a known word, stem, ending, or owner's pattern backs this text.
    var known: Bool
    /// True when synthesized purely from L2 stem+suffix inflection.
    let l2Only: Bool
    /// The keys this reading passes, as letter numbers `0...25`; `nil` until `spellOut` is asked.
    var keys: [UInt8]?

    init(
      _ text: String,
      _ deleteLeft: Int,
      _ fit: Int,
      _ prior: Int,
      _ known: Bool,
      _ keys: [UInt8]?
    ) {
      self.text = text
      self.deleteLeft = deleteLeft
      self.fit = fit
      self.cost = fit + prior
      self.known = known
      self.l2Only = false
      self.keys = keys
    }

    init(
      _ text: String,
      _ deleteLeft: Int,
      _ fit: Int,
      _ prior: Int,
      _ known: Bool,
      _ l2Only: Bool,
      _ keys: [UInt8]?
    ) {
      self.text = text
      self.deleteLeft = deleteLeft
      self.fit = fit
      self.cost = fit + prior
      self.known = known
      self.l2Only = l2Only
      self.keys = keys
    }
  }

  /// One stroke as letters, and what the search works out about it.
  final class Stroke {
    let read: SwipeReader.Reading
    var startKeys = [Int](repeating: 0, count: GlideDecoder.maxEdgeKeys)
    var endKeys = [Int](repeating: 0, count: GlideDecoder.maxEdgeKeys)
    var startCount = 0
    var endCount = 0
    var tails: [[UInt8]: SwipeReader.Reading.Tail] = [:]

    var moments = 0
    var letterCount = [Int](repeating: 0, count: GlideDecoder.maxMoments)
    var letterKey = [[Int]](
      repeating: [Int](repeating: 0, count: GlideDecoder.maxEdgeKeys),
      count: GlideDecoder.maxMoments
    )
    var letterCost = [[Int]](
      repeating: [Int](repeating: 0, count: GlideDecoder.maxEdgeKeys),
      count: GlideDecoder.maxMoments
    )
    var skipCost = [Int](repeating: 0, count: GlideDecoder.maxMoments)

    init(read: SwipeReader.Reading) {
      self.read = read
    }

    func endsOn(_ key: Int) -> Bool {
      for i in 0..<endCount {
        if endKeys[i] == key {
          return true
        }
      }
      return false
    }

    /// The first moment is the start of the stroke and the last one its end; neither is skipped.
    func isEdge(_ moment: Int) -> Bool {
      moment == 0 || moment == moments - 1
    }
  }

  struct EnglishEntry {
    let english: String
    let keys: [UInt8]
    let prior: Int
  }

  struct AbbrevEntry {
    let letters: String
    let malayalam: String
    let keys: [UInt8]
    let cost16: Int
    let englishPrior16: Int
  }

  final class TapCand {
    let text: String
    var fit: Int
    var prior: Int
    var cost: Int
    let kind: Int // 0 = exact Manglish, 1 = typo, 2 = prefix completion

    init(text: String, fit: Int, prior: Int, kind: Int) {
      self.text = text
      self.fit = fit
      self.prior = prior
      self.cost = fit + prior
      self.kind = kind
    }
  }

  final class TapQuery {
    let raw: String
    var keys = [UInt8](repeating: 0, count: GlideDecoder.maxKeyLen)
    var x = [Float](repeating: 0, count: GlideDecoder.maxKeyLen)
    var y = [Float](repeating: 0, count: GlideDecoder.maxKeyLen)
    var touched = [Bool](repeating: false, count: GlideDecoder.maxKeyLen)
    var length = 0
    let capital: Bool
    var shifted = false

    init(typed: String, tapX: [Float]?, tapY: [Float]?, tapCount: Int) {
      let small = GlideDecoder.withoutFirstCapital(typed)
      self.capital = small != nil && small != typed
      self.raw = self.capital ? small! : typed
      let units = Array(self.raw.utf16)
      for i in 0..<units.count {
        if length >= GlideDecoder.maxKeyLen { break }
        var c = units[i]
        if c >= 65 && c <= 90 { // A..Z
          shifted = true
          c += 32
        } else if c == 0x007E || c == 0x005F || c == 0x005E { // ~ _ ^
          shifted = true
        }
        if c < 97 || c > 122 {
          continue
        }
        let k = UInt8(c - 97)
        if length > 0 && keys[length - 1] == k {
          continue
        }
        keys[length] = k
        if let tx = tapX, let ty = tapY, i < tapCount, i < tx.count, i < ty.count,
          !tx[i].isNaN, !ty[i].isNaN
        {
          x[length] = tx[i]
          y[length] = ty[i]
          touched[length] = true
        }
        length += 1
      }
    }

    func sameTaps(_ other: TapQuery) -> Bool {
      raw == other.raw
        && capital == other.capital
        && touched == other.touched
        && x == other.x
        && y == other.y
    }
  }

  final class LastRead {
    let query: TapQuery
    let mozhi: String
    let before: String?
    let readings: [TapReader.Reading]

    init(query: TapQuery, mozhi: String, before: String?, readings: [TapReader.Reading]) {
      self.query = query
      self.mozhi = mozhi
      self.before = before
      self.readings = readings
    }

    func answers(_ other: TapQuery, _ otherMozhi: String, _ otherBefore: String?) -> Bool {
      mozhi == otherMozhi && query.sameTaps(other) && before == otherBefore
    }
  }

  struct JoinPlan {
    let candidates: [Candidate]
    let autoJoin: Bool
    let fit16: Int
  }

  struct EnglishFix {
    let to: EnglishEngine.Suggestion
    let lead16: Int

    func isSafe(letters: Int, lean: FormChooser.Lean) -> Bool {
      let inEnglish = lean.message >= MessageLanguage.clear
        && to.safeAutoInEnglish && (lead16 >= 10 || to.editCost16 <= 14)
      return inEnglish || (letters >= 5 && to.safeAutoNeutral && lead16 >= 14)
    }
  }

  /// Adapter bridging `GlideDecoder`'s curated/common/pronunciation maps into `EnglishEndings`
  /// without retaining `GlideDecoder` strongly.
  private final class EndingsListsAdapter: EnglishEndingsLists {
    unowned let decoder: GlideDecoder

    init(decoder: GlideDecoder) {
      self.decoder = decoder
    }

    func cost(_ word: String) -> Int {
      decoder.usualEnglish(word)?.prior ?? FormChooser.none
    }

    func isCommon(_ word: String) -> Bool {
      decoder.commonEnglish[word] != nil
    }

    func isBorrowed(_ word: String) -> Bool {
      decoder.curatedEnglish[word] != nil
    }

    func inMalayalam(_ word: String) -> [String]? {
      decoder.englishByExact[word]
    }

    func pronounced(_ word: String) -> String? {
      decoder.pronunciations[word]
    }
  }

  /// Adapter bridging `GlideDecoder` to `TapReader.Words` without a retain cycle.
  final class TapWordsAdapter: TapReaderWords {
    unowned let decoder: GlideDecoder

    init(decoder: GlideDecoder) {
      self.decoder = decoder
    }

    func listedCost(_ word: String) -> Int {
      var cost = decoder.staticWordCost(word)
      let own = decoder.personalIndex(word)
      if own >= 0 && (cost != FormChooser.none || decoder.personal.cost[own] < GlideDecoder.passiveOnceCost) {
        cost = min(cost, decoder.personal.cost[own])
      }
      return cost == FormChooser.none ? -1 : cost
    }

    func endingCost(_ word: String) -> Int {
      word.utf16.count >= 3 ? decoder.knownFormCost(word) : -1
    }

    func soundCost(_ word: String) -> Int {
      var pieces = [Int](repeating: 0, count: 48)
      let n = decoder.wordPieces.split(word, into: &pieces, at: 0)
      return n > 0 ? decoder.wordPieces.cost(pieces: pieces, count: n) : 999
    }

    func abbreviationCost(_ letters: String) -> Int {
      decoder.abbreviations[letters] ?? -1
    }
  }

  // MARK: - Stored Properties (all declared here for extension access)

  /// Retains the `mmap` mapping backing all zero-copy slices in this decoder.
  let mappedFile: MappedFile

  // Key geometry & thumb drift calibration.
  var baseKeyX = [Float](repeating: 0, count: 26)
  var baseKeyY = [Float](repeating: 0, count: 26)
  var keyX = [Float](repeating: 0, count: 26)
  var keyY = [Float](repeating: 0, count: 26)
  var keyValid = [Bool](repeating: false, count: 26)
  var keyPairDist = [[Float]](repeating: [Float](repeating: 0, count: 26), count: 26)
  var touchCalib = TouchCalibration.Snapshot.identity

  // 5-gram character LM (zero-copy mmap slices).
  var symOf = [Int](repeating: -1, count: 128)
  var viramaSym = -1
  var depMarkSyms: [Int] = []
  var lmKeys = [MappedInt32Slice](repeating: .empty, count: 5)
  var lmCost = [MappedUInt8Slice](repeating: .empty, count: 5)
  var lmBow = [MappedUInt8Slice](repeating: .empty, count: 5)

  // Subword 3-gram LM (zero-copy mmap slices inside WordPieces).
  var wordPieces: WordPieces!

  // Spelling units.
  var uType: [Int] = []
  var uFlags: [Int] = []
  var uPen: [Int] = []
  var uKeys: [[UInt8]] = []
  var uMl: [String] = []
  var uAfterM: [Bool] = []
  var unitsBy = [[[Int]]](
    repeating: [[Int]](repeating: [], count: 26),
    count: GlideDecoder.uTypes
  )

  // Lexicon, sorted by UTF-16 text (zero-copy mmap slices).
  private(set) var wordCount = 0
  var wPool: MappedUInt16Slice = .empty
  var wOff: MappedInt32Slice = .empty
  var wCost: MappedUInt8Slice = .empty
  var wInfl: MappedUInt8Slice = .empty
  var wFlags: MappedUInt8Slice = .empty
  var wVerbInfBits: [UInt64] = []
  var wVerbNamBits: [UInt64] = []
  var wCumCheck: [Double] = []
  var massOfCost = [Double](repeating: 0, count: 256)

  // Glide spellings of lexicon words, grouped by first and last key (zero-copy mmap slices).
  private(set) var templateCount = 0
  /// Raw ASCII bytes `'a'..'z'` (`97..122`); subtract `97` on read to avoid copying 6 MB.
  var tKeys: MappedUInt8Slice = .empty
  var tLen: MappedUInt8Slice = .empty
  /// Checkpointed every 4 templates (`tOffShift = 2`) to save 1.7 MB of dirty heap RAM.
  var tOffCheck: [Int32] = []
  var tPen: MappedUInt8Slice = .empty
  var tWord: MappedInt32Slice = .empty
  var bucketStart: [Int] = []

  // Dictionary-ordered spelling indices per first key.
  var spellOrder: [Int32] = []
  var spellShared: [UInt8] = []

  // Morphological tables.
  var endingsBy = [[[Suffix]]](
    repeating: [[Suffix]](repeating: [], count: 26),
    count: GlideDecoder.classLetters.count
  )
  var endingsByClass = [[Suffix]](repeating: [], count: GlideDecoder.classLetters.count)
  var endingsOf = [[Suffix]](repeating: [], count: GlideDecoder.classLetters.count)
  var stemsByStart = [[Stem]](repeating: [], count: 26)
  var modalStemsByStart = [[ModalStem]](repeating: [], count: 26)
  var modalTailsByEnd = [[ModalTail]](repeating: [], count: 26)
  var suffixesByEnd = [[Suffix]](repeating: [], count: 26)
  var leftByStart = [[Piece]](repeating: [], count: 26)
  var rightByEnd = [[Piece]](repeating: [], count: 26)
  var stemsByMl: [String: [Stem]] = [:]
  var suffixesByMl: [String: [Suffix]] = [:]
  var maxSuffixLen = 0
  private(set) var stemCount = 0
  private(set) var suffixCount = 0
  var pieceCount = 0

  // Runtime attached models & thread-safe state.
  let personalLock = NSLock()
  let stateLock = NSLock()
  var _interrupted = false
  var swipeReader: SwipeReader?
  var spellings: Spellings?
  var listed: SpelledWords?
  var owned: SpelledWords?
  var personal = GlidePersonal.Snapshot.empty
  var personalExact = false

  // English loanwords, common words, abbreviations, and bilingual state.
  var englishByExact: [String: [String]] = [:]
  var loanToEnglish: [String: String] = [:]
  var curatedEnglish: [String: EnglishEntry] = [:]
  var commonEnglish: [String: EnglishEntry] = [:]
  var pronunciations: [String: String] = [:]
  var abbreviations: [String: Int] = [:]
  var abbrevByLetters: [String: AbbrevEntry] = [:]
  var abbrevMlToEn: [String: String] = [:]
  var abbrevsByEnds: [Int: [AbbrevEntry]] = [:]
  var englishWithoutApostrophe: [String: EnglishEntry] = [:]
  var curatedLoanForms: Set<String> = []
  var rarityInMalayalam: [String: Int] = [:]
  var englishByEnds: [Int: [EnglishEntry]] = [:]
  var transliterator: Transliterator?
  var mozhiReader: MozhiReader?
  let englishEngineStorage = EnglishEngine()
  lazy var englishEndings: EnglishEndings = EnglishEndings(lists: EndingsListsAdapter(decoder: self))
  lazy var tapWords: TapWordsAdapter = TapWordsAdapter(decoder: self)
  var typingPriority: TypingPriority = .auto
  var appLatin16 = 0
  var ownerLatin16 = 0
  var mozhiHabit: Float = TapReader.usualMozhiHabit
  var lastRead: LastRead?

  // Memoized 5-gram LM cache & search scratch.
  var lmMemoKey = [UInt64](repeating: 0, count: 1 << 14)
  var lmMemoCost = [Int16](repeating: 0, count: 1 << 14)
  var joinBacked = false
  var nextSeq = 0

  /// Set by another thread to make a `decode` under way give up and return `.empty`.
  var interrupted: Bool {
    get {
      stateLock.lock()
      let v = _interrupted
      stateLock.unlock()
      return v
    }
    set {
      stateLock.lock()
      _interrupted = newValue
      stateLock.unlock()
    }
  }

  private init(mappedFile: MappedFile) {
    self.mappedFile = mappedFile
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let xOffsets: [Float] = [0.5, 1.0, 2.0]
    for r in 0..<rows.count {
      var c = 0
      for ch in rows[r].utf8 {
        let idx = Int(ch) - 97
        baseKeyX[idx] = xOffsets[r] + Float(c)
        baseKeyY[idx] = Float(r)
        keyX[idx] = baseKeyX[idx]
        keyY[idx] = baseKeyY[idx]
        keyValid[idx] = true
        c += 1
      }
    }
    rebuildKeyPairDists()
    for c in 0..<256 {
      massOfCost[c] = exp(-Double(c) / 16.0)
    }
  }

  // MARK: - Loading (Zero-Copy mmap VMG4)

  static func load(url: URL) throws -> GlideDecoder {
    let mapped = try MappedFile(contentsOf: url)
    return try load(mappedFile: mapped)
  }

  static func load(fromFile path: String) throws -> GlideDecoder {
    try load(url: URL(fileURLWithPath: path))
  }

  static func load(data: Data) throws -> GlideDecoder {
    try load(mappedFile: MappedFile(data: data))
  }

  static func load(mappedFile: MappedFile) throws -> GlideDecoder {
    var b = BinaryCursor(file: mappedFile)
    guard b.remaining >= 12,
      try b.readU8() == 0x56, // 'V'
      try b.readU8() == 0x4D, // 'M'
      try b.readU8() == 0x47, // 'G'
      try b.readU8() == 0x34  // '4'
    else {
      throw LoadError.badModel("Not a VMG4 glide model")
    }
    let version = Int(try b.readU16())
    _ = try b.readU16()
    if version != 1 {
      throw LoadError.badModel("Unsupported glide model version \(version)")
    }
    let d = GlideDecoder(mappedFile: mappedFile)

    let symCount = Int(try b.readU16())
    for i in 0..<symCount {
      let c = Int(try b.readU16())
      if i >= 2 && c >= 0x0D00 && c < 0x0D80 {
        d.symOf[c - 0x0D00] = i
      }
    }
    d.viramaSym = d.symOfChar(Self.virama)
    var depSyms: [Int] = []
    depSyms.reserveCapacity(26)
    for cp in 0x0D3E...0x0D57 {
      let s = d.symOf[cp - 0x0D00]
      if s >= 0 {
        depSyms.append(s)
      }
    }
    d.depMarkSyms = depSyms

    let order = Int(try b.readU8())
    if order != 5 || symCount > Self.lmBase {
      throw LoadError.badModel("Unsupported language model shape")
    }
    for o in 0..<5 {
      let count = Int(try b.readI32())
      guard count >= 0 else {
        throw LoadError.badModel("Negative LM count")
      }
      d.lmKeys[o] = try b.sliceI32(count: count)
      d.lmCost[o] = try b.sliceU8(count: count)
      d.lmBow[o] = o < 4 ? try b.sliceU8(count: count) : .empty
    }

    let unitCount = Int(try b.readU16())
    var uType = [Int](repeating: 0, count: unitCount)
    var uFlags = [Int](repeating: 0, count: unitCount)
    var uPen = [Int](repeating: 0, count: unitCount)
    var uKeys = [[UInt8]](repeating: [], count: unitCount)
    var uMl = [String](repeating: "", count: unitCount)
    var uAfterM = [Bool](repeating: false, count: unitCount)
    let keyC = UInt8(ascii: "c") - 97
    for i in 0..<unitCount {
      uType[i] = Int(try b.readU8())
      uFlags[i] = Int(try b.readU8())
      uPen[i] = Int(try b.readU8())
      uKeys[i] = try b.readKeys()
      uMl[i] = try b.readShortUtf16()
      if uType[i] == Self.uOnset
        && uKeys[i].count == 1
        && uKeys[i][0] == keyC
        && uPen[i] > 0
        && !uMl[i].isEmpty
      {
        let first = Self.utf16CharAt(uMl[i], 0)
        if first != 0x0D1A && first != 0x0D1B {
          uPen[i] = max(uPen[i], Self.cAliasMinPen16)
        }
      }
      if uType[i] >= Self.uTypes || uKeys[i].isEmpty {
        throw LoadError.badModel("Bad spelling unit")
      }
      if uType[i] == Self.uOnset {
        for onset in Self.afterMOnsets {
          if onset == uMl[i] {
            uAfterM[i] = true
            break
          }
        }
      }
      d.unitsBy[uType[i]][Int(uKeys[i][0])].append(i)
    }
    d.uType = uType
    d.uFlags = uFlags
    d.uPen = uPen
    d.uKeys = uKeys
    d.uMl = uMl
    d.uAfterM = uAfterM

    let wordCount = Int(try b.readI32())
    let poolLen = Int(try b.readI32())
    guard wordCount >= 0, poolLen >= 0 else {
      throw LoadError.badModel("Negative lexicon count")
    }
    d.wordCount = wordCount
    d.wPool = try b.sliceU16(count: poolLen)
    d.wOff = try b.sliceI32(count: wordCount + 1)
    d.wCost = try b.sliceU8(count: wordCount)
    d.wInfl = try b.sliceU8(count: wordCount)
    d.wFlags = try b.sliceU8(count: wordCount)

    // Build stride-16 checkpoint table for wCum (exact forward IEEE-754 summation, 0.15 MB vs 2.4 MB).
    let cumChecks = (wordCount / Self.wCumStride) + 2
    var wCumCheck = [Double](repeating: 0.0, count: cumChecks)
    var acc = 0.0
    for i in 0..<wordCount {
      if (i & (Self.wCumStride - 1)) == 0 {
        wCumCheck[i / Self.wCumStride] = acc
      }
      acc += d.massOfCost[Int(d.wCost[i])]
    }
    wCumCheck[wordCount / Self.wCumStride] =
      (wordCount & (Self.wCumStride - 1)) == 0 ? acc : wCumCheck[wordCount / Self.wCumStride]
    if (wordCount & (Self.wCumStride - 1)) != 0 {
      wCumCheck[(wordCount / Self.wCumStride) + 1] = acc
    }
    d.wCumCheck = wCumCheck

    let bitWords = (wordCount + 63) >> 6
    d.wVerbInfBits = [UInt64](repeating: 0, count: bitWords)
    d.wVerbNamBits = [UInt64](repeating: 0, count: bitWords)

    let templateCount = Int(try b.readI32())
    let keyPoolLen = Int(try b.readI32())
    guard templateCount >= 0, keyPoolLen >= 0 else {
      throw LoadError.badModel("Negative template count")
    }
    d.templateCount = templateCount
    d.tKeys = try b.sliceU8(count: keyPoolLen)
    d.tLen = try b.sliceU8(count: templateCount)
    // Stride-4 offset checkpoints (0.58 MB vs 2.31 MB for full tOff).
    let offChecks = (templateCount >> Self.tOffShift) + 2
    var tOffCheck = [Int32](repeating: 0, count: offChecks)
    var runningOff: Int32 = 0
    for i in 0..<templateCount {
      if (i & 3) == 0 {
        tOffCheck[i >> Self.tOffShift] = runningOff
      }
      runningOff &+= Int32(d.tLen[i])
    }
    if (templateCount & 3) == 0 {
      tOffCheck[templateCount >> Self.tOffShift] = runningOff
    } else {
      tOffCheck[(templateCount >> Self.tOffShift) + 1] = runningOff
    }
    d.tOffCheck = tOffCheck
    d.tPen = try b.sliceU8(count: templateCount)
    d.tWord = try b.sliceI32(count: templateCount)
    let bucketStart32 = try b.copyI32(count: 677)
    var bucketStart = [Int](repeating: 0, count: 677)
    for i in 0..<677 {
      let v = Int(bucketStart32[i])
      if v < 0 || v > templateCount {
        throw LoadError.badModel("Bad bucket start")
      }
      bucketStart[i] = v
    }
    d.bucketStart = bucketStart

    let stemCount = Int(try b.readI32())
    d.stemCount = stemCount
    for _ in 0..<max(0, stemCount) {
      let cls = try b.readU8()
      let cost = Int(try b.readU8())
      let keys = try b.readKeys()
      let ml = try b.readShortUtf16()
      if keys.isEmpty {
        throw LoadError.badModel("Empty stem keys")
      }
      let st = Stem(keys: keys, ml: ml, cls: cls, cost: cost)
      d.stemsByStart[Int(keys[0])].append(st)
      d.stemsByMl[ml, default: []].append(st)
    }

    let suffixCount = Int(try b.readU16())
    d.suffixCount = suffixCount
    for _ in 0..<suffixCount {
      let cls = try b.readU8()
      let cost = Int(try b.readU8())
      let keys = try b.readKeys()
      let ml = try b.readShortUtf16()
      if keys.isEmpty {
        throw LoadError.badModel("Empty suffix keys")
      }
      let sf = Suffix(keys: keys, ml: ml, cls: cls, cost: cost)
      let last = Int(keys[keys.count - 1])
      d.suffixesByEnd[last].append(sf)
      if let ci = Self.classLetters.firstIndex(of: cls) {
        d.endingsBy[ci][last].append(sf)
      }
      d.suffixesByMl[ml, default: []].append(sf)
      d.maxSuffixLen = max(d.maxSuffixLen, ml.utf16.count)
    }
    for ci in 0..<Self.classLetters.count {
      var bestPerMl: [String: Suffix] = [:]
      for lk in 0..<26 {
        let list = d.endingsBy[ci][lk]
        for sf in list {
          if let prev = bestPerMl[sf.ml] {
            if sf.cost < prev.cost {
              bestPerMl[sf.ml] = sf
            }
          } else {
            bestPerMl[sf.ml] = sf
          }
        }
      }
      var dedup = Array(bestPerMl.values)
      dedup.sort { a, b in
        if a.cost != b.cost { return a.cost < b.cost }
        return Self.utf16Compare(a.ml, b.ml) < 0
      }
      d.endingsByClass[ci] = dedup
    }

    let pieceCount = Int(try b.readU16())
    d.pieceCount = pieceCount
    for _ in 0..<pieceCount {
      let flags = Int(try b.readU8())
      let cost = Int(try b.readU8())
      let keys = try b.readKeys()
      let ml = try b.readShortUtf16()
      if keys.isEmpty {
        throw LoadError.badModel("Empty piece keys")
      }
      let pc = Piece(keys: keys, ml: ml, cost: cost)
      if (flags & Self.pieceLeft) != 0 {
        d.leftByStart[Int(keys[0])].append(pc)
      }
      if (flags & Self.pieceRight) != 0 {
        d.rightByEnd[Int(keys[keys.count - 1])].append(pc)
      }
    }

    d.wordPieces = try WordPieces.read(from: &b)

    guard b.remaining >= 4,
      try b.readU8() == 0x56, // 'V'
      try b.readU8() == 0x45, // 'E'
      try b.readU8() == 0x4E, // 'N'
      try b.readU8() == 0x44  // 'D'
    else {
      throw LoadError.badModel("Truncated glide model")
    }
    d.initVerbMorphologyIndex()
    d.orderSpellings()
    return d
  }

  // MARK: - Zero-Copy Table Accessors

  @inline(__always)
  func templateOff(_ t: Int) -> Int {
    let base = t & ~3
    var off = Int(tOffCheck[t >> Self.tOffShift])
    var i = base
    while i < t {
      off += Int(tLen[i])
      i += 1
    }
    return off
  }

  @inline(__always)
  func templateLen(_ t: Int) -> Int {
    Int(tLen[t])
  }

  @inline(__always)
  func templateKey(_ poolIndex: Int) -> UInt8 {
    tKeys[poolIndex] &- 97
  }

  @inline(__always)
  func copyTemplateKeys(off: Int, len: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: len)
    for i in 0..<len {
      out[i] = tKeys[off + i] &- 97
    }
    return out
  }

  @inline(__always)
  func wordString(_ w: Int) -> String {
    wPool.string(from: Int(wOff[w]), to: Int(wOff[w + 1]))
  }

  @inline(__always)
  func wordKind(_ w: Int) -> Int {
    if (Int(wFlags[w]) & Self.wfNoEndings) != 0 {
      return Self.kNone
    }
    let start = Int(wOff[w])
    let end = Int(wOff[w + 1])
    let len = end - start
    if len < 2 {
      return Self.kNone
    }
    return Self.kindOf(wPool[end - 1], wPool[end - 2], len >= 3 ? wPool[end - 3] : 0)
  }

  @inline(__always)
  func templateStemLen(_ t: Int) -> Int {
    let len = Int(tLen[t])
    if len <= 0 { return 0 }
    let off = templateOff(t)
    let lastKey = Int(tKeys[off + len - 1]) - 97
    let kind = wordKind(Int(tWord[t]))
    if kind == Self.kM {
      return lastKey == 12 ? len - 1 : 0 // 'm' - 'a'
    }
    if (kind == Self.kVirama || kind == Self.kViramaT) && lastKey == 20 {
      return len - 1 // 'u' - 'a'
    }
    if kind == Self.kNone {
      return 0
    }
    return len
  }

  @inline(__always)
  func isVerbInfinitive(_ w: Int) -> Bool {
    ((wVerbInfBits[w >> 6] >> (w & 63)) & 1) != 0
  }

  @inline(__always)
  func isVerbNam(_ w: Int) -> Bool {
    ((wVerbNamBits[w >> 6] >> (w & 63)) & 1) != 0
  }

  @inline(__always)
  func setVerbInfinitive(_ w: Int) {
    wVerbInfBits[w >> 6] |= (UInt64(1) << (w & 63))
  }

  @inline(__always)
  func setVerbNam(_ w: Int) {
    wVerbNamBits[w >> 6] |= (UInt64(1) << (w & 63))
  }

  /// Exact bit-identical cumulative probability mass at lexicon index `idx` (`0...wordCount`).
  @inline(__always)
  func wCumAt(_ idx: Int) -> Double {
    if idx <= 0 { return 0.0 }
    let clamped = min(idx, wordCount)
    let block = clamped / Self.wCumStride
    let start = block * Self.wCumStride
    var acc = wCumCheck[block]
    var i = start
    while i < clamped {
      acc += massOfCost[Int(wCost[i])]
      i += 1
    }
    return acc
  }

  // MARK: - Configuration & Setters

  func rebuildKeyPairDists() {
    for i in 0..<26 {
      if !keyValid[i] { continue }
      for j in 0..<26 {
        if keyValid[j] {
          keyPairDist[i][j] = Self.dist(keyX[i] - keyX[j], keyY[i] - keyY[j])
        }
      }
    }
  }

  /// Updates one key center from the live keyboard layout (key-width units).
  func setKeyPosition(_ lowerAscii: Character, normX: Float, normY: Float) {
    guard let ascii = lowerAscii.asciiValue else { return }
    let idx = Int(ascii) - 97
    if idx < 0 || idx >= 26 { return }
    baseKeyX[idx] = normX
    baseKeyY[idx] = normY
    keyX[idx] = normX + touchCalib.muX[idx]
    keyY[idx] = normY + touchCalib.muY[idx]
    keyValid[idx] = true
    lastRead = nil
    englishEngineStorage.setKeyPosition(idx, x: keyX[idx], y: keyY[idx])
    for j in 0..<26 {
      if keyValid[j] {
        let d = Self.dist(keyX[idx] - keyX[j], keyY[idx] - keyY[j])
        keyPairDist[idx][j] = d
        keyPairDist[j][idx] = d
      }
    }
  }

  /// Applies per-key Gaussian thumb-drift calibration; pass `.identity` to reset to raw layout.
  func setTouchCalibration(_ snap: TouchCalibration.Snapshot?) {
    touchCalib = snap ?? .identity
    for i in 0..<26 {
      keyX[i] = baseKeyX[i] + touchCalib.muX[i]
      keyY[i] = baseKeyY[i] + touchCalib.muY[i]
    }
    englishEngineStorage.setKeyPositions(xs: keyX, ys: keyY)
    rebuildKeyPairDists()
    lastRead = nil
  }

  func rawKeyX(_ idx: Int) -> Float {
    (idx >= 0 && idx < 26) ? baseKeyX[idx] : 0
  }

  func rawKeyY(_ idx: Int) -> Float {
    (idx >= 0 && idx < 26) ? baseKeyY[idx] : 0
  }

  func rawKeyX(_ lowerAscii: Character) -> Float {
    guard let a = lowerAscii.asciiValue else { return 0 }
    return rawKeyX(Int(a) - 97)
  }

  func rawKeyY(_ lowerAscii: Character) -> Float {
    guard let a = lowerAscii.asciiValue else { return 0 }
    return rawKeyY(Int(a) - 97)
  }

  func getWordCount() -> Int { wordCount }
  func getTemplateCount() -> Int { templateCount }

  var unitCount: Int { uType.count }

  var ngramCount: Int {
    var n = 0
    for keys in lmKeys { n += keys.count }
    return n
  }

  var subwordVocabCount: Int { wordPieces.text.count }
  var subwordNgramCount: Int { wordPieces.pairs.count + wordPieces.triples.count }

  func englishEngine() -> EnglishEngine { englishEngineStorage }

  func setSwipeReader(_ reader: SwipeReader?) {
    swipeReader = reader
  }

  /// How people spell Malayalam; without it a glide has to follow the lexicon's stored spellings.
  func setSpellings(_ made: Spellings?) {
    let all: SpelledWords? = made.map {
      SpelledWords(spellings: $0, letters: wPool, start: wOff, cost: wCost)
    }
    personalLock.lock()
    listed = all
    spellings = made
    spellPersonalLocked()
    personalLock.unlock()
  }

  /// Makes suggestions lean towards the owner's own words; pass `.empty` for none.
  func setPersonal(_ snapshot: GlidePersonal.Snapshot?) {
    personalLock.lock()
    personal = snapshot ?? .empty
    spellPersonalLocked()
    personalLock.unlock()
  }

  private func spellPersonalLocked() {
    if let known = spellings, !personal.words.isEmpty {
      var wordStrings = [String]()
      wordStrings.reserveCapacity(personal.words.count)
      for units in personal.words {
        wordStrings.append(Self.utf16String(units))
      }
      owned = SpelledWords.of(spellings: known, words: wordStrings, cost: personal.cost)
    } else {
      owned = nil
    }
    lastRead = nil
  }

  func setPersonalEnglish(_ snapshot: EnglishPersonal.Snapshot?) {
    englishEngineStorage.setPersonal(snapshot)
    indexEnglishByEnds()
  }

  func setLazySpellLoader(_ loader: (() -> Void)?) {
    englishEngineStorage.setLazySpellLoader(loader)
  }

  var isEnglishSpellReady: Bool { englishEngineStorage.isSpellLoaded }

  func setTypingPriority(_ priority: TypingPriority) {
    typingPriority = priority
  }

  func setEnglishLean(app16: Int, owner16: Int) {
    appLatin16 = app16
    ownerLatin16 = owner16
  }

  func setMozhiReader(_ reader: MozhiReader?) {
    mozhiReader = reader
  }

  func setMozhiReader(_ block: @escaping (String) -> String) {
    mozhiReader = ClosureMozhiReader(block)
  }

  func setTransliterator(_ transliterator: Transliterator?) {
    self.transliterator = transliterator
    lastRead = nil
  }

  func setMozhiHabit(_ nats: Float) {
    mozhiHabit = nats
    lastRead = nil
  }

  // MARK: - English Resource Loaders (delegating to EnglishEngine + glide indexes)

  /// Convenience loader for all 7 bundled English resources from a directory URL.
  func loadEnglishResources(fromDirectory dir: URL, loadExtendedImmediately: Bool = false) throws {
    let fm = FileManager.default
    let glideURL = dir.appendingPathComponent("english_glide_words.txt")
    if fm.fileExists(atPath: glideURL.path) {
      try loadEnglishWords(contentsOf: glideURL)
    }
    let commonURL = dir.appendingPathComponent("english_common_words.txt")
    if fm.fileExists(atPath: commonURL.path) {
      try loadCommonEnglishWords(contentsOf: commonURL)
    }
    let bigramsURL = dir.appendingPathComponent("english_bigrams.tsv")
    if fm.fileExists(atPath: bigramsURL.path) {
      try loadEnglishBigrams(contentsOf: bigramsURL)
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
        try? self.loadSpellEnglishWords(contentsOf: spellURL)
      }
      if fm.fileExists(atPath: quietURL.path) {
        try? self.loadQuietEnglishWords(contentsOf: quietURL)
      }
    }
    if loadExtendedImmediately {
      loadExtended()
    } else {
      setLazySpellLoader(loadExtended)
    }
  }

  /// Convenience loader for all 7 bundled English resources from a `Bundle`.
  func loadEnglishResources(
    from bundle: Bundle = .main,
    subdirectory: String? = nil,
    loadExtendedImmediately: Bool = false
  ) throws {
    if let u = bundle.url(forResource: "english_glide_words", withExtension: "txt", subdirectory: subdirectory) {
      try loadEnglishWords(contentsOf: u)
    }
    if let u = bundle.url(forResource: "english_common_words", withExtension: "txt", subdirectory: subdirectory) {
      try loadCommonEnglishWords(contentsOf: u)
    }
    if let u = bundle.url(forResource: "english_bigrams", withExtension: "tsv", subdirectory: subdirectory) {
      try loadEnglishBigrams(contentsOf: u)
    }
    if let u = bundle.url(forResource: "english_pronunciations", withExtension: "tsv", subdirectory: subdirectory) {
      try loadPronunciations(contentsOf: u)
    }
    if let u = bundle.url(forResource: "abbreviations", withExtension: "txt", subdirectory: subdirectory) {
      try loadAbbreviations(contentsOf: u)
    }
    let spellURL = bundle.url(forResource: "english_spell_words", withExtension: "txt", subdirectory: subdirectory)
    let quietURL = bundle.url(forResource: "english_quiet_words", withExtension: "bin", subdirectory: subdirectory)
    let loadExtended: () -> Void = { [weak self] in
      guard let self = self else { return }
      if let u = spellURL { try? self.loadSpellEnglishWords(contentsOf: u) }
      if let u = quietURL { try? self.loadQuietEnglishWords(contentsOf: u) }
    }
    if loadExtendedImmediately {
      loadExtended()
    } else {
      setLazySpellLoader(loadExtended)
    }
  }

  func loadEnglishWords(contentsOf url: URL) throws {
    try loadEnglishWords(text: String(contentsOf: url, encoding: .utf8))
  }

  func loadEnglishWords(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadEnglishWords(text: text)
    }
  }

  /// Loads `english_glide_words.txt` (`dedupedKeys\tenglish\tml1[\tml2...]\trarity`).
  func loadEnglishWords(text: String) {
    var exact = [String: [String]]()
    exact.reserveCapacity(2048)
    var reverse = [String: String]()
    reverse.reserveCapacity(2048)
    var curated = [String: EnglishEntry]()
    curated.reserveCapacity(2048)
    var loanForms = Set<String>()
    loanForms.reserveCapacity(4096)
    var rarity = [String: Int]()
    rarity.reserveCapacity(2048)

    Self.forEachLine(in: text) { line in
      if line.isEmpty { return }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
      if parts.count < 3 { return }
      let en = String(parts[1])
      var end = parts.count
      if let first = parts[end - 1].utf8.first, first >= 48 && first <= 57,
        let r = Int(parts[end - 1].trimmingCharacters(in: .whitespaces))
      {
        end -= 1
        rarity[en] = r
      }
      if end <= 2 { return }
      var mls: [String] = []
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
            if ml.isEmpty || EnglishEndings.isAcronym(ml) { continue }
            Self.addLoanReverse(&reverse, ml: ml, en: en)
          }
        }
        if let entry = Self.englishEntry(en, prior: Self.englishPrior(Self.englishCuratedF)) {
          curated[en] = entry
        }
      }
    }
    englishByExact = exact
    loanToEnglish = reverse
    curatedEnglish = curated
    curatedLoanForms = loanForms
    rarityInMalayalam = rarity
    indexEnglishByEnds()
    indexAbbreviations()
    if commonEnglish.isEmpty {
      rebuildEnglishEngineIndex()
    }
  }

  private static func addLoanReverse(_ reverse: inout [String: String], ml: String, en: String) {
    let ingFull = "\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}" // ◌ിംഗ്
    let ingShort = "\u{0D3F}\u{0D19}\u{0D4D}" // ◌ിങ്
    let ntaOld = "\u{0D28}\u{0D4D}\u{0D31}" // ന്റ
    let ntaNew = "\u{0D7B}\u{0D4D}\u{0D31}" // ൻ്റ

    if reverse[ml] == nil { reverse[ml] = en }
    if utf16EndsWith(ml, ingFull) {
      let alt = utf16Sub(ml, 0, ml.utf16.count - 4) + ingShort
      if reverse[alt] == nil { reverse[alt] = en }
    } else if utf16EndsWith(ml, ingShort) {
      let alt = utf16Sub(ml, 0, ml.utf16.count - 3) + ingFull
      if reverse[alt] == nil { reverse[alt] = en }
    }
    if utf16Contains(ml, ntaOld) {
      let alt = utf16Replace(ml, ntaOld, ntaNew)
      if reverse[alt] == nil { reverse[alt] = en }
      if utf16EndsWith(alt, ingFull) {
        let alt2 = utf16Sub(alt, 0, alt.utf16.count - 4) + ingShort
        if reverse[alt2] == nil { reverse[alt2] = en }
      }
    } else if utf16Contains(ml, ntaNew) {
      let alt = utf16Replace(ml, ntaNew, ntaOld)
      if reverse[alt] == nil { reverse[alt] = en }
      if utf16EndsWith(alt, ingFull) {
        let alt2 = utf16Sub(alt, 0, alt.utf16.count - 4) + ingShort
        if reverse[alt2] == nil { reverse[alt2] = en }
      }
    }
  }

  func loadCommonEnglishWords(contentsOf url: URL) throws {
    try loadCommonEnglishWords(text: String(contentsOf: url, encoding: .utf8))
  }

  func loadCommonEnglishWords(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadCommonEnglishWords(text: text)
    }
  }

  func loadCommonEnglishWords(text: String) {
    var common = [String: EnglishEntry]()
    common.reserveCapacity(28_000)
    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { return }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else { return }
      let word = String(line[..<tab])
      let rest = line[line.utf8.index(after: tab)...].trimmingCharacters(in: .whitespaces)
      guard let f = Int(rest) else { return }
      let lower = Self.asciiLowerCase(word)
      if common[lower] == nil, let entry = Self.englishEntry(word, prior: Self.englishPrior(f)) {
        common[lower] = entry
      }
    }
    let shorthandPrior = Self.englishPrior(172)
    for sh in Self.smsShorthand {
      if common[sh] == nil, let entry = Self.englishEntry(sh, prior: shorthandPrior) {
        common[sh] = entry
      }
    }
    var bare = [String: EnglishEntry]()
    bare.reserveCapacity(256)
    for (lower, entry) in common {
      if !lower.utf8.contains(39) { continue } // '\''
      let letters = lower.replacingOccurrences(of: "'", with: "")
      if letters.utf16.count >= 2
        && Self.toPureAsciiLower(letters) != nil
        && common[letters] == nil
      {
        if let had = bare[letters] {
          if entry.prior < had.prior { bare[letters] = entry }
        } else {
          bare[letters] = entry
        }
      }
    }
    commonEnglish = common
    englishWithoutApostrophe = bare
    indexEnglishByEnds()
    indexAbbreviations()
    rebuildEnglishEngineIndex()
  }

  func loadSpellEnglishWords(contentsOf url: URL) throws {
    try loadSpellEnglishWords(text: String(contentsOf: url, encoding: .utf8))
  }

  func loadSpellEnglishWords(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadSpellEnglishWords(text: text)
    }
  }

  func loadSpellEnglishWords(text: String) {
    var lows = [String]()
    var disps = [String]()
    var pris = [Int]()
    lows.reserveCapacity(52_000)
    disps.reserveCapacity(52_000)
    pris.reserveCapacity(52_000)
    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { return }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else { return }
      let word = String(line[..<tab])
      let rest = line[line.utf8.index(after: tab)...].trimmingCharacters(in: .whitespaces)
      guard let f = Int(rest) else { return }
      let lower = Self.asciiLowerCase(word)
      if commonEnglish[lower] != nil || curatedEnglish[lower] != nil { return }
      lows.append(lower)
      disps.append(word)
      pris.append(Self.englishPrior(f))
    }
    englishEngineStorage.indexSpell(lowers: lows, displays: disps, priors: pris)
  }

  func loadQuietEnglishWords(contentsOf url: URL) throws {
    try englishEngineStorage.loadQuietWords(contentsOf: url)
  }

  func loadQuietEnglishWords(data: Data) throws {
    try englishEngineStorage.loadQuietWords(data: data)
  }

  func loadEnglishBigrams(contentsOf url: URL) throws {
    try englishEngineStorage.loadBigrams(contentsOf: url)
  }

  func loadEnglishBigrams(data: Data) {
    englishEngineStorage.loadBigrams(data: data)
  }

  func loadEnglishBigrams(text: String) {
    englishEngineStorage.loadBigrams(text: text)
  }

  func loadPronunciations(contentsOf url: URL) throws {
    try loadPronunciations(text: String(contentsOf: url, encoding: .utf8))
  }

  func loadPronunciations(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadPronunciations(text: text)
    }
  }

  func loadPronunciations(text: String) {
    var loaded = [String: String]()
    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { return }
      guard let tab = line.utf8.firstIndex(of: 9), tab > line.startIndex else { return }
      let next = line.utf8.index(after: tab)
      guard next < line.endIndex else { return }
      loaded[String(line[..<tab])] = String(line[next...])
    }
    pronunciations = loaded
  }

  func loadAbbreviations(contentsOf url: URL) throws {
    try loadAbbreviations(text: String(contentsOf: url, encoding: .utf8))
  }

  func loadAbbreviations(data: Data) {
    if let text = String(data: data, encoding: .utf8) {
      loadAbbreviations(text: text)
    }
  }

  func loadAbbreviations(text: String) {
    var loaded = [String: Int]()
    loaded.reserveCapacity(2048)
    Self.forEachLine(in: text) { line in
      if line.isEmpty || line.utf8.first == 35 { return }
      guard let space = line.utf8.firstIndex(of: 32), space > line.startIndex else { return }
      let after = line.utf8.index(after: space)
      guard let cost = Int(line[after...].trimmingCharacters(in: .whitespaces)) else { return }
      loaded[String(line[..<space])] = cost
    }
    abbreviations = loaded
    indexAbbreviations()
  }

  private static func abbrEnglishPrior16(_ cost16: Int) -> Int {
    max(76, cost16 - 52)
  }

  func indexAbbreviations() {
    if abbreviations.isEmpty {
      abbrevByLetters = [:]
      abbrevMlToEn = [:]
      abbrevsByEnds = [:]
      return
    }
    var byLetters = [String: AbbrevEntry]()
    byLetters.reserveCapacity(1024)
    var mlToEn = [String: String]()
    mlToEn.reserveCapacity(1024)
    var byEnds = [Int: [AbbrevEntry]]()
    byEnds.reserveCapacity(512)
    for (letters, cost16) in abbreviations {
      let lLen = letters.utf16.count
      if lLen < 2 { continue }
      if lLen == 2
        && (cost16 > 200
          || MessageLanguage.isGrammar(letters)
          || (!WordShape.hasNoVowel(letters) && commonEnglish[letters] != nil))
      {
        continue
      }
      guard let ee = Self.englishEntry(letters, prior: 0) else { continue }
      let ml = LetterNames.spell(letters)
      let entry = AbbrevEntry(
        letters: letters,
        malayalam: ml,
        keys: ee.keys,
        cost16: cost16,
        englishPrior16: Self.abbrEnglishPrior16(cost16)
      )
      byLetters[letters] = entry
      if let prev = mlToEn[ml], let prevCost = abbreviations[prev] {
        if cost16 < prevCost { mlToEn[ml] = letters }
      } else {
        mlToEn[ml] = letters
      }
      let bk = (Int(ee.keys[0]) << 5) | Int(ee.keys[ee.keys.count - 1])
      byEnds[bk, default: []].append(entry)
    }
    abbrevByLetters = byLetters
    abbrevMlToEn = mlToEn
    abbrevsByEnds = byEnds
  }

  func indexEnglishByEnds() {
    var words = curatedEnglish
    for (k, v) in commonEnglish {
      words[k] = v
    }
    let ps = englishEngineStorage.personal()
    for i in 0..<ps.lowers.count {
      let low = ps.lowers[i]
      let existing = words[low]
      if existing == nil || ps.prior16[i] < existing!.prior {
        if let pe = Self.englishEntry(ps.displays[i], prior: ps.prior16[i]) {
          words[low] = pe
        }
      }
    }
    var byEnds = [Int: [EnglishEntry]]()
    byEnds.reserveCapacity(1024)
    for e in words.values {
      let bk = (Int(e.keys[0]) << 5) | Int(e.keys[e.keys.count - 1])
      byEnds[bk, default: []].append(e)
    }
    englishByEnds = byEnds
  }

  private func rebuildEnglishEngineIndex() {
    var words = curatedEnglish
    for (k, v) in commonEnglish {
      words[k] = v
    }
    var lows = [String]()
    var disps = [String]()
    var pris = [Int]()
    lows.reserveCapacity(words.count)
    disps.reserveCapacity(words.count)
    pris.reserveCapacity(words.count)
    for (k, v) in words {
      lows.append(k)
      disps.append(v.english)
      pris.append(v.prior)
    }
    englishEngineStorage.index(lowers: lows, displays: disps, priors: pris)
  }

  func initVerbMorphologyIndex() {
    for i in 0..<wordCount {
      let start = Int(wOff[i])
      let len = Int(wOff[i + 1]) - start
      if len < 4 { continue }
      let last = wPool[start + len - 1]
      let prev = wPool[start + len - 2]
      if prev == 0x0D3E && last == 0x0D7B { // ാൻ
        let stem = wPool.string(from: start, to: start + len - 2)
        if isAttestedVerbStem(stem, checkInfinitive: false) {
          setVerbInfinitive(i)
        }
      } else if prev == 0x0D23 && last == 0x0D02 { // ണം
        let stem = wPool.string(from: start, to: start + len - 2)
        if isAttestedVerbStem(stem, checkInfinitive: true) {
          setVerbNam(i)
        }
      }
    }
    for t in 0..<templateCount {
      let w = Int(tWord[t])
      if !isVerbNam(w) { continue }
      var stemLen = templateStemLen(t)
      let off = templateOff(t)
      while stemLen > 2 && templateKey(off + stemLen - 1) == 0 { // 'a' - 'a'
        stemLen -= 1
      }
      if stemLen < 2 { continue }
      let firstKey = Int(templateKey(off))
      let keys = copyTemplateKeys(off: off, len: stemLen)
      modalStemsByStart[firstKey].append(ModalStem(wordIdx: w, keys: keys, pen: Int(tPen[t])))
    }
    for i in 0..<Self.modalNaGlideSpecs.count {
      let spec = Self.modalNaGlideSpecs[i]
      let pen = Self.modalNaGlidePen[i]
      let ml = spec[0]
      for k in 1..<spec.count {
        let ks = spec[k]
        var bytes = [UInt8]()
        bytes.reserveCapacity(ks.utf8.count)
        for ch in ks.utf8 {
          bytes.append(ch &- 97)
        }
        let last = Int(bytes[bytes.count - 1])
        modalTailsByEnd[last].append(ModalTail(ml: ml, keys: bytes, pen: pen))
      }
    }
  }

  private func isAttestedVerbStem(_ stem: String, checkInfinitive: Bool) -> Bool {
    if stem.utf16.count < 2 { return false }
    if checkInfinitive && findWord(stem + "\u{0D3E}\u{0D7B}") >= 0 { return true }
    if !checkInfinitive && findWord(stem + "\u{0D23}\u{0D02}") >= 0 { return true }
    return findWord(stem + "\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}") >= 0
      || findWord(stem + "\u{0D41}\u{0D15}") >= 0
  }

  /// Puts the spellings of the word list in dictionary order within each first key, and notes how
  /// many letters each shares with the one before it, for `walkWords`.
  private func orderSpellings() {
    let n = templateCount
    var orderArr = [Int32](repeating: 0, count: n)
    var sharedArr = [UInt8](repeating: 0, count: n)
    for k in 0..<26 {
      let from = bucketStart[k * 26]
      let to = bucketStart[(k + 1) * 26]
      let count = to - from
      if count <= 0 { continue }
      var sorted = [UInt64](repeating: 0, count: count)
      for i in 0..<count {
        let t = from + i
        let off = templateOff(t)
        let len = templateLen(t)
        var start: UInt64 = 0
        for j in 1...8 {
          start = (start << 5) | (j < len ? UInt64(templateKey(off + j)) + 1 : 0)
        }
        sorted[i] = (start << 22) | UInt64(i)
      }
      sorted.sort()
      var before = -1
      var beforeOff = 0
      var beforeLen = 0
      for i in 0..<count {
        let t = from + Int(sorted[i] & 0x3FFFFF)
        orderArr[from + i] = Int32(t)
        let tOffCur = templateOff(t)
        let tLenCur = templateLen(t)
        var shared = 0
        if before >= 0 {
          let most = min(beforeLen, tLenCur)
          while shared < most && tKeys[beforeOff + shared] == tKeys[tOffCur + shared] {
            shared += 1
          }
        }
        sharedArr[from + i] = UInt8(truncatingIfNeeded: shared)
        before = t
        beforeOff = tOffCur
        beforeLen = tLenCur
      }
    }
    spellOrder = orderArr
    spellShared = sharedArr
    for c in 0..<endingsOf.count {
      var all: [Suffix] = []
      for e in 0..<26 {
        all.append(contentsOf: endingsBy[c][e])
      }
      endingsOf[c] = all
    }
  }

  // MARK: - Vocabulary & Handwriting Scoring Queries

  func isKnownEnglishHandwriting(_ word: String?) -> Bool {
    guard let word = word, !word.isEmpty else { return false }
    let lower = Self.asciiLowerCase(word.trimmingCharacters(in: .whitespacesAndNewlines))
    return commonEnglish[lower] != nil
      || curatedEnglish[lower] != nil
      || englishEngineStorage.contains(lower)
  }

  func isPersonalEnglishWord(_ word: String?) -> Bool {
    guard let word = word, !word.isEmpty else { return false }
    return englishEngineStorage.isPersonalWord(word.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  func englishBigramBonus16(prevWord: String?, nextWord: String?) -> Int {
    englishEngineStorage.bigramBonus16(prevWord: prevWord, nextWord: nextWord)
  }

  func isPersonalMalayalamWord(_ text: String?) -> Bool {
    guard let text = text, !text.isEmpty else { return false }
    return personalIndex(text.trimmingCharacters(in: .whitespacesAndNewlines)) >= 0
  }

  func isKnownMalayalamWordForFusion(_ text: String?) -> Bool {
    guard let text = text, !text.isEmpty else { return false }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if findWord(trimmed) >= 0 || personalIndex(trimmed) >= 0 { return true }
    if let sp = trimmed.firstIndex(of: " "), sp > trimmed.startIndex {
      let first = String(trimmed[..<sp])
      return findWord(first) >= 0 || personalIndex(first) >= 0
    }
    return false
  }

  func isLoanForm(_ word: String?) -> Bool {
    guard let word = word else { return false }
    return curatedLoanForms.contains(word)
  }

  func unigramCost16(_ c: UInt16) -> Int {
    let sym = symOfChar(c)
    if sym < 0 { return Self.lmUnseen16 }
    let idx = Self.findKey(lmKeys[0], Int32(sym))
    return idx >= 0 ? Int(lmCost[0][idx]) : Self.lmUnseen16
  }

  private static func combineLogMass16(_ a16: Int, _ b16: Int) -> Int {
    let lo = min(a16, b16)
    let hi = max(a16, b16)
    return javaRound(Double(lo) - 16.0 * log1p(exp(Double(lo - hi) / 16.0)))
  }

  func marginalSeqCost16(_ s: String) -> Int {
    let units = Array(s.utf16)
    let n = units.count
    if n == 0 { return -1 }
    var syms = [Int](repeating: 0, count: n)
    for i in 0..<n {
      let sym = symOfChar(units[i])
      if sym < 0 { return -1 }
      syms[i] = sym
    }
    var total = unigramCost16(units[0])
    for i in 1..<n {
      let maxOrd = min(5, i + 1)
      var bow = 0
      var step = Self.lmUnseen16
      var hitOrd = 0
      var o = maxOrd
      while o >= 1 {
        var key: Int64 = 0
        for j in (i - (o - 1))...i {
          key = key * Int64(Self.lmBase) + Int64(syms[j])
        }
        let idx = Self.findKey(lmKeys[o - 1], Int32(truncatingIfNeeded: key))
        if idx >= 0 {
          step = bow + Int(lmCost[o - 1][idx])
          hitOrd = o
          break
        }
        if o > 1 {
          var ctx: Int64 = 0
          for j in (i - (o - 1))..<i {
            ctx = ctx * Int64(Self.lmBase) + Int64(syms[j])
          }
          let cidx = Self.findKey(lmKeys[o - 2], Int32(truncatingIfNeeded: ctx))
          if cidx >= 0 {
            bow += Int(lmBow[o - 2][cidx])
          }
        }
        o -= 1
      }
      if hitOrd == 0 {
        step = bow + Self.lmUnseen16
      }
      if i >= 2 && syms[i - 1] == viramaSym && hitOrd < 3 {
        step += 48
      }
      total += step
    }
    return total
  }

  func handwritingCharPrior(_ glyph: String?) -> Float {
    guard let glyph = glyph, !glyph.isEmpty else { return 0 }
    if glyph == "\u{0D4A}" || glyph == "\u{0D4B}" { return -2.5 }
    let units = Array(glyph.utf16)
    if units.count == 1 {
      let c = units[0]
      if c >= 0x0D66 && c <= 0x0D6F { return -1.8 }
      if symOfChar(c) < 0 { return -2.4 }
      var u = unigramCost16(c)
      if c == 0x0D46 {
        u = Self.combineLogMass16(Self.combineLogMass16(u, unigramCost16(0x0D4A)), unigramCost16(0x0D48))
      } else if c == 0x0D47 {
        u = Self.combineLogMass16(u, unigramCost16(0x0D4B))
      } else if c == 0x0D3E {
        u = Self.combineLogMass16(Self.combineLogMass16(u, unigramCost16(0x0D4A)), unigramCost16(0x0D4B))
      }
      if u <= 136 {
        return (64.0 - Float(u)) / 16.0 * 0.15
      }
      return max(-2.4, (64.0 - 136.0) / 16.0 * 0.15 + (136.0 - Float(u)) / 16.0 * 0.50)
    }
    let seq16 = marginalSeqCost16(glyph)
    if seq16 < 0 { return -2.4 }
    if seq16 <= 96 { return 0 }
    if seq16 <= 120 { return (96.0 - Float(seq16)) / 16.0 * 0.14 }
    return max(-2.25, (96.0 - 120.0) / 16.0 * 0.14 + (120.0 - Float(seq16)) / 16.0 * 0.44)
  }

  func handwritingCharTransition(_ leftContext: String?, _ text: String?) -> Float {
    guard let text = text, !text.isEmpty else { return 0 }
    var hist = 0
    if let left = leftContext, !left.isEmpty {
      let lUnits = Array(left.utf16)
      let end = lUnits.count
      var start = end
      while start > 0 && symOfChar(lUnits[start - 1]) >= 0 && end - start < 4 {
        start -= 1
      }
      for i in start..<end {
        hist = Self.pushHist(hist, symOfChar(lUnits[i]))
      }
    }
    let cost16 = lmCostOfText(hist, text)
    let natsPerChar = Float(cost16) / (16.0 * Float(text.utf16.count))
    return max(-1.6, min(0.45, (3.6 - natsPerChar) * 0.28))
  }

  func handwritingWordBonus(_ text: String?) -> Float {
    guard let text = text, text.utf16.count >= 2 else { return 0 }
    let w = findWord(text)
    if w >= 0 {
      let wc = Int(wCost[w])
      return max(0.20, 1.60 - Float(wc) / 160.0)
    }
    if personalIndex(text) >= 0 { return 1.0 }
    let tLen = text.utf16.count
    if tLen >= 3 {
      var buf = [Int](repeating: 0, count: 32)
      let n = wordPieces.split(text, into: &buf, at: 0)
      if n > 0 {
        let sw = wordPieces.cost(pieces: buf, count: n)
        let cpc = Float(sw) / (16.0 * Float(tLen))
        return max(-0.55, min(0.35, 0.45 - (cpc - 1.1) * 0.45))
      }
    }
    return 0
  }

  func shouldInsertSpaceBeforeHandwriting(_ leftBeforeCursor: String?, _ text: String?) -> Bool {
    guard let left = leftBeforeCursor, !left.isEmpty, let text = text, !text.isEmpty else {
      return false
    }
    let lUnits = Array(left.utf16)
    let tUnits = Array(text.utf16)
    let last = lUnits[lUnits.count - 1]
    if MalayalamText.isJavaWhitespace(last)
      || last == 40 || last == 91 || last == 123 || last == 34 || last == 39
      || last == 10 || last == 47 // ( [ { " ' \n /
    {
      return false
    }
    let first = tUnits[0]
    if Self.isMalayalamCombining(first)
      || first == 46 || first == 44 || first == 63 || first == 33 || first == 59
      || first == 58 || first == 41 || first == 93 || first == 125 // . , ? ! ; : ) ] }
    {
      return false
    }
    if !MalayalamText.isMalayalamBlock(last) && last != 0x200C && last != 0x200D {
      return true
    }
    if FormChooser.isLatin(text) { return true }
    if Self.trailingMalayalamLen(left) <= 0 { return true }
    let prev = cleanLeft(left)
    if prev.isEmpty { return false }
    let prevUnits = Array(prev.utf16)
    if prevUnits.count == 2 && prevUnits[1] == Self.virama && MalayalamText.isConsonant(prevUnits[0]) {
      return false
    }
    let joined = prev + text
    if findWord(joined) >= 0 || personalIndex(joined) >= 0 { return false }
    let prevAk = Self.countMalayalamAksharas(prev)
    let textAk = Self.countMalayalamAksharas(text)
    let pw = findWord(prev)
    let tw = findWord(text)
    let prevIsWord =
      (pw >= 0 && ((Int(wFlags[pw]) & Self.wfNoEndings) != 0 || Int(wCost[pw]) <= 196))
        || personalIndex(prev) >= 0
    let textIsWord = (tw >= 0 && Int(wCost[tw]) <= 196) || personalIndex(text) >= 0
    if prefixMass(joined, "") > 0.0 {
      if !(prevIsWord && textIsWord && prevAk >= 2 && textAk >= 2) {
        return false
      }
    }
    if textAk <= 1 {
      if prevIsWord && prevAk >= 2 && !MalayalamText.isAtomicChillu(first) {
        let closedPrev =
          (pw >= 0 && (Int(wFlags[pw]) & Self.wfNoEndings) != 0)
            || last == Self.anusvara
            || wordEndProbability(prev) >= 0.40
        if closedPrev { return true }
      }
      return false
    }
    if prevIsWord || prevAk >= 2 || last == Self.anusvara || last == Self.virama
      || MalayalamText.isAtomicChillu(last)
    {
      return true
    }
    return prevUnits.count == 1
      && (prev == "ആ" || prev == "ഈ" || (prevIsWord && wordEndProbability(prev) >= 0.40))
      && textIsWord
  }

  func isCompleteWordForAutoSpace(_ text: String?, allowUnlistedMultiAkshara: Bool) -> Bool {
    guard let text = text, !text.isEmpty else { return false }
    let units = Array(text.utf16)
    var end = units.count
    while end > 0 && (units[end - 1] == 0x200C || units[end - 1] == 0x200D) {
      end -= 1
    }
    if end == 0 { return false }
    let last = units[end - 1]
    if MalayalamText.isJavaWhitespace(last) { return false }
    let trimmed = end == units.count ? text : Self.utf16String(units, 0, end)
    let ml = cleanLeft(trimmed)
    if ml.isEmpty {
      return Self.isJavaLetterOrDigit(last)
    }
    let ak = Self.countMalayalamAksharas(ml)
    if ak < 2 {
      return (allowUnlistedMultiAkshara && (ml == "ആ" || ml == "ഈ"))
        || (findWord(ml) >= 0 && wordEndProbability(ml) >= 0.40)
    }
    if allowUnlistedMultiAkshara { return true }
    return findWord(ml) >= 0 || personalIndex(ml) >= 0 || wordEndProbability(ml) >= 0.40
  }

  static func countMalayalamAksharas(_ s: String?) -> Int {
    guard let s = s, !s.isEmpty else { return 0 }
    let units = Array(s.utf16)
    var count = 0
    var i = 0
    while i < units.count {
      let step = MalayalamText.nextAksharaStep(units, start: i)
      i += step > 0 ? step : 1
      count += 1
    }
    return count
  }

  func wordCostByte(_ word: String?) -> Int {
    guard let word = word, !word.isEmpty, wordCount > 0 else { return -1 }
    let idx = findWord(word)
    return idx >= 0 ? Int(wCost[idx]) : -1
  }

  func charLmSeqCost16(_ word: String?) -> Int {
    guard let word = word, !word.isEmpty else { return -1 }
    return marginalSeqCost16(word)
  }

  func wordContextCost16(leftContext: String?, word: String?) -> Int {
    guard let word = word, !word.isEmpty else { return -1 }
    var ctxBuf = [Int](repeating: 0, count: 48)
    var ctxLen = 0
    var prevWord = ""
    if let left = leftContext, !left.isEmpty {
      let prevWords = extractPrevWords(left, dropTrailingIncomplete: false)
      for pw in prevWords {
        ctxLen = wordPieces.split(pw, into: &ctxBuf, at: ctxLen)
      }
      if let last = prevWords.last {
        prevWord = last
      }
    }
    var candBuf = [Int](repeating: 0, count: 32)
    let candLen = wordPieces.split(word, into: &candBuf, at: 0)
    if candLen <= 0 { return -1 }
    var cost = wordPieces.cost(before: ctxBuf, beforeCount: ctxLen, pieces: candBuf, count: candLen)
    if !prevWord.isEmpty {
      cost -= personalBigramBonus(prevWord, word)
    }
    return max(0, cost)
  }

  func fuzzyWordNeighbors(_ query: String?, maxResults: Int) -> [String] {
    guard let query = query, wordCount > 0, maxResults > 0 else { return [] }
    let qUnits = Array(query.utf16)
    let qLen = qUnits.count
    if qLen < 3 { return [] }
    let prefLen = qLen >= 5 ? 3 : 2
    var lo = boundOf(Self.utf16String(qUnits, 0, prefLen), "", 0)
    var hi = boundOf(Self.utf16String(qUnits, 0, prefLen), "", 1)
    if hi - lo < maxResults * 4 && prefLen > 2 {
      lo = boundOf(Self.utf16String(qUnits, 0, 2), "", 0)
      hi = boundOf(Self.utf16String(qUnits, 0, 2), "", 1)
    }
    let limit = min(hi, lo + 8000)
    var prev = [Int](repeating: 0, count: qLen + 1)
    var curr = [Int](repeating: 0, count: qLen + 1)
    var bestIdx = [Int](repeating: 0, count: maxResults)
    var bestScore = [Int](repeating: 0, count: maxResults)
    var found = 0
    for i in lo..<limit {
      let off = Int(wOff[i])
      let wLen = Int(wOff[i + 1]) - off
      if abs(wLen - qLen) > 2 { continue }
      let d = boundedEditDistance(off: off, lenA: wLen, bUnits: qUnits, maxDist: 2, prev: &prev, curr: &curr)
      if d <= 0 || d > 2 { continue }
      let score = d * 400 + Int(wCost[i])
      if found < maxResults || score < bestScore[found - 1] {
        var pos = found < maxResults ? found : found - 1
        if found < maxResults { found += 1 }
        while pos > 0 && score < bestScore[pos - 1] {
          bestIdx[pos] = bestIdx[pos - 1]
          bestScore[pos] = bestScore[pos - 1]
          pos -= 1
        }
        bestIdx[pos] = i
        bestScore[pos] = score
      }
    }
    if found == 0 { return [] }
    var out: [String] = []
    out.reserveCapacity(found)
    for i in 0..<found {
      out.append(wordString(bestIdx[i]))
    }
    return out
  }

  private func boundedEditDistance(
    off: Int, lenA: Int, bUnits: [UInt16], maxDist: Int, prev: inout [Int], curr: inout [Int]
  ) -> Int {
    let lenB = bUnits.count
    for j in 0...lenB { prev[j] = j }
    for i in 1...lenA {
      let ca = wPool[off + i - 1]
      curr[0] = i
      var rowMin = i
      for j in 1...lenB {
        let cost = ca == bUnits[j - 1] ? 0 : 1
        let v = min(min(prev[j] + 1, curr[j - 1] + 1), prev[j - 1] + cost)
        curr[j] = v
        if v < rowMin { rowMin = v }
      }
      if rowMin > maxDist { return maxDist + 1 }
      for j in 0...lenB { prev[j] = curr[j] }
    }
    return prev[lenB]
  }

  // MARK: - Owner's Own Words Helpers

  func personalIndex(_ text: String) -> Int {
    let words = personal.words
    if words.isEmpty { return -1 }
    let target = Array(text.utf16)
    var lo = 0
    var hi = words.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let c = Self.compareUtf16(words[mid], target)
      if c < 0 {
        lo = mid + 1
      } else if c > 0 {
        hi = mid - 1
      } else {
        return mid
      }
    }
    return -1
  }

  func personalWordCostOf(_ text: String) -> Int {
    let idx = personalIndex(text)
    return idx >= 0 ? personal.cost[idx] : -1
  }

  func personalBigramBonus(_ prev: String, _ next: String) -> Int {
    if personal.bigramKeys.isEmpty || prev.isEmpty || next.isEmpty { return 0 }
    return personal.bigramBonusOf(Array(prev.utf16), Array(next.utf16))
  }

  func personalMorphemeBonus(_ piece: String) -> Int {
    if personal.morphemes.isEmpty || piece.isEmpty { return 0 }
    return personal.morphemeBonusOf(Array(piece.utf16))
  }

  func personalClusterBonus(_ text: String) -> Int {
    if personal.clusters.isEmpty { return 0 }
    let cls = GlidePersonal.extractClustersUnits(Array(text.utf16))
    var total = 0
    for c in cls {
      total += personal.clusterBonusOf(c)
      if total >= Self.personalClusterCap16 {
        return Self.personalClusterCap16
      }
    }
    return total
  }

  func lowerBoundPersonalBigram(_ prefix: [UInt16]) -> Int {
    var lo = 0
    var hi = personal.bigramKeys.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if Self.compareUtf16(personal.bigramKeys[mid], prefix) < 0 {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }

  /// Cost of the cheapest of the owner's words that starts with `a + b`, or `-1` when none does.
  /// Sets `personalExact` when one of them is exactly `a + b`.
  func personalPrefixCost(_ a: String, _ b: String) -> Int {
    personalExact = false
    let words = personal.words
    if words.isEmpty { return -1 }
    let q = Array((b.isEmpty ? a : a + b).utf16)
    var lo = 0
    var hi = words.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if Self.compareUtf16(words[mid], q) < 0 {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    var best = -1
    var i = lo
    while i < words.count && i < lo + 64 && Self.utf16StartsWithUnits(words[i], q) {
      if words[i].count == q.count {
        personalExact = true
      }
      if best < 0 || personal.cost[i] < best {
        best = personal.cost[i]
      }
      i += 1
    }
    return best
  }

  func personalJoinCost(_ kept: String, _ text: String) -> Int {
    let own = personalPrefixCost(kept, text)
    if own < 0 { return Self.intMax }
    joinBacked = true
    return Self.personalJoin16 + own / 8 + (personalExact ? 0 : Self.personalMore16)
  }

  func scorePersonal(_ s: Stroke, _ startIdx: Int, _ out: inout [Scored]) {
    let p = personal
    for i in 0..<p.words.count {
      guard let keys = p.keys[i], keys.count <= Self.maxKeyLen, Int(keys[0]) == startIdx else {
        continue
      }
      let fit = s.endsOn(Int(keys[keys.count - 1])) ? readCost(keys, keys.count, s) : -1
      if fit < 0 { continue }
      out.append(Scored(Self.utf16String(p.words[i]), 0, fit, p.cost[i], true, keys))
    }
  }

  func preferPersonal(_ known: inout [Scored]) {
    for i in 0..<known.count {
      let k = known[i]
      let at = personalIndex(k.text)
      if at >= 0 && personal.cost[at] < k.cost - k.fit {
        known[i] = Scored(k.text, k.deleteLeft, k.fit, personal.cost[at], true, k.keys)
      }
    }
  }

  // MARK: - Beam Search (Any Reading)

  func joinSeeds(_ left: String) -> [Hyp] {
    var seeds: [Hyp] = []
    seeds.reserveCapacity(8)
    let units = Array(left.utf16)
    let n = units.count
    let last = units[n - 1]
    let shorter = Self.utf16String(units, 0, n - 1)
    if last == Self.virama {
      seeds.append(seed(left, 0, "", Self.stJoinVirama, 0))
      seeds.append(seed(shorter, 1, "", Self.stOnset, 0))
      let before: UInt16 = n >= 2 ? units[n - 2] : 0
      let before2: UInt16 = n >= 3 ? units[n - 3] : 0
      if (before == 0x0D1F || before == 0x0D31) && before2 != Self.virama {
        sandhiGroup(&seeds, left, 0, [Self.utf16String([before])], 0)
      }
      return seeds
    }
    let coda = last == Self.anusvara || last == Self.visarga || (last >= 0x0D7A && last <= 0x0D7F)
    let plain = seed(left, 0, "", coda ? Self.stCoda : Self.stVowel, 0)
    plain.afterChilluN = (last == Self.chilluN)
    seeds.append(plain)
    switch last {
    case Self.anusvara:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D2E}", "\u{0D24}\u{0D4D}\u{0D24}", "\u{0D35}"], 0)
      seeds.append(seed(shorter, 1, "", Self.stAfterM, 0))
    case 0x0D7A:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D23}"], 0)
    case 0x0D7B:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D28}"], 0)
    case 0x0D7C:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D30}", "\u{0D31}"], 0)
    case 0x0D7D:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D32}"], 0)
    case 0x0D7E:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D33}"], 0)
    case 0x0D7F:
      sandhiGroup(&seeds, shorter, 1, ["\u{0D15}"], 0)
    case Self.visarga:
      break
    default:
      let back = last == 0x0D41 || last == 0x0D42 || last == 0x0D4A || last == 0x0D4B
        || last == 0x0D57 || last == 0x0D09 || last == 0x0D0A || last == 0x0D12
        || last == 0x0D13 || last == 0x0D14
      sandhiGroup(&seeds, left, 0, ["\u{0D2F}", "\u{0D35}"], back ? 2 : 1)
    }
    return seeds
  }

  private func sandhiGroup(
    _ seeds: inout [Hyp], _ kept: String, _ deleteLeft: Int, _ options: [String], _ usual: Int
  ) {
    let from = seeds.count
    var cheapest = Self.intMax
    for i in 0..<options.count {
      let h = seed(kept, deleteLeft, options[i], Self.stNeedSign, 0)
      if usual != 0 && usual != i + 1 {
        h.lm += Self.sandhiAlt16
      }
      cheapest = min(cheapest, h.lm)
      seeds.append(h)
    }
    for i in from..<seeds.count {
      let h = seeds[i]
      h.lm -= cheapest
      h.cost = h.lm
    }
  }

  private func seed(
    _ kept: String, _ deleteLeft: Int, _ prefix: String, _ state: Int, _ penalty: Int
  ) -> Hyp {
    let h = Hyp()
    h.state = state
    h.deleteLeft = deleteLeft
    h.ml = prefix
    h.hist = histOf(kept, kept.utf16.count)
    h.pen = penalty
    h.cost = penalty
    h.hash = Int64(deleteLeft * 7 + 1)
    for c in prefix.utf16 {
      let sym = symOfChar(c)
      let lc = lmCostOf(h.hist, sym)
      h.lm += lc
      h.cost += lc
      h.hist = Self.pushHist(h.hist, sym)
      h.hash = h.hash &* 31 &+ Int64(c)
    }
    return h
  }

  func beamSearch(_ s: Stroke, _ seeds: [Hyp], _ out: inout [Reading], wide: Bool = false) {
    let n = s.moments
    if n <= 0 { return }
    for i in 0..<seeds.count {
      seeds[i].seq = i
    }
    nextSeq = seeds.count
    var at = [[Hyp]?](repeating: nil, count: n)
    var best = [Int](repeating: Self.intMax, count: n)
    for seed in seeds {
      if seed.at == n - 1 && n > 0 {
        if at[n - 1] == nil { at[n - 1] = [] }
        at[n - 1]!.append(seed)
      } else {
        expand(s, seed, &at, &best)
      }
    }
    var minSeedEv = 0
    if wide && !seeds.isEmpty {
      minSeedEv = n
      for seed in seeds {
        minSeedEv = min(minSeedEv, max(0, seed.at))
      }
    }
    let remain = max(1, n - minSeedEv)
    let width = wide
      ? (remain <= 16 ? (Self.beamWidth + 12) : Self.beamWidth)
      : (n <= 12 ? Self.beamWidth : max(Self.minBeamWidth, Self.beamWidth * 12 / n))
    for e in 0..<n {
      guard var list = at[e] else { continue }
      if e == n - 1 {
        Self.prune(&list, width: wide ? (Self.beamWidth * 3) : (Self.beamWidth * 2))
        finish(list, &out)
        break
      }
      Self.prune(&list, width: width)
      for h in list {
        expand(s, h, &at, &best)
      }
      at[e] = nil
    }
  }

  static func hypByCost(_ a: Hyp, _ b: Hyp) -> Bool {
    if a.cost != b.cost { return a.cost < b.cost }
    if a.hash != b.hash { return a.hash < b.hash }
    if a.state != b.state { return a.state < b.state }
    return a.seq < b.seq
  }

  private static func prune(_ list: inout [Hyp], width: Int) {
    list.sort(by: hypByCost)
    var kept = 0
    for i in 0..<list.count {
      if kept >= width { break }
      let h = list[i]
      var dup = false
      for j in 0..<kept {
        let o = list[j]
        if o.hash == h.hash && o.state == h.state && o.lastKey == h.lastKey {
          dup = true
          break
        }
      }
      if !dup {
        list[kept] = h
        kept += 1
      }
    }
    if list.count > kept {
      list.removeSubrange(kept..<list.count)
    }
  }

  private func expand(_ s: Stroke, _ h: Hyp, _ at: inout [[Hyp]?], _ best: inout [Int]) {
    let state = h.state
    for type in 0..<Self.uTypes {
      let allowed: Bool
      switch state {
      case Self.stStart:
        allowed = (type == Self.uOnset || type == Self.uVindep)
      case Self.stOnset:
        allowed = (type == Self.uVsign || (type == Self.uVfinal && h.unit >= 0))
      case Self.stVowel:
        allowed = (type == Self.uOnset || type == Self.uCoda)
      case Self.stCoda, Self.stJoinVirama:
        allowed = (type == Self.uOnset)
      case Self.stNeedSign:
        allowed = (type == Self.uVsign)
      case Self.stAfterM:
        allowed = (type == Self.uOnset)
      default:
        allowed = false
      }
      if !allowed { continue }
      let byFirst = unitsBy[type]
      if h.lastKey >= 0 && state != Self.stAfterM {
        let units = byFirst[h.lastKey]
        for u in units {
          if uKeys[u].count >= 2 {
            matchRest(s, h, u, 1, h.at, 0, &at, &best)
          }
        }
      }
      var skipCost = 0
      var q = h.at + 1
      while q < s.moments {
        let lc = s.letterCount[q]
        for a in 0..<lc {
          let units = byFirst[s.letterKey[q][a]]
          if units.isEmpty { continue }
          let add = skipCost + s.letterCost[q][a]
          for u in units {
            if state == Self.stStart && (uFlags[u] & Self.ufNotInitial) != 0 {
              continue
            }
            var extra = add
            if state == Self.stAfterM && !uAfterM[u] {
              extra += Self.afterMOther16
            }
            matchRest(s, h, u, 1, q, extra, &at, &best)
          }
        }
        skipCost += s.skipCost[q]
        if s.isEdge(q) || skipCost > Self.skipMax16 {
          break
        }
        q += 1
      }
    }
  }

  private func matchRest(
    _ s: Stroke, _ h: Hyp, _ u: Int, _ j: Int, _ lastAt: Int, _ addCost: Int,
    _ at: inout [[Hyp]?], _ best: inout [Int]
  ) {
    let keys = uKeys[u]
    if j == keys.count {
      emit(h, u, lastAt, addCost, &at, &best)
      return
    }
    let want = Int(keys[j])
    var skipCost = 0
    var tried = 0
    var q = lastAt + 1
    while q < s.moments && tried < 2 {
      let lc = s.letterCount[q]
      for a in 0..<lc {
        if s.letterKey[q][a] == want {
          tried += 1
          matchRest(s, h, u, j + 1, q, addCost + skipCost + s.letterCost[q][a], &at, &best)
          break
        }
      }
      skipCost += s.skipCost[q]
      if skipCost > Self.skipMax16 { break }
      q += 1
    }
  }

  private func emit(
    _ h: Hyp, _ u: Int, _ moment: Int, _ addCost: Int, _ at: inout [[Hyp]?], _ best: inout [Int]
  ) {
    if moment < 0 { return }
    var ml = uMl[u]
    if h.afterChilluN && uType[u] == Self.uOnset && ml == Self.rraGeminate {
      ml = Self.viramaRra
    }
    var hist = h.hist
    var lm = 0
    var hash = h.hash
    for c in ml.utf16 {
      let sym = symOfChar(c)
      lm += lmCostOf(hist, sym)
      hist = Self.pushHist(hist, sym)
      hash = hash &* 31 &+ Int64(c)
    }
    hash = hash &* 31 &+ (ml.isEmpty ? 1 : 0)
    let cost = h.cost + addCost + uPen[u] + lm
    if best[moment] != Self.intMax && cost > best[moment] + Self.beamWindow16 {
      return
    }
    if cost < best[moment] {
      best[moment] = cost
    }
    let nh = Hyp()
    nh.parent = h
    nh.unit = u
    nh.ml = ml
    nh.at = moment
    nh.lastKey = Int(uKeys[u][uKeys[u].count - 1])
    nh.hist = hist
    nh.cost = cost
    nh.lm = h.lm + lm
    nh.pen = h.pen + uPen[u]
    nh.deleteLeft = h.deleteLeft
    nh.hash = hash
    nh.seq = nextSeq
    nextSeq += 1
    switch uType[u] {
    case Self.uOnset: nh.state = Self.stOnset
    case Self.uCoda: nh.state = Self.stCoda
    case Self.uVfinal: nh.state = Self.stEnd
    default: nh.state = Self.stVowel
    }
    if at[moment] == nil {
      at[moment] = []
      at[moment]!.reserveCapacity(32)
    }
    at[moment]!.append(nh)
  }

  private func finish(_ list: [Hyp], _ out: inout [Reading]) {
    var all: [Reading] = []
    all.reserveCapacity(list.count)
    for h in list {
      if h.state == Self.stJoinVirama || h.state == Self.stNeedSign
        || h.state == Self.stStart || h.state == Self.stAfterM
      {
        continue
      }
      var units = 0
      var textLen = 0
      var keyLen = 0
      var p: Hyp? = h
      while let cur = p {
        textLen += cur.ml.utf16.count
        if cur.unit >= 0 {
          units += 1
          keyLen += uKeys[cur.unit].count
        }
        p = cur.parent
      }
      var text = [UInt16](repeating: 0, count: textLen + 1)
      var keys = [UInt8](repeating: 0, count: keyLen)
      var tp = textLen
      var kp = keyLen
      p = h
      while let cur = p {
        let mlUnits = Array(cur.ml.utf16)
        tp -= mlUnits.count
        for j in 0..<mlUnits.count {
          text[tp + j] = mlUnits[j]
        }
        if cur.unit >= 0 {
          let uk = uKeys[cur.unit]
          kp -= uk.count
          for j in 0..<uk.count {
            keys[kp + j] = uk[j]
          }
        }
        p = cur.parent
      }
      var outLen = 0
      for k in 0..<keyLen {
        if outLen == 0 || keys[outLen - 1] != keys[k] {
          keys[outLen] = keys[k]
          outLen += 1
        }
      }
      if outLen < 2 || outLen > Self.maxKeyLen || units == 0 {
        continue
      }
      var r = Reading()
      r.lm = h.lm
      var endHist = h.hist
      if h.state == Self.stOnset {
        text[textLen] = Self.virama
        textLen += 1
        r.lm += lmCostOf(endHist, viramaSym)
        endHist = Self.pushHist(endHist, viramaSym)
      }
      r.text = Self.utf16String(text, 0, textLen)
      r.keys = Array(keys[0..<outLen])
      r.deleteLeft = h.deleteLeft
      r.pen = h.pen
      r.endPen = endCost(r.text, endHist)
      r.beamCost = h.cost + r.endPen
      r.seq = h.seq
      all.append(r)
    }
    all.sort { a, b in
      if a.beamCost != b.beamCost { return a.beamCost < b.beamCost }
      let c = Self.utf16Compare(a.text, b.text)
      if c != 0 { return c < 0 }
      if a.deleteLeft != b.deleteLeft { return a.deleteLeft < b.deleteLeft }
      return a.seq < b.seq
    }
    for i in 0..<all.count {
      if out.count >= Self.maxReadings { break }
      out.append(all[i])
    }
  }

  // MARK: - Priors: Language Model, Lexicon, Stems, Sandhi

  func lmCostOf(_ hist: Int, _ sym: Int) -> Int {
    if sym < 0 { return Self.lmUnseen16 }
    let key = UInt64(bitPattern: Int64(hist) * Int64(Self.lmBase) + Int64(sym) + 1)
    let slot = Int((key &* 0x9E3779B97F4A7C15) >> 50)
    if lmMemoKey[slot] == key {
      return Int(lmMemoCost[slot])
    }
    let cost = lmLookup(hist, sym)
    lmMemoKey[slot] = key
    lmMemoCost[slot] = Int16(truncatingIfNeeded: cost)
    return cost
  }

  private func lmLookup(_ hist: Int, _ sym: Int) -> Int {
    var cost = 0
    var ctx = hist
    var raw = Self.lmUnseen16
    var hit = false
    var n = 5
    while n >= 1 {
      let key32 = Int32(truncatingIfNeeded: Int64(ctx) * Int64(Self.lmBase) + Int64(sym))
      let idx = Self.findKey(lmKeys[n - 1], key32)
      if idx >= 0 {
        raw = cost + Int(lmCost[n - 1][idx])
        hit = true
        break
      }
      if n > 1 {
        let cidx = Self.findKey(lmKeys[n - 2], Int32(truncatingIfNeeded: ctx))
        if cidx >= 0 {
          cost += Int(lmBow[n - 2][cidx])
        }
        ctx = ctx % Self.pow84[n - 2]
      }
      n -= 1
    }
    if !hit {
      raw = cost + Self.lmUnseen16
    }
    if sym >= 2 && hist != 0 && raw > Self.lmFloorPen16 {
      let prev = hist % Self.lmBase
      if prev == viramaSym {
        let c3 = hist % Self.pow84[2]
        let key3 = Int32(truncatingIfNeeded: Int64(c3) * Int64(Self.lmBase) + Int64(sym))
        let i3 = Self.findKey(lmKeys[2], key3)
        if i3 >= 0 {
          raw = min(raw, Int(lmCost[2][i3]) + Self.lmFloorPen16)
        }
      } else if prev >= 2 {
        let i2 = Self.findKey(lmKeys[1], Int32(truncatingIfNeeded: prev * Self.lmBase + sym))
        if i2 >= 0 {
          raw = min(raw, Int(lmCost[1][i2]) + Self.lmFloorPen16)
        }
      }
    }
    return raw
  }

  @inline(__always)
  static func pushHist(_ hist: Int, _ sym: Int) -> Int {
    sym < 0 ? 0 : (hist % pow84[3]) * lmBase + sym
  }

  func histOf(_ text: String, _ len: Int) -> Int {
    let units = Array(text.utf16)
    var hist = 0
    let start = max(0, len - 4)
    let end = min(len, units.count)
    if start < end {
      for i in start..<end {
        hist = Self.pushHist(hist, symOfChar(units[i]))
      }
    }
    return hist
  }

  func lmCostOfText(_ hist: Int, _ text: String) -> Int {
    var cost = 0
    var h = hist
    for c in text.utf16 {
      let sym = symOfChar(c)
      cost += lmCostOf(h, sym)
      h = Self.pushHist(h, sym)
    }
    return cost
  }

  /// Binary search in an ascending zero-copy slice of unsigned 32-bit keys.
  @inline(__always)
  static func findKey(_ keys: MappedInt32Slice, _ key: Int32) -> Int {
    var lo = 0
    var hi = keys.count - 1
    let k = UInt32(bitPattern: key)
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let v = UInt32(bitPattern: keys[mid])
      if v < k {
        lo = mid + 1
      } else if v > k {
        hi = mid - 1
      } else {
        return mid
      }
    }
    return -1
  }

  /// Compares lexicon word `w` with the UTF-16 query `a + b`.
  func comparePrefix(_ w: Int, _ aUnits: [UInt16], _ bUnits: [UInt16]) -> Int {
    let off = Int(wOff[w])
    let wLen = Int(wOff[w + 1]) - off
    let aLen = aUnits.count
    let qLen = aLen + bUnits.count
    let n = min(wLen, qLen)
    for i in 0..<n {
      let qc = i < aLen ? aUnits[i] : bUnits[i - aLen]
      let wc = wPool[off + i]
      if wc != qc {
        return wc < qc ? -1 : 1
      }
    }
    return wLen >= qLen ? 0 : -1
  }

  func boundOf(_ a: String, _ b: String, _ bound: Int) -> Int {
    let aUnits = Array(a.utf16)
    let bUnits = b.isEmpty ? [UInt16]() : Array(b.utf16)
    var lo = 0
    var hi = wordCount
    while lo < hi {
      let mid = (lo + hi) >> 1
      if comparePrefix(mid, aUnits, bUnits) < bound {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }

  func prefixMass(_ a: String, _ b: String) -> Double {
    wCumAt(boundOf(a, b, 1)) - wCumAt(boundOf(a, b, 0))
  }

  func aksharaPrefixMass(_ a: String, _ b: String) -> Double {
    var mass = prefixMass(a, b)
    if mass <= 0.0 { return 0.0 }
    let tail = b.isEmpty ? a : b
    if tail.isEmpty { return mass }
    let tUnits = Array(tail.utf16)
    let last = tUnits[tUnits.count - 1]
    if last >= 0x0D15 && last <= 0x0D39 {
      let q = b.isEmpty ? a : a + b
      let invalid = wCumAt(boundOf(q, "\u{0D58}", 0)) - wCumAt(boundOf(q, "\u{0D3E}", 0))
      mass = max(0.0, mass - invalid)
    }
    return mass
  }

  func findWord(_ word: String) -> Int {
    if word.isEmpty || wordCount == 0 { return -1 }
    let units = Array(word.utf16)
    var lo = 0
    var hi = wordCount
    let empty: [UInt16] = []
    while lo < hi {
      let mid = (lo + hi) >> 1
      if comparePrefix(mid, units, empty) < 0 {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    let same = lo < wordCount
      && (Int(wOff[lo + 1]) - Int(wOff[lo])) == units.count
      && comparePrefix(lo, units, empty) == 0
    return same ? lo : -1
  }

  func endCost(_ text: String, _ hist: Int) -> Int {
    let eos = lmCostOf(hist, Self.symEos)
    if text.isEmpty { return min(eos, Self.fragment16) }
    let units = Array(text.utf16)
    let last = units[units.count - 1]
    if last == Self.virama { return eos }
    if last >= 0x0D15 && last <= 0x0D39 {
      var pNonA = 0.0
      for sym in depMarkSyms {
        let c = lmCostOf(hist, sym)
        if c < massOfCost.count {
          pNonA += massOfCost[c]
        }
      }
      if pNonA > 0.70 {
        let inhCost = Self.cost16(max(0.01, 1.0 - pNonA))
        return min(eos, max(Self.fragment16, inhCost))
      }
    }
    return min(eos, Self.fragment16)
  }

  @inline(__always)
  static func cost16(_ p: Double) -> Int {
    javaRound(-log(p) * 16.0)
  }

  func cleanLeft(_ left: String?) -> String {
    guard let left = left, !left.isEmpty else { return "" }
    let units = Array(left.utf16)
    let end = units.count
    var startAt = end
    while startAt > 0 && symOfChar(units[startAt - 1]) >= 0 && end - startAt < 24 {
      startAt -= 1
    }
    return Self.utf16String(units, startAt, end)
  }

  @inline(__always)
  func symOfChar(_ c: UInt16) -> Int {
    (c >= 0x0D00 && c < 0x0D80) ? symOf[Int(c - 0x0D00)] : -1
  }

  func l2CalibrationAdj(_ text: String, _ prior0: Int, _ swBuf: inout [Int]) -> Int {
    var adj = Self.l2Bias16
    let cLen = wordPieces.split(text, into: &swBuf, at: 0)
    if cLen > 0 {
      let sm = wordPieces.cost(pieces: swBuf, count: cLen)
      adj += ((sm - prior0) * Self.l2SmNum) / 100
    }
    return adj
  }

  func stemSuffixCost(_ word: String, suffixOnly: Bool) -> Int {
    var best = -1
    let units = Array(word.utf16)
    let len = units.count
    var k = 1
    while k <= maxSuffixLen && k < len {
      let sufKey = Self.utf16String(units, len - k, len)
      if let sfs = suffixesByMl[sufKey] {
        let stemKey = Self.utf16String(units, 0, len - k)
        if let sts = stemsByMl[stemKey] {
          for sf in sfs {
            for st in sts {
              if sf.cls == st.cls {
                let c = (suffixOnly ? 0 : st.cost) + sf.cost + Self.l2_16
                if best < 0 || c < best {
                  best = c
                }
              }
            }
          }
        }
      }
      k += 1
    }
    return best
  }

  func joinPrior(
    _ left: String, _ deleteLeft: Int, _ kept: String, _ keptMass: Double, _ text: String, _ lm: Int
  ) -> Int {
    let pLm = exp(-Double(lm + endCost(text, histOfJoined(kept, text))) / 16.0)
    let pLex = keptMass > 0 ? aksharaPrefixMass(kept, text) / keptMass : 0.0
    var prior = Self.cost16(0.7 * pLex + 0.3 * pLm)
    var suffix = stemSuffixCost(kept + text, suffixOnly: true)
    let ending = endingCost(left, deleteLeft, text)
    if ending >= 0 && (suffix < 0 || ending < suffix) {
      suffix = ending
    }
    if suffix >= 0 {
      prior = min(prior, suffix)
    }
    joinBacked = pLex > 0 || suffix >= 0
    return prior
  }

  func endingCost(_ left: String, _ deleteLeft: Int, _ text: String) -> Int {
    let lUnits = Array(left.utf16)
    let n = lUnits.count
    let tUnits = Array(text.utf16)
    if n < 2 || tUnits.isEmpty { return -1 }
    let last = lUnits[n - 1]
    let before = lUnits[n - 2]
    let kind = Self.kindOf(last, before, n >= 3 ? lUnits[n - 3] : 0)
    let w = findWord(left)
    if w >= 0 && (Int(wFlags[w]) & Self.wfNoEndings) != 0 { return -1 }
    let first = tUnits[0]
    let cls: Int
    var extra = 0
    var ending = text
    switch kind {
    case Self.kM:
      if deleteLeft != 1 { return -1 }
      cls = 0
    case Self.kChillu, Self.kChilluN:
      if deleteLeft == 0 {
        if kind != Self.kChilluN { return -1 }
        cls = 2
      } else {
        if last == 0x0D7C {
          if first != 0x0D30 && first != 0x0D31 { return -1 }
          let rra = w >= 0 ? (Int(wFlags[w]) & Self.wfOpensRra) != 0 : !Self.endsLikeNativePlural(left)
          if (first == 0x0D31) != rra { extra = Self.unusualOpening16 }
        } else if first != Self.openOf(last) {
          return -1
        }
        cls = 1
        ending = Self.utf16String(tUnits, 1, tUnits.count)
      }
    case Self.kVirama, Self.kViramaT:
      if deleteLeft == 1 {
        cls = 1
      } else if kind == Self.kViramaT && first == before {
        cls = 3
        ending = Self.utf16String(tUnits, 1, tUnits.count)
      } else {
        return -1
      }
    case Self.kI, Self.kU, Self.kA:
      if deleteLeft != 0 { return -1 }
      cls = Self.classOfKind(kind)
    default:
      return -1
    }
    guard let sfs = suffixesByMl[ending] else { return -1 }
    let letter = Self.classLetters[cls]
    var best = -1
    for sf in sfs {
      if sf.cls == letter && (best < 0 || sf.cost < best) {
        best = sf.cost
      }
    }
    if best < 0 { return -1 }
    let inflects = w >= 0 ? min(Int(wInfl[w]), 48) : Self.unknownInflect16
    return best + Self.l2_16 + extra + inflects
  }

  static func endsLikeNativePlural(_ word: String) -> Bool {
    utf16EndsWith(word, "\u{0D2E}\u{0D3E}\u{0D7C}")
      || utf16EndsWith(word, "\u{0D15}\u{0D3E}\u{0D7C}")
      || utf16EndsWith(word, "\u{0D35}\u{0D7C}")
      || utf16EndsWith(word, "\u{0D2F}\u{0D7C}")
      || utf16EndsWith(word, "\u{0D15}\u{0D4D}\u{0D15}\u{0D7C}")
      || utf16EndsWith(word, "\u{0D24}\u{0D4D}\u{0D24}\u{0D7C}")
  }

  func knownFormCost(_ text: String) -> Int {
    let a = stemSuffixCost(text, suffixOnly: false)
    let b = lexiconEndingCost(text)
    let c = modalVerbCost(text)
    let best = a < 0 ? b : (b < 0 ? a : min(a, b))
    return c < 0 ? best : (best < 0 ? c : min(best, c))
  }

  func modalVerbCost(_ text: String) -> Int {
    let units = Array(text.utf16)
    let len = units.count
    var best = -1
    for i in 0..<Self.modalNaGlideSpecs.count {
      let tail = Self.modalNaGlideSpecs[i][0]
      let tl = tail.utf16.count
      if len <= tl + 2 || !Self.utf16EndsWith(text, tail) || units[len - tl - 1] != 0x0D23 {
        continue
      }
      let baseWord = Self.utf16String(units, 0, len - tl) + "\u{0D02}"
      let w = findWord(baseWord)
      if w >= 0 && isVerbNam(w) {
        let c = Int(wCost[w]) + Self.l2_16 + Self.modalNaGlidePen[i]
        if best < 0 || c < best { best = c }
      }
    }
    return best
  }

  func lexiconEndingCost(_ text: String) -> Int {
    var best = -1
    let units = Array(text.utf16)
    let len = units.count
    var k = 1
    while k <= maxSuffixLen && k <= len - 2 {
      let suf = Self.utf16String(units, len - k, len)
      if let sfs = suffixesByMl[suf] {
        let rl = len - k
        let rest = Self.utf16String(units, 0, rl)
        let restLast = units[rl - 1]
        for sf in sfs {
          var c = -1
          switch sf.cls {
          case UInt8(ascii: "M"):
            c = wordWithEnding(rest + "\u{0D02}", Self.kM, Self.kM, sf.cost, 0)
          case UInt8(ascii: "I"):
            c = wordWithEnding(rest, Self.kI, Self.kI, sf.cost, 0)
          case UInt8(ascii: "U"):
            c = wordWithEnding(rest, Self.kU, Self.kU, sf.cost, 0)
          case UInt8(ascii: "A"):
            c = wordWithEnding(rest, Self.kA, Self.kA, sf.cost, 0)
          case UInt8(ascii: "N"):
            c = wordWithEnding(rest, Self.kChilluN, Self.kChilluN, sf.cost, 0, skipInfinitive: true)
          case UInt8(ascii: "T"):
            if rl >= 3 && units[rl - 2] == Self.virama && units[rl - 3] == restLast {
              c = wordWithEnding(
                Self.utf16String(units, 0, rl - 1), Self.kViramaT, Self.kViramaT, sf.cost, 0)
            }
          case UInt8(ascii: "C"):
            let chillu = Self.closeOf(restLast)
            if chillu != 0 {
              c = wordWithEnding(
                Self.utf16String(units, 0, rl - 1) + Self.utf16String([chillu]),
                Self.kChillu,
                Self.kChilluN,
                sf.cost,
                restLast,
                skipInfinitive: Self.isNominalOnlyChilluEnding(sf.ml),
                penalizeInfinitiveEe: sf.ml == "\u{0D47}"
              )
            }
            let v = wordWithEnding(rest + "\u{0D4D}", Self.kVirama, Self.kViramaT, sf.cost, 0)
            if v >= 0 && (c < 0 || v < c) { c = v }
          default:
            break
          }
          if c >= 0 && (best < 0 || c < best) { best = c }
        }
      }
      k += 1
    }
    return best
  }

  private func wordWithEnding(
    _ word: String,
    _ kindA: Int,
    _ kindB: Int,
    _ endingCost: Int,
    _ opened: UInt16,
    skipInfinitive: Bool = false,
    penalizeInfinitiveEe: Bool = false
  ) -> Int {
    let w = findWord(word)
    if w < 0 {
      return personalWithEnding(word, kindA, kindB, endingCost, opened)
    }
    let kind = wordKind(w)
    if kind != kindA && kind != kindB { return -1 }
    let isInf = isVerbInfinitive(w)
    if skipInfinitive && isInf { return -1 }
    var c = Int(wCost[w]) + Int(wInfl[w]) + endingCost + Self.l2_16
      + (penalizeInfinitiveEe && isInf ? 16 : 0)
    if opened == 0x0D30 || opened == 0x0D31 {
      let rra = (Int(wFlags[w]) & Self.wfOpensRra) != 0
      if (opened == 0x0D31) != rra { c += Self.unusualOpening16 }
    }
    return c
  }

  private func personalWithEnding(
    _ word: String, _ kindA: Int, _ kindB: Int, _ endingCost: Int, _ opened: UInt16
  ) -> Int {
    let units = Array(word.utf16)
    let n = units.count
    let at = (n >= 2 && !personal.words.isEmpty) ? personalIndex(word) : -1
    if at < 0 { return -1 }
    let kind = Self.kindOf(units[n - 1], units[n - 2], n >= 3 ? units[n - 3] : 0)
    if kind != kindA && kind != kindB { return -1 }
    var c = personal.cost[at] + Self.unknownInflect16 + endingCost + Self.l2_16
    if opened == 0x0D30 || opened == 0x0D31 {
      let rra = !Self.endsLikeNativePlural(word)
      if (opened == 0x0D31) != rra { c += Self.unusualOpening16 }
    }
    return c
  }

  func histOfJoined(_ a: String, _ b: String) -> Int {
    let au = Array(a.utf16)
    let bu = Array(b.utf16)
    let total = au.count + bu.count
    var hist = 0
    for i in max(0, total - 4)..<total {
      let c = i < au.count ? au[i] : bu[i - au.count]
      hist = Self.pushHist(hist, symOfChar(c))
    }
    return hist
  }

  func wordEndProbability(_ left: String) -> Double {
    let units = Array(left.utf16)
    let n = units.count
    if n == 0 { return 0.5 }
    let last = units[n - 1]
    let closes = last == Self.anusvara || last == Self.virama || (last >= 0x0D7A && last <= 0x0D7F)
    let stem = (closes && n > 1) ? Self.utf16String(units, 0, n - 1) : left
    let mass = prefixMass(stem, "")
    let w = findWord(left)
    let own = w >= 0 ? massOfCost[Int(wCost[w])] : 0.0
    var pEnd: Double
    if w >= 0 || mass > 0 {
      pEnd = (own + Self.endAlpha * (w >= 0 ? 0.6 : 0.15)) / (max(mass, own) + Self.endAlpha)
    } else {
      let eos = exp(-Double(lmCostOf(histOf(left, n), Self.symEos)) / 16.0)
      pEnd = min(0.9, max(0.05, eos))
    }
    if knownFormCost(left) >= 0 {
      pEnd = max(pEnd, 0.5)
    }
    return pEnd
  }

  // MARK: - Ending Class & Morphology Helpers

  static func classOfKind(_ kind: Int) -> Int {
    switch kind {
    case kM: return 0
    case kI: return 4
    case kU: return 5
    case kA: return 6
    default: return 1
    }
  }

  static func attach(_ word: String, kind: Int, cls: Int, ending: String) -> String {
    let units = Array(word.utf16)
    let n = units.count
    switch kind {
    case kM:
      return utf16String(units, 0, n - 1) + ending
    case kChillu, kChilluN:
      return cls == 2
        ? word + ending
        : utf16String(units, 0, n - 1) + utf16String([openOf(units[n - 1])]) + ending
    case kVirama, kViramaT:
      return cls == 3
        ? word + utf16String([units[n - 2]]) + ending
        : utf16String(units, 0, n - 1) + ending
    default:
      return word + ending
    }
  }

  static func openOf(_ chillu: UInt16) -> UInt16 {
    switch chillu {
    case 0x0D7A: return 0x0D23
    case 0x0D7B: return 0x0D28
    case 0x0D7D: return 0x0D32
    case 0x0D7E: return 0x0D33
    default: return 0x0D30
    }
  }

  static func closeOf(_ consonant: UInt16) -> UInt16 {
    switch consonant {
    case 0x0D23: return 0x0D7A
    case 0x0D28: return 0x0D7B
    case 0x0D30, 0x0D31: return 0x0D7C
    case 0x0D32: return 0x0D7D
    case 0x0D33: return 0x0D7E
    default: return 0
    }
  }

  static func kindOf(_ last: UInt16, _ before: UInt16, _ before2: UInt16) -> Int {
    if last == anusvara { return kM }
    if last == chilluN { return kChilluN }
    if last >= 0x0D7A && last <= 0x0D7E { return kChillu }
    if last == virama {
      let doubles = (before == 0x0D1F || before == 0x0D31) && before2 != virama
      return doubles ? kViramaT : kVirama
    }
    if last == 0x0D3F || last == 0x0D40 || last == 0x0D46 || last == 0x0D47 || last == 0x0D48
      || last == 0x0D07 || last == 0x0D08 || last == 0x0D0E || last == 0x0D0F || last == 0x0D10
    {
      return kI
    }
    if last == 0x0D41 || last == 0x0D42 || last == 0x0D4A || last == 0x0D4B
      || last == 0x0D57 || last == 0x0D4C
    {
      return kU
    }
    if (last >= 0x0D15 && last <= 0x0D39) || last == 0x0D3E || last == 0x0D05 || last == 0x0D06 {
      return kA
    }
    return kNone
  }

  static func isNominalOnlyChilluEnding(_ ml: String) -> Bool {
    switch ml {
    case "\u{0D46}",
      "\u{0D3F}\u{0D28}\u{0D46}",
      "\u{0D3F}\u{0D7B}\u{0D4D}\u{0D31}\u{0D46}",
      "\u{0D3F}\u{0D7B}\u{0D4D}\u{0D31}\u{0D46}\u{0D2F}\u{0D41}\u{0D02}",
      "\u{0D3F}\u{0D28}\u{0D4D}",
      "\u{0D3F}\u{0D28}\u{0D41}\u{0D02}",
      "\u{0D3F}\u{0D28}\u{0D4B}\u{0D1F}\u{0D4D}",
      "\u{0D4B}\u{0D1F}\u{0D4D}",
      "\u{0D41}\u{0D1F}\u{0D46}",
      "\u{0D41}\u{0D1F}\u{0D46}\u{0D2F}\u{0D41}\u{0D02}",
      "\u{0D41}\u{0D15}\u{0D33}\u{0D41}\u{0D1F}\u{0D46}",
      "\u{0D41}\u{0D15}\u{0D7E}",
      "\u{0D41}\u{0D15}\u{0D7E}\u{0D15}\u{0D4D}\u{0D15}\u{0D4D}",
      "\u{0D41}\u{0D15}\u{0D33}\u{0D3F}\u{0D7D}",
      "\u{0D41}\u{0D15}\u{0D33}\u{0D46}",
      "\u{0D41}\u{0D15}\u{0D33}\u{0D3E}\u{0D23}\u{0D4D}",
      "\u{0D3F}\u{0D32}\u{0D42}\u{0D1F}\u{0D46}",
      "\u{0D3F}\u{0D28}\u{0D3E}\u{0D7D}":
      return true
    default:
      return false
    }
  }

  static func canonicalChilluLOrNull(_ word: String?) -> String? {
    guard let word = word else { return nil }
    let units = Array(word.utf16)
    let len = units.count
    if len < 5 || units[len - 2] != 0x0D32 || units[len - 1] != virama {
      return nil
    }
    let prev = units[len - 3]
    if prev == virama { return nil }
    if prev == 0x0D3F {
      return utf16String(units, 0, len - 2) + "\u{0D7D}"
    }
    if prev == 0x0D3E && len >= 6 {
      let c4 = units[len - 4]
      if c4 != 0x0D2A && c4 != 0x0D15 && c4 != 0x0D35 && c4 != 0x0D1A {
        return utf16String(units, 0, len - 2) + "\u{0D7D}"
      }
      return nil
    }
    if prev == 0x0D47 && len >= 6 {
      return utf16String(units, 0, len - 2) + "\u{0D7D}"
    }
    return nil
  }

  static func isMalayalamCombining(_ c: UInt16) -> Bool {
    (c >= 0x0D3E && c <= 0x0D4D)
      || c == 0x0D57
      || c == 0x0D62
      || c == 0x0D63
      || (c >= 0x0D00 && c <= 0x0D03)
  }

  static func trailingMalayalamLen(_ left: String?) -> Int {
    guard let left = left, !left.isEmpty else { return 0 }
    let units = Array(left.utf16)
    let end = units.count
    var i = end
    while i > 0 && end - i < 40 {
      let c = units[i - 1]
      if ((c >= 0x0D00 && c < 0x0D80) && (c < 0x0D66 || c > 0x0D6F))
        || c == 0x200C
        || c == 0x200D
      {
        i -= 1
      } else {
        break
      }
    }
    return end - i
  }

  func extractPrevWords(_ left: String?, dropTrailingIncomplete: Bool) -> [String] {
    var words: [String] = []
    guard let left = left, !left.isEmpty else { return words }
    let units = Array(left.utf16)
    var end = units.count
    if dropTrailingIncomplete {
      while end > 0 && symOfChar(units[end - 1]) >= 0 {
        end -= 1
      }
    }
    var i = end
    while i > 0 && words.count < 3 {
      while i > 0 && symOfChar(units[i - 1]) < 0 {
        let sep = units[i - 1]
        if sep == 46 || sep == 63 || sep == 33 || sep == 10 { // . ? ! \n
          words.reverse()
          return words
        }
        i -= 1
      }
      let wEnd = i
      while i > 0 && symOfChar(units[i - 1]) >= 0 {
        i -= 1
      }
      if wEnd > i && wEnd - i <= 24 {
        words.append(Self.utf16String(units, i, wEnd))
      }
    }
    words.reverse()
    return words
  }

  // MARK: - English & Key Helpers

  static func asciiLowerCase(_ s: String) -> String {
    var needs = false
    for b in s.utf8 {
      if b >= 65 && b <= 90 { needs = true; break }
    }
    if !needs { return s }
    var out = Array(s.utf8)
    for i in 0..<out.count {
      if out[i] >= 65 && out[i] <= 90 { out[i] += 32 }
    }
    return String(decoding: out, as: UTF8.self)
  }

  static func asciiUpperCase(_ s: String) -> String {
    var needs = false
    for b in s.utf8 {
      if b >= 97 && b <= 122 { needs = true; break }
    }
    if !needs { return s }
    var out = Array(s.utf8)
    for i in 0..<out.count {
      if out[i] >= 97 && out[i] <= 122 { out[i] -= 32 }
    }
    return String(decoding: out, as: UTF8.self)
  }

  static func englishPrior(_ f: Int) -> Int {
    max(0, englishTopF - f) * 11 / 8
  }

  static func keysOfEnglish(_ word: String) -> [UInt8] {
    englishEntry(word, prior: 0)?.keys ?? []
  }

  static func englishEntry(_ english: String, prior: Int) -> EnglishEntry? {
    var keys = [UInt8]()
    keys.reserveCapacity(english.utf8.count)
    for raw in english.utf8 {
      var c = raw
      if c >= 65 && c <= 90 { c += 32 }
      if c < 97 || c > 122 { continue }
      let k = c - 97
      if keys.isEmpty || keys[keys.count - 1] != k {
        keys.append(k)
      }
    }
    if keys.count < 2 || keys.count > maxKeyLen { return nil }
    return EnglishEntry(english: english, keys: keys, prior: prior)
  }

  static func keyLetters(_ keys: [UInt8]?) -> String {
    guard let keys = keys, !keys.isEmpty else { return "" }
    var out = [UInt8](repeating: 0, count: keys.count)
    for i in 0..<keys.count {
      out[i] = 97 &+ keys[i]
    }
    return String(decoding: out, as: UTF8.self)
  }

  static func joinKeys(_ a: [UInt8], _ b: [UInt8]) -> [UInt8]? {
    let skip = (!a.isEmpty && !b.isEmpty && a[a.count - 1] == b[0]) ? 1 : 0
    let len = a.count + b.count - skip
    if len > maxKeyLen { return nil }
    var out = [UInt8]()
    out.reserveCapacity(len)
    out.append(contentsOf: a)
    if skip < b.count {
      out.append(contentsOf: b[skip..<b.count])
    }
    return out
  }

  func usualEnglish(_ lower: String) -> EnglishEntry? {
    commonEnglish[lower] ?? curatedEnglish[lower]
  }

  static func toPureAsciiLower(_ raw: String?) -> String? {
    guard let raw = raw, !raw.isEmpty else { return nil }
    let units = Array(raw.utf16)
    var buf = [UInt8](repeating: 0, count: units.count)
    for i in 0..<units.count {
      let c = units[i]
      if c >= 65 && c <= 90 {
        buf[i] = UInt8(c + 32)
      } else if c >= 97 && c <= 122 {
        buf[i] = UInt8(c)
      } else {
        return nil
      }
    }
    return String(decoding: buf, as: UTF8.self)
  }

  static func withoutFirstCapital(_ keys: String) -> String? {
    guard let small = toPureAsciiLower(keys) else { return nil }
    let su = Array(small.utf16)
    let ku = Array(keys.utf16)
    if su.count != ku.count { return nil }
    for i in 1..<su.count {
      if su[i] != ku[i] { return nil }
    }
    return small
  }

  // MARK: - Exact UTF-16 & Math Helpers (Java `String` / `Math` Parity)

  @inline(__always)
  static func dist(_ dx: Float, _ dy: Float) -> Float {
    Float(Double(dx * dx + dy * dy).squareRoot())
  }

  @inline(__always)
  static func javaRound(_ x: Double) -> Int {
    Int(floor(x + 0.5))
  }

  @inline(__always)
  static func javaRound(_ x: Float) -> Int {
    Int(floorf(x + 0.5))
  }

  @inline(__always)
  static func utf16String(_ units: [UInt16]) -> String {
    String(utf16CodeUnits: units, count: units.count)
  }

  @inline(__always)
  static func utf16String(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
    guard end > start else { return "" }
    let slice = Array(units[start..<end])
    return String(utf16CodeUnits: slice, count: slice.count)
  }

  @inline(__always)
  static func utf16CharAt(_ s: String, _ index: Int) -> UInt16 {
    let u = s.utf16
    return u[u.index(u.startIndex, offsetBy: index)]
  }

  @inline(__always)
  static func utf16Sub(_ s: String, _ start: Int, _ end: Int) -> String {
    guard end > start else { return "" }
    let u = s.utf16
    let lo = u.index(u.startIndex, offsetBy: start)
    let hi = u.index(u.startIndex, offsetBy: end)
    return String(decoding: Array(u[lo..<hi]), as: UTF16.self)
  }

  @inline(__always)
  static func utf16Sub(_ s: String, from start: Int) -> String {
    let count = s.utf16.count
    return utf16Sub(s, start, count)
  }

  @inline(__always)
  static func compareUtf16(_ a: [UInt16], _ b: [UInt16]) -> Int {
    let n = min(a.count, b.count)
    for i in 0..<n {
      if a[i] != b[i] { return a[i] < b[i] ? -1 : 1 }
    }
    return a.count == b.count ? 0 : (a.count < b.count ? -1 : 1)
  }

  @inline(__always)
  static func utf16Compare(_ a: String, _ b: String) -> Int {
    let ua = a.utf16
    let ub = b.utf16
    var ia = ua.startIndex
    var ib = ub.startIndex
    let ea = ua.endIndex
    let eb = ub.endIndex
    while ia < ea && ib < eb {
      let ca = ua[ia]
      let cb = ub[ib]
      if ca != cb { return ca < cb ? -1 : 1 }
      ua.formIndex(after: &ia)
      ub.formIndex(after: &ib)
    }
    if ia == ea { return ib == eb ? 0 : -1 }
    return 1
  }

  @inline(__always)
  static func utf16StartsWithUnits(_ text: [UInt16], _ prefix: [UInt16]) -> Bool {
    if text.count < prefix.count { return false }
    for i in 0..<prefix.count {
      if text[i] != prefix[i] { return false }
    }
    return true
  }

  @inline(__always)
  static func utf16StartsWith(_ text: String, _ prefix: String) -> Bool {
    let tu = text.utf16
    let pu = prefix.utf16
    if tu.count < pu.count { return false }
    var ti = tu.startIndex
    var pi = pu.startIndex
    let pe = pu.endIndex
    while pi < pe {
      if tu[ti] != pu[pi] { return false }
      tu.formIndex(after: &ti)
      pu.formIndex(after: &pi)
    }
    return true
  }

  @inline(__always)
  static func utf16EndsWith(_ text: String, _ suffix: String) -> Bool {
    let tu = text.utf16
    let su = suffix.utf16
    if tu.count < su.count { return false }
    var ti = tu.index(tu.endIndex, offsetBy: -su.count)
    var si = su.startIndex
    let se = su.endIndex
    while si < se {
      if tu[ti] != su[si] { return false }
      tu.formIndex(after: &ti)
      su.formIndex(after: &si)
    }
    return true
  }

  static func utf16RegionMatches(
    _ a: String, _ aOff: Int, _ b: String, _ bOff: Int, _ len: Int
  ) -> Bool {
    let au = Array(a.utf16)
    let bu = Array(b.utf16)
    if aOff < 0 || bOff < 0 || aOff + len > au.count || bOff + len > bu.count {
      return false
    }
    for i in 0..<len {
      if au[aOff + i] != bu[bOff + i] { return false }
    }
    return true
  }

  static func utf16Contains(_ text: String, _ sub: String) -> Bool {
    let tu = Array(text.utf16)
    let su = Array(sub.utf16)
    if su.isEmpty { return true }
    if tu.count < su.count { return false }
    for i in 0...(tu.count - su.count) {
      var ok = true
      for j in 0..<su.count {
        if tu[i + j] != su[j] { ok = false; break }
      }
      if ok { return true }
    }
    return false
  }

  static func utf16Replace(_ text: String, _ target: String, _ replacement: String) -> String {
    let tu = Array(text.utf16)
    let su = Array(target.utf16)
    if su.isEmpty || tu.count < su.count { return text }
    let ru = Array(replacement.utf16)
    var out: [UInt16] = []
    out.reserveCapacity(tu.count)
    var i = 0
    while i < tu.count {
      if i + su.count <= tu.count {
        var ok = true
        for j in 0..<su.count {
          if tu[i + j] != su[j] { ok = false; break }
        }
        if ok {
          out.append(contentsOf: ru)
          i += su.count
          continue
        }
      }
      out.append(tu[i])
      i += 1
    }
    return utf16String(out)
  }

  static func isJavaLetterOrDigit(_ c: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(c) else { return false }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
      .decimalNumber:
      return true
    default:
      return false
    }
  }

  static func forEachLine(in text: String, _ body: (Substring) -> Void) {
    let utf8 = text.utf8
    var pos = utf8.startIndex
    let end = utf8.endIndex
    while pos < end {
      let nl = utf8[pos...].firstIndex(of: 10) ?? end
      var lineEnd = nl
      if lineEnd > pos {
        let prev = utf8.index(before: lineEnd)
        if utf8[prev] == 13 { lineEnd = prev }
      }
      body(text[pos..<lineEnd])
      pos = nl < end ? utf8.index(after: nl) : end
    }
  }

  /// What `MessageLanguage` needs to know about words.
  func messageWords() -> MessageLanguageWords { self }

  /// Writes words of selected text in the other letters.
  var speller: SelectionLettersSpeller { self }
}

// MARK: - Protocol Conformances

extension GlideDecoder: HandwritingCharLm {
  func scoreWord(_ text: String) -> Float {
    handwritingWordBonus(text)
  }

  func scoreCharPrior(_ glyph: String) -> Float {
    handwritingCharPrior(glyph)
  }

  func scoreCharTransition(_ leftContext: String?, _ text: String) -> Float {
    handwritingCharTransition(leftContext, text)
  }
}

extension GlideDecoder: MessageLanguageWords {
  func englishCost(_ lowerCaseWord: String) -> Int {
    let e = usualEnglish(lowerCaseWord) ?? englishWithoutApostrophe[lowerCaseWord]
    if let e = e { return e.prior }
    return englishEngineStorage.contains(lowerCaseWord) ? Self.rareEnglish16 : -1
  }

  func borrowedCost(_ lowerCaseWord: String) -> Int {
    guard let forms = englishByExact[lowerCaseWord] else { return -1 }
    var least = FormChooser.none
    for form in forms {
      least = min(least, staticWordCost(form))
    }
    return least == FormChooser.none ? -1 : least
  }

  func isAtHome(_ lowerCaseWord: String) -> Bool {
    let cost = rarityInMalayalam[lowerCaseWord] ?? borrowedCost(lowerCaseWord)
    return cost >= 0 && cost <= Self.atHomeMax16
  }

  func isLoan(_ malayalamWord: String) -> Bool {
    isLoanForm(malayalamWord) || loanToEnglish[malayalamWord] != nil
  }

  func isLoanByChoice(_ malayalamWord: String) -> Bool {
    guard let english = loanToEnglish[malayalamWord],
      let e = usualEnglish(english)
    else {
      return false
    }
    return chanceOfLatin(english, e.prior, Self.newMessage)
      > chanceAsSaid(english, malayalamWord, Self.newMessage)
  }
}

extension GlideDecoder: SelectionLettersSpeller {
  func inMalayalam(_ word: String, before: String) -> String? {
    guard let reader = mozhiReader, !SelectionLetters.isAbbreviation(word) else {
      return nil
    }
    let keys = SelectionLetters.asTyped(word)
    let lean = FormChooser.Lean.none.inMessage(MessageLanguage.malayalam)
    let choice = chooseTappedWord(
      keys: keys,
      mozhi: reader.read(keys),
      before: before,
      lean: lean,
      remembered: nil,
      ontoNumber: false,
      priority: .natural,
      tapX: nil,
      tapY: nil,
      tapCount: 0
    )
    return choice?.text ?? reader.read(keys)
  }

  func inEnglishLetters(_ word: String) -> String? {
    if let english = loanToEnglish[word] {
      return english
    }
    guard let ear = transliterator else { return nil }
    let stripped = Self.utf16Replace(Self.utf16Replace(word, "\u{200C}", ""), "\u{200D}", "")
    return ear.romanize(stripped)
  }
}
