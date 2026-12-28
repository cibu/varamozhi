import Foundation

/// Finds words, spaces, and emoji in the text around the cursor. Pure functions on what the host
/// editor hands back, which may be nil, cut short, or slightly lagging behind the latest edit.
///
/// All offsets and lengths are UTF-16 code units matching Java `String` indices and iOS
/// `UITextDocumentProxy` / `NSString` code-unit semantics.
/// Port of Android `TextNearCursor.java` with exact algorithmic parity.
enum TextNearCursor {
  /// Maximum lookback window used when inspecting the trailing word before the cursor.
  static let wordReadChars = 28

  static func trailingLatinAnchor(_ beforeWord: String?) -> String {
    guard let beforeWord, !beforeWord.isEmpty else { return "" }
    let units = Array(beforeWord.utf16)
    var end = units.count
    while end > 0 {
      let c = units[end - 1]
      if c == 0x0020 || c == 0x0009 || c == 0x00A0 || c == 0x002C { // space, tab, nbsp, ','
        end -= 1
      } else {
        break
      }
    }
    if end <= 0 {
      return ""
    }
    var start = end
    while start > 0 && end - start < 24 {
      let c = units[start - 1]
      if isAsciiLetter(c) || c == 0x0027 { // '\''
        start -= 1
      } else {
        break
      }
    }
    return start < end ? utf16String(units, start, end) : ""
  }

  /// True when `s` is letters `a` to `z` and `A` to `Z` only: a word the chooser can read.
  static func isAsciiLetters(_ s: String?) -> Bool {
    guard let s, !s.isEmpty else { return false }
    for c in s.utf16 {
      if !isAsciiLetter(c) {
        return false
      }
    }
    return true
  }

  /// True when direct-inserted symbol-pane text (such as `!`, `;`, `…`, or a digit) terminates the
  /// preceding word and should commit any pending Auto reading, excluding letters, combining signs,
  /// and joiners.
  static func endsWordOnDirectInsert(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else { return false }
    for c in text.utf16 {
      if isJavaLetter(c)
        || isMalayalamCombiningSign(c)
        || c == 0x200C
        || c == 0x200D
      {
        return false
      }
    }
    return true
  }

  static func isDoubleSpacePeriodAnchor(_ c: UInt16) -> Bool {
    if isJavaLetterOrDigit(c) {
      return true
    }
    guard let scalar = Unicode.Scalar(c) else { return false }
    let cat = scalar.properties.generalCategory
    return cat == .nonspacingMark || cat == .spacingMark
  }

  /// True for a key that writes part of a word: a letter or one of Mozhi's in-word signs.
  static func isWordKey(_ c: UInt16) -> Bool {
    return isAsciiLetter(c)
      || c == 0x0060 // '`'
      || c == 0x007E // '~'
      || c == 0x005F // '_'
      || c == 0x002D // '-'
      || c == 0x005E // '^'
      || c == 0x0023 // '#'
  }

  static func isWordKeyText(_ text: String) -> Bool {
    if text.isEmpty { return false }
    for c in text.utf16 {
      if !isWordKey(c) { return false }
    }
    return true
  }

  /// True when `text` starts a non-letter Mozhi rule (emoji shortcode, literal, or symbol).
  static func startsMozhiPunctuation(_ text: String?) -> Bool {
    guard let text, let c0 = text.utf16.first else { return false }
    switch c0 {
    case 0x0024, // '$'
      0x002B, // '+'
      0x002D, // '-'
      0x002F, // '/'
      0x003A, // ':'
      0x003B, // ';'
      0x003C, // '<'
      0x003D, // '='
      0x003E, // '>'
      0x005C, // '\\'
      0x005E, // '^'
      0x007C, // '|'
      0x0060, // '`'
      0x007E: // '~'
      return true
    default:
      return false
    }
  }

  /// True when an active composing buffer should stay open for subsequent punctuation (e.g.
  /// `:flame`, `\English`, or short multi-char emoticon prefixes like `;)`).
  static func keepsComposingOpen(_ raw: String?) -> Bool {
    guard let raw, let c0 = raw.utf16.first else { return false }
    if c0 == 0x003A || c0 == 0x005C { // ':' or '\\'
      return true
    }
    return raw.utf16.count <= 3 && startsMozhiPunctuation(raw)
  }

  /// Extracts the trailing ASCII word from a composing raw buffer for Suggest-bar lookup,
  /// stripping standalone leading punctuation/digits (e.g. `/apk` -> `apk`, `"new` -> `new`) while
  /// returning `""` for emoji shortcodes (`:...`) and literal escapes (`\...`), and returning
  /// `raw` intact after Mozhi operators (`k-ra`).
  static func trailingTapRaw(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "" }
    let units = Array(raw.utf16)
    let c0 = units[0]
    if c0 == 0x003A || c0 == 0x005C { // ':' or '\\'
      return ""
    }
    let end = units.count
    var start = end
    while start > 0 && isAsciiLetter(units[start - 1]) {
      start -= 1
    }
    if start == end {
      return isWordKeyText(raw) ? raw : ""
    }
    if start > 0 && isWordKey(units[start - 1]) {
      return raw
    }
    return utf16String(units, start, end)
  }

  /// True when `before` ends with a Malayalam character/joiner or any letter/digit.
  static func endsWithWordLetterOrDigit(_ before: String?) -> Bool {
    guard let before, let c = before.utf16.last else { return false }
    return (c >= 0x0D00 && c <= 0x0D7F)
      || c == 0x200C
      || c == 0x200D
      || isJavaLetterOrDigit(c)
  }

  /// True when `before` ends with an ASCII or Malayalam digit (e.g. `5L`, `൧൦L`).
  static func endsWithAsciiDigit(_ before: String?) -> Bool {
    guard let before, let c = before.utf16.last else { return false }
    return (c >= 0x0030 && c <= 0x0039) || (c >= 0x0D66 && c <= 0x0D6F)
  }

  /// Reconciles a potentially lagging `documentContextBeforeInput` snapshot with the composing
  /// text just written by this keyboard during the active own-edit window.
  static func reconcileLeftWithComposing(
    left: String?, prevOut: String?, curOut: String?, recentOwnEdit: Bool
  ) -> String {
    let base = left ?? ""
    guard recentOwnEdit, let curOut, !curOut.isEmpty else {
      return base
    }
    let baseUnits = Array(base.utf16)
    let curUnits = Array(curOut.utf16)
    if utf16EndsWith(baseUnits, curUnits) {
      return base
    }
    if let prevOut, !prevOut.isEmpty {
      let prevUnits = Array(prevOut.utf16)
      if utf16EndsWith(baseUnits, prevUnits) {
        let prefix = utf16String(baseUnits, 0, baseUnits.count - prevUnits.count)
        return prefix + curOut
      }
    }
    if baseUnits.isEmpty && (prevOut == nil || prevOut!.isEmpty) {
      return curOut
    }
    return base
  }

  /// The letter keys of the last word in `raw` as a glide would pass them, or `nil` when the word
  /// was written with keys a glide has no use for (`_ - ^ #`). The virama keys (`q`, backtick,
  /// and `~`) are left out: a glide writes that word without them.
  /// Example: `amma,avanq` gives `avan`.
  static func wordKeysOf(_ raw: String) -> String? {
    let units = Array(raw.utf16)
    var start = units.count
    while start > 0 && isWordKey(units[start - 1]) {
      start -= 1
    }
    var out = [UInt16]()
    out.reserveCapacity(units.count - start)
    for i in start..<units.count {
      var c = units[i]
      if c == 0x0071 || c == 0x0060 || c == 0x007E { // 'q', '`', '~'
        continue
      }
      if c >= 0x0041 && c <= 0x005A {
        c += 32
      }
      if c < 0x0061 || c > 0x007A {
        return nil
      }
      out.append(c)
    }
    return String(utf16CodeUnits: out, count: out.count)
  }

  /// The word at the end of `before`: its last run of characters a glide can write. `nil` when
  /// there is none, or when the run is only the tail of something a glide cannot write (a joiner
  /// or a rare letter stands just before it).
  static func trailingWord(_ before: String?) -> String? {
    guard let before else { return nil }
    let units = Array(before.utf16)
    let end = units.count
    var start = end
    while start > 0 && GlidePersonal.isGlideChar(units[start - 1]) {
      start -= 1
    }
    if start == end {
      return nil
    }
    if start > 0 {
      let prev = units[start - 1]
      if (prev >= 0x0D00 && prev <= 0x0D7F) || prev == 0x200C || prev == 0x200D {
        return nil
      }
    } else if end >= wordReadChars {
      // The run fills all that was read: the word starts further back than that.
      return nil
    }
    return utf16String(units, start, end)
  }

  /// The Malayalam word immediately before the trailing word in `before`, stopping at sentence
  /// breaks (`. ? ! \n`). Returns empty string when none exists.
  static func precedingWord(_ before: String?) -> String {
    guard let before, !before.isEmpty else { return "" }
    let units = Array(before.utf16)
    var i = units.count
    // Skip the trailing word itself.
    while i > 0 && GlidePersonal.isGlideChar(units[i - 1]) {
      i -= 1
    }
    if i == units.count {
      return ""
    }
    // Skip separators between the previous word and the trailing word, stopping at sentence ends.
    while i > 0 && !GlidePersonal.isGlideChar(units[i - 1]) {
      let sep = units[i - 1]
      if sep == 0x002E || sep == 0x003F || sep == 0x0021 || sep == 0x000A { // . ? ! \n
        return ""
      }
      if (sep >= 0x0D00 && sep <= 0x0D7F) || sep == 0x200C || sep == 0x200D {
        return ""
      }
      i -= 1
    }
    let end = i
    while i > 0 && GlidePersonal.isGlideChar(units[i - 1]) {
      i -= 1
    }
    if i == end {
      return ""
    }
    if i > 0 {
      let prev = units[i - 1]
      if (prev >= 0x0D00 && prev <= 0x0D7F) || prev == 0x200C || prev == 0x200D {
        return ""
      }
    }
    let w = utf16String(units, i, end)
    return GlidePersonal.isLearnable(w) ? w : ""
  }

  /// True when the text after the cursor goes on with the word: the cursor stands inside a word,
  /// and what is before it is only a piece of that word. Example: in `സു|നിൽ` the piece `സു` is
  /// not a word of its own.
  static func wordGoesOn(_ after: String?) -> Bool {
    guard let after, let c = after.utf16.first else { return false }
    return (c >= 0x0D00 && c <= 0x0D7F) || c == 0x200C || c == 0x200D
  }

  static func isPureAsciiLatin(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else { return false }
    var hasLetter = false
    for c in text.utf16 {
      if c >= 0x80 {
        return false
      }
      if isAsciiLetter(c) {
        hasLetter = true
      } else if !((c >= 0x0030 && c <= 0x0039) || c == 0x0027 || c == 0x002D) { // 0-9 ' -
        return false
      }
    }
    return hasLetter
  }

  /// True when `text` starts with a letter or digit that begins a new word after a pick.
  static func startsWithAutoSpaceTrigger(_ text: String?) -> Bool {
    guard let text, let first = text.unicodeScalars.first else { return false }
    return isJavaLetterOrDigit(scalar: first)
  }

  /// True when `phrase` begins with closing sentence punctuation (exact parity with Android
  /// `VoiceDictation.startsWithClosingPunct`).
  static func startsWithClosingPunct(_ phrase: String?) -> Bool {
    guard let phrase, let c = phrase.utf16.first else { return false }
    switch c {
    case 0x002E, // '.'
      0x002C, // ','
      0x003F, // '?'
      0x0021, // '!'
      0x003B, // ';'
      0x003A, // ':'
      0x2026, // '…'
      0x0029, // ')'
      0x005D, // ']'
      0x007D: // '}'
      return true
    default:
      return false
    }
  }

  /// True when a deferred leading space should be inserted right before `text` (only before a
  /// letter or digit, with no active selection, after a non-punctuation word character, and not
  /// immediately before the middle of another word).
  static func shouldInsertDeferredSpace(
    text: String?, before: String?, selected: String?, after: String?
  ) -> Bool {
    if !startsWithAutoSpaceTrigger(text)
      || (selected != nil && !selected!.isEmpty)
      || !hasWordCharEnding(before)
    {
      return false
    }
    guard let before, let last = before.utf16.last else { return false }
    let lastStr = String(utf16CodeUnits: [last], count: 1)
    if startsWithClosingPunct(lastStr) {
      return false
    }
    return !wordGoesOn(after)
  }

  static func trailingWordBeforeSpaces(_ before: String?) -> String {
    guard let before, !before.isEmpty else { return "" }
    let units = Array(before.utf16)
    var end = units.count
    while end > 0 {
      let c = units[end - 1]
      if c == 0x0020 || c == 0x0009 || c == 0x00A0 {
        end -= 1
      } else {
        break
      }
    }
    let slice = end > 0 ? utf16String(units, 0, end) : nil
    let w = slice != nil ? trailingWord(slice) : nil
    return (w != nil && GlidePersonal.isLearnable(w)) ? w! : ""
  }

  /// True when a word entered here would run into what stands before it: after a letter, a digit
  /// or a closing sign, but not after a gap, nor after a sign that opens or links (`(`, `“`, `#`,
  /// the first `*` of a pair, the hyphen of `self-`).
  static func hasWordCharEnding(_ before: String?) -> Bool {
    guard let before, !before.isEmpty else { return false }
    let units = Array(before.utf16)
    let n = units.count
    let last = units[n - 1]
    switch last {
    case 0x0028, // '('
      0x005B, // '['
      0x007B, // '{'
      0x201C, // '“'
      0x2018, // '‘'
      0x0027, // '\''
      0x002F, // '/'
      0x0023, // '#'
      0x0040: // '@'
      return false
    case 0x0022, // '"'
      0x002A, // '*'
      0x005F, // '_'
      0x007E: // '~'
      return !opensPair(units, sign: last)
    case 0x002D: // '-'
      return n > 1 && MalayalamText.isJavaWhitespace(units[n - 2]) // a dash, not a hyphen
    default:
      return !MalayalamText.isJavaWhitespace(last)
    }
  }

  /// True when the sign at the end of the text is the first, third, ... of its kind in its line.
  private static func opensPair(_ units: [UInt16], sign: UInt16) -> Bool {
    var opens = false
    var i = units.count - 1
    while i >= 0 && units[i] != 0x000A {
      if units[i] == sign {
        opens = !opens
      }
      i -= 1
    }
    return opens
  }

  /// True when a whole word entered here needs a space before it.
  /// - Parameter selected: The text it takes the place of, or `nil`.
  static func needsSpaceBefore(before: String?, selected: String?) -> Bool {
    guard hasWordCharEnding(before) else { return false }
    guard let selected, let first = selected.utf16.first else { return true }
    return MalayalamText.isJavaWhitespace(first)
  }

  /// True when it needs a space after it, because a word stands right there.
  static func needsSpaceAfter(after: String?, selected: String?) -> Bool {
    guard let after, let firstAfter = after.utf16.first else { return false }
    guard wordGoesOn(after) || isJavaLetterOrDigit(firstAfter) else { return false }
    guard let selected, let lastSel = selected.utf16.last else { return true }
    return MalayalamText.isJavaWhitespace(lastSel)
  }

  static func isEmpty(_ text: String?) -> Bool {
    return text == nil || text!.isEmpty
  }

  /// True when `text` ends with an emoji or emoji-presentation sequence.
  static func endsWithEmoji(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else { return false }
    let units = Array(text.utf16)
    let cp = codePointBefore(units, units.count)
    return isEmojiCodePoint(cp)
  }

  /// True when `text` contains an emoji or emoji-presentation code point.
  static func containsEmoji(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else { return false }
    let units = Array(text.utf16)
    var i = 0
    while i < units.count {
      let cp = codePointAt(units, i)
      if isEmojiCodePoint(cp) {
        return true
      }
      i += cp > 0xFFFF ? 2 : 1
    }
    return false
  }

  static func isEmojiCodePoint(_ cp: UInt32) -> Bool {
    return cp >= 0x1F000
      || cp == 0xFE0F
      || cp == 0x20E3
      || cp == 0x00A9
      || cp == 0x00AE
      || cp == 0x203C
      || cp == 0x2049
      || cp == 0x2122
      || cp == 0x2139
      || (cp >= 0x2194 && cp <= 0x27BF)
      || (cp >= 0x2934 && cp <= 0x2935)
      || (cp >= 0x2B05 && cp <= 0x2B55)
      || cp == 0x3030
      || cp == 0x303D
      || cp == 0x3297
      || cp == 0x3299
  }

  /// Longest shared UTF-16 prefix of `prev` and `next` that never splits inside a surrogate pair,
  /// emoji ZWJ/variation/skin-tone/flag sequence, or Malayalam akshara.
  static func emojiSafeCommonPrefix(_ prev: String, _ next: String) -> Int {
    let pUnits = Array(prev.utf16)
    let nUnits = Array(next.utf16)
    let lim = min(pUnits.count, nUnits.count)
    var i = 0
    while i < lim && pUnits[i] == nUnits[i] {
      i += 1
    }
    while i > 0 && (!isSafeEmojiSplit(pUnits, at: i) || !isSafeEmojiSplit(nUnits, at: i)) {
      i -= 1
    }
    return i
  }

  static func isSafeEmojiSplit(_ s: String, at idx: Int) -> Bool {
    return isSafeEmojiSplit(Array(s.utf16), at: idx)
  }

  static func isSafeEmojiSplit(_ units: [UInt16], at idx: Int) -> Bool {
    if idx <= 0 || idx >= units.count {
      return true
    }
    let leftCh = units[idx - 1]
    let rightCh = units[idx]
    if MalayalamText.isLowSurrogate(rightCh) {
      return false
    }
    if leftCh == 0x200D
      || rightCh == 0x200D
      || rightCh == 0xFE0F
      || rightCh == 0x20E3
      || leftCh == 0x0D4D
      || isMalayalamCombiningSign(rightCh)
    {
      return false
    }
    let leftCp = codePointBefore(units, idx)
    let rightCp = codePointAt(units, idx)
    if (rightCp >= 0x1F3FB && rightCp <= 0x1F3FF)
      || (rightCp >= 0xE0020 && rightCp <= 0xE007F)
    {
      return false
    }
    if leftCp >= 0x1F1E6 && leftCp <= 0x1F1FF && rightCp >= 0x1F1E6 && rightCp <= 0x1F1FF {
      return false
    }
    return true
  }

  static func extractTrailingMalayalamContext(_ before: String?) -> String {
    return FieldClassifier.extractTrailingMalayalamContext(before)
  }

  static func isMalayalamCombiningSign(_ c: UInt16) -> Bool {
    return MalayalamText.isMalayalamCombiningSign(c)
  }

  static func endsWithConsonantVirama(_ s: String) -> Bool {
    return FieldClassifier.endsWithConsonantVirama(s)
  }

  static func containsWhitespace(_ text: String) -> Bool {
    return FieldClassifier.containsWhitespace(text)
  }

  // MARK: - UTF-16 & Unicode Helpers

  private static func isAsciiLetter(_ c: UInt16) -> Bool {
    return (c >= 0x0061 && c <= 0x007A) || (c >= 0x0041 && c <= 0x005A)
  }

  private static func isJavaLetter(_ c: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(c) else { return false }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
      return true
    default:
      return false
    }
  }

  private static func isJavaLetterOrDigit(_ c: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(c) else { return false }
    return isJavaLetterOrDigit(scalar: scalar)
  }

  private static func isJavaLetterOrDigit(scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
      .decimalNumber:
      return true
    default:
      return false
    }
  }

  static func codePointAt(_ units: [UInt16], _ idx: Int) -> UInt32 {
    let c1 = units[idx]
    if MalayalamText.isHighSurrogate(c1) && idx + 1 < units.count {
      let c2 = units[idx + 1]
      if MalayalamText.isLowSurrogate(c2) {
        return MalayalamText.surrogateCodePoint(high: c1, low: c2)
      }
    }
    return UInt32(c1)
  }

  static func codePointBefore(_ units: [UInt16], _ idx: Int) -> UInt32 {
    let c2 = units[idx - 1]
    if MalayalamText.isLowSurrogate(c2) && idx - 2 >= 0 {
      let c1 = units[idx - 2]
      if MalayalamText.isHighSurrogate(c1) {
        return MalayalamText.surrogateCodePoint(high: c1, low: c2)
      }
    }
    return UInt32(c2)
  }

  private static func utf16EndsWith(_ text: [UInt16], _ suffix: [UInt16]) -> Bool {
    if text.count < suffix.count { return false }
    let off = text.count - suffix.count
    for i in 0..<suffix.count {
      if text[off + i] != suffix[i] { return false }
    }
    return true
  }

  private static func utf16String(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
    guard end > start else { return "" }
    let slice = Array(units[start..<end])
    return String(utf16CodeUnits: slice, count: slice.count)
  }
}
