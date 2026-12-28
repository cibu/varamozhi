import Foundation

/// What letters look like before anyone asks what they mean. Some are plainly no Malayalam word,
/// which Mozhi would spell out all the same: the `th` of `10th` (`ത്`), `WhatsApp` (`വ്വ്ഹറ്റ്സാപ്പ്`),
/// `t-shirt`, `hbd`.
enum WordShape {
  /// True for what English puts behind a number: `1st`, `2nd`, `3rd`, `10th`.
  static func isOrdinalEnding(_ letters: String) -> Bool {
    let units = Array(letters.utf16)
    if units.count != 2 {
      return false
    }
    let c0 = asciiLowerUnit(units[0])
    let c1 = asciiLowerUnit(units[1])
    return (c0 == 115 && c1 == 116) // st
      || (c0 == 110 && c1 == 100)   // nd
      || (c0 == 114 && c1 == 100)   // rd
      || (c0 == 116 && c1 == 104)   // th
  }

  /// True for `hbd`, `KSRTC` and `tv`: said letter by letter, or somebody's own shorthand
  /// (`njn`, `ഞാൻ`).
  static func hasNoVowel(_ letters: String) -> Bool {
    var empty = true
    for u in letters.utf16 {
      empty = false
      let c = u | 0x20
      if c == 97 || c == 101 || c == 105 || c == 111 || c == 117 || c == 121 { // a e i o u y
        return false
      }
    }
    return !empty
  }

  /// True for `hmm`, `mm` and `shh`.
  static func isMurmur(_ letters: String) -> Bool {
    let units = Array(letters.utf16)
    let n = units.count
    if n < 2 {
      return false
    }
    var i = 0
    let first = units[0] | 0x20
    if first == 115 { // 's'
      i = 1
      while i < n && (units[i] | 0x20) == 104 { // 'h'
        i += 1
      }
      return i == n && n >= 2
    }
    while i < n && (units[i] | 0x20) == 104 { // 'h'
      i += 1
    }
    if i == n {
      return true // hh, hhh
    }
    while i < n && (units[i] | 0x20) == 109 { // 'm'
      i += 1
    }
    return i == n
  }

  /// True for `WhatsApp` and `paThanam`, not for `Please` or `PDF`.
  static func hasInnerCapital(_ letters: String) -> Bool {
    var small = false
    var inner = false
    var i = 0
    for u in letters.utf16 {
      let capital = isCapital(u)
      if !capital {
        small = true
      }
      if capital && i > 0 {
        inner = true
      }
      i += 1
    }
    return small && inner
  }

  /// The first word of a name that is written like `WhatsApp` or `iPhone`, in small letters:
  /// `whats`, `i`. `nil` for capitals in any other place, as Mozhi has them (`paThanam`, `DOkTar`).
  static func firstOfName(_ letters: String) -> String? {
    let units = Array(letters.utf16)
    let n = units.count
    if !hasInnerCapital(letters) {
      return nil
    }
    var second = 0
    for i in 1..<n {
      if isCapital(units[i]) {
        // Each word of the name has a small letter behind its capital.
        if i + 1 == n || isCapital(units[i + 1]) || (i > 1 && isCapital(units[i - 1])) {
          return nil
        }
        if second == 0 {
          second = i
        }
      }
    }
    if isCapital(units[0]) == (second > 1) {
      var out = [UInt16](repeating: 0, count: second)
      for i in 0..<second {
        out[i] = asciiLowerUnit(units[i])
      }
      return String(utf16CodeUnits: out, count: second)
    }
    return nil
  }

  /// True for `t-shirt`: letters, with a hyphen between two of them.
  static func isHyphenated(_ letters: String) -> Bool {
    let units = Array(letters.utf16)
    let n = units.count
    var hyphens = 0
    for i in 0..<n {
      let c = units[i]
      if c == 45 { // '-'
        hyphens += 1
        if i == 0 || i == n - 1 || units[i - 1] == 45 {
          return false
        }
      } else if !isLetter(c) {
        return false
      }
    }
    return hyphens > 0
  }

  @inline(__always)
  private static func asciiLowerUnit(_ c: UInt16) -> UInt16 {
    (c >= 65 && c <= 90) ? (c + 32) : c
  }

  @inline(__always)
  private static func isCapital(_ c: UInt16) -> Bool {
    c >= 65 && c <= 90
  }

  @inline(__always)
  private static func isLetter(_ c: UInt16) -> Bool {
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
  }
}
