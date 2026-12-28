import Foundation

/// Malayalam orthographic syllable (akshara) boundary and word-deletion helpers.
///
/// Used by Spacebar cursor scrubbing so every step lands cleanly between aksharas (never
/// splitting conjuncts like ക്ഷ, സ്ത്രീ, ൻ്റ or detaching vowel signs like ◌ു [U+0D41] from their base
/// consonant), and by Backspace left-swipe to select and delete whole words cleanly.
///
/// All offsets and step lengths are measured in UTF-16 code units, matching Java `String`
/// indices and `NSString` / `UITextDocumentProxy` UTF-16 character counts.
enum MalayalamText {
  private static let virama: UInt16 = 0x0D4D
  private static let dotReph: UInt16 = 0x0D4E
  private static let chilluN: UInt16 = 0x0D7B
  private static let rra: UInt16 = 0x0D31
  private static let zwnj: UInt16 = 0x200C
  private static let zwj: UInt16 = 0x200D

  static func isConsonant(_ c: UInt16) -> Bool {
    return c >= 0x0D15 && c <= 0x0D3A
  }

  static func isAtomicChillu(_ c: UInt16) -> Bool {
    return (c >= 0x0D7A && c <= 0x0D7F) || (c >= 0x0D54 && c <= 0x0D56)
  }

  static func isIndependentVowel(_ c: UInt16) -> Bool {
    return (c >= 0x0D04 && c <= 0x0D14) || c == 0x0D5F || c == 0x0D60 || c == 0x0D61
  }

  static func isVowelOrTrailingMark(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4C)
      || c == 0x0D57
      || c == 0x0D62
      || c == 0x0D63
      || (c >= 0x0D00 && c <= 0x0D03)
      || c == 0x0D3B
      || c == 0x0D3C
  }

  static func isMalayalamBlock(_ c: UInt16) -> Bool {
    return c >= 0x0D00 && c <= 0x0D7F
  }

  static func isMalayalamCombiningSign(_ c: UInt16) -> Bool {
    return (c >= 0x0D00 && c <= 0x0D03)
      || c == 0x0D3B
      || c == 0x0D3C
      || (c >= 0x0D3E && c <= 0x0D4D)
      || c == 0x0D57
      || c == 0x0D62
      || c == 0x0D63
  }

  static func isHighSurrogate(_ c: UInt16) -> Bool {
    return c >= 0xD800 && c <= 0xDBFF
  }

  static func isLowSurrogate(_ c: UInt16) -> Bool {
    return c >= 0xDC00 && c <= 0xDFFF
  }

  static func surrogateCodePoint(high: UInt16, low: UInt16) -> UInt32 {
    return 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(low) - 0xDC00)
  }

  /// Exact parity with Java `Character.isWhitespace(char)`.
  static func isJavaWhitespace(_ c: UInt16) -> Bool {
    switch c {
    case 0x0009, 0x000A, 0x000B, 0x000C, 0x000D,
      0x001C, 0x001D, 0x001E, 0x001F, 0x0020:
      return true
    case 0x00A0, 0x2007, 0x202F:
      // Java Character.isWhitespace explicitly excludes non-breaking spaces.
      return false
    default:
      guard let scalar = Unicode.Scalar(c) else { return false }
      let cat = scalar.properties.generalCategory
      return cat == .spaceSeparator || cat == .lineSeparator || cat == .paragraphSeparator
    }
  }

  private static func isEmojiModifierOrVariation(_ units: [UInt16], idx: Int) -> Bool {
    if idx >= units.count {
      return false
    }
    let c = units[idx]
    if c == 0xFE0E || c == 0xFE0F || c == 0x20E3 {
      return true
    }
    if isHighSurrogate(c) && idx + 1 < units.count && isLowSurrogate(units[idx + 1]) {
      let cp = surrogateCodePoint(high: c, low: units[idx + 1])
      return (cp >= 0x1F3FB && cp <= 0x1F3FF) || (cp >= 0xE0020 && cp <= 0xE007F)
    }
    return false
  }

  /// Length in UTF-16 code units of one akshara / grapheme cluster starting at `start` in `units`.
  /// Examples:
  /// - `"സുനിൽ"` at 0 -> 2 (`സു`), at 2 -> 2 (`നി`), at 4 -> 1 (`ൽ`)
  /// - `"എൻ്റെ"` at 0 -> 1 (`എ`), at 1 -> 4 (`ൻ്റെ`)
  /// - `"സ്ത്രീ"` at 0 -> 6 (`സ്ത്രീ`)
  static func nextAksharaStep(_ units: [UInt16], start: Int = 0) -> Int {
    let len = units.count
    if start < 0 || start >= len {
      return 0
    }
    var i = start
    var c0 = units[i]

    // CRLF pair.
    if c0 == 0x000D && i + 1 < len && units[i + 1] == 0x000A {
      return 2
    }

    // Surrogate pair / emoji (including variation selectors, skin-tone modifiers, and ZWJ chains).
    if isHighSurrogate(c0) {
      i += (i + 1 < len && isLowSurrogate(units[i + 1])) ? 2 : 1
      while i < len {
        if isEmojiModifierOrVariation(units, idx: i) {
          i += isHighSurrogate(units[i]) ? 2 : 1
          continue
        }
        if units[i] == zwj && i + 1 < len {
          i += 1
          let nx = units[i]
          i += (isHighSurrogate(nx) && i + 1 < len && isLowSurrogate(units[i + 1])) ? 2 : 1
          continue
        }
        break
      }
      return i - start
    }

    // Malayalam dot reph ൎ before consonant cluster.
    if c0 == dotReph && i + 1 < len && isConsonant(units[i + 1]) {
      i += 1
      c0 = units[i]
    }

    // Malayalam consonant cluster or canonical chillu-N + virama + RRA (ൻ്റ).
    let startsNt =
      c0 == chilluN && i + 2 < len && units[i + 1] == virama && units[i + 2] == rra
    if isConsonant(c0) || startsNt {
      i += 1
      while i < len && units[i] == virama {
        if i + 1 < len && isConsonant(units[i + 1]) {
          i += 2
          continue
        }
        if i + 2 < len && units[i + 1] == zwj && isConsonant(units[i + 2]) {
          i += 3
          continue
        }
        if i + 1 < len && (units[i + 1] == zwj || units[i + 1] == zwnj) {
          i += 2
          break
        }
        i += 1
        break
      }
      while i < len && isVowelOrTrailingMark(units[i]) {
        i += 1
      }
      // Samvruthokaram ു് (vowel sign U + virama) plus optional ZWNJ.
      if i < len && units[i] == virama {
        i += 1
        if i < len && units[i] == zwnj {
          i += 1
        }
      }
      return i - start
    }

    // Independent vowel + optional anusvara/visarga/marks (e.g. അം, അഃ).
    if isIndependentVowel(c0) {
      i += 1
      while i < len && isVowelOrTrailingMark(units[i]) {
        i += 1
      }
      return i - start
    }

    // Atomic chillu (ൺ ൻ ർ ൽ ൾ ൿ).
    if isAtomicChillu(c0) {
      i += 1
      while i < len && isVowelOrTrailingMark(units[i]) {
        i += 1
      }
      return i - start
    }

    // Mid-akshara recovery: cursor sits right before a combining mark or virama.
    if isVowelOrTrailingMark(c0) || c0 == virama {
      while i < len {
        let c = units[i]
        if c == virama && i + 1 < len && isConsonant(units[i + 1]) {
          i += 2
          continue
        }
        if isVowelOrTrailingMark(c) || c == virama || c == zwj || c == zwnj {
          i += 1
          continue
        }
        break
      }
      return i - start
    }

    // Generic BMP character + trailing combining marks / variation selector.
    i += 1
    while i < len {
      let c = units[i]
      if c == 0xFE0E || c == 0xFE0F {
        i += 1
      } else if let scalar = Unicode.Scalar(c) {
        let cat = scalar.properties.generalCategory
        if cat == .nonspacingMark || cat == .enclosingMark || cat == .spacingMark {
          i += 1
        } else {
          break
        }
      } else {
        break
      }
    }
    return i - start
  }

  /// Length in UTF-16 code units of one akshara starting at UTF-16 offset `start` in `s`.
  static func nextAksharaStep(_ s: String?, start: Int = 0) -> Int {
    guard let s, !s.isEmpty else { return 0 }
    return nextAksharaStep(Array(s.utf16), start: start)
  }

  /// Length in UTF-16 code units of the last akshara ending at `units.count`.
  /// Uses forward segmentation from a safe anchor so left/right cursor scrubbing is strictly
  /// symmetric on every conjunct, chillu, vowel sign, and emoji sequence.
  static func prevAksharaStep(_ units: [UInt16]) -> Int {
    let len = units.count
    if len == 0 {
      return 0
    }
    // Walk back at most 36 chars to a safe synchronization point (ASCII space/punctuation or start).
    var sync = max(0, len - 36)
    var j = len - 1
    while j > sync {
      let c = units[j]
      if c <= 0x7F && c != 0x000A && c != 0x000D {
        sync = j
        break
      }
      j -= 1
    }
    var pos = sync
    var lastStep = 0
    while pos < len {
      var step = nextAksharaStep(units, start: pos)
      if step <= 0 {
        step = 1
      }
      if pos + step > len {
        step = len - pos
      }
      lastStep = step
      pos += step
    }
    return lastStep
  }

  /// Length in UTF-16 code units of the last akshara ending at `before.utf16.count`.
  static func prevAksharaStep(_ before: String?) -> Int {
    guard let before, !before.isEmpty else { return 0 }
    return prevAksharaStep(Array(before.utf16))
  }

  /// Number of UTF-16 code units before the cursor covered by `wordCount` left-swipe steps on
  /// Backspace. Each step extends across one whitespace-delimited token (stopping cleanly at line
  /// breaks unless deleting the line break itself).
  static func prevWordDeleteLen(_ units: [UInt16], wordCount: Int) -> Int {
    let len = units.count
    if len == 0 || wordCount <= 0 {
      return 0
    }
    var pos = len
    var w = 0
    while w < wordCount && pos > 0 {
      // Skip horizontal spaces/tabs immediately before the token.
      while pos > 0 && isHorizontalSpace(units[pos - 1]) {
        pos -= 1
      }
      if pos == 0 {
        break
      }
      if units[pos - 1] == 0x000A || units[pos - 1] == 0x000D {
        if w == 0 && pos == len {
          pos -= 1
          if pos > 0 && units[pos] == 0x000A && units[pos - 1] == 0x000D {
            pos -= 1
          }
        }
        break
      }
      // Consume one non-whitespace token (whole Malayalam/English word + attached punctuation).
      while pos > 0 && !isJavaWhitespace(units[pos - 1]) {
        pos -= 1
      }
      w += 1
    }
    return len - pos
  }

  /// Number of UTF-16 code units before the cursor covered by `wordCount` left-swipe steps.
  static func prevWordDeleteLen(_ before: String?, wordCount: Int) -> Int {
    guard let before, !before.isEmpty, wordCount > 0 else { return 0 }
    return prevWordDeleteLen(Array(before.utf16), wordCount: wordCount)
  }

  private static func isHorizontalSpace(_ c: UInt16) -> Bool {
    return c == 0x0020 || c == 0x0009 || c == 0x00A0
  }
}
