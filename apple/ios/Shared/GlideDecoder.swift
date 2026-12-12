import Foundation

/// Offline 3-layer SHARK² + Malayalam morphology + subword beam gesture (glide) decoder.
/// Exact Swift port of Android Varamozhi Keyboard v1.9.0 `GlideDecoder.java`.
///
/// All three layers strictly pin the exact touched start key (`startChar`) and exact lifted end
/// key (`endChar`) to eliminate neighbor-letter noise:
///   1. Layer 1 (`W`): 12,000+ everyday words, Kerala places, brands, and personal names.
///   2. Layer 2 (`S + X`): 3,000+ sandhi-ready stems composed with 230+ Malayalam suffixes.
///   3. Layer 3 (`P + B`): Stroke-aligned Malayalam akshara/morpheme subword beam search plus
///      pinned Latin-Mozhi bigram fallback for unseen names, brands, places, and novel compounds.
final class GlideDecoder {
  static let resampleN = 28
  private static let maxKeyLen = 28
  private static let flagInit = 1
  private static let flagCont = 2
  private static let flagFinal = 4

  private static let maxTop1Score: Float = 1.85
  private static let maxTop3Score: Float = 1.50
  private static let maxTailScore: Float = 1.38
  private static let maxTailDelta: Float = 0.72
  private static let qIdx = 16 // 'q' - 'a'

  struct Entry {
    let key: [Int]
    let word: String
    let rank: Int
  }

  struct Stem {
    let key: [Int]
    let mlBase: String
    let cls: UInt8
    let rank: Int
  }

  struct Suffix {
    let cls: UInt8
    let key: [Int]
    let mlSuffix: String
    let rank: Int
  }

  struct Piece {
    let key: [Int]
    let ml: String
    let flags: Int
    let rank: Int
    let lastCharIdx: Int
    let endsWithVirama: Bool
  }

  private struct BeamState {
    let curT: Int
    let lastCharIdx: Int
    let key: [Int]
    let ml: String
    let distSum: Float
    let charCount: Int
    let rankSum: Int
    let pieceCount: Int
    let beamScore: Float
  }

  private struct LatinState {
    let curT: Int
    let lastCharIdx: Int
    let key: [Int]
    let cost: Float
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
    var keyDist = Array(
      repeating: Array(repeating: Float(99), count: 26), count: GlideDecoder.resampleN
    )
    var minKeyDist = Array(repeating: Float.greatestFiniteMagnitude, count: 26)
    var cornerKeyDist: [[Float]] = []
    var nearAtT = Array(repeating: [-1, -1, -1, -1], count: GlideDecoder.resampleN)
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
  private var piecesByStart: [[Piece]] = Array(repeating: [], count: 26)
  private var piecesByStartEnd: [[[Piece]]] = Array(
    repeating: Array(repeating: [], count: 26), count: 26
  )
  private var bigram: [[Int]] = Array(repeating: Array(repeating: 25, count: 26), count: 26)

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
      case "B":
        guard let row = Int(parts[1]), row >= 0, row < 26 else { return }
        let vals = parts[2].split(separator: ",")
        for (c, v) in vals.enumerated() where c < 26 {
          if let iv = Int(v) { dec.bigram[row][c] = iv }
        }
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
    guard let indices = Self.parseKeyIndices(key), !indices.isEmpty else { return }
    let first = indices[0]
    let last = indices[indices.count - 1]
    let endsVirama = (ml.unicodeScalars.last?.value == 0x0D4D)
    let p = Piece(
      key: indices, ml: ml, flags: flags, rank: rank, lastCharIdx: last, endsWithVirama: endsVirama
    )
    piecesByStart[first].append(p)
    if (flags & Self.flagFinal) != 0 {
      piecesByStartEnd[first][last].append(p)
    }
    pieceCount += 1
  }

  func decode(
    xs: [Float], ys: [Float],
    startChar: Character? = nil, endChar: Character? = nil,
    fallbackEngine: VaramozhiCoreEngine?
  ) -> String? {
    decodeCandidates(
      xs: xs, ys: ys, startChar: startChar, endChar: endChar,
      fallbackEngine: fallbackEngine, maxResults: 1
    ).first
  }

  func decodeCandidates(
    xs: [Float], ys: [Float],
    startChar: Character? = nil, endChar: Character? = nil,
    fallbackEngine: VaramozhiCoreEngine?,
    maxResults: Int
  ) -> [String] {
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
    precomputeKeyDists(s)

    var bestByWord: [String: Float] = [:]
    bestByWord.reserveCapacity(64)

    // Layer 1: Exact-pinned word lexicon.
    scoreLayer1Words(startIdx: startIdx, endIdx: endIdx, s: s, bestByWord: &bestByWord)

    // Layer 2: Exact-pinned compositional Malayalam stem + sandhi suffix morphology.
    scoreLayer2Morphology(startIdx: startIdx, endIdx: endIdx, s: s, bestByWord: &bestByWord)

    // Layer 3A: Exact-pinned Malayalam akshara/morpheme subword beam decoder.
    let bestL12 = bestByWord.values.min() ?? Float.greatestFiniteMagnitude
    let runSubword = (maxResults > 1) || (bestL12 > 0.25)
    if runSubword && pieceCount > 0 {
      scoreLayer3SubwordBeam(
        startIdx: startIdx, endIdx: endIdx, s: s, bestL12: bestL12, bestByWord: &bestByWord
      )
    }

    // Layer 3B: Exact-pinned Latin-Mozhi bigram & corner fallback for exotic OOV words.
    let bestSoFar = bestByWord.values.min() ?? Float.greatestFiniteMagnitude
    if let eng = fallbackEngine, (bestSoFar > 0.28 || (maxResults > 1 && bestByWord.count < 3)) {
      scoreLayer3LatinFallback(
        startIdx: startIdx, endIdx: endIdx, s: s, engine: eng, bestByWord: &bestByWord
      )
    }

    guard !bestByWord.isEmpty else { return [] }
    let ranked = bestByWord.sorted { $0.value < $1.value }
    let bestScore = ranked[0].value
    if bestScore > Self.maxTop1Score { return [] }

    var out: [String] = []
    out.reserveCapacity(min(maxResults, ranked.count))
    for (i, pair) in ranked.enumerated() {
      if out.count >= maxResults { break }
      if i == 0 {
        out.append(pair.key)
      } else if i < 3 {
        if pair.value <= Self.maxTop3Score && pair.value <= bestScore + 1.05 {
          out.append(pair.key)
        }
      } else {
        if pair.value <= Self.maxTailScore && pair.value <= bestScore + Self.maxTailDelta {
          out.append(pair.key)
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

  private func scoreLayer1Words(
    startIdx: Int, endIdx: Int, s: Scratch, bestByWord: inout [String: Float]
  ) {
    let list = buckets[startIdx][endIdx]
    if list.isEmpty { return }
    for e in list {
      let geo = scoreKeyGeometry(e.key, s: s, minLenRatio: 0.44, maxLenRatio: 2.20)
      if !geo.isFinite { continue }
      let score = geo - 0.24 * (Float(e.rank) / 1000.0)
      Self.putBetter(&bestByWord, word: e.word, score: score)
    }
  }

  private func scoreLayer2Morphology(
    startIdx: Int, endIdx: Int, s: Scratch, bestByWord: inout [String: Float]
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
        if geo > 1.55 { continue }
        let combRank = 0.65 * Float(st.rank) + 0.35 * Float(suf.rank)
        let score = geo - 0.18 * (combRank / 1000.0) + 0.04
        Self.putBetter(&bestByWord, word: st.mlBase + suf.mlSuffix, score: score)
      }
    }
  }

  private func precomputeKeyDists(_ s: Scratch) {
    for t in 0..<Self.resampleN {
      let ux = s.uX[t], uy = s.uY[t]
      var d0: Float = 1.65, d1: Float = 1.65, d2: Float = 1.65, d3: Float = 1.65
      var n0 = -1, n1 = -1, n2 = -1, n3 = -1
      for k in 0..<26 {
        if !keyValid[k] || k == Self.qIdx {
          s.keyDist[t][k] = 99
          continue
        }
        let d = hypot(ux - keyX[k], uy - keyY[k])
        s.keyDist[t][k] = d
        if d < s.minKeyDist[k] { s.minKeyDist[k] = d }
        if d < d0 {
          d3 = d2; n3 = n2; d2 = d1; n2 = n1; d1 = d0; n1 = n0; d0 = d; n0 = k
        } else if d < d1 {
          d3 = d2; n3 = n2; d2 = d1; n2 = n1; d1 = d; n1 = k
        } else if d < d2 {
          d3 = d2; n3 = n2; d2 = d; n2 = k
        } else if d < d3 {
          d3 = d; n3 = k
        }
      }
      s.nearAtT[t] = [n0, n1, n2, n3]
    }
    s.cornerKeyDist = s.corners.map { (cx, cy) in
      var row = Array(repeating: Float(99), count: 26)
      for k in 0..<26 where keyValid[k] {
        row[k] = hypot(keyX[k] - cx, keyY[k] - cy)
      }
      return row
    }
  }

  private func scoreLayer3SubwordBeam(
    startIdx: Int, endIdx: Int, s: Scratch, bestL12: Float, bestByWord: inout [String: Float]
  ) {
    let tightL12 = bestL12 < 0.22
    let beamWidth = tightL12 ? 10 : 18
    let maxPieces = tightL12 ? 2 : 4
    let stepLen = max(0.05, s.strokeLen / Float(Self.resampleN - 1))
    let alignThresh = 1.45 + max(0, stepLen - 1.1) * 0.35

    let initPieces = piecesByStart[startIdx]
    if initPieces.isEmpty { return }

    var beam: [BeamState] = []
    beam.reserveCapacity(beamWidth * 2)
    var completed: [BeamState] = []
    completed.reserveCapacity(48)

    for p in initPieces {
      if (p.flags & Self.flagInit) == 0 { continue }
      if tightL12 && p.rank < 600 { continue }
      guard let aligned = alignPiece(p, prevT: 0, prevCharIdx: -1, s: s, stepLen: stepLen, alignThresh: alignThresh) else {
        continue
      }
      let bScore = (aligned.distSum / Float(max(1, aligned.chars)))
        + 0.85 * aligned.lenErr
        - 0.14 * (Float(p.rank) / 1000.0)
      let st = BeamState(
        curT: aligned.newT, lastCharIdx: p.lastCharIdx, key: p.key, ml: p.ml,
        distSum: aligned.distSum, charCount: aligned.chars, rankSum: p.rank, pieceCount: 1,
        beamScore: bScore
      )
      if (p.flags & Self.flagFinal) != 0 && p.lastCharIdx == endIdx
          && aligned.newT >= Self.resampleN - 3 && p.key.count >= 2 {
        completed.append(st)
      }
      if aligned.newT < Self.resampleN - 1 && !p.endsWithVirama {
        beam.append(st)
      }
    }
    beam = Self.pruneBeamBucketed(beam, limit: beamWidth)

    var candStarts = Array(repeating: false, count: 26)
    for step in 1..<maxPieces where !beam.isEmpty {
      var nextBeam: [BeamState] = []
      nextBeam.reserveCapacity(beamWidth * 3)
      for st in beam {
        for k in 0..<26 { candStarts[k] = false }
        for sk in 0..<26 where keyValid[sk] && sk != Self.qIdx {
          if sk == st.lastCharIdx {
            candStarts[sk] = true
            continue
          }
          let expT = Float(st.curT) + keyPairDist[st.lastCharIdx][sk] / stepLen
          if expT > Float(Self.resampleN) + 3.0 { continue }
          let lo = max(st.curT, Int(floor(expT - 2.6)))
          let hi = min(Self.resampleN - 1, Int(ceil(expT + 2.8)))
          if lo <= hi {
            for t in lo...hi where s.keyDist[t][sk] <= alignThresh {
              candStarts[sk] = true
              break
            }
          }
        }

        for sk in 0..<26 where candStarts[sk] {
          // 1) Direct closing pieces ending strictly on endIdx.
          let closing = piecesByStartEnd[sk][endIdx]
          for p in closing {
            if (p.flags & Self.flagCont) == 0 { continue }
            if tightL12 && p.rank < 600 { continue }
            if st.ml.hasSuffix(p.ml) { continue }
            guard let aligned = alignPiece(p, prevT: st.curT, prevCharIdx: st.lastCharIdx, s: s, stepLen: stepLen, alignThresh: alignThresh) else {
              continue
            }
            if aligned.newT >= Self.resampleN - 3 && aligned.newT > st.curT {
              let nKey = Self.joinDeduped(st.key, p.key)
              if nKey.count <= Self.maxKeyLen {
                let dSum = st.distSum + aligned.distSum
                let chars = st.charCount + aligned.chars
                let rSum = st.rankSum + p.rank
                let pCnt = st.pieceCount + 1
                let bScore = (dSum / Float(max(1, chars)))
                  + 0.85 * aligned.lenErr
                  - 0.14 * ((Float(rSum) / Float(pCnt)) / 1000.0)
                  + 0.08 * Float(pCnt - 1)
                completed.append(
                  BeamState(
                    curT: aligned.newT, lastCharIdx: endIdx, key: nKey, ml: st.ml + p.ml,
                    distSum: dSum, charCount: chars, rankSum: rSum, pieceCount: pCnt,
                    beamScore: bScore
                  )
                )
              }
            }
          }

          // 2) Extend intermediate beam if more pieces remain.
          if step + 1 < maxPieces {
            let ext = piecesByStart[sk]
            for p in ext {
              if (p.flags & Self.flagCont) == 0 || p.rank < 450 || p.endsWithVirama { continue }
              if p.key.count < 2 || st.ml.hasSuffix(p.ml) { continue }
              guard let aligned = alignPiece(p, prevT: st.curT, prevCharIdx: st.lastCharIdx, s: s, stepLen: stepLen, alignThresh: alignThresh) else {
                continue
              }
              if aligned.newT > st.curT && aligned.newT < Self.resampleN - 1 {
                let nKey = Self.joinDeduped(st.key, p.key)
                if nKey.count <= Self.maxKeyLen - 1 {
                  let dSum = st.distSum + aligned.distSum
                  let chars = st.charCount + aligned.chars
                  let rSum = st.rankSum + p.rank
                  let pCnt = st.pieceCount + 1
                  let bScore = (dSum / Float(max(1, chars)))
                    + 0.85 * aligned.lenErr
                    - 0.14 * ((Float(rSum) / Float(pCnt)) / 1000.0)
                    + 0.08 * Float(pCnt - 1)
                  nextBeam.append(
                    BeamState(
                      curT: aligned.newT, lastCharIdx: p.lastCharIdx, key: nKey, ml: st.ml + p.ml,
                      distSum: dSum, charCount: chars, rankSum: rSum, pieceCount: pCnt,
                      beamScore: bScore
                    )
                  )
                }
              }
            }
          }
        }
      }
      beam = Self.pruneBeamBucketed(nextBeam, limit: beamWidth)
    }

    if completed.isEmpty { return }
    let topCompleted = Self.pruneBeam(completed, limit: 40)
    let maxGeo: Float = tightL12 ? 0.36 : 1.40
    for st in topCompleted {
      if st.ml.unicodeScalars.count < 2 { continue }
      let geo = scoreKeyGeometry(st.key, s: s, minLenRatio: 0.58, maxLenRatio: 1.80)
      if geo > maxGeo { continue }
      let avgRank = Float(st.rankSum) / Float(st.pieceCount)
      let score = geo - 0.12 * (avgRank / 1000.0) + 0.08 + 0.075 * Float(st.pieceCount - 1)
      Self.putBetter(&bestByWord, word: st.ml, score: score)
    }
  }

  private func alignPiece(
    _ p: Piece, prevT: Int, prevCharIdx: Int, s: Scratch, stepLen: Float, alignThresh: Float
  ) -> (newT: Int, distSum: Float, chars: Int, lenErr: Float)? {
    let key = p.key
    let kLen = key.count
    var curT = prevT
    var lastK: Int
    let startPos: Int
    var distSum: Float = 0
    var matched = 0

    if prevCharIdx < 0 {
      lastK = key[0]
      let d0 = s.keyDist[0][lastK]
      if d0 > 1.65 { return nil }
      distSum = d0
      matched = 1
      startPos = 1
    } else {
      lastK = prevCharIdx
      startPos = (key[0] == prevCharIdx) ? 1 : 0
      if startPos >= kLen { return nil }
    }

    var pieceLen: Float = 0
    for j in startPos..<kLen {
      let cIdx = key[j]
      if !keyValid[cIdx] { return nil }
      let dKey = keyPairDist[lastK][cIdx]
      pieceLen += dKey
      let expT = Float(curT) + dKey / stepLen
      var lo = max(curT, Int(floor(expT - 2.6)))
      var hi = min(Self.resampleN - 1, Int(ceil(expT + 3.0)))
      if lo > hi { lo = curT; hi = Self.resampleN - 1 }
      var bestT = -1
      var bestObj = Float.greatestFiniteMagnitude
      var bestRawD = Float.greatestFiniteMagnitude
      for t in lo...hi {
        let rd = s.keyDist[t][cIdx]
        let obj = rd + 0.18 * abs(Float(t) - expT)
        if obj < bestObj {
          bestObj = obj
          bestRawD = rd
          bestT = t
        }
      }
      if bestT < 0 || bestRawD > alignThresh { return nil }
      distSum += bestRawD
      matched += 1
      curT = bestT
      lastK = cIdx
    }

    let spanLen = max(0.5, Float(curT - prevT) * stepLen)
    if pieceLen > 0.1 && (pieceLen < spanLen * 0.55 || pieceLen > spanLen * 1.75) {
      return nil
    }
    let lenErr = pieceLen > 0.1 ? abs(pieceLen - spanLen) / spanLen : 0
    return (curT, distSum, matched, lenErr)
  }

  private static func pruneBeamBucketed(_ states: [BeamState], limit: Int) -> [BeamState] {
    if states.isEmpty { return states }
    let sorted = states.sorted { $0.beamScore < $1.beamScore }
    let numBins = (resampleN + 3) / 4
    let perBinCap = max(2, (limit + numBins - 1) / numBins)
    var bins: [[BeamState]] = Array(repeating: [], count: numBins)
    var seen = Set<String>()
    seen.reserveCapacity(limit * 2)
    for st in sorted {
      let bin = min(numBins - 1, st.curT / 4)
      if bins[bin].count >= perBinCap { continue }
      let dedup = "\(st.ml)|\(st.curT / 2)"
      if seen.insert(dedup).inserted {
        bins[bin].append(st)
      }
    }
    var out: [BeamState] = []
    out.reserveCapacity(limit)
    for rank in 0..<perBinCap {
      if out.count >= limit { break }
      for b in stride(from: numBins - 1, through: 0, by: -1) {
        if out.count >= limit { break }
        if rank < bins[b].count {
          out.append(bins[b][rank])
        }
      }
    }
    return out
  }

  private static func pruneBeam(_ states: [BeamState], limit: Int) -> [BeamState] {
    if states.isEmpty { return states }
    let sorted = states.sorted { $0.beamScore < $1.beamScore }
    var out: [BeamState] = []
    out.reserveCapacity(min(limit, sorted.count))
    var seen = Set<String>()
    seen.reserveCapacity(limit * 2)
    for st in sorted {
      if out.count >= limit { break }
      let dedup = "\(st.ml)|\(st.curT / 2)"
      if seen.insert(dedup).inserted {
        out.append(st)
      }
    }
    return out
  }

  private func scoreLayer3LatinFallback(
    startIdx: Int, endIdx: Int, s: Scratch, engine: VaramozhiCoreEngine,
    bestByWord: inout [String: Float]
  ) {
    var latinCands: [[Int]] = []
    latinCands.reserveCapacity(6)

    // 1) Pinned corner-extracted path
    var cornerPath: [Int] = [startIdx]
    for (cx, cy) in s.corners {
      if let near = nearestSingleKey(x: cx, y: cy, maxRadius: 1.35), cornerPath.last != near {
        cornerPath.append(near)
      }
    }
    if cornerPath.last != endIdx { cornerPath.append(endIdx) }
    if cornerPath.count >= 2 { latinCands.append(cornerPath) }

    // 2) Compact Latin-bigram beam anchored strictly at startIdx -> endIdx
    let latBeamW = 8
    let stepLen = max(0.05, s.strokeLen / Float(Self.resampleN - 1))
    var beam: [LatinState] = [
      LatinState(curT: 0, lastCharIdx: startIdx, key: [startIdx], cost: s.keyDist[0][startIdx])
    ]
    var finished: [LatinState] = []

    for _ in 1...11 where !beam.isEmpty {
      var next: [LatinState] = []
      for st in beam {
        if endIdx != st.lastCharIdx {
          let dKey = keyPairDist[st.lastCharIdx][endIdx]
          let expT = Float(st.curT) + dKey / stepLen
          if expT >= Float(Self.resampleN) - 4.5 && expT <= Float(Self.resampleN) + 3.5 {
            let bgPen = Float(100 - bigram[st.lastCharIdx][endIdx]) / 180.0
            let nCost = st.cost + s.keyDist[Self.resampleN - 1][endIdx] + bgPen
            var k = st.key
            k.append(endIdx)
            finished.append(LatinState(curT: Self.resampleN - 1, lastCharIdx: endIdx, key: k, cost: nCost / Float(k.count)))
          }
        }
        if st.curT >= Self.resampleN - 2 { continue }
        let tProbeStart = st.curT + 1
        let tProbeEnd = min(Self.resampleN - 2, st.curT + 4)
        var seenK = Array(repeating: false, count: 26)
        for t in tProbeStart...tProbeEnd {
          let near = s.nearAtT[t]
          for ni in 0..<2 {
            let k = near[ni]
            if k < 0 || k == st.lastCharIdx || seenK[k] { continue }
            seenK[k] = true
            let dKey = keyPairDist[st.lastCharIdx][k]
            let expT = Float(st.curT) + dKey / stepLen
            let bestT = min(Self.resampleN - 2, max(st.curT + 1, Int(round(expT))))
            let rd = s.keyDist[bestT][k]
            if rd > 1.25 { continue }
            let bgPen = Float(100 - bigram[st.lastCharIdx][k]) / 180.0
            var nk = st.key
            nk.append(k)
            next.append(LatinState(curT: bestT, lastCharIdx: k, key: nk, cost: st.cost + rd + bgPen))
          }
        }
      }
      next.sort { ($0.cost / Float($0.key.count)) < ($1.cost / Float($1.key.count)) }
      beam = next.count > latBeamW ? Array(next.prefix(latBeamW)) : next
    }

    finished.sort { $0.cost < $1.cost }
    for st in finished {
      if latinCands.count >= 5 { break }
      if !latinCands.contains(st.key) { latinCands.append(st.key) }
    }

    for lat in latinCands {
      let geo = scoreKeyGeometry(lat, s: s, minLenRatio: 0.50, maxLenRatio: 2.00)
      if geo > 1.45 { continue }
      let str = String(lat.map { Character(UnicodeScalar(97 + $0)!) })
      let ml = engine.transliterateWord(str)
      if Self.isValidMalayalamOutput(ml) {
        Self.putBetter(&bestByWord, word: ml, score: geo + 0.24)
      }
    }
  }

  private static func isValidMalayalamOutput(_ ml: String) -> Bool {
    let scalars = ml.unicodeScalars
    guard let first = scalars.first, scalars.count >= 2, scalars.count <= 28 else { return false }
    let validStart = (first.value >= 0x0D05 && first.value <= 0x0D14)
      || (first.value >= 0x0D15 && first.value <= 0x0D3A)
    guard validStart else { return false }
    for (idx, sc) in scalars.enumerated() {
      let v = sc.value
      let ok = (v >= 0x0D02 && v <= 0x0D7F) || v == 0x200C || v == 0x200D
      if !ok { return false }
      if idx > 0 && v >= 0x0D05 && v <= 0x0D14 { return false }
    }
    return true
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
      if !keyValid[idx] { return .infinity }
      s.rawKX[k] = keyX[idx]
      s.rawKY[k] = keyY[idx]
      if prevIdx >= 0 { tmplLen += keyPairDist[prevIdx][idx] }
      if k > 0 && k < kLen - 1 {
        let minD = s.minKeyDist[idx]
        if minD > 0.65 { vertexMiss += (minD - 0.65) }
      }
      prevIdx = idx
    }
    if tmplLen < s.strokeLen * minLenRatio || tmplLen > s.strokeLen * maxLenRatio {
      return .infinity
    }
    if kLen > 2 {
      vertexMiss = (vertexMiss / Float(kLen - 2)) * 0.85
      if vertexMiss > 1.35 { return .infinity }
    }

    var cornerMiss: Float = 0
    if !s.cornerKeyDist.isEmpty {
      for cDists in s.cornerKeyDist {
        var minD = Float.greatestFiniteMagnitude
        for k in 0..<kLen {
          let d = cDists[key[k]]
          if d < minD { minD = d }
        }
        if minD > 0.75 { cornerMiss += (minD - 0.75) }
      }
      cornerMiss = (cornerMiss / Float(s.cornerKeyDist.count)) * 0.90
      if vertexMiss + cornerMiss > 1.65 { return .infinity }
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

  private static func joinDeduped(_ a: [Int], _ b: [Int]) -> [Int] {
    if a.isEmpty { return b }
    if b.isEmpty { return a }
    var out = a
    if a[a.count - 1] == b[0] {
      if b.count > 1 { out.append(contentsOf: b[1...]) }
    } else {
      out.append(contentsOf: b)
    }
    return out
  }

  private static func putBetter(_ map: inout [String: Float], word: String, score: Float) {
    if let prev = map[word] {
      if score < prev { map[word] = score }
    } else {
      map[word] = score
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
    let minAngle = Float(42.0 * Double.pi / 180.0)
    var out: [(Float, Float)] = []
    var lastIdx = -3
    for i in 2..<(resampleN - 2) where out.count < 12 {
      if angles[i] >= minAngle && angles[i] >= angles[i - 1] && angles[i] >= angles[i + 1] && (i - lastIdx) >= 2 {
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
      for i in 0..<resampleN { outX[i] = inX[0]; outY[i] = inY[0] }
      return 0
    }
    let step = total / Float(resampleN - 1)
    outX[0] = inX[0]
    outY[0] = inY[0]
    var outIdx = 1
    var acc: Float = 0
    var prevX = inX[0]
    var prevY = inY[0]
    for i in 1..<n {
      if outIdx >= resampleN { break }
      let curX = inX[i], curY = inY[i]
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
    var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
    var minY = Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
    var sumX: Float = 0, sumY: Float = 0
    for i in 0..<resampleN {
      let x = inX[i], y = inY[i]
      if x < minX { minX = x }; if x > maxX { maxX = x }
      if y < minY { minY = y }; if y > maxY { maxY = y }
      sumX += x; sumY += y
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
