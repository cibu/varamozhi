import Foundation

/// Offline Malayalam glide decoder: a line-by-line Swift port of the Android keyboard's
/// `GlideDecoder.java`, kept in the same order and with the same names so the two can be read
/// side by side.
///
/// Malayalam joins stems, case endings and particles into one written word, so no word list
/// covers what people write. This decoder therefore reads a stroke in two complementary ways:
///
/// 1. **Known words.** The stroke is compared with the glide spelling of every lexicon word,
///    every stem + suffix form, and every two-part name that starts and ends on the touched
///    keys.
/// 2. **Any reading.** The stroke is reduced to the keys it turned on (anchors) and the keys
///    it merely passed over. Every Malayalam reading of those keys is composed from spelling
///    units (consonant cluster, vowel, coda) and ranked by a character language model, so
///    `yasa` offers യശ, യാസ, യസ even though none of them is a word.
///
/// Each stroke is decoded twice: as a new word, and as a continuation of the text before the
/// cursor. A continuation is scored against that text (does it complete a known word?) and applies
/// Malayalam sandhi: after യാസർ the glide `inte` gives റിൻ്റെ, after കേരളം the glide `il` gives
/// ത്തിൽ. The caller shows whichever of the two lists is more probable.
///
/// All costs are integers in sixteenths of a nat, and geometry uses only + - * / and square
/// root, so Android and iPhone produce identical rankings.
///
/// Inside the decoder all text is UTF-16 code units (`[UInt16]`), exactly as a Java `String` is,
/// so lengths, indices and sort order match the Android decoder. Swift `String` appears only at
/// the boundary: `left` on the way in, `Candidate.text` on the way out.
final class GlideDecoder {
  static let resampleN = 28
  private static let maxKeyLen = 28
  /// Java's `Integer.MAX_VALUE`, which the searches use for "nothing yet".
  private static let intMax = Int(Int32.max)

  // Unit types and flags, as written by scripts/build_glide_model.mjs.
  private static let uOnset = 0
  private static let uVsign = 1
  private static let uVindep = 2
  private static let uCoda = 3
  private static let uVfinal = 4
  private static let uTypes = 5
  private static let ufNotInitial = 1

  private static let pieceLeft = 1
  private static let pieceRight = 2

  // Word flags, as written by scripts/build_glide_model.mjs.
  private static let wfOpensRra = 1 // a final ർ opens as റ (യാസറിൻ്റെ), not ര (അവരുടെ)
  private static let wfNoEndings = 2 // particles and verb forms take no case endings

  // How a word ends decides which endings it takes and how they attach.
  private static let kNone = 0
  private static let kM = 1 // കേരളം -> കേരള + ത്തിൽ
  private static let kChillu = 2 // യാസർ -> യാസറ + ിൻ്റെ
  private static let kChilluN = 3 // അവൻ -> അവൻ + ്റെ, or അവന + ോട്
  private static let kVirama = 4 // പാട്ട് -> പാട്ട + ിൽ
  private static let kViramaT = 5 // വീട് -> വീട്ട + ിൽ
  private static let kI = 6 // വഴി -> വഴി + യിൽ
  private static let kU = 7 // ഗുരു -> ഗുരു + വിൽ
  private static let kA = 8 // അമ്മ -> അമ്മ + യുടെ
  private static let classLetters: [UInt8] = Array("MCNTIUAVP".utf8)
  // The class letters that lexiconEndingCost tells apart.
  private static let clsM = UInt8(ascii: "M")
  private static let clsC = UInt8(ascii: "C")
  private static let clsN = UInt8(ascii: "N")
  private static let clsT = UInt8(ascii: "T")
  private static let clsI = UInt8(ascii: "I")
  private static let clsU = UInt8(ascii: "U")
  private static let clsA = UInt8(ascii: "A")
  private static let unusualOpening16 = 24 // ർ opened the less likely way
  private static let unknownInflect16 = 22 // an unlisted word taking an ending

  // Costs in sixteenths of a nat.
  // One unit of geometric mismatch costs 30 nats. It was 40 until a hurried hand was measured:
  // a lower price keeps the intended word in the list when the stroke strays.
  private static let geo16 = 480
  private static let passBase16 = 11 // using a key the stroke only passed over
  private static let passDist16: Float = 64
  private static let anchorDist16: Float = 96 // a turn that missed the key center
  private static let skipCorner16 = 144 // a reading that ignores a turn
  private static let missCorner16 = 48 // a known word that does not explain a turn
  private static let oov16 = 40 // a reading that is not a known word
  private static let fragment16 = 20 // a reading meant as part of a longer word
  private static let chunk16 = 48 // starting a word with a stroke that stops partway
  private static let compound16 = 48 // a whole word joined to the text before it
  private static let l2_16 = 11
  private static let nameParts16 = 88
  private static let lmUnseen16 = 192
  private static let window16 = 224 // candidates this much worse than the best are hidden
  private static let oovWindow16 = 136 // the same, for readings no word or ending backs
  private static let sandhiAlt16 = 8 // the less usual of two sandhi consonants
  private static let endAlpha: Double = 2e-6 // pseudo-count when judging if a word is finished
  private static let chunkingEndFactor: Double = 0.3 // mid-word, a finished-looking word rarely is
  private static let rejectFit16 = 448 // the stroke and the keys clearly differ
  private static let beamWindow16 = 224
  private static let beamWidth = 56
  private static let minBeamWidth = 18
  private static let maxReadings = 40
  private static let maxSkips = 1

  // Fine path used to find turns and passed keys.
  private static let fineStep: Float = 0.2
  private static let fineMax = 240
  private static let arm = 3
  private static let cosCorner: Float = 0.7431 // a turn of 42 degrees or more
  private static let visitR2: Float = 0.75 * 0.75 // a key the stroke came this close to
  private static let anchorR2: Float = 1.05 * 1.05
  private static let nearR2: Float = 1.1 * 1.1 // a word's letter must come this close
  private static let mergeWindow = 5
  private static let maxEvents = 96

  // How a known word's path is compared with the stroke (distances in key widths).
  private static let locW: Float = 0.62 // weight of point-by-point distance
  private static let shapeW: Float = 0.38 // weight of the difference in shape alone
  private static let lenW: Float = 0.25 // weight of the difference in length
  private static let vertexFree: Float = 0.65 // a letter may be this far from the stroke
  private static let vertexW: Float = 0.85
  private static let vertexReject: Float = 1.25
  private static let cornerFree: Float = 0.75 // a turn may be this far from every letter
  private static let cornerW: Float = 0.9
  private static let missReject: Float = 1.45
  private static let minLenRatio: Float = 0.45 // path length over stroke length
  private static let maxLenRatio: Float = 2.15
  // A finger turns a little before it reaches a letter. A word's path is compared as it stands
  // and again with each inner letter pulled this far towards the middle of its neighbours, and
  // the better fit counts: an exact stroke loses nothing, a rounded one is forgiven.
  private static let cutAllow: Float = 0.25
  // The second comparison is skipped for a word that already fits this well, or that misses
  // the reject line by more than rounding its turns could make up.
  private static let cutNoNeed16 = 12
  private static let cutReach16 = 200
  // A turn is explained by a word's letter this near to it; 0 asks for one of the three
  // letters nearest the turn instead.
  private static let explainR: Float = 1.0

  private static let evPass = 0
  private static let evCorner = 1
  private static let evStart = 2
  private static let evEnd = 3

  // What may follow a partial reading.
  private static let stStart = 0 // start of a new word
  private static let stOnset = 1 // a consonant cluster waiting for its vowel
  private static let stVowel = 2
  private static let stCoda = 3
  private static let stEnd = 4
  private static let stJoinVirama = 5 // continuing text that ends in a virama
  private static let stNeedSign = 6 // a sandhi consonant waiting for its vowel sign
  private static let stAfterM = 7 // a final ം was dropped: കേരളം + ത്തിൽ, മരം + ങ്ങൾ

  private static let lmBase = 84
  private static let symEos = 1
  private static let pow84: [Int] = [1, 84, 7056, 592704, 49787136]

  private static let virama: UInt16 = 0x0D4D
  private static let anusvara: UInt16 = 0x0D02
  private static let visarga: UInt16 = 0x0D03
  private static let chilluN: UInt16 = 0x0D7B
  private static let rraGeminate: [UInt16] = [0x0D31, 0x0D4D, 0x0D31]
  private static let viramaRra: [UInt16] = [0x0D4D, 0x0D31]
  /// What usually replaces a dropped ം: മ, വ, ങ്ങ, and the doubled stops of compounds.
  private static let afterMOnsets: [[UInt16]] = [
    [0x0D2E], [0x0D35], [0x0D19, 0x0D4D, 0x0D19], [0x0D24, 0x0D4D, 0x0D24],
    [0x0D15, 0x0D4D, 0x0D15], [0x0D1A, 0x0D4D, 0x0D1A], [0x0D2A, 0x0D4D, 0x0D2A],
  ]
  private static let afterMOther16 = 16 // any other consonant: a compound (വേഷവിധാനം)
  private static let lmJunkPerChar16 = 46 // unbacked text this improbable is noise
  // A stroke that continues the start of one of the owner's own words: cheap, a little dearer
  // for a word used less, and a little more when the word is not yet finished.
  private static let personalJoin16 = 12
  private static let personalMore16 = 8
  private static let personalClusterCap16 = 18

  // Subword 3-gram LM rescoring weights (exact integer ratios for bit-identical Java/Swift parity).
  private static let swSpiece: UInt16 = 0x2581
  private static let swBos = 0
  private static let swLmNum = 45
  private static let swLmDen = 100
  private static let swIntraNum = 30
  private static let swIntraDen = 100
  private static let swModeNum = 25
  private static let swModeDen = 100

  // Conservative (~98.3% precision) auto-accept gates calibrated on held-out Malayalam sentences.
  private static let autoAcceptMinKeys = 3
  private static let autoAcceptMaxFit16 = 128
  private static let autoAcceptMinMargin16 = 80
  private static let autoAcceptMinMode16 = 64
  private static let autoAcceptJoinCompoundMode16 = 96

  /// The empty text (Java's `""`).
  private static let noText: [UInt16] = []

  /// One suggestion: what to insert and how it attaches to the text before the cursor.
  struct Candidate: Equatable {
    /// Text to insert.
    let text: String
    /// Characters to delete before the cursor first (sandhi replaces a final ർ, ം or virama).
    /// Counted in UTF-16 code units, as in Java; each is one Unicode scalar here.
    let deleteLeft: Int
    /// True to attach to the previous text, false to start a new word after a space.
    let attach: Bool
    /// The keys this reading of the stroke passes, as lowercase letters (yasarinte).
    let keys: String

    init(text: String, deleteLeft: Int, attach: Bool, keys: String = "") {
      self.text = text
      self.deleteLeft = deleteLeft
      self.attach = attach
      self.keys = keys
    }
  }

  /// Both readings of one stroke.
  struct Result {
    /// Suggestions that start a new word.
    let space: [Candidate]
    /// Suggestions that continue the text before the cursor; empty when there is none.
    let join: [Candidate]
    /// True when continuing is the more probable reading.
    let preferJoin: Bool
    /// True when the top candidate fits the stroke and context with conservative (~98%) certainty,
    /// so the keyboard may commit it directly and reopen the candidate pane on Backspace.
    let autoAccept: Bool
    var isEmpty: Bool { space.isEmpty && join.isEmpty }
    static let empty = Result(space: [], join: [], preferJoin: false, autoAccept: false)

    init(space: [Candidate], join: [Candidate], preferJoin: Bool, autoAccept: Bool = false) {
      self.space = space
      self.join = join
      self.preferJoin = preferJoin
      self.autoAccept = autoAccept
    }
  }

  enum LoadError: Error { case badModel(String) }

  private struct Stem {
    let keys: [UInt8]
    let ml: [UInt16]
    let cls: UInt8
    let cost: Int
  }

  private struct Suffix {
    let keys: [UInt8]
    let ml: [UInt16]
    let cls: UInt8
    let cost: Int
  }

  private struct Piece {
    let keys: [UInt8]
    let ml: [UInt16]
    let cost: Int
  }

  /// A partial reading in the beam.
  private final class Hyp {
    var parent: Hyp?
    var unit = -1
    var ml: [UInt16] = []
    var ev = -1
    var state = 0
    var lastKey = -1
    var hist = 0
    var cost = 0
    var lm = 0
    var pen = 0
    var pass = 0
    var skips = 0
    var deleteLeft = 0
    /// A Java `long`: it is built with wrapping multiplication.
    var hash: Int64 = 0
    /// Creation order within one search; the last tie-break, so sorting is fully determined.
    var seq = 0
    /// Seed only: the text before the cursor ends in ൻ, so the key t writes ്റ (ൻ്റ).
    var afterChilluN = false
  }

  /// A finished reading with everything needed to price it.
  private struct Reading {
    var text: [UInt16] = []
    var keys: [UInt8] = []
    var deleteLeft = 0
    var lm = 0
    var extra = 0
    var beamCost = 0
    var seq = 0
  }

  private final class Scored {
    let text: [UInt16]
    let deleteLeft: Int
    /// How well the keys fit the stroke (geometry, missed turns, loose spelling).
    let fit: Int
    /// fit plus how probable the text is.
    var cost: Int
    /// True when a known word, stem, ending, or owner's pattern backs this text.
    var known: Bool
    /// The keys this reading passes, as letter numbers.
    let keys: [UInt8]

    init(
      _ text: [UInt16], _ deleteLeft: Int, _ fit: Int, _ prior: Int, _ known: Bool,
      _ keys: [UInt8]
    ) {
      self.text = text
      self.deleteLeft = deleteLeft
      self.fit = fit
      self.cost = fit + prior
      self.known = known
      self.keys = keys
    }
  }

  /// Everything derived from one stroke.
  private final class Stroke {
    var uX = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var uY = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var uNormX = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var uNormY = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var tX = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var tY = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var tNormX = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var tNormY = [Float](repeating: 0, count: GlideDecoder.resampleN)
    var rawKX = [Float](repeating: 0, count: GlideDecoder.maxKeyLen)
    var rawKY = [Float](repeating: 0, count: GlideDecoder.maxKeyLen)
    var cutKX = [Float](repeating: 0, count: GlideDecoder.maxKeyLen)
    var cutKY = [Float](repeating: 0, count: GlideDecoder.maxKeyLen)
    var keyBuf = [UInt8](repeating: 0, count: GlideDecoder.maxKeyLen + 4)
    var minKeyDist = [Float](repeating: 0, count: 26)
    /// For each key, the fine-path positions that pass within reach of it, in order.
    var near = [[Int]](repeating: [], count: 26)
    var nearN = [Int](repeating: 0, count: 26)
    /// Whether the stroke starts towards a second / second + third letter: 0 unknown, 1, 2 no.
    var secondFits = [UInt8](repeating: 0, count: 26)
    var thirdFits = [UInt8](repeating: 0, count: 26 * 26)
    var strokeLen: Float = 0

    var fX = [Float](repeating: 0, count: GlideDecoder.fineMax)
    var fY = [Float](repeating: 0, count: GlideDecoder.fineMax)
    var fCos = [Float](repeating: 0, count: GlideDecoder.fineMax)
    var fineN = 0
    var cornerCount = 0
    var cornerPos = [Int](repeating: 0, count: 32)
    var cornerKeyDist = [[Float]](repeating: [Float](repeating: 0, count: 26), count: 32)

    var evN = 0
    var evPos = [Int](repeating: 0, count: GlideDecoder.maxEvents)
    var evKind = [Int](repeating: 0, count: GlideDecoder.maxEvents)
    var evAltN = [Int](repeating: 0, count: GlideDecoder.maxEvents)
    var evAltKey = [[Int]](repeating: [Int](repeating: 0, count: 3), count: GlideDecoder.maxEvents)
    var evAltCost = [[Int]](repeating: [Int](repeating: 0, count: 3), count: GlideDecoder.maxEvents)
    /// For a turn, its place in `cornerPos`.
    var evCorner = [Int](repeating: 0, count: GlideDecoder.maxEvents)
  }

  // Key centers in key-width units; the view overwrites the defaults with the real layout.
  private var keyX = [Float](repeating: 0, count: 26)
  private var keyY = [Float](repeating: 0, count: 26)
  private var keyValid = [Bool](repeating: false, count: 26)
  private var keyPairDist = [[Float]](repeating: [Float](repeating: 0, count: 26), count: 26)

  // Language model. symOf holds -1 for a character the model does not know.
  private var symOf = [Int](repeating: -1, count: 128)
  /// Keys are unsigned 32-bit and ascending (Java keeps them in an int[] and flips the sign bit
  /// when it compares them).
  private var lmKeys = [[UInt32]](repeating: [], count: 5)
  private var lmCost = [[UInt8]](repeating: [], count: 5)
  private var lmBow = [[UInt8]](repeating: [], count: 5)

  // Subword 3-gram backoff LM (VMG4). Empty when loaded from legacy VMG3.
  private var hasSubwordLm = false
  private var swPieceCost: [Int] = []
  private var swTrieNext: [[Int]] = []
  private var swTriePiece: [Int] = []
  private var swUCost: [UInt8] = []
  private var swUBow: [UInt8] = []
  private var swBgKeys: [UInt32] = []
  private var swBgCost: [UInt8] = []
  private var swBgBow: [UInt8] = []
  private var swTgKeys: [Int64] = []
  private var swTgCost: [UInt8] = []

  // Spelling units.
  private var uType: [Int] = []
  private var uFlags: [Int] = []
  private var uPen: [Int] = []
  private var uKeys: [[UInt8]] = []
  private var uMl: [[UInt16]] = []
  private var uAfterM: [Bool] = []
  private var unitsBy = [[[Int]]](
    repeating: [[Int]](repeating: [], count: 26), count: GlideDecoder.uTypes)

  // Lexicon, sorted by text.
  private(set) var wordCount = 0
  private var wPool: [UInt16] = []
  private var wOff: [Int32] = []
  private var wCost: [UInt8] = []
  private var wInfl: [UInt8] = []
  private var wFlags: [UInt8] = []
  private var wKind: [UInt8] = []
  private var wCum: [Double] = []
  private var massOfCost = [Double](repeating: 0, count: 256)

  // Glide spellings of lexicon words, grouped by first and last key.
  private(set) var templateCount = 0
  private var tKeys: [UInt8] = []
  private var tOff: [Int32] = []
  private var tPen: [UInt8] = []
  private var tWord: [Int32] = []
  private var tStem: [UInt8] = []
  private var bucketStart: [Int] = []

  // In the lists below an empty array stands for Java's null: a list exists there only once it
  // has an item.

  /// Endings by class (index into classLetters) and last key.
  private var endingsBy = [[[Suffix]]](
    repeating: [[Suffix]](repeating: [], count: 26), count: GlideDecoder.classLetters.count)

  private var stemsByStart = [[Stem]](repeating: [], count: 26)

  private var suffixesByEnd = [[Suffix]](repeating: [], count: 26)

  private var leftByStart = [[Piece]](repeating: [], count: 26)

  private var rightByEnd = [[Piece]](repeating: [], count: 26)

  private var stemsByMl: [[UInt16]: [Stem]] = [:]
  private var suffixesByMl: [[UInt16]: [Suffix]] = [:]
  private var maxSuffixLen = 0
  private(set) var stemCount = 0
  private(set) var suffixCount = 0
  private var pieceCount = 0

  /// The owner's own words; see `GlidePersonal`.
  private var personal = GlidePersonal.Snapshot.empty
  /// Set by `personalPrefixCost`: the text is a whole word of the owner's, not a start.
  private var personalExact = false

  private init() {
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let xOffsets: [Float] = [0.5, 1.0, 2.0]
    for r in 0..<rows.count {
      var c = 0
      for ch in rows[r].utf8 {
        let idx = Int(ch) - 97
        keyX[idx] = xOffsets[r] + Float(c)
        keyY[idx] = Float(r)
        keyValid[idx] = true
        c += 1
      }
    }
    for i in 0..<26 {
      for j in 0..<26 {
        keyPairDist[i][j] = Self.dist(keyX[i] - keyX[j], keyY[i] - keyY[j])
      }
    }
    for c in 0..<256 {
      massOfCost[c] = exp(-Double(c) / 16.0)
    }
  }

  /// Updates one key center from the live keyboard layout (key-width units).
  func setKeyPosition(_ lowerAscii: Character, normX: Float, normY: Float) {
    guard let ascii = lowerAscii.asciiValue else {
      return
    }
    let idx = Int(ascii) - 97
    if idx < 0 || idx >= 26 {
      return
    }
    keyX[idx] = normX
    keyY[idx] = normY
    keyValid[idx] = true
    for j in 0..<26 {
      if keyValid[j] {
        let d = Self.dist(normX - keyX[j], normY - keyY[j])
        keyPairDist[idx][j] = d
        keyPairDist[j][idx] = d
      }
    }
  }

  /// Makes suggestions lean towards the owner's own words; pass the empty snapshot for none.
  func setPersonal(_ snapshot: GlidePersonal.Snapshot?) {
    personal = snapshot ?? GlidePersonal.Snapshot.empty
  }

  var unitCount: Int {
    return uType.count
  }

  var ngramCount: Int {
    var n = 0
    for keys in lmKeys {
      n += keys.count
    }
    return n
  }

  var subwordVocabCount: Int {
    return swPieceCost.count
  }

  var subwordNgramCount: Int {
    return swBgKeys.count + swTgKeys.count
  }

  // ---------------------------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------------------------

  /// Reads the VMG3/VMG4 binary model at `path`.
  static func load(fromFile path: String) throws -> GlideDecoder {
    let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
    return try GlideDecoder.load(data: data)
  }

  static func load(data: Data) throws -> GlideDecoder {
    return try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) throws -> GlideDecoder in
      return try GlideDecoder.load(bytes: raw)
    }
  }

  private static func load(bytes raw: UnsafeRawBufferPointer) throws -> GlideDecoder {
    var b = Reader(raw)
    let isV3 = raw.count >= 12 && b.hasTag("VMG3", at: 0)
    let isV4 = raw.count >= 12 && b.hasTag("VMG4", at: 0)
    if !isV3 && !isV4 {
      throw LoadError.badModel("Not a VMG3/VMG4 glide model")
    }
    b.pos = 4
    let version = try b.getShort()
    _ = try b.getShort()
    if version != 1 {
      throw LoadError.badModel("Unsupported glide model version \(version)")
    }
    let d = GlideDecoder()

    let symCount = try b.getShort()
    for i in 0..<symCount {
      let c = try b.getShort()
      if i >= 2 && c >= 0x0D00 && c < 0x0D80 {
        d.symOf[c - 0x0D00] = i
      }
    }
    let order = try b.getByte()
    if order != 5 || symCount > Self.lmBase {
      throw LoadError.badModel("Unsupported language model shape")
    }
    for o in 0..<5 {
      let count = try b.getInt()
      d.lmKeys[o] = try b.getArray(count, of: UInt32.self)
      d.lmCost[o] = try b.getArray(count, of: UInt8.self)
      if o < 4 {
        d.lmBow[o] = try b.getArray(count, of: UInt8.self)
      } else {
        d.lmBow[o] = []
      }
    }

    let unitCount = try b.getShort()
    var uType = [Int](repeating: 0, count: unitCount)
    var uFlags = [Int](repeating: 0, count: unitCount)
    var uPen = [Int](repeating: 0, count: unitCount)
    var uKeys = [[UInt8]](repeating: [], count: unitCount)
    var uMl = [[UInt16]](repeating: [], count: unitCount)
    var uAfterM = [Bool](repeating: false, count: unitCount)
    for i in 0..<unitCount {
      uType[i] = try b.getByte()
      uFlags[i] = try b.getByte()
      uPen[i] = try b.getByte()
      uKeys[i] = try b.readKeys()
      uMl[i] = try b.readShortUtf16()
      if uType[i] >= Self.uTypes || uKeys[i].isEmpty {
        throw LoadError.badModel("Bad spelling unit")
      }
      if uType[i] == Self.uOnset {
        for k in 0..<Self.afterMOnsets.count {
          if Self.afterMOnsets[k] == uMl[i] {
            uAfterM[i] = true
          }
        }
      }
      // Java counts the units of each type and first key, then fills int arrays; appending in
      // the same order gives the same lists.
      d.unitsBy[uType[i]][Int(uKeys[i][0])].append(i)
    }
    d.uType = uType
    d.uFlags = uFlags
    d.uPen = uPen
    d.uKeys = uKeys
    d.uMl = uMl
    d.uAfterM = uAfterM

    let wordCount = try b.getInt()
    let poolLen = try b.getInt()
    let wPool = try b.getArray(poolLen, of: UInt16.self)
    let wOff = try b.getArray(wordCount + 1, of: Int32.self)
    let wCost = try b.getArray(wordCount, of: UInt8.self)
    let wInfl = try b.getArray(wordCount, of: UInt8.self)
    let wFlags = try b.getArray(wordCount, of: UInt8.self)
    var wKind = [UInt8](repeating: 0, count: wordCount)
    var wCum = [Double](repeating: 0, count: wordCount + 1)
    for i in 0..<wordCount {
      wCum[i + 1] = wCum[i] + d.massOfCost[Int(wCost[i])]
      let start = Int(wOff[i])
      let end = Int(wOff[i + 1])
      let len = end - start
      try Self.check(start >= 0 && len >= 0 && end <= poolLen)
      if (Int(wFlags[i]) & Self.wfNoEndings) == 0 && len >= 2 {
        let before2: UInt16 = len >= 3 ? wPool[end - 3] : 0
        wKind[i] = UInt8(
          truncatingIfNeeded: Self.kindOf(wPool[end - 1], wPool[end - 2], before2))
      }
    }
    d.wordCount = wordCount
    d.wPool = wPool
    d.wOff = wOff
    d.wCost = wCost
    d.wInfl = wInfl
    d.wFlags = wFlags
    d.wKind = wKind
    d.wCum = wCum

    let templateCount = try b.getInt()
    let keyPoolLen = try b.getInt()
    var tKeys = try b.getArray(keyPoolLen, of: UInt8.self)
    var maxLetter: UInt8 = 0
    for i in 0..<keyPoolLen {
      let letter = tKeys[i] &- 97
      tKeys[i] = letter
      if letter > maxLetter {
        maxLetter = letter
      }
    }
    try Self.check(maxLetter <= 25)
    let tLen = try b.getArray(templateCount, of: UInt8.self)
    var tOff = [Int32](repeating: 0, count: templateCount + 1)
    for i in 0..<templateCount {
      tOff[i + 1] = tOff[i] &+ Int32(tLen[i])
    }
    let tPen = try b.getArray(templateCount, of: UInt8.self)
    let tWord = try b.getArray(templateCount, of: Int32.self)
    let bucketStart32 = try b.getArray(677, of: Int32.self)
    var bucketStart = [Int](repeating: 0, count: 677)
    for i in 0..<677 {
      bucketStart[i] = Int(bucketStart32[i])
      try Self.check(bucketStart[i] >= 0 && bucketStart[i] <= templateCount)
    }
    // How many of each spelling's keys remain once the word opens up for an ending: the m of a
    // final ം and the u of a final virama go.
    var tStem = [UInt8](repeating: 0, count: templateCount)
    for i in 0..<templateCount {
      var len = Int(tLen[i])
      let off = Int(tOff[i])
      let w = Int(tWord[i])
      try Self.check(len >= 1 && len <= Self.maxKeyLen + 4)
      try Self.check(off >= 0 && off + len <= keyPoolLen)
      try Self.check(w >= 0 && w < wordCount)
      let lastKey = Int(tKeys[off + len - 1])
      let kind = Int(wKind[w])
      if kind == Self.kM {
        len = lastKey == 12 ? len - 1 : 0 // 12 is 'm' - 'a'
      } else if (kind == Self.kVirama || kind == Self.kViramaT) && lastKey == 20 {
        len -= 1 // 20 is 'u' - 'a'
      } else if kind == Self.kNone {
        len = 0
      }
      tStem[i] = UInt8(truncatingIfNeeded: len)
    }
    d.templateCount = templateCount
    d.tKeys = tKeys
    d.tOff = tOff
    d.tPen = tPen
    d.tWord = tWord
    d.tStem = tStem
    d.bucketStart = bucketStart

    let stemCount = try b.getInt()
    d.stemCount = stemCount
    for _ in 0..<max(0, stemCount) {
      let cls = try b.getByte()
      let cost = try b.getByte()
      let keys = try b.readKeys()
      let ml = try b.readShortUtf16()
      try Self.check(!keys.isEmpty)
      let st = Stem(keys: keys, ml: ml, cls: UInt8(truncatingIfNeeded: cls), cost: cost)
      d.stemsByStart[Int(keys[0])].append(st)
      d.stemsByMl[ml, default: []].append(st)
    }

    let suffixCount = try b.getShort()
    d.suffixCount = suffixCount
    for _ in 0..<suffixCount {
      let cls = try b.getByte()
      let cost = try b.getByte()
      let keys = try b.readKeys()
      let ml = try b.readShortUtf16()
      try Self.check(!keys.isEmpty)
      let sf = Suffix(keys: keys, ml: ml, cls: UInt8(truncatingIfNeeded: cls), cost: cost)
      let last = Int(keys[keys.count - 1])
      d.suffixesByEnd[last].append(sf)
      if let ci = Self.classLetters.firstIndex(of: sf.cls) {
        d.endingsBy[ci][last].append(sf)
      }
      d.suffixesByMl[ml, default: []].append(sf)
      d.maxSuffixLen = max(d.maxSuffixLen, ml.count)
    }

    let pieceCount = try b.getShort()
    d.pieceCount = pieceCount
    for _ in 0..<pieceCount {
      let flags = try b.getByte()
      let cost = try b.getByte()
      let keys = try b.readKeys()
      let ml = try b.readShortUtf16()
      try Self.check(!keys.isEmpty)
      let pc = Piece(keys: keys, ml: ml, cost: cost)
      if (flags & Self.pieceLeft) != 0 {
        d.leftByStart[Int(keys[0])].append(pc)
      }
      if (flags & Self.pieceRight) != 0 {
        let last = Int(keys[keys.count - 1])
        d.rightByEnd[last].append(pc)
      }
    }

    if isV4 {
      try Self.loadSubwordLm(&b, d)
    }

    if b.remaining < 4 || !b.hasTag("VEND", at: b.pos) {
      throw LoadError.badModel("Truncated glide model")
    }
    return d
  }

  private static func loadSubwordLm(_ b: inout Reader, _ d: GlideDecoder) throws {
    if b.remaining < 16 || !b.hasTag("SWNG", at: b.pos) {
      throw LoadError.badModel("Bad SWNG subword LM section")
    }
    b.pos += 4
    let tv = try b.getShort()
    let v = try b.getShort()
    let n2 = try b.getInt()
    let n3 = try b.getInt()
    try Self.check(tv > 0 && v >= 0 && n2 >= 0 && n3 >= 0)
    var swPieceCost = [Int](repeating: 0, count: v)
    var nodes: [[Int]] = []
    nodes.reserveCapacity(v * 2)
    var pids: [Int] = []
    pids.reserveCapacity(v * 2)
    nodes.append([Int](repeating: -1, count: 129))
    pids.append(-1)
    for id in 0..<v {
      let len = try b.getByte()
      var cur = 0
      for _ in 0..<len {
        let ch = UInt16(truncatingIfNeeded: try b.getShort())
        let a = Self.swCharIdx(ch)
        if a < 0 {
          continue
        }
        var nx = nodes[cur][a]
        if nx < 0 {
          nx = nodes.count
          nodes[cur][a] = nx
          nodes.append([Int](repeating: -1, count: 129))
          pids.append(-1)
        }
        cur = nx
      }
      pids[cur] = id
      swPieceCost[id] = try b.getByte()
    }
    d.swPieceCost = swPieceCost
    d.swTrieNext = nodes
    d.swTriePiece = pids
    d.swUCost = try b.getArray(tv, of: UInt8.self)
    d.swUBow = try b.getArray(tv, of: UInt8.self)
    d.swBgKeys = try b.getArray(n2, of: UInt32.self)
    d.swBgCost = try b.getArray(n2, of: UInt8.self)
    d.swBgBow = try b.getArray(n2, of: UInt8.self)
    d.swTgKeys = try b.getArray(n3, of: Int64.self)
    d.swTgCost = try b.getArray(n3, of: UInt8.self)
    d.hasSubwordLm = true
  }

  private static func swCharIdx(_ c: UInt16) -> Int {
    if c == Self.swSpiece {
      return 0
    }
    if c >= 0x0D00 && c < 0x0D80 {
      return Int(c - 0x0D00) + 1
    }
    return -1
  }

  /// Where a malformed model would make Java fail with an unchecked exception (a bad index),
  /// the port reports a broken model instead of trapping.
  private static func check(_ ok: Bool) throws {
    if !ok {
      throw LoadError.badModel("Corrupt glide model")
    }
  }

  /// Little-endian cursor over the model bytes: the stand-in for Java's `ByteBuffer`, and for
  /// the readInts, readBytes, readKeys and readShortUtf16 helpers built on it. Reading past the
  /// end throws instead of trapping.
  private struct Reader {
    let raw: UnsafeRawBufferPointer
    var pos = 0

    init(_ raw: UnsafeRawBufferPointer) {
      self.raw = raw
    }

    var remaining: Int {
      return raw.count - pos
    }

    /// True when the bytes at `offset` spell the ASCII `tag`.
    func hasTag(_ tag: String, at offset: Int) -> Bool {
      let want = Array(tag.utf8)
      if offset < 0 || offset > raw.count - want.count {
        return false
      }
      for i in 0..<want.count {
        if raw[offset + i] != want[i] {
          return false
        }
      }
      return true
    }

    /// Java: `b.get() & 0xFF`.
    mutating func getByte() throws -> Int {
      if pos >= raw.count {
        throw LoadError.badModel("Truncated glide model")
      }
      let v = Int(raw[pos])
      pos += 1
      return v
    }

    /// Java: `b.getShort() & 0xFFFF`, and `b.getChar()`.
    mutating func getShort() throws -> Int {
      let lo = try getByte()
      let hi = try getByte()
      return lo | (hi << 8)
    }

    /// Java: `b.getInt()`.
    mutating func getInt() throws -> Int {
      let lo = try getShort()
      let hi = try getShort()
      return Int(Int32(truncatingIfNeeded: lo | (hi << 16)))
    }

    /// A run of `count` little-endian integers, copied in one go.
    mutating func getArray<T: FixedWidthInteger>(_ count: Int, of type: T.Type) throws -> [T] {
      let size = MemoryLayout<T>.size
      if count < 0 || count > (raw.count - pos) / size {
        throw LoadError.badModel("Truncated glide model")
      }
      var out = [T](repeating: 0, count: count)
      let byteCount = count * size
      if byteCount > 0 {
        let source = UnsafeRawBufferPointer(rebasing: raw[pos..<(pos + byteCount)])
        out.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) -> Void in
          dest.copyMemory(from: source)
        }
        let one: T = 1
        if one.littleEndian != one {
          for i in 0..<count {
            out[i] = T(littleEndian: out[i])
          }
        }
        pos += byteCount
      }
      return out
    }

    /// Reads a length-prefixed key string as letter indices 0..25.
    mutating func readKeys() throws -> [UInt8] {
      let len = try getByte()
      var out = try getArray(len, of: UInt8.self)
      for i in 0..<len {
        out[i] = out[i] &- 97
        if out[i] > 25 {
          throw LoadError.badModel("Corrupt glide model")
        }
      }
      return out
    }

    mutating func readShortUtf16() throws -> [UInt16] {
      let len = try getByte()
      return try getArray(len, of: UInt16.self)
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Decoding
  // ---------------------------------------------------------------------------------------------

  /// Decodes one stroke.
  ///
  /// - Parameters:
  ///   - xs: stroke x coordinates in key-width units
  ///   - ys: stroke y coordinates in key-row units; the number of points is the shorter of the
  ///     two arrays
  ///   - startChar: key under the finger when the stroke began, or nil if unknown
  ///   - endChar: key under the finger when it lifted, or nil if unknown
  ///   - left: Malayalam text immediately before the cursor back to the last space or
  ///     punctuation; empty when the stroke starts a new word
  ///   - chunking: true when the previous stroke was itself attached to the text before it, so
  ///     the writer is building a word piece by piece and this stroke most likely goes on
  ///   - maxResults: upper bound for each list
  func decode(
    xs: [Float], ys: [Float],
    startChar: Character? = nil, endChar: Character? = nil,
    left: String = "", chunking: Bool = false,
    maxResults: Int
  ) -> Result {
    let count = min(xs.count, ys.count)
    if count < 2 || maxResults <= 0 {
      return Result.empty
    }
    let s = Stroke()
    s.strokeLen = Self.resample(xs, ys, count, &s.uX, &s.uY, Self.resampleN)
    if s.strokeLen < 0.45 {
      return Result.empty
    }
    let startIdx = resolvePinnedKey(startChar, xs[0], ys[0])
    let endIdx = resolvePinnedKey(endChar, xs[count - 1], ys[count - 1])
    if startIdx < 0 || endIdx < 0 {
      return Result.empty
    }
    Self.normalizeShape(s.uX, s.uY, &s.uNormX, &s.uNormY)
    buildFinePath(s, xs, ys, count)
    buildEvents(s, startIdx, endIdx)
    precomputeMinDists(s)

    let leftUnits = Array(left.utf16)
    let leftText = cleanLeft(leftUnits)
    let canJoin = !leftText.isEmpty
    let hasPersonal = personal.words.count > 0
    let hasRichPersonal = !personal.isEmpty

    var spaceMap: [[UInt16]: Scored] = [:]
    spaceMap.reserveCapacity(64)
    var joinMap: [[UInt16]: Scored] = [:]
    joinMap.reserveCapacity(64)

    // 1. Known words that start and end on the touched keys.
    var known: [Scored] = []
    known.reserveCapacity(64)
    scoreLexicon(s, startIdx, endIdx, &known)
    scoreLexiconEndings(s, startIdx, endIdx, &known)
    scoreStemSuffix(s, startIdx, endIdx, &known)
    scoreNameParts(s, startIdx, endIdx, &known)
    if hasPersonal {
      scorePersonal(s, startIdx, endIdx, &known)
      preferPersonal(&known)
    }
    for i in 0..<known.count {
      Self.putBetter(&spaceMap, known[i])
    }

    // 2. Every reading of the keys the stroke turned on, as a new word.
    var spaceReadings: [Reading] = []
    spaceReadings.reserveCapacity(Self.maxReadings)
    var seeds: [Hyp] = []
    seeds.reserveCapacity(6)
    let start = Hyp()
    start.state = Self.stStart
    seeds.append(start)
    beamSearch(s, seeds, &spaceReadings)
    for i in 0..<spaceReadings.count {
      let r = spaceReadings[i]
      let geo = geometryCost(r.keys, r.keys.count, s)
      if geo < 0 {
        continue
      }
      var prior = Self.oov16 + r.lm + endCost(r.text, histOf(r.text, r.text.count))
      let wordIdx = findWord(r.text)
      if wordIdx >= 0 {
        prior = min(prior, Int(wCost[wordIdx]))
      }
      let l2 = knownFormCost(r.text)
      if l2 >= 0 {
        prior = min(prior, l2)
      }
      var backed = wordIdx >= 0 || l2 >= 0
      if !backed && r.text[r.text.count - 1] != Self.virama {
        // The start of known words is a likely first chunk of one of them (യശ of യശസ്സ്). Not so
        // for text ending in a virama: nobody stops a stroke halfway through a cluster.
        let mass = prefixMass(r.text, Self.noText)
        if mass > 0 {
          prior = min(prior, Self.cost16(mass) + Self.chunk16)
          backed = true
        }
      }
      if hasPersonal {
        // One of the owner's own words, or the first piece of one.
        let own = personalPrefixCost(r.text, Self.noText)
        if own >= 0 {
          prior = min(prior, own + (personalExact ? 0 : Self.chunk16))
          backed = true
        }
      }
      if !personal.clusters.isEmpty {
        prior -= personalClusterBonus(r.text)
      }
      if !backed && r.lm > Self.lmJunkPerChar16 * (r.text.count + 1) {
        continue
      }
      Self.putBetter(&spaceMap, Scored(r.text, 0, geo + r.extra, prior, backed, r.keys))
    }

    // 3. The same stroke as a continuation of the text before the cursor.
    if canJoin {
      let kept: [[UInt16]] = [leftText, Array(leftText[0..<(leftText.count - 1)])]
      let keptMass: [Double] = [
        prefixMass(kept[0], Self.noText), prefixMass(kept[1], Self.noText),
      ]
      var joinReadings: [Reading] = []
      joinReadings.reserveCapacity(Self.maxReadings)
      beamSearch(s, joinSeeds(leftText), &joinReadings)
      for i in 0..<joinReadings.count {
        let r = joinReadings[i]
        let geo = geometryCost(r.keys, r.keys.count, s)
        if geo < 0 {
          continue
        }
        let del = r.deleteLeft
        joinBacked = false
        var prior = joinPrior(leftText, del, kept[del], keptMass[del], r.text, r.lm)
        if hasPersonal {
          prior = min(prior, personalJoinCost(kept[del], r.text))
        }
        if !personal.clusters.isEmpty {
          prior -= personalClusterBonus(r.text)
        }
        if !joinBacked && r.lm > Self.lmJunkPerChar16 * (r.text.count + 1) {
          continue
        }
        Self.putBetter(
          &joinMap, Scored(r.text, del, geo + r.extra, prior, joinBacked, r.keys))
      }
      // A whole known word can also be joined on, as the second half of a compound. Words that
      // start with a vowel letter cannot: inside a word that vowel is written as a sign.
      known.sort { (a: Scored, b: Scored) -> Bool in
        return Self.byCost(a, b)
      }
      let histLeft = histOf(leftText, leftText.count)
      var taken = 0
      var ki = 0
      while ki < known.count && taken < 32 {
        let k = known[ki]
        ki += 1
        let first = k.text[0]
        if first >= 0x0D05 && first <= 0x0D14 {
          continue
        }
        taken += 1
        let own = k.cost - k.fit
        let lm = lmCostOfText(histLeft, k.text)
        joinBacked = false
        var prior = joinPrior(leftText, 0, kept[0], keptMass[0], k.text, lm)
        prior = min(prior, own + Self.compound16)
        if hasPersonal {
          prior = min(prior, personalJoinCost(kept[0], k.text))
        }
        Self.putBetter(&joinMap, Scored(k.text, 0, k.fit, prior, true, k.keys))
      }
    }

    // 4. Context rescoring: Subword 3-gram LM + owner's personal LM transitions and morphemes.
    let spPrevWords = extractPrevWords(leftUnits, false)
    let jnPrevWords = canJoin ? extractPrevWords(leftUnits, true) : []
    let prevWordForSpace: [UInt16] = spPrevWords.last ?? Self.noText
    let prevWordForJoin: [UInt16] = jnPrevWords.last ?? Self.noText

    if hasSubwordLm {
      var ctxBuf = [Int](repeating: 0, count: 64)
      var candBuf = [Int](repeating: 0, count: 32)

      // 4a. Rescore top space candidates using preceding words (including finished leftText).
      var spCtxLen = 0
      for i in 0..<spPrevWords.count {
        spCtxLen = encodeSubword(spPrevWords[i], true, &ctxBuf, spCtxLen)
      }
      if spCtxLen > 0 && !spaceMap.isEmpty {
        var spTop = Array(spaceMap.values)
        spTop.sort { Self.byCost($0, $1) }
        let lim = min(16, spTop.count)
        for i in 0..<lim {
          let sc = spTop[i]
          let cLen = encodeSubword(sc.text, true, &candBuf, 0)
          if cLen > 0 {
            let ctxC = scoreSubwordSeq(ctxBuf, spCtxLen, candBuf, cLen)
            let uncC = scoreSubwordMarginal(candBuf, cLen)
            let scaled = ((ctxC - uncC) * Self.swLmNum) / Self.swLmDen
            sc.cost += max(-96, min(80, scaled))
          }
        }
      }

      // 4b. Rescore top join candidates with zero-based intra-word morpheme ranking + cross-word.
      if canJoin && !joinMap.isEmpty {
        var preLen = 0
        for i in 0..<jnPrevWords.count {
          preLen = encodeSubword(jnPrevWords[i], true, &ctxBuf, preLen)
        }
        var leftToks = [Int](repeating: 0, count: 32)
        let leftTokLen = encodeSubword(leftText, true, &leftToks, 0)
        let leftCtxCost = preLen > 0 ? scoreSubwordSeq(ctxBuf, preLen, leftToks, leftTokLen) : 0
        let leftUncCost = scoreSubwordMarginal(leftToks, leftTokLen)

        var jnTop = Array(joinMap.values)
        jnTop.sort { Self.byCost($0, $1) }
        let lim = min(20, jnTop.count)
        var intraArr = [Int](repeating: 0, count: lim)
        var minIntra = Self.intMax
        for i in 0..<lim {
          let sc = jnTop[i]
          var joined = Array(leftText[0..<max(0, leftText.count - sc.deleteLeft)])
          joined.append(contentsOf: sc.text)
          let jLen = encodeSubword(joined, true, &candBuf, 0)
          if jLen > 0 {
            let jUncCost = scoreSubwordMarginal(candBuf, jLen)
            let intra = ((jUncCost - leftUncCost) * Self.swLmNum) / Self.swLmDen
            intraArr[i] = intra
            if intra < minIntra {
              minIntra = intra
            }
            if preLen > 0 {
              let jCtxCost = scoreSubwordSeq(ctxBuf, preLen, candBuf, jLen)
              let crossDelta =
                (((jCtxCost - leftCtxCost) - (jUncCost - leftUncCost)) * Self.swLmNum)
                / Self.swLmDen
              sc.cost += max(-48, min(48, crossDelta))
            }
          }
        }
        if minIntra < Self.intMax {
          for i in 0..<lim {
            let rel = min(64, max(0, intraArr[i] - minIntra))
            jnTop[i].cost += (rel * Self.swIntraNum) / Self.swIntraDen
          }
        }
      }
    }

    // 4c. Apply the owner's personal LM transitions (bigrams) and learned subwords/morphemes.
    if hasRichPersonal {
      if !spaceMap.isEmpty {
        for sc in spaceMap.values {
          let bg = personal.bigramBonusOf(prevWordForSpace, sc.text)
          if bg > 0 {
            sc.cost -= bg
            sc.known = true
          }
          let mb = personal.morphemeBonusOf(sc.text)
          if mb > 0 {
            sc.cost -= mb / 2
            if mb >= 16 {
              sc.known = true
            }
          }
        }
      }
      if canJoin && !joinMap.isEmpty {
        for sc in joinMap.values {
          var joined = Array(leftText[0..<max(0, leftText.count - sc.deleteLeft)])
          joined.append(contentsOf: sc.text)
          let bg = max(
            personal.bigramBonusOf(leftText, sc.text),
            personal.bigramBonusOf(prevWordForJoin, joined))
          if bg > 0 {
            sc.cost -= bg
            sc.known = true
          }
          let mb = personal.morphemeBonusOf(sc.text)
          if mb > 0 {
            sc.cost -= mb
            if mb >= 16 {
              sc.known = true
            }
          }
        }
      }
    }

    let spaceList = Self.rank(spaceMap, maxResults)
    let joinList = Self.rank(joinMap, maxResults)
    if spaceList.isEmpty && joinList.isEmpty {
      return Result.empty
    }

    var preferJoin = false
    var modeMargin = 999
    if !joinList.isEmpty {
      if spaceList.isEmpty {
        preferJoin = true
      } else {
        var pEnd = wordEndProbability(leftText)
        if hasPersonal && personalPrefixCost(leftText, Self.noText) >= 0 {
          // The owner's own word is finished; the start of one of them is not.
          pEnd = personalExact ? max(pEnd, 0.5) : min(pEnd, 0.25)
        }
        if chunking {
          pEnd *= Self.chunkingEndFactor
        }
        var joinScore = joinList[0].cost + Self.cost16(max(1.0 - pEnd, 0.002))
        let spaceScore = spaceList[0].cost + Self.cost16(max(pEnd, 0.002))
        // Add calibrated subword LM space-vs-join log-odds.
        if hasSubwordLm && canJoin {
          var ctxBuf = [Int](repeating: 0, count: 64)
          var candBuf = [Int](repeating: 0, count: 32)
          var preLen = 0
          for i in 0..<jnPrevWords.count {
            preLen = encodeSubword(jnPrevWords[i], true, &ctxBuf, preLen)
          }
          var leftToks = [Int](repeating: 0, count: 32)
          let leftTokLen = encodeSubword(leftText, true, &leftToks, 0)
          let leftCtxCost = scoreSubwordSeq(ctxBuf, preLen, leftToks, leftTokLen)

          var spCtxLen = preLen
          var li = 0
          while li < leftTokLen && spCtxLen < ctxBuf.count {
            ctxBuf[spCtxLen] = leftToks[li]
            spCtxLen += 1
            li += 1
          }
          let spLen = encodeSubword(spaceList[0].text, true, &candBuf, 0)
          let spLm = (scoreSubwordSeq(ctxBuf, spCtxLen, candBuf, spLen) * Self.swLmNum) / Self.swLmDen

          let j0 = joinList[0]
          var joined = Array(leftText[0..<max(0, leftText.count - j0.deleteLeft)])
          joined.append(contentsOf: j0.text)
          let jLen = encodeSubword(joined, true, &candBuf, 0)
          let jnLm =
            ((scoreSubwordSeq(ctxBuf, preLen, candBuf, jLen) - leftCtxCost) * Self.swLmNum)
            / Self.swLmDen

          let lmDiff = max(-64, min(64, jnLm - spLm))
          joinScore += (lmDiff * Self.swModeNum) / Self.swModeDen
        }
        preferJoin = joinScore < spaceScore
        modeMargin = abs(spaceScore - joinScore)
      }
    }

    let winList = preferJoin ? joinList : spaceList
    let best = winList[0]
    let bestMargin = winList.count >= 2 ? (winList[1].cost - best.cost) : 999
    let reqModeMargin =
      (preferJoin && best.deleteLeft == 0)
      ? Self.autoAcceptJoinCompoundMode16
      : Self.autoAcceptMinMode16
    let autoAccept =
      best.known
      && best.keys.count >= Self.autoAcceptMinKeys
      && best.fit <= Self.autoAcceptMaxFit16
      && bestMargin >= Self.autoAcceptMinMargin16
      && modeMargin >= reqModeMargin

    var spaceOut: [Candidate] = []
    spaceOut.reserveCapacity(spaceList.count)
    for i in 0..<spaceList.count {
      let sc = spaceList[i]
      spaceOut.append(
        Candidate(
          text: Self.string(sc.text), deleteLeft: 0, attach: false,
          keys: Self.keyLetters(sc.keys)))
    }
    var joinOut: [Candidate] = []
    joinOut.reserveCapacity(joinList.count)
    for i in 0..<joinList.count {
      let sc = joinList[i]
      joinOut.append(
        Candidate(
          text: Self.string(sc.text), deleteLeft: sc.deleteLeft, attach: true,
          keys: Self.keyLetters(sc.keys)))
    }
    return Result(space: spaceOut, join: joinOut, preferJoin: preferJoin, autoAccept: autoAccept)
  }

  /// Sum of personal cluster bonuses in `text`, capped so geometry always stays in charge.
  private func personalClusterBonus(_ text: [UInt16]) -> Int {
    let cls = GlidePersonal.extractClustersUnits(text)
    var total = 0
    for i in 0..<cls.count {
      total += personal.clusterBonusOf(cls[i])
      if total >= Self.personalClusterCap16 {
        return Self.personalClusterCap16
      }
    }
    return total
  }

  /// Extracts up to 3 preceding Malayalam words from `left`, stopping at sentence breaks.
  /// When `dropTrailingIncomplete` is true, the word right against the cursor is omitted.
  private func extractPrevWords(_ left: [UInt16], _ dropTrailingIncomplete: Bool) -> [[UInt16]] {
    var words: [[UInt16]] = []
    words.reserveCapacity(4)
    if left.isEmpty {
      return words
    }
    var end = left.count
    if dropTrailingIncomplete {
      while end > 0 && symOfChar(left[end - 1]) >= 0 {
        end -= 1
      }
    }
    var i = end
    while i > 0 && words.count < 3 {
      while i > 0 && symOfChar(left[i - 1]) < 0 {
        let sep = left[i - 1]
        if sep == 0x002E || sep == 0x003F || sep == 0x0021 || sep == 0x000A {
          words.reverse()
          return words
        }
        i -= 1
      }
      let wEnd = i
      while i > 0 && symOfChar(left[i - 1]) >= 0 {
        i -= 1
      }
      if wEnd > i && wEnd - i <= 24 {
        words.append(Array(left[i..<wEnd]))
      }
    }
    words.reverse()
    return words
  }

  /// Viterbi subword tokenization of a single Malayalam word into token IDs (shifted by +2).
  private func encodeSubword(
    _ word: [UInt16], _ addSpiece: Bool, _ out: inout [Int], _ off: Int
  ) -> Int {
    let rawLen = word.count
    let n = addSpiece ? rawLen + 1 : rawLen
    var best = [Int](repeating: 1 << 28, count: n + 1)
    var prevPos = [Int](repeating: -1, count: n + 1)
    var prevId = [Int](repeating: -1, count: n + 1)
    best[0] = 0
    for i in 0..<n {
      if best[i] >= (1 << 27) {
        continue
      }
      var cur = 0
      for j in i..<n {
        let ch: UInt16 = addSpiece ? (j == 0 ? Self.swSpiece : word[j - 1]) : word[j]
        let a = Self.swCharIdx(ch)
        if a < 0 {
          break
        }
        cur = swTrieNext[cur][a]
        if cur < 0 {
          break
        }
        let pid = swTriePiece[cur]
        if pid >= 0 {
          let sc = best[i] + swPieceCost[pid]
          if sc < best[j + 1] {
            best[j + 1] = sc
            prevPos[j + 1] = i
            prevId[j + 1] = pid
          }
        }
      }
    }
    var count = 0
    var pos = n
    var rev = [Int](repeating: 0, count: n)
    while pos > 0 && prevId[pos] >= 0 {
      rev[count] = prevId[pos] + 2
      count += 1
      pos = prevPos[pos]
    }
    var outOff = off
    var i = count - 1
    while i >= 0 {
      if outOff < out.count {
        out[outOff] = rev[i]
        outOff += 1
      }
      i -= 1
    }
    return outOff
  }

  private func findSwBg(_ key: UInt32) -> Int {
    var lo = 0
    var hi = swBgKeys.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let v = swBgKeys[mid]
      if v == key {
        return mid
      }
      if v < key {
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    return -1
  }

  private func findSwTg(_ key: Int64) -> Int {
    var lo = 0
    var hi = swTgKeys.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let v = swTgKeys[mid]
      if v == key {
        return mid
      }
      if v < key {
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    return -1
  }

  private func scoreSubwordTok(_ h2: Int, _ h1: Int, _ t: Int) -> Int {
    let k3: Int64 = (Int64(h2) << 32) | (Int64(h1) << 16) | Int64(t & 0xFFFF)
    let i3 = findSwTg(k3)
    if i3 >= 0 {
      return Int(swTgCost[i3])
    }
    var bow3 = 0
    let kCtx = UInt32(truncatingIfNeeded: (h2 << 16) | (h1 & 0xFFFF))
    let iCtx = findSwBg(kCtx)
    if iCtx >= 0 {
      bow3 = Int(swBgBow[iCtx])
    }
    let k2 = UInt32(truncatingIfNeeded: (h1 << 16) | (t & 0xFFFF))
    let i2 = findSwBg(k2)
    if i2 >= 0 {
      return bow3 + Int(swBgCost[i2])
    }
    return bow3 + Int(swUBow[h1]) + Int(swUCost[t])
  }

  private func scoreSubwordSeq(_ ctx: [Int], _ ctxLen: Int, _ cand: [Int], _ candLen: Int) -> Int {
    var h2 = ctxLen >= 2 ? ctx[ctxLen - 2] : Self.swBos
    var h1 = ctxLen >= 1 ? ctx[ctxLen - 1] : Self.swBos
    var total = 0
    for i in 0..<candLen {
      let t = cand[i]
      total += scoreSubwordTok(h2, h1, t)
      h2 = h1
      h1 = t
    }
    return total
  }

  private func scoreSubwordBg(_ h1: Int, _ t: Int) -> Int {
    let k2 = UInt32(truncatingIfNeeded: (h1 << 16) | (t & 0xFFFF))
    let i2 = findSwBg(k2)
    if i2 >= 0 {
      return Int(swBgCost[i2])
    }
    return Int(swUBow[h1]) + Int(swUCost[t])
  }

  /// Unconditional subword cost of a word (unigram for the first piece, bigram for the second,
  /// trigram onward), without sentence-start bias so mid-sentence backoff never skews candidates.
  private func scoreSubwordMarginal(_ cand: [Int], _ candLen: Int) -> Int {
    if candLen <= 0 {
      return 0
    }
    var total = Int(swUCost[cand[0]])
    if candLen >= 2 {
      total += scoreSubwordBg(cand[0], cand[1])
    }
    if candLen >= 3 {
      for i in 2..<candLen {
        total += scoreSubwordTok(cand[i - 2], cand[i - 1], cand[i])
      }
    }
    return total
  }

  /// The keys of a reading as lowercase letters: letter number 0 is a, 25 is z.
  private static func keyLetters(_ keys: [UInt8]) -> String {
    var out = [UInt8](repeating: 0, count: keys.count)
    for i in 0..<out.count {
      out[i] = 97 &+ keys[i] // 97 is 'a'
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// Java's BY_COST comparator as a strict "comes before". Two entries it does not tell apart
  /// have the same text and cost and can differ only in their keys; Swift's sort is stable, as
  /// Java's is, so such entries keep their order on both platforms.
  private static func byCost(_ a: Scored, _ b: Scored) -> Bool {
    if a.cost != b.cost {
      return a.cost < b.cost
    }
    let c = Self.compareText(a.text, b.text)
    if c != 0 {
      return c < 0
    }
    if a.deleteLeft != b.deleteLeft {
      return a.deleteLeft < b.deleteLeft
    }
    return a.fit < b.fit
  }

  private static func putBetter(_ map: inout [[UInt16]: Scored], _ cand: Scored) {
    // Java keys the map by the text, with the digit of deleteLeft in front when it is not 0.
    var id = cand.text
    if cand.deleteLeft != 0 {
      id.insert(UInt16(truncatingIfNeeded: 48 + cand.deleteLeft), at: 0)
    }
    if let prev = map[id] {
      if cand.cost < prev.cost {
        map[id] = cand
      }
    } else {
      map[id] = cand
    }
  }

  private static func rank(_ map: [[UInt16]: Scored], _ maxResults: Int) -> [Scored] {
    var all = Array(map.values)
    all.sort { (a: Scored, b: Scored) -> Bool in
      return Self.byCost(a, b)
    }
    var out: [Scored] = []
    out.reserveCapacity(min(maxResults, all.count))
    var i = 0
    while i < all.count && out.count < maxResults {
      let sc = all[i]
      i += 1
      let behind = sc.cost - all[0].cost
      if behind > Self.window16 {
        break
      }
      if !sc.known && behind > Self.oovWindow16 {
        continue
      }
      out.append(sc)
    }
    return out
  }

  /// Cost of ending the stroke's text here. Text that ends in a virama is a finished word (nobody
  /// glides half a cluster), so it pays the full price of a word end; anything else may be a
  /// fragment of a longer word and pays at most a small fixed price.
  private func endCost(_ text: [UInt16], _ hist: Int) -> Int {
    let eos = lmCostOf(hist, Self.symEos)
    let closed = !text.isEmpty && text[text.count - 1] == Self.virama
    return closed ? eos : min(eos, Self.fragment16)
  }

  /// Java: `(int) Math.round(-Math.log(p) * 16.0)`.
  private static func cost16(_ p: Double) -> Int {
    let x = -log(p) * 16.0
    if x.isNaN {
      return 0
    }
    let rounded = (x + 0.5).rounded(.down)
    // Math.round stops at the ends of the long range, and the int cast keeps the low 32 bits:
    // p == 0 gives -1 in Java. Without these two lines Swift would trap on an infinite cost.
    if rounded >= 9223372036854775807.0 {
      return -1
    }
    if rounded <= -9223372036854775808.0 {
      return 0
    }
    return Int(Int32(truncatingIfNeeded: Int64(rounded)))
  }

  /// Keeps the trailing run of Malayalam letters the language model knows.
  private func cleanLeft(_ left: [UInt16]) -> [UInt16] {
    let end = left.count
    var startAt = end
    while startAt > 0 && symOfChar(left[startAt - 1]) >= 0 && end - startAt < 24 {
      startAt -= 1
    }
    return Array(left[startAt..<end])
  }

  private func symOfChar(_ c: UInt16) -> Int {
    return (c >= 0x0D00 && c < 0x0D80) ? symOf[Int(c) - 0x0D00] : -1
  }

  private func resolvePinnedKey(_ pinned: Character?, _ x: Float, _ y: Float) -> Int {
    // Java: Character.toLowerCase(pinned), where an unknown key is '\0'.
    var lo: UInt16 = 0
    if let ch = pinned, let unit = ch.lowercased().utf16.first {
      lo = unit
    }
    if lo >= 97 && lo <= 122 && keyValid[Int(lo) - 97] {
      return Int(lo) - 97
    }
    var best = -1
    var bestD: Float = 2.5 * 2.5
    for i in 0..<26 {
      if !keyValid[i] {
        continue
      }
      let dx = keyX[i] - x
      let dy = keyY[i] - y
      let d2 = dx * dx + dy * dy
      if d2 < bestD {
        bestD = d2
        best = i
      }
    }
    return best
  }

  // ---------------------------------------------------------------------------------------------
  // Stroke analysis: turns (anchors) and passed keys
  // ---------------------------------------------------------------------------------------------

  private func buildFinePath(_ s: Stroke, _ xs: [Float], _ ys: [Float], _ count: Int) {
    var m = Self.toInt(s.strokeLen / Self.fineStep + 0.5) + 1
    m = max(2, min(Self.fineMax, m))
    _ = Self.resample(xs, ys, count, &s.fX, &s.fY, m)
    s.fineN = m
    s.cornerCount = 0
    for i in 0..<m {
      s.fCos[i] = 2
    }
    for i in stride(from: Self.arm, to: m - Self.arm, by: 1) {
      let v1x = s.fX[i] - s.fX[i - Self.arm]
      let v1y = s.fY[i] - s.fY[i - Self.arm]
      let v2x = s.fX[i + Self.arm] - s.fX[i]
      let v2y = s.fY[i + Self.arm] - s.fY[i]
      let n1 = Self.dist(v1x, v1y)
      let n2 = Self.dist(v2x, v2y)
      if n1 < 0.3 || n2 < 0.3 {
        continue
      }
      s.fCos[i] = (v1x * v2x + v1y * v2y) / (n1 * n2)
    }
    for i in stride(from: Self.arm, to: m - Self.arm, by: 1) {
      if s.cornerCount >= s.cornerPos.count {
        break
      }
      let c = s.fCos[i]
      if c > Self.cosCorner {
        continue
      }
      // Sharpest point within two steps on either side; the earlier one wins a tie.
      var sharpest = true
      var j = max(Self.arm, i - 2)
      let jLast = min(m - Self.arm - 1, i + 2)
      while j <= jLast {
        let sharper: Bool = j < i ? (s.fCos[j] <= c) : (j > i && s.fCos[j] < c)
        if sharper {
          sharpest = false
          break
        }
        j += 1
      }
      if sharpest {
        s.cornerPos[s.cornerCount] = i
        s.cornerCount += 1
      }
    }
  }

  private func buildEvents(_ s: Stroke, _ startIdx: Int, _ endIdx: Int) {
    let m = s.fineN
    var n = 0
    s.evPos[n] = 0
    s.evKind[n] = Self.evStart
    s.evAltN[n] = 1
    s.evAltKey[n][0] = startIdx
    s.evAltCost[n][0] = 0
    n += 1

    // Turns: the keys near the turning point, nearest first.
    for ci in 0..<s.cornerCount {
      if n >= Self.maxEvents - 1 {
        break
      }
      let pos = s.cornerPos[ci]
      let px = s.fX[pos]
      let py = s.fY[pos]
      var altN = 0
      // Java writes straight into row n of evAltKey and evAltCost; the rows are stored below,
      // once the turn is known to have a key.
      var keys = [Int](repeating: 0, count: 3)
      var costs = [Int](repeating: 0, count: 3)
      var d2s = [Float](repeating: 0, count: 3)
      for k in 0..<26 {
        if !keyValid[k] {
          continue
        }
        let dx = keyX[k] - px
        let dy = keyY[k] - py
        let d2 = dx * dx + dy * dy
        if d2 > Self.anchorR2 {
          continue
        }
        var at = altN < 3 ? altN : 3
        while at > 0 && d2s[at - 1] > d2 {
          at -= 1
        }
        if at >= 3 {
          continue
        }
        var j = min(altN, 2)
        while j > at {
          d2s[j] = d2s[j - 1]
          keys[j] = keys[j - 1]
          j -= 1
        }
        d2s[at] = d2
        keys[at] = k
        if altN < 3 {
          altN += 1
        }
      }
      if altN == 0 {
        continue
      }
      for j in 0..<altN {
        costs[j] = Self.toInt(Self.anchorDist16 * d2s[j] + 0.5)
      }
      s.evAltKey[n] = keys
      s.evAltCost[n] = costs
      s.evPos[n] = pos
      s.evKind[n] = Self.evCorner
      s.evAltN[n] = altN
      s.evCorner[n] = ci
      n += 1
    }
    let cornerEnd = n

    // Keys the stroke passed over without turning.
    for k in 0..<26 {
      if n >= Self.maxEvents - 1 {
        break
      }
      if !keyValid[k] {
        continue
      }
      var inside = false
      var runStart = 0
      var bestI = 0
      var bestD2: Float = 0
      for i in 0...m {
        var d2 = Self.visitR2
        if i < m {
          let dx = keyX[k] - s.fX[i]
          let dy = keyY[k] - s.fY[i]
          d2 = dx * dx + dy * dy
        }
        if d2 < Self.visitR2 {
          if !inside {
            inside = true
            runStart = i
            bestD2 = d2
            bestI = i
          } else if d2 < bestD2 {
            bestD2 = d2
            bestI = i
          }
          continue
        }
        if !inside {
          continue
        }
        inside = false
        let runEnd = i - 1
        if (k == startIdx && runStart == 0) || (k == endIdx && runEnd == m - 1) {
          continue // the start and end keys are their own events
        }
        var claimed = false
        var e = 1
        while e < cornerEnd && !claimed {
          // A turn made on this very key is the same visit. A turn on a neighbouring key is
          // not: gliding a-s or g-h passes over one key and turns on the next.
          claimed = s.evAltKey[e][0] == k && abs(s.evPos[e] - bestI) <= Self.mergeWindow
          e += 1
        }
        if claimed || n >= Self.maxEvents - 1 {
          continue
        }
        s.evPos[n] = bestI
        s.evKind[n] = Self.evPass
        s.evAltN[n] = 1
        s.evAltKey[n][0] = k
        s.evAltCost[n][0] = Self.passBase16 + Self.toInt(Self.passDist16 * bestD2 + 0.5)
        n += 1
      }
    }

    s.evPos[n] = m - 1
    s.evKind[n] = Self.evEnd
    s.evAltN[n] = 1
    s.evAltKey[n][0] = endIdx
    s.evAltCost[n][0] = 0
    n += 1
    s.evN = n

    // Order by position along the stroke (insertion sort keeps equal positions stable).
    for i in stride(from: 2, to: n - 1, by: 1) {
      let pos = s.evPos[i]
      let kind = s.evKind[i]
      let altN = s.evAltN[i]
      let corner = s.evCorner[i]
      let keys = s.evAltKey[i]
      let costs = s.evAltCost[i]
      var j = i - 1
      while j >= 1 && s.evPos[j] > pos {
        s.evPos[j + 1] = s.evPos[j]
        s.evKind[j + 1] = s.evKind[j]
        s.evAltN[j + 1] = s.evAltN[j]
        s.evCorner[j + 1] = s.evCorner[j]
        s.evAltKey[j + 1] = s.evAltKey[j]
        s.evAltCost[j + 1] = s.evAltCost[j]
        j -= 1
      }
      s.evPos[j + 1] = pos
      s.evKind[j + 1] = kind
      s.evAltN[j + 1] = altN
      s.evCorner[j + 1] = corner
      s.evAltKey[j + 1] = keys
      s.evAltCost[j + 1] = costs
    }
  }

  private func precomputeMinDists(_ s: Stroke) {
    for k in 0..<26 {
      s.minKeyDist[k] = 99
      s.near[k] = [Int](repeating: 0, count: s.fineN)
    }
    for i in 0..<s.fineN {
      for k in 0..<26 {
        if !keyValid[k] {
          continue
        }
        let dx = s.fX[i] - keyX[k]
        let dy = s.fY[i] - keyY[k]
        let d2 = dx * dx + dy * dy
        if d2 <= Self.nearR2 {
          s.near[k][s.nearN[k]] = i
          s.nearN[k] += 1
          let d = d2.squareRoot()
          if d < s.minKeyDist[k] {
            s.minKeyDist[k] = d
          }
        }
      }
    }
    for ci in 0..<s.cornerCount {
      let cx = s.fX[s.cornerPos[ci]]
      let cy = s.fY[s.cornerPos[ci]]
      for k in 0..<26 {
        s.cornerKeyDist[ci][k] = keyValid[k] ? Self.dist(keyX[k] - cx, keyY[k] - cy) : 99
      }
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Known words
  // ---------------------------------------------------------------------------------------------

  /// Cheap test before the full comparison: the stroke must pass near the letters
  /// `keys[off + 1 .. off + count - 1]` in that order, each about as far along as the keys
  /// are apart. A long word may miss one letter.
  private func visitsInOrder(_ keys: [UInt8], _ off: Int, _ count: Int, _ s: Stroke) -> Bool {
    let step = s.strokeLen / Float(s.fineN - 1)
    var pos = 0
    var missesLeft = count >= 6 ? 1 : 0
    var gap: Float = 0 // key-to-key distance since the last letter the stroke was seen at
    var k = 1
    while k < count {
      let key = Int(keys[off + k])
      gap += keyPairDist[Int(keys[off + k - 1])][key]
      // "Near" reaches 1.1 keys either side, so two visits can be 2.2 closer than the keys.
      let from = pos + max(0, Self.toInt((gap - 2.2) / step))
      let until = pos + Self.toInt((gap * 1.5 + 3.0) / step)
      let idx = s.near[key]
      var lo = 0
      var hi = s.nearN[key]
      while lo < hi {
        let mid = (lo + hi) >> 1
        if idx[mid] < from {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      if lo == s.nearN[key] || idx[lo] > until {
        // Java: if (missesLeft-- == 0) return false;
        if missesLeft == 0 {
          return false
        }
        missesLeft -= 1
      } else {
        pos = idx[lo]
        gap = 0
      }
      k += 1
    }
    return true
  }

  /// True when the stroke passes near `key` somewhere in fine-path positions lo..hi.
  private static func nearAround(_ s: Stroke, _ key: Int, _ lo: Int, _ hi: Int) -> Bool {
    let idx = s.near[key]
    var a = 0
    var b = s.nearN[key]
    while a < b {
      let mid = (a + b) >> 1
      if idx[mid] < lo {
        a = mid + 1
      } else {
        b = mid
      }
    }
    return a < s.nearN[key] && idx[a] <= hi
  }

  private func scoreLexicon(_ s: Stroke, _ startIdx: Int, _ endIdx: Int, _ out: inout [Scored]) {
    let bucket = startIdx * 26 + endIdx
    var best = Self.intMax - Self.window16
    let tFrom = bucketStart[bucket]
    let tTo = bucketStart[bucket + 1]
    for t in tFrom..<max(tFrom, tTo) {
      let off = Int(tOff[t])
      let len = Int(tOff[t + 1]) - off
      if !visitsInOrder(tKeys, off, len - 1, s) {
        continue
      }
      for i in 0..<len {
        s.keyBuf[i] = tKeys[off + i]
      }
      var fit = fitCost(s.keyBuf, len, s)
      if fit < 0 {
        continue
      }
      fit += Int(tPen[t])
      let w = Int(tWord[t])
      let prior = Int(wCost[w])
      if fit + prior > best + Self.window16 {
        continue // too far behind the best word so far to ever be shown
      }
      best = min(best, fit + prior)
      let word: [UInt16] = Array(wPool[Int(wOff[w])..<Int(wOff[w + 1])])
      let used: [UInt8] = Array(tKeys[off..<(off + len)])
      out.append(Scored(word, 0, fit, prior, true, used))
    }
  }

  /// Every lexicon word is also a stem: its ending decides which case endings and particles it
  /// takes and how they attach, so യാസർ gives യാസറിൻ്റെ and കേരളം gives കേരളത്തിലേക്ക് without either
  /// form being listed. Each word carries how readily it inflects, learned from the corpus, so
  /// that particles such as ആണ് do not sprout endings.
  private func scoreLexiconEndings(
    _ s: Stroke, _ startIdx: Int, _ endIdx: Int, _ out: inout [Scored]
  ) {
    var best = Self.intMax - Self.window16
    for i in 0..<out.count {
      best = min(best, out[i].cost)
    }
    // A finger cuts corners, so the stroke is rarely longer than the path through the keys.
    let maxPath = s.strokeLen * 1.3 + 0.6
    let minPath = s.strokeLen * 0.62 - 0.3
    let fineStep = s.strokeLen / Float(s.fineN - 1)
    let tFrom = bucketStart[startIdx * 26]
    let to = bucketStart[(startIdx + 1) * 26]
    for t in tFrom..<max(tFrom, to) {
      let stemLen = Int(tStem[t])
      if stemLen < 2 {
        continue
      }
      let off = Int(tOff[t])
      // Cheap tests first. Most words fail on their second or third letter, and that answer
      // is the same for every word sharing those letters, so it is worked out once per stroke.
      let k2 = Int(tKeys[off + 1])
      let d12 = keyPairDist[startIdx][k2]
      if s.secondFits[k2] == 0 {
        let ok = Self.nearAround(s, k2, 0, Self.toInt((d12 * 1.25 + 0.8) / fineStep))
        s.secondFits[k2] = ok ? 1 : 2
      }
      if s.secondFits[k2] == 2 {
        continue
      }
      if stemLen >= 3 {
        let k3 = Int(tKeys[off + 2])
        let pair = k2 * 26 + k3
        if s.thirdFits[pair] == 0 {
          let d = d12 + keyPairDist[k2][k3]
          let ok = Self.nearAround(
            s, k3, Self.toInt((d * 0.55 - 0.5) / fineStep),
            Self.toInt((d * 1.25 + 0.8) / fineStep))
          s.thirdFits[pair] = ok ? 1 : 2
        }
        if s.thirdFits[pair] == 2 {
          continue
        }
      }
      let w = Int(tWord[t])
      let base = Int(wCost[w]) + Int(wInfl[w]) + Self.l2_16
      if base > best + Self.window16 {
        continue
      }
      let kind = Int(wKind[w])
      let cls1 = Self.classOfKind(kind)
      let cls2 = kind == Self.kChilluN ? 2 : (kind == Self.kViramaT ? 3 : -1)
      let first: [Suffix] = endingsBy[cls1][endIdx]
      let second: [Suffix] = cls2 >= 0 ? endingsBy[cls2][endIdx] : []
      if first.isEmpty && second.isEmpty {
        continue
      }
      // The word must fit inside the stroke, the stroke must be near the word's last letter
      // about that far along, and it must visit the letters in order.
      var stemPath: Float = 0
      var sk = 1
      while sk < stemLen {
        stemPath += keyPairDist[Int(tKeys[off + sk - 1])][Int(tKeys[off + sk])]
        sk += 1
      }
      let lastKey = Int(tKeys[off + stemLen - 1])
      if stemPath + keyPairDist[lastKey][endIdx] > maxPath {
        continue
      }
      let lastFrom = Self.toInt((stemPath * 0.55 - 0.5) / fineStep)
      let lastUntil = Self.toInt((stemPath * 1.25 + 0.8) / fineStep)
      if !Self.nearAround(s, lastKey, lastFrom, lastUntil) {
        continue
      }
      if !visitsInOrder(tKeys, off, stemLen, s) {
        continue
      }
      var word: [UInt16]? = nil
      for pass in 0..<2 {
        let list: [Suffix] = pass == 0 ? first : second
        let cls = pass == 0 ? cls1 : cls2
        if list.isEmpty {
          continue
        }
        for xi in 0..<list.count {
          let sf = list[xi]
          let prior = base + sf.cost
          if prior > best + Self.window16 {
            continue
          }
          let sfFirst = Int(sf.keys[0])
          let skip = lastKey == sfFirst ? 1 : 0
          let len = stemLen + sf.keys.count - skip
          if len > Self.maxKeyLen {
            continue
          }
          var path = stemPath + keyPairDist[lastKey][sfFirst]
          var pk = 1
          while pk < sf.keys.count {
            path += keyPairDist[Int(sf.keys[pk - 1])][Int(sf.keys[pk])]
            pk += 1
          }
          if path < minPath || path > maxPath {
            continue
          }
          for i in 0..<stemLen {
            s.keyBuf[i] = tKeys[off + i]
          }
          for i in 0..<(sf.keys.count - skip) {
            s.keyBuf[stemLen + i] = sf.keys[skip + i]
          }
          if !visitsInOrder(s.keyBuf, 0, len - 1, s) {
            continue
          }
          var fit = fitCost(s.keyBuf, len, s)
          if fit < 0 {
            continue
          }
          fit += Int(tPen[t])
          if fit + prior > best + Self.window16 {
            continue
          }
          let wordText: [UInt16]
          if let cached = word {
            wordText = cached
          } else {
            wordText = Array(wPool[Int(wOff[w])..<Int(wOff[w + 1])])
            word = wordText
          }
          let n = wordText.count
          let used: [UInt8] = Array(s.keyBuf[0..<len])
          if kind == Self.kChillu && wordText[n - 1] == 0x0D7C {
            let rra = (Int(wFlags[w]) & Self.wfOpensRra) != 0
            let stem = Array(wordText[0..<(n - 1)])
            let usual: UInt16 = rra ? 0x0D31 : 0x0D30
            let unusual: UInt16 = rra ? 0x0D30 : 0x0D31
            var usualText = stem
            usualText.append(usual)
            usualText.append(contentsOf: sf.ml)
            var unusualText = stem
            unusualText.append(unusual)
            unusualText.append(contentsOf: sf.ml)
            out.append(Scored(usualText, 0, fit, prior, true, used))
            out.append(Scored(unusualText, 0, fit, prior + Self.unusualOpening16, true, used))
          } else {
            let text = Self.attach(wordText, kind, cls, sf.ml)
            out.append(Scored(text, 0, fit, prior, true, used))
          }
          best = min(best, fit + prior)
        }
      }
    }
  }

  /// Index into classLetters of the main ending class for a word of the given kind.
  private static func classOfKind(_ kind: Int) -> Int {
    switch kind {
    case Self.kM:
      return 0
    case Self.kI:
      return 4
    case Self.kU:
      return 5
    case Self.kA:
      return 6
    default:
      return 1 // chillu and virama words open into a consonant
    }
  }

  /// Writes `word` with an ending of class `cls` (an index into classLetters).
  private static func attach(
    _ word: [UInt16], _ kind: Int, _ cls: Int, _ ending: [UInt16]
  ) -> [UInt16] {
    let n = word.count
    var out: [UInt16]
    switch kind {
    case Self.kM:
      out = Array(word[0..<(n - 1)])
    case Self.kChillu, Self.kChilluN:
      if cls == 2 {
        out = word
      } else {
        out = Array(word[0..<(n - 1)])
        out.append(Self.openOf(word[n - 1]))
      }
    case Self.kVirama, Self.kViramaT:
      if cls == 3 {
        out = word
        out.append(word[n - 2])
      } else {
        out = Array(word[0..<(n - 1)])
      }
    default:
      out = word
    }
    out.append(contentsOf: ending)
    return out
  }

  /// The consonant a chillu opens into before a vowel (ർ is handled by the caller).
  private static func openOf(_ chillu: UInt16) -> UInt16 {
    switch chillu {
    case 0x0D7A:
      return 0x0D23
    case 0x0D7B:
      return 0x0D28
    case 0x0D7D:
      return 0x0D32
    case 0x0D7E:
      return 0x0D33
    default:
      return 0x0D30
    }
  }

  /// The chillu a consonant closes into at the end of a word, or 0.
  private static func closeOf(_ consonant: UInt16) -> UInt16 {
    switch consonant {
    case 0x0D23:
      return 0x0D7A
    case 0x0D28:
      return 0x0D7B
    case 0x0D30, 0x0D31:
      return 0x0D7C
    case 0x0D32:
      return 0x0D7D
    case 0x0D33:
      return 0x0D7E
    default:
      return 0
    }
  }

  /// How a word ending in these characters takes endings (k constants).
  private static func kindOf(_ last: UInt16, _ before: UInt16, _ before2: UInt16) -> Int {
    if last == Self.anusvara {
      return Self.kM
    }
    if last == Self.chilluN {
      return Self.kChilluN
    }
    if last >= 0x0D7A && last <= 0x0D7E {
      return Self.kChillu
    }
    if last == Self.virama {
      let doubles = (before == 0x0D1F || before == 0x0D31) && before2 != Self.virama
      return doubles ? Self.kViramaT : Self.kVirama
    }
    // Java tests these three groups with chains of ==; the groups do not overlap.
    switch last {
    case 0x0D3F, 0x0D40, 0x0D46, 0x0D47, 0x0D48, 0x0D07, 0x0D08, 0x0D0E, 0x0D0F, 0x0D10:
      return Self.kI
    case 0x0D41, 0x0D42, 0x0D4A, 0x0D4B, 0x0D57, 0x0D4C:
      return Self.kU
    case 0x0D15...0x0D39, 0x0D3E, 0x0D05, 0x0D06:
      return Self.kA
    default:
      return Self.kNone
    }
  }

  private func scoreStemSuffix(_ s: Stroke, _ startIdx: Int, _ endIdx: Int, _ out: inout [Scored]) {
    let stems = stemsByStart[startIdx]
    let suffixes = suffixesByEnd[endIdx]
    if stems.isEmpty || suffixes.isEmpty {
      return
    }
    for si in 0..<stems.count {
      let st = stems[si]
      let stLen = st.keys.count
      // Skip stems whose letters the stroke does not visit in order, before trying any suffix.
      if !visitsInOrder(st.keys, 0, stLen, s) {
        continue
      }
      for xi in 0..<suffixes.count {
        let sf = suffixes[xi]
        if sf.cls != st.cls {
          continue
        }
        let len = Self.joinKeys(st.keys, sf.keys, &s.keyBuf)
        if len < 0 {
          continue
        }
        let fit = fitCost(s.keyBuf, len, s)
        if fit < 0 {
          continue
        }
        let used: [UInt8] = Array(s.keyBuf[0..<len])
        out.append(Scored(st.ml + sf.ml, 0, fit, st.cost + sf.cost + Self.l2_16, true, used))
      }
    }
  }

  private func scoreNameParts(_ s: Stroke, _ startIdx: Int, _ endIdx: Int, _ out: inout [Scored]) {
    let lefts = leftByStart[startIdx]
    let rights = rightByEnd[endIdx]
    if lefts.isEmpty || rights.isEmpty {
      return
    }
    for li in 0..<lefts.count {
      let lp = lefts[li]
      if !visitsInOrder(lp.keys, 0, lp.keys.count, s) {
        continue
      }
      for ri in 0..<rights.count {
        let rp = rights[ri]
        if lp.ml == rp.ml {
          continue
        }
        let len = Self.joinKeys(lp.keys, rp.keys, &s.keyBuf)
        if len < 0 {
          continue
        }
        let fit = fitCost(s.keyBuf, len, s)
        if fit < 0 {
          continue
        }
        let used: [UInt8] = Array(s.keyBuf[0..<len])
        out.append(
          Scored(lp.ml + rp.ml, 0, fit, lp.cost + rp.cost + Self.nameParts16, true, used))
      }
    }
  }

  // ---------------------------------------------------------------------------------------------
  // The owner's own words
  // ---------------------------------------------------------------------------------------------

  /// The owner's words whose keys start and end on the touched keys, compared like known words.
  private func scorePersonal(_ s: Stroke, _ startIdx: Int, _ endIdx: Int, _ out: inout [Scored]) {
    let p = personal
    for i in 0..<p.words.count {
      // nil stands for Java's null: the keys of this word are not known.
      guard let keys = p.keys[i] else {
        continue
      }
      // Java reads keys[0] without asking for a length; a key string shorter than two letters
      // never comes out of GlidePersonal and never fits a stroke, so it is skipped here.
      if keys.count < 2 || keys.count > Self.maxKeyLen || Int(keys[0]) != startIdx
        || Int(keys[keys.count - 1]) != endIdx
      {
        continue
      }
      if !visitsInOrder(keys, 0, keys.count - 1, s) {
        continue
      }
      let fit = fitCost(keys, keys.count, s)
      if fit < 0 {
        continue
      }
      out.append(Scored(p.words[i], 0, fit, p.cost[i], true, keys))
    }
  }

  /// A known word the owner uses is at least as likely as their use of it says.
  private func preferPersonal(_ known: inout [Scored]) {
    for i in 0..<known.count {
      let k = known[i]
      let at = personalIndex(k.text)
      if at >= 0 && personal.cost[at] < k.cost - k.fit {
        known[i] = Scored(k.text, k.deleteLeft, k.fit, personal.cost[at], true, k.keys)
      }
    }
  }

  /// Index of `text` among the owner's words, or -1.
  private func personalIndex(_ text: [UInt16]) -> Int {
    let words = personal.words
    var lo = 0
    var hi = words.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let c = Self.compareText(words[mid], text)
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

  /// Cost of the cheapest of the owner's words that starts with `a + b`, or -1 when none
  /// does. Sets `personalExact` when one of them is exactly `a + b`.
  private func personalPrefixCost(_ a: [UInt16], _ b: [UInt16]) -> Int {
    personalExact = false
    let words = personal.words
    let q: [UInt16] = b.isEmpty ? a : a + b
    var lo = 0
    var hi = words.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if Self.compareText(words[mid], q) < 0 {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    var best = -1
    var i = lo
    while i < words.count && i < lo + 64 && Self.startsWith(words[i], q) {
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

  /// Cost of continuing `kept` with `text` when that spells one of the owner's words
  /// or the start of one; a cost no continuation ever beats otherwise. Marks the continuation as
  /// backed.
  private func personalJoinCost(_ kept: [UInt16], _ text: [UInt16]) -> Int {
    let own = personalPrefixCost(kept, text)
    if own < 0 {
      return Self.intMax
    }
    joinBacked = true
    return Self.personalJoin16 + own / 8 + (personalExact ? 0 : Self.personalMore16)
  }

  /// Concatenates two key strings, merging a repeated letter at the seam; -1 if too long.
  private static func joinKeys(_ a: [UInt8], _ b: [UInt8], _ out: inout [UInt8]) -> Int {
    let skip = a[a.count - 1] == b[0] ? 1 : 0
    let len = a.count + b.count - skip
    if len > Self.maxKeyLen {
      return -1
    }
    for i in 0..<a.count {
      out[i] = a[i]
    }
    for i in 0..<(b.count - skip) {
      out[a.count + i] = b[skip + i]
    }
    return len
  }

  /// Geometry plus missed turns for a known word's keys, or -1 when they clearly differ.
  private func fitCost(_ keys: [UInt8], _ len: Int, _ s: Stroke) -> Int {
    let geo = geometryCost(keys, len, s)
    if geo < 0 {
      return -1
    }
    let fit = geo + missedCorners(keys, len, s)
    return fit > Self.rejectFit16 ? -1 : fit
  }

  /// Counts the stroke's turns that the key string does not pass near, in order, and prices them.
  /// A word that ignores a deliberate turn is not what was glided.
  private func missedCorners(_ keys: [UInt8], _ len: Int, _ s: Stroke) -> Int {
    var missed = 0
    var from = 1
    for e in stride(from: 1, to: s.evN - 1, by: 1) {
      if s.evKind[e] != Self.evCorner {
        continue
      }
      var found = -1
      if Self.explainR > 0 {
        let dists = s.cornerKeyDist[s.evCorner[e]]
        var j = from
        while j < len {
          if dists[Int(keys[j])] <= Self.explainR {
            found = j
            break
          }
          j += 1
        }
      } else {
        var j = from
        while j < len && found < 0 {
          let key = Int(keys[j])
          for a in 0..<s.evAltN[e] {
            if s.evAltKey[e][a] == key {
              found = j
              break
            }
          }
          j += 1
        }
      }
      if found >= 0 {
        from = found
      } else {
        missed += 1
      }
    }
    return missed * Self.missCorner16
  }

  /// Geometric mismatch between the stroke and the path through the given keys, in sixteenths of
  /// a nat, or -1 when they clearly differ. Combines position, shape, length, keys the path needs
  /// but the stroke never came near, and turns the path does not explain.
  private func geometryCost(_ keys: [UInt8], _ len: Int, _ s: Stroke) -> Int {
    if len < 2 || len > Self.maxKeyLen {
      return -1
    }
    var tmplLen: Float = 0
    var vertexMiss: Float = 0
    for k in 0..<len {
      let idx = Int(keys[k])
      s.rawKX[k] = keyX[idx]
      s.rawKY[k] = keyY[idx]
      if k > 0 {
        tmplLen += keyPairDist[Int(keys[k - 1])][idx]
        if k < len - 1 {
          let d = min(s.minKeyDist[idx], 2.5) // beyond reach counts as 2.5 keys away
          if d > Self.vertexFree {
            vertexMiss += d - Self.vertexFree
          }
        }
      }
    }
    if tmplLen < s.strokeLen * Self.minLenRatio || tmplLen > s.strokeLen * Self.maxLenRatio {
      return -1
    }
    if len > 2 {
      vertexMiss = vertexMiss / Float(len - 2) * Self.vertexW
      if vertexMiss > Self.vertexReject {
        return -1
      }
    }
    var cornerMiss: Float = 0
    for ci in 0..<s.cornerCount {
      let dists = s.cornerKeyDist[ci]
      var minD: Float = 99
      for k in 0..<len {
        let d = dists[Int(keys[k])]
        if d < minD {
          minD = d
        }
      }
      if minD > Self.cornerFree {
        cornerMiss += minD - Self.cornerFree
      }
    }
    if s.cornerCount > 0 {
      cornerMiss = cornerMiss / Float(s.cornerCount) * Self.cornerW
      if vertexMiss + cornerMiss > Self.missReject {
        return -1
      }
    }

    _ = Self.resample(s.rawKX, s.rawKY, len, &s.tX, &s.tY, Self.resampleN)
    var path = pathMismatch(s, tmplLen)
    if Self.cutAllow > 0 && len > 2 {
      let whole: Float = (path + vertexMiss + cornerMiss) * Float(Self.geo16)
      if whole > Float(Self.cutNoNeed16) && whole <= Float(Self.rejectFit16 + Self.cutReach16) {
        // The same letters with the turns rounded: each inner letter moves towards the middle
        // of the letters before and after it (as they stand, not as already moved).
        let last = len - 1
        s.cutKX[0] = s.rawKX[0]
        s.cutKY[0] = s.rawKY[0]
        s.cutKX[last] = s.rawKX[last]
        s.cutKY[last] = s.rawKY[last]
        for k in stride(from: 1, to: last, by: 1) {
          var curX = s.rawKX[k]
          var curY = s.rawKY[k]
          let mx: Float = (s.rawKX[k - 1] + s.rawKX[k + 1]) / 2 - curX
          let my: Float = (s.rawKY[k - 1] + s.rawKY[k + 1]) / 2 - curY
          let reach = Self.dist(mx, my)
          if reach > 0.001 {
            let move: Float = min(reach, Self.cutAllow) / reach
            curX += move * mx
            curY += move * my
          }
          s.cutKX[k] = curX
          s.cutKY[k] = curY
        }
        let cutLen = Self.resample(s.cutKX, s.cutKY, len, &s.tX, &s.tY, Self.resampleN)
        let rounded = pathMismatch(s, cutLen)
        if rounded < path {
          path = rounded
        }
      }
    }
    let geo: Float = path + vertexMiss + cornerMiss
    let cost = Self.toInt(geo * Float(Self.geo16) + 0.5)
    return cost > Self.rejectFit16 ? -1 : cost
  }

  /// How far the stroke is from the path now resampled into the stroke's template points: the
  /// distance point by point, the difference in shape alone, and the difference in length.
  private func pathMismatch(_ s: Stroke, _ pathLen: Float) -> Float {
    Self.normalizeShape(s.tX, s.tY, &s.tNormX, &s.tNormY)
    var locSum: Float = 0
    var shapeSum: Float = 0
    for p in 0..<Self.resampleN {
      let w: Float = (p == 0 || p == Self.resampleN - 1) ? 1.5 : 1
      locSum += w * Self.dist(s.uX[p] - s.tX[p], s.uY[p] - s.tY[p])
      shapeSum += Self.dist(s.uNormX[p] - s.tNormX[p], s.uNormY[p] - s.tNormY[p])
    }
    let locDist = locSum / Float(Self.resampleN + 1)
    let shapeDist = shapeSum / Float(Self.resampleN)
    let lenGap: Float = abs(s.strokeLen - pathLen)
    let lenBase: Float = max(1, s.strokeLen)
    let lenPen: Float = Self.lenW * lenGap / lenBase
    return Self.locW * locDist + Self.shapeW * shapeDist + lenPen
  }

  // ---------------------------------------------------------------------------------------------
  // Any reading: beam search over spelling units along the stroke's key events
  // ---------------------------------------------------------------------------------------------

  /// Starting points for continuing the text `left`, including its sandhi forms.
  private func joinSeeds(_ left: [UInt16]) -> [Hyp] {
    var seeds: [Hyp] = []
    seeds.reserveCapacity(8)
    let n = left.count
    let last = left[n - 1]
    let shorter = Array(left[0..<(n - 1)])
    if last == Self.virama {
      // യ് + ക -> യ്ക: a consonant simply stacks; a vowel replaces the virama.
      seeds.append(seed(left, 0, Self.noText, Self.stJoinVirama, 0))
      seeds.append(seed(shorter, 1, Self.noText, Self.stOnset, 0))
      let before: UInt16 = n >= 2 ? left[n - 2] : 0
      let before2: UInt16 = n >= 3 ? left[n - 3] : 0
      if (before == 0x0D1F || before == 0x0D31) && before2 != Self.virama {
        // വീട് + ഇൽ -> വീട്ടിൽ, ആറ് + ഇൽ -> ആറ്റിൽ: the consonant doubles.
        sandhiGroup(&seeds, left, 0, [[before]], 0)
      }
      return seeds
    }
    let coda =
      last == Self.anusvara || last == Self.visarga || (last >= 0x0D7A && last <= 0x0D7F)
    let plain = seed(left, 0, Self.noText, coda ? Self.stCoda : Self.stVowel, 0)
    plain.afterChilluN = last == Self.chilluN
    seeds.append(plain)
    switch last {
    case Self.anusvara: // പണം + ആണ് -> പണമാണ്, + ഇൽ -> പണത്തിൽ, + ഉം -> പണവും
      sandhiGroup(&seeds, shorter, 1, [[0x0D2E], [0x0D24, 0x0D4D, 0x0D24], [0x0D35]], 0)
      // A consonant ending replaces the ം: കേരളം + ത്തിൽ, മരം + ങ്ങൾ.
      seeds.append(seed(shorter, 1, Self.noText, Self.stAfterM, 0))
    case 0x0D7A:
      sandhiGroup(&seeds, shorter, 1, [[0x0D23]], 0)
    case 0x0D7B:
      sandhiGroup(&seeds, shorter, 1, [[0x0D28]], 0)
    case 0x0D7C: // അവർ + ഉടെ -> അവരുടെ, ഡോക്ടർ + ഉടെ -> ഡോക്ടറുടെ
      sandhiGroup(&seeds, shorter, 1, [[0x0D30], [0x0D31]], 0)
    case 0x0D7D:
      sandhiGroup(&seeds, shorter, 1, [[0x0D32]], 0)
    case 0x0D7E:
      sandhiGroup(&seeds, shorter, 1, [[0x0D33]], 0)
    case 0x0D7F:
      sandhiGroup(&seeds, shorter, 1, [[0x0D15]], 0)
    case Self.visarga:
      break
    default:
      // After a vowel a glide consonant carries the next vowel: വഴി + ഇൽ -> വഴിയിൽ,
      // ഗുരു + ഇൻ്റെ -> ഗുരുവിൻ്റെ. യ is usual after front vowels and a, വ after back vowels.
      let back: Bool
      switch last {
      case 0x0D41, 0x0D42, 0x0D4A, 0x0D4B, 0x0D57, 0x0D09, 0x0D0A, 0x0D12, 0x0D13, 0x0D14:
        back = true
      default:
        back = false
      }
      sandhiGroup(&seeds, left, 0, [[0x0D2F], [0x0D35]], back ? 2 : 1)
    }
    return seeds
  }

  /// Adds one seed per sandhi consonant. Grammar forces one of them, so only the choice between
  /// them is priced: the most probable is free and the others pay their distance from it.
  /// `usual` is the 1-based position of the conventional choice, or 0 for none.
  private func sandhiGroup(
    _ seeds: inout [Hyp], _ kept: [UInt16], _ deleteLeft: Int, _ options: [[UInt16]],
    _ usual: Int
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
    _ kept: [UInt16], _ deleteLeft: Int, _ prefix: [UInt16], _ state: Int, _ penalty: Int
  ) -> Hyp {
    let h = Hyp()
    h.state = state
    h.deleteLeft = deleteLeft
    h.ml = prefix
    h.hist = histOf(kept, kept.count)
    h.pen = penalty
    h.cost = penalty
    h.hash = Int64(deleteLeft * 7 + 1)
    for i in 0..<prefix.count {
      let c = prefix[i]
      let sym = symOfChar(c)
      let lc = lmCostOf(h.hist, sym)
      h.lm += lc
      h.cost += lc
      h.hist = Self.pushHist(h.hist, sym)
      h.hash = h.hash &* 31 &+ Int64(c)
    }
    return h
  }

  private func beamSearch(_ s: Stroke, _ seeds: [Hyp], _ out: inout [Reading]) {
    let n = s.evN
    for i in 0..<seeds.count {
      seeds[i].seq = i
    }
    nextSeq = seeds.count
    // at[e] is nil until a hypothesis reaches event e, as in Java.
    var at = [[Hyp]?](repeating: nil, count: n)
    var best = [Int](repeating: Self.intMax, count: n)
    for i in 0..<seeds.count {
      expand(s, seeds[i], &at, &best)
    }
    // A long stroke has many places to branch, so each gets a narrower beam.
    let width = n <= 12 ? Self.beamWidth : max(Self.minBeamWidth, Self.beamWidth * 12 / n)
    for e in 0..<n {
      guard var list = at[e] else {
        continue
      }
      // Java clears at[e] after expanding the list. Clearing it first changes nothing, because
      // every hypothesis made from this list lands on a later event, and it lets the list be
      // pruned in place.
      at[e] = nil
      Self.prune(&list, e == n - 1 ? Self.beamWidth : width)
      if e == n - 1 {
        finish(list, &out)
        break
      }
      for i in 0..<list.count {
        expand(s, list[i], &at, &best)
      }
    }
  }

  /// Java's HYP_BY_COST comparator as a strict "comes before"; seq makes it a total order.
  private static func hypByCost(_ a: Hyp, _ b: Hyp) -> Bool {
    if a.cost != b.cost {
      return a.cost < b.cost
    }
    if a.hash != b.hash {
      return a.hash < b.hash
    }
    if a.state != b.state {
      return a.state < b.state
    }
    return a.seq < b.seq
  }

  /// Keeps the cheapest hypotheses, one per distinct text and state.
  private static func prune(_ list: inout [Hyp], _ width: Int) {
    list.sort { (a: Hyp, b: Hyp) -> Bool in
      return Self.hypByCost(a, b)
    }
    var kept = 0
    var i = 0
    while i < list.count && kept < width {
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
      i += 1
    }
    list.removeLast(list.count - kept)
  }

  private func expand(_ s: Stroke, _ h: Hyp, _ at: inout [[Hyp]?], _ best: inout [Int]) {
    let state = h.state
    for type in 0..<Self.uTypes {
      let allowed: Bool
      switch state {
      case Self.stStart:
        allowed = type == Self.uOnset || type == Self.uVindep
      case Self.stOnset:
        allowed = type == Self.uVsign || (type == Self.uVfinal && h.unit >= 0)
      case Self.stVowel:
        allowed = type == Self.uOnset || type == Self.uCoda
      case Self.stCoda, Self.stJoinVirama:
        allowed = type == Self.uOnset
      case Self.stNeedSign:
        allowed = type == Self.uVsign
      case Self.stAfterM:
        allowed = type == Self.uOnset
      default:
        allowed = false
      }
      if !allowed {
        continue
      }
      let byFirst = unitsBy[type]
      // A unit whose first letter repeats the last glided key shares that key.
      if h.lastKey >= 0 && state != Self.stAfterM {
        let units = byFirst[h.lastKey]
        for i in 0..<units.count {
          if uKeys[units[i]].count >= 2 {
            matchRest(s, h, units[i], 1, h.ev, 0, 0, 0, &at, &best)
          }
        }
      }
      var skipCost = 0
      var skips = 0
      var q = h.ev + 1
      while q < s.evN {
        let kind = s.evKind[q]
        for a in 0..<s.evAltN[q] {
          let units = byFirst[s.evAltKey[q][a]]
          if units.isEmpty {
            continue
          }
          let add = skipCost + s.evAltCost[q][a]
          for i in 0..<units.count {
            let u = units[i]
            if state == Self.stStart && (uFlags[u] & Self.ufNotInitial) != 0 {
              continue
            }
            var extra = add
            if state == Self.stAfterM && !uAfterM[u] {
              extra += Self.afterMOther16
            }
            matchRest(s, h, u, 1, q, extra, skips, kind == Self.evPass ? 1 : 0, &at, &best)
          }
        }
        if kind == Self.evStart || kind == Self.evEnd {
          break
        }
        if kind == Self.evCorner {
          skips += 1
          skipCost += Self.skipCorner16
          if h.skips + skips > Self.maxSkips {
            break
          }
        }
        q += 1
      }
    }
  }

  /// Matches the unit's letters from index `j` on to later events, then emits.
  private func matchRest(
    _ s: Stroke,
    _ h: Hyp,
    _ u: Int,
    _ j: Int,
    _ lastEv: Int,
    _ addCost: Int,
    _ addSkips: Int,
    _ addPass: Int,
    _ at: inout [[Hyp]?],
    _ best: inout [Int]
  ) {
    let keys = uKeys[u]
    if j == keys.count {
      emit(h, u, lastEv, addCost, addSkips, addPass, &at, &best)
      return
    }
    let want = Int(keys[j])
    var skipCost = 0
    var skips = 0
    var tried = 0
    var q = lastEv + 1
    while q < s.evN && tried < 2 {
      let kind = s.evKind[q]
      for a in 0..<s.evAltN[q] {
        if s.evAltKey[q][a] == want {
          tried += 1 // the first two places the stroke meets this letter are enough
          matchRest(
            s,
            h,
            u,
            j + 1,
            q,
            addCost + skipCost + s.evAltCost[q][a],
            addSkips + skips,
            addPass + (kind == Self.evPass ? 1 : 0),
            &at,
            &best)
          break
        }
      }
      if kind == Self.evEnd {
        break
      }
      if kind == Self.evCorner {
        skips += 1
        skipCost += Self.skipCorner16
        if h.skips + addSkips + skips > Self.maxSkips {
          break
        }
      }
      q += 1
    }
  }

  private func emit(
    _ h: Hyp,
    _ u: Int,
    _ ev: Int,
    _ addCost: Int,
    _ addSkips: Int,
    _ addPass: Int,
    _ at: inout [[Hyp]?],
    _ best: inout [Int]
  ) {
    if ev < 0 {
      return
    }
    var ml = uMl[u]
    if h.afterChilluN && uType[u] == Self.uOnset && ml == Self.rraGeminate {
      ml = Self.viramaRra // അവൻ + te -> അവൻ്റെ
    }
    var hist = h.hist
    var lm = 0
    var hash = h.hash
    for i in 0..<ml.count {
      let c = ml[i]
      let sym = symOfChar(c)
      lm += lmCostOf(hist, sym)
      hist = Self.pushHist(hist, sym)
      hash = hash &* 31 &+ Int64(c)
    }
    // The inherent a writes nothing, but it is still a choice the hash must record.
    let emptyMark: Int64 = ml.isEmpty ? 1 : 0
    hash = hash &* 31 &+ emptyMark
    let cost = h.cost + addCost + uPen[u] + lm
    if best[ev] != Self.intMax && cost > best[ev] + Self.beamWindow16 {
      return
    }
    if cost < best[ev] {
      best[ev] = cost
    }
    let nh = Hyp()
    nh.parent = h
    nh.unit = u
    nh.ml = ml
    nh.ev = ev
    nh.lastKey = Int(uKeys[u][uKeys[u].count - 1])
    nh.hist = hist
    nh.cost = cost
    nh.lm = h.lm + lm
    nh.pen = h.pen + uPen[u]
    nh.pass = h.pass + addPass
    nh.skips = h.skips + addSkips
    nh.deleteLeft = h.deleteLeft
    nh.hash = hash
    nh.seq = nextSeq
    nextSeq += 1
    switch uType[u] {
    case Self.uOnset:
      nh.state = Self.stOnset
    case Self.uCoda:
      nh.state = Self.stCoda
    case Self.uVfinal:
      nh.state = Self.stEnd
    default:
      nh.state = Self.stVowel
    }
    if at[ev] == nil {
      var fresh: [Hyp] = []
      fresh.reserveCapacity(32)
      at[ev] = fresh
    }
    at[ev]?.append(nh)
  }

  /// Turns the hypotheses that reached the end key into readings.
  private func finish(_ list: [Hyp], _ out: inout [Reading]) {
    var all: [Reading] = []
    all.reserveCapacity(list.count)
    for i in 0..<list.count {
      let h = list[i]
      if h.state == Self.stJoinVirama || h.state == Self.stNeedSign || h.state == Self.stStart
        || h.state == Self.stAfterM
      {
        continue
      }
      var r = Reading()
      var units = 0
      var textLen = 0
      var keyLen = 0
      var p: Hyp? = h
      while let cur = p {
        textLen += cur.ml.count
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
        tp -= cur.ml.count
        for x in 0..<cur.ml.count {
          text[tp + x] = cur.ml[x]
        }
        if cur.unit >= 0 {
          let uk = uKeys[cur.unit]
          kp -= uk.count
          for x in 0..<uk.count {
            keys[kp + x] = uk[x]
          }
        }
        p = cur.parent
      }
      // Drop letters doubled at unit seams, as the glide spelling does.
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
      r.lm = h.lm
      if h.state == Self.stOnset {
        // The stroke ended on a consonant: അത്, കാറ്.
        text[textLen] = Self.virama
        textLen += 1
        r.lm += lmCostOf(h.hist, symOfChar(Self.virama))
      }
      r.text = Array(text[0..<textLen])
      r.keys = Array(keys[0..<outLen])
      r.deleteLeft = h.deleteLeft
      r.extra = h.pen + h.pass * Self.passBase16 + h.skips * Self.skipCorner16
      r.beamCost = h.cost
      r.seq = h.seq
      all.append(r)
    }
    all.sort { (a: Reading, b: Reading) -> Bool in
      return Self.readingByCost(a, b)
    }
    var i = 0
    while i < all.count && out.count < Self.maxReadings {
      out.append(all[i])
      i += 1
    }
  }

  /// The comparator Java sorts finished readings with, as a strict "comes before"; seq makes it
  /// a total order.
  private static func readingByCost(_ a: Reading, _ b: Reading) -> Bool {
    if a.beamCost != b.beamCost {
      return a.beamCost < b.beamCost
    }
    let c = Self.compareText(a.text, b.text)
    if c != 0 {
      return c < 0
    }
    if a.deleteLeft != b.deleteLeft {
      return a.deleteLeft < b.deleteLeft
    }
    return a.seq < b.seq
  }

  // ---------------------------------------------------------------------------------------------
  // Priors: language model, lexicon, stems
  // ---------------------------------------------------------------------------------------------

  /// Cost of symbol `sym` after the 4-symbol history `hist`.
  private func lmCostOf(_ hist: Int, _ sym: Int) -> Int {
    if sym < 0 {
      return Self.lmUnseen16
    }
    // The same contexts recur across hypotheses and strokes, so remember recent answers.
    let key = Int64(hist) * Int64(Self.lmBase) + Int64(sym) + 1
    // Java: (int) ((key * 0x9E3779B97F4A7C15L) >>> 50), a wrapping multiply and unsigned shift.
    let mixed: UInt64 = UInt64(bitPattern: key) &* 0x9E37_79B9_7F4A_7C15
    let slot = Int(mixed >> 50)
    if lmMemoKey[slot] == key {
      return Int(lmMemoCost[slot])
    }
    let cost = lmLookup(hist, sym)
    lmMemoKey[slot] = key
    lmMemoCost[slot] = Int16(truncatingIfNeeded: cost)
    return cost
  }

  private var lmMemoKey = [Int64](repeating: 0, count: 1 << 14)
  private var lmMemoCost = [Int16](repeating: 0, count: 1 << 14)

  private func lmLookup(_ hist: Int, _ sym: Int) -> Int {
    var cost = 0
    var ctx = hist
    var n = 5
    while n >= 1 {
      // Java truncates ctx * 84 + sym to an int and compares it as unsigned.
      let idx = Self.findKey(lmKeys[n - 1], UInt32(truncatingIfNeeded: ctx * Self.lmBase + sym))
      if idx >= 0 {
        return cost + Int(lmCost[n - 1][idx])
      }
      if n > 1 {
        let cidx = Self.findKey(lmKeys[n - 2], UInt32(truncatingIfNeeded: ctx))
        if cidx >= 0 {
          cost += Int(lmBow[n - 2][cidx])
        }
        ctx = ctx % Self.pow84[n - 2]
      }
      n -= 1
    }
    return cost + Self.lmUnseen16
  }

  private static func pushHist(_ hist: Int, _ sym: Int) -> Int {
    return sym < 0 ? 0 : (hist % Self.pow84[3]) * Self.lmBase + sym
  }

  /// History after the first `len` characters of `text`, read as a word start.
  private func histOf(_ text: [UInt16], _ len: Int) -> Int {
    var hist = 0
    var i = max(0, len - 4)
    while i < len {
      hist = Self.pushHist(hist, symOfChar(text[i]))
      i += 1
    }
    return hist
  }

  private func lmCostOfText(_ hist: Int, _ text: [UInt16]) -> Int {
    var cost = 0
    var h = hist
    for i in 0..<text.count {
      let sym = symOfChar(text[i])
      cost += lmCostOf(h, sym)
      h = Self.pushHist(h, sym)
    }
    return cost
  }

  /// Binary search in an ascending array of unsigned keys.
  private static func findKey(_ keys: [UInt32], _ key: UInt32) -> Int {
    var lo = 0
    var hi = keys.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let v = keys[mid]
      if v < key {
        lo = mid + 1
      } else if v > key {
        hi = mid - 1
      } else {
        return mid
      }
    }
    return -1
  }

  /// Compares lexicon word `w` with the query `a + b`: negative when the word sorts
  /// before every string that starts with the query, 0 when the word starts with the query, and
  /// positive when it sorts after all of them.
  private func comparePrefix(_ w: Int, _ a: [UInt16], _ b: [UInt16]) -> Int {
    let off = Int(wOff[w])
    let wLen = Int(wOff[w + 1]) - off
    let aLen = a.count
    let qLen = aLen + b.count
    let n = min(wLen, qLen)
    for i in 0..<n {
      let qc = i < aLen ? a[i] : b[i - aLen]
      let wc = wPool[off + i]
      if wc != qc {
        return wc < qc ? -1 : 1
      }
    }
    return wLen >= qLen ? 0 : -1
  }

  /// First lexicon index whose word compares at least `bound` with `a + b`.
  private func boundOf(_ a: [UInt16], _ b: [UInt16], _ bound: Int) -> Int {
    var lo = 0
    var hi = wordCount
    while lo < hi {
      let mid = (lo + hi) >> 1
      if comparePrefix(mid, a, b) < bound {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }

  /// Total probability mass of lexicon words that start with `a + b`.
  private func prefixMass(_ a: [UInt16], _ b: [UInt16]) -> Double {
    return wCum[boundOf(a, b, 1)] - wCum[boundOf(a, b, 0)]
  }

  /// Lexicon index of `word`, or -1.
  private func findWord(_ word: [UInt16]) -> Int {
    let lo = boundOf(word, Self.noText, 0)
    if lo < wordCount {
      let len = Int(wOff[lo + 1]) - Int(wOff[lo])
      if len == word.count && comparePrefix(lo, word, Self.noText) == 0 {
        return lo
      }
    }
    return -1
  }

  /// Cost of `word` as stem + suffix (കേരള + ത്തിൽ), or -1 if it is not such a form.
  /// With `suffixOnly` the stem is taken as given and only the suffix is priced.
  private func stemSuffixCost(_ word: [UInt16], _ suffixOnly: Bool) -> Int {
    var best = -1
    let len = word.count
    // Java: for (k = 1; k <= maxSuffixLen && k < len; k++)
    for k in stride(from: 1, to: min(maxSuffixLen + 1, len), by: 1) {
      guard let sfs = suffixesByMl[Array(word[(len - k)..<len])] else {
        continue
      }
      guard let sts = stemsByMl[Array(word[0..<(len - k)])] else {
        continue
      }
      for i in 0..<sfs.count {
        for j in 0..<sts.count {
          if sfs[i].cls == sts[j].cls {
            let c = (suffixOnly ? 0 : sts[j].cost) + sfs[i].cost + Self.l2_16
            if best < 0 || c < best {
              best = c
            }
          }
        }
      }
    }
    return best
  }

  /// Cost of continuing `kept` (the text before the cursor after any sandhi deletion) with
  /// `text`. Mixes how much of the lexicon that starts with `kept` goes on with
  /// `text`, and the language model's opinion of the characters.
  private func joinPrior(
    _ left: [UInt16], _ deleteLeft: Int, _ kept: [UInt16], _ keptMass: Double, _ text: [UInt16],
    _ lm: Int
  ) -> Int {
    let pLm = exp(-Double(lm + endCost(text, histOfJoined(kept, text))) / 16.0)
    let pLex = keptMass > 0 ? prefixMass(kept, text) / keptMass : 0.0
    var prior = Self.cost16(0.7 * pLex + 0.3 * pLm)
    var suffix = stemSuffixCost(kept + text, true)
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

  /// Set by `joinPrior`: a known word or ending backs the continuation just priced.
  private var joinBacked = false

  /// Numbers hypotheses in creation order within one beam search.
  private var nextSeq = 0

  /// Cost of `text` as a case ending or particle on the word `left`, or -1. The way
  /// a word ends decides how endings attach, so this works for words in no word list: any word
  /// ending in ർ takes റിൻ്റെ, any word ending in ം takes ത്തിൽ, any word ending in ി takes യിൽ.
  private func endingCost(_ left: [UInt16], _ deleteLeft: Int, _ text: [UInt16]) -> Int {
    let n = left.count
    if n < 2 || text.isEmpty {
      return -1
    }
    let last = left[n - 1]
    let before = left[n - 2]
    let before2: UInt16 = n >= 3 ? left[n - 3] : 0
    let kind = Self.kindOf(last, before, before2)
    let w = findWord(left)
    if w >= 0 && (Int(wFlags[w]) & Self.wfNoEndings) != 0 {
      return -1
    }
    let first = text[0]
    var cls = 0
    var extra = 0
    var ending = text
    switch kind {
    case Self.kM:
      if deleteLeft != 1 {
        return -1
      }
      cls = 0
    case Self.kChillu, Self.kChilluN:
      if deleteLeft == 0 {
        if kind != Self.kChilluN {
          return -1
        }
        cls = 2
      } else {
        if last == 0x0D7C {
          if first != 0x0D30 && first != 0x0D31 {
            return -1
          }
          let rra: Bool
          if w >= 0 {
            rra = (Int(wFlags[w]) & Self.wfOpensRra) != 0
          } else {
            rra = !Self.endsLikeNativePlural(left)
          }
          if (first == 0x0D31) != rra {
            extra = Self.unusualOpening16
          }
        } else if first != Self.openOf(last) {
          return -1
        }
        cls = 1
        ending = Array(text[1..<text.count])
      }
    case Self.kVirama, Self.kViramaT:
      if deleteLeft == 1 {
        cls = 1
      } else if kind == Self.kViramaT && first == before {
        cls = 3
        ending = Array(text[1..<text.count])
      } else {
        return -1
      }
    case Self.kI, Self.kU, Self.kA:
      if deleteLeft != 0 {
        return -1
      }
      cls = Self.classOfKind(kind)
    default:
      return -1
    }
    guard let sfs = suffixesByMl[ending] else {
      return -1
    }
    let letter = Self.classLetters[cls]
    var best = -1
    for i in 0..<sfs.count {
      let sf = sfs[i]
      if sf.cls == letter && (best < 0 || sf.cost < best) {
        best = sf.cost
      }
    }
    if best < 0 {
      return -1
    }
    let inflects = w >= 0 ? min(Int(wInfl[w]), 48) : Self.unknownInflect16
    return best + Self.l2_16 + extra + inflects
  }

  /// മാർ, കാർ, വർ, യർ, ക്കർ, ത്തർ: the endings endsLikeNativePlural looks for.
  private static let nativePluralEndings: [[UInt16]] = [
    [0x0D2E, 0x0D3E, 0x0D7C], [0x0D15, 0x0D3E, 0x0D7C], [0x0D35, 0x0D7C], [0x0D2F, 0x0D7C],
    [0x0D15, 0x0D4D, 0x0D15, 0x0D7C], [0x0D24, 0x0D4D, 0x0D24, 0x0D7C],
  ]

  /// അവർ, കൂട്ടുകാർ, അമ്മമാർ: plurals whose ർ opens as ര. Names and loanwords open as റ.
  private static func endsLikeNativePlural(_ word: [UInt16]) -> Bool {
    for ending in Self.nativePluralEndings {
      if Self.endsWith(word, ending) {
        return true
      }
    }
    return false
  }

  /// Cost of `text` as a listed stem + ending or a lexicon word + ending, or -1.
  private func knownFormCost(_ text: [UInt16]) -> Int {
    let a = stemSuffixCost(text, false)
    let b = lexiconEndingCost(text)
    return a < 0 ? b : (b < 0 ? a : min(a, b))
  }

  /// Cost of `text` as a lexicon word with one of its endings (കേരളം + ത്തിൽ), or -1.
  private func lexiconEndingCost(_ text: [UInt16]) -> Int {
    var best = -1
    let len = text.count
    // Java: for (k = 1; k <= maxSuffixLen && k <= len - 2; k++)
    for k in stride(from: 1, through: min(maxSuffixLen, len - 2), by: 1) {
      guard let sfs = suffixesByMl[Array(text[(len - k)..<len])] else {
        continue
      }
      let rl = len - k
      let rest = Array(text[0..<rl])
      let restLast = text[rl - 1]
      for i in 0..<sfs.count {
        let sf = sfs[i]
        var c = -1
        switch sf.cls {
        case Self.clsM:
          c = wordWithEnding(rest + [Self.anusvara], Self.kM, Self.kM, sf.cost, 0)
        case Self.clsI:
          c = wordWithEnding(rest, Self.kI, Self.kI, sf.cost, 0)
        case Self.clsU:
          c = wordWithEnding(rest, Self.kU, Self.kU, sf.cost, 0)
        case Self.clsA:
          c = wordWithEnding(rest, Self.kA, Self.kA, sf.cost, 0)
        case Self.clsN:
          c = wordWithEnding(rest, Self.kChilluN, Self.kChilluN, sf.cost, 0)
        case Self.clsT:
          if rl >= 3 && text[rl - 2] == Self.virama && text[rl - 3] == restLast {
            c = wordWithEnding(
              Array(text[0..<(rl - 1)]), Self.kViramaT, Self.kViramaT, sf.cost, 0)
          }
        case Self.clsC:
          let chillu = Self.closeOf(restLast)
          if chillu != 0 {
            c = wordWithEnding(
              Array(text[0..<(rl - 1)]) + [chillu], Self.kChillu, Self.kChilluN, sf.cost,
              restLast)
          }
          let v = wordWithEnding(rest + [Self.virama], Self.kVirama, Self.kViramaT, sf.cost, 0)
          if v >= 0 && (c < 0 || v < c) {
            c = v
          }
        default:
          break
        }
        if c >= 0 && (best < 0 || c < best) {
          best = c
        }
      }
    }
    return best
  }

  private func wordWithEnding(
    _ word: [UInt16], _ kindA: Int, _ kindB: Int, _ endingCost: Int, _ opened: UInt16
  ) -> Int {
    let w = findWord(word)
    if w < 0 {
      return personalWithEnding(word, kindA, kindB, endingCost, opened)
    }
    let kind = Int(wKind[w])
    if kind != kindA && kind != kindB {
      return -1
    }
    var c = Int(wCost[w]) + Int(wInfl[w]) + endingCost + Self.l2_16
    if opened == 0x0D30 || opened == 0x0D31 {
      let rra = (Int(wFlags[w]) & Self.wfOpensRra) != 0
      if (opened == 0x0D31) != rra {
        c += Self.unusualOpening16
      }
    }
    return c
  }

  /// The same for one of the owner's own words, which takes endings as any unlisted word does.
  private func personalWithEnding(
    _ word: [UInt16], _ kindA: Int, _ kindB: Int, _ endingCost: Int, _ opened: UInt16
  ) -> Int {
    let n = word.count
    let at = (n >= 2 && personal.words.count > 0) ? personalIndex(word) : -1
    if at < 0 {
      return -1
    }
    let before2: UInt16 = n >= 3 ? word[n - 3] : 0
    let kind = Self.kindOf(word[n - 1], word[n - 2], before2)
    if kind != kindA && kind != kindB {
      return -1
    }
    var c = personal.cost[at] + Self.unknownInflect16 + endingCost + Self.l2_16
    if opened == 0x0D30 || opened == 0x0D31 {
      let rra = !Self.endsLikeNativePlural(word)
      if (opened == 0x0D31) != rra {
        c += Self.unusualOpening16
      }
    }
    return c
  }

  private func histOfJoined(_ a: [UInt16], _ b: [UInt16]) -> Int {
    var hist = 0
    let total = a.count + b.count
    var i = max(0, total - 4)
    while i < total {
      let c = i < a.count ? a[i] : b[i - a.count]
      hist = Self.pushHist(hist, symOfChar(c))
      i += 1
    }
    return hist
  }

  /// Probability that `left` is a finished word rather than the start of a longer one.
  private func wordEndProbability(_ left: [UInt16]) -> Double {
    let n = left.count
    let last = left[n - 1]
    // Endings replace a final ം, chillu or virama, so longer forms share only what precedes it:
    // കേരളം is finished as often as words starting with കേരള turn out to be exactly കേരളം.
    let closes =
      last == Self.anusvara || last == Self.virama || (last >= 0x0D7A && last <= 0x0D7F)
    let stem = (closes && n > 1) ? Array(left[0..<(n - 1)]) : left
    let mass = prefixMass(stem, Self.noText)
    let w = findWord(left)
    let own = w >= 0 ? massOfCost[Int(wCost[w])] : 0.0
    var pEnd: Double
    if w >= 0 || mass > 0 {
      let weight: Double = w >= 0 ? 0.6 : 0.15
      pEnd = (own + Self.endAlpha * weight) / (max(mass, own) + Self.endAlpha)
    } else {
      let eos = exp(-Double(lmCostOf(histOf(left, n), Self.symEos)) / 16.0)
      pEnd = min(0.9, max(0.05, eos))
    }
    if knownFormCost(left) >= 0 {
      pEnd = max(pEnd, 0.5)
    }
    return pEnd
  }

  // ---------------------------------------------------------------------------------------------
  // Geometry helpers (only + - * / and square root, for identical results on every platform)
  // ---------------------------------------------------------------------------------------------

  private static func dist(_ dx: Float, _ dy: Float) -> Float {
    return (dx * dx + dy * dy).squareRoot()
  }

  /// Resamples a polyline to `m` evenly spaced points; returns its length.
  private static func resample(
    _ inX: [Float], _ inY: [Float], _ n: Int, _ outX: inout [Float], _ outY: inout [Float],
    _ m: Int
  ) -> Float {
    var total: Float = 0
    var i = 1
    while i < n {
      total += Self.dist(inX[i] - inX[i - 1], inY[i] - inY[i - 1])
      i += 1
    }
    if total < 1e-4 {
      for j in 0..<m {
        outX[j] = inX[0]
        outY[j] = inY[0]
      }
      return 0
    }
    let step = total / Float(m - 1)
    outX[0] = inX[0]
    outY[0] = inY[0]
    var outIdx = 1
    var acc: Float = 0
    var prevX = inX[0]
    var prevY = inY[0]
    i = 1
    while i < n && outIdx < m {
      let curX = inX[i]
      let curY = inY[i]
      var seg = Self.dist(curX - prevX, curY - prevY)
      while acc + seg >= step && outIdx < m {
        let remain = step - acc
        let t: Float = seg > 1e-6 ? remain / seg : 0
        let nx = prevX + t * (curX - prevX)
        let ny = prevY + t * (curY - prevY)
        outX[outIdx] = nx
        outY[outIdx] = ny
        outIdx += 1
        prevX = nx
        prevY = ny
        seg -= remain
        acc = 0
      }
      acc += seg
      prevX = curX
      prevY = curY
      i += 1
    }
    while outIdx < m {
      outX[outIdx] = inX[n - 1]
      outY[outIdx] = inY[n - 1]
      outIdx += 1
    }
    return total
  }

  /// Centers the 28 resampled points and scales them to a unit box.
  private static func normalizeShape(
    _ inX: [Float], _ inY: [Float], _ outX: inout [Float], _ outY: inout [Float]
  ) {
    var minX = inX[0]
    var maxX = inX[0]
    var minY = inY[0]
    var maxY = inY[0]
    var sumX: Float = 0
    var sumY: Float = 0
    for i in 0..<Self.resampleN {
      let x = inX[i]
      let y = inY[i]
      if x < minX {
        minX = x
      }
      if x > maxX {
        maxX = x
      }
      if y < minY {
        minY = y
      }
      if y > maxY {
        maxY = y
      }
      sumX += x
      sumY += y
    }
    let cx = sumX / Float(Self.resampleN)
    let cy = sumY / Float(Self.resampleN)
    let scale = max(0.5, max(maxX - minX, maxY - minY))
    for i in 0..<Self.resampleN {
      outX[i] = (inX[i] - cx) / scale
      outY[i] = (inY[i] - cy) / scale
    }
  }

  // ---------------------------------------------------------------------------------------------
  // What Java does implicitly: float-to-int casts, String ordering, String construction
  // ---------------------------------------------------------------------------------------------

  /// Java's `(int) someFloat`: truncates toward zero. Java also turns NaN into 0 and stops at the
  /// ends of the int range, where a bare `Int(x)` would trap.
  private static func toInt(_ x: Float) -> Int {
    if x.isNaN {
      return 0
    }
    if x >= 2147483648.0 {
      return 2147483647
    }
    if x <= -2147483648.0 {
      return -2147483648
    }
    return Int(x)
  }

  /// Java's `String.compareTo`: UTF-16 code units compared as numbers, then length.
  private static func compareText(_ a: [UInt16], _ b: [UInt16]) -> Int {
    let n = min(a.count, b.count)
    for i in 0..<n {
      if a[i] != b[i] {
        return a[i] < b[i] ? -1 : 1
      }
    }
    return a.count - b.count
  }

  /// Java's `String.startsWith`.
  private static func startsWith(_ text: [UInt16], _ start: [UInt16]) -> Bool {
    if text.count < start.count {
      return false
    }
    for i in 0..<start.count {
      if text[i] != start[i] {
        return false
      }
    }
    return true
  }

  /// Java's `String.endsWith`.
  private static func endsWith(_ text: [UInt16], _ ending: [UInt16]) -> Bool {
    let from = text.count - ending.count
    if from < 0 {
      return false
    }
    for i in 0..<ending.count {
      if text[from + i] != ending[i] {
        return false
      }
    }
    return true
  }

  private static func string(_ text: [UInt16]) -> String {
    return String(decoding: text, as: UTF16.self)
  }
}
