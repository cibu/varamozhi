import Foundation

/// What the word lists know for `MessageLanguage` inference.
protocol MessageLanguageWords {
  /// How uncommon an English word is, in sixteenths of a nat (`the` 0, `school` 108), or `-1`.
  func englishCost(_ lowerCaseWord: String) -> Int

  /// How uncommon the same word is in Malayalam text, in Malayalam letters, or `-1`.
  func borrowedCost(_ lowerCaseWord: String) -> Int

  /// True when Malayalam text has the English word in Malayalam letters: `school`, not `deadline`.
  func isAtHome(_ lowerCaseWord: String) -> Bool

  /// True for an English word in Malayalam letters (`സ്കൂൾ`).
  func isLoan(_ malayalamWord: String) -> Bool

  /// True for a loan that the keyboard would by itself have written in Latin letters (`ഓഫീസ്`).
  func isLoanByChoice(_ malayalamWord: String) -> Bool
}

/// Tells from what is already written whether a message is in Malayalam or in English.
///
/// People write a message in one of the two and never say beforehand in which. A Malayalam
/// message may hold English words that have no everyday Malayalam one; an English message holds no
/// Malayalam words. So one Malayalam word that is not a borrowed one settles the matter. English
/// words settle it only when they are grammar: `the` and `is` hardly ever stand in a
/// Malayalam message, while `train late` may well go on with ആണ്.
///
/// The answer is a number in nats: `0` is undecided, above `0` the message is more likely English
/// (`3` is about 20 to 1), below `0` more likely Malayalam.
///
/// Port of Android `MessageLanguage.java` with exact algorithmic parity.
enum MessageLanguage {
  typealias Words = MessageLanguageWords

  /// As certain as it gets. A few words the other way must still be able to turn it.
  static let sure: Float = 9.0
  /// After a Malayalam word: one message in 400 goes on in English.
  static let malayalam: Float = -6.0
  /// An empty message: whoever has a Malayalam keyboard writes Malayalam twice as often.
  static let usualStart: Float = -0.7
  /// From here on a message counts as being in English.
  static let clear: Float = 1.5

  /// An English word that is grammar speaks for an English message by this much.
  private static let grammarSays: Float = 4.0
  /// Any other says this much at most, and any number of them this much together.
  private static let wordSays: Float = 2.0
  private static let wordsSay: Float = 3.0
  /// An English word in Malayalam letters speaks a little for Malayalam.
  private static let loanSays: Float = -0.5
  /// An English word is this much rarer in a Malayalam message, in Latin letters: one in twenty.
  private static let inserted: Float = 3.0
  /// Cost of the commonest English word, `the`: about one word in twenty.
  private static let englishBase16: Int = 48
  /// Looks no further back than this many UTF-16 code units.
  private static let reach: Int = 240

  /// The words that hold an English sentence together; nobody borrows those.
  private static let grammar: Set<String> = Set(
    (
      "the a an is are was were am be been being to of in at on for with from by as it its this "
      + "that these those he she we they you i me him her us them my your his our their what which "
      + "who whose when where why how do does did have has had will would shall should can could "
      + "may might must not dont doesnt didnt wont cant isnt arent wasnt couldnt wouldnt shouldnt "
      + "havent hasnt im ill ive youre its thats theres lets if than then there here very about "
      + "into because while"
    ).split(separator: " ").map(String.init)
  )

  /// Self-contained port of `EnglishEngine.BEFORE_APOSTROPHE` so `isGrammar` has zero external
  /// dependency on `EnglishEngine` (Layer 1B).
  private static let beforeApostrophe: Set<String> = Set(
    (
      "don doesn didn isn aren wasn weren won wouldn couldn shouldn can hasn haven hadn mustn "
      + "needn mightn ain i you he she it we they that this there here who what where when how why "
      + "let y ma o"
    ).split(separator: " ").map(String.init)
  )

  private static let apostropheClitics: Set<String> = ["t", "s", "m", "d", "ll", "re", "ve"]

  /// Exact parity with `EnglishEngine.isContraction(String)`.
  static func isEnglishContraction(_ word: String) -> Bool {
    guard let idx = word.firstIndex(of: "'"), idx > word.startIndex else {
      return false
    }
    let after = word[word.index(after: idx)...].lowercased()
    guard after.count <= 2 && apostropheClitics.contains(after) else {
      return false
    }
    let before = word[..<idx].lowercased()
    return beforeApostrophe.contains(before)
  }

  /// Reads the text before the cursor, up to the word being written.
  /// - Parameters:
  ///   - before: Text before the cursor.
  ///   - start: What to expect of an empty message, from the app and from the owner's habits.
  ///   - words: Lexicon lookup provider.
  static func of(_ before: String?, start: Float, words: MessageLanguageWords) -> Float {
    var now = clamp(start)
    guard let before, !before.isEmpty else {
      return now
    }
    let units = Array(before.utf16)
    let n = units.count
    var i = max(0, n - reach)
    while i > 0 && i < n && !isGap(units[i - 1]) {
      i += 1 // never start inside a word
    }
    while i < n {
      let c = units[i]
      if c == 0x000A { // '\n'
        now = start + (now - start) / 2.0 // a new paragraph may well be another message
        i += 1
        continue
      }
      if isGap(c) {
        i += 1
        continue
      }
      var end = i
      while end < n && !isGap(units[end]) {
        end += 1
      }
      now = after(now: now, tokenUnits: Array(units[i..<end]), words: words)
      i = end
    }
    return now
  }

  /// The belief after one more run of characters between spaces.
  private static func after(
    now: Float, tokenUnits: [UInt16], words: MessageLanguageWords
  ) -> Float {
    var from = 0
    var to = tokenUnits.count
    while from < to && !isLetter(tokenUnits[from]) {
      from += 1
    }
    while to > from && !isLetter(tokenUnits[to - 1]) {
      to -= 1
    }
    if from == to {
      return now // a number, a smiley
    }
    var hasMalayalam = false
    var hasLatin = false
    for i in from..<to {
      let c = tokenUnits[i]
      if isMalayalam(c) {
        hasMalayalam = true
      } else if isLatin(c) {
        hasLatin = true
      } else if c != 0x0027 && c != 0x2019 && c != 0x002D { // ' ’ -
        return now // an address: www.google.com, name@example.com
      }
    }
    let slice = Array(tokenUnits[from..<to])
    let wordRaw = String(utf16CodeUnits: slice, count: slice.count)
    if hasMalayalam {
      if !hasLatin && words.isLoan(wordRaw) && !words.isLoanByChoice(wordRaw) {
        return clamp(now + loanSays)
      }
      return malayalam
    }
    let word = asciiLowercased(wordRaw)
    let says = spokenFor(word, words: words)
    return isGrammar(word)
      ? clamp(now + says)
      : max(now, min(wordsSay, now + says))
  }

  /// True for the small words that hold an English sentence together: `the`, `is`, `you`, `don't`.
  static func isGrammar(_ lowerCaseWord: String) -> Bool {
    return grammar.contains(lowerCaseWord) || isEnglishContraction(lowerCaseWord)
  }

  /// How much an English word speaks for an English message: a lot when it is grammar, not at all
  /// when Malayalam has borrowed it and uses it as much (`school`, `bus`).
  static func spokenFor(_ word: String, words: MessageLanguageWords) -> Float {
    if isGrammar(word) {
      return grammarSays
    }
    let cost = words.englishCost(word)
    if cost < 0 {
      return 0.0 // a name, or anything else
    }
    let borrowed = words.borrowedCost(word)
    let says: Float = borrowed < 0
      ? wordSays
      : (chanceInEnglish(cost) + Float(borrowed) / 16.0 + 1.0)
    return max(0.0, min(wordSays, says))
  }

  /// The logarithm of the share of an English word among the words of English messages.
  static func chanceInEnglish(_ englishCost16: Int) -> Float {
    return -Float(englishCost16 + englishBase16) / 16.0
  }

  /// ... and among the words of Malayalam messages, in Latin letters.
  static func chanceInserted(_ lowerCaseWord: String, englishCost16: Int) -> Float {
    return chanceInEnglish(englishCost16)
      - inserted
      - (isGrammar(lowerCaseWord) ? grammarSays : 0.0)
  }

  /// What to expect of an empty message.
  /// - Parameter latin16: How the app and the owner lean, in sixteenths of a nat: negative for English.
  static func startFrom(_ latin16: Int) -> Float {
    return clamp(usualStart - Float(latin16) / 16.0)
  }

  static func clamp(_ nats: Float) -> Float {
    return max(malayalam, min(sure, nats))
  }

  private static func asciiLowercased(_ s: String) -> String {
    var out = [UInt16]()
    out.reserveCapacity(s.utf16.count)
    for c in s.utf16 {
      if c >= 0x0041 && c <= 0x005A {
        out.append(c + 32)
      } else {
        out.append(c)
      }
    }
    return String(utf16CodeUnits: out, count: out.count)
  }

  private static func isGap(_ c: UInt16) -> Bool {
    return c == 0x0020 || c == 0x000A || c == 0x0009 || c == 0x00A0
  }

  private static func isLetter(_ c: UInt16) -> Bool {
    return isMalayalam(c) || isLatin(c)
  }

  private static func isLatin(_ c: UInt16) -> Bool {
    return (c >= 0x0061 && c <= 0x007A) || (c >= 0x0041 && c <= 0x005A)
  }

  private static func isMalayalam(_ c: UInt16) -> Bool {
    // Joiners belong to the Malayalam word around them; digits (൦ to ൯) and signs do not count.
    return (c >= 0x0D00 && c <= 0x0D65)
      || (c >= 0x0D7A && c <= 0x0D7F)
      || c == 0x200C
      || c == 0x200D
  }
}
