import Foundation

/// Shared symbol-pane layout matching the Android Varamozhi Keyboard.
/// Covers all 118 Unicode 17.0 Malayalam block code points (U+0D00 to U+0D7F) across the 4 symbol
/// panes and the long-press picker catalog.
enum SymbolPanes {
  // The top row starts with q, which Mozhi reads as the virama, as it does the backtick.
  static let row1Alpha = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
  static let row1Digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
  static let row2Alpha = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
  static let row3Alpha = ["z", "x", "c", "v", "b", "n", "m"]

  // Pane 1 (1#൧): digits, punctuation, and everyday signs.
  static let sym1Row2 = ["`", "_", "-", "#", "\\", ":", "?", "/", "@", "."]
  static let sym1Row3 = ["+", "=", "(", ")", "'", "\"", ";", "!", "*"]

  // Pane 2 (%₹൧): Malayalam digits, signs from Sym2 Row 1, then currency + archaic letters/chillus.
  static let sym2MlDigits = ["൧", "൨", "൩", "൪", "൫", "൬", "൭", "൮", "൯", "൦"]
  static let sym2Signs = ["~", "^", "|", "[", "]", "{", "}", "<", ">", "%"]
  static let sym2Row3 = ["₹", "$", "£", "&", "ഩ", "ഺ", "ൿ", "ൔ", "ൕ"]

  // Pane 3 (൰൳൘): archaic Malayalam numbers, common & small fractions, and rare vocalics.
  static let sym3Row1 = ["൰", "൱", "൲", "൳", "൴", "൵", "൶", "൷", "൸", "€"]
  static let sym3Row2 = ["൘", "൙", "൚", "൛", "൜", "൝", "൞", "।", "॥", "¥"]
  static let sym3Row3 = ["ൖ", "ഌ", "ൟ", "ൠ", "ൡ", "\u{0D44}", "\u{0D62}", "\u{0D63}", "\u{0D4C}"]

  // Pane 4 (൹ൠ◌഼): editorial, Vedic & virama marks, typography extras, and direct chillus/marks.
  static let sym4Row1 = [
    "൹", "൏", "ഽ", "ൎ", "\u{0D3B}", "\u{0D3C}", "\u{0D00}", "\u{0D01}", "ഄ", "\u{0D57}"
  ]
  static let sym4Row2 = ["°", "•", "·", "…", "–", "—", "§", "©", "®", "™"]
  static let sym4Row3 = ["\u{0D4D}", "\u{0D02}", "\u{0D03}", "ൺ", "ൻ", "ർ", "ൽ", "ൾ", "\u{0D43}"]

  static func displayLabelForDirect(_ raw: String) -> String {
    let scalars = raw.unicodeScalars
    if scalars.count == 1, let s = scalars.first, MozhiSession.isMalayalamCombiningSign(s) {
      return "\u{00A0}" + raw
    }
    return raw
  }

  static func allDirectPaneCharacters() -> [String] {
    sym2MlDigits + sym2Row3 + sym3Row1 + sym3Row2 + sym3Row3 + sym4Row1 + sym4Row3
  }
}
