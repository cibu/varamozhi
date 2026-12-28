import Foundation

/// 100% offline quantized Joint-Multigram Pair-LM WFST transliterator (`VMT1`) for converting
/// natural lowercase Manglish / Latin spellings to Malayalam.
///
/// Uses a columnar, prefix- and suffix-closed sorted n-gram trie with 8-bit quantized log
/// probabilities and backoff weights (in sixteenths of a nat, matching `VMG4`), decoded with
/// deterministic beam search and log-sum-exp marginalization across alternate alignments.
///
/// Large read-only node tables (`sym`, `probQ`, `boQ`) stay in zero-copy `mmap` slices backed by
/// `MappedFile` so iOS Keyboard Extension dirty heap RAM stays minimal.
final class Transliterator {
  private static let magic: Int32 = 0x31544D56 // "VMT1" little-endian
  private static let symBos = 1
  private static let symEos = 2
  private static let maxEnLen = 28
  private static let enBuckets = 26 + 676 + 17576
  private static let beamWindow16 = 144
  static let defaultBeam = 24
  private static let cacheSize = 96
  private static let pairCacheSize = 256
  private static let romanizeBeam = 16

  struct Hypothesis: Equatable {
    let text: String
    /// Marginal negative log-probability in sixteenths of a nat (lower is more likely).
    let cost16: Int
  }

  enum LoadError: Error {
    case invalidFormat(String)
  }

  private let mappedFile: MappedFile
  let order: Int
  let vocabSize: Int
  private let boZeroQ: Int
  private let enSym: [[UInt8]]
  private let mlSym: [[UInt16]]
  private let sym: [MappedUInt16Slice] // [1..<order], unsigned 0...1023
  private let probQ: [MappedUInt8Slice] // [0..<order], unsigned 0...255
  private let boQ: [MappedUInt8Slice] // [0..<(order - 1)], unsigned 0...255
  private let childStart: [[Int32]] // [0..<(order - 1)], prefix sums
  private let byEn: [[Int]] // bucket -> array of symbol IDs
  private let byMl: [UInt16: [Int]]

  private let cacheLock = NSLock()
  private var cacheMap: [String: [Hypothesis]] = [:]
  private var cacheOrder: [String] = []

  private let pairCacheLock = NSLock()
  private var pairCacheMap: [String: Int] = [:]
  private var pairCacheOrder: [String] = []

  private init(
    mappedFile: MappedFile,
    order: Int,
    vocabSize: Int,
    boZeroQ: Int,
    enSym: [[UInt8]],
    mlSym: [[UInt16]],
    sym: [MappedUInt16Slice],
    probQ: [MappedUInt8Slice],
    boQ: [MappedUInt8Slice],
    childStart: [[Int32]]
  ) {
    self.mappedFile = mappedFile
    self.order = order
    self.vocabSize = vocabSize
    self.boZeroQ = boZeroQ
    self.enSym = enSym
    self.mlSym = mlSym
    self.sym = sym
    self.probQ = probQ
    self.boQ = boQ
    self.childStart = childStart

    var mlMap: [UInt16: [Int]] = [:]
    for id in 3..<vocabSize {
      let c: UInt16 = mlSym[id].isEmpty ? 0 : mlSym[id][0]
      mlMap[c, default: []].append(id)
    }
    self.byMl = mlMap

    var buckets = [[Int]](repeating: [], count: Transliterator.enBuckets)
    for id in 3..<vocabSize {
      let b = Transliterator.bucketOf(enSym[id])
      if b >= 0 {
        buckets[b].append(id)
      }
    }
    self.byEn = buckets
  }

  convenience init(contentsOf url: URL) throws {
    let mapped = try MappedFile(contentsOf: url)
    try self.init(mappedFile: mapped)
  }

  convenience init(data: Data) throws {
    let mapped = MappedFile(data: data)
    try self.init(mappedFile: mapped)
  }

  private convenience init(mappedFile: MappedFile) throws {
    guard mappedFile.count >= 16 else {
      throw LoadError.invalidFormat("Truncated VMT1 header")
    }
    var cursor = BinaryCursor(file: mappedFile)
    let magic = try cursor.readI32()
    guard magic == Transliterator.magic else {
      throw LoadError.invalidFormat("Invalid VMT1 magic: 0x\(String(UInt32(bitPattern: magic), radix: 16))")
    }
    let version = Int(try cursor.readU16())
    guard version == 1 else {
      throw LoadError.invalidFormat("Unsupported VMT1 version: \(version)")
    }
    let order = Int(try cursor.readU16())
    let vocabSize = Int(try cursor.readU16())
    try cursor.skip(2) // flags
    let boZeroQ = Int(try cursor.readI16()) // signed int16
    try cursor.skip(2) // reserved
    guard order >= 2 && order <= 6 && vocabSize >= 4 && vocabSize <= 1024 else {
      throw LoadError.invalidFormat("Invalid VMT1 geometry: order=\(order) vocab=\(vocabSize)")
    }

    var enSym = [[UInt8]](repeating: [], count: vocabSize)
    var mlSym = [[UInt16]](repeating: [], count: vocabSize)
    for id in 0..<vocabSize {
      let el = Int(try cursor.readU8())
      if el > 0 {
        enSym[id] = try cursor.copyU8(count: el)
      }
      let mlLen = Int(try cursor.readU8())
      if mlLen > 0 {
        let mlBytes = try cursor.copyU8(count: mlLen)
        let s = String(decoding: mlBytes, as: UTF8.self)
        mlSym[id] = Array(s.utf16)
      }
    }

    var counts = [Int](repeating: 0, count: order)
    for k in 0..<order {
      counts[k] = Int(try cursor.readI32())
    }

    var sym = [MappedUInt16Slice](repeating: .empty, count: order)
    var probQ = [MappedUInt8Slice](repeating: .empty, count: order)
    var boQ = [MappedUInt8Slice](repeating: .empty, count: order - 1)
    var childStart = [[Int32]](repeating: [], count: order - 1)

    for k in 0..<order {
      let n = counts[k]
      if k > 0 {
        sym[k] = try cursor.sliceU16(count: n)
      }
      probQ[k] = try cursor.sliceU8(count: n)
      if k < order - 1 {
        boQ[k] = try cursor.sliceU8(count: n)
        let vlen = Int(try cursor.readI32())
        let vEnd = cursor.position + vlen
        guard vlen >= 0 && vEnd <= mappedFile.count else {
          throw LoadError.invalidFormat("Truncated VMT1 childCount stream at order \(k + 1)")
        }
        var cs = [Int32](repeating: 0, count: n + 1)
        var acc: Int32 = 0
        var pos = cursor.position
        for i in 0..<n {
          var v: Int32 = 0
          var shift: Int32 = 0
          while true {
            guard pos < vEnd else {
              throw LoadError.invalidFormat("Corrupt VMT1 childCount stream at order \(k + 1)")
            }
            let b = Int32(mappedFile.u8(at: pos))
            pos += 1
            v |= (b & 0x7F) << shift
            if (b & 0x80) == 0 {
              break
            }
            shift += 7
          }
          acc &+= v
          cs[i + 1] = acc
        }
        guard pos == vEnd else {
          throw LoadError.invalidFormat("Corrupt VMT1 childCount stream at order \(k + 1)")
        }
        cursor.position = pos
        childStart[k] = cs
      }
    }

    self.init(
      mappedFile: mappedFile,
      order: order,
      vocabSize: vocabSize,
      boZeroQ: boZeroQ,
      enSym: enSym,
      mlSym: mlSym,
      sym: sym,
      probQ: probQ,
      boQ: boQ,
      childStart: childStart
    )
  }

  static func load(url: URL) throws -> Transliterator {
    return try Transliterator(contentsOf: url)
  }

  static func load(data: Data) throws -> Transliterator {
    return try Transliterator(data: data)
  }

  static func load(mappedFile: MappedFile) throws -> Transliterator {
    return try Transliterator(mappedFile: mappedFile)
  }

  func nodeCount(_ orderIndex: Int) -> Int {
    return probQ[orderIndex].count
  }

  /// Transliterates lowercase ASCII `latin` into up to `maxResults` Malayalam hypotheses.
  func transliterate(_ latin: String, maxResults: Int) -> [Hypothesis] {
    return transliterate(latin, beam: Transliterator.defaultBeam, maxResults: maxResults)
  }

  /// Alias matching top-K callers.
  func transliterateTopK(
    _ latin: String,
    beam: Int = Transliterator.defaultBeam,
    maxResults: Int = 5
  ) -> [Hypothesis] {
    return transliterate(latin, beam: beam, maxResults: maxResults)
  }

  func transliterate(_ latin: String, beam: Int, maxResults: Int) -> [Hypothesis] {
    let latinUnits = Array(latin.utf16)
    let len = latinUnits.count
    if len == 0 || len > Transliterator.maxEnLen || maxResults <= 0 {
      return []
    }
    if beam == Transliterator.defaultBeam && maxResults <= 24 {
      cacheLock.lock()
      let hit = cacheGetLocked(latin)
      cacheLock.unlock()
      if let hit = hit {
        return hit.count <= maxResults ? hit : Array(hit[0..<maxResults])
      }
    }

    var eb = [Int](repeating: 0, count: len)
    for i in 0..<len {
      let c = latinUnits[i]
      if c < 97 || c > 122 {
        return []
      }
      eb[i] = Int(c - 97)
    }

    let histLen = order - 1
    var scratchC = [Int](repeating: 0, count: order)
    var bestDstCost = [Int](repeating: Int.max, count: len + 1)
    var beams = [[State]](repeating: [], count: len + 1)
    for i in 0...len {
      beams[i].reserveCapacity(beam * 2)
    }
    beams[0].append(State(cost16: 0, n0: Transliterator.symBos, n1: -1, n2: -1, n3: -1, n4: -1, ml: []))
    bestDstCost[0] = 0

    let stateLess: (State, State) -> Bool = { a, b in
      if a.cost16 != b.cost16 {
        return a.cost16 < b.cost16
      }
      let cmp = Transliterator.compareUtf16(a.ml, b.ml)
      if cmp != 0 {
        return cmp < 0
      }
      for k in 0..<histLen {
        let ak = a.node(k)
        let bk = b.node(k)
        if ak != bk {
          return ak < bk
        }
      }
      return false
    }

    var mlCnt: [[UInt16]: Int] = [:]
    mlCnt.reserveCapacity(beam * 2)

    for pos in 0..<len {
      if beams[pos].isEmpty {
        continue
      }
      var cur = beams[pos]
      cur.sort(by: stateLess)
      if cur.count > beam {
        var kept: [State] = []
        kept.reserveCapacity(beam)
        mlCnt.removeAll(keepingCapacity: true)
        for st in cur {
          let c = mlCnt[st.ml] ?? 0
          if c >= 2 {
            continue
          }
          mlCnt[st.ml] = c + 1
          kept.append(st)
          if kept.count >= beam {
            break
          }
        }
        cur = kept
      }

      let bestHere = cur[0].cost16
      let maxEl = min(3, len - pos)
      for st in cur {
        if st.cost16 > bestHere + Transliterator.beamWindow16 {
          break
        }
        for el in 1...maxEl {
          let cands = byEn[Transliterator.enIndex(el, eb, pos)]
          if cands.isEmpty {
            continue
          }
          let dstPos = pos + el
          let pruneWindow = dstPos < len
          var dstBest = bestDstCost[dstPos]
          for w in cands {
            let sc = stepState(st, w, &scratchC)
            let nextCost = st.cost16 + sc
            if pruneWindow && dstBest != Int.max && nextCost > dstBest + Transliterator.beamWindow16 {
              continue
            }
            if nextCost < dstBest {
              dstBest = nextCost
              bestDstCost[dstPos] = nextCost
            }
            var nextMl = st.ml
            if !mlSym[w].isEmpty {
              nextMl.append(contentsOf: mlSym[w])
            }
            beams[dstPos].append(
              State(
                cost16: nextCost,
                n0: scratchC[0],
                n1: histLen > 1 ? scratchC[1] : -1,
                n2: histLen > 2 ? scratchC[2] : -1,
                n3: histLen > 3 ? scratchC[3] : -1,
                n4: histLen > 4 ? scratchC[4] : -1,
                ml: nextMl
              )
            )
          }
        }
      }
      beams[pos] = []
    }

    let fin = beams[len]
    if fin.isEmpty {
      return []
    }
    var bestLogP: [[UInt16]: Double] = [:]
    bestLogP.reserveCapacity(fin.count * 2)
    for st in fin {
      if !Transliterator.isValidMlOutput(st.ml) {
        continue
      }
      let cEnd = st.cost16 + stepState(st, Transliterator.symEos, &scratchC)
      let lp = -Double(cEnd) / 16.0
      if let prev = bestLogP[st.ml] {
        bestLogP[st.ml] = Transliterator.logAdd(prev, lp)
      } else {
        bestLogP[st.ml] = lp
      }
    }
    if bestLogP.isEmpty {
      return []
    }

    var ranked: [(units: [UInt16], cost16: Int)] = []
    ranked.reserveCapacity(bestLogP.count)
    for (units, lp) in bestLogP {
      let q = Transliterator.javaRound(-lp * 16.0)
      ranked.append((units, q))
    }
    ranked.sort { a, b in
      if a.cost16 != b.cost16 {
        return a.cost16 < b.cost16
      }
      return Transliterator.compareUtf16(a.units, b.units) < 0
    }

    let storeLim = beam == Transliterator.defaultBeam ? max(24, maxResults) : maxResults
    let keepCount = min(ranked.count, storeLim)
    var trimmed: [Hypothesis] = []
    trimmed.reserveCapacity(keepCount)
    for i in 0..<keepCount {
      let item = ranked[i]
      let text = String(utf16CodeUnits: item.units, count: item.units.count)
      trimmed.append(Hypothesis(text: text, cost16: item.cost16))
    }
    if beam == Transliterator.defaultBeam && maxResults <= 24 {
      cacheLock.lock()
      cachePutLocked(latin, trimmed)
      cacheLock.unlock()
    }
    return trimmed.count <= maxResults ? trimmed : Array(trimmed[0..<maxResults])
  }

  /// Direct forced-alignment joint cost (`-log P(latin, ml) * 16`, marginalized across alignments)
  /// under the same VMT1 pair model, or `-1` if the pair cannot align.
  func pairCost16(_ latin: String, _ ml: String) -> Int {
    if latin.isEmpty || ml.isEmpty {
      return -1
    }
    let ck = latin + "\t" + ml
    pairCacheLock.lock()
    let hit = pairCacheGetLocked(ck)
    pairCacheLock.unlock()
    if let hit = hit {
      return hit
    }
    let v = pairCost16(latin, ml, beam: 8, glided: false)
    pairCacheLock.lock()
    pairCachePutLocked(ck, v)
    pairCacheLock.unlock()
    return v
  }

  /// The same for the keys of a glide, on which a doubled letter shows only once: `kolam` may
  /// be the spelling `kollam`, and then it is കൊല്ലം.
  func glidedCost16(_ keys: String, _ ml: String) -> Int {
    return pairCost16(keys, ml, beam: 6, glided: true)
  }

  /// How many keys from `at` on the letters take up when a doubled one takes one, or `-1`.
  private static func glidedLength(_ keys: [UInt16], _ at: Int, _ letters: [UInt8]) -> Int {
    var i = at
    for k in 0..<letters.count {
      let c = UInt16(letters[k])
      if i < keys.count && keys[i] == c {
        i += 1
      } else if i == 0 || keys[i - 1] != c {
        return -1
      }
    }
    return i - at
  }

  private func pairCost16(_ latin: String, _ ml: String, beam: Int, glided: Bool) -> Int {
    let latinUnits = Array(latin.utf16)
    let mlUnits = Array(ml.utf16)
    let n = mlUnits.count
    let m = latinUnits.count
    if m == 0 || n == 0 || m > Transliterator.maxEnLen || n > 36 {
      return -1
    }
    let histLen = order - 1
    var at = [[Int: [Int64: PairState]]](repeating: [:], count: n + 1)
    var initNodes = [Int](repeating: -1, count: histLen)
    initNodes[0] = Transliterator.symBos
    Transliterator.putPair(&at[0], 0, PairState(cost16: 0.0, nodes: initNodes))
    var scratchC = [Int](repeating: 0, count: order)
    var bestLogP = Double.nan
    let emptyIds: [Int] = []

    for j in 0...n {
      let row = at[j]
      if row.isEmpty {
        continue
      }
      for e in 0...m {
        guard let here = row[e] else {
          continue
        }
        var list = Array(here.values)
        if list.count > beam {
          list.sort { $0.cost16 < $1.cost16 }
          list = Array(list[0..<beam])
        }
        for st in list {
          if j == n && e == m {
            let z = st.cost16 + Double(step(st.nodes, Transliterator.symEos, &scratchC))
            let lp = -z / 16.0
            bestLogP = bestLogP.isNaN ? lp : Transliterator.logAdd(bestLogP, lp)
            continue
          }
          for pass in 0..<2 {
            let ids: [Int]
            if pass == 0 {
              ids = j < n ? (byMl[mlUnits[j]] ?? emptyIds) : emptyIds
            } else {
              ids = byMl[0] ?? emptyIds
            }
            for w in ids {
              let ms = mlSym[w]
              let es = enSym[w]
              if pass == 0 && !Transliterator.startsWithUtf16(mlUnits, ms, at: j) {
                continue
              }
              if es.isEmpty {
                continue
              }
              let keys: Int
              if glided {
                keys = Transliterator.glidedLength(latinUnits, e, es)
              } else {
                keys = Transliterator.startsWithAscii(latinUnits, es, at: e) ? es.count : -1
              }
              if keys < 0 || (keys == 0 && ms.isEmpty) {
                continue
              }
              let sc = step(st.nodes, w, &scratchC)
              let next = Array(scratchC[0..<histLen])
              Transliterator.putPair(
                &at[j + ms.count],
                e + keys,
                PairState(cost16: st.cost16 + Double(sc), nodes: next)
              )
            }
          }
        }
      }
      at[j] = [:]
    }
    return bestLogP.isNaN ? -1 : Transliterator.javaRound(-bestLogP * 16.0)
  }

  /// How people would most likely write a Malayalam word in English letters, or `nil`.
  func romanize(_ ml: String) -> String? {
    let mlUnits = Array(ml.utf16)
    let n = mlUnits.count
    if n == 0 || n > 40 {
      return nil
    }
    var at = [[Spelling]](repeating: [], count: n + 1)
    var start = [Int](repeating: -1, count: order - 1)
    start[0] = Transliterator.symBos
    at[0].append(Spelling(cost16: 0, nodes: start, letters: [], silent: 0))
    var scratch = [Int](repeating: 0, count: order)
    var best: Spelling? = nil

    for j in 0...n {
      Transliterator.keepCheapest(&at[j])
      // Letters with no sign of their own, such as the a in every bare consonant.
      for silent in 0..<2 {
        let before = at[j].count
        for i in 0..<before {
          if at[j][i].silent == silent {
            let s = at[j][i]
            extend(s, sign: 0, mlUnits: mlUnits, j: j, at: &at, scratch: &scratch)
          }
        }
        Transliterator.keepCheapest(&at[j])
      }
      let snapshot = at[j]
      for s in snapshot {
        if j < n {
          extend(s, sign: mlUnits[j], mlUnits: mlUnits, j: j, at: &at, scratch: &scratch)
        } else {
          let cost = s.cost16 + step(s.nodes, Transliterator.symEos, &scratch)
          if best == nil || cost < best!.cost16 {
            best = Spelling(cost16: cost, nodes: s.nodes, letters: s.letters, silent: 0)
          }
        }
      }
    }
    guard let found = best, !found.letters.isEmpty else {
      return nil
    }
    return String(decoding: found.letters, as: UTF8.self)
  }

  private static func keepCheapest(_ spellings: inout [Spelling]) {
    spellings.sort { a, b in
      if a.cost16 != b.cost16 {
        return a.cost16 < b.cost16
      }
      return compareAscii(a.letters, b.letters) < 0
    }
    if spellings.count > Transliterator.romanizeBeam {
      spellings.removeSubrange(Transliterator.romanizeBeam..<spellings.count)
    }
  }

  /// Adds every way to write the next sign, `sign`, or a letter without one when it is 0.
  private func extend(
    _ s: Spelling,
    sign: UInt16,
    mlUnits: [UInt16],
    j: Int,
    at: inout [[Spelling]],
    scratch: inout [Int]
  ) {
    guard let ids = byMl[sign] else {
      return
    }
    for w in ids {
      if Transliterator.startsWithUtf16(mlUnits, mlSym[w], at: j) {
        let cost = s.cost16 + step(s.nodes, w, &scratch)
        let nodes = Array(scratch[0..<(order - 1)])
        var letters = s.letters
        if !enSym[w].isEmpty {
          letters.append(contentsOf: enSym[w])
        }
        at[j + mlSym[w].count].append(
          Spelling(
            cost16: cost,
            nodes: nodes,
            letters: letters,
            silent: sign == 0 ? s.silent + 1 : 0
          )
        )
      }
    }
  }

  private struct Spelling {
    let cost16: Int
    let nodes: [Int]
    let letters: [UInt8]
    /// How many letters in a row have no sign of their own.
    let silent: Int
  }

  private static func putPair(_ row: inout [Int: [Int64: PairState]], _ e: Int, _ st: PairState) {
    var key: Int64 = 17
    for i in 0..<st.nodes.count {
      key = key &* 1_000_003 &+ Int64(st.nodes[i] + 2)
    }
    if let old = row[e]?[key] {
      let merged = -16.0 * logAdd(-old.cost16 / 16.0, -st.cost16 / 16.0)
      row[e]?[key] = PairState(cost16: merged, nodes: st.nodes)
    } else if row[e] != nil {
      row[e]?[key] = st
    } else {
      row[e] = [key: st]
    }
  }

  private struct PairState {
    let cost16: Double
    let nodes: [Int]
  }

  private func stepState(_ cur: State, _ w: Int, _ c: inout [Int]) -> Int {
    c[0] = w
    var maxMatch = 0
    for k in 1..<order {
      let parent = cur.node(k - 1)
      if c[k - 1] >= 0 && parent >= 0 {
        let found = findChild(k, parent, w)
        c[k] = found
        if found >= 0 {
          maxMatch = k
        }
      } else {
        c[k] = -1
      }
    }
    var cost = Int(probQ[maxMatch][c[maxMatch]])
    for j in maxMatch..<(order - 1) {
      let parent = cur.node(j)
      if parent >= 0 {
        cost += Int(boQ[j][parent]) - boZeroQ
      }
    }
    return cost
  }

  private func step(_ curNodes: [Int], _ w: Int, _ c: inout [Int]) -> Int {
    c[0] = w
    var maxMatch = 0
    for k in 1..<order {
      let parent = curNodes[k - 1]
      if c[k - 1] >= 0 && parent >= 0 {
        let found = findChild(k, parent, w)
        c[k] = found
        if found >= 0 {
          maxMatch = k
        }
      } else {
        c[k] = -1
      }
    }
    var cost = Int(probQ[maxMatch][c[maxMatch]])
    for j in maxMatch..<(order - 1) {
      let parent = curNodes[j]
      if parent >= 0 {
        cost += Int(boQ[j][parent]) - boZeroQ
      }
    }
    return cost
  }

  @inline(__always)
  private func findChild(_ k: Int, _ parent: Int, _ w: Int) -> Int {
    let cs = childStart[k - 1]
    var lo = Int(cs[parent])
    var hi = Int(cs[parent + 1])
    let arr = sym[k]
    while lo < hi {
      let mid = (lo + hi) >> 1
      let v = Int(arr[mid])
      if v < w {
        lo = mid + 1
      } else if v > w {
        hi = mid
      } else {
        return mid
      }
    }
    return -1
  }

  private static func bucketOf(_ s: [UInt8]) -> Int {
    let n = s.count
    if n < 1 || n > 3 {
      return -1
    }
    let a = Int(s[0]) - 97
    if n == 1 {
      return a
    }
    let b = Int(s[1]) - 97
    if n == 2 {
      return 26 + a * 26 + b
    }
    let c = Int(s[2]) - 97
    return 26 + 676 + (a * 26 + b) * 26 + c
  }

  @inline(__always)
  private static func enIndex(_ el: Int, _ eb: [Int], _ pos: Int) -> Int {
    if el == 1 {
      return eb[pos]
    }
    if el == 2 {
      return 26 + eb[pos] * 26 + eb[pos + 1]
    }
    return 26 + 676 + (eb[pos] * 26 + eb[pos + 1]) * 26 + eb[pos + 2]
  }

  @inline(__always)
  private static func isVowelSign(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4C) || c == 0x0D57
  }

  private static func isValidMlOutput(_ s: [UInt16]) -> Bool {
    let n = s.count
    if n == 0 {
      return false
    }
    var prev: UInt16 = 0
    for i in 0..<n {
      let c = s[i]
      if c < 0x0D00 || c > 0x0D7F {
        return false
      }
      if i == 0 {
        if c == 0x0D02 || c == 0x0D03 || c == 0x0D4D || isVowelSign(c) {
          return false
        }
      } else {
        if isVowelSign(c)
          && (isVowelSign(prev) || prev == 0x0D4D || prev == 0x0D02 || prev == 0x0D03)
        {
          return false
        }
        if c == 0x0D4D
          && (prev == 0x0D4D || isVowelSign(prev) || prev == 0x0D02 || prev == 0x0D03)
        {
          return false
        }
        if c >= 0x0D05 && c <= 0x0D14 && prev == 0x0D4D {
          return false
        }
      }
      prev = c
    }
    return true
  }

  @inline(__always)
  private static func logAdd(_ aIn: Double, _ bIn: Double) -> Double {
    var a = aIn
    var b = bIn
    if a < b {
      let t = a
      a = b
      b = t
    }
    let d = b - a
    return d < -35.0 ? a : a + log1p(exp(d))
  }

  @inline(__always)
  private static func javaRound(_ x: Double) -> Int {
    return Int((x + 0.5).rounded(.down))
  }

  @inline(__always)
  private static func compareUtf16(_ a: [UInt16], _ b: [UInt16]) -> Int {
    let n = min(a.count, b.count)
    for i in 0..<n {
      if a[i] != b[i] {
        return a[i] < b[i] ? -1 : 1
      }
    }
    if a.count == b.count { return 0 }
    return a.count < b.count ? -1 : 1
  }

  @inline(__always)
  private static func compareAscii(_ a: [UInt8], _ b: [UInt8]) -> Int {
    let n = min(a.count, b.count)
    for i in 0..<n {
      if a[i] != b[i] {
        return a[i] < b[i] ? -1 : 1
      }
    }
    if a.count == b.count { return 0 }
    return a.count < b.count ? -1 : 1
  }

  @inline(__always)
  private static func startsWithUtf16(_ hay: [UInt16], _ needle: [UInt16], at offset: Int) -> Bool {
    let m = needle.count
    if offset + m > hay.count {
      return false
    }
    for i in 0..<m {
      if hay[offset + i] != needle[i] {
        return false
      }
    }
    return true
  }

  @inline(__always)
  private static func startsWithAscii(_ hay: [UInt16], _ needle: [UInt8], at offset: Int) -> Bool {
    let m = needle.count
    if offset + m > hay.count {
      return false
    }
    for i in 0..<m {
      if hay[offset + i] != UInt16(needle[i]) {
        return false
      }
    }
    return true
  }

  private func cacheGetLocked(_ key: String) -> [Hypothesis]? {
    guard let val = cacheMap[key] else { return nil }
    if let idx = cacheOrder.firstIndex(of: key) {
      cacheOrder.remove(at: idx)
      cacheOrder.append(key)
    }
    return val
  }

  private func cachePutLocked(_ key: String, _ val: [Hypothesis]) {
    if cacheMap[key] != nil {
      if let idx = cacheOrder.firstIndex(of: key) {
        cacheOrder.remove(at: idx)
      }
    } else if cacheOrder.count >= Transliterator.cacheSize {
      let oldest = cacheOrder.removeFirst()
      cacheMap.removeValue(forKey: oldest)
    }
    cacheMap[key] = val
    cacheOrder.append(key)
  }

  private func pairCacheGetLocked(_ key: String) -> Int? {
    guard let val = pairCacheMap[key] else { return nil }
    if let idx = pairCacheOrder.firstIndex(of: key) {
      pairCacheOrder.remove(at: idx)
      pairCacheOrder.append(key)
    }
    return val
  }

  private func pairCachePutLocked(_ key: String, _ val: Int) {
    if pairCacheMap[key] != nil {
      if let idx = pairCacheOrder.firstIndex(of: key) {
        pairCacheOrder.remove(at: idx)
      }
    } else if pairCacheOrder.count >= Transliterator.pairCacheSize {
      let oldest = pairCacheOrder.removeFirst()
      pairCacheMap.removeValue(forKey: oldest)
    }
    pairCacheMap[key] = val
    pairCacheOrder.append(key)
  }

  private struct State {
    let cost16: Int
    let n0: Int
    let n1: Int
    let n2: Int
    let n3: Int
    let n4: Int
    let ml: [UInt16]

    @inline(__always)
    func node(_ idx: Int) -> Int {
      switch idx {
      case 0: return n0
      case 1: return n1
      case 2: return n2
      case 3: return n3
      case 4: return n4
      default: return -1
      }
    }
  }
}
