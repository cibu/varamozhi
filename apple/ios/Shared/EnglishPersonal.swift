import Foundation

/// On-device learned English (Latin-script) vocabulary and word bigrams, kept separate from
/// `GlidePersonal` (`VMP2`) so Malayalam personalization stays untouched and Latin words never
/// enter the Malayalam subword/beam scorer.
///
/// Lookup is case-insensitive while preserving the owner's most recent spelling (e.g. `Jetski`,
/// `Kochi`, `Varamozhi`). Supports both the Android `VME1` UTF-8 text format (`serialize()` /
/// `parse(_:)`) and compact binary `VEP1` `Data` persistence (`serializeBinary()` /
/// `parseBinary(_:)` / `save(to:)` / `load(from:)`).
final class EnglishPersonal {
  static let maxWords = 2000
  static let maxBigrams = 2000
  static let maxCount = 64
  static let pairSep: String = "\u{0001}"
  private static let headerV1 = "VME1"
  private static let binaryMagic: [UInt8] = [0x56, 0x45, 0x50, 0x31] // "VEP1"

  /// Immutable snapshot of one learned English word row for UI listing and TSV export.
  struct WordRecord: Equatable {
    let text: String
    let keys: String
    let count: Int
    let day: Int
  }

  final class Entry {
    let lower: String
    var display: String
    var count: Int = 0
    var day: Int = 0

    init(lower: String, display: String) {
      self.lower = lower
      self.display = display
    }
  }

  final class CountEntry {
    let key: String
    var count: Int = 0
    var day: Int = 0

    init(key: String) {
      self.key = key
    }
  }

  /// Immutable read-only snapshot consumed by `EnglishEngine` and `GlideDecoder`.
  struct Snapshot {
    static let empty = Snapshot(
      lowers: [],
      displays: [],
      prior16: [],
      bigramKeys: [],
      bigramBonus: []
    )

    /// Sorted lowercase words (UTF-8/ASCII code-unit order).
    let lowers: [String]
    /// Display casing aligned with `lowers`.
    let displays: [String]
    /// Prior cost in sixteenths of a nat aligned with `lowers`.
    let prior16: [Int]
    /// Sorted `"prevLower\u{0001}nextLower"` pairs.
    let bigramKeys: [String]
    /// Bigram bonus in sixteenths of a nat (4 to 28).
    let bigramBonus: [Int]

    var isEmpty: Bool {
      lowers.isEmpty && bigramKeys.isEmpty
    }

    /// Binary search matching Java `Arrays.binarySearch`: returns index if found, else `-(ins + 1)`.
    func indexOf(_ lower: String?) -> Int {
      guard let lower = lower, !lower.isEmpty, !lowers.isEmpty else {
        return -1
      }
      return EnglishPersonal.binarySearch(lowers, lower)
    }

    func bigramBonusOf(_ prevLower: String?, _ nextLower: String?) -> Int {
      guard !bigramKeys.isEmpty,
        let prevLower = prevLower, !prevLower.isEmpty,
        let nextLower = nextLower, !nextLower.isEmpty
      else {
        return 0
      }
      let idx = EnglishPersonal.binarySearch(bigramKeys, prevLower + EnglishPersonal.pairSep + nextLower)
      return idx >= 0 ? bigramBonus[idx] : 0
    }
  }

  private var entries: [String: Entry] = [:]
  private var bigrams: [String: CountEntry] = [:]
  private(set) var version: Int = 0

  init() {}

  var size: Int { entries.count }
  var bigramCount: Int { bigrams.count }
  var totalCount: Int { entries.count + bigrams.count }
  var isEmpty: Bool { entries.isEmpty && bigrams.isEmpty }

  /// True for a clean ASCII Latin word of 2 to 24 characters containing only `A-Z`, `a-z`, and
  /// optional non-adjacent internal apostrophes (e.g. `Jetski`, `don't`, `O'Neill`).
  static func isLearnable(_ text: String?) -> Bool {
    guard let text = text else {
      return false
    }
    let bytes = Array(text.utf8)
    let n = bytes.count
    if n < 2 || n > 24 {
      return false
    }
    var prevApos = false
    var hasLetter = false
    for i in 0..<n {
      let c = bytes[i]
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
        hasLetter = true
        prevApos = false
      } else if c == 39 { // '\''
        if i == 0 || i == n - 1 || prevApos {
          return false
        }
        prevApos = true
      } else {
        return false
      }
    }
    return hasLetter
  }

  func containsWord(_ text: String?) -> Bool {
    guard Self.isLearnable(text), let text = text else {
      return false
    }
    return entries[Self.asciiLower(text)] != nil
  }

  func displayOf(_ text: String?) -> String? {
    guard Self.isLearnable(text), let text = text else {
      return nil
    }
    return entries[Self.asciiLower(text)]?.display
  }

  func countOf(_ text: String?) -> Int {
    guard Self.isLearnable(text), let text = text else {
      return 0
    }
    return entries[Self.asciiLower(text)]?.count ?? 0
  }

  @discardableResult
  func learn(_ text: String?, prevWord: String?, weight: Int, day: Int) -> Bool {
    guard Self.isLearnable(text), let text = text, weight > 0 else {
      return false
    }
    let lower = Self.asciiLower(text)
    let e: Entry
    if let existing = entries[lower] {
      e = existing
      if text != lower || e.display == Self.asciiUpper(e.display) {
        // Preserve intentional capitalization (e.g. Jetski, Cibu) over transient all-lowercase/caps.
        e.display = text
      }
    } else {
      if entries.count >= Self.maxWords {
        evictWords()
      }
      e = Entry(lower: lower, display: text)
      entries[lower] = e
    }
    e.count = min(Self.maxCount, e.count + weight)
    e.day = day

    if Self.isBigramAnchor(prevWord), let prevWord = prevWord {
      let prevLower = Self.asciiLower(prevWord)
      addBigram(prevLower + Self.pairSep + lower, weight: weight, day: day)
    }
    version += 1
    return true
  }

  private static func isBigramAnchor(_ w: String?) -> Bool {
    guard let w = w, !w.isEmpty else {
      return false
    }
    if w.utf8.count == 1, let c = w.utf8.first {
      return c == 73 || c == 105 || c == 97 || c == 65 // I, i, a, A
    }
    return isLearnable(w)
  }

  /// Inserts or merges a word (for My words UI and TSV import). Returns `1` inserted, `0` updated,
  /// `-2` unchanged duplicate, or `-1` invalid.
  func mergeWord(_ text: String?, count: Int, day: Int) -> Int {
    guard Self.isLearnable(text), let text = text else {
      return -1
    }
    let clamped = max(1, min(Self.maxCount, count))
    let lower = Self.asciiLower(text)
    guard let e = entries[lower] else {
      if entries.count >= Self.maxWords {
        evictWords()
      }
      let created = Entry(lower: lower, display: text)
      created.count = clamped
      created.day = max(0, day)
      entries[lower] = created
      version += 1
      return 1
    }
    var changed = false
    if e.display != text {
      e.display = text
      changed = true
    }
    if clamped > e.count {
      e.count = clamped
      changed = true
    }
    if day > e.day && changed {
      e.day = day
    }
    if changed {
      version += 1
      return 0
    }
    return -2
  }

  @discardableResult
  func replaceWord(_ oldText: String?, _ newText: String?, day: Int) -> Bool {
    guard Self.isLearnable(newText), let newText = newText else {
      return false
    }
    let oldLower = oldText.map(Self.asciiLower) ?? ""
    let newLower = Self.asciiLower(newText)
    let count = entries[oldLower]?.count ?? 2
    if oldLower != newLower {
      forget(oldText)
    }
    let res = mergeWord(newText, count: count, day: day)
    return res >= 0 || res == -2
  }

  /// Removes `text` (case-insensitive) and prunes every stored bigram referencing it.
  @discardableResult
  func forget(_ text: String?) -> Bool {
    guard let text = text, !text.isEmpty else {
      return false
    }
    let lower = Self.asciiLower(text)
    guard entries.removeValue(forKey: lower) != nil else {
      return false
    }
    let sep = UInt8(1)
    let keysToDrop = bigrams.keys.filter { key in
      let bytes = key.utf8
      guard let sepIdx = bytes.firstIndex(of: sep), sepIdx > bytes.startIndex else {
        return false
      }
      let prev = String(key[..<sepIdx])
      let next = String(key[bytes.index(after: sepIdx)...])
      return prev == lower || next == lower
    }
    for k in keysToDrop {
      bigrams.removeValue(forKey: k)
    }
    version += 1
    return true
  }

  func clear() {
    if entries.isEmpty && bigrams.isEmpty {
      return
    }
    entries.removeAll()
    bigrams.removeAll()
    version += 1
  }

  func listWords() -> [WordRecord] {
    var out = [WordRecord]()
    out.reserveCapacity(entries.count)
    for e in entries.values {
      out.append(WordRecord(text: e.display, keys: Self.glideKeys(e.lower), count: e.count, day: e.day))
    }
    return out
  }

  func topWords(_ maxResults: Int) -> [String] {
    if entries.isEmpty || maxResults <= 0 {
      return []
    }
    var all = Array(entries.values)
    all.sort { a, b in
      if a.count != b.count { return a.count > b.count }
      return a.day > b.day
    }
    let n = min(maxResults, all.count)
    var out = [String]()
    out.reserveCapacity(n)
    for i in 0..<n {
      out.append(all[i].display)
    }
    return out
  }

  func snapshot() -> Snapshot {
    if entries.isEmpty && bigrams.isEmpty {
      return .empty
    }
    var lowers = Array(entries.keys)
    lowers.sort { Self.compareCodeUnits($0, $1) < 0 }
    var displays = [String]()
    displays.reserveCapacity(lowers.count)
    var priors = [Int](repeating: 0, count: lowers.count)
    for i in 0..<lowers.count {
      guard let e = entries[lowers[i]] else { continue }
      displays.append(e.display)
      // Map count 1..64 onto English prior16 140..76 (f ~ 120..166).
      let bonus = log(1.0 + Double(e.count)) * 15.0
      priors[i] = max(76, 150 - Int((bonus + 0.5).rounded(.down)))
    }
    var bgKeys = Array(bigrams.keys)
    bgKeys.sort { Self.compareCodeUnits($0, $1) < 0 }
    var bgBonus = [Int](repeating: 0, count: bgKeys.count)
    for i in 0..<bgKeys.count {
      guard let ce = bigrams[bgKeys[i]] else { continue }
      let raw = log(1.0 + Double(ce.count)) * 7.5
      bgBonus[i] = max(4, min(28, Int((raw + 0.5).rounded(.down))))
    }
    return Snapshot(
      lowers: lowers,
      displays: displays,
      prior16: priors,
      bigramKeys: bgKeys,
      bigramBonus: bgBonus
    )
  }

  // MARK: - VME1 Text Serialization (Android parity)

  func serialize() -> String {
    var lowers = Array(entries.keys)
    lowers.sort { Self.compareCodeUnits($0, $1) < 0 }
    var bgKeys = Array(bigrams.keys)
    bgKeys.sort { Self.compareCodeUnits($0, $1) < 0 }

    var out = ""
    out.reserveCapacity(32 + (lowers.count + bgKeys.count) * 20)
    out.append(Self.headerV1)
    out.append("\n")
    for k in lowers {
      guard let e = entries[k] else { continue }
      out.append("W\t")
      out.append(e.display)
      out.append("\t")
      out.append(String(e.count))
      out.append("\t")
      out.append(String(e.day))
      out.append("\n")
    }
    let sep = UInt8(1)
    for k in bgKeys {
      guard let ce = bigrams[k] else { continue }
      let bytes = ce.key.utf8
      guard let sepIdx = bytes.firstIndex(of: sep), sepIdx > bytes.startIndex else {
        continue
      }
      out.append("B\t")
      out.append(contentsOf: ce.key[..<sepIdx])
      out.append("\t")
      out.append(contentsOf: ce.key[bytes.index(after: sepIdx)...])
      out.append("\t")
      out.append(String(ce.count))
      out.append("\t")
      out.append(String(ce.day))
      out.append("\n")
    }
    return out
  }

  static func parse(_ data: String?) -> EnglishPersonal {
    let p = EnglishPersonal()
    guard let data = data, data.hasPrefix(headerV1) else {
      return p
    }
    guard let firstNl = data.firstIndex(of: "\n") else {
      return p
    }
    var pos = data.index(after: firstNl)
    while pos < data.endIndex {
      let end = data[pos...].firstIndex(of: "\n") ?? data.endIndex
      var line = data[pos..<end]
      if line.hasSuffix("\r") {
        line = line.dropLast()
      }
      pos = end < data.endIndex ? data.index(after: end) : data.endIndex

      let lineBytes = line.utf8
      if lineBytes.count < 3 {
        continue
      }
      let idx0 = lineBytes.startIndex
      let idx1 = lineBytes.index(after: idx0)
      if lineBytes[idx1] != 9 { // '\t'
        continue
      }
      let tag = lineBytes[idx0]
      let bodyStart = lineBytes.index(after: idx1)

      if tag == 87 && p.entries.count < maxWords { // 'W'
        guard let t1 = lineBytes[bodyStart...].firstIndex(of: 9) else { continue }
        let afterT1 = lineBytes.index(after: t1)
        guard let t2 = lineBytes[afterT1...].firstIndex(of: 9) else { continue }
        let afterT2 = lineBytes.index(after: t2)
        let text = String(line[bodyStart..<t1])
        let count = parseInt(line[afterT1..<t2])
        let day = parseInt(line[afterT2...])
        if !isLearnable(text) || count <= 0 || day < 0 {
          continue
        }
        let lower = asciiLower(text)
        let e = Entry(lower: lower, display: text)
        e.count = min(maxCount, count)
        e.day = day
        p.entries[lower] = e
      } else if tag == 66 && p.bigrams.count < maxBigrams { // 'B'
        guard let t1 = lineBytes[bodyStart...].firstIndex(of: 9) else { continue }
        let afterT1 = lineBytes.index(after: t1)
        guard let t2 = lineBytes[afterT1...].firstIndex(of: 9) else { continue }
        let afterT2 = lineBytes.index(after: t2)
        guard let t3 = lineBytes[afterT2...].firstIndex(of: 9) else { continue }
        let afterT3 = lineBytes.index(after: t3)
        let prev = String(line[bodyStart..<t1])
        let next = String(line[afterT1..<t2])
        let count = parseInt(line[afterT2..<t3])
        let day = parseInt(line[afterT3...])
        if !isBigramAnchor(prev) || !isLearnable(next) || count <= 0 || day < 0 {
          continue
        }
        let key = asciiLower(prev) + pairSep + asciiLower(next)
        let ce = CountEntry(key: key)
        ce.count = min(maxCount, count)
        ce.day = day
        p.bigrams[key] = ce
      }
    }
    return p
  }

  // MARK: - VEP1 Binary Serialization (`Data`, zero Android dependencies)

  /// Compact little-endian binary `VEP1` payload:
  /// `[4B "VEP1"][2B wordCount][2B bigramCount]`
  /// followed by sorted word records `[1B len][UTF-8 display][1B count][4B LE day]`
  /// and sorted bigram records `[1B prevLen][UTF-8 prev][1B nextLen][UTF-8 next][1B count][4B LE day]`.
  func serializeBinary() -> Data {
    var lowers = Array(entries.keys)
    lowers.sort { Self.compareCodeUnits($0, $1) < 0 }
    var bgKeys = Array(bigrams.keys)
    bgKeys.sort { Self.compareCodeUnits($0, $1) < 0 }

    let sep = UInt8(1)
    var validBigrams = [(prev: [UInt8], next: [UInt8], count: UInt8, day: Int32)]()
    validBigrams.reserveCapacity(bgKeys.count)
    for k in bgKeys {
      guard let ce = bigrams[k] else { continue }
      let bytes = Array(ce.key.utf8)
      guard let sepPos = bytes.firstIndex(of: sep), sepPos > 0 else { continue }
      let prev = Array(bytes[0..<sepPos])
      let next = Array(bytes[(sepPos + 1)..<bytes.count])
      if prev.count <= 255 && next.count <= 255 {
        validBigrams.append((prev, next, UInt8(min(Self.maxCount, max(1, ce.count))), Int32(ce.day)))
      }
    }

    var out = Data()
    out.reserveCapacity(8 + lowers.count * 16 + validBigrams.count * 20)
    out.append(contentsOf: Self.binaryMagic)
    Self.appendU16LE(&out, UInt16(min(lowers.count, Int(UInt16.max))))
    Self.appendU16LE(&out, UInt16(min(validBigrams.count, Int(UInt16.max))))

    for k in lowers {
      guard let e = entries[k] else { continue }
      let utf8 = Array(e.display.utf8)
      let len = min(utf8.count, 255)
      out.append(UInt8(len))
      out.append(contentsOf: utf8.prefix(len))
      out.append(UInt8(min(Self.maxCount, max(1, e.count))))
      Self.appendI32LE(&out, Int32(e.day))
    }

    for bg in validBigrams {
      out.append(UInt8(bg.prev.count))
      out.append(contentsOf: bg.prev)
      out.append(UInt8(bg.next.count))
      out.append(contentsOf: bg.next)
      out.append(bg.count)
      Self.appendI32LE(&out, bg.day)
    }
    return out
  }

  /// Parses either binary `VEP1` data or UTF-8 `VME1` text data.
  static func parseBinary(_ data: Data) -> EnglishPersonal {
    if data.count >= 4 {
      let b0 = data[data.startIndex]
      let b1 = data[data.startIndex + 1]
      let b2 = data[data.startIndex + 2]
      let b3 = data[data.startIndex + 3]
      // Transparently accept Android VME1 UTF-8 text as well.
      if b0 == 0x56 && b1 == 0x4D && b2 == 0x45 && b3 == 0x31 { // "VME1"
        if let str = String(data: data, encoding: .utf8) {
          return parse(str)
        }
        return EnglishPersonal()
      }
      if b0 == binaryMagic[0] && b1 == binaryMagic[1]
        && b2 == binaryMagic[2] && b3 == binaryMagic[3]
      {
        return parseVep1(data)
      }
    }
    return EnglishPersonal()
  }

  private static func parseVep1(_ data: Data) -> EnglishPersonal {
    let p = EnglishPersonal()
    let file = MappedFile(data: data)
    var cursor = BinaryCursor(file: file)
    guard cursor.remaining >= 8 else {
      return p
    }
    do {
      try cursor.skip(4) // "VEP1"
      let wordCount = Int(try cursor.readU16())
      let bigramCount = Int(try cursor.readU16())

      for _ in 0..<wordCount {
        let len = Int(try cursor.readU8())
        let bytes = try cursor.copyU8(count: len)
        let count = Int(try cursor.readU8())
        let day = Int(try cursor.readI32())
        guard p.entries.count < maxWords,
          let text = String(bytes: bytes, encoding: .utf8),
          isLearnable(text),
          count > 0,
          day >= 0
        else {
          continue
        }
        let lower = asciiLower(text)
        let e = Entry(lower: lower, display: text)
        e.count = min(maxCount, count)
        e.day = day
        p.entries[lower] = e
      }

      for _ in 0..<bigramCount {
        let prevLen = Int(try cursor.readU8())
        let prevBytes = try cursor.copyU8(count: prevLen)
        let nextLen = Int(try cursor.readU8())
        let nextBytes = try cursor.copyU8(count: nextLen)
        let count = Int(try cursor.readU8())
        let day = Int(try cursor.readI32())
        guard p.bigrams.count < maxBigrams,
          let prev = String(bytes: prevBytes, encoding: .utf8),
          let next = String(bytes: nextBytes, encoding: .utf8),
          isBigramAnchor(prev),
          isLearnable(next),
          count > 0,
          day >= 0
        else {
          continue
        }
        let key = asciiLower(prev) + pairSep + asciiLower(next)
        let ce = CountEntry(key: key)
        ce.count = min(maxCount, count)
        ce.day = day
        p.bigrams[key] = ce
      }
    } catch {
      return p
    }
    return p
  }

  /// Atomically saves the learned English dictionary in binary `VEP1` format.
  func save(to url: URL) throws {
    try serializeBinary().write(to: url, options: .atomic)
  }

  /// Loads a saved `VEP1` binary or `VME1` text file from disk.
  static func load(from url: URL) throws -> EnglishPersonal {
    let data = try Data(contentsOf: url)
    return parseBinary(data)
  }

  // MARK: - Internal helpers

  private func addBigram(_ key: String, weight: Int, day: Int) {
    let ce: CountEntry
    if let existing = bigrams[key] {
      ce = existing
    } else {
      if bigrams.count >= Self.maxBigrams {
        evictBigrams()
      }
      ce = CountEntry(key: key)
      bigrams[key] = ce
    }
    ce.count = min(Self.maxCount, ce.count + weight)
    ce.day = day
  }

  private func evictWords() {
    var all = Array(entries.values)
    all.sort { a, b in
      if a.count != b.count { return a.count < b.count }
      return a.day < b.day
    }
    let drop = max(1, all.count / 10)
    for i in 0..<drop {
      entries.removeValue(forKey: all[i].lower)
    }
  }

  private func evictBigrams() {
    var all = Array(bigrams.values)
    all.sort { a, b in
      if a.count != b.count { return a.count < b.count }
      return a.day < b.day
    }
    let drop = max(1, all.count / 10)
    for i in 0..<drop {
      bigrams.removeValue(forKey: all[i].key)
    }
  }

  private static func parseInt(_ s: Substring) -> Int {
    let bytes = s.utf8
    let n = bytes.count
    if n == 0 || n > 9 {
      return -1
    }
    var v = 0
    for c in bytes {
      if c < 48 || c > 57 {
        return -1
      }
      v = v * 10 + Int(c - 48)
    }
    return v
  }

  private static func glideKeys(_ typed: String) -> String {
    var out = [UInt8]()
    out.reserveCapacity(typed.utf8.count)
    for raw in typed.utf8 {
      var c = raw
      if c >= 65 && c <= 90 { c += 32 }
      if c < 97 || c > 122 { continue }
      if out.isEmpty || out[out.count - 1] != c {
        out.append(c)
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  private static func asciiLower(_ s: String) -> String {
    var needsChange = false
    for b in s.utf8 {
      if b >= 65 && b <= 90 {
        needsChange = true
        break
      }
    }
    if !needsChange {
      return s
    }
    var bytes = Array(s.utf8)
    for i in 0..<bytes.count {
      if bytes[i] >= 65 && bytes[i] <= 90 {
        bytes[i] += 32
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  private static func asciiUpper(_ s: String) -> String {
    var needsChange = false
    for b in s.utf8 {
      if b >= 97 && b <= 122 {
        needsChange = true
        break
      }
    }
    if !needsChange {
      return s
    }
    var bytes = Array(s.utf8)
    for i in 0..<bytes.count {
      if bytes[i] >= 97 && bytes[i] <= 122 {
        bytes[i] -= 32
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  @inline(__always)
  private static func appendU16LE(_ data: inout Data, _ v: UInt16) {
    var le = v.littleEndian
    withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
  }

  @inline(__always)
  private static func appendI32LE(_ data: inout Data, _ v: Int32) {
    var le = v.littleEndian
    withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
  }

  /// Exact UTF-8/ASCII code-unit comparison (matches Java `String.compareTo` on ASCII keys).
  @inline(__always)
  static func compareCodeUnits(_ a: String, _ b: String) -> Int {
    let ua = a.utf8
    let ub = b.utf8
    var ia = ua.startIndex
    var ib = ub.startIndex
    let ea = ua.endIndex
    let eb = ub.endIndex
    while ia < ea && ib < eb {
      let ca = ua[ia]
      let cb = ub[ib]
      if ca != cb {
        return ca < cb ? -1 : 1
      }
      ua.formIndex(after: &ia)
      ub.formIndex(after: &ib)
    }
    if ia == ea {
      return ib == eb ? 0 : -1
    }
    return 1
  }

  /// Binary search returning found index or `-(insertionPoint + 1)` like Java `Arrays.binarySearch`.
  static func binarySearch(_ arr: [String], _ target: String) -> Int {
    var lo = 0
    var hi = arr.count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let c = compareCodeUnits(arr[mid], target)
      if c == 0 {
        return mid
      }
      if c < 0 {
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    return -(lo + 1)
  }
}
