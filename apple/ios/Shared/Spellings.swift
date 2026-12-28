import Foundation

/// How people write Malayalam in English letters. A word is divided into groups of letters (ക്ക, ണ്ട,
/// the vowel sign ◌ീ [U+0D40], ...), and for each group there are the spellings people use and how
/// common each is. There are two ways: by the sound, for Malayalam words, and as in English, for
/// borrowed ones.
///
/// A doubled letter counts once, as it does on a glide: `oo` is `o`, `kk` is `k`.
/// Port of Android `Spellings.java` with exact algorithmic parity.
final class Spellings {
  enum LoadError: Error {
    case invalidLine(String)
    case invalidGroupCount(Int)
  }

  /// A group of Malayalam letters and all the ways to spell it.
  final class Group {
    /// Letters 0 to 25 of each spelling, the commonest first; one may be empty.
    let keys: [[UInt8]]
    /// How common each is, over the commonest.
    let chance: [Float]
    /// The letters each needs, a bit for each (`1 << key`).
    let needs: [Int]
    /// The letter that the commonest spelling ends on, or `-1`.
    let end: Int

    fileprivate init(spellings: [[UInt8]], chances: [Float]) {
      var order = Array(0..<spellings.count)
      // Match Java TimSort (stable descending by chance).
      order.sort { x, y in
        let cx = chances[x]
        let cy = chances[y]
        if cx != cy {
          return cx > cy
        }
        return x < y
      }
      var n = 0
      while n < order.count && chances[order[n]] > 0 {
        n += 1
      }
      var outKeys: [[UInt8]] = []
      var outChance: [Float] = []
      var outNeeds: [Int] = []
      outKeys.reserveCapacity(n)
      outChance.reserveCapacity(n)
      outNeeds.reserveCapacity(n)
      let topChance = n > 0 ? chances[order[0]] : 1.0
      for i in 0..<n {
        let idx = order[i]
        let ks = spellings[idx]
        outKeys.append(ks)
        outChance.append(chances[idx] / topChance)
        var mask = 0
        for key in ks {
          mask |= 1 << Int(key)
        }
        outNeeds.append(mask)
      }
      self.keys = outKeys
      self.chance = outChance
      self.needs = outNeeds
      self.end = (n == 0 || outKeys[0].isEmpty) ? -1 : Int(outKeys[0][outKeys[0].count - 1])
    }
  }

  /// No spelling of a group has more letters.
  static let longest = 5

  private static let first: UInt16 = 0x0D00
  private static let lettersCount = 128
  private static let virama: UInt16 = 0x0D4D
  private static let anusvara: UInt16 = 0x0D02
  private static let visarga: UInt16 = 0x0D03
  private static let chilluN: UInt16 = 0x0D7B
  private static let rra: UInt16 = 0x0D31

  /// The groups with their spellings by the sound, ...
  let bySound: [Group]
  /// ... and as in English; the same groups under the same numbers.
  let asInEnglish: [Group]

  // The groups of consonants as a tree over their letters: place * lettersCount + letter is the next place.
  private var next: [Int16]
  private var whole: [Int16] // the group that ends at a place
  private var dead: [Int16] // the same with a virama and more consonants behind it
  private var places = 1
  private var firstVowel: [Int16]
  private var vowel: [Int16]
  private var sign: [Int16]
  private var lastSign: [Int16]
  private var ending: [Int16] // chillus, visarga, and anusvara before most letters
  private let a: Int16
  private let lastA: Int16
  private let viramaId: Int16
  private let lastVirama: Int16
  private let lastM: Int16
  private let lastH: Int16
  private let velarM: Int16
  private let labialM: Int16

  private init(ids: [String: Int], bySound: [Group], asInEnglish: [Group]) {
    self.bySound = bySound
    self.asInEnglish = asInEnglish
    self.next = [Int16](repeating: 0, count: Spellings.lettersCount)
    self.whole = [-1]
    self.dead = [-1]
    self.firstVowel = [Int16](repeating: -1, count: Spellings.lettersCount)
    self.vowel = [Int16](repeating: -1, count: Spellings.lettersCount)
    self.sign = [Int16](repeating: -1, count: Spellings.lettersCount)
    self.lastSign = [Int16](repeating: -1, count: Spellings.lettersCount)
    self.ending = [Int16](repeating: -1, count: Spellings.lettersCount)
    self.a = Spellings.idOf(ids, "a")
    self.lastA = Spellings.idOf(ids, "a$")
    self.viramaId = Spellings.idOf(ids, "\u{0D4D}")
    self.lastVirama = Spellings.idOf(ids, "\u{0D4D}$")
    self.lastM = Spellings.idOf(ids, "\u{0D02}$")
    self.lastH = Spellings.idOf(ids, "\u{0D03}$")
    self.velarM = Spellings.idOf(ids, "\u{0D02}k")
    self.labialM = Spellings.idOf(ids, "\u{0D02}p")

    for (name, rawId) in ids {
      let id = Int16(rawId)
      let units = Array(name.utf16)
      guard !units.isEmpty else { continue }
      let c = units[0]
      if c == 0x005E && units.count > 1 { // '^'
        let idx = Int(units[1]) - Int(Spellings.first)
        if idx >= 0 && idx < Spellings.lettersCount {
          firstVowel[idx] = id
        }
      } else if c >= 0x0D05 && c <= 0x0D14 {
        vowel[Int(c) - Int(Spellings.first)] = id
      } else if Spellings.isConsonant(c) || (c == Spellings.chilluN && units.count > 1) {
        let open = units[units.count - 1] == Spellings.virama
        let slice = open ? Array(units[0..<(units.count - 1)]) : units
        let at = place(slice)
        if open {
          dead[at] = id
        } else {
          whole[at] = id
        }
      } else if units.count == 1 && c >= Spellings.first
        && Int(c) < Int(Spellings.first) + Spellings.lettersCount
      {
        let idx = Int(c) - Int(Spellings.first)
        if Spellings.isSign(c) {
          sign[idx] = id
        } else {
          ending[idx] = id
        }
      } else if units.count == 2 && units[1] == 0x0024 && Spellings.isSign(c) { // '$'
        lastSign[Int(c) - Int(Spellings.first)] = id
      }
    }
  }

  private static func idOf(_ ids: [String: Int], _ name: String) -> Int16 {
    guard let id = ids[name] else { return -1 }
    return Int16(id)
  }

  private func place(_ letters: [UInt16]) -> Int {
    var at = 0
    for c in letters {
      let slot = at * Spellings.lettersCount + Int(c) - Int(Spellings.first)
      if next[slot] == 0 {
        next.append(contentsOf: repeatElement(Int16(0), count: Spellings.lettersCount))
        whole.append(-1)
        dead.append(-1)
        next[slot] = Int16(places)
        places += 1
      }
      at = Int(next[slot])
    }
    return at
  }

  /// Loads `mozhi_spellings.tsv` from a file `URL`.
  static func load(contentsOf url: URL) throws -> Spellings {
    let text = try String(contentsOf: url, encoding: .utf8)
    return try load(text: text)
  }

  /// Loads `mozhi_spellings.tsv` from UTF-8 `Data`.
  static func load(data: Data) throws -> Spellings {
    let text = String(decoding: data, as: UTF8.self)
    return try load(text: text)
  }

  /// Reads lines of group, spelling, and the chances of it by the sound and as in English.
  /// The lines of a group stand together.
  static func load(text: String) throws -> Spellings {
    var ids: [String: Int] = [:]
    var bySound: [Group] = []
    var asInEnglish: [Group] = []
    var spellings: [[UInt8]] = []
    var sound: [Float] = []
    var english: [Float] = []
    var name: String? = nil

    // Split lines matching Java BufferedReader.readLine() semantics (LF or CRLF, dropping final
    // empty trailing segment after a terminating newline).
    var rawLines = text.split(separator: "\n", omittingEmptySubsequences: false)
    if text.hasSuffix("\n") && !rawLines.isEmpty {
      rawLines.removeLast()
    }

    func flushGroup() {
      guard let currentName = name else { return }
      ids[currentName] = bySound.count
      bySound.append(Group(spellings: spellings, chances: sound))
      asInEnglish.append(Group(spellings: spellings, chances: english))
      spellings.removeAll(keepingCapacity: true)
      sound.removeAll(keepingCapacity: true)
      english.removeAll(keepingCapacity: true)
    }

    for sub in rawLines {
      var line = String(sub)
      if line.hasSuffix("\r") {
        line.removeLast()
      }
      if line.hasPrefix("#") {
        continue
      }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      if let currentName = name, parts[0] != currentName {
        flushGroup()
      }
      if parts.count != 4 || parts[1].utf16.count > longest {
        throw LoadError.invalidLine(line)
      }
      guard let sVal = Float(parts[2]), let eVal = Float(parts[3]) else {
        throw LoadError.invalidLine(line)
      }
      name = parts[0]
      var spelling = [UInt8]()
      spelling.reserveCapacity(parts[1].utf8.count)
      for b in parts[1].utf8 {
        spelling.append(b &- UInt8(ascii: "a"))
      }
      spellings.append(spelling)
      sound.append(sVal)
      english.append(eVal)
    }
    flushGroup()

    if bySound.isEmpty || bySound.count > 256 {
      throw LoadError.invalidGroupCount(bySound.count)
    }
    return Spellings(ids: ids, bySound: bySound, asInEnglish: asInEnglish)
  }

  private static func isConsonant(_ c: UInt16) -> Bool {
    return c >= 0x0D15 && c <= 0x0D3A
  }

  private static func isSign(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4C) || c == 0x0D57
  }

  /// Divides a word into group IDs.
  /// - Parameters:
  ///   - letters: UTF-16 code units of the word (canonical `ൻ്റ`, atomic chillus).
  ///   - from: Inclusive UTF-16 start offset.
  ///   - to: Exclusive UTF-16 end offset.
  ///   - out: Output buffer receiving group IDs (`UInt8`).
  /// - Returns: Number of groups written, or `0` for a word containing unspellable letters.
  func split(_ letters: [UInt16], from: Int, to: Int, out: inout [UInt8]) -> Int {
    var n = 0
    var i = from
    while i < to {
      let c = letters[i]
      let id: Int16
      if c >= 0x0D05 && c <= 0x0D14 {
        let idx = Int(c) - Int(Spellings.first)
        let candidate = (i == from ? firstVowel : vowel)[idx]
        id = candidate >= 0 ? candidate : vowel[idx]
        i += 1
      } else if Spellings.isConsonant(c) || Spellings.isNta(letters, i: i, to: to) {
        var end = i + 1
        while end + 1 < to && letters[end] == Spellings.virama
          && Spellings.isConsonant(letters[end + 1])
        {
          end += 2
        }
        n = splitCluster(letters, from: i, to: end, out: &out, n: n)
        if n <= 0 {
          return 0
        }
        i = end
        if i < to && Spellings.isSign(letters[i]) {
          let s = Int(letters[i] == 0x0D4C ? 0x0D57 : letters[i]) - Int(Spellings.first)
          i += 1
          id = (i == to && lastSign[s] >= 0) ? lastSign[s] : sign[s]
        } else if i < to && letters[i] == Spellings.virama {
          i += 1
          id = i == to ? lastVirama : viramaId
        } else {
          id = i == to ? lastA : a
        }
      } else if c == Spellings.anusvara {
        let then: UInt16 = i + 1 < to ? letters[i + 1] : 0
        if then == 0 {
          id = lastM
        } else if then >= 0x0D15 && then <= 0x0D19 {
          id = velarM
        } else if then >= 0x0D2A && then <= 0x0D2E {
          id = labialM
        } else {
          id = ending[Int(c) - Int(Spellings.first)]
        }
        i += 1
      } else if c >= Spellings.first
        && Int(c) < Int(Spellings.first) + Spellings.lettersCount
      {
        id = (c == Spellings.visarga && i + 1 == to)
          ? lastH
          : ending[Int(c) - Int(Spellings.first)]
        i += 1
      } else {
        return 0
      }
      if id < 0 || n >= out.count {
        return 0
      }
      out[n] = UInt8(truncatingIfNeeded: id)
      n += 1
    }
    return n
  }

  /// Zero-copy overload reading directly from a memory-mapped UTF-16 slice.
  func split(_ letters: MappedUInt16Slice, from: Int, to: Int, out: inout [UInt8]) -> Int {
    let units = letters.copyUnits(from: from, to: to)
    return split(units, from: 0, to: units.count, out: &out)
  }

  /// Convenience overload splitting a Swift `String` into an output buffer.
  func split(_ word: String, out: inout [UInt8]) -> Int {
    let units = Array(word.utf16)
    return split(units, from: 0, to: units.count, out: &out)
  }

  /// ൻ്റ begins with a chillu, but is a consonant like any other.
  private static func isNta(_ letters: [UInt16], i: Int, to: Int) -> Bool {
    return letters[i] == chilluN && i + 2 < to && letters[i + 1] == virama && letters[i + 2] == rra
  }

  /// A rare cluster is spelled as its parts: the longest known beginning, then the next, ...
  private func splitCluster(
    _ letters: [UInt16], from initialFrom: Int, to: Int, out: inout [UInt8], n initialN: Int
  ) -> Int {
    var from = initialFrom
    var n = initialN
    while from < to {
      var at = 0
      var id: Int16 = -1
      var end = from
      for i in from..<to {
        let offset = Int(letters[i]) - Int(Spellings.first)
        if offset < 0 || offset >= Spellings.lettersCount {
          break
        }
        at = Int(next[at * Spellings.lettersCount + offset])
        if at == 0 {
          break
        }
        let last = i + 1 == to
        if last ? whole[at] >= 0 : (letters[i + 1] == Spellings.virama && dead[at] >= 0) {
          id = last ? whole[at] : dead[at]
          end = i + 1
        }
      }
      if id < 0 || n >= out.count {
        return 0
      }
      out[n] = UInt8(truncatingIfNeeded: id)
      n += 1
      from = end < to ? end + 1 : end // past the virama
    }
    return n
  }
}
