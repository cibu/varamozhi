import Foundation

/// Offline 3-layer exact-pinned SHARK² Malayalam glide decoder with split-chunk subword support.
/// Exact Swift port of Android Varamozhi Keyboard v1.10.0 `GlideDecoder.java`.
///
/// Every candidate comes strictly from verified real Malayalam vocabulary, sandhi morphology,
/// curated 2-morpheme compounds, or clean whole-akshara syllable/morpheme chunks (never raw
/// consonant-salad transliteration), and strictly matches the exact touched start and end keys:
///   1. Layer 1 (`W`): 12,000+ everyday words, Kerala places, brands, and names.
///   2. Layer 2 (`S + X`): 3,000+ sandhi-ready stems x 237 inflectional suffixes.
///   3. Layer 3A (`P`): 2,400 clean whole-akshara subword chunks for split gliding
///      (e.g. `thiru` + `vana` + `ntha` + `pu` + `ram` -> `തിരുവനന്തപുരം`).
///   4. Layer 3B (`P_LEFT x P_RIGHT`): Curated 2-morpheme compound names & places
///      (e.g. `krishnakumar` -> `കൃഷ്ണകുമാർ`, `kotarakara` -> `കൊട്ടാരക്കര`).
final class GlideDecoder {
  static let resampleN = 28
  private static let maxKeyLen = 28

  static let flagCompLeft = 1
  static let flagCompRight = 2
  static let flagBoundSuffix = 4
  static let flagJoinPrefix = 8

  private static let maxTop1Score: Float = 1.28
  private static let maxTop3Score: Float = 1.15
  private static let maxTailScore: Float = 1.05
  private static let maxTailDelta: Float = 0.65
  private static let qIdx = 16 // 'q' - 'a'

  /// Ranked Malayalam glide candidate with join/space metadata for split-chunk gliding.
  struct Candidate: Equatable {
    let word: String
    let isSubword: Bool
    let boundSuffix: Bool
    let joinPrefix: Bool
  }

  private struct Entry {
    let key: [Int]
    let word: String
    let rank: Int
  }

  private struct Stem {
    let key: [Int]
    let mlBase: String
    let cls: UInt8
    let rank: Int
  }

  private struct Suffix {
    let cls: UInt8
    let key: [Int]
    let mlSuffix: String
    let rank: Int
  }

  private struct Piece {
    let key: [Int]
    let ml: String
    let flags: Int
    let rank: Int
  }

  private struct ScoredCandidate {
    let cand: Candidate
    let score: Float
  }

  private final class Scratch {
    var uX = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var uY = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var uNormX = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var uNormY = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var corners: [(Float, Float)] = []
    var tX = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var tY = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var tNormX = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var tNormY = Array(repeating: Float(0), count: GlideDecoder.resampleN)
    var rawKX = Array(repeating: Float(0), count: GlideDecoder.maxKeyLen)
    var rawKY = Array(repeating: Float(0), count: GlideDecoder.maxKeyLen)
    var minKeyDist = Array(repeating: Float.greatestFiniteMagnitude, count: 26)
    var cornerKeyDist: [[Float]] = []
    var strokeLen: Float = 0
  }

  private var keyX = Array(repeating: Float(0), count: 26)
  private var keyY = Array(repeating: Float(0), count: 26)
  private var keyValid = Array(repeating: false, count: 26)
  private var keyPairDist = Array(repeating: Array(repeating: Float(0), count: 26), count: 26)

  private var buckets: [[[Entry]]] = Array(
    repeating: Array(repeating: [], count: 26), count: 26
  )
  private var stemsByStart: [[Stem]] = Array(repeating: [], count: 26)
  private var suffixesByEnd: [[Suffix]] = Array(repeating: [], count: 26)
  private var chunks: [[[Piece]]] = Array(
    repeating: Array(repeating: [], count: 26), count: 26
  )
  private var compLeftByStart: [[Piece]] = Array(repeating: [], count: 26)
  private var compRightByEnd: [[Piece]] = Array(repeating: [], count: 26)

  private(set) var entryCount = 0
  private(set) var stemCount = 0
  private(set) var suffixCount = 0
  private(set) var pieceCount = 0

  init() {
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let xOffsets: [Float] = [0.5, 1.0, 2.0]
    for (r, row) in rows.enumerated() {
      for (c, ch) in row.enumerated() {
        let idx = Int(ch.asciiValue! - 97)
        keyX[idx] = xOffsets[r] + Float(c)
        keyY[idx] = Float(r)
        keyValid[idx] = true
      }
    }
    rebuildPairDists()
  }

  private func rebuildPairDists() {
    for i in 0..<26 where keyValid[i] {
      for j in 0..<26 where keyValid[j] {
        keyPairDist[i][j] = hypot(keyX[i] - keyX[j], keyY[i] - keyY[j])
      }
    }
  }

  func setKeyPosition(_ lowerAscii: Character, normX: Float, normY: Float) {
    guard let ascii = lowerAscii.asciiValue, ascii >= 97, ascii <= 122 else { return }
    let idx = Int(ascii - 97)
    keyX[idx] = normX
    keyY[idx] = normY
    keyValid[idx] = true
    for j in 0..<26 where keyValid[j] {
      let d = hypot(normX - keyX[j], normY - keyY[j])
      keyPairDist[idx][j] = d
      keyPairDist[j][idx] = d
    }
  }

  static func load(fromFile path: String) throws -> GlideDecoder {
    let content = try String(contentsOfFile: path, encoding: .utf8)
    return try load(fromString: content)
  }

  static func load(fromString content: String) throws -> GlideDecoder {
    let dec = GlideDecoder()
    var isFirst = true
    var isV2 = false
    var isV1 = false
    content.enumerateLines { line, stop in
      if isFirst {
        isFirst = false
        isV2 = line.hasPrefix("VARAMOZHI_GLIDE_V2")
        isV1 = line.hasPrefix("VARAMOZHI_GLIDE_V1")
        if !isV2 && !isV1 { stop = true }
        return
      }
      if line.isEmpty { return }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
      if isV1 {
        guard parts.count >= 3, let rank = Int(parts[2]) else { return }
        dec.addEntry(key: String(parts[0]), word: String(parts[1]), rank: rank)
        return
      }
      guard parts.count >= 3, let tag = parts[0].first else { return }
      switch tag {
      case "W":
        guard parts.count >= 4, let rank = Int(parts[3]) else { return }
        dec.addEntry(key: String(parts[1]), word: String(parts[2]), rank: rank)
      case "S":
        guard parts.count >= 5, let clsByte = parts[3].utf8.first, let rank = Int(parts[4]) else { return }
        dec.addStem(key: String(parts[1]), mlBase: String(parts[2]), cls: clsByte, rank: rank)
      case "X":
        guard parts.count >= 5, let clsByte = parts[1].utf8.first, let rank = Int(parts[4]) else { return }
        dec.addSuffix(cls: clsByte, key: String(parts[2]), mlSuffix: String(parts[3]), rank: rank)
      case "P":
        guard parts.count >= 5, let flags = Int(parts[3]), let rank = Int(parts[4]) else { return }
        dec.addPiece(key: String(parts[1]), ml: String(parts[2]), flags: flags, rank: rank)
      default:
        break
      }
    }
    return dec
  }

  private static func parseKeyIndices(_ key: String) -> [Int]? {
    let bytes = Array(key.utf8)
    guard !bytes.isEmpty else { return nil }
    var out: [Int] = []
    out.reserveCapacity(bytes.count)
    for b in bytes {
      guard b >= 97 && b <= 122 else { return nil }
      out.append(Int(b - 97))
    }
    return out
  }

  private func addEntry(key: String, word: String, rank: Int) {
    guard let indices = Self.parseKeyIndices(key), indices.count >= 2 else { return }
    buckets[indices[0]][indices[indices.count - 1]].append(
      Entry(key: indices, word: word, rank: rank)
    )
    entryCount += 1
  }

  private func addStem(key: String, mlBase: String, cls: UInt8, rank: Int) {
    guard let indices = Self.parseKeyIndices(key), indices.count >= 2 else { return }
    stemsByStart[indices[0]].append(Stem(key: indices, mlBase: mlBase, cls: cls, rank: rank))
    stemCount += 1
  }

  private func addSuffix(cls: UInt8, key: String, mlSuffix: String, rank: Int) {
    guard let indices = Self.parseKeyIndices(key), !indices.isEmpty else { return }
    suffixesByEnd[indices[indices.count - 1]].append(
      Suffix(cls: cls, key: indices, mlSuffix: mlSuffix, rank: rank)
    )
    suffixCount += 1
  }

  private func addPiece(key: String, ml: String, flags: Int, rank: Int) {
    guard let indices = Self.parseKeyIndices(key), indices.count >= 2 else { return }
    let first = indices[0]
    let last = indices[indices.count - 1]
    let p = Piece(key: indices, ml: ml, flags: flags, rank: rank)
    chunks[first][last].append(p)
    if (flags & Self.flagCompLeft) != 0 {
      compLeftByStart[first].append(p)
    }
    if (flags & Self.flagCompRight) != 0 {
      compRightByEnd[last].append(p)
    }
    pieceCount += 1
  }

  func decode(
    xs: [Float], ys: [Float],
    startChar: Character? = nil, endChar: Character? = nil,
    preferJoin: Bool = false
  ) -> String? {
    decodeCandidates(
      xs: xs, ys: ys, startChar: startChar, endChar: endChar,
      preferJoin: preferJoin, maxResults: 1
    ).first?.word
  }

  func decodeCandidates(
    xs: [Float], ys: [Float],
    startChar: Character? = nil, endChar: Character? = nil,
    preferJoin: Bool = false,
    maxResults: Int
  ) -> [Candidate] {
    let count = min(xs.count, ys.count)
    guard count >= 2, maxResults > 0 else { return [] }

    let s = Scratch()
    s.strokeLen = Self.resample(inX: xs, inY: ys, n: count, outX: &s.uX, outY: &s.uY)
    guard s.strokeLen >= 0.45 else { return [] }

    guard let startIdx = resolvePinnedKey(startChar, x: xs[0], y: ys[0]),
          let endIdx = resolvePinnedKey(endChar, x: xs[count - 1], y: ys[count - 1]) else {
      return []
    }

    Self.normalizeShape(inX: s.uX, inY: s.uY, outX: &s.uNormX, outY: &s.uNormY)
    s.corners = Self.extractTurningPoints(uX: s.uX, uY: s.uY)
    precomputeMinDists(s)

    var bestByWord: [String: ScoredCandidate] = [:]
    bestByWord.reserveCapacity(48)

    // Layer 1: Exact-pinned full word lexicon.
    scoreLayer1Words(
      startIdx: startIdx, endIdx: endIdx, s: s, preferJoin: preferJoin, bestByWord: &bestByWord
    )

    // Layer 2: Exact-pinned compositional Malayalam stem + sandhi suffix morphology.
    scoreLayer2Morphology(
      startIdx: startIdx, endIdx: endIdx, s: s, preferJoin: preferJoin, bestByWord: &bestByWord
    )

    // Layer 3A: Exact-pinned single whole-akshara subword chunks (for split gliding).
    scoreLayer3SingleChunks(
      startIdx: startIdx, endIdx: endIdx, s: s, preferJoin: preferJoin, bestByWord: &bestByWord
    )

    // Layer 3B: Exact-pinned curated 2-morpheme compounds (e.g. കൃഷ്ണകുമാർ, കൊട്ടാരക്കര).
    scoreLayer3TwoMorphemeCompounds(
      startIdx: startIdx, endIdx: endIdx, s: s, preferJoin: preferJoin, bestByWord: &bestByWord
    )

    guard !bestByWord.isEmpty else { return [] }
    let ranked = bestByWord.values.sorted {
      $0.score != $1.score ? $0.score < $1.score : $0.cand.word < $1.cand.word
    }
    let bestScore = ranked[0].score
    if bestScore > Self.maxTop1Score { return [] }

    var out: [Candidate] = []
    out.reserveCapacity(min(maxResults, ranked.count))
    for (i, sc) in ranked.enumerated() {
      if out.count >= maxResults { break }
      if i == 0 {
        out.append(sc.cand)
      } else if i < 3 {
        if sc.score <= Self.maxTop3Score && sc.score <= bestScore + 0.85 {
          out.append(sc.cand)
        }
      } else {
        if sc.score <= Self.maxTailScore && sc.score <= bestScore + Self.maxTailDelta {
          out.append(sc.cand)
        }
      }
    }
    return out
  }

  private func resolvePinnedKey(_ pinned: Character?, x: Float, y: Float) -> Int? {
    if let ch = pinned, let lower = ch.lowercased().first,
       let ascii = lower.asciiValue, ascii >= 97, ascii <= 122 {
      let idx = Int(ascii - 97)
      if idx != Self.qIdx && keyValid[idx] { return idx }
    }
    return nearestSingleKey(x: x, y: y, maxRadius: 2.5)
  }

  private func nearestSingleKey(x: Float, y: Float, maxRadius: Float) -> Int? {
    var best: Int? = nil
    var bestD = maxRadius
    for i in 0..<26 where keyValid[i] && i != Self.qIdx {
      let d = hypot(keyX[i] - x, keyY[i] - y)
      if d < bestD {
        bestD = d
        best = i
      }
    }
    return best
  }

  private func precomputeMinDists(_ s: Scratch) {
    for t in 0..<Self.resampleN {
      let ux = s.uX[t], uy = s.uY[t]
      for k in 0..<26 where keyValid[k] && k != Self.qIdx {
        let d = hypot(ux - keyX[k], uy - keyY[k])
        if d < s.minKeyDist[k] { s.minKeyDist[k] = d }
      }
    }
    s.cornerKeyDist = s.corners.map { (cx, cy) in
      var row = Array(repeating: Float(99), count: 26)
      for k in 0..<26 where keyValid[k] {
        row[k] = hypot(keyX[k] - cx, keyY[k] - cy)
      }
      return row
    }
  }

  private func scoreLayer1Words(
    startIdx: Int, endIdx: Int, s: Scratch, preferJoin: Bool,
    bestByWord: inout [String: ScoredCandidate]
  ) {
    let list = buckets[startIdx][endIdx]
    if list.isEmpty { return }
    for e in list {
      let geo = scoreKeyGeometry(e.key, s: s, minLenRatio: 0.45, maxLenRatio: 2.15)
      if !geo.isFinite { continue }
      let score = geo - 0.24 * (Float(e.rank) / 1000.0)
      Self.putBetter(
        &bestByWord,
        cand: Candidate(word: e.word, isSubword: false, boundSuffix: false, joinPrefix: false),
        score: score,
        preferJoin: preferJoin
      )
    }
  }

  private func scoreLayer2Morphology(
    startIdx: Int, endIdx: Int, s: Scratch, preferJoin: Bool,
    bestByWord: inout [String: ScoredCandidate]
  ) {
    let stems = stemsByStart[startIdx]
    let suffixes = suffixesByEnd[endIdx]
    if stems.isEmpty || suffixes.isEmpty { return }

    var combBuf: [Int] = []
    combBuf.reserveCapacity(Self.maxKeyLen)

    for st in stems {
      let stLen = st.key.count
      var stMiss: Float = 0
      var badCount = 0
      for k in 1..<stLen {
        let d = s.minKeyDist[st.key[k]]
        if d > 0.85 {
          stMiss += (d - 0.85)
          badCount += 1
        }
      }
      if stMiss > 1.80 || (stLen >= 4 && badCount > stLen / 2 + 1) { continue }

      let stLast = st.key[stLen - 1]
      for suf in suffixes where st.cls == suf.cls {
        combBuf.removeAll(keepingCapacity: true)
        combBuf.append(contentsOf: st.key)
        if stLast == suf.key[0] {
          if suf.key.count > 1 {
            combBuf.append(contentsOf: suf.key[1...])
          }
        } else {
          combBuf.append(contentsOf: suf.key)
        }
        let geo = scoreKeyGeometry(combBuf, s: s, minLenRatio: 0.50, maxLenRatio: 2.00)
        if geo > 1.35 { continue }
        let combRank = 0.65 * Float(st.rank) + 0.35 * Float(suf.rank)
        let score = geo - 0.18 * (combRank / 1000.0) + 0.04
        Self.putBetter(
          &bestByWord,
          cand: Candidate(
            word: st.mlBase + suf.mlSuffix, isSubword: false, boundSuffix: false, joinPrefix: false
          ),
          score: score,
          preferJoin: preferJoin
        )
      }
    }
  }

  private func scoreLayer3SingleChunks(
    startIdx: Int, endIdx: Int, s: Scratch, preferJoin: Bool,
    bestByWord: inout [String: ScoredCandidate]
  ) {
    let list = chunks[startIdx][endIdx]
    if list.isEmpty { return }
    for p in list {
      let geo = scoreKeyGeometry(p.key, s: s, minLenRatio: 0.52, maxLenRatio: 1.90)
      if geo > 1.15 { continue }
      let boundSuf = (p.flags & Self.flagBoundSuffix) != 0
      let joinPre = (p.flags & Self.flagJoinPrefix) != 0
      let baseOffset: Float = preferJoin ? -0.06 : (boundSuf ? 0.14 : (p.rank >= 900 ? 0.01 : 0.08))
      let ctxBonus: Float = (preferJoin && (boundSuf || joinPre)) ? -0.08 : 0.0
      let score = geo - 0.18 * (Float(p.rank) / 1000.0) + baseOffset + ctxBonus
      Self.putBetter(
        &bestByWord,
        cand: Candidate(word: p.ml, isSubword: true, boundSuffix: boundSuf, joinPrefix: joinPre),
        score: score,
        preferJoin: preferJoin
      )
    }
  }

  private func scoreLayer3TwoMorphemeCompounds(
    startIdx: Int, endIdx: Int, s: Scratch, preferJoin: Bool,
    bestByWord: inout [String: ScoredCandidate]
  ) {
    let lefts = compLeftByStart[startIdx]
    let rights = compRightByEnd[endIdx]
    if lefts.isEmpty || rights.isEmpty { return }

    var combBuf: [Int] = []
    combBuf.reserveCapacity(Self.maxKeyLen)

    for lp in lefts {
      let lLen = lp.key.count
      var lMiss: Float = 0
      for k in 1..<lLen {
        let d = s.minKeyDist[lp.key[k]]
        if d > 0.85 { lMiss += (d - 0.85) }
      }
      if lMiss > 1.60 { continue }

      let lLast = lp.key[lLen - 1]
      for rp in rights where lp.ml != rp.ml {
        combBuf.removeAll(keepingCapacity: true)
        combBuf.append(contentsOf: lp.key)
        if lLast == rp.key[0] {
          if rp.key.count > 1 {
            combBuf.append(contentsOf: rp.key[1...])
          }
        } else {
          combBuf.append(contentsOf: rp.key)
        }
        let geo = scoreKeyGeometry(combBuf, s: s, minLenRatio: 0.55, maxLenRatio: 1.85)
        if geo > 0.72 { continue }
        let combRank = 0.5 * Float(lp.rank) + 0.5 * Float(rp.rank)
        let score = geo - 0.16 * (combRank / 1000.0) + 0.06
        Self.putBetter(
          &bestByWord,
          cand: Candidate(word: lp.ml + rp.ml, isSubword: false, boundSuffix: false, joinPrefix: false),
          score: score,
          preferJoin: preferJoin
        )
      }
    }
  }

  private func scoreKeyGeometry(
    _ key: [Int], s: Scratch, minLenRatio: Float, maxLenRatio: Float
  ) -> Float {
    let kLen = key.count
    if kLen < 2 || kLen > Self.maxKeyLen { return .infinity }

    var tmplLen: Float = 0
    var vertexMiss: Float = 0
    var prevIdx = -1
    for k in 0..<kLen {
      let idx = key[k]
      if idx < 0 || idx >= 26 || !keyValid[idx] { return .infinity }
      s.rawKX[k] = keyX[idx]
      s.rawKY[k] = keyY[idx]
      if prevIdx >= 0 {
        tmplLen += keyPairDist[prevIdx][idx]
      }
      if k > 0 && k < kLen - 1 {
        let minD = s.minKeyDist[idx]
        if minD > 0.65 {
          vertexMiss += (minD - 0.65)
        }
      }
      prevIdx = idx
    }
    if tmplLen < s.strokeLen * minLenRatio || tmplLen > s.strokeLen * maxLenRatio {
      return .infinity
    }
    if kLen > 2 {
      vertexMiss = (vertexMiss / Float(kLen - 2)) * 0.85
      if vertexMiss > 1.25 { return .infinity }
    }

    var cornerMiss: Float = 0
    let cornerCount = s.cornerKeyDist.count
    if cornerCount > 0 {
      for ci in 0..<cornerCount {
        let cDists = s.cornerKeyDist[ci]
        var minD = Float.greatestFiniteMagnitude
        for k in 0..<kLen {
          let d = cDists[key[k]]
          if d < minD { minD = d }
        }
        if minD > 0.75 {
          cornerMiss += (minD - 0.75)
        }
      }
      cornerMiss = (cornerMiss / Float(cornerCount)) * 0.90
      if vertexMiss + cornerMiss > 1.45 { return .infinity }
    }

    _ = Self.resample(inX: s.rawKX, inY: s.rawKY, n: kLen, outX: &s.tX, outY: &s.tY)
    Self.normalizeShape(inX: s.tX, inY: s.tY, outX: &s.tNormX, outY: &s.tNormY)

    var locSum: Float = 0
    var shapeSum: Float = 0
    for p in 0..<Self.resampleN {
      let w: Float = (p == 0 || p == Self.resampleN - 1) ? 1.5 : 1.0
      locSum += w * hypot(s.uX[p] - s.tX[p], s.uY[p] - s.tY[p])
      shapeSum += hypot(s.uNormX[p] - s.tNormX[p], s.uNormY[p] - s.tNormY[p])
    }
    let locDist = locSum / Float(Self.resampleN + 1)
    let shapeDist = shapeSum / Float(Self.resampleN)
    let lenPen = 0.25 * abs(s.strokeLen - tmplLen) / max(1.0, s.strokeLen)
    return 0.62 * locDist + 0.38 * shapeDist + lenPen + vertexMiss + cornerMiss
  }

  private static func putBetter(
    _ map: inout [String: ScoredCandidate], cand: Candidate, score: Float, preferJoin: Bool
  ) {
    if let prev = map[cand.word] {
      if score < prev.score {
        let isSub = cand.isSubword && prev.cand.isSubword
        let keepJoin = (isSub || preferJoin) ? (cand.joinPrefix || prev.cand.joinPrefix) : cand.joinPrefix
        let merged = Candidate(
          word: cand.word,
          isSubword: isSub,
          boundSuffix: cand.boundSuffix || prev.cand.boundSuffix,
          joinPrefix: keepJoin
        )
        map[cand.word] = ScoredCandidate(cand: merged, score: score)
      } else if cand.boundSuffix || (preferJoin && cand.joinPrefix) {
        let merged = Candidate(
          word: prev.cand.word,
          isSubword: prev.cand.isSubword,
          boundSuffix: prev.cand.boundSuffix || cand.boundSuffix,
          joinPrefix: prev.cand.joinPrefix || (preferJoin && cand.joinPrefix)
        )
        map[cand.word] = ScoredCandidate(cand: merged, score: prev.score)
      }
    } else {
      map[cand.word] = ScoredCandidate(cand: cand, score: score)
    }
  }

  private static func extractTurningPoints(uX: [Float], uY: [Float]) -> [(Float, Float)] {
    var angles = Array(repeating: Float(0), count: resampleN)
    for i in 2..<(resampleN - 2) {
      let v1x = uX[i] - uX[i - 2], v1y = uY[i] - uY[i - 2]
      let v2x = uX[i + 2] - uX[i], v2y = uY[i + 2] - uY[i]
      let n1 = hypot(v1x, v1y), n2 = hypot(v2x, v2y)
      if n1 < 0.08 || n2 < 0.08 { continue }
      let cosV = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (n1 * n2)))
      angles[i] = acos(cosV)
    }
    var out: [(Float, Float)] = []
    out.reserveCapacity(12)
    let minAngle = Float(42.0 * Double.pi / 180.0)
    var lastIdx = -3
    for i in 2..<(resampleN - 2) where out.count < 12 {
      if angles[i] >= minAngle && angles[i] >= angles[i - 1] && angles[i] >= angles[i + 1]
          && (i - lastIdx) >= 2 {
        out.append((uX[i], uY[i]))
        lastIdx = i
      }
    }
    return out
  }

  private static func polylineLength(xs: [Float], ys: [Float], n: Int) -> Float {
    var len: Float = 0
    for i in 1..<n {
      len += hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1])
    }
    return len
  }

  private static func resample(
    inX: [Float], inY: [Float], n: Int, outX: inout [Float], outY: inout [Float]
  ) -> Float {
    let total = polylineLength(xs: inX, ys: inY, n: n)
    if total < 1e-4 {
      for i in 0..<resampleN {
        outX[i] = inX[0]
        outY[i] = inY[0]
      }
      return 0
    }
    let step = total / Float(resampleN - 1)
    outX[0] = inX[0]
    outY[0] = inY[0]
    var outIdx = 1
    var acc: Float = 0
    var prevX = inX[0]
    var prevY = inY[0]
    for i in 1..<n where outIdx < resampleN {
      let curX = inX[i]
      let curY = inY[i]
      var seg = hypot(curX - prevX, curY - prevY)
      while acc + seg >= step && outIdx < resampleN {
        let remain = step - acc
        let t = seg > 1e-6 ? (remain / seg) : 0
        let nx = prevX + t * (curX - prevX)
        let ny = prevY + t * (curY - prevY)
        outX[outIdx] = nx
        outY[outIdx] = ny
        outIdx += 1
        prevX = nx
        prevY = ny
        seg -= remain
        acc = 0
      }
      acc += seg
      prevX = curX
      prevY = curY
    }
    while outIdx < resampleN {
      outX[outIdx] = inX[n - 1]
      outY[outIdx] = inY[n - 1]
      outIdx += 1
    }
    return total
  }

  private static func normalizeShape(
    inX: [Float], inY: [Float], outX: inout [Float], outY: inout [Float]
  ) {
    var minX = Float.greatestFiniteMagnitude
    var maxX = -Float.greatestFiniteMagnitude
    var minY = Float.greatestFiniteMagnitude
    var maxY = -Float.greatestFiniteMagnitude
    var sumX: Float = 0
    var sumY: Float = 0
    for i in 0..<resampleN {
      let x = inX[i], y = inY[i]
      if x < minX { minX = x }
      if x > maxX { maxX = x }
      if y < minY { minY = y }
      if y > maxY { maxY = y }
      sumX += x
      sumY += y
    }
    let cx = sumX / Float(resampleN)
    let cy = sumY / Float(resampleN)
    let scale = max(0.5, max(maxX - minX, maxY - minY))
    for i in 0..<resampleN {
      outX[i] = (inX[i] - cx) / scale
      outY[i] = (inY[i] - cy) / scale
    }
  }
}
