/// The words this phone's owner writes, so that glide suggestions lean towards them: what they
/// typed key by key and what they chose from the suggestions. Kept on the phone only; this class
/// reads and writes nothing itself.
///
/// Each word has a count, the day it was last used, and, when known, the keys it was written
/// with. A word written once is trusted a little, a word written often a lot.
///
/// Example: after സുനിൽ is typed twice as `sunil`, a glide over s-u-n-i-l offers സുനിൽ first, and
/// a glide of `su` followed by `nil` offers both pieces first.
///
/// A line-by-line Swift port of the Android keyboard's `GlidePersonal.java`, kept in the same
/// order and with the same names so the two can be read side by side. Inside, all text is UTF-16
/// code units (`[UInt16]`), exactly as a Java `String` is, so lengths, map keys and sort order
/// match the Android class. Swift `String` appears only at the boundary. (Swift compares its own
/// strings by canonical equivalence, which would take ൊ and െ + ാ for the same text.)
final class GlidePersonal {
  static let maxWords = 3000
  static let maxCount = 64
  /// A word typed key by key counts once; one chosen from glide suggestions counts twice.
  static let weightTyped = 1

  static let weightChosen = 2
  private static let header: [UInt16] = Array("VMP1".utf16)
  private static let maxKeys = 28

  final class Entry {
    let text: [UInt16]
    /// Lowercase letters with repeats removed, as a glide passes them; empty when unknown.
    /// Kept as ASCII codes.
    var keys: [UInt8] = []
    var count = 0
    /// Days since 1 January 1970 when the word was last used.
    var day = 0

    init(_ text: [UInt16]) {
      self.text = text
    }
  }

  /// What the decoder reads: the words in sorted order with their costs and keys.
  struct Snapshot {
    static let empty = Snapshot(words: [], cost: [], keys: [])

    /// The words as UTF-16 code units, in the order Java sorts strings.
    let words: [[UInt16]]
    /// Cost of each word in sixteenths of a nat.
    let cost: [Int]
    /// Keys of each word as letter numbers 0 to 25, or nil when unknown.
    let keys: [[UInt8]?]
  }

  private var entries: [[UInt16]: Entry] = [:]

  /// Changes whenever the words do, so that a reader knows to take a new snapshot.
  private(set) var version = 0

  init() {}

  var size: Int {
    return entries.count
  }

  /// Cost of a word used `count` times, in sixteenths of a nat. Once is about as likely as
  /// the 3000th commonest word, twenty-five times as the 50th.
  static func costOfCount(_ count: Int) -> Int {
    if count >= 25 {
      return 60
    }
    if count >= 15 {
      return 68
    }
    if count >= 9 {
      return 76
    }
    if count >= 6 {
      return 84
    }
    if count >= 4 {
      return 92
    }
    if count == 3 {
      return 100
    }
    return count == 2 ? 112 : 136
  }

  /// True for the characters a glide can write: letters, signs, the virama and chillus.
  /// `c` is one UTF-16 code unit, as a Java `char` is.
  static func isGlideChar(_ c: UInt16) -> Bool {
    if c == 0x0D02 || c == 0x0D03 || c == 0x0D4D || c == 0x0D57 {
      return true
    }
    if c >= 0x0D05 && c <= 0x0D14 {
      return c != 0x0D0C && c != 0x0D0D && c != 0x0D11
    }
    if c >= 0x0D15 && c <= 0x0D39 {
      return c != 0x0D29
    }
    if c >= 0x0D3E && c <= 0x0D4C {
      return c != 0x0D44 && c != 0x0D45 && c != 0x0D49 && c != 0x0D4C
    }
    return c >= 0x0D7A && c <= 0x0D7F
  }

  /// The same for a Unicode scalar. Not in the Java class: a convenience for Swift callers that
  /// walk a string by scalars. Every character a glide can write is a single UTF-16 code unit.
  static func isGlideChar(_ c: Unicode.Scalar) -> Bool {
    if c.value > 0xFFFF {
      return false
    }
    return Self.isGlideChar(UInt16(c.value))
  }

  /// True for a word worth remembering: 2 to 24 glide characters, starting with a letter.
  static func isLearnable(_ text: String?) -> Bool {
    guard let text = text else {
      return false
    }
    return Self.isLearnableUnits(Array(text.utf16))
  }

  /// `isLearnable` for text already taken apart into UTF-16 code units.
  private static func isLearnableUnits(_ text: [UInt16]) -> Bool {
    let n = text.count
    if n < 2 || n > 24 {
      return false
    }
    let first = text[0]
    if !(first >= 0x0D05 && first <= 0x0D39) {
      return false
    }
    for i in 0..<n {
      if !Self.isGlideChar(text[i]) {
        return false
      }
    }
    return true
  }

  /// The keys of a word as a glide passes them: lowercase letters only, repeats removed.
  /// Example: `malayaaLam` gives `malayalam`; `avan` followed by a backtick gives `avan`.
  static func glideKeys(_ typed: String?) -> String {
    guard let typed = typed else {
      return ""
    }
    return String(decoding: Self.glideKeyUnits(Array(typed.utf16)), as: UTF8.self)
  }

  /// `glideKeys` on UTF-16 code units; the letters come back as ASCII codes.
  private static func glideKeyUnits(_ typed: [UInt16]) -> [UInt8] {
    var sb: [UInt8] = []
    sb.reserveCapacity(typed.count)
    for i in 0..<typed.count {
      var c = typed[i]
      if c >= 65 && c <= 90 { // A to Z
        c += 32
      }
      if c < 97 || c > 122 { // not a to z
        continue
      }
      let letter = UInt8(c)
      if sb.isEmpty || sb[sb.count - 1] != letter {
        sb.append(letter)
      }
    }
    return sb
  }

  /// Counts one more use of `text`. `typed` is what was pressed or glided to write
  /// it, or empty when that is not known; `weight` is `weightTyped` or
  /// `weightChosen`. Returns false for text that is not a word a glide could write.
  @discardableResult
  func learn(_ text: String?, typed: String?, weight: Int, day: Int) -> Bool {
    var units: [UInt16] = []
    if let text = text {
      units = Array(text.utf16)
    }
    if !Self.isLearnableUnits(units) || weight <= 0 {
      return false
    }
    let e: Entry
    if let known = entries[units] {
      e = known
    } else {
      if entries.count >= Self.maxWords {
        evict()
      }
      e = Entry(units)
      entries[units] = e
    }
    e.count = min(Self.maxCount, e.count + weight)
    e.day = day
    var typedUnits: [UInt16] = []
    if let typed = typed {
      typedUnits = Array(typed.utf16)
    }
    let keys = Self.glideKeyUnits(typedUnits)
    if keys.count >= 2 && keys.count <= Self.maxKeys {
      e.keys = keys
    }
    version += 1
    return true
  }

  @discardableResult
  func forget(_ text: String) -> Bool {
    if entries.removeValue(forKey: Array(text.utf16)) == nil {
      return false
    }
    version += 1
    return true
  }

  func clear() {
    if !entries.isEmpty {
      entries.removeAll()
      version += 1
    }
  }

  /// Drops the tenth of the words used least and longest ago.
  private func evict() {
    var all = Array(entries.values)
    all.sort { (a: Entry, b: Entry) -> Bool in
      return Self.leastUsedFirst(a, b)
    }
    let drop = min(all.count, max(1, all.count / 10))
    for i in 0..<drop {
      entries.removeValue(forKey: all[i].text)
    }
  }

  /// Java's LEAST_USED_FIRST comparator as a strict "comes before". No two words share a text,
  /// so it is a total order and the sort does not depend on the order the dictionary gives.
  private static func leastUsedFirst(_ a: Entry, _ b: Entry) -> Bool {
    if a.count != b.count {
      return a.count < b.count
    }
    if a.day != b.day {
      return a.day < b.day
    }
    return Self.compareText(a.text, b.text) < 0
  }

  func snapshot() -> Snapshot {
    let n = entries.count
    if n == 0 {
      return Snapshot.empty
    }
    let words = sortedWords()
    var cost = [Int](repeating: 0, count: n)
    var keys = [[UInt8]?](repeating: nil, count: n)
    for i in 0..<n {
      guard let e = entries[words[i]] else {
        continue
      }
      cost[i] = Self.costOfCount(e.count)
      if e.keys.count >= 2 {
        var k = [UInt8](repeating: 0, count: e.keys.count)
        for j in 0..<k.count {
          k[j] = e.keys[j] &- 97 // 97 is 'a'
        }
        keys[i] = k
      }
    }
    return Snapshot(words: words, cost: cost, keys: keys)
  }

  /// One line per word, sorted: text, keys, count and day separated by tabs.
  func serialize() -> String {
    let words = sortedWords()
    var sb: [UInt16] = []
    sb.reserveCapacity(16 + words.count * 24)
    sb.append(contentsOf: Self.header)
    sb.append(10) // '\n'
    for i in 0..<words.count {
      guard let e = entries[words[i]] else {
        continue
      }
      sb.append(contentsOf: e.text)
      sb.append(9) // '\t'
      for j in 0..<e.keys.count {
        sb.append(UInt16(e.keys[j]))
      }
      sb.append(9)
      sb.append(contentsOf: Array(String(e.count).utf16))
      sb.append(9)
      sb.append(contentsOf: Array(String(e.day).utf16))
      sb.append(10)
    }
    return String(decoding: sb, as: UTF16.self)
  }

  /// Reads what `serialize` wrote; lines that make no sense are skipped.
  static func parse(_ data: String?) -> GlidePersonal {
    let p = GlidePersonal()
    guard let text = data else {
      return p
    }
    let d = Array(text.utf16)
    if !Self.startsWith(d, Self.header) {
      return p
    }
    var pos = Self.indexOf(d, 10, 0) + 1
    while pos > 0 && pos < d.count && p.entries.count < Self.maxWords {
      var end = Self.indexOf(d, 10, pos)
      if end < 0 {
        end = d.count
      }
      let line = Array(d[pos..<end])
      pos = end + 1
      let t1 = Self.indexOf(line, 9, 0)
      let t2 = t1 < 0 ? -1 : Self.indexOf(line, 9, t1 + 1)
      let t3 = t2 < 0 ? -1 : Self.indexOf(line, 9, t2 + 1)
      if t3 < 0 {
        continue
      }
      let word = Array(line[0..<t1])
      let keys = Self.glideKeyUnits(Array(line[(t1 + 1)..<t2]))
      let count = Self.parseInt(Array(line[(t2 + 1)..<t3]))
      let day = Self.parseInt(Array(line[(t3 + 1)..<line.count]))
      if !Self.isLearnableUnits(word) || count <= 0 || day < 0 {
        continue
      }
      let e = Entry(word)
      e.count = min(Self.maxCount, count)
      e.day = day
      if keys.count >= 2 && keys.count <= Self.maxKeys {
        e.keys = keys
      }
      p.entries[word] = e
    }
    return p
  }

  /// A non-negative whole number, or -1.
  private static func parseInt(_ s: [UInt16]) -> Int {
    let n = s.count
    if n == 0 || n > 9 {
      return -1
    }
    var v = 0
    for i in 0..<n {
      let c = s[i]
      if c < 48 || c > 57 { // not 0 to 9
        return -1
      }
      v = v * 10 + Int(c - 48)
    }
    return v
  }

  // ---------------------------------------------------------------------------------------------
  // What Java does implicitly: String ordering and searching
  // ---------------------------------------------------------------------------------------------

  /// The words in the order Java's `Arrays.sort` puts strings in.
  private func sortedWords() -> [[UInt16]] {
    var words = Array(entries.keys)
    words.sort { (a: [UInt16], b: [UInt16]) -> Bool in
      return Self.compareText(a, b) < 0
    }
    return words
  }

  /// Java's `String.compareTo`: UTF-16 code units compared as numbers, then length.
  private static func compareText(_ a: [UInt16], _ b: [UInt16]) -> Int {
    let n = min(a.count, b.count)
    for i in 0..<n {
      if a[i] != b[i] {
        return a[i] < b[i] ? -1 : 1
      }
    }
    return a.count - b.count
  }

  /// Java's `String.startsWith`.
  private static func startsWith(_ text: [UInt16], _ start: [UInt16]) -> Bool {
    if text.count < start.count {
      return false
    }
    for i in 0..<start.count {
      if text[i] != start[i] {
        return false
      }
    }
    return true
  }

  /// Java's `String.indexOf(ch, fromIndex)`: where `ch` first stands at or after `from`, or -1.
  private static func indexOf(_ text: [UInt16], _ ch: UInt16, _ from: Int) -> Int {
    var i = max(0, from)
    while i < text.count {
      if text[i] == ch {
        return i
      }
      i += 1
    }
    return -1
  }
}
