import Foundation

/// Exact Swift mirror of Android `MalayalamPickerCatalog.java` (v1.6.1).
/// Computes a strictly unique articulatory phonetic distance from a pressed Latin key to every
/// candidate Malayalam letter, combining sign, and everyday reformed-script cluster, prioritizes
/// all key-sequence-containing clusters before phonetic neighbors, pins ◌്, ◌േ, ◌ോ in the bottom
/// row `[3][5..7]`, and leaves `[3][8]` nil for the cancel (`×`) key.
enum MalayalamPickerCatalog {
  static let gridRows = 4
  static let gridCols = 9
  static let pinnedTailCount = 3
  static let pickerSlots = gridRows * gridCols - pinnedTailCount - 1  // 32

  struct Alt: Equatable {
    let label: String
    let text: String
    let direct: Bool
  }

  struct Tile {
    let alt: Alt
    let distance: Double
    /// Normalized distance in `[0, 1]` (0 closest top-left, 1 farthest), or `-1` for pinned tail signs.
    let shade: Float
  }

  private struct Phone: Equatable {
    let vowel: Bool
    let a: Double
    let b: Double
    let c: Double
    let d: Double
    let chillu: Bool
  }

  private struct Candidate {
    let alt: Alt
    let rank: Int
    let sign: Bool
    let chillu: Bool
    let geminate: Bool
    let phones: [UnicodeScalar]

    init(alt: Alt, rank: Int) {
      self.alt = alt
      self.rank = rank
      self.sign = alt.label.unicodeScalars.first?.value == 0x25CC
      var pb: [UnicodeScalar] = []
      var hasChillu = false
      for ch in alt.label.unicodeScalars {
        if let ph = MalayalamPickerCatalog.phones[ch] {
          pb.append(ch)
          if ph.chillu { hasChillu = true }
        }
      }
      // Collapse post-base virama from consonant signs (◌്ര, ◌്യ, ◌്വ) so their core phoneme leads.
      if pb.count >= 2 && pb[0].value == 0x0D4D {
        pb.removeFirst()
      }
      self.phones = pb
      self.chillu = hasChillu && pb.count == 1
      self.geminate = pb.count == 2 && pb[0] == pb[1]
    }
  }

  private struct Scored {
    let alt: Alt
    var distance: Double
    let order: Int
  }

  static let pinnedSigns: [Alt] = [
    sign("\u{0D4D}"),  // ◌് virama
    sign("\u{0D47}"),  // ◌േ long ee
    sign("\u{0D4B}"),  // ◌ോ long oo
  ]

  private static let phones: [UnicodeScalar: Phone] = buildPhones()
  private static let primary: [String: [Alt]] = buildPrimary()
  private static let targetPhones: [String: [UnicodeScalar]] = buildTargetPhones()
  private static let universe: [Candidate] = buildUniverse()
  private static let diagonalSlots: [(Int, Int)] = buildDiagonalSlots()

  static var allKeys: [String] {
    Array(primary.keys).sorted()
  }

  static func hasKey(_ base: String) -> Bool {
    primary[base] != nil
  }

  static func buildMatrix(for base: String) -> [[Tile?]] {
    var matrix = Array(repeating: Array<Tile?>(repeating: nil, count: gridCols), count: gridRows)
    guard primary[base] != nil else { return matrix }
    let ordered = buildSortedTiles(for: base)
    for (i, tile) in ordered.enumerated() {
      let (r, c) = diagonalSlots[i]
      matrix[r][c] = tile
    }
    let pinStartCol = gridCols - 1 - pinnedTailCount
    for (i, pin) in pinnedSigns.enumerated() {
      matrix[gridRows - 1][pinStartCol + i] = Tile(alt: pin, distance: -1.0, shade: -1.0)
    }
    return matrix
  }

  static func buildSortedTiles(for base: String) -> [Tile] {
    guard let prim = primary[base], let targets = targetPhones[base] else { return [] }
    var primaryIdx: [String: Int] = [:]
    primaryIdx.reserveCapacity(prim.count)
    for (i, alt) in prim.enumerated() {
      primaryIdx[alt.label] = i
    }
    let vowelKey = "aeiou".contains(base)
    var scored: [Scored] = []
    scored.reserveCapacity(universe.count)
    for cand in universe {
      if isPinnedSign(cand.alt.label) { continue }
      let dist = computeDistance(
        base: base, vowelKey: vowelKey, targets: targets, primaryIdx: primaryIdx, cand: cand)
      scored.append(Scored(alt: cand.alt, distance: dist, order: cand.rank))
    }
    scored.sort { a, b in
      if a.distance != b.distance { return a.distance < b.distance }
      return a.order < b.order
    }
    let count = min(pickerSlots, scored.count)
    var picked = Array(scored.prefix(count))
    for i in 1..<picked.count {
      if picked[i].distance <= picked[i - 1].distance {
        picked[i].distance = picked[i - 1].distance + 0.001
      }
    }
    let minD = picked[0].distance
    let span = max(1e-6, picked[count - 1].distance - minD)
    var tiles: [Tile] = []
    tiles.reserveCapacity(count)
    for i in 0..<count {
      let d = picked[i].distance
      let distNorm = Float(max(0.0, min(1.0, (d - minD) / span)))
      let rankNorm: Float = count > 1 ? Float(i) / Float(count - 1) : 0
      let shade: Float = 0.60 * distNorm + 0.40 * rankNorm
      tiles.append(Tile(alt: picked[i].alt, distance: d, shade: shade))
    }
    return tiles
  }

  private static func isPinnedSign(_ label: String) -> Bool {
    pinnedSigns.contains { $0.label == label }
  }

  private static func computeDistance(
    base: String,
    vowelKey: Bool,
    targets: [UnicodeScalar],
    primaryIdx: [String: Int],
    cand: Candidate
  ) -> Double {
    let freqBias = Double(cand.rank) * 0.00025
    if let pIdx = primaryIdx[cand.alt.label] {
      let step = min(0.048, 0.24 / Double(max(1, primaryIdx.count)))
      return Double(pIdx) * step + freqBias * 0.1
    }
    if cand.alt.label == "`" || cand.phones.isEmpty {
      return 9.0 + freqBias
    }
    if base == "`" && (cand.chillu || cand.sign) {
      return (cand.chillu ? 0.30 : 0.48) + freqBias * 2.0
    }

    var minD = Double.greatestFiniteMagnitude
    var bestPos = 0
    for (i, ch) in cand.phones.enumerated() {
      let d = minPhoneDistToTargets(ch, targets: targets)
      if d < minD {
        minD = d
        bestPos = i
      }
    }

    if !vowelKey && (containsKeyLetter(cand, base: base) || minD < 0.001) {
      let d: Double
      if cand.phones.count == 1 {
        var v = 0.26 + min(0.45, minD * 0.45)
        if cand.chillu { v += 0.03 }
        if cand.sign { v += 0.04 }
        d = v
      } else {
        var otherSum = 0.0
        for (i, ch) in cand.phones.enumerated() where i != bestPos {
          otherSum += minPhoneDistToTargets(ch, targets: targets)
        }
        let otherAvg = otherSum / Double(cand.phones.count - 1)
        d = 0.30
          + (cand.geminate ? 0.02 : 0.06)
          + (bestPos == 0 ? 0.0 : 0.05)
          + 0.14 * otherAvg
          + 0.12 * min(1.0, minD)
      }
      return min(0.92, d) + freqBias
    }

    if base == "h" && isAspiratedConsonant(cand) {
      return (cand.phones.count == 1 ? 0.98 : 1.04) + freqBias * 2.0
    }

    let tierFloor = vowelKey ? 0.0 : 1.10
    if cand.phones.count == 1 {
      var d = tierFloor + 0.26 + minD
      if cand.chillu { d += 0.04 }
      if cand.sign { d += vowelKey ? 0.02 : 0.05 }
      return d + freqBias
    }

    var otherSum = 0.0
    for (i, ch) in cand.phones.enumerated() where i != bestPos {
      otherSum += minPhoneDistToTargets(ch, targets: targets)
    }
    let otherAvg = otherSum / Double(cand.phones.count - 1)
    var d = tierFloor + 0.38 + minD + (cand.geminate ? 0.04 : 0.16) + 0.10 * otherAvg
    if base == "x" && isKsCluster(cand.alt.label) {
      d *= 0.60
    }
    if vowelKey {
      d += 1.5
    }
    return d + freqBias
  }

  private static func containsKeyLetter(_ cand: Candidate, base: String) -> Bool {
    guard base.count == 1, let ch = base.first, ch.isLetter else { return false }
    let lower = Character(base.lowercased())
    let upper = Character(base.uppercased())
    if !cand.alt.direct {
      return cand.alt.text.contains(lower) || cand.alt.text.contains(upper)
    }
    let lbl = cand.alt.label
    switch lower {
    case "r": return lbl == "\u{25CC}\u{0D4D}\u{0D30}" || lbl == "\u{25CC}\u{0D43}" || lbl == "ഋ"
    case "y": return lbl == "\u{25CC}\u{0D4D}\u{0D2F}"
    case "v", "w": return lbl == "\u{25CC}\u{0D4D}\u{0D35}"
    case "m": return lbl == "\u{25CC}\u{0D02}"
    case "h": return lbl == "\u{25CC}\u{0D03}"
    default: return false
    }
  }

  private static func minPhoneDistToTargets(_ ch: UnicodeScalar, targets: [UnicodeScalar]) -> Double {
    guard let p = phones[ch] else { return 2.5 }
    var best = Double.greatestFiniteMagnitude
    for (i, tChar) in targets.enumerated() {
      guard let t = phones[tChar] else { continue }
      let d = phoneDist(t, p) + Double(i) * 0.035
      if d < best { best = d }
    }
    return best
  }

  private static func phoneDist(_ x: Phone, _ y: Phone) -> Double {
    if x == y { return 0.0 }
    if !x.vowel && !y.vowel {
      return 2.95 * abs(x.a - y.a)
        + 0.78 * abs(x.b - y.b)
        + 0.18 * abs(x.c - y.c)
        + 0.13 * abs(x.d - y.d)
    }
    if x.vowel && y.vowel {
      return 0.62 * abs(x.a - y.a)
        + 0.78 * abs(x.b - y.b)
        + 0.11 * abs(x.c - y.c)
        + 0.18 * abs(x.d - y.d)
    }
    let v = x.vowel ? x : y
    let c = x.vowel ? y : x
    if (c.chillu && c.a <= 0.06) || (c.a >= 0.99 && c.c < 0.5) {
      return 0.42 + 0.25 * v.a
    }
    if c.b >= 0.88 && c.a >= 0.68 { return 0.72 + 0.55 * abs(v.b - 0.05) }
    if c.b >= 0.88 && c.a <= 0.18 { return 0.72 + 0.55 * abs(v.b - 0.95) }
    if c.b >= 0.70 && c.b <= 0.85 { return 0.96 + 0.40 * abs(v.a - 0.82) }
    if c.a >= 0.96 { return 1.04 + 0.30 * v.a }
    if c.chillu { return 1.28 + 0.18 * c.a }
    return 2.40 + 0.35 * c.a
  }

  private static func isAspiratedConsonant(_ cand: Candidate) -> Bool {
    for ch in cand.phones {
      if let p = phones[ch], !p.vowel && p.d > 0.5 && p.a < 0.96 {
        return true
      }
    }
    return false
  }

  private static func isKsCluster(_ label: String) -> Bool {
    label == "ക്ഷ" || label == "സ്ക" || label == "ഷ്ക" || label == "ത്സ"
      || label == "സ്ത" || label == "ഷ്ട" || label == "സ്റ്റ"
  }

  private static func buildDiagonalSlots() -> [(Int, Int)] {
    var cells: [(Int, Int)] = []
    cells.reserveCapacity(pickerSlots)
    let pinStartCol = gridCols - 1 - pinnedTailCount
    for r in 0..<gridRows {
      for c in 0..<gridCols {
        if r == gridRows - 1 && c >= pinStartCol { continue }
        cells.append((r, c))
      }
    }
    cells.sort { a, b in
      let da = (Double(a.0) / Double(gridRows - 1)) + (Double(a.1) / Double(gridCols - 1))
      let db = (Double(b.0) / Double(gridRows - 1)) + (Double(b.1) / Double(gridCols - 1))
      if da != db { return da < db }
      if a.0 != b.0 { return a.0 < b.0 }
      return a.1 < b.1
    }
    return cells
  }

  private static func sc(_ s: String) -> UnicodeScalar {
    s.unicodeScalars.first!
  }

  private static func buildPhones() -> [UnicodeScalar: Phone] {
    var m: [UnicodeScalar: Phone] = [:]
    func putC(_ s: String, _ place: Double, _ manner: Double, _ voiced: Double, _ asp: Double, _ chillu: Bool) {
      m[sc(s)] = Phone(vowel: false, a: place, b: manner, c: voiced, d: asp, chillu: chillu)
    }

    putC("പ", 0.00, 0.00, 0, 0, false)
    putC("ഫ", 0.00, 0.00, 0, 1, false)
    putC("ബ", 0.00, 0.00, 1, 0, false)
    putC("ഭ", 0.00, 0.00, 1, 1, false)
    putC("മ", 0.00, 0.34, 1, 0, false)
    putC("\u{0D02}", 0.04, 0.38, 1, 0, true)
    putC("വ", 0.11, 0.92, 1, 0, false)

    putC("ത", 0.28, 0.00, 0, 0, false)
    putC("ഥ", 0.28, 0.00, 0, 1, false)
    putC("ദ", 0.28, 0.00, 1, 0, false)
    putC("ധ", 0.28, 0.00, 1, 1, false)
    putC("ന", 0.29, 0.34, 1, 0, false)

    putC("റ", 0.42, 0.06, 0, 0, false)
    putC("ൻ", 0.41, 0.34, 1, 0, true)
    putC("സ", 0.42, 0.52, 0, 0, false)
    putC("ര", 0.43, 0.72, 1, 0, false)
    putC("ർ", 0.43, 0.72, 1, 0, true)
    putC("ല", 0.44, 0.80, 1, 0, false)
    putC("ൽ", 0.44, 0.80, 1, 0, true)

    putC("ട", 0.58, 0.00, 0, 0, false)
    putC("ഠ", 0.58, 0.00, 0, 1, false)
    putC("ഡ", 0.58, 0.00, 1, 0, false)
    putC("ഢ", 0.58, 0.00, 1, 1, false)
    putC("ണ", 0.58, 0.34, 1, 0, false)
    putC("ൺ", 0.58, 0.34, 1, 0, true)
    putC("ഷ", 0.58, 0.52, 0, 0, false)
    putC("ള", 0.59, 0.80, 1, 0, false)
    putC("ൾ", 0.59, 0.80, 1, 0, true)
    putC("ഴ", 0.61, 0.90, 1, 0, false)

    putC("ച", 0.74, 0.00, 0, 0, false)
    putC("ഛ", 0.74, 0.00, 0, 1, false)
    putC("ജ", 0.74, 0.00, 1, 0, false)
    putC("ഝ", 0.74, 0.00, 1, 1, false)
    putC("ഞ", 0.74, 0.34, 1, 0, false)
    putC("ശ", 0.74, 0.52, 0, 0, false)
    putC("യ", 0.75, 0.92, 1, 0, false)

    putC("ക", 0.90, 0.00, 0, 0, false)
    putC("ഖ", 0.90, 0.00, 0, 1, false)
    putC("ഗ", 0.90, 0.00, 1, 0, false)
    putC("ഘ", 0.90, 0.00, 1, 1, false)
    putC("ങ", 0.90, 0.34, 1, 0, false)

    putC("ഹ", 1.00, 0.56, 1, 1, false)
    putC("\u{0D03}", 1.00, 0.60, 0, 1, false)

    let aShort = Phone(vowel: true, a: 0.00, b: 0.50, c: 0, d: 0, chillu: false)
    let aLong = Phone(vowel: true, a: 0.02, b: 0.50, c: 1, d: 0, chillu: false)
    let iShort = Phone(vowel: true, a: 1.00, b: 0.00, c: 0, d: 0, chillu: false)
    let iLong = Phone(vowel: true, a: 0.98, b: 0.00, c: 1, d: 0, chillu: false)
    let uShort = Phone(vowel: true, a: 1.00, b: 1.00, c: 0, d: 1, chillu: false)
    let uLong = Phone(vowel: true, a: 0.98, b: 1.00, c: 1, d: 1, chillu: false)
    let rVoc = Phone(vowel: true, a: 0.84, b: 0.58, c: 0, d: 0, chillu: false)
    let eShort = Phone(vowel: true, a: 0.55, b: 0.06, c: 0, d: 0, chillu: false)
    let eLong = Phone(vowel: true, a: 0.53, b: 0.06, c: 1, d: 0, chillu: false)
    let aiDiph = Phone(vowel: true, a: 0.34, b: 0.16, c: 1, d: 0, chillu: false)
    let oShort = Phone(vowel: true, a: 0.55, b: 0.94, c: 0, d: 1, chillu: false)
    let oLong = Phone(vowel: true, a: 0.53, b: 0.94, c: 1, d: 1, chillu: false)
    let auDiph = Phone(vowel: true, a: 0.34, b: 0.84, c: 1, d: 1, chillu: false)
    let virama = Phone(vowel: true, a: 0.68, b: 0.54, c: 0, d: 0, chillu: false)

    m[sc("അ")] = aShort
    m[sc("ആ")] = aLong
    m[sc("\u{0D3E}")] = aLong
    m[sc("ഇ")] = iShort
    m[sc("\u{0D3F}")] = iShort
    m[sc("ഈ")] = iLong
    m[sc("\u{0D40}")] = iLong
    m[sc("ഉ")] = uShort
    m[sc("\u{0D41}")] = uShort
    m[sc("ഊ")] = uLong
    m[sc("\u{0D42}")] = uLong
    m[sc("ഋ")] = rVoc
    m[sc("\u{0D43}")] = rVoc
    m[sc("എ")] = eShort
    m[sc("\u{0D46}")] = eShort
    m[sc("ഏ")] = eLong
    m[sc("\u{0D47}")] = eLong
    m[sc("ഐ")] = aiDiph
    m[sc("\u{0D48}")] = aiDiph
    m[sc("ഒ")] = oShort
    m[sc("\u{0D4A}")] = oShort
    m[sc("ഓ")] = oLong
    m[sc("\u{0D4B}")] = oLong
    m[sc("ഔ")] = auDiph
    m[sc("\u{0D57}")] = auDiph
    m[sc("\u{0D4D}")] = virama
    return m
  }

  private static func mozhi(_ label: String, _ keys: String) -> Alt {
    Alt(label: label, text: keys, direct: false)
  }

  private static func direct(_ text: String) -> Alt {
    Alt(label: text, text: text, direct: true)
  }

  private static func sign(_ text: String) -> Alt {
    Alt(label: "\u{25CC}" + text, text: text, direct: true)
  }

  private static func buildPrimary() -> [String: [Alt]] {
    [
      "a": [
        direct("അ"), direct("ആ"), sign("\u{0D3E}"), direct("ഏ"), sign("\u{0D47}"),
        direct("ഐ"), sign("\u{0D48}"), direct("ഔ"), sign("\u{0D57}"), sign("\u{0D4D}"),
      ],
      "e": [
        direct("എ"), sign("\u{0D46}"), direct("ഏ"), sign("\u{0D47}"),
        direct("ഈ"), sign("\u{0D40}"), sign("\u{0D48}"),
      ],
      "i": [direct("ഇ"), sign("\u{0D3F}"), direct("ഈ"), sign("\u{0D40}")],
      "o": [
        direct("ഒ"), sign("\u{0D4A}"), direct("ഓ"), sign("\u{0D4B}"),
        direct("ഊ"), sign("\u{0D42}"), direct("ഔ"), sign("\u{0D57}"),
      ],
      "u": [direct("ഉ"), sign("\u{0D41}"), direct("ഊ"), sign("\u{0D42}"), sign("\u{0D4D}")],
      "`": [
        sign("\u{0D02}"), sign("\u{0D03}"), mozhi("ൻ", "n"), mozhi("ൽ", "l"),
        mozhi("ർ", "r"), mozhi("ൾ", "L"), mozhi("ൺ", "N"), mozhi("ഖ", "Qa"),
      ],
      "w": [mozhi("വ", "wa"), mozhi("വ്വ", "vva"), sign("\u{0D4D}\u{0D35}")],
      "r": [
        mozhi("ര", "ra"), mozhi("റ", "Ra"), mozhi("ർ", "r"),
        direct("ഋ"), sign("\u{0D43}"), sign("\u{0D4D}\u{0D30}"),
      ],
      "t": [
        mozhi("ത", "tha"), mozhi("ത്ത", "ththa"), mozhi("ഥ", "thha"),
        mozhi("ട", "Ta"), mozhi("ട്ട", "TTa"), mozhi("ഠ", "Tha"),
        mozhi("റ്റ", "ta"), mozhi("ത്സ", "thsa"),
      ],
      "y": [mozhi("യ", "ya"), mozhi("യ്യ", "yya"), sign("\u{0D4D}\u{0D2F}"), sign("\u{0D48}")],
      "p": [mozhi("പ", "pa"), mozhi("പ്പ", "ppa"), mozhi("ഫ", "pha")],
      "s": [
        mozhi("സ", "sa"), mozhi("സ്സ", "ssa"), mozhi("ശ", "Sa"), mozhi("ശ്ശ", "SSa"),
        mozhi("ഷ", "sha"), mozhi("സ്ത", "stha"), mozhi("സ്ത്ര", "sthra"),
        mozhi("ഷ്ട", "shTa"), mozhi("സ്റ്റ", "sta"), mozhi("ശ്ച", "Scha"),
      ],
      "d": [
        mozhi("ദ", "da"), mozhi("ദ്ദ", "dda"), mozhi("ധ", "dha"), mozhi("ദ്ധ", "ddha"),
        mozhi("ഡ", "Da"), mozhi("ഡ്ഡ", "DDa"), mozhi("ഢ", "Dha"),
      ],
      "f": [mozhi("ഫ", "fa"), mozhi("ഫ്ഫ", "ffa"), mozhi("ഭ", "Fa")],
      "g": [mozhi("ഗ", "ga"), mozhi("ഗ്ഗ", "gga"), mozhi("ഘ", "gha"), mozhi("ഗ്ന", "gna")],
      "h": [mozhi("ഹ", "ha"), sign("\u{0D03}"), mozhi("ഹ്മ", "hma"), mozhi("ഹ്ന", "hna")],
      "j": [mozhi("ജ", "ja"), mozhi("ജ്ജ", "jja"), mozhi("ഝ", "jha"), mozhi("ജ്ഞ", "jnja")],
      "k": [mozhi("ക", "ka"), mozhi("ഖ", "kha"), mozhi("ക്ക", "kka"), mozhi("ക്ഷ", "ksha"), mozhi("ക്ത", "ktha")],
      "l": [
        mozhi("ല", "la"), mozhi("ല്ല", "lla"), mozhi("ൽ", "l"),
        mozhi("ള", "La"), mozhi("ള്ള", "LLa"), mozhi("ൾ", "L"),
      ],
      "z": [mozhi("ഴ", "zha"), mozhi("ശ", "za"), mozhi("ശ്ശ", "zza")],
      "x": [mozhi("ക്സ", "xa")],
      "c": [mozhi("ച", "cha"), mozhi("ച്ച", "chcha"), mozhi("ഛ", "chha"), mozhi("ച്ഛ", "ccha")],
      "v": [mozhi("വ", "va"), mozhi("വ്വ", "vva"), sign("\u{0D4D}\u{0D35}")],
      "b": [mozhi("ബ", "ba"), mozhi("ബ്ബ", "bba"), mozhi("ഭ", "bha")],
      "n": [
        mozhi("ന", "na"), mozhi("ന്ന", "nna"), mozhi("ൻ", "n"),
        mozhi("ണ", "Na"), mozhi("ണ്ണ", "NNa"), mozhi("ൺ", "N"),
        mozhi("ങ", "nga"), mozhi("ങ്ങ", "ngnga"), mozhi("ഞ", "nja"), mozhi("ഞ്ഞ", "njnja"),
        mozhi("ങ്ക", "nka"), mozhi("ഞ്ച", "ncha"), mozhi("ണ്ട", "NTa"),
        mozhi("ന്ത", "ntha"), mozhi("ന്ദ", "nda"), mozhi("ൻ്റ", "nta"),
      ],
      "m": [mozhi("മ", "ma"), mozhi("മ്മ", "mma"), mozhi("മ്പ", "mpa"), sign("\u{0D02}")],
    ]
  }

  private static func buildTargetPhones() -> [String: [UnicodeScalar]] {
    let raw: [String: String] = [
      "a": "അആ", "e": "എഏ", "i": "ഇഈ", "o": "ഒഓ", "u": "ഉഊ",
      "k": "കഖ", "g": "ഗഘ", "c": "ചഛ", "j": "ജഝ", "t": "തടറ",
      "d": "ദഡധഢ", "n": "നണഞങൻൺ", "p": "പഫ", "f": "ഫഭപ", "b": "ബഭ",
      "m": "മ\u{0D02}", "r": "രറർ\u{0D43}", "l": "ലളൽൾ", "z": "ഴശ", "s": "സശഷ",
      "h": "ഹ\u{0D03}", "y": "യ", "v": "വ", "w": "വ", "`": "\u{0D4D}\u{0D02}\u{0D03}",
      "x": "കസഷ",
    ]
    return raw.mapValues { Array($0.unicodeScalars) }
  }

  private static func buildUniverse() -> [Candidate] {
    var seen = Set<String>()
    var ordered: [Alt] = []
    func add(_ alt: Alt) {
      if alt.label != "`" && seen.insert(alt.label).inserted {
        ordered.append(alt)
      }
    }
    // Iterate in deterministic key order matching Android catalog.
    let keyOrder = [
      "a", "e", "i", "o", "u", "`", "w", "r", "t", "y", "p", "s", "d",
      "f", "g", "h", "j", "k", "l", "z", "x", "c", "v", "b", "n", "m",
    ]
    for k in keyOrder {
      if let list = primary[k] {
        for alt in list { add(alt) }
      }
    }
    let clusters: [Alt] = [
      mozhi("ക്ക", "kka"), mozhi("ങ്ക", "nka"), mozhi("ങ്ങ", "ngnga"), mozhi("ക്ഷ", "ksha"),
      mozhi("ക്ത", "ktha"), mozhi("ച്ച", "chcha"), mozhi("ഞ്ച", "ncha"), mozhi("ഞ്ഞ", "njnja"),
      mozhi("ജ്ഞ", "jnja"), mozhi("ഞ്ജ", "njja"), mozhi("ച്ഛ", "ccha"), mozhi("ശ്ച", "Scha"),
      mozhi("ട്ട", "TTa"), mozhi("ണ്ട", "NTa"), mozhi("ണ്ണ", "NNa"), mozhi("ണ്ഡ", "NDa"),
      mozhi("ഷ്ട", "shTa"), mozhi("സ്റ്റ", "sta"), mozhi("ഷ്ണ", "shNa"), mozhi("ത്ത", "ththa"),
      mozhi("ന്ത", "ntha"), mozhi("ന്ന", "nna"), mozhi("ന്ദ", "nda"), mozhi("ന്ധ", "ndha"),
      mozhi("ദ്ധ", "ddha"), mozhi("ദ്ദ", "dda"), mozhi("ത്ഥ", "ththha"), mozhi("സ്ത", "stha"),
      mozhi("സ്ത്ര", "sthra"), mozhi("ൻ്റ", "nta"), mozhi("റ്റ", "ta"), mozhi("പ്പ", "ppa"),
      mozhi("മ്പ", "mpa"), mozhi("മ്മ", "mma"), mozhi("ംബ", "mba"), mozhi("ബ്ബ", "bba"),
      mozhi("ല്ല", "lla"), mozhi("ള്ള", "LLa"), mozhi("സ്സ", "ssa"), mozhi("ശ്ശ", "SSa"),
      mozhi("ഗ്ഗ", "gga"), mozhi("ജ്ജ", "jja"), mozhi("ഡ്ഡ", "DDa"), mozhi("യ്യ", "yya"),
      mozhi("വ്വ", "vva"), mozhi("ത്സ", "thsa"), mozhi("ക്സ", "ksa"), mozhi("സ്ക", "ska"),
      mozhi("ഷ്ക", "shka"), mozhi("ൽക", "lka"), mozhi("ത്ക", "thka"), mozhi("സ്പ", "spa"),
      mozhi("ഷ്പ", "shpa"), mozhi("ല്പ", "lpa"), mozhi("പ്ത", "ptha"), mozhi("ബ്ദ", "bda"),
      mozhi("ബ്ജ", "bja"), mozhi("ത്മ", "thma"), mozhi("ന്മ", "nma"), mozhi("ണ്മ", "Nma"),
      mozhi("സ്മ", "sma"), mozhi("ശ്മ", "Sma"), mozhi("ഹ്മ", "hma"), mozhi("ഗ്മ", "gma"),
      mozhi("ക്മ", "kma"), mozhi("ദ്മ", "dma"), mozhi("ത്ന", "thna"), mozhi("സ്ന", "sna"),
      mozhi("ഗ്ന", "gna"), mozhi("ഹ്ന", "hna"), mozhi("ക്ന", "kna"), mozhi("ത്ഭ", "thbha"),
      mozhi("ദ്ഗ", "dga"), mozhi("ക്ര", "kra"), mozhi("പ്ര", "pra"), mozhi("ത്ര", "thra"),
      mozhi("ദ്ര", "dra"), mozhi("ഗ്ര", "gra"), mozhi("ശ്ര", "Sra"), mozhi("ട്ര", "Tra"),
      mozhi("ഡ്ര", "Dra"), mozhi("ബ്ര", "bra"), mozhi("ഭ്ര", "bhra"), mozhi("മ്ര", "mra"),
      mozhi("സ്ര", "sra"), mozhi("ധ്ര", "dhra"), mozhi("വ്ര", "vra"), mozhi("ഹ്ര", "hra"),
      mozhi("ക്യ", "kya"), mozhi("ത്യ", "thya"), mozhi("ദ്യ", "dya"), mozhi("ധ്യ", "dhya"),
      mozhi("ന്യ", "nya"), mozhi("ണ്യ", "Nya"), mozhi("ര്യ", "rya"), mozhi("വ്യ", "vya"),
      mozhi("ശ്യ", "Sya"), mozhi("ഷ്യ", "shya"), mozhi("സ്യ", "sya"), mozhi("മ്യ", "mya"),
      mozhi("പ്യ", "pya"), mozhi("ഭ്യ", "bhya"), mozhi("ജ്യ", "jya"), mozhi("ഗ്യ", "gya"),
      mozhi("ച്യ", "chya"), mozhi("ല്യ", "lya"), mozhi("ള്യ", "Lya"), mozhi("ഖ്യ", "khya"),
      mozhi("ഹ്യ", "hya"), mozhi("സ്വ", "sva"), mozhi("ത്വ", "thva"), mozhi("ദ്വ", "dva"),
      mozhi("ശ്വ", "Sva"), mozhi("ക്വ", "kva"), mozhi("ജ്വ", "jva"), mozhi("ന്വ", "nva"),
      mozhi("ഴ്വ", "zhva"), mozhi("ഹ്വ", "hva"), mozhi("കൃ", "kr"), mozhi("തൃ", "thr"),
      mozhi("ദൃ", "dr"), mozhi("പൃ", "pr"), mozhi("മൃ", "mr"), mozhi("വൃ", "vr"),
      mozhi("സൃ", "sr"), mozhi("ഹൃ", "hr"), mozhi("നൃ", "nr"), mozhi("ബൃ", "br"),
      mozhi("ഭൃ", "bhr"), mozhi("പ്ല", "pla"), mozhi("ക്ല", "kla"), mozhi("ഗ്ല", "gla"),
      mozhi("ബ്ല", "bla"), mozhi("മ്ല", "mla"), mozhi("ശ്ല", "Sla"), mozhi("സ്ല", "sla"),
      mozhi("ഹ്ല", "hla"), mozhi("ർമ", "rma"), mozhi("ർവ", "rva"),
    ]
    for alt in clusters { add(alt) }
    var out = ordered.enumerated().map { Candidate(alt: $0.element, rank: $0.offset) }
    out.append(Candidate(alt: mozhi("`", "`"), rank: ordered.count))
    return out
  }
}
