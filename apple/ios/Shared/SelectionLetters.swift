import Foundation

/// Writes one word in the other letters for `SelectionLetters`; `nil` when it cannot.
protocol SelectionLettersSpeller {
  /// - Parameters:
  ///   - word: English letters only, as they stand in the text.
  ///   - before: The text before it, already in Malayalam letters.
  func inMalayalam(_ word: String, before: String) -> String?

  /// - Parameter word: Malayalam letters only.
  func inEnglishLetters(_ word: String) -> String?
}

/// Writes selected text in the other letters. Select a friend's `njan naale varam` and it can
/// become ഞാൻ നാളെ വരാം; select ഞാൻ നാളെ വരാം and it can become `njan naale varaam`, for
/// whoever cannot read the script.
///
/// Works word by word and leaves everything else as it is: spaces, numbers, smileys, addresses.
/// Port of Android `SelectionLetters.java` with exact algorithmic parity.
enum SelectionLetters {
  typealias Speller = SelectionLettersSpeller

  /// Longer selections are left alone: the answer must be there at once.
  static let maxLength = 400

  /// The text with its words in Malayalam letters, or `nil` when there is nothing to change.
  static func toMalayalam(_ text: String?, speller: SelectionLettersSpeller) -> String? {
    return rewrite(text, speller: speller, toMalayalam: true)
  }

  /// The text with its words in English letters, or `nil` when there is nothing to change.
  static func toEnglishLetters(_ text: String?, speller: SelectionLettersSpeller) -> String? {
    return rewrite(text, speller: speller, toMalayalam: false)
  }

  private static func rewrite(
    _ text: String?, speller: SelectionLettersSpeller, toMalayalam: Bool
  ) -> String? {
    guard let text, !text.isEmpty else { return nil }
    let units = Array(text.utf16)
    if units.count > maxLength {
      return nil
    }
    var out = ""
    out.reserveCapacity(units.count * 2)
    var i = 0
    while i < units.count {
      var end = i
      let gap = isGap(units[i])
      while end < units.count && isGap(units[end]) == gap {
        end += 1
      }
      let runUnits = Array(units[i..<end])
      if gap || isAddress(runUnits) {
        out.append(String(utf16CodeUnits: runUnits, count: runUnits.count))
      } else {
        rewriteRun(runUnits, speller: speller, toMalayalam: toMalayalam, out: &out)
      }
      i = end
    }
    return Array(out.utf16) == units ? nil : out
  }

  /// Adds a run without spaces: words, and the marks around and between them.
  private static func rewriteRun(
    _ run: [UInt16],
    speller: SelectionLettersSpeller,
    toMalayalam: Bool,
    out: inout String
  ) {
    var i = 0
    while i < run.count {
      var end = i
      while end < run.count && isLetter(run[end], latin: toMalayalam) {
        end += 1
      }
      if end == i {
        // Append one code unit (preserving surrogate pairs when encountered).
        if MalayalamText.isHighSurrogate(run[i]) && i + 1 < run.count
          && MalayalamText.isLowSurrogate(run[i + 1])
        {
          out.append(String(utf16CodeUnits: [run[i], run[i + 1]], count: 2))
          i += 2
        } else {
          out.append(String(utf16CodeUnits: [run[i]], count: 1))
          i += 1
        }
        continue
      }
      let wordSlice = Array(run[i..<end])
      let word = String(utf16CodeUnits: wordSlice, count: wordSlice.count)
      let other = toMalayalam
        ? speller.inMalayalam(word, before: out)
        : speller.inEnglishLetters(word)
      out.append(other ?? word)
      i = end
    }
  }

  /// True for `www.google.com`, `name@example.com`, `@name` and `#tag`.
  private static func isAddress(_ run: [UInt16]) -> Bool {
    for i in 0..<run.count {
      let c = run[i]
      if c == 0x0040 || c == 0x0023 || c == 0x002F || c == 0x005C || c == 0x005F { // @ # / \ _
        return true
      }
      if c == 0x002E && i > 0 && i + 1 < run.count
        && isLatinLetter(run[i - 1]) && isLatinLetter(run[i + 1])
      {
        return true
      }
    }
    return false
  }

  /// The letters of a word as they would be typed: a capital that only begins a sentence or a name
  /// says nothing in Malayalam, while one inside a word is Mozhi's own (`paThanam`).
  static func asTyped(_ word: String) -> String {
    let units = Array(word.utf16)
    guard !units.isEmpty else { return "" }
    let rest = Array(units[1..<units.count])
    let restLower = asciiLowercased(rest)
    if rest == restLower {
      let allLower = asciiLowercased(units)
      return String(utf16CodeUnits: allLower, count: allLower.count)
    }
    return word
  }

  /// True for `ATM` and `SMS`, which stay as they are.
  static func isAbbreviation(_ word: String) -> Bool {
    let units = Array(word.utf16)
    guard units.count >= 2 && units.count <= 5 else { return false }
    return units == asciiUppercased(units)
  }

  private static func asciiLowercased(_ units: [UInt16]) -> [UInt16] {
    var out = [UInt16]()
    out.reserveCapacity(units.count)
    for c in units {
      out.append((c >= 0x0041 && c <= 0x005A) ? (c + 32) : c)
    }
    return out
  }

  private static func asciiUppercased(_ units: [UInt16]) -> [UInt16] {
    var out = [UInt16]()
    out.reserveCapacity(units.count)
    for c in units {
      out.append((c >= 0x0061 && c <= 0x007A) ? (c - 32) : c)
    }
    return out
  }

  private static func isLetter(_ c: UInt16, latin: Bool) -> Bool {
    if latin {
      return isLatinLetter(c)
    }
    return (c >= 0x0D00 && c <= 0x0D7F && !(c >= 0x0D66 && c <= 0x0D6F))
      || c == 0x200C
      || c == 0x200D
  }

  private static func isLatinLetter(_ c: UInt16) -> Bool {
    return (c >= 0x0061 && c <= 0x007A) || (c >= 0x0041 && c <= 0x005A)
  }

  private static func isGap(_ c: UInt16) -> Bool {
    return c == 0x0020 || c == 0x000A || c == 0x0009 || c == 0x00A0
  }
}
