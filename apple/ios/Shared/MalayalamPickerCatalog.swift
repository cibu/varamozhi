import Foundation

/// Builds the 4x9 sticky Malayalam long-press picker matrix for every alpha key.
/// Exact Swift port of Android `v1.65.13` `MalayalamPickerCatalog.java`.
///
/// Key invariants:
/// - Combining signs use an invisible `NBSP` (`U+00A0`) shaping prefix so CoreText/HarfBuzz
///   suppresses the dotted circle (`U+25CC`) while keeping authentic Malayalam shaping.
/// - Standalone virama (`U+0D4D`) is omitted because the top-left key (`q`) already types it and
///   shows it at its corner.
/// - Visually and functionally related keys stay adjacent (e.g. എ ഏ, െ േ, ഒ ഓ, ൊ ോ,
///   plain/geminate/aspirate/chillu families, and leading-consonant cluster families), filled
///   row-by-row without tearing pairs apart.
/// - On consonant keys, every cluster containing the pressed letter (case-insensitively, e.g.
///   s/S including ക്ഷ) is exhausted before phonetically close neighbors, with obscure/archaic
///   tails placed right before pinned `േ` and `ോ` at `[3][5..6]`.
/// - Every character tile's `shade` strictly follows the unbroken diagonal gradient from top-left
///   `(0, 0) = 0.0` to bottom-right `(3, 6) = 1.0` with zero exceptions, leaving `[3][7..8]` nil
///   for the wide cancel (`×`) button.
enum MalayalamPickerCatalog {
  static let gridRows = 4
  static let gridCols = 9
  static let pinnedTailCount = 2
  static let closeSpanCols = 2 // Bottom-right × spans cols 7..8 for generous touch area
  static let totalTiles = gridRows * gridCols - closeSpanCols // 34 tiles + wide ×
  static let pickerSlots = totalTiles - pinnedTailCount // 32 ranked + േ, ോ

  private static let signPrefix = "\u{00A0}"

  private static let signA = sign("\u{0D3E}")
  private static let signI = sign("\u{0D3F}")
  private static let signII = sign("\u{0D40}")
  private static let signU = sign("\u{0D41}")
  private static let signUU = sign("\u{0D42}")
  private static let signR = sign("\u{0D43}")
  private static let signRR = sign("\u{0D44}")
  private static let signVocL = sign("\u{0D62}")
  private static let signVocLL = sign("\u{0D63}")
  private static let signE = sign("\u{0D46}")
  private static let signEE = sign("\u{0D47}")
  private static let signAI = sign("\u{0D48}")
  private static let signO = sign("\u{0D4A}")
  private static let signOO = sign("\u{0D4B}")
  private static let signAuOld = sign("\u{0D4C}")
  private static let signAU = sign("\u{0D57}")
  private static let signAnusvara = sign("\u{0D02}")
  private static let signAnusvaraAbove = sign("\u{0D00}")
  private static let signCandrabindu = sign("\u{0D01}")
  private static let signVisarga = sign("\u{0D03}")
  private static let signVbarVirama = sign("\u{0D3B}")
  private static let signCircVirama = sign("\u{0D3C}")
  private static let signRa = sign("\u{0D4D}\u{0D30}")
  private static let signYa = sign("\u{0D4D}\u{0D2F}")
  private static let signVa = sign("\u{0D4D}\u{0D35}")

  private static let pinnedSigns: [Alt] = [signEE, signOO]

  struct Alt: Equatable {
    let label: String
    let text: String
    let direct: Bool
    /// Optional Mozhi key sequence used for letter-membership ranking in the picker.
    let keys: String?

    init(label: String, text: String, direct: Bool, keys: String? = nil) {
      self.label = label
      self.text = text
      self.direct = direct
      self.keys = keys
    }
  }

  struct Tile: Equatable {
    let alt: Alt
    let distance: Double
    /// Monotonic diagonal gradient shade in `[0, 1]` from top-left to bottom-right.
    let shade: Float
  }

  private struct Phone {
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
    let aspGeminate: Bool
    let singleFamily: Bool
    let phones: [UInt32]

    init(alt: Alt, rank: Int) {
      self.alt = alt
      self.rank = rank
      self.sign = alt.label.unicodeScalars.first?.value == 0x00A0
      var pb: [UInt32] = []
      pb.reserveCapacity(4)
      var hasChillu = false
      for sc in alt.label.unicodeScalars {
        if sc.value == 0x0D4D {
          continue
        }
        if let ph = MalayalamPickerCatalog.phones[sc.value] {
          pb.append(sc.value)
          if ph.chillu { hasChillu = true }
        }
      }
      self.phones = pb
      self.chillu = hasChillu && pb.count == 1
      self.geminate = pb.count == 2 && pb[0] == pb[1]
      var ag = false
      if pb.count == 2 && !self.geminate,
         let p0 = MalayalamPickerCatalog.phones[pb[0]],
         let p1 = MalayalamPickerCatalog.phones[pb[1]],
         !p0.vowel && !p1.vowel && abs(p0.a - p1.a) < 0.005
           && p0.b == 0.0 && p1.b == 0.0 && p0.c == p1.c && p0.d == 0.0 && p1.d == 1.0
      {
        ag = true
      }
      self.aspGeminate = ag
      self.singleFamily = pb.count == 1 || self.geminate || self.aspGeminate
    }
  }

  private struct GroupedEntry {
    let cand: Candidate
    let rawDist: Double
    let roleOrder: Int
  }

  private final class Bucket {
    let priority: Int
    var bestDist: Double = .greatestFiniteMagnitude
    var firstRank: Int = .max
    var entries: [GroupedEntry] = []

    init(priority: Int) {
      self.priority = priority
    }

    func add(_ e: GroupedEntry) {
      entries.append(e)
      if e.rawDist < bestDist { bestDist = e.rawDist }
      if e.cand.rank < firstRank { firstRank = e.cand.rank }
    }
  }

  private static let phones: [UInt32: Phone] = buildPhones()
  private static let primary: [String: [Alt]] = buildPrimary()
  private static let obscureTail: [String: [Alt]] = buildObscureTail()
  private static let targetPhones: [String: [UInt32]] = buildTargetPhones()
  private static let curatedGrids: [String: [Alt]] = buildCuratedGrids()
  private static let universe: [Candidate] = buildUniverse()

  static var allKeys: [String] {
    Array(Set(primary.keys).union(curatedGrids.keys)).sorted()
  }

  static func hasKey(_ base: String) -> Bool {
    primary[base] != nil || curatedGrids[base] != nil
  }

  /// Strictly monotonic diagonal shade from top-left `(0, 0) = 0.0` to bottom-right `(3, 6) = 1.0`.
  static func gridShade(row r: Int, col c: Int) -> Float {
    let maxDiag = 1.0 + Float(gridCols - 1 - closeSpanCols) / Float(gridCols - 1)
    let diag = Float(r) / Float(gridRows - 1) + Float(c) / Float(gridCols - 1)
    return max(0, min(1, diag / maxDiag))
  }

  static func buildMatrix(for base: String) -> [[Tile?]] {
    if !hasKey(base) {
      return Array(repeating: Array(repeating: nil, count: gridCols), count: gridRows)
    }
    if let curated = curatedGrids[base] {
      return fillRowMajor(curated)
    }
    let ordered = buildGroupedConsonantList(for: base)
    var flat = Array(ordered.prefix(pickerSlots))
    flat.append(contentsOf: pinnedSigns)
    return fillRowMajor(flat)
  }

  private static func fillRowMajor(_ flat: [Alt]) -> [[Tile?]] {
    var matrix: [[Tile?]] = Array(repeating: Array(repeating: nil, count: gridCols), count: gridRows)
    var idx = 0
    let closeStartCol = gridCols - closeSpanCols
    for r in 0..<gridRows {
      for c in 0..<gridCols {
        if r == gridRows - 1 && c >= closeStartCol { continue }
        if idx < flat.count {
          matrix[r][c] = Tile(
            alt: flat[idx],
            distance: Double(idx) * 0.03,
            shade: gridShade(row: r, col: c)
          )
        }
        idx += 1
      }
    }
    return matrix
  }

  private static func isPinnedSign(_ label: String) -> Bool {
    pinnedSigns.contains { $0.label == label }
  }

  private static func buildGroupedConsonantList(for base: String) -> [Alt] {
    let prim = primary[base] ?? []
    let obscure = obscureTail[base]
    let regularLimit = pickerSlots - (obscure?.count ?? 0)
    let targets = targetPhones[base] ?? []
    var result: [Alt] = []
    result.reserveCapacity(pickerSlots)
    var seen = Set<String>()
    for pin in pinnedSigns { seen.insert(pin.label) }
    if let obscure {
      for alt in obscure { seen.insert(alt.label) }
    }

    // Tier 0: hand-grouped primary family for this key.
    for alt in prim {
      if result.count < regularLimit && seen.insert(alt.label).inserted {
        result.append(alt)
      }
    }

    // Partition remaining candidates into Tier 1 (pressed key letter / target phoneme)
    // and Tier 2 (phonetically close families).
    var tier1Order: [String] = []
    var tier1Buckets: [String: Bucket] = [:]
    var tier2Order: [String] = []
    var tier2Buckets: [String: Bucket] = [:]

    for cand in universe {
      if seen.contains(cand.alt.label) || isPinnedSign(cand.alt.label) || cand.phones.isEmpty {
        continue
      }
      var minD = Double.greatestFiniteMagnitude
      for p in cand.phones {
        let d = minPhoneDistToTargets(p, targets: targets)
        if d < minD { minD = d }
      }
      let matchesKey = containsKeyLetter(cand, base: base) || minD < 0.001
      let role = roleOrder(cand)
      if matchesKey {
        let key: String
        let priority: Int
        if cand.singleFamily {
          key = "S:" + miniFamily(cand.phones[0])
          priority = 0
        } else if let suffixTag = trailingCombiningTag(base: base, cand: cand) {
          key = "C:" + suffixTag
          priority = 2
        } else if targets.contains(cand.phones[0]) {
          key = "C:LEAD_\(cand.phones[0])"
          priority = 1
        } else {
          key = "C:TRAIL"
          priority = 3
        }
        let bucket: Bucket
        if let existing = tier1Buckets[key] {
          bucket = existing
        } else {
          bucket = Bucket(priority: priority)
          tier1Buckets[key] = bucket
          tier1Order.append(key)
        }
        bucket.add(
          GroupedEntry(
            cand: cand,
            rawDist: rawCandidateDist(base: base, targets: targets, cand: cand, minD: minD),
            roleOrder: role))
      } else {
        let key: String
        let priority: Int
        if base == "h" && isAspiratedConsonant(cand) && cand.singleFamily {
          key = "2A:" + miniFamily(cand.phones[0])
          priority = 0
        } else if cand.singleFamily {
          key = "2S:" + miniFamily(cand.phones[0])
          priority = 1
        } else {
          key = "2C:\(cand.phones[0])"
          priority = 2
        }
        let bucket: Bucket
        if let existing = tier2Buckets[key] {
          bucket = existing
        } else {
          bucket = Bucket(priority: priority)
          tier2Buckets[key] = bucket
          tier2Order.append(key)
        }
        bucket.add(
          GroupedEntry(
            cand: cand,
            rawDist: rawCandidateDist(base: base, targets: targets, cand: cand, minD: minD),
            roleOrder: role))
      }
    }

    appendSortedBuckets(
      out: &result, seen: &seen, order: tier1Order, buckets: tier1Buckets, limit: regularLimit)
    appendSortedBuckets(
      out: &result, seen: &seen, order: tier2Order, buckets: tier2Buckets, limit: regularLimit)

    // Lowest-priority tail: obscure/archaic characters related to this key sit right before
    // the pinned long-vowel signs (േ, ോ).
    if let obscure {
      for alt in obscure {
        if result.count < pickerSlots {
          result.append(alt)
        }
      }
    }
    return result
  }

  private static func appendSortedBuckets(
    out: inout [Alt],
    seen: inout Set<String>,
    order: [String],
    buckets: [String: Bucket],
    limit: Int
  ) {
    let list = order.compactMap { buckets[$0] }.sorted { a, b in
      if a.priority != b.priority { return a.priority < b.priority }
      if a.bestDist != b.bestDist { return a.bestDist < b.bestDist }
      return a.firstRank < b.firstRank
    }
    for b in list {
      let entries = b.entries.sorted { a, b in
        if a.roleOrder != b.roleOrder { return a.roleOrder < b.roleOrder }
        if a.rawDist != b.rawDist { return a.rawDist < b.rawDist }
        return a.cand.rank < b.cand.rank
      }
      for e in entries {
        if out.count >= limit { return }
        if seen.insert(e.cand.alt.label).inserted {
          out.append(e.cand.alt)
        }
      }
    }
  }

  private static func rawCandidateDist(
    base: String,
    targets: [UInt32],
    cand: Candidate,
    minD: Double
  ) -> Double {
    let freqBias = Double(cand.rank) * 0.00025
    if cand.singleFamily {
      var d = minD
      if cand.geminate { d += 0.015 }
      else if cand.aspGeminate { d += 0.025 }
      if cand.chillu { d += 0.03 }
      if cand.sign { d += 0.04 }
      if let leadPhone = phones[cand.phones[0]], leadPhone.vowel {
        d += 1.25
      }
      return d + freqBias
    }
    var otherSum = 0.0
    var bestPos = 0
    var best = Double.greatestFiniteMagnitude
    for (i, p) in cand.phones.enumerated() {
      let d = minPhoneDistToTargets(p, targets: targets)
      if d < best {
        best = d
        bestPos = i
      }
    }
    for (i, p) in cand.phones.enumerated() where i != bestPos {
      otherSum += minPhoneDistToTargets(p, targets: targets)
    }
    let otherAvg = otherSum / Double(cand.phones.count - 1)
    var d = minD + 0.14 * otherAvg + (bestPos == 0 ? 0.0 : 0.06)
    if base == "x" && isKsCluster(cand.alt.label) {
      d *= 0.55
    }
    return d + freqBias
  }

  private static func trailingCombiningTag(base: String, cand: Candidate) -> String? {
    guard cand.phones.count >= 2 else { return nil }
    let first = cand.phones[0]
    let last = cand.phones[cand.phones.count - 1]
    if base == "r" {
      if last == 0x0D30 && first != 0x0D30 && first != 0x0D7C { return "TRAIL_RA" }
      if last == 0x0D43 { return "TRAIL_RVOC" }
    } else if base == "y" && last == 0x0D2F && first != 0x0D2F {
      return "TRAIL_YA"
    } else if (base == "v" || base == "w") && last == 0x0D35 && first != 0x0D35 {
      return "TRAIL_VA"
    } else if base == "l" && last == 0x0D32 && first != 0x0D32 {
      return "TRAIL_LA"
    }
    return nil
  }

  private static func roleOrder(_ cand: Candidate) -> Int {
    if !cand.singleFamily { return 10 }
    if let p = phones[cand.phones[0]], p.vowel {
      if cand.sign { return p.c > 0.5 ? 3 : 2 }
      return p.c > 0.5 ? 1 : 0
    }
    if cand.sign { return 6 }
    if cand.chillu { return 5 }
    if cand.aspGeminate { return 4 }
    let asp = (phones[cand.phones[0]]?.d ?? 0) > 0.5
    if asp { return cand.geminate ? 4 : 3 }
    if cand.phones[0] == 0x0D31 { return 2 } // റ
    return cand.geminate ? 1 : 0
  }

  private static func miniFamily(_ ch: UInt32) -> String {
    switch ch {
    case 0x0D15, 0x0D16: return "K"
    case 0x0D17, 0x0D18: return "G"
    case 0x0D19: return "NG"
    case 0x0D1A, 0x0D1B: return "C"
    case 0x0D1C, 0x0D1D: return "J"
    case 0x0D1E: return "NJ"
    case 0x0D1F, 0x0D20: return "T_RET"
    case 0x0D21, 0x0D22: return "D_RET"
    case 0x0D23, 0x0D7A: return "N_RET"
    case 0x0D24, 0x0D25: return "T_DEN"
    case 0x0D26, 0x0D27: return "D_DEN"
    case 0x0D28, 0x0D7B: return "N_DEN"
    case 0x0D2A, 0x0D2B: return "P"
    case 0x0D2C, 0x0D2D: return "B"
    case 0x0D2E, 0x0D02: return "M"
    case 0x0D2F: return "Y"
    case 0x0D30, 0x0D31, 0x0D7C: return "R"
    case 0x0D32, 0x0D7D: return "L"
    case 0x0D33, 0x0D7E: return "LL"
    case 0x0D35: return "V"
    case 0x0D38: return "S"
    case 0x0D36: return "SH_PAL"
    case 0x0D37: return "SH_RET"
    case 0x0D34: return "ZH"
    case 0x0D39, 0x0D03: return "H"
    case 0x0D05, 0x0D06, 0x0D3E: return "V_A"
    case 0x0D07, 0x0D08, 0x0D3F, 0x0D40: return "V_I"
    case 0x0D09, 0x0D0A, 0x0D41, 0x0D42: return "V_U"
    case 0x0D0B, 0x0D43: return "V_R"
    case 0x0D0E, 0x0D0F, 0x0D46, 0x0D47: return "V_E"
    case 0x0D10, 0x0D48: return "V_AI"
    case 0x0D12, 0x0D13, 0x0D4A, 0x0D4B: return "V_O"
    case 0x0D14, 0x0D57: return "V_AU"
    default: return "\(ch)"
    }
  }

  private static func containsKeyLetter(_ cand: Candidate, base: String) -> Bool {
    guard base.count == 1, let lower = base.first, lower.isLetter else { return false }
    let upper = Character(String(lower).uppercased())
    if let keys = cand.alt.keys {
      return keys.contains(lower) || keys.contains(upper)
    }
    let lbl = cand.alt.label
    switch lower {
    case "r": return lbl == signRa.label || lbl == signR.label || lbl == "ഋ"
    case "y": return lbl == signYa.label
    case "v", "w": return lbl == signVa.label
    case "m": return lbl == signAnusvara.label
    case "h": return lbl == signVisarga.label
    default: return false
    }
  }

  private static func minPhoneDistToTargets(_ ch: UInt32, targets: [UInt32]) -> Double {
    guard let p = phones[ch] else { return .greatestFiniteMagnitude }
    var best = Double.greatestFiniteMagnitude
    for (i, tCode) in targets.enumerated() {
      guard let t = phones[tCode] else { continue }
      let d = phoneDist(t, p) + Double(i) * 0.035
      if d < best { best = d }
    }
    return best
  }

  private static func phoneDist(_ x: Phone, _ y: Phone) -> Double {
    if x.vowel == y.vowel && x.a == y.a && x.b == y.b && x.c == y.c && x.d == y.d
      && x.chillu == y.chillu
    {
      return 0.0
    }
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
    if (c.chillu && c.a <= 0.06) || (c.a >= 0.99 && c.c < 0.5) { return 0.42 + 0.25 * v.a }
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
    label == "ക്ഷ" || label == "ത്സ" || label == "സ്റ്റ"
  }

  private static func buildCuratedGrids() -> [String: [Alt]] {
    let gA = [direct("അ"), direct("ആ"), signA]
    let gE = [direct("എ"), direct("ഏ"), signE, signEE]
    let gAI = [direct("ഐ"), signAI]
    let gI = [direct("ഇ"), direct("ഈ"), signI, signII]
    let gU = [direct("ഉ"), direct("ഊ"), signU, signUU]
    let gO = [direct("ഒ"), direct("ഓ"), signO, signOO]
    let gAU = [direct("ഔ"), signAU]
    let gR = [direct("ഋ"), signR]
    let gM = [signAnusvara]
    let gH = [signVisarga]
    let rowGlides = [
      mozhi("യ", "ya"), mozhi("വ", "va"),
      mozhi("ൻ", "n"), mozhi("ൽ", "l"), mozhi("ർ", "r"), mozhi("ൾ", "L"), mozhi("ൺ", "N"),
    ]
    let rowGlidesA = [
      mozhi("യ", "ya"), mozhi("വ", "va"),
      mozhi("ൻ", "n"), mozhi("ൽ", "l"), mozhi("ർ", "r"), mozhi("ൾ", "L"), direct("ഽ"),
    ]
    let rowGlidesI = [
      mozhi("യ", "ya"), mozhi("വ", "va"),
      mozhi("ൻ", "n"), mozhi("ൽ", "l"), mozhi("ർ", "r"), mozhi("ൾ", "L"), direct("ൟ"),
    ]
    let rowGlidesO = [
      mozhi("യ", "ya"), mozhi("വ", "va"),
      mozhi("ൻ", "n"), mozhi("ൽ", "l"), mozhi("ർ", "r"), mozhi("ൾ", "L"), signAuOld,
    ]
    let rowGlidesU = [
      mozhi("വ", "va"), mozhi("യ", "ya"),
      mozhi("ൻ", "n"), mozhi("ൽ", "l"), mozhi("ർ", "r"), mozhi("ൾ", "L"), signAuOld,
    ]

    // Virama key (q): chillus + subjoined/vocalic signs, all vowel signs paired, yogavahas,
    // vowels, ending with the two archaic virama marks (vertical bar & circular virama).
    let viramaGrid: [Alt] = [
      // Row 0 (9): 5 chillus + 4 consonant/r signs
      mozhi("ൻ", "n"), mozhi("ൽ", "l"), mozhi("ർ", "r"), mozhi("ൾ", "L"), mozhi("ൺ", "N"),
      signRa, signYa, signVa, signR,
      // Row 1 (9): all 9 core vowel signs paired cleanly
      signA, signI, signII, signU, signUU, signE, signEE, signO, signOO,
      // Row 2 (9): diphthong signs, yogavahas, paired vowels
      signAI, signAU, signAnusvara, signVisarga,
      direct("അ"), direct("ആ"), direct("ഇ"), direct("ഈ"), direct("ഉ"),
      // Row 3 (7): remaining paired vowels + archaic virama marks + 2-col ×
      direct("ഊ"), direct("എ"), direct("ഏ"), direct("ഒ"), direct("ഓ"),
      signVbarVirama, signCircVirama,
    ]

    return [
      "a": gA + gE + gAI + gO + gAU + gR + gM + gI + gU + gH + rowGlidesA,
      "e": gE + gAI + gA + gI + gO + gM + gU + gAU + gR + gH + rowGlides,
      "i": gI + gAI + gA + gE + gU + gM + gO + gAU + gR + gH + rowGlidesI,
      "o": gO + gAU + gA + gU + gE + gM + gI + gAI + gR + gH + rowGlidesO,
      "u": gU + gAU + gA + gO + gI + gM + gE + gAI + gR + gH + rowGlidesU,
      "q": viramaGrid,
    ]
  }

  private static func buildPhones() -> [UInt32: Phone] {
    var m: [UInt32: Phone] = [:]
    func putC(
      _ s: String, _ place: Double, _ manner: Double, _ voiced: Double, _ asp: Double,
      _ chillu: Bool
    ) {
      m[s.unicodeScalars.first!.value] = Phone(
        vowel: false, a: place, b: manner, c: voiced, d: asp, chillu: chillu)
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

    func putV(_ s: String, _ ph: Phone) { m[s.unicodeScalars.first!.value] = ph }
    putV("അ", aShort); putV("ആ", aLong); putV("\u{0D3E}", aLong)
    putV("ഇ", iShort); putV("\u{0D3F}", iShort); putV("ഈ", iLong); putV("\u{0D40}", iLong)
    putV("ഉ", uShort); putV("\u{0D41}", uShort); putV("ഊ", uLong); putV("\u{0D42}", uLong)
    putV("ഋ", rVoc); putV("\u{0D43}", rVoc)
    putV("എ", eShort); putV("\u{0D46}", eShort); putV("ഏ", eLong); putV("\u{0D47}", eLong)
    putV("ഐ", aiDiph); putV("\u{0D48}", aiDiph)
    putV("ഒ", oShort); putV("\u{0D4A}", oShort); putV("ഓ", oLong); putV("\u{0D4B}", oLong)
    putV("ഔ", auDiph); putV("\u{0D57}", auDiph)
    putV("\u{0D4D}", virama)
    return m
  }

  private static func mozhi(_ label: String, _ keys: String) -> Alt {
    // Emit the picked Malayalam character directly so a follow-up short press attaches to it via
    // context (e.g. long-press k -> ഖ, then i -> ഖി, not khai -> ഖൈ), while keeping keys for
    // letter-membership ranking.
    Alt(label: label, text: label, direct: true, keys: keys)
  }

  private static func direct(_ text: String) -> Alt {
    Alt(label: text, text: text, direct: true)
  }

  private static func sign(_ text: String) -> Alt {
    Alt(label: signPrefix + text, text: text, direct: true)
  }

  private static func buildPrimary() -> [String: [Alt]] {
    [
      "w": [mozhi("വ", "wa"), mozhi("വ്വ", "vva"), signVa],
      "r": [mozhi("ര", "ra"), mozhi("റ", "Ra"), mozhi("ർ", "r"), signRa, direct("ഋ"), signR],
      "t": [
        mozhi("ത", "tha"), mozhi("ത്ത", "ththa"), mozhi("ഥ", "thha"),
        mozhi("ട", "Ta"), mozhi("ട്ട", "TTa"), mozhi("ഠ", "Tha"),
        mozhi("റ്റ", "ta"), mozhi("ത്സ", "thsa"),
      ],
      "y": [mozhi("യ", "ya"), mozhi("യ്യ", "yya"), signYa],
      "p": [mozhi("പ", "pa"), mozhi("പ്പ", "ppa"), mozhi("ഫ", "pha")],
      "s": [
        mozhi("സ", "sa"), mozhi("സ്സ", "ssa"), mozhi("ശ", "Sa"), mozhi("ശ്ശ", "SSa"),
        mozhi("ഷ", "sha"), mozhi("സ്റ്റ", "sta"), mozhi("ശ്ച", "Scha"),
        mozhi("ത്സ", "thsa"), mozhi("ക്ഷ", "ksha"),
      ],
      "d": [
        mozhi("ദ", "da"), mozhi("ദ്ദ", "dda"), mozhi("ധ", "dha"), mozhi("ദ്ധ", "ddha"),
        mozhi("ഡ", "Da"), mozhi("ഡ്ഡ", "DDa"), mozhi("ഢ", "Dha"),
      ],
      "f": [mozhi("ഫ", "fa"), mozhi("ഭ", "Fa")],
      "g": [mozhi("ഗ", "ga"), mozhi("ഗ്ഗ", "gga"), mozhi("ഘ", "gha"), mozhi("ഗ്ന", "gna")],
      "h": [mozhi("ഹ", "ha"), signVisarga, mozhi("ഹ്മ", "hma"), mozhi("ഹ്ന", "hna")],
      "j": [mozhi("ജ", "ja"), mozhi("ജ്ജ", "jja"), mozhi("ഝ", "jha"), mozhi("ജ്ഞ", "jnja")],
      "k": [
        mozhi("ക", "ka"), mozhi("ക്ക", "kka"), mozhi("ഖ", "kha"),
        mozhi("ക്ഷ", "ksha"), mozhi("ക്ത", "ktha"),
      ],
      "l": [
        mozhi("ല", "la"), mozhi("ല്ല", "lla"), mozhi("ൽ", "l"),
        mozhi("ള", "La"), mozhi("ള്ള", "LLa"), mozhi("ൾ", "L"),
      ],
      "z": [mozhi("ഴ", "zha"), mozhi("ഴ്വ", "zhva"), mozhi("ശ", "za"), mozhi("ശ്ശ", "zza")],
      "x": [mozhi("ക്ഷ", "ksha")],
      "c": [mozhi("ച", "cha"), mozhi("ച്ച", "chcha"), mozhi("ഛ", "chha"), mozhi("ച്ഛ", "ccha")],
      "v": [mozhi("വ", "va"), mozhi("വ്വ", "vva"), signVa],
      "b": [mozhi("ബ", "ba"), mozhi("ബ്ബ", "bba"), mozhi("ഭ", "bha")],
      "n": [
        mozhi("ന", "na"), mozhi("ന്ന", "nna"), mozhi("ൻ", "n"),
        mozhi("ണ", "Na"), mozhi("ണ്ണ", "NNa"), mozhi("ൺ", "N"),
        mozhi("ങ", "nga"), mozhi("ങ്ങ", "ngnga"), mozhi("ങ്ക", "nka"),
        mozhi("ഞ", "nja"), mozhi("ഞ്ഞ", "njnja"), mozhi("ഞ്ച", "ncha"),
        mozhi("ണ്ട", "NTa"), mozhi("ന്ത", "ntha"), mozhi("ന്ദ", "nda"), mozhi("ൻ്റ", "nta"),
      ],
      "m": [mozhi("മ", "ma"), mozhi("മ്മ", "mma"), mozhi("മ്പ", "mpa"), signAnusvara],
    ]
  }

  /// Obscure and archaic Malayalam Unicode characters mapped to their natural Latin keys, appended
  /// at the lowest-priority end of the consonant picker (right before the pinned `േ, ോ`).
  private static func buildObscureTail() -> [String: [Alt]] {
    [
      "n": [direct("ഩ"), direct("൹")],
      "l": [direct("ഌ"), direct("ൡ"), signVocL, signVocLL],
      "r": [direct("ൠ"), signRR, direct("ൎ")],
      "t": [direct("ഺ")],
      "k": [direct("ൿ")],
      "m": [direct("ൔ"), signAnusvaraAbove, signCandrabindu, direct("ഄ")],
      "y": [direct("ൕ")],
      "z": [direct("ൖ")],
      "p": [direct("൏")],
    ]
  }

  private static func buildTargetPhones() -> [String: [UInt32]] {
    let raw: [String: String] = [
      "a": "അആ", "e": "എഏ", "i": "ഇഈ", "o": "ഒഓ", "u": "ഉഊ",
      "k": "കഖ", "g": "ഗഘ", "c": "ചഛ", "j": "ജഝ", "t": "തടറ",
      "d": "ദഡധഢ", "n": "നണഞങൻൺ", "p": "പഫ", "f": "ഫഭപ", "b": "ബഭ",
      "m": "മ\u{0D02}", "r": "രറർ\u{0D43}", "l": "ലളൽൾ", "z": "ഴശ", "s": "സശഷ",
      "h": "ഹ\u{0D03}", "y": "യ", "v": "വ", "w": "വ", "q": "\u{0D02}\u{0D03}", "x": "കസഷ",
    ]
    return raw.mapValues { $0.unicodeScalars.map(\.value) }
  }

  private static func buildUniverse() -> [Candidate] {
    var order: [String] = []
    var seen: [String: Alt] = [:]
    func add(_ alt: Alt) {
      if seen[alt.label] == nil {
        seen[alt.label] = alt
        order.append(alt.label)
      }
    }
    // Alphabetical key order matches Java `new HashMap<>(26)` bucket iteration order on
    // single-letter lowercase ASCII keys ('b'..'z'), keeping tie-breaking rank identical.
    let keyOrder = [
      "b", "c", "d", "f", "g", "h", "j", "k", "l", "m",
      "n", "p", "r", "s", "t", "v", "w", "x", "y", "z",
    ]
    for k in keyOrder {
      if let list = primary[k] {
        for alt in list { add(alt) }
      }
    }
    // True ligatures and attached forms in Noto Sans Malayalam / reformed-script fonts only.
    let clusters: [Alt] = [
      mozhi("ക്ക", "kka"), mozhi("ങ്ക", "nka"), mozhi("ങ്ങ", "ngnga"), mozhi("ക്ഷ", "ksha"),
      mozhi("ക്ത", "ktha"), mozhi("ച്ച", "chcha"), mozhi("ഞ്ച", "ncha"), mozhi("ഞ്ഞ", "njnja"),
      mozhi("ജ്ഞ", "jnja"), mozhi("ഞ്ജ", "njja"), mozhi("ച്ഛ", "ccha"), mozhi("ശ്ച", "Scha"),
      mozhi("ട്ട", "TTa"), mozhi("ണ്ട", "NTa"), mozhi("ണ്ണ", "NNa"), mozhi("ണ്ഡ", "NDa"),
      mozhi("സ്റ്റ", "sta"), mozhi("ത്ത", "ththa"), mozhi("ന്ത", "ntha"), mozhi("ന്ന", "nna"),
      mozhi("ന്ദ", "nda"), mozhi("ന്ധ", "ndha"), mozhi("ദ്ധ", "ddha"), mozhi("ദ്ദ", "dda"),
      mozhi("ത്ഥ", "ththha"), mozhi("ൻ്റ", "nta"), mozhi("റ്റ", "ta"), mozhi("പ്പ", "ppa"),
      mozhi("മ്പ", "mpa"), mozhi("മ്മ", "mma"), mozhi("ബ്ബ", "bba"), mozhi("ല്ല", "lla"),
      mozhi("ള്ള", "LLa"), mozhi("സ്സ", "ssa"), mozhi("ശ്ശ", "SSa"), mozhi("ഗ്ഗ", "gga"),
      mozhi("ജ്ജ", "jja"), mozhi("ഡ്ഡ", "DDa"), mozhi("യ്യ", "yya"), mozhi("വ്വ", "vva"),
      mozhi("ത്സ", "thsa"), mozhi("ല്പ", "lpa"), mozhi("ത്മ", "thma"), mozhi("ന്മ", "nma"),
      mozhi("ണ്മ", "Nma"), mozhi("ഹ്മ", "hma"), mozhi("ഗ്മ", "gma"), mozhi("ത്ന", "thna"),
      mozhi("ഗ്ന", "gna"), mozhi("ഹ്ന", "hna"), mozhi("ത്ഭ", "thbha"), mozhi("ക്ര", "kra"),
      mozhi("പ്ര", "pra"), mozhi("ത്ര", "thra"), mozhi("ദ്ര", "dra"), mozhi("ഗ്ര", "gra"),
      mozhi("ശ്ര", "Sra"), mozhi("ട്ര", "Tra"), mozhi("ഡ്ര", "Dra"), mozhi("ബ്ര", "bra"),
      mozhi("ഭ്ര", "bhra"), mozhi("മ്ര", "mra"), mozhi("സ്ര", "sra"), mozhi("ധ്ര", "dhra"),
      mozhi("വ്ര", "vra"), mozhi("ഹ്ര", "hra"), mozhi("ക്യ", "kya"), mozhi("ത്യ", "thya"),
      mozhi("ദ്യ", "dya"), mozhi("ധ്യ", "dhya"), mozhi("ന്യ", "nya"), mozhi("ണ്യ", "Nya"),
      mozhi("ര്യ", "rya"), mozhi("വ്യ", "vya"), mozhi("ശ്യ", "Sya"), mozhi("ഷ്യ", "shya"),
      mozhi("സ്യ", "sya"), mozhi("മ്യ", "mya"), mozhi("പ്യ", "pya"), mozhi("ഭ്യ", "bhya"),
      mozhi("ജ്യ", "jya"), mozhi("ഗ്യ", "gya"), mozhi("ച്യ", "chya"), mozhi("ല്യ", "lya"),
      mozhi("ള്യ", "Lya"), mozhi("ഖ്യ", "khya"), mozhi("ഹ്യ", "hya"), mozhi("സ്വ", "sva"),
      mozhi("ത്വ", "thva"), mozhi("ദ്വ", "dva"), mozhi("ശ്വ", "Sva"), mozhi("ക്വ", "kva"),
      mozhi("ജ്വ", "jva"), mozhi("ന്വ", "nva"), mozhi("ഴ്വ", "zhva"), mozhi("ഹ്വ", "hva"),
      mozhi("കൃ", "kr"), mozhi("തൃ", "thr"), mozhi("ദൃ", "dr"), mozhi("പൃ", "pr"),
      mozhi("മൃ", "mr"), mozhi("വൃ", "vr"), mozhi("സൃ", "sr"), mozhi("ഹൃ", "hr"),
      mozhi("നൃ", "nr"), mozhi("ബൃ", "br"), mozhi("ഭൃ", "bhr"), mozhi("പ്ല", "pla"),
      mozhi("ക്ല", "kla"), mozhi("ഗ്ല", "gla"), mozhi("ബ്ല", "bla"), mozhi("മ്ല", "mla"),
      mozhi("ശ്ല", "Sla"), mozhi("സ്ല", "sla"), mozhi("ഹ്ല", "hla"),
    ]
    for alt in clusters { add(alt) }
    if let vowelA = curatedGrids["a"] {
      for alt in vowelA { add(alt) }
    }
    return order.enumerated().map { Candidate(alt: seen[$0.element]!, rank: $0.offset) }
  }
}
