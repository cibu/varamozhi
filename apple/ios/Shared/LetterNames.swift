import Foundation

/// The English letters as Malayalam calls them: `ബി` for `b`. An abbreviation is said letter by
/// letter and written down with the names, so `bjp` is `ബിജെപി`.
enum LetterNames {
  private static let names: [String] = [
    "എ", "ബി", "സി", "ഡി", "ഇ", "എഫ്", "ജി", "എച്ച്", "ഐ", "ജെ",
    "കെ", "എൽ", "എം", "എൻ", "ഒ", "പി", "ക്യു", "ആർ", "എസ്", "ടി",
    "യു", "വി", "ഡബ്ല്യു", "എക്സ്", "വൈ", "സെഡ്",
  ]

  private static let nameUnits: [[UInt16]] = names.map { Array($0.utf16) }

  /// `ബി` for `b` and for `B`.
  static func of(_ letter: UInt16) -> String {
    let idx = Int(letter | 0x20) - 97
    if idx >= 0 && idx < names.count {
      return names[idx]
    }
    if let scalar = UnicodeScalar(letter) {
      return String(scalar)
    }
    return String(utf16CodeUnits: [letter], count: 1)
  }

  /// `ബി` for `b` and for `B`.
  static func of(_ letter: Character) -> String {
    guard let u = letter.utf16.first, letter.utf16.count == 1 else {
      return String(letter)
    }
    return of(u)
  }

  /// `ബിജെപി` for `bjp`.
  static func spell(_ letters: String) -> String {
    var result = ""
    result.reserveCapacity(letters.utf16.count * 6)
    for u in letters.utf16 {
      result.append(of(u))
    }
    return result
  }

  /// True for a word that is nothing but names of letters: `ബിജെപി`, `സി`.
  static func areNames(_ word: String) -> Bool {
    let units = Array(word.utf16)
    let n = units.count
    var at = 0
    while at < n {
      var end = at
      for name in nameUnits {
        let after = at + name.count
        if after > end && after <= n && matches(units, at: at, target: name)
          && (after == n || !isSign(units[after])) // സിനിമ is no C
        {
          end = after
        }
      }
      if end == at {
        return false
      }
      at = end
    }
    return at > 0
  }

  @inline(__always)
  private static func matches(_ units: [UInt16], at: Int, target: [UInt16]) -> Bool {
    for i in 0..<target.count {
      if units[at + i] != target[i] {
        return false
      }
    }
    return true
  }

  /// Local vowel/trailing-mark + virama check matching `MalayalamText.isVowelOrTrailingMark || ◌്`.
  @inline(__always)
  private static func isSign(_ c: UInt16) -> Bool {
    (c >= 0x0D3E && c <= 0x0D4C)
      || c == 0x0D57
      || c == 0x0D62
      || c == 0x0D63
      || (c >= 0x0D00 && c <= 0x0D03)
      || c == 0x0D3B
      || c == 0x0D3C
      || c == 0x0D4D // ◌്
  }
}
