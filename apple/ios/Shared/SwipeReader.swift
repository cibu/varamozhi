import Foundation

/// A group of Malayalam letters and all the ways people spell it on a glide keyboard.
/// `Spellings.Group` conforms to this protocol so `SwipeReader` stays decoupled from `Spellings`.
protocol SwipeSpellingGroup {
  /// Letters `0...25` of each spelling, the commonest first; one may be empty.
  var keys: [[UInt8]] { get }
  /// How common each spelling is, relative to the commonest.
  var chance: [Float] { get }
  /// Bitmask of letters (`1 << key`) that each spelling requires.
  var needs: [Int] { get }
  /// The letter (`0...25`) that the commonest spelling ends on, or `-1`.
  var end: Int { get }
}

/// Reads a swipe the way a person watching the finger would: at every moment, is a letter being
/// meant, and which one? A small neural network trained on real phone swipes (`VSR1`,
/// `swipe_reader.bin`) answers that for any keyboard: it only sees how the finger moves, and says
/// where the meant letter lies relative to the finger. The key centres of the keyboard on screen
/// come in at the very last step.
///
/// All weights, scales, biases, kernels, and normalization parameters remain in zero-copy `mmap`
/// slices backed by `MappedFile` so dirty heap RAM stays minimal inside an iOS Keyboard Extension.
final class SwipeReader {
  private static let magic: Int32 = 0x31525356 // "VSR1"
  static let keys = 26
  /// Centres of the local map around the finger, in keys and rows.
  private static let map: [Float] = [-1.4, -0.7, 0.0, 0.7, 1.4]
  /// A letter the reader sees nowhere on the path rules out every word that has it.
  static let seen: Float = 2e-3
  /// Maximum number of letters in any spelling of a group (matches `Spellings.LONGEST`).
  static let maxGroupSpellingLength = 5

  enum LoadError: Error {
    case invalidFormat(String)
  }

  /// One matrix of the network: `inCount` rows of `outCount` int8 weights with per-input scales
  /// and a bias per output, backed directly by `mmap` slices.
  private struct Layer {
    let inCount: Int
    let outCount: Int
    let scale: MappedFloatSlice
    let q: MappedInt8Slice
    let bias: MappedFloatSlice

    /// `y[row] += bias + x[row] * weight` for `rows` rows.
    func addTo(_ x: [Float], rows: Int, into y: inout [Float]) {
      for r in 0..<rows {
        let yo = r * outCount
        for j in 0..<outCount {
          y[yo + j] += bias[j]
        }
        let xo = r * inCount
        var i = 0
        while i + 1 < inCount {
          let a = x[xo + i]
          let b = x[xo + i + 1]
          if a == 0 && b == 0 {
            i += 2
            continue // about half of a rectified layer
          }
          let sa = scale[i]
          let sb = scale[i + 1]
          let wa = i * outCount
          let wb = wa + outCount
          for j in 0..<outCount {
            y[yo + j] += a * (Float(q[wa + j]) * sa) + b * (Float(q[wb + j]) * sb)
          }
          i += 2
        }
        if i < inCount && x[xo + i] != 0 {
          let a = x[xo + i]
          let sa = scale[i]
          let wa = i * outCount
          for j in 0..<outCount {
            y[yo + j] += a * (Float(q[wa + j]) * sa)
          }
        }
      }
    }
  }

  /// Mixes each channel over time, then all channels at each moment; added to its input.
  private struct Block {
    let width: Int
    let step: Int
    let span: Int
    let kernel: MappedFloatSlice
    let gain: MappedFloatSlice
    let shift: MappedFloatSlice
    let widen: Layer
    let narrow: Layer

    func run(_ x: inout [Float], rows: Int) {
      var y = [Float](repeating: 0, count: rows * width)
      let halfSpan = span / 2
      for j in 0..<span {
        let move = (j - halfSpan) * step
        let ko = j * width
        let from = max(0, -move)
        let to = min(rows, rows - move)
        if from < to {
          for t in from..<to {
            let yo = t * width
            let xo = (t + move) * width
            for c in 0..<width {
              y[yo + c] += kernel[ko + c] * x[xo + c]
            }
          }
        }
      }
      SwipeReader.normalize(&y, rows: rows, width: width, gain: gain, shift: shift)
      var h = [Float](repeating: 0, count: rows * widen.outCount)
      widen.addTo(y, rows: rows, into: &h)
      for i in 0..<h.count {
        if h[i] < 0 {
          h[i] = 0
        }
      }
      narrow.addTo(h, rows: rows, into: &x)
    }
  }

  private static func normalize(
    _ y: inout [Float],
    rows: Int,
    width: Int,
    gain: MappedFloatSlice,
    shift: MappedFloatSlice
  ) {
    let invWidth = Float(width)
    for t in 0..<rows {
      let o = t * width
      var mean: Float = 0
      for c in 0..<width {
        mean += y[o + c]
      }
      mean /= invWidth
      var variance: Float = 0
      for c in 0..<width {
        let d = y[o + c] - mean
        variance += d * d
      }
      let s: Float = 1.0 / Float(Double(variance / invWidth + 1e-5).squareRoot())
      for c in 0..<width {
        y[o + c] = (y[o + c] - mean) * s * gain[c] + shift[c]
      }
    }
  }

  private let mappedFile: MappedFile
  private let features: Int
  private let first: Layer
  private let fine: [Block]
  private let pair: Layer
  private let coarse: [Block]
  private let lastGain: MappedFloatSlice
  private let lastShift: MappedFloatSlice
  private let head: Layer
  private let framesPerKey: Float
  private let framesPerMs: Float
  private let minFrames: Int
  private let maxFrames: Int

  convenience init(contentsOf url: URL) throws {
    let mapped = try MappedFile(contentsOf: url)
    try self.init(mappedFile: mapped)
  }

  convenience init(data: Data) throws {
    let mapped = MappedFile(data: data)
    try self.init(mappedFile: mapped)
  }

  private init(mappedFile: MappedFile) throws {
    var cursor = BinaryCursor(file: mappedFile)
    let magic = try cursor.readI32()
    guard magic == SwipeReader.magic else {
      throw LoadError.invalidFormat("not a swipe reader")
    }
    self.mappedFile = mappedFile
    self.features = Int(try cursor.readI32())
    let w1 = Int(try cursor.readI32())
    let e1 = Int(try cursor.readI32())
    let w2 = Int(try cursor.readI32())
    let e2 = Int(try cursor.readI32())
    let span = Int(try cursor.readI32())
    let out = Int(try cursor.readI32())
    let d1Len = Int(try cursor.readI32())
    let d2Len = Int(try cursor.readI32())
    var d1 = [Int](repeating: 0, count: d1Len)
    for i in 0..<d1Len {
      d1[i] = Int(try cursor.readI32())
    }
    var d2 = [Int](repeating: 0, count: d2Len)
    for i in 0..<d2Len {
      d2[i] = Int(try cursor.readI32())
    }
    self.framesPerKey = try cursor.readF32()
    self.framesPerMs = try cursor.readF32()
    self.minFrames = Int(try cursor.readI32())
    self.maxFrames = Int(try cursor.readI32())
    self.first = try SwipeReader.readLayer(&cursor, inCount: features, outCount: w1)
    self.fine = try SwipeReader.readBlocks(&cursor, width: w1, wide: e1, span: span, steps: d1)
    self.pair = try SwipeReader.readLayer(&cursor, inCount: 2 * w1, outCount: w2)
    self.coarse = try SwipeReader.readBlocks(&cursor, width: w2, wide: e2, span: span, steps: d2)
    self.lastGain = try cursor.sliceF32(count: w2)
    self.lastShift = try cursor.sliceF32(count: w2)
    self.head = try SwipeReader.readLayer(&cursor, inCount: w2, outCount: out)
  }

  static func load(url: URL) throws -> SwipeReader {
    return try SwipeReader(contentsOf: url)
  }

  static func load(data: Data) throws -> SwipeReader {
    return try SwipeReader(data: data)
  }

  static func load(mappedFile: MappedFile) throws -> SwipeReader {
    return try SwipeReader(mappedFile: mappedFile)
  }

  private static func readBlocks(
    _ cursor: inout BinaryCursor,
    width: Int,
    wide: Int,
    span: Int,
    steps: [Int]
  ) throws -> [Block] {
    var made: [Block] = []
    made.reserveCapacity(steps.count)
    for step in steps {
      let kernel = try cursor.sliceF32(count: span * width)
      let gain = try cursor.sliceF32(count: width)
      let shift = try cursor.sliceF32(count: width)
      let widen = try readLayer(&cursor, inCount: width, outCount: wide)
      let narrow = try readLayer(&cursor, inCount: wide, outCount: width)
      made.append(
        Block(
          width: width,
          step: step,
          span: span,
          kernel: kernel,
          gain: gain,
          shift: shift,
          widen: widen,
          narrow: narrow
        )
      )
    }
    return made
  }

  /// Weights are stored as signed bytes with one scale per input.
  private static func readLayer(
    _ cursor: inout BinaryCursor,
    inCount: Int,
    outCount: Int
  ) throws -> Layer {
    let scale = try cursor.sliceF32(count: inCount)
    let q = try cursor.sliceI8(count: inCount * outCount)
    let bias = try cursor.sliceF32(count: outCount)
    return Layer(inCount: inCount, outCount: outCount, scale: scale, q: q, bias: bias)
  }

  /// What the reader made of one stroke.
  final class Reading {
    /// Moments, about four to a letter.
    let steps: Int
    /// Chance that key `k` is meant at moment `t`, at `t * 26 + k`, over the likeliest thing.
    let letter: [Float]
    /// Chance that nothing is meant at moment `t`, over the likeliest thing.
    let none: [Float]
    /// What dividing by the likeliest thing left out, in nats.
    let left: Double
    /// The likeliest thing at each moment, which the other chances were divided by.
    let top: [Float]
    /// The best chance each key has anywhere.
    let peak: [Float]
    /// Chance that each key is the first letter, and the last.
    let opens: [Float]
    let closes: [Float]
    /// The plainest reading of the stroke: the likeliest letter of each moment.
    let plain: String
    /// Bitmask of keys (`1 << k`) that `cost` may use at all.
    let seen: Int

    private var cur = [Float](repeating: 0, count: 64)
    private var next = [Float](repeating: 0, count: 64)

    /// The chance of each key over time, for walking through many rows of keys at once.
    private var byKeyCache: [[Float]]?
    /// The stretch of moments at which each key has any chance worth following.
    private var firstSeen = [Int](repeating: 0, count: SwipeReader.keys)
    private var lastSeen = [Int](repeating: -1, count: SwipeReader.keys)

    /// What is this small a part of the least chance that matters does not matter itself.
    private static let tiny: Float = 0.01

    init(steps: Int, letter rawLetter: [Float], none rawNone: [Float]) {
      self.steps = steps
      var letter = rawLetter
      var none = rawNone
      var top = [Float](repeating: 0, count: steps)
      var peak = [Float](repeating: 0, count: SwipeReader.keys)
      var opens = [Float](repeating: 0, count: SwipeReader.keys)
      var closes = [Float](repeating: 0, count: SwipeReader.keys)

      var still: Float = 1.0
      var t = 0
      while t < steps && still > 1e-6 {
        let base = t * SwipeReader.keys
        for k in 0..<SwipeReader.keys {
          opens[k] += still * letter[base + k]
        }
        still *= none[t]
        t += 1
      }

      still = 1.0
      t = steps - 1
      while t >= 0 && still > 1e-6 {
        let base = t * SwipeReader.keys
        for k in 0..<SwipeReader.keys {
          closes[k] += still * letter[base + k]
        }
        still *= none[t]
        t -= 1
      }

      var letters: [UInt8] = []
      letters.reserveCapacity(steps)
      var before = -1
      var out = 0.0
      for stepIdx in 0..<steps {
        let base = stepIdx * SwipeReader.keys
        var best = -1
        var most = none[stepIdx]
        for k in 0..<SwipeReader.keys {
          let p = letter[base + k]
          if p > peak[k] {
            peak[k] = p
          }
          if p > most {
            most = p
            best = k
          }
        }
        top[stepIdx] = most
        if best >= 0 && best != before {
          letters.append(UInt8(97 + best))
        }
        before = best
        for k in 0..<SwipeReader.keys {
          letter[base + k] /= most
        }
        none[stepIdx] /= most
        out -= log(Double(most))
      }

      self.letter = letter
      self.none = none
      self.top = top
      self.peak = peak
      self.opens = opens
      self.closes = closes
      self.left = out
      self.plain = String(decoding: letters, as: UTF8.self)

      var mask = 0
      for k in 0..<SwipeReader.keys {
        if peak[k] >= SwipeReader.seen {
          mask |= 1 << k
        }
      }
      self.seen = mask
    }

    /// Chance that any letter is meant at moment `t`.
    @inline(__always)
    func meant(_ t: Int) -> Float {
      return 1.0 - none[t] * top[t]
    }

    /// Chance that key `k` is meant at moment `t`.
    @inline(__always)
    func chance(_ t: Int, _ k: Int) -> Float {
      return letter[t * SwipeReader.keys + k] * top[t]
    }

    /// How far two moments lean towards the same letters: 0 not at all, 1 fully.
    func agreement(_ t: Int, _ u: Int) -> Float {
      let a = max(1e-6, meant(t))
      let b = max(1e-6, meant(u))
      var same: Float = 0
      for k in 0..<SwipeReader.keys {
        same += min(chance(t, k) / a, chance(u, k) / b)
      }
      return same
    }

    /// True when every one of the keys is meant somewhere on the path.
    func sees(_ keys: [UInt8], _ off: Int, _ len: Int) -> Bool {
      let end = off + len
      for i in off..<end {
        if ((seen >> Int(keys[i])) & 1) == 0 {
          return false
        }
      }
      return true
    }

    func sees(_ keys: [UInt8]) -> Bool {
      return sees(keys, 0, keys.count)
    }

    @discardableResult
    fileprivate func ensureByKey() -> [[Float]] {
      if let cached = byKeyCache {
        return cached
      }
      var table = [[Float]](
        repeating: [Float](repeating: 0, count: steps),
        count: SwipeReader.keys
      )
      for k in 0..<SwipeReader.keys {
        firstSeen[k] = steps
        lastSeen[k] = -1
        for t in 0..<steps {
          let p = letter[t * SwipeReader.keys + k]
          table[k][t] = p
          if p > 1e-6 {
            if t < firstSeen[k] {
              firstSeen[k] = t
            }
            lastSeen[k] = t
          }
        }
      }
      byKeyCache = table
      return table
    }

    /// Nats for a chance found by a `Follower` or `join`.
    @inline(__always)
    func costOf(_ chance: Double) -> Float {
      return chance > 0 ? Float(left - log(chance)) : Float.greatestFiniteMagnitude
    }

    /// The least chance that still costs no more than `worst` nats.
    @inline(__always)
    func chanceAt(_ worst: Float) -> Float {
      return Float(exp(max(-85.0, left - Double(worst))))
    }

    /// Chances over time: `at[t]` is the chance that something is done within the first `t`
    /// moments. Only the stretch `from...to` is worth looking at; elsewhere it is 0.
    final class Row {
      var at: [Float]
      var from: Int = 0
      var to: Int = -1

      init(steps: Int) {
        self.at = [Float](repeating: 0, count: steps + 1)
      }

      fileprivate func clear() {
        if from <= to {
          for t in from...to {
            at[t] = 0
          }
        }
        from = at.count
        to = -1
      }

      fileprivate func add(_ other: Row, share: Float) {
        if other.from <= other.to {
          for t in other.from...other.to {
            at[t] += share * other.at[t]
          }
        }
        from = min(from, other.from)
        to = max(to, other.to)
      }

      /// The chance that it is done by the end of the stroke, and nothing more was meant.
      @inline(__always)
      func atEnd() -> Float {
        return at[at.count - 1]
      }

      func most() -> Float {
        var best: Float = 0
        if from <= to {
          for t in from...to {
            if at[t] > best {
              best = at[t]
            }
          }
        }
        return best
      }
    }

    fileprivate func nothingRead() -> Row {
      let row = Row(steps: steps)
      var p: Float = 1.0
      row.at[0] = p
      var t = 0
      while t < steps && p > 1e-30 {
        p *= none[t]
        row.at[t + 1] = p
        row.to = t + 1
        t += 1
      }
      return row
    }

    /// One more letter after what `before` has read.
    /// - Parameters:
    ///   - tiny: smaller chances are let go.
    /// - Returns: the chance that the letter is begun; nothing that goes on from here is likelier.
    fileprivate func readKey(_ before: Row, key: Int, into now: Row, tiny: Float) -> Float {
      now.clear()
      let byKey = ensureByKey()
      let p = byKey[key]
      let until = min(before.to, lastSeen[key]) // the last moment at which it may begin
      var held: Float = 0 // chance of being on the letter
      var past: Float = 0 // ... and of having left it
      var sum: Float = 0
      let start = max(before.from, firstSeen[key])
      if start < steps {
        for t in start..<steps {
          let entered: Float = t <= until ? before.at[t] * p[t] : 0
          past = (past + held) * none[t]
          held = held * p[t] + entered
          let now1 = held + past
          if now1 <= tiny {
            if t >= until {
              break
            }
            held = 0
            past = 0
            continue
          }
          sum += entered
          if now.to < 0 {
            now.from = t + 1
          }
          now.at[t + 1] = now1
          now.to = t + 1
        }
      }
      return sum
    }

    /// Follows a row of keys letter by letter. Rows with the same beginning share its work, so a
    /// whole word list in dictionary order takes one walk.
    final class Follower {
      private let reading: Reading
      private var done: [Row?]

      init(reading: Reading, longest: Int) {
        self.reading = reading
        self.done = [Row?](repeating: nil, count: longest + 1)
        self.done[0] = reading.nothingRead()
        reading.ensureByKey()
      }

      /// Makes `key` letter number `d` (from 1) after the letters before it, and gives the chance
      /// that this letter is ever begun: no longer row can be likelier than that.
      @discardableResult
      func set(_ d: Int, _ key: Int, _ floor: Float) -> Float {
        if done[d] == nil {
          done[d] = Row(steps: reading.steps)
        }
        return reading.readKey(done[d - 1]!, key: key, into: done[d]!, tiny: floor * Reading.tiny)
      }

      /// The chance of having read exactly the first `d` letters.
      func after(_ d: Int) -> Row {
        return done[d]!
      }
    }

    func makeFollower(longest: Int) -> Follower {
      return Follower(reading: self, longest: longest)
    }

    /// Follows a word group by group, each group in all the ways that people spell it at once: the
    /// chances of the spellings are added up. As with `Follower`, words that begin alike share
    /// the work.
    final class GroupFollower {
      private let reading: Reading
      private var done: [Row?]
      /// No word that goes on from the first `d` groups can be likelier than this.
      private var most: [Float]
      /// What was read after each letter of one spelling, and the chance that it was begun.
      private var part: [Row]
      private var begun: [Float]

      init(reading: Reading, longest: Int) {
        self.reading = reading
        self.done = [Row?](repeating: nil, count: longest + 1)
        self.most = [Float](repeating: 0, count: longest + 1)
        self.done[0] = reading.nothingRead()
        self.most[0] = 1.0
        var parts: [Row] = []
        parts.reserveCapacity(SwipeReader.maxGroupSpellingLength)
        for _ in 0..<SwipeReader.maxGroupSpellingLength {
          parts.append(Row(steps: reading.steps))
        }
        self.part = parts
        self.begun = [Float](repeating: 0, count: SwipeReader.maxGroupSpellingLength)
        reading.ensureByKey()
      }

      /// Makes `group` number `d` (from 1) after the groups before it, and gives the chance that
      /// no longer word with this beginning can exceed.
      ///
      /// - Parameters:
      ///   - last: the letter that the group before usually ends on, or `-1`: the same letter at
      ///     the beginning of this one is not seen again.
      ///   - floor: the least chance that matters.
      @discardableResult
      func set<G: SwipeSpellingGroup>(_ d: Int, _ group: G, _ last: Int, _ floor: Float) -> Float {
        if done[d] == nil {
          done[d] = Row(steps: reading.steps)
        }
        let before = done[d - 1]!
        let now = done[d]!
        now.clear()
        var bound: Float = 0
        var have: [UInt8]? = nil // the spelling whose letters are in part
        let groupKeys = group.keys
        let groupChance = group.chance
        let groupNeeds = group.needs
        let seenMask = reading.seen

        for i in 0..<groupKeys.count {
          let share = groupChance[i]
          if share * most[d - 1] < floor {
            break // and those behind it are rarer still
          }
          if (groupNeeds[i] & ~seenMask) != 0 {
            continue
          }
          let keys = groupKeys[i]
          if keys.count > part.count {
            while part.count < keys.count {
              part.append(Row(steps: reading.steps))
              begun.append(0)
            }
          }
          let from = (!keys.isEmpty && Int(keys[0]) == last) ? 1 : 0
          var at = from
          if let prevHave = have, from == 0 {
            while at < prevHave.count && at < keys.count && prevHave[at] == keys[at] {
              at += 1 // d is done when dh comes
            }
          }
          if at < keys.count {
            for k in at..<keys.count {
              let prevRow = k > from ? part[k - 1] : before
              begun[k] = reading.readKey(prevRow, key: Int(keys[k]), into: part[k], tiny: floor * Reading.tiny)
            }
          }
          let written = keys.count > from
          let chance = share * (written ? begun[keys.count - 1] : most[d - 1])
          if chance > floor * Reading.tiny {
            now.add(written ? part[keys.count - 1] : before, share: share)
            bound += chance
          }
          have = from == 0 ? keys : nil
        }
        most[d] = bound
        return bound
      }

      /// The chance of having read exactly the first `d` groups.
      func after(_ d: Int) -> Row {
        return done[d]!
      }
    }

    func groupFollower(longest: Int) -> GroupFollower {
      return GroupFollower(reading: self, longest: longest)
    }

    /// The letters that this stroke most likely spells a word with, in one of two ways.
    func spell<G: SwipeSpellingGroup>(_ oneWay: [G], _ otherWay: [G]) -> [UInt8] {
      ensureByKey()
      let one = Ahead(reading: self, word: oneWay)
      let other = Ahead(reading: self, word: otherWay)
      let start = nothingRead()
      return one.chance(before: start, from: 0) >= other.chance(before: start, from: 0)
        ? one.letters()
        : other.letters()
    }

    /// What is still to be read of a word after each of its groups.
    private final class Ahead<G: SwipeSpellingGroup> {
      private let reading: Reading
      private let word: [G]
      /// `begin[i][t]`: a letter begins at moment `t`, and the groups from `i` on are read.
      private var begin: [[Float]]
      /// None of the groups from `i` on is written at all.
      private var unwritten: [Float]

      init(reading: Reading, word: [G]) {
        self.reading = reading
        self.word = word
        let n = word.count
        let steps = reading.steps
        self.begin = [[Float]](repeating: [Float](repeating: 0, count: steps), count: n + 1)
        self.unwritten = [Float](repeating: 0, count: n + 1)
        self.unwritten[n] = 1.0
        var i = n - 1
        while i >= 0 {
          let groupKeys = word[i].keys
          let groupChance = word[i].chance
          for j in 0..<groupKeys.count {
            let share = groupChance[j]
            if groupKeys[j].isEmpty {
              unwritten[i] += share * unwritten[i + 1]
            }
            let b = reading.beginning(groupKeys[j], behind: begin[i + 1], unwritten: unwritten[i + 1])
            for t in 0..<steps {
              begin[i][t] += share * b[t]
            }
          }
          i -= 1
        }
      }

      /// Chance of the groups from `i` on after what has been read.
      func chance(before: Row, from i: Int) -> Float {
        return chance(before: before, begin: begin[i], unwritten: unwritten[i])
      }

      private func chance(before: Row, begin: [Float], unwritten: Float) -> Float {
        var sum = unwritten * before.atEnd()
        let end = min(before.to, reading.steps - 1)
        if before.from <= end {
          for t in before.from...end {
            sum += before.at[t] * begin[t]
          }
        }
        return sum
      }

      /// Takes the likeliest spelling of each group, one after another.
      func letters() -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(word.count * SwipeReader.maxGroupSpellingLength)
        var before = reading.nothingRead()
        for i in 0..<word.count {
          let groupKeys = word[i].keys
          let groupChance = word[i].chance
          var best = -1
          var most: Float = -1.0
          for j in 0..<groupKeys.count {
            let keys = groupKeys[j]
            let b = reading.beginning(keys, behind: begin[i + 1], unwritten: unwritten[i + 1])
            let ch = groupChance[j] * chance(
              before: before,
              begin: b,
              unwritten: keys.isEmpty ? unwritten[i + 1] : 0.0
            )
            if ch > most {
              most = ch
              best = j
            }
          }
          if best >= 0 {
            for key in groupKeys[best] {
              if out.isEmpty || out[out.count - 1] != key {
                out.append(key)
                let now = Row(steps: reading.steps)
                _ = reading.readKey(before, key: Int(key), into: now, tiny: 0.0)
                before = now
              }
            }
          }
        }
        return out
      }
    }

    /// Chance, for each moment, that these letters begin there and what is behind them is read too.
    fileprivate func beginning(_ keys: [UInt8], behind: [Float], unwritten: Float) -> [Float] {
      let byKey = ensureByKey()
      var next = behind
      var rest = unwritten
      var i = keys.count - 1
      while i >= 0 {
        let p = byKey[Int(keys[i])]
        var mine = [Float](repeating: 0, count: steps)
        var held = rest
        var paused = rest
        var t = steps - 1
        while t >= 0 {
          let enter = p[t] * held
          mine[t] = enter
          paused = none[t] * paused + next[t]
          held = enter + paused
          t -= 1
        }
        next = mine
        rest = 0
        i -= 1
      }
      return next
    }

    /// What is left of the stroke read as a fixed row of keys: an ending.
    final class Tail {
      /// Chance of reading every key from moment `t` to the end, the first one begun at `t`.
      var begin: [Float]
      /// The same without the first key.
      var rest: [Float]
      let single: Bool
      /// The least this ending can add to what comes before it, in sixteenths of a nat.
      var cost16: Int = 0
      var restCost16: Int = 0

      init(steps: Int, single: Bool) {
        self.begin = [Float](repeating: 0, count: steps)
        self.rest = [Float](repeating: 0, count: steps)
        self.single = single
      }
    }

    func tail(_ keys: [UInt8]) -> Tail {
      let byKey = ensureByKey()
      let n = keys.count
      let made = Tail(steps: steps, single: n == 1)
      var next: [Float]? = nil
      var j = n - 1
      while j >= 0 {
        let p = byKey[Int(keys[j])]
        var mine = [Float](repeating: 0, count: steps)
        var held: Float = j == n - 1 ? 1.0 : 0.0 // chance of finishing, still on this letter
        var paused = held // ... after having left it
        var t = steps - 1
        while t >= 0 {
          let on: Float = next != nil ? next![t] : 0.0
          let enter = p[t] * held
          mine[t] = enter
          paused = none[t] * paused + on
          held = enter + paused
          t -= 1
        }
        if j == 0 {
          made.begin = mine
        } else if j == 1 {
          made.rest = mine
        }
        next = mine
        j -= 1
      }
      var all: Float = 0
      var restSum: Float = made.single ? 1.0 : 0.0
      for t in 0..<steps {
        all += made.begin[t]
        restSum += made.rest[t]
      }
      made.cost16 = Int(-16.0 * log(Double(min(Float(1.0), all + 1e-30))))
      made.restCost16 = Int(-16.0 * log(Double(min(Float(1.0), restSum + 1e-30))))
      return made
    }

    /// Chance of the letters behind `done` followed by an ending.
    func join(_ done: Row, _ tail: Tail, _ sharesKey: Bool) -> Float {
      if sharesKey && tail.single {
        return done.atEnd()
      }
      let on = sharesKey ? tail.rest : tail.begin
      var sum: Float = 0
      let end = min(done.to, steps - 1)
      if done.from <= end {
        for t in done.from...end {
          sum += done.at[t] * on[t]
        }
      }
      return sum
    }

    /// How unlikely the row of keys is for this stroke, in nats; `Float.greatestFiniteMagnitude`
    /// when more than `worst`. No two neighbouring keys may be the same.
    func cost(_ keys: [UInt8], _ len: Int, _ worst: Float) -> Float {
      if len == 0 || len > steps {
        return Float.greatestFiniteMagnitude
      }
      let states = 2 * len + 1
      if cur.count < states {
        cur = [Float](repeating: 0, count: states)
        next = [Float](repeating: 0, count: states)
      } else {
        for s in 0..<states {
          cur[s] = 0
          next[s] = 0
        }
      }
      cur[0] = 1.0
      var lost = left
      let give = exp(min(80.0, Double(worst) - left))
      var floor: Float = give > 1.0 ? Float(1.0 / give) : 2.0
      if floor >= 2.0 {
        return Float.greatestFiniteMagnitude
      }
      // State 2i+1 is letter i; 2i is the pause before it. At moment t only states up to 2t+2 can
      // be reached, and only those from which the end can still be reached matter.
      for t in 0..<steps {
        let o = t * SwipeReader.keys
        let pause = none[t]
        let lo = max(0, states - 2 * (steps - t))
        let hi = min(states - 1, 2 * t + 1)
        var sum: Float = 0
        var s = hi
        while s >= lo {
          var entered = cur[s]
          if s > 0 {
            entered += cur[s - 1]
          }
          let p: Float
          if (s & 1) == 1 {
            if s > 1 {
              entered += cur[s - 2]
            }
            p = letter[o + Int(keys[s >> 1])]
          } else {
            p = pause
          }
          let v = entered * p
          next[s] = v
          sum += v
          s -= 1
        }
        if lo > 0 {
          next[lo - 1] = 0
          if lo > 1 {
            next[lo - 2] = 0
          }
        }
        if hi + 1 < states {
          next[hi + 1] = 0
        }
        if sum < floor {
          return Float.greatestFiniteMagnitude
        }
        if sum < 1e-12 {
          if lo <= hi {
            for idx in lo...hi {
              next[idx] /= sum
            }
          }
          lost -= log(Double(sum))
          floor /= sum
        }
        swap(&cur, &next)
      }
      let end = Double(cur[states - 1] + cur[states - 2])
      if !(end > 0) {
        return Float.greatestFiniteMagnitude
      }
      let c = Float(lost - log(end))
      return c > worst ? Float.greatestFiniteMagnitude : c
    }
  }

  /// Reads a stroke. `ms` holds the moment of each point, or is `nil` when unknown (then an
  /// easy pace is assumed). Key centres and points share one scale: key widths across, rows down.
  func read(
    xs: [Float],
    ys: [Float],
    ms: [Int64]?,
    count: Int,
    keyX: [Float],
    keyY: [Float],
    keyValid: [Bool]
  ) -> Reading {
    // Steps follow both the way travelled and the time spent, so that quick strokes, long words,
    // and letters the finger rests on all get enough of them.
    var when = [Float](repeating: 0, count: count)
    var along = [Float](repeating: 0, count: count)
    if count > 1 {
      for i in 1..<count {
        let dx = xs[i] - xs[i - 1]
        let dy = ys[i] - ys[i - 1]
        let d = Float(Double(dx * dx + dy * dy).squareRoot())
        let gap: Float
        let rawDiff: Float
        if let ms = ms {
          rawDiff = Float(ms[i] - ms[i - 1])
          gap = min(300.0, max(0.0, rawDiff))
        } else {
          gap = 60.0 * d
          rawDiff = gap
        }
        when[i] = when[i - 1] + (ms != nil ? max(0.0, rawDiff) : gap)
        along[i] = along[i - 1] + framesPerKey * d + framesPerMs * gap
      }
    }
    let whole = max(count > 0 ? along[count - 1] : 0, 1e-3)
    var frames = max(minFrames, min(maxFrames, Int(whole + 1.5)))
    frames += frames & 1
    var px = [Float](repeating: 0, count: frames)
    var py = [Float](repeating: 0, count: frames)
    var dt = [Float](repeating: 0, count: frames)
    var at = 0
    var before: Float = 0
    for i in 0..<frames {
      let s = whole * Float(i) / Float(frames - 1)
      while at < count - 2 && along[at + 1] < s {
        at += 1
      }
      if count <= 1 {
        px[i] = count == 1 ? xs[0] : 0
        py[i] = count == 1 ? ys[0] : 0
        dt[i] = 0
      } else {
        let seg = along[at + 1] - along[at]
        let f: Float = seg > 1e-6 ? min(1.0, max(0.0, (s - along[at]) / seg)) : 0.0
        px[i] = xs[at] + f * (xs[at + 1] - xs[at])
        py[i] = ys[at] + f * (ys[at + 1] - ys[at])
        let now = when[at] + f * (when[at + 1] - when[at])
        dt[i] = i > 0 ? now - before : 0.0
        before = now
      }
    }
    var x = [Float](repeating: 0, count: frames * first.outCount)
    first.addTo(describe(px, py, dt, frames), rows: frames, into: &x)
    for b in fine {
      b.run(&x, rows: frames)
    }
    let steps = frames / 2
    var y = [Float](repeating: 0, count: steps * pair.outCount)
    pair.addTo(x, rows: steps, into: &y) // two neighbouring rows are one row of twice the width
    for b in coarse {
      b.run(&y, rows: steps)
    }
    SwipeReader.normalize(&y, rows: steps, width: pair.outCount, gain: lastGain, shift: lastShift)
    var z = [Float](repeating: 0, count: steps * head.outCount)
    head.addTo(y, rows: steps, into: &z)
    var letter = [Float](repeating: 0, count: steps * SwipeReader.keys)
    var none = [Float](repeating: 0, count: steps)
    for t in 0..<steps {
      let fx: Float = 0.5 * (px[2 * t] + px[2 * t + 1])
      let fy: Float = 0.5 * (py[2 * t] + py[2 * t + 1])
      SwipeReader.place(
        z,
        o: t * head.outCount,
        fx: fx,
        fy: fy,
        keyX: keyX,
        keyY: keyY,
        keyValid: keyValid,
        out: &letter,
        to: t * SwipeReader.keys
      )
      let gate = max(-15.0, min(15.0, Double(z[t * head.outCount])))
      let meant = Float(1.0 / (1.0 + exp(-gate)))
      none[t] = 1.0 - meant + 1e-9
      let base = t * SwipeReader.keys
      for k in 0..<SwipeReader.keys {
        letter[base + k] = meant * letter[base + k] + 1e-9
      }
    }
    return Reading(steps: steps, letter: letter, none: none)
  }

  /// The finger's movement around each moment; no word of where on the keyboard it is.
  private func describe(_ px: [Float], _ py: [Float], _ dt: [Float], _ n: Int) -> [Float] {
    var f = [Float](repeating: 0, count: n * features)
    for i in 0..<n {
      let o = i * features
      let a = max(0, i - 1)
      let b = min(n - 1, i + 1)
      let a3 = max(0, i - 3)
      let b3 = min(n - 1, i + 3)
      f[o] = px[b] - px[a]
      f[o + 1] = py[b] - py[a]
      f[o + 2] = 4.0 * (px[b] - 2.0 * px[i] + px[a])
      f[o + 3] = 4.0 * (py[b] - 2.0 * py[i] + py[a])
      f[o + 4] = min(4.0, dt[min(n - 1, max(1, i))] / 25.0)
      f[o + 5] = Float(exp(Double(-Float(i) / 3.0)))
      f[o + 6] = Float(exp(Double(-Float(n - 1 - i) / 3.0)))
      f[o + 7] = 0.7 * (px[b3] - px[i])
      f[o + 8] = 0.7 * (py[b3] - py[i])
      f[o + 9] = 0.7 * (px[i] - px[a3])
      f[o + 10] = 0.7 * (py[i] - py[a3])
    }
    return f
  }

  /// Reads the local map around the finger at every key centre; fills chances that add up to 1.
  private static func place(
    _ z: [Float],
    o: Int,
    fx: Float,
    fy: Float,
    keyX: [Float],
    keyY: [Float],
    keyValid: [Bool],
    out: inout [Float],
    to: Int
  ) {
    let mapLen = SwipeReader.map.count
    var gx = [Float](repeating: 0, count: mapLen)
    var gy = [Float](repeating: 0, count: mapLen)
    var top = -Float.greatestFiniteMagnitude
    for k in 0..<SwipeReader.keys {
      if !keyValid[k] {
        out[to + k] = -Float.greatestFiniteMagnitude
        continue
      }
      let dx = keyX[k] - fx
      let dy = keyY[k] - fy
      var v = z[o + 1] * dx + z[o + 2] * dy - (dx * dx + dy * dy)
      if abs(dx) < 3.5 && abs(dy) < 3.5 {
        for a in 0..<mapLen {
          let u = dx - SwipeReader.map[a]
          let w = dy - SwipeReader.map[a]
          gx[a] = Float(exp(Double(-2.0 * u * u)))
          gy[a] = Float(exp(Double(-2.0 * w * w)))
        }
        for a in 0..<mapLen {
          let m = o + 3 + a * mapLen
          v += gx[a] * (
            z[m] * gy[0]
            + z[m + 1] * gy[1]
            + z[m + 2] * gy[2]
            + z[m + 3] * gy[3]
            + z[m + 4] * gy[4]
          )
        }
      }
      out[to + k] = v
      if v > top {
        top = v
      }
    }
    var sum: Float = 0
    for k in 0..<SwipeReader.keys {
      let v: Float = keyValid[k] ? Float(exp(Double(max(Float(-60.0), out[to + k] - top)))) : 0.0
      out[to + k] = v
      sum += v
    }
    for k in 0..<SwipeReader.keys {
      out[to + k] /= sum
    }
  }
}

extension Spellings.Group: SwipeSpellingGroup {}

extension SwipeReader.Reading.GroupFollower: SwipeGroupFollower {
  func set(depth: Int, group: Spellings.Group, last: Int, floor: Float) -> Float {
    return set(depth, group, last, floor)
  }

  func atEnd(after depth: Int) -> Float {
    return after(depth).atEnd()
  }
}

extension SwipeReader.Reading: SwipeReadingProtocol {
  func makeGroupFollower(longest: Int) -> SwipeGroupFollower {
    return GroupFollower(reading: self, longest: longest)
  }

  func spell(bySound: [Spellings.Group], asInEnglish: [Spellings.Group]) -> [UInt8] {
    return spell(bySound, asInEnglish)
  }
}
