import Foundation

/// What the word lists know about an English word in small letters.
protocol EnglishEndingsLists: AnyObject {
  /// How uncommon a usual word is, in sixteenths of a nat, or `EnglishEndings.noneCost`.
  func cost(_ word: String) -> Int
  /// True for the usual words of English text, ...
  func isCommon(_ word: String) -> Bool
  /// ... and for those that were picked by hand because Malayalam has borrowed them.
  func isBorrowed(_ word: String) -> Bool
  /// How it is written in Malayalam letters, the usual way first, or `nil`.
  func inMalayalam(_ word: String) -> [String]?
  /// How a short word sounds, in Malayalam letters, or `nil`.
  func pronounced(_ word: String) -> String?
}

/// English words made of a shorter one and an ending, or of two words: `usable`, `downloading`,
/// `screenshot`. In Latin letters, and in Malayalam ones (`ഡൗൺലോഡ് + able = ഡൗൺലോഡബിൾ`).
final class EnglishEndings {
  typealias Lists = EnglishEndingsLists

  /// Sentinel matching `FormChooser.NONE`.
  static let noneCost: Int = 1 << 20
  /// Maximum key length matching `GlideDecoder.MAX_KEY_LEN`.
  static let maxKeyLen: Int = 28

  /// An ending, and what happens to a word before it.
  struct Ending {
    let text: String
    let keys: [UInt8]
    /// Shorter words do not take it.
    let minStem: Int
    /// `use`, `usable`.
    let dropsE: Bool
    /// `stop`, `stopping`.
    let doubles: Bool
    /// `happy`, `happiness`.
    let turnsYToI: Bool
    /// True when it is no word of its own (`ing`, `ed`), as `able` and `less` are.
    let bound: Bool
    /// True when it goes onto almost any word: `click`, `clickable`.
    let productive: Bool
    /// True when `attach` knows how it is written in Malayalam.
    let hasMalayalam: Bool

    fileprivate init(_ text: String, _ minStem: Int, _ marks: String) {
      self.text = text
      self.keys = EnglishEndings.keysOfEnglish(text)
      self.minStem = minStem
      self.dropsE = marks.contains("e")
      self.doubles = marks.contains("d")
      self.turnsYToI = marks.contains("i")
      self.bound = marks.contains("b")
      self.productive = marks.contains("p")
      self.hasMalayalam = marks.contains("m")
    }
  }

  /// Longer ones first, so that `ation` comes before `tion`. The marks: `e` drops an `e`,
  /// `d` doubles the last letter, `i` turns `y` into `i`, `b` is no word of its own,
  /// `p` goes onto any word, `m` has a Malayalam form.
  static let endings: [Ending] = [
    Ending("ation", 4, "eb"),
    Ending("able", 3, "edipm"),
    Ending("ible", 4, "eb"),
    Ending("ness", 3, "ibpm"),
    Ending("ment", 4, "bpm"),
    Ending("less", 3, "ipm"),
    Ending("tion", 4, "eb"),
    Ending("ship", 4, ""),
    Ending("hood", 4, ""),
    Ending("ward", 4, ""),
    Ending("wise", 4, ""),
    Ending("like", 4, ""),
    Ending("ing", 3, "edbpm"),
    Ending("ful", 3, "ibpm"),
    Ending("ers", 4, "edibp"),
    Ending("est", 4, "edib"),
    Ending("ity", 4, "eb"),
    Ending("ive", 4, "eb"),
    Ending("ize", 4, "eb"),
    Ending("ise", 4, "eb"),
    Ending("ish", 4, "edb"),
    Ending("ist", 4, "eb"),
    Ending("ed", 3, "edibpm"),
    Ending("er", 4, "edibpm"),
    Ending("ly", 4, "ibpm"),
  ]

  private static let beginnings: [String] = [
    "un", "re", "dis", "non", "pre", "mis", "sub", "anti", "multi", "semi", "inter", "auto",
  ]

  /// Words at least this uncommon have a meaning of their own: `download`, but not `with` or `very`.
  private static let content16 = 72
  /// An ending goes onto a word that no list has with it only if the word is not `still` or `also`.
  private static let unlisted16 = 100

  /// Two parts that make one word.
  struct Join: Equatable {
    /// What to write, after deleting `deleteLeft` letters: `use`, `able` -> `-1`, `able`.
    let text: String
    let deleteLeft: Int
    let keys: String
    /// The ending, or `nil` when the second part is a word.
    let ending: String?
    /// True when a list has the whole word.
    let listed: Bool
    /// True when the second part can hardly be a word of its own here.
    let certain: Bool
    /// True when the whole word deserves a place at the front of the bar.
    let prominent: Bool
  }

  private let lists: Lists

  init(lists: Lists) {
    self.lists = lists
  }

  static func find(_ text: String) -> Ending? {
    for e in endings {
      if e.text == text {
        return e
      }
    }
    return nil
  }

  private func isListed(_ word: String) -> Bool {
    lists.cost(word) != Self.noneCost
  }

  private func costsAtLeast(_ word: String, _ cost16: Int) -> Bool {
    let c = word.utf16.count < 3 ? Self.noneCost : lists.cost(word)
    return c != Self.noneCost && c >= cost16
  }

  /// Whether two parts make one word: `download` and `able`, `use` and `able`, `screen` and `shot`.
  /// `nil` when they should stay apart.
  ///
  /// - Parameters:
  ///   - keys: the keys of the second part.
  ///   - unlisted: true to put endings also onto words that no list has with them.
  func join(_ left: String?, _ part: String?, keys: String, unlisted: Bool) -> Join? {
    guard let left = left, let part = part else {
      return nil
    }
    let n = left.utf16.count
    let partLen = part.utf16.count
    if n < 2 || partLen < 2 || n + partLen > Self.maxKeyLen {
      return nil
    }
    var beginning = false
    for b in Self.beginnings {
      if b == left {
        beginning = true
        break
      }
    }
    let content = costsAtLeast(left, Self.content16)
    if let rule = Self.find(part) {
      var text: String? = nil
      var delete = 0
      var best = Self.noneCost
      if n >= rule.minStem && isListed(left + part) {
        text = part
        best = lists.cost(left + part)
      }
      // The commoner of two spellings: writable, not writeable.
      if rule.dropsE && left.hasSuffix("e")
        && (n > rule.minStem || (n == rule.minStem && lists.inMalayalam(left) != nil))
      {
        let c = lists.cost(Self.utf16DropLast(left, 1) + part)
        if c != Self.noneCost && (text == nil || c < best) {
          delete = 1
          text = part
        }
      }
      if text == nil && rule.turnsYToI && left.hasSuffix("y") && n > rule.minStem
        && isListed(Self.utf16DropLast(left, 1) + "i" + part)
      {
        delete = 1
        text = "i" + part
      } else if text == nil && rule.doubles && n >= max(3, rule.minStem) {
        if let last = left.utf16.last, Self.canDouble(last) {
          let lastStr = String(UnicodeScalar(last)!)
          if isListed(left + lastStr + part) {
            text = lastStr + part
          }
        }
      }
      let able = part == "able"
      if let text = text {
        let certain = rule.bound || beginning || (able && n >= 4 && delete == 0 && content)
        return Join(
          text: text,
          deleteLeft: delete,
          keys: keys,
          ending: part,
          listed: true,
          certain: certain,
          prominent: certain || (content && (n >= 4 || able))
        )
      }
      if unlisted && rule.productive && n >= 4 && costsAtLeast(left, Self.unlisted16)
        && lists.inMalayalam(left) != nil && !left.hasSuffix(part)
      {
        return Join(
          text: part,
          deleteLeft: 0,
          keys: keys,
          ending: part,
          listed: false,
          certain: rule.bound,
          prominent: true
        )
      }
    }
    if partLen >= 3 && isListed(left + part) {
      return Join(
        text: part,
        deleteLeft: 0,
        keys: keys,
        ending: nil,
        listed: true,
        certain: beginning,
        prominent: beginning || (content && (n >= 4 || lists.isBorrowed(left + part)))
      )
    }
    return nil
  }

  /// True for a word that no list has, made of a listed one and a common ending: `clickable`.
  func isDerived(_ word: String) -> Bool {
    if word.utf16.count < 7 || isListed(word) {
      return false
    }
    for e in Self.endings {
      if e.productive && word.hasSuffix(e.text) {
        let stem = Self.utf16DropLast(word, e.text.utf16.count)
        if stem.utf16.count >= 4 && lists.inMalayalam(stem) != nil
          && !(e.doubles && Self.mustDouble(stem))
        {
          return true
        }
      }
    }
    return false
  }

  @inline(__always)
  private static func isVowel(_ c: UInt16) -> Bool {
    c == 97 || c == 101 || c == 105 || c == 111 || c == 117 // a e i o u
  }

  @inline(__always)
  private static func canDouble(_ c: UInt16) -> Bool {
    c >= 97 && c <= 122 && !isVowel(c) && c != 119 && c != 120 && c != 121 // not w, x, y
  }

  /// Whether a word of one syllable doubles its last letter before an ending: `clip`, `clippable`.
  private static func mustDouble(_ stem: String) -> Bool {
    let units = Array(stem.utf16)
    let n = units.count
    if n < 2 {
      return false
    }
    var vowels = 0
    for u in units {
      if isVowel(u) {
        vowels += 1
      }
    }
    return vowels == 1 && isVowel(units[n - 2]) && canDouble(units[n - 1])
  }

  /// How a word is written in Malayalam letters that no list has, from how the word inside it is:
  /// `downloadable` from `ഡൗൺലോഡ്`, `replacing` from `റീപ്ലേസ്`, `unable` from `ഏബിൾ`. `nil`
  /// when there is none.
  ///
  /// - Parameter withRe: true to take `re` off the front as well: `reopen`, but not `react`.
  func inMalayalam(_ word: String, withRe: Bool) -> String? {
    var made = withEnding(word)
    let len = word.utf16.count
    if made == nil && word.hasPrefix("un") && len >= 6 {
      made = after("അൺ", Self.utf16DropFirst(word, 2))
    }
    if made == nil && word.hasPrefix("non") && len >= 7 {
      made = after("നോൺ", Self.utf16DropFirst(word, 3))
    }
    if made == nil && withRe && word.hasPrefix("re") && len >= 6 {
      made = after("റീ", Self.utf16DropFirst(word, 2))
    }
    return made
  }

  private func after(_ beginning: String, _ rest: String) -> String? {
    let len = rest.utf16.count
    if len < 4 {
      return nil
    }
    var made = stem(rest)
    if made == nil && len >= 6 {
      made = withEnding(rest)
    }
    return made == nil ? nil : beginning + made!
  }

  private func withEnding(_ word: String) -> String? {
    if word == "able" {
      return nil
    }
    for e in Self.endings {
      if !e.hasMalayalam || !word.hasSuffix(e.text) {
        continue
      }
      let rest = Self.utf16DropLast(word, e.text.utf16.count)
      if e.text == "er" && rest.hasSuffix("e") {
        continue // career, engineer
      }
      if let s = stemBefore(rest, e) {
        return Self.attach(s, e.text)
      }
    }
    return nil
  }

  /// The word that `rest` was before the ending changed it: `us` from `use`, `stopp` from `stop`.
  private func stemBefore(_ rest: String, _ e: Ending) -> String? {
    let units = Array(rest.utf16)
    let n = units.count
    var made = n >= e.minStem ? stem(rest) : nil
    if made == nil && e.dropsE
      && (n >= e.minStem || (n + 1 == e.minStem && lists.inMalayalam(rest + "e") != nil))
    {
      made = stem(rest + "e")
    }
    if made != nil || n < e.minStem {
      return made
    }
    if e.doubles && n >= 4 && units[n - 1] == units[n - 2] {
      made = stem(String(decoding: units[0..<(n - 1)], as: UTF16.self))
    }
    if made == nil && e.turnsYToI && units[n - 1] == 105 { // 'i'
      made = stem(String(decoding: units[0..<(n - 1)], as: UTF16.self) + "y")
    }
    return made
  }

  private func stem(_ word: String) -> String? {
    let n = word.utf16.count
    if let forms = lists.inMalayalam(word), !forms.isEmpty, !Self.isAcronym(forms[0]),
      n >= 4 || lists.isCommon(word) || word == "app"
    {
      return forms[0]
    }
    if let sound = lists.pronounced(word), !Self.isAcronym(sound),
      (n <= 4 || word == "thank") && (n >= 3 || word == "do" || word == "go")
    {
      return sound
    }
    return nil
  }

  /// True for the names of letters, one after the other (`എപികെ`, `പിഡിഎഫ്`): they take no endings.
  static func isAcronym(_ ml: String?) -> Bool {
    guard let ml = ml else {
      return false
    }
    var i = 0
    for u in ml.utf16 {
      if i > 0 && isIndependentVowel(u) {
        return true
      }
      i += 1
    }
    return false
  }

  // Exact UTF-16 suffix sequences used by `attach` (so Malayalam grapheme clustering never alters
  // Java's UTF-16 `endsWith` / `substring(0, n - k)` semantics).
  private static let sufKtd: [UInt16] = [0x0D15, 0x0D4D, 0x0D1F, 0x0D4D] // ക്ട്
  private static let sufDd: [UInt16] = [0x0D21, 0x0D4D]                   // ഡ്
  private static let sufTd: [UInt16] = [0x0D1F, 0x0D4D]                   // ട്
  private static let sufTt: [UInt16] = [0x0D31, 0x0D4D, 0x0D31, 0x0D4D]   // റ്റ്
  private static let sufNt: [UInt16] = [0x0D7B, 0x0D4D, 0x0D31, 0x0D4D]   // ൻ്റ്

  /// Writes an English ending onto a word in Malayalam letters, or `nil` when it has no form.
  static func attach(_ stem: String, _ ending: String) -> String? {
    let units = Array(stem.utf16)
    let n = units.count
    switch ending {
    case "able":
      return openStem(stem) + "ബിൾ"
    case "ing":
      return openStem(stem) + "ിംഗ്"
    case "er":
      return openStem(stem) + "ർ"
    case "ed":
      if endsWithUnits(units, sufKtd) {
        return String(decoding: units[0..<(n - 2)], as: UTF16.self) + "റ്റഡ്"
      }
      let dropVirama = endsWithUnits(units, sufDd)
        || endsWithUnits(units, sufTd)
        || endsWithUnits(units, sufTt)
        || endsWithUnits(units, sufNt)
      return (dropVirama ? String(decoding: units[0..<(n - 1)], as: UTF16.self) : stem) + "ഡ്"
    case "ment":
      return stem + "മെൻ്റ്"
    case "ful":
      return stem + "ഫുൾ"
    case "less":
      return stem + "ലെസ്"
    case "ness":
      return stem + "നസ്സ്"
    case "ly":
      if n > 0 && units[n - 1] == 0x0D7D { // ൽ
        return String(decoding: units[0..<(n - 1)], as: UTF16.self) + "ലി"
      }
      if n > 0 && units[n - 1] == 0x0D7E { // ൾ
        return String(decoding: units[0..<(n - 1)], as: UTF16.self) + "ളി"
      }
      return stem + "ലി"
    default:
      return nil
    }
  }

  /// Gets the end of a loan ready for a vowel: `ഷെയർ` -> `ഷെയറ-`; `പ്ലേ` -> `പ്ലേയ-`.
  private static func openStem(_ ml: String) -> String {
    let units = Array(ml.utf16)
    let n = units.count
    if n == 0 {
      return ml
    }
    let last = units[n - 1]
    let kept = String(decoding: units[0..<(n - 1)], as: UTF16.self)
    if last == 0x0D4D { // ◌്
      return kept
    }
    if last == 0x0D7C { // ർ (in loans; a native word has ര)
      return kept + "റ"
    }
    if isAtomicChillu(last) {
      return kept + String(UnicodeScalar(openChillu(last))!)
    }
    if last == 0x0D02 { // ◌ം
      return kept + "മ"
    }
    if last == 0x0D3F || last == 0x0D40 || last == 0x0D46 || last == 0x0D47 || last == 0x0D48 {
      // ◌ി ◌ീ ◌െ ◌േ ◌ൈ
      return ml + "യ"
    }
    if last == 0x0D41 || last == 0x0D42 || last == 0x0D4A || last == 0x0D4B {
      // ◌ു ◌ൂ ◌ൊ ◌ോ
      return ml + "വ"
    }
    return ml
  }

  @inline(__always)
  private static func endsWithUnits(_ units: [UInt16], _ suffix: [UInt16]) -> Bool {
    let n = units.count
    let m = suffix.count
    if n < m {
      return false
    }
    let off = n - m
    for i in 0..<m {
      if units[off + i] != suffix[i] {
        return false
      }
    }
    return true
  }

  @inline(__always)
  private static func utf16DropLast(_ s: String, _ k: Int) -> String {
    let u = s.utf16
    guard k <= u.count else { return "" }
    let idx = u.index(u.endIndex, offsetBy: -k)
    return String(s[..<idx])
  }

  @inline(__always)
  private static func utf16DropFirst(_ s: String, _ k: Int) -> String {
    let u = s.utf16
    guard k <= u.count else { return "" }
    let idx = u.index(u.startIndex, offsetBy: k)
    return String(s[idx...])
  }

  @inline(__always)
  private static func isIndependentVowel(_ c: UInt16) -> Bool {
    (c >= 0x0D04 && c <= 0x0D14) || c == 0x0D5F || c == 0x0D60 || c == 0x0D61
  }

  @inline(__always)
  private static func isAtomicChillu(_ c: UInt16) -> Bool {
    (c >= 0x0D7A && c <= 0x0D7F) || (c >= 0x0D54 && c <= 0x0D56)
  }

  @inline(__always)
  private static func openChillu(_ chillu: UInt16) -> UInt16 {
    switch chillu {
    case 0x0D7A: return 0x0D23 // ൺ -> ണ
    case 0x0D7B: return 0x0D28 // ൻ -> ന
    case 0x0D7D: return 0x0D32 // ൽ -> ല
    case 0x0D7E: return 0x0D33 // ൾ -> ള
    default: return 0x0D30     // ര
    }
  }

  /// Collapsed lowercase ASCII glide keys (`0...25`), matching `GlideDecoder.keysOfEnglish`.
  private static func keysOfEnglish(_ word: String) -> [UInt8] {
    var keys = [UInt8]()
    keys.reserveCapacity(word.utf8.count)
    for raw in word.utf8 {
      var c = raw
      if c >= 65 && c <= 90 {
        c += 32
      }
      if c < 97 || c > 122 {
        continue
      }
      let k = c - 97
      if keys.isEmpty || keys[keys.count - 1] != k {
        keys.append(k)
      }
    }
    if keys.count < 2 || keys.count > maxKeyLen {
      return []
    }
    return keys
  }
}
