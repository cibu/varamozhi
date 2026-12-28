import Foundation

/// Finds words of the message that now stand in the wrong letters. The first word or two of a
/// message have to be entered before anything tells its language: `കോൾ` may turn out to begin
/// `call me back`, and `school` to begin `സ്കൂൾ അടച്ചു`. Once the message is clearly in one
/// language, one tap turns them round. The keyboard only offers; it never changes what is written.
///
/// Port of Android `ScriptFlip.java` (v1.65.13) with exact algorithmic parity.
struct ScriptFlip: Equatable {
  /// The message has to be this clearly English before words of it are offered in Latin letters.
  private static let clearlyEnglish: Float = 2.2
  /// ... and this clearly Malayalam for the other way round.
  private static let clearlyMalayalam: Float = -3.5
  /// Looks at no more than this many words.
  private static let wordsBack = 6

  /// What to put in place of the last `deleteLeft` UTF-16 characters before the cursor.
  let deleteLeft: Int
  let text: String
  /// The words as they are and as they would be: `കോൾ` and `call`.
  let from: String
  let to: String

  private init(deleteLeft: Int, text: String, from: String, to: String) {
    self.deleteLeft = deleteLeft
    self.text = text
    self.from = from
    self.to = to
  }

  /// - Parameters:
  ///   - left: The text before the cursor, ending with a finished word.
  ///   - message: The language of the message (`MessageLanguage`).
  ///   - history: The words entered here, with their other readings.
  ///   - words: Word list queries (`MessageLanguage.Words`).
  /// - Returns: `nil` when nothing is wrong.
  static func find(
    left: String,
    message: Float,
    history: WordCandidateHistory,
    words: MessageLanguageWords
  ) -> ScriptFlip? {
    let english = message >= clearlyEnglish
    if (!english && message > clearlyMalayalam) || history.isEmpty {
      return nil
    }
    let units = Array(left.utf16)
    // The word just finished has its own suggestions; start with the one before it.
    var end = skipBack(units, end: units.count, wordChars: false)
    end = skipBack(units, end: end, wordChars: true)
    var first = -1
    var from: [String] = []
    var to: [String] = []
    from.reserveCapacity(2)
    to.reserveCapacity(2)
    var since = sliceString(units, from: end, to: units.count) // from the last changed word on
    var between = ""
    var n = 0
    while n < wordsBack && end > 0 {
      let wordEnd = skipBack(units, end: end, wordChars: false)
      let gap = sliceString(units, from: wordEnd, to: end)
      if gap.utf16.contains(0x000A) { // '\n'
        break // another message
      }
      let start = skipBack(units, end: wordEnd, wordChars: true)
      let word = sliceString(units, from: start, to: wordEnd)
      if let other = otherForm(
        word: word, english: english, candidates: history.candidatesOf(word), words: words
      ) {
        since = other + gap + between + since
        between = ""
        first = start
        from.insert(word, at: 0)
        to.insert(other, at: 0)
      } else {
        between = word + gap + between
      }
      end = start
      n += 1
    }
    if first < 0 {
      return nil
    }
    return ScriptFlip(
      deleteLeft: units.count - first,
      text: since,
      from: from.joined(separator: " "),
      to: to.joined(separator: " ")
    )
  }

  /// The word in the letters of the message, or `nil` when it is fine or not known.
  private static func otherForm(
    word: String, english: Bool, candidates: [String], words: MessageLanguageWords
  ) -> String? {
    if word.isEmpty || candidates.isEmpty || FormChooser.isLatin(word) == english {
      return nil
    }
    // I and A are ഈ and ആ in Mozhi.
    let letter: Bool
    if word.utf16.count == 1, let c = word.utf16.first {
      letter = c == 0x0049 || c == 0x0041 || c == 0x0D08 || c == 0x0D06
    } else {
      letter = false
    }
    for other in candidates {
      if FormChooser.isLatin(other) != english {
        continue
      }
      let isWord =
        english
        ? words.englishCost(asciiLowercased(other)) >= 0
        : (words.isLoan(other) && words.isAtHome(asciiLowercased(word)))
      if letter || isWord {
        return other
      }
    }
    return nil
  }

  /// The start of the run of word characters, or of the gap, that ends at `end`.
  private static func skipBack(_ units: [UInt16], end: Int, wordChars: Bool) -> Int {
    var i = end
    while i > 0 && WordCandidateHistory.isWordChar(units[i - 1]) == wordChars {
      i -= 1
    }
    return i
  }

  private static func sliceString(_ units: [UInt16], from: Int, to: Int) -> String {
    if from >= to { return "" }
    let slice = Array(units[from..<to])
    return String(utf16CodeUnits: slice, count: slice.count)
  }

  private static func asciiLowercased(_ s: String) -> String {
    var out: [UInt16] = []
    out.reserveCapacity(s.utf16.count)
    for c in s.utf16 {
      out.append((c >= 65 && c <= 90) ? (c + 32) : c)
    }
    return String(utf16CodeUnits: out, count: out.count)
  }
}
