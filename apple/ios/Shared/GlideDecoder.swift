import Foundation

/// Offline SHARK²-style dual-channel gesture (glide) word decoder for Malayalam Mozhi typing.
/// Exact Swift port of Android Varamozhi Keyboard v1.7.0 `GlideDecoder.java`.
final class GlideDecoder {
  static let resampleN = 24
  private static let startEndRadius: Float = 1.45
  private static let maxAcceptScore: Float = 1.48

  struct Entry {
    let key: [Int] // 0..25 ASCII offsets
    let word: String
    let rank: Int
  }

  private var keyX = Array(repeating: Float(0), count: 26)
  private var keyY = Array(repeating: Float(0), count: 26)
  private var keyValid = Array(repeating: false, count: 26)
  private var buckets: [[[Entry]]] = Array(
    repeating: Array(repeating: [], count: 26), count: 26
  )
  private(set) var entryCount = 0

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
  }

  func setKeyPosition(_ lowerAscii: Character, normX: Float, normY: Float) {
    guard let ascii = lowerAscii.asciiValue, ascii >= 97, ascii <= 122 else { return }
    let idx = Int(ascii - 97)
    keyX[idx] = normX
    keyY[idx] = normY
    keyValid[idx] = true
  }

  static func load(fromFile path: String) throws -> GlideDecoder {
    let content = try String(contentsOfFile: path, encoding: .utf8)
    return try load(fromString: content)
  }

  static func load(fromString content: String) throws -> GlideDecoder {
    let dec = GlideDecoder()
    var isFirst = true
    content.enumerateLines { line, stop in
      if isFirst {
        isFirst = false
        return
      }
      if line.isEmpty { return }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard parts.count >= 3, let rank = Int(parts[2]) else { return }
      dec.addEntry(key: String(parts[0]), word: String(parts[1]), rank: rank)
    }
    return dec
  }

  private func addEntry(key: String, word: String, rank: Int) {
    let bytes = Array(key.utf8)
    guard bytes.count >= 2 else { return }
    var indices: [Int] = []
    indices.reserveCapacity(bytes.count)
    for b in bytes {
      guard b >= 97 && b <= 122 else { return }
      indices.append(Int(b - 97))
    }
    buckets[indices[0]][indices[indices.count - 1]].append(
      Entry(key: indices, word: word, rank: rank)
    )
    entryCount += 1
  }

  func decode(xs: [Float], ys: [Float], fallbackEngine: VaramozhiCoreEngine?) -> String? {
    decodeCandidates(xs: xs, ys: ys, fallbackEngine: fallbackEngine, maxResults: 1).first
  }

  func decodeCandidates(
    xs: [Float], ys: [Float], fallbackEngine: VaramozhiCoreEngine?, maxResults: Int
  ) -> [String] {
    let count = min(xs.count, ys.count)
    guard count >= 2, maxResults > 0 else { return [] }

    var uX = Array(repeating: Float(0), count: Self.resampleN)
    var uY = Array(repeating: Float(0), count: Self.resampleN)
    let strokeLen = Self.resample(inX: xs, inY: ys, n: count, outX: &uX, outY: &uY)
    guard strokeLen >= 0.45 else { return [] }

    var uNormX = Array(repeating: Float(0), count: Self.resampleN)
    var uNormY = Array(repeating: Float(0), count: Self.resampleN)
    Self.normalizeShape(inX: uX, inY: uY, outX: &uNormX, outY: &uNormY)

    let corners = Self.extractTurningPoints(uX: uX, uY: uY)
    var bestByWord: [String: Float] = [:]
    bestByWord.reserveCapacity(64)

    scoreBuckets(
      startX: xs[0], startY: ys[0], endX: xs[count - 1], endY: ys[count - 1],
      uX: uX, uY: uY, uNormX: uNormX, uNormY: uNormY,
      strokeLen: strokeLen, corners: corners,
      maxNearKeys: 3, radius: Self.startEndRadius,
      minLenRatio: 0.40, maxLenRatio: 2.25, extraPenalty: 0,
      bestByWord: &bestByWord
    )

    if maxResults > 1 && bestByWord.count < maxResults {
      scoreBuckets(
        startX: xs[0], startY: ys[0], endX: xs[count - 1], endY: ys[count - 1],
        uX: uX, uY: uY, uNormX: uNormX, uNormY: uNormY,
        strokeLen: strokeLen, corners: corners,
        maxNearKeys: 5, radius: 2.35,
        minLenRatio: 0.28, maxLenRatio: 2.85, extraPenalty: 0.35,
        bestByWord: &bestByWord
      )
    }

    let ranked = bestByWord.sorted { $0.value < $1.value }

    var oovWord: String?
    if let eng = fallbackEngine {
      let extracted = extractCornerKeySequence(xs: xs, ys: ys, count: count, corners: corners)
      if extracted.count >= 2 {
        let ml = eng.transliterateWord(extracted)
        if !ml.isEmpty { oovWord = ml }
      }
    }

    var out: [String] = []
    out.reserveCapacity(min(maxResults, ranked.count + 1))
    let bestScore = ranked.first?.value ?? Float.greatestFiniteMagnitude
    let oovPresent = oovWord.map { bestByWord[$0] != nil } ?? false

    if let oov = oovWord, !oovPresent, bestScore > Self.maxAcceptScore {
      out.append(oov)
    }
    for (word, _) in ranked {
      if out.count >= maxResults { break }
      out.append(word)
    }
    if let oov = oovWord, !oovPresent, bestScore <= Self.maxAcceptScore, maxResults > 1 {
      if bestScore > 0.22 {
        let insertAt = min(2, out.count)
        out.insert(oov, at: insertAt)
        if out.count > maxResults { out.removeLast() }
      } else if out.count < maxResults {
        out.append(oov)
      }
    }
    return out
  }

  private func scoreBuckets(
    startX: Float, startY: Float, endX: Float, endY: Float,
    uX: [Float], uY: [Float], uNormX: [Float], uNormY: [Float],
    strokeLen: Float, corners: [(Float, Float)],
    maxNearKeys: Int, radius: Float,
    minLenRatio: Float, maxLenRatio: Float, extraPenalty: Float,
    bestByWord: inout [String: Float]
  ) {
    let startKeys = nearestKeys(x: startX, y: startY, maxCount: maxNearKeys, maxRadius: radius)
    let endKeys = nearestKeys(x: endX, y: endY, maxCount: maxNearKeys, maxRadius: radius)

    var tX = Array(repeating: Float(0), count: Self.resampleN)
    var tY = Array(repeating: Float(0), count: Self.resampleN)
    var tNormX = Array(repeating: Float(0), count: Self.resampleN)
    var tNormY = Array(repeating: Float(0), count: Self.resampleN)
    var rawKX = Array(repeating: Float(0), count: 20)
    var rawKY = Array(repeating: Float(0), count: 20)

    for sk in startKeys {
      for ek in endKeys {
        let list = buckets[sk][ek]
        if list.isEmpty { continue }
        for e in list {
          let kLen = e.key.count
          if kLen < 2 || kLen > 20 { continue }
          var ok = true
          for k in 0..<kLen {
            let idx = e.key[k]
            if !keyValid[idx] { ok = false; break }
            rawKX[k] = keyX[idx]
            rawKY[k] = keyY[idx]
          }
          if !ok { continue }
          let tmplLen = Self.polylineLength(xs: rawKX, ys: rawKY, n: kLen)
          if tmplLen < strokeLen * minLenRatio || tmplLen > strokeLen * maxLenRatio { continue }

          _ = Self.resample(inX: rawKX, inY: rawKY, n: kLen, outX: &tX, outY: &tY)
          Self.normalizeShape(inX: tX, inY: tY, outX: &tNormX, outY: &tNormY)

          var locSum: Float = 0
          var shapeSum: Float = 0
          for p in 0..<Self.resampleN {
            let w: Float = (p == 0 || p == Self.resampleN - 1) ? 1.5 : 1.0
            locSum += w * hypot(uX[p] - tX[p], uY[p] - tY[p])
            shapeSum += hypot(uNormX[p] - tNormX[p], uNormY[p] - tNormY[p])
          }
          let locDist = locSum / Float(Self.resampleN + 1)
          let shapeDist = shapeSum / Float(Self.resampleN)

          var vertexMiss: Float = 0
          if kLen > 2 {
            for k in 1..<(kLen - 1) {
              let kx = rawKX[k], ky = rawKY[k]
              var minD = Float.greatestFiniteMagnitude
              for p in 0..<Self.resampleN {
                let d = hypot(uX[p] - kx, uY[p] - ky)
                if d < minD { minD = d }
              }
              if minD > 0.65 { vertexMiss += (minD - 0.65) }
            }
            vertexMiss = (vertexMiss / Float(kLen - 2)) * 0.85
          }

          var cornerMiss: Float = 0
          if !corners.isEmpty {
            for (cx, cy) in corners {
              var minD = Float.greatestFiniteMagnitude
              for k in 0..<kLen {
                let d = hypot(rawKX[k] - cx, rawKY[k] - cy)
                if d < minD { minD = d }
              }
              if minD > 0.75 { cornerMiss += (minD - 0.75) }
            }
            cornerMiss = (cornerMiss / Float(corners.count)) * 0.90
          }

          let lenPen = 0.25 * abs(strokeLen - tmplLen) / max(1.0, strokeLen)
          let freqPrior = -0.22 * (Float(e.rank) / 1000.0)
          let score =
            0.62 * locDist + 0.38 * shapeDist + lenPen + vertexMiss + cornerMiss + freqPrior + extraPenalty
          if let prev = bestByWord[e.word] {
            if score < prev { bestByWord[e.word] = score }
          } else {
            bestByWord[e.word] = score
          }
        }
      }
    }
  }

  private func extractCornerKeySequence(
    xs: [Float], ys: [Float], count: Int, corners: [(Float, Float)]
  ) -> String {
    var out = ""
    func appendNearest(_ x: Float, _ y: Float) {
      if let idx = nearestKeys(x: x, y: y, maxCount: 1, maxRadius: 1.35).first {
        let ch = Character(UnicodeScalar(97 + idx)!)
        if out.last != ch { out.append(ch) }
      }
    }
    appendNearest(xs[0], ys[0])
    for (cx, cy) in corners { appendNearest(cx, cy) }
    appendNearest(xs[count - 1], ys[count - 1])
    return out
  }

  private func nearestKeys(x: Float, y: Float, maxCount: Int, maxRadius: Float) -> [Int] {
    let qIdx = Int(Character("q").asciiValue! - 97)
    var best: [(Int, Float)] = []
    best.reserveCapacity(maxCount + 1)
    for i in 0..<26 where keyValid[i] && i != qIdx {
      let d = hypot(keyX[i] - x, keyY[i] - y)
      if d > maxRadius { continue }
      best.append((i, d))
    }
    best.sort { $0.1 < $1.1 }
    return best.prefix(maxCount).map(\.0)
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
