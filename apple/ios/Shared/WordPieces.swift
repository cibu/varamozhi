import Foundation

/// Which pieces of words follow which: a language model of Malayalam over 4,096 pieces, such as
/// `▁കേരള` (`▁` begins a word) and `ത്തിൽ`. It knows how a sentence goes on, and also how
/// likely a word is that no list has.
///
/// A cost is a negative logarithm in sixteenths of a nat. The model looks two pieces back, and
/// falls back to one or none where it has not seen the three together. Pieces are numbered from 2
/// in sentences; 0 stands for what is before the first one.
///
/// Big n-gram tables (`pairs`, `triples`, costs, fallbacks) stay zero-copy inside the `mmap`'d
/// `MappedFile` to preserve iOS Keyboard Extension Jetsam headroom.
final class WordPieces {
  static let wordStart: UInt16 = 0x2581
  /// Stands for the pieces before the first one.
  static let nothing: Int = 0

  /// Zero-copy read-only view over `count` little-endian signed `Int64` values inside a `MappedFile`.
  struct MappedInt64Slice {
    let file: MappedFile?
    let byteOffset: Int
    let count: Int

    static let empty = MappedInt64Slice(file: nil, byteOffset: 0, count: 0)

    var isEmpty: Bool { count == 0 }

    @inline(__always)
    subscript(_ index: Int) -> Int64 {
      file!.i64LE(at: byteOffset + (index << 3))
    }
  }

  /// The text of piece `n + 2`.
  let text: [String]
  /// Pairs of pieces in order, the first in the upper 16 bits, ...
  let pairs: MappedInt32Slice
  let pairCost: MappedUInt8Slice
  /// ... with what it costs to fall back from three pieces to two after them.
  let pairFallback: MappedUInt8Slice
  /// Threes of pieces in order, 16 bits each.
  let triples: MappedInt64Slice
  let tripleCost: MappedUInt8Slice
  private let unigramCost: MappedUInt8Slice
  private let fallback: MappedUInt8Slice

  // The tree of letters by which a word is cut into pieces.
  private let cutCost: [UInt8]
  private let branches: [Int32] // of node n: branches[n] up to branches[n + 1]
  private let letter: [UInt8]
  private let child: [Int32]
  private let pieceAt: [Int32]

  private init(cursor b: inout BinaryCursor) throws {
    guard b.remaining >= 16,
      try b.readU8() == 0x53, // 'S'
      try b.readU8() == 0x57, // 'W'
      try b.readU8() == 0x4E, // 'N'
      try b.readU8() == 0x47  // 'G'
    else {
      throw BinaryCursor.ReadError.invalidFormat("Bad section of word pieces")
    }
    let numbers = Int(try b.readU16())
    let count = Int(try b.readU16())
    let pairCount = Int(try b.readI32())
    let tripleCount = Int(try b.readI32())
    guard pairCount >= 0, tripleCount >= 0 else {
      throw BinaryCursor.ReadError.invalidFormat("Negative word pieces n-gram count")
    }

    var textArr = [String]()
    textArr.reserveCapacity(count)
    var cutCostArr = [UInt8](repeating: 0, count: count)

    // Every piece is added to the tree as it is read; the branches of a node form a list.
    var room = max(16, count * 2)
    var first = [Int32](repeating: -1, count: room)
    var pieces = [Int32](repeating: -1, count: room)
    var degree = [Int32](repeating: 0, count: room)
    var next = [Int32](repeating: 0, count: room)
    var on = [UInt8](repeating: 0, count: room)
    var to = [Int32](repeating: 0, count: room)
    var nodes = 1
    var edges = 0
    var unitBuf = [UInt16]()
    unitBuf.reserveCapacity(64)

    for id in 0..<count {
      let len = Int(try b.readU8())
      var node = 0
      unitBuf.removeAll(keepingCapacity: true)
      for _ in 0..<len {
        let c = try b.readU16()
        unitBuf.append(c)
        let a = Self.letterOf(c)
        if a < 0 {
          continue
        }
        let ab = UInt8(a)
        var e = Int(first[node])
        while e >= 0 && on[e] != ab {
          e = Int(next[e])
        }
        if e < 0 {
          if nodes == room || edges == room {
            let more = room * 2
            pieces.append(contentsOf: repeatElement(-1, count: more - room))
            first.append(contentsOf: repeatElement(-1, count: more - room))
            degree.append(contentsOf: repeatElement(0, count: more - room))
            next.append(contentsOf: repeatElement(0, count: more - room))
            on.append(contentsOf: repeatElement(0, count: more - room))
            to.append(contentsOf: repeatElement(0, count: more - room))
            room = more
          }
          e = edges
          edges += 1
          on[e] = ab
          to[e] = Int32(nodes)
          nodes += 1
          next[e] = first[node]
          first[node] = Int32(e)
          degree[node] += 1
        }
        node = Int(to[e])
      }
      pieces[node] = Int32(id)
      textArr.append(String(utf16CodeUnits: unitBuf, count: unitBuf.count))
      cutCostArr[id] = try b.readU8()
    }

    var branchesArr = [Int32](repeating: 0, count: nodes + 1)
    var letterArr = [UInt8](repeating: 0, count: edges)
    var childArr = [Int32](repeating: 0, count: edges)
    for n in 0..<nodes {
      let start = Int(branchesArr[n])
      branchesArr[n + 1] = branchesArr[n] + degree[n]
      var end = start
      var e = Int(first[n])
      while e >= 0 {
        var at = end
        end += 1
        let edgeLetter = on[e]
        while at > start && letterArr[at - 1] > edgeLetter {
          letterArr[at] = letterArr[at - 1]
          childArr[at] = childArr[at - 1]
          at -= 1
        }
        letterArr[at] = edgeLetter
        childArr[at] = to[e]
        e = Int(next[e])
      }
    }

    self.text = textArr
    self.cutCost = cutCostArr
    self.branches = branchesArr
    self.letter = letterArr
    self.child = childArr
    self.pieceAt = Array(pieces[0..<nodes])
    self.unigramCost = try b.sliceU8(count: numbers)
    self.fallback = try b.sliceU8(count: numbers)
    self.pairs = try b.sliceI32(count: pairCount)
    self.pairCost = try b.sliceU8(count: pairCount)
    self.pairFallback = try b.sliceU8(count: pairCount)

    let tripleBytes = tripleCount * 8
    guard b.position + tripleBytes <= b.file.count else {
      throw BinaryCursor.ReadError.truncated("sliceI64(\(tripleCount)) at \(b.position)/\(b.file.count)")
    }
    if tripleCount == 0 {
      self.triples = .empty
    } else {
      self.triples = MappedInt64Slice(file: b.file, byteOffset: b.position, count: tripleCount)
      try b.skip(tripleBytes)
    }
    self.tripleCost = try b.sliceU8(count: tripleCount)
  }

  static func read(from cursor: inout BinaryCursor) throws -> WordPieces {
    try WordPieces(cursor: &cursor)
  }

  static func read(data: Data) throws -> WordPieces {
    let file = MappedFile(data: data)
    var cursor = BinaryCursor(file: file)
    return try WordPieces(cursor: &cursor)
  }

  @inline(__always)
  private static func letterOf(_ c: UInt16) -> Int {
    if c == wordStart {
      return 0
    }
    if c >= 0x0D00 && c < 0x0D80 {
      return Int(c - 0x0D00) + 1
    }
    return -1
  }

  /// Cuts a word into its likeliest pieces and writes them into `out` from `at` on, as far as
  /// there is room. Returns the place after the last one.
  func split(_ word: String, into out: inout [Int], at: Int) -> Int {
    split(Array(word.utf16), into: &out, at: at)
  }

  /// UTF-16 code-unit overload of `split(_:into:at:)`.
  func split(_ units: [UInt16], into out: inout [Int], at: Int) -> Int {
    let n = units.count + 1 // plus the sign for its beginning
    let inf = 1 << 28
    var best = [Int](repeating: inf, count: n + 1)
    var from = [Int](repeating: 0, count: n + 1)
    var piece = [Int](repeating: -1, count: n + 1)
    best[0] = 0
    for i in 0..<n {
      let base = best[i]
      if base == inf {
        continue
      }
      var node = 0
      var j = i
      while j < n && node >= 0 {
        let a = Self.letterOf(j == 0 ? Self.wordStart : units[j - 1])
        node = a < 0 ? -1 : follow(node, a: UInt8(a))
        let id = node < 0 ? -1 : Int(pieceAt[node])
        if id >= 0 {
          let cand = base + Int(cutCost[id])
          if cand < best[j + 1] {
            best[j + 1] = cand
            from[j + 1] = i
            piece[j + 1] = id
          }
        }
        j += 1
      }
    }
    var count = 0
    var i = n
    while i > 0 && piece[i] >= 0 {
      count += 1
      i = from[i]
    }
    let end = at + count
    var slot = end
    i = n
    while slot > at {
      slot -= 1
      if slot < out.count {
        out[slot] = piece[i] + 2
      }
      i = from[i]
    }
    return min(end, max(at, out.count))
  }

  @inline(__always)
  private func follow(_ node: Int, a: UInt8) -> Int {
    var lo = Int(branches[node])
    var hi = Int(branches[node + 1]) - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let here = letter[mid]
      if here == a {
        return Int(child[mid])
      } else if here < a {
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    return -1
  }

  /// What `count` pieces cost after the `before` ones.
  func cost(before: [Int], beforeCount: Int, pieces: [Int], count: Int) -> Int {
    if count <= 0 {
      return 0
    }
    var second = beforeCount >= 2 ? before[beforeCount - 2] : Self.nothing
    var last = beforeCount >= 1 ? before[beforeCount - 1] : Self.nothing
    var total = 0
    for i in 0..<count {
      total += trigramCost(second, last, pieces[i])
      second = last
      last = pieces[i]
    }
    return total
  }

  /// What the pieces of a word cost where nothing is known of the words before it.
  func cost(pieces: [Int], count: Int) -> Int {
    if count <= 0 {
      return 0
    }
    var total = Int(unigramCost[pieces[0]])
    if count >= 2 {
      total += bigramCost(pieces[0], pieces[1])
    }
    if count >= 3 {
      for i in 2..<count {
        total += trigramCost(pieces[i - 2], pieces[i - 1], pieces[i])
      }
    }
    return total
  }

  /// What a piece costs where nothing is known of those before it.
  @inline(__always)
  func costAlone(_ piece: Int) -> Int {
    Int(unigramCost[piece])
  }

  @inline(__always)
  private func trigramCost(_ second: Int, _ last: Int, _ piece: Int) -> Int {
    let key = (Int64(second) << 32) | (Int64(last) << 16) | Int64(piece & 0xFFFF)
    let three = findTriple(key)
    if three >= 0 {
      return Int(tripleCost[three])
    }
    let two = findPair(second, last)
    return (two >= 0 ? Int(pairFallback[two]) : 0) + bigramCost(last, piece)
  }

  @inline(__always)
  private func bigramCost(_ last: Int, _ piece: Int) -> Int {
    let two = findPair(last, piece)
    if two >= 0 {
      return Int(pairCost[two])
    }
    return Int(fallback[last]) + Int(unigramCost[piece])
  }

  /// The place of a pair in `pairs`, or `-1`.
  @inline(__always)
  func findPair(_ first: Int, _ second: Int) -> Int {
    let key = UInt32(truncatingIfNeeded: (first << 16) | (second & 0xFFFF))
    let at = placeOfPair(unsignedKey: key)
    return at < pairs.count && UInt32(bitPattern: pairs[at]) == key ? at : -1
  }

  @inline(__always)
  private func findTriple(_ key: Int64) -> Int {
    let at = placeOfTriple(key)
    return at < triples.count && triples[at] == key ? at : -1
  }

  /// Where the pairs begin that are not below `key` (unsigned 32-bit comparison, matching
  /// Java `Integer.compareUnsigned`).
  @inline(__always)
  func placeOfPair(_ key: Int32) -> Int {
    placeOfPair(unsignedKey: UInt32(bitPattern: key))
  }

  /// Unsigned 32-bit lower-bound search in `pairs`.
  @inline(__always)
  func placeOfPair(unsignedKey key: UInt32) -> Int {
    var lo = 0
    var hi = pairs.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if UInt32(bitPattern: pairs[mid]) < key {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }

  /// Where the threes begin that are not below `key`.
  @inline(__always)
  func placeOfTriple(_ key: Int64) -> Int {
    var lo = 0
    var hi = triples.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if triples[mid] < key {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }
}
