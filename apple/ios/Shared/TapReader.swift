import Foundation

/// What the word lists and the letter model say for `TapReader`; costs in sixteenths of a nat.
protocol TapReaderWords {
  /// How uncommon a word is, or `-1` when neither the word lists nor the owner's own have it.
  func listedCost(_ word: String) -> Int

  /// The cost of a word no list has as a listed word with an ending (`കാർ` + `ിൽ`), or `-1`.
  func endingCost(_ word: String) -> Int

  /// How unusual a row of letters is for a Malayalam word.
  func soundCost(_ word: String) -> Int

  /// How uncommon the letters are as an abbreviation Malayalam says one by one (`bjp`), or `-1`.
  func abbreviationCost(_ letters: String) -> Int
}

/// Works out which Malayalam word a person means by the letters they tapped, with every way of
/// reading them on one scale.
///
/// Two ways of writing Malayalam in English letters are in use, and the keyboard serves both
/// without being told which:
///
/// - **Mozhi**, a fixed scheme. `njaan` is `ഞാൻ` and nothing else, so a reading is as likely as
///   its word is common.
/// - **Everyday spelling**, as people feel like it: `njan`, `njaan`, `nyan`. How likely a word is
///   meant depends on how common it is and on how often people spell it this way, which the
///   `Transliterator` has learned from four million pairs.
///
/// The likelihoods of the two add up. Costs are in nats: one more is e times less likely.
/// Port of Android `TapReader.java` (v1.65.13) with exact algorithmic parity.
final class TapReader {
  typealias Words = TapReaderWords

  /// What a word found in the word lists has to do with the letters.
  static let sameLetters = 0
  static let oneSlip = 1
  static let longer = 2

  /// A word of the word lists for the tapped letters.
  struct Found: Equatable {
    /// One of `sameLetters`, `oneSlip`, `longer`.
    let kind: Int
    /// How far off the letters are, in sixteenths of a nat: a rarer spelling, a missed key.
    let off16: Int

    init(kind: Int, off16: Int) {
      self.kind = kind
      self.off16 = off16
    }

    init(_ kind: Int, _ off16: Int) {
      self.kind = kind
      self.off16 = off16
    }
  }

  /// Everyday spelling: weight of the transliterator's likelihood of letters and word together.
  private static let spelled: Float = 0.35
  /// ... of how common a listed word is,
  private static let listed: Float = 0.66
  /// ... or, for a listed word with an ending, of what the two cost, after a flat charge,
  private static let withEnding: Float = 0.42
  private static let withEndingFlat: Float = 3.71
  /// ... or, for any other word, of how Malayalam it looks.
  private static let unlisted: Float = 0.32
  private static let unlistedFlat: Float = 5.13
  /// The word lists have the word under these very letters (doubled ones written once).
  private static let knownSpelling: Float = -1.85
  private static let knownSpellingMax16 = 16
  /// One key missed; where the finger landed makes this more or less likely.
  private static let slip: Float = 0.27
  private static let usualSlip16: Float = 28.0
  /// Longer readings pay more in all the above; this evens it out, for each character.
  private static let length: Float = -0.32

  /// A consonant by itself is no word: `va` is `വാ`.
  private static let bareConsonant: Float = 3.0
  /// Some write `e` for `ഇ` (`ennu`, `ഇന്ന്`), but `eppol` is asking when, not saying now.
  private static let eAsI: Float = 1.0

  /// Mozhi: weight of how common its reading is, or how Malayalam it looks.
  private static let mozhiListed: Float = 0.86
  private static let mozhiUnlisted: Float = 1.28
  private static let mozhiUnlistedFlat: Float = -1.05
  private static let mozhiFlat: Float = -0.08

  /// How much an owner nobody knows yet is trusted to type Mozhi, in nats.
  static let usualMozhiHabit: Float = 1.5

  /// A reading the transliterator cannot make from the letters: this much worse than its best.
  private static let far16 = 160
  private static let beam = 48
  private static let heard = 32
  private static let ruUnits: [UInt16] = [0x0D4D, 0x0D30, 0x0D41] // ്രു
  private static let vocalicRUnits: [UInt16] = [0x0D43] // ൃ
  private static let cchaUnits: [UInt16] = [0x0D1A, 0x0D4D, 0x0D1A] // ച്ച
  private static let cchhaUnits: [UInt16] = [0x0D1A, 0x0D4D, 0x0D1B] // ച്ഛ
  private static let nnaUnits: [UInt16] = [0x0D28, 0x0D4D, 0x0D28] // ന്ന
  private static let ndaUnits: [UInt16] = [0x0D28, 0x0D4D, 0x0D26] // ന്ദ

  private static let shortU: UInt16 = 0x0D41 // ◌ു
  private static let virama: UInt16 = 0x0D4D // ◌്
  /// From this habit on every letter is taken at its word.
  private static let strictMozhi: Float = 3.0
  private static let closeSpelling: Float = 3.5
  private static let commoner16 = 8
  private static let asCommon16 = 4

  /// A word no list has, before counting how unusual it looks.
  private static let unlistedWord: Float = 7.8
  /// English words keep their spelling when they are typed for the Malayalam form.
  private static let borrowedSpelling: Float = 0.5
  /// One word in seven is typed the Mozhi way, unless the owner's habit says otherwise.
  private static let mozhiTyped: Float = 2.0
  /// Nats for each letter by which a spelling may be unusual, and what a long word may add.
  private static let faithful: Float = 1.9
  private static let faithfulOnce: Float = 4.0

  /// The words before this one in the sentence.
  struct Sentence {
    private let evaluator: (String) -> Float

    init(_ change: @escaping (String) -> Float) {
      self.evaluator = change
    }

    /// What they add to the cost of a word, in nats; below zero when it follows them well.
    func change(_ word: String) -> Float {
      return evaluator(word)
    }
  }

  /// What the tapped letters say in Mozhi, and how far to trust that this is what is meant.
  struct AsMozhi: Equatable {
    let word: String
    /// What they would say without the capital that the word begins with; `nil` without one.
    let small: String?
    /// Nats by which this owner is likelier than most to type Mozhi.
    let habit: Float
    /// Nats by which the capital speaks for `word`: `ആനി` is `Ani`.
    let capital: Float

    init(word: String, small: String?, habit: Float, capital: Float) {
      self.word = word
      self.small = small
      self.habit = habit
      self.capital = capital
    }
  }

  /// One way to read the letters.
  final class Reading {
    let text: String
    /// What the word lists have it under, or `nil`.
    var found: Found? = nil
    /// The transliterator's joint cost in sixteenths of a nat, or `-1`.
    var spelled16: Int = -1
    /// True for what Mozhi says, and then how far that is trusted.
    var mozhi: Bool = false
    var habit: Float = 0.0
    /// True when the word lists or the owner have the word, at `listed16`.
    var listed: Bool = false
    var listed16: Int = -1
    /// For a word no list has: how unusual it looks.
    var sound16: Int = 0
    /// True for the names of the letters: `ബിജെപി` for `bjp`.
    var asLetters: Bool = false
    /// In nats; lower is likelier.
    var cost: Float = 0.0

    init(_ text: String) {
      self.text = text
    }
  }

  /// `nil` when its model is missing: then only the word lists and Mozhi count.
  private let ear: Transliterator?
  private let words: TapReaderWords

  init(ear: Transliterator?, words: TapReaderWords) {
    self.ear = ear
    self.words = words
  }

  /// All readings of `keys`, the likeliest first.
  ///
  /// - Parameters:
  ///   - keys: Small letters only.
  ///   - mozhi: What they say in Mozhi.
  ///   - found: Words of the word lists for these letters, with what they have to do with them.
  ///   - sentence: The words before, or `nil` when there are none.
  func read(
    _ keys: String,
    mozhi: AsMozhi,
    found: [String: Found],
    sentence: Sentence? = nil
  ) -> [Reading] {
    var all: [String: Reading] = [:]
    if let small = mozhi.small, !small.isEmpty {
      TapReader.addMozhi(&all, word: small, habit: mozhi.habit)
    }
    TapReader.addMozhi(&all, word: mozhi.word, habit: mozhi.habit + mozhi.capital)

    var nearest16 = Int.max
    if let ear = ear {
      for h in ear.transliterate(keys, beam: TapReader.beam, maxResults: TapReader.heard) {
        TapReader.reading(&all, text: h.text).spelled16 = h.cost16
        nearest16 = min(nearest16, h.cost16)
      }
      addSaidAlike(&all, sound: TapReader.cchaUnits, sign: TapReader.cchhaUnits, off16: 8)
      addSaidAlike(&all, sound: TapReader.nnaUnits, sign: TapReader.ndaUnits, off16: 32)
    }
    for (word, f) in found {
      TapReader.reading(&all, text: word).found = f
    }

    let letters16 = words.abbreviationCost(keys)
    if letters16 >= 0 {
      let names = TapReader.reading(&all, text: LetterNames.spell(keys))
      names.asLetters = true
      names.spelled16 = letters16 // there is no other way to spell it
      names.found = Found(kind: TapReader.sameLetters, off16: 0)
    }

    var out = Array(all.values)
    if let ear = ear {
      for r in out where r.spelled16 < 0 {
        r.spelled16 = ear.pairCost16(keys, r.text)
      }
    }

    let keyUnits = Array(keys.utf16)
    let keysLen = keyUnits.count
    let saysE =
      keysLen >= 1 && keyUnits[0] == 101 && !(keysLen >= 2 && keyUnits[1] == 101) // "e" not "ee"

    for r in out {
      let listed16 = r.asLetters ? letters16 : words.listedCost(r.text)
      var spelled16 = r.spelled16
      if spelled16 < 0 {
        if ear != nil && nearest16 < Int.max {
          spelled16 = nearest16 + TapReader.far16
        } else {
          spelled16 =
            max(0, listed16)
            + (r.found.map { 48 + 2 * $0.off16 } ?? TapReader.far16)
        }
      }
      r.listed16 = listed16
      r.listed = listed16 >= 0
      let sound16 = r.listed ? 0 : words.soundCost(r.text)
      r.sound16 = sound16

      let textUnits = Array(r.text.utf16)
      let textLen = textUnits.count
      var cost =
        TapReader.spelled * Float(spelled16) / 16.0
        + TapReader.length * Float(r.asLetters ? keysLen : textLen)
      if r.listed {
        cost += TapReader.listed * Float(listed16) / 16.0
      } else {
        let plain = TapReader.unlisted * Float(sound16) / 16.0 + TapReader.unlistedFlat
        let ending16 = words.endingCost(r.text)
        cost +=
          ending16 < 0
          ? plain
          : min(plain, TapReader.withEnding * Float(ending16) / 16.0 + TapReader.withEndingFlat)
      }
      if saysE && TapReader.startsWithI(textUnits) {
        cost += TapReader.eAsI
      }
      let isBareConsonant = textLen == 1 && MalayalamText.isConsonant(textUnits[0])
      if isBareConsonant {
        cost += TapReader.bareConsonant
      }
      if r.listed {
        cost -= TapReader.unwrittenLength(keyUnits: keyUnits, textUnits: textUnits)
      }
      if let f = r.found {
        if f.kind == TapReader.oneSlip {
          cost += TapReader.slip + 0.5 * (Float(f.off16) - TapReader.usualSlip16) / 16.0
        } else if f.off16 <= TapReader.knownSpellingMax16 {
          cost += TapReader.knownSpelling
        }
      }
      if r.mozhi {
        let asMozhi =
          TapReader.mozhiFlat - r.habit
          + (r.listed
            ? TapReader.mozhiListed * Float(listed16) / 16.0
            : TapReader.mozhiUnlisted * Float(sound16) / 16.0 + TapReader.mozhiUnlistedFlat)
        cost = TapReader.either(cost, isBareConsonant ? (asMozhi + TapReader.bareConsonant) : asMozhi)
      }
      r.cost = sentence.map { cost + $0.change(r.text) } ?? cost
    }

    out.sort(by: TapReader.likeliestFirst)
    if mozhi.habit < TapReader.strictMozhi && TapReader.preferUnwrittenVowel(out) {
      out.sort(by: TapReader.likeliestFirst)
    }
    return out
  }

  /// Closure convenience overload for `read(_:mozhi:found:sentence:)`.
  func read(
    _ keys: String,
    mozhi: AsMozhi,
    found: [String: Found],
    sentenceChange: @escaping (String) -> Float
  ) -> [Reading] {
    return read(keys, mozhi: mozhi, found: found, sentence: Sentence(sentenceChange))
  }

  private static func addMozhi(_ all: inout [String: Reading], word: String, habit: Float) {
    let typed = reading(&all, text: word)
    typed.mozhi = true
    typed.habit = habit
    // hru is how people type both ഹ്രു and ഹൃ; Mozhi has a sign for the second that few remember.
    let vocalic = replaceUtf16(word, target: ruUnits, replacement: vocalicRUnits)
    if vocalic != word {
      addMozhi(&all, word: vocalic, habit: habit)
    }
  }

  /// The short vowel at the end of a word is mostly left unwritten now, and its spelling in
  /// English letters stays the same: `ithu` is `ഇത്` more often than `ഇതു`. When the likeliest
  /// reading ends with the vowel and the form without it is commoner, that goes ahead; when Mozhi
  /// says the vowel and nothing else speaks for it, being about as common is enough (`enthu`,
  /// `എന്ത്`).
  private static func preferUnwrittenVowel(_ readings: [Reading]) -> Bool {
    guard let first = readings.first else { return false }
    if first.text.utf16.last != shortU {
      return false
    }
    for r in readings {
      if r.text.utf16.last == virama && sameButForLastVowel(r.text, first.text) {
        if !r.listed
          || r.cost > first.cost + closeSpelling
          || (first.listed
            && r.listed16 > first.listed16 + (first.mozhi ? asCommon16 : -commoner16))
        {
          return false
        }
        r.cost = first.cost - 0.3
        return true
      }
    }
    return false
  }

  /// True for `ഇതു` and `ഇത്`.
  static func sameButForLastVowel(_ a: String, _ b: String) -> Bool {
    let au = Array(a.utf16)
    let bu = Array(b.utf16)
    let n = au.count
    guard n > 1, n == bu.count else { return false }
    for i in 0..<(n - 1) {
      if au[i] != bu[i] { return false }
    }
    let aLast = au[n - 1]
    let bLast = bu[n - 1]
    return (aLast == shortU || aLast == virama) && (bLast == shortU || bLast == virama)
  }

  /// Adds common words that the transliterator does not think of, because the texts it learned
  /// from hardly had them: `achan` is `അച്ഛൻ`, and `nanni` is how `നന്ദി` is said.
  private func addSaidAlike(
    _ all: inout [String: Reading], sound: [UInt16], sign: [UInt16], off16: Int
  ) {
    let snapshot = Array(all.values)
    for r in snapshot {
      if r.spelled16 < 0 || !TapReader.containsUtf16(r.text, target: sound) {
        continue
      }
      let word = TapReader.replaceUtf16(r.text, target: sound, replacement: sign)
      let listed16 = words.listedCost(word)
      if listed16 >= 0 {
        let itself16 = words.listedCost(r.text)
        let spelled16 = r.spelled16 - (itself16 >= 0 ? itself16 : words.soundCost(r.text))
        let alike = TapReader.reading(&all, text: word)
        if alike.spelled16 < 0 {
          alike.spelled16 = max(0, spelled16) + listed16 + off16
        }
      }
    }
  }

  /// People seldom write out that the last vowel is long: `varu` is `വരൂ` and `varam` is `വരാം`,
  /// though the texts the transliterator learned from hold few such words. Returns nats in their
  /// favour.
  private static func unwrittenLength(keyUnits: [UInt16], textUnits: [UInt16]) -> Float {
    let n = keyUnits.count
    if n == 0 {
      return 0.0
    }
    let am = n >= 2 && keyUnits[n - 2] == 97 && keyUnits[n - 1] == 109 // "am"
    let at = am ? n - 2 : n - 1
    let vowel = keyUnits[at]
    if !isAsciiVowel(vowel) || (at > 0 && isAsciiVowel(keyUnits[at - 1])) {
      return 0.0
    }
    let tLen = textUnits.count
    if am {
      // onam is ഓണം rather than ഒന്നാം, for which people write two n.
      let endsAam = tLen >= 4 && textUnits[tLen - 2] == 0x0D3E && textUnits[tLen - 1] == 0x0D02 // ാം
      let keyDoubled = at > 1 && keyUnits[at - 1] == keyUnits[at - 2]
      return (endsAam && (doubled(textUnits, at: tLen - 3) == keyDoubled)) ? 2.0 : 0.0
    }
    guard tLen > 0 else { return 0.0 }
    let last = textUnits[tLen - 1]
    switch vowel {
    case 117: // 'u' -> ൂ
      return last == 0x0D42 ? 2.5 : 0.0
    case 97: // 'a' -> ാ
      return last == 0x0D3E ? 1.0 : 0.0
    case 101: // 'e' -> േ
      return last == 0x0D47 ? 1.0 : 0.0
    case 111: // 'o' -> ോ
      return last == 0x0D4B ? 1.0 : 0.0
    default:
      return 0.0
    }
  }

  /// True when the letter at `at` is the second of two: the last one of `ഒന്ന`.
  private static func doubled(_ textUnits: [UInt16], at: Int) -> Bool {
    return at >= 2 && textUnits[at - 1] == virama && textUnits[at] == textUnits[at - 2]
  }

  private static func startsWithI(_ textUnits: [UInt16]) -> Bool {
    guard let first = textUnits.first else { return false }
    return first == 0x0D07 || first == 0x0D08 // ഇ, ഈ
  }

  private static func isAsciiVowel(_ c: UInt16) -> Bool {
    return c == 97 || c == 101 || c == 105 || c == 111 || c == 117 // a e i o u
  }

  private static func reading(_ all: inout [String: Reading], text: String) -> Reading {
    if let existing = all[text] {
      return existing
    }
    let created = Reading(text)
    all[text] = created
    return created
  }

  /// How likely these letters are to be typed for this word in a Malayalam message, as a
  /// logarithm: the scale on which English words are weighed against it.
  ///
  /// - Parameter borrowed: True when the word is known to be the English word of these letters
  ///   (`സ്കൂൾ`).
  static func chanceInMalayalam(_ r: Reading, borrowed: Bool) -> Float {
    let word: Float =
      r.listed ? Float(r.listed16) / 16.0 : (unlistedWord + 0.51 * Float(r.sound16) / 16.0)
    var spelledCost: Float =
      borrowed
      ? borrowedSpelling
      : spelled
        * (r.spelled16 >= 0 ? max(0.0, Float(r.spelled16) / 16.0 - word) : Float(far16) / 16.0)
    if r.mozhi && !borrowed {
      spelledCost = min(spelledCost, max(0.0, mozhiTyped - r.habit))
    }
    return -(word + spelledCost)
  }

  /// True when people may well spell the word this way. A known English word is held to it:
  /// whoever wants `ടൈപ്പ്` types `type`, not `typed`.
  static func isFaithful(_ r: Reading, letters: Int) -> Bool {
    return r.mozhi
      || (r.spelled16 >= 0 && isFaithful(spelled16: r.spelled16, listed16: r.listed16, letters: letters))
  }

  static func isFaithful(spelled16: Int, listed16: Int, letters: Int) -> Bool {
    let unusual = Float(spelled16 - max(0, listed16)) / 16.0
    return unusual <= min(faithful * Float(letters), faithfulOnce + 0.9 * Float(letters))
  }

  /// The cost of a thing that can come about in two ways.
  static func either(_ a: Float, _ b: Float) -> Float {
    let low = min(a, b)
    return low - Float(Foundation.log1p(Foundation.exp(Double(low - max(a, b)))))
  }

  /// The logarithm of the sum of two chances given as logarithms.
  static func eitherChance(_ a: Float, _ b: Float) -> Float {
    return -either(-a, -b)
  }

  /// The cost of the letters being Malayalam at all: every reading adds its share.
  static func together(_ readings: [Reading]) -> Float {
    guard let first = readings.first else {
      return 99.0
    }
    let best = first.cost
    var sum: Double = 0.0
    for r in readings {
      sum += Foundation.exp(Double(best - r.cost))
    }
    return best - Float(Foundation.log(sum))
  }

  private static func likeliestFirst(_ a: Reading, _ b: Reading) -> Bool {
    if a.cost != b.cost {
      if a.cost.isNaN { return false }
      if b.cost.isNaN { return true }
      return a.cost < b.cost
    }
    return a.text.utf16.lexicographicallyPrecedes(b.text.utf16)
  }

  private static func containsUtf16(_ text: String, target: [UInt16]) -> Bool {
    let units = Array(text.utf16)
    let tLen = target.count
    if tLen == 0 || units.count < tLen { return false }
    let limit = units.count - tLen
    for i in 0...limit {
      var match = true
      for j in 0..<tLen {
        if units[i + j] != target[j] {
          match = false
          break
        }
      }
      if match { return true }
    }
    return false
  }

  private static func replaceUtf16(_ text: String, target: [UInt16], replacement: [UInt16]) -> String {
    let units = Array(text.utf16)
    let tLen = target.count
    if tLen == 0 || units.count < tLen { return text }
    var out: [UInt16] = []
    out.reserveCapacity(units.count)
    var changed = false
    var i = 0
    while i < units.count {
      if i + tLen <= units.count {
        var match = true
        for j in 0..<tLen {
          if units[i + j] != target[j] {
            match = false
            break
          }
        }
        if match {
          out.append(contentsOf: replacement)
          i += tLen
          changed = true
          continue
        }
      }
      out.append(units[i])
      i += 1
    }
    return changed ? String(utf16CodeUnits: out, count: out.count) : text
  }
}
