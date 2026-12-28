import Foundation

/// Optional lexicon, subword-LM, and shared character-LM scorer used to rerank handwriting
/// hypotheses (higher is more likely). `GlideDecoder` conforms to this protocol in Layer 1B so
/// `HandwritingRecognizer` has zero circular dependency.
protocol HandwritingCharLm: AnyObject {
  /// Whole-word lexicon / subword-LM bonus for `text`.
  func scoreWord(_ text: String) -> Float

  /// Context-free corpus prior for a single recognizer class (roughly in `[-2.5, +0.2]`).
  func scoreCharPrior(_ glyph: String) -> Float

  /// Character-LM transition score for appending `text` after `leftContext`.
  func scoreCharTransition(_ leftContext: String?, _ text: String) -> Float
}

extension HandwritingCharLm {
  func scoreCharPrior(_ glyph: String) -> Float {
    return 0
  }

  func scoreCharTransition(_ leftContext: String?, _ text: String) -> Float {
    return 0
  }
}

/// 100% offline Malayalam handwriting recognizer (`VMH1` quantized int8 CNN).
///
/// Covers both reformed (puthiyalipi) and traditional (pazhayalipi) orthographies, rasterizing
/// one or more drawn strokes into a deterministic aspect-preserving `64x48` anti-aliased grid
/// with undirected Sobel orientation channels, running a 4-conv + 2-FC network with per-channel
/// int8-dequantized weights held in zero-copy `mmap` pages (`MappedFile`), and reranking with
/// preceding-character Malayalam context, gentle corpus priors, and optional on-device prototype
/// adaptation (`HandwritingPersonal`).
final class HandwritingRecognizer {
  typealias WordScorer = HandwritingCharLm
  typealias CharLm = HandwritingCharLm

  static let inCh = 3 // ink + undirected Sobel orientation (cos 2t, sin 2t)
  static let inW = 64
  static let inH = 48
  private static let innerW: Float = 56.0
  private static let innerH: Float = 40.0
  private static let strokeRadius: Float = 1.20
  private static let sobelEps: Float = 0.08
  private static let magic: Int32 = 0x31484D56 // "VMH1" little-endian

  static let catVowel = 0
  static let catConsonant = 1
  static let catChillu = 2
  static let catSign = 3
  static let catConjunct = 4
  static let catCvLig = 5
  static let catDigit = 6
  static let catOther = 7

  static let flagSign = 1
  static let flagCircleHomoglyph = 2
  static let flagLigature = 4

  static let maxStrokes = 24

  enum LoadError: Error {
    case invalidFormat(String)
  }

  final class Stroke {
    let xs: [Float]
    let ys: [Float]
    let count: Int
    let startMs: Int64
    let endMs: Int64
    /// Optional per-point monotonic uptime timestamps (ms) for stroke velocity cues.
    let ts: [Int64]?

    init(
      xs: [Float],
      ys: [Float],
      count: Int,
      startMs: Int64 = 0,
      endMs: Int64 = 0,
      ts: [Int64]? = nil
    ) {
      self.xs = xs
      self.ys = ys
      self.count = count
      self.startMs = startMs
      self.endMs = endMs
      self.ts = ts
    }
  }

  struct Candidate: Equatable {
    let classId: Int
    let text: String
    let display: String
    let hint: String
    let category: Int
    let score: Float
    let probability: Float
    let circleHomoglyph: Bool
    /// True when assembled from multiple spatially separated strokes (e.g. ഞ + ◌ാ -> ഞാ).
    let composite: Bool

    init(
      classId: Int,
      text: String,
      display: String,
      hint: String,
      category: Int,
      score: Float,
      probability: Float,
      circleHomoglyph: Bool,
      composite: Bool = false
    ) {
      self.classId = classId
      self.text = text
      self.display = display
      self.hint = hint
      self.category = category
      self.score = score
      self.probability = probability
      self.circleHomoglyph = circleHomoglyph
      self.composite = composite
    }
  }

  struct Result {
    static let empty = Result(candidates: [], embedding: nil, autoAccept: false)

    let candidates: [Candidate]
    /// Raw penultimate embedding, retained so the owner's tap can personalize future draws.
    let embedding: [Float]?
    let autoAccept: Bool

    var isEmpty: Bool {
      return candidates.isEmpty
    }
  }

  private struct Layer {
    let outCh: Int
    let fanIn: Int
    let scale: MappedFloatSlice
    let bias: MappedFloatSlice
    let q: MappedInt8Slice
  }

  private struct Entry {
    let category: Int
    let flags: Int
    let prior: Float
    let text: String
    let display: String
    let hint: String
  }

  private struct StrokeBox {
    let stroke: Stroke?
    let from: Int
    let minX: Float
    let maxX: Float
    let minY: Float
    let maxY: Float
    let w: Float
    let h: Float
    let cx: Float
    let cy: Float

    init(stroke: Stroke?, from: Int, minX: Float, maxX: Float, minY: Float, maxY: Float) {
      self.stroke = stroke
      self.from = from
      self.minX = minX
      self.maxX = maxX
      self.minY = minY
      self.maxY = maxY
      self.w = max(1.0, maxX - minX)
      self.h = max(1.0, maxY - minY)
      self.cx = 0.5 * (minX + maxX)
      self.cy = 0.5 * (minY + maxY)
    }
  }

  private struct PieceHyp {
    let entryIdx: Int
    let logProb: Float
  }

  private struct GroupEval {
    let mask: Int
    let box: StrokeBox
    let hyps: [PieceHyp]
  }

  private enum CachedGroup {
    case empty
    case hyps([PieceHyp])
  }

  private final class EvalCache {
    var map: [Int: CachedGroup] = [:]
  }

  private struct SeqEdge {
    let to: Int
    let text: String
    let score: Float // additive in total group log-prob space
    let danglingPre: Bool
  }

  private struct SeqState {
    let text: String
    let score: Float
    let aksharas: Int
    let danglingPre: Bool
  }

  private let mappedFile: MappedFile
  private let c1: Int
  private let c2: Int
  private let c3: Int
  private let c4: Int
  private let embDim: Int
  private let modelInCh: Int
  private let modelInW: Int
  private let modelInH: Int
  private let layers: [Layer]
  private let entries: [Entry]

  // Reusable scratch buffers guarded by `lock`.
  private let lock = NSLock()
  private var imgBuf: [Float]
  private var featBuf: [Float]
  // Incremental per-group CNN cache across consecutive calls in the same writing session.
  private var cachedStrokes = [Stroke?](repeating: nil, count: HandwritingRecognizer.maxStrokes)
  private var cachedStrokeCount = 0
  private var cachedTrimFirst = false
  private let sessionEvalCache = EvalCache()
  private var cachedWordScorer: HandwritingCharLm?
  private var priorBuf: [Float]
  private var bufA: [Float]
  private var bufB: [Float]
  private var logitsBuf: [Float]
  private var embBuf: [Float]
  private var topIdx: [Int]

  private init(
    mappedFile: MappedFile,
    inCh: Int,
    inW: Int,
    inH: Int,
    c1: Int,
    c2: Int,
    c3: Int,
    c4: Int,
    embDim: Int,
    layers: [Layer],
    entries: [Entry]
  ) {
    self.mappedFile = mappedFile
    self.modelInCh = inCh
    self.modelInW = inW
    self.modelInH = inH
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
    self.embDim = embDim
    self.layers = layers
    self.entries = entries
    self.imgBuf = [Float](repeating: 0, count: inW * inH)
    self.featBuf = [Float](repeating: 0, count: inCh * inW * inH)
    let h2 = inH / 2, w2 = inW / 2
    let h3 = inH / 4, w3 = inW / 4
    let h4 = inH / 8, w4 = inW / 8
    let maxA = max(c1 * inH * inW, max(c2 * h2 * w2, max(c3 * h3 * w3, c4 * h4 * w4)))
    self.priorBuf = [Float](repeating: 0, count: entries.count)
    self.bufA = [Float](repeating: 0, count: maxA)
    self.bufB = [Float](repeating: 0, count: maxA)
    self.logitsBuf = [Float](repeating: 0, count: entries.count)
    self.embBuf = [Float](repeating: 0, count: embDim)
    self.topIdx = [Int](repeating: 0, count: entries.count)
    self.sessionEvalCache.map.reserveCapacity(64)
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
    guard mappedFile.count >= 22 else {
      throw LoadError.invalidFormat("Invalid VMH1 handwriting model header")
    }
    var cursor = BinaryCursor(file: mappedFile)
    let magic = try cursor.readI32()
    guard magic == HandwritingRecognizer.magic else {
      throw LoadError.invalidFormat("Invalid VMH1 handwriting model header")
    }
    let ver = Int(try cursor.readU16())
    let iw = Int(try cursor.readU16())
    let ih = Int(try cursor.readU16())
    let nc = Int(try cursor.readU16())
    let c1 = Int(try cursor.readU16())
    let c2 = Int(try cursor.readU16())
    let c3 = Int(try cursor.readU16())
    let c4 = Int(try cursor.readU16())
    let emb = Int(try cursor.readU16())
    let inCh = ver == 2 ? 3 : 1
    guard (ver == 1 || ver == 2)
      && iw == HandwritingRecognizer.inW
      && ih == HandwritingRecognizer.inH
      && nc > 0
      && (iw % 16) == 0
      && (ih % 16) == 0
    else {
      throw LoadError.invalidFormat("Unsupported VMH1 geometry: v=\(ver) \(iw)x\(ih)")
    }
    let poolBins = (iw / 16) * (ih / 16)
    let layers = [
      try HandwritingRecognizer.readLayer(&cursor, outCh: c1, fanIn: inCh * 9),
      try HandwritingRecognizer.readLayer(&cursor, outCh: c2, fanIn: c1 * 9),
      try HandwritingRecognizer.readLayer(&cursor, outCh: c3, fanIn: c2 * 9),
      try HandwritingRecognizer.readLayer(&cursor, outCh: c4, fanIn: c3 * 9),
      try HandwritingRecognizer.readLayer(&cursor, outCh: emb, fanIn: c4 * poolBins),
      try HandwritingRecognizer.readLayer(&cursor, outCh: nc, fanIn: emb),
    ]
    var entries: [Entry] = []
    entries.reserveCapacity(nc)
    for _ in 0..<nc {
      let cat = Int(try cursor.readU8())
      let flags = Int(try cursor.readU8())
      let prior = try cursor.readF32()
      let tLen = Int(try cursor.readU8())
      let dLen = Int(try cursor.readU8())
      let hLen = Int(try cursor.readU8())
      let text = try HandwritingRecognizer.readUtf8(&cursor, len: tLen)
      let display = try HandwritingRecognizer.readUtf8(&cursor, len: dLen)
      let hint = try HandwritingRecognizer.readUtf8(&cursor, len: hLen)
      entries.append(Entry(category: cat, flags: flags, prior: prior, text: text, display: display, hint: hint))
    }
    self.init(
      mappedFile: mappedFile,
      inCh: inCh,
      inW: iw,
      inH: ih,
      c1: c1,
      c2: c2,
      c3: c3,
      c4: c4,
      embDim: emb,
      layers: layers,
      entries: entries
    )
  }

  static func load(url: URL) throws -> HandwritingRecognizer {
    return try HandwritingRecognizer(contentsOf: url)
  }

  static func load(data: Data) throws -> HandwritingRecognizer {
    return try HandwritingRecognizer(data: data)
  }

  static func load(mappedFile: MappedFile) throws -> HandwritingRecognizer {
    return try HandwritingRecognizer(mappedFile: mappedFile)
  }

  private static func readLayer(
    _ cursor: inout BinaryCursor,
    outCh: Int,
    fanIn: Int
  ) throws -> Layer {
    let need = outCh * 8 + outCh * fanIn
    guard cursor.remaining >= need else {
      throw LoadError.invalidFormat("Truncated VMH1 layer payload")
    }
    let scale = try cursor.sliceF32(count: outCh)
    let bias = try cursor.sliceF32(count: outCh)
    let q = try cursor.sliceI8(count: outCh * fanIn)
    return Layer(outCh: outCh, fanIn: fanIn, scale: scale, bias: bias, q: q)
  }

  private static func readUtf8(_ cursor: inout BinaryCursor, len: Int) throws -> String {
    if len == 0 {
      return ""
    }
    guard cursor.remaining >= len else {
      throw LoadError.invalidFormat("Truncated VMH1 class string")
    }
    let bytes = try cursor.copyU8(count: len)
    return String(decoding: bytes, as: UTF8.self)
  }

  var classCount: Int {
    return entries.count
  }

  var embeddingDim: Int {
    return embDim
  }

  func classText(_ id: Int) -> String {
    return entries[id].text
  }

  func classHint(_ id: Int) -> String {
    return entries[id].hint
  }

  /// Trims a nearly straight entry stub at the start of stroke 0 when a glide entered continuously
  /// from a perimeter meta key and made a sharp turn (`> 52 deg`) to begin the letter.
  static func leadInTrimIndex(_ xs: [Float], _ ys: [Float], _ count: Int) -> Int {
    if count < 8 {
      return 0
    }
    var total: Float = 0
    for i in 1..<count {
      total += Float(hypot(Double(xs[i] - xs[i - 1]), Double(ys[i] - ys[i - 1])))
    }
    if total < 36.0 {
      return 0
    }
    let maxTrim = total * 0.34
    let tangentSpan = max(Float(6.0), total * 0.03)
    var arc = Float(hypot(Double(xs[1] - xs[0]), Double(ys[1] - ys[0])))
    for k in 2..<(count - 2) {
      arc += Float(hypot(Double(xs[k] - xs[k - 1]), Double(ys[k] - ys[k - 1])))
      if arc > maxTrim {
        break
      }
      if arc < 10.0 {
        continue
      }
      let chord = Float(hypot(Double(xs[k] - xs[0]), Double(ys[k] - ys[0])))
      if chord < 8.0 || chord / arc < 0.96 {
        break
      }
      // Compare local incoming and outgoing tangents so smooth curves (like a circle) never trim,
      // while a sharp entry corner off a straight meta-key lead-in triggers right at the bend.
      var back = k - 1
      while back > 0 && hypot(Double(xs[k] - xs[back]), Double(ys[k] - ys[back])) < Double(tangentSpan) {
        back -= 1
      }
      var ahead = k + 1
      while ahead < count - 1
        && hypot(Double(xs[ahead] - xs[k]), Double(ys[ahead] - ys[k])) < Double(tangentSpan)
      {
        ahead += 1
      }
      let vx0 = xs[k] - xs[back]
      let vy0 = ys[k] - ys[back]
      let len0 = Float(hypot(Double(vx0), Double(vy0)))
      let vx1 = xs[ahead] - xs[k]
      let vy1 = ys[ahead] - ys[k]
      let len1 = Float(hypot(Double(vx1), Double(vy1)))
      if len0 < 4.0 || len1 < 4.0 {
        continue
      }
      let cos = (vx0 * vx1 + vy0 * vy1) / (len0 * len1)
      if cos < 0.62 {
        return k
      }
    }
    return 0
  }

  /// Rasterizes strokes into `out` (`64x48` row-major in `[0, 1]`).
  static func rasterize(_ strokes: [Stroke], trimFirstLeadIn: Bool, out: inout [Float]) -> Bool {
    for i in 0..<out.count {
      out[i] = 0
    }
    if strokes.isEmpty {
      return false
    }
    var start0 = 0
    if trimFirstLeadIn {
      let s0 = strokes[0]
      start0 = leadInTrimIndex(s0.xs, s0.ys, s0.count)
    }
    var minX = Float.infinity
    var maxX = -Float.infinity
    var minY = Float.infinity
    var maxY = -Float.infinity
    var totalPts = 0
    for si in 0..<strokes.count {
      let st = strokes[si]
      let from = si == 0 ? start0 : 0
      if from < st.count {
        for i in from..<st.count {
          let x = st.xs[i]
          let y = st.ys[i]
          if x < minX { minX = x }
          if x > maxX { maxX = x }
          if y < minY { minY = y }
          if y > maxY { maxY = y }
          totalPts += 1
        }
      }
    }
    if totalPts < 2 {
      return false
    }
    let bw = max(Float(1.0), maxX - minX)
    let bh = max(Float(1.0), maxY - minY)
    if bw < 6.0 && bh < 6.0 {
      return false
    }
    let sc = min(innerW / max(bw, 0.25 * bh), innerH / max(bh, 0.25 * bw))
    let midX = (minX + maxX) * 0.5
    let midY = (minY + maxY) * 0.5
    let halfW = Float(inW) * 0.5
    let halfH = Float(inH) * 0.5
    for si in 0..<strokes.count {
      let st = strokes[si]
      let from = si == 0 ? start0 : 0
      if from >= st.count {
        continue
      }
      var px = (st.xs[from] - midX) * sc + halfW
      var py = (st.ys[from] - midY) * sc + halfH
      if st.count - from == 1 {
        splatDisc(&out, cx: px, cy: py, r: strokeRadius)
        continue
      }
      for i in (from + 1)..<st.count {
        let nx = (st.xs[i] - midX) * sc + halfW
        let ny = (st.ys[i] - midY) * sc + halfH
        drawSegment(&out, x0: px, y0: py, x1: nx, y1: ny, r: strokeRadius)
        px = nx
        py = ny
      }
    }
    return true
  }

  private static func drawSegment(
    _ out: inout [Float],
    x0: Float,
    y0: Float,
    x1: Float,
    y1: Float,
    r: Float
  ) {
    let dx = x1 - x0
    let dy = y1 - y0
    let len = Float(hypot(Double(dx), Double(dy)))
    let steps = max(1, Int((len / 0.85).rounded(.up)))
    for s in 0...steps {
      let u = Float(s) / Float(steps)
      splatDisc(&out, cx: x0 + dx * u, cy: y0 + dy * u, r: r)
    }
  }

  private static func splatDisc(_ out: inout [Float], cx: Float, cy: Float, r: Float) {
    let outer = r + 0.6
    let outer2 = outer * outer
    let x0 = max(0, Int((cx - outer).rounded(.down)))
    let x1 = min(inW - 1, Int((cx + outer).rounded(.down)))
    let y0 = max(0, Int((cy - outer).rounded(.down)))
    let y1 = min(inH - 1, Int((cy + outer).rounded(.down)))
    if y0 > y1 || x0 > x1 {
      return
    }
    let invWidth: Float = 1.0 / 1.2
    for y in y0...y1 {
      let dy = (Float(y) + 0.5) - cy
      let dy2 = dy * dy
      let row = y * inW
      for x in x0...x1 {
        let dx = (Float(x) + 0.5) - cx
        let d2 = dx * dx + dy2
        if d2 >= outer2 {
          continue
        }
        let v = min(Float(1.0), (outer - Float(Double(d2).squareRoot())) * invWidth)
        if v > out[row + x] {
          out[row + x] = v
        }
      }
    }
  }

  /// Recognizes drawn strokes into single-glyph, multi-stroke akshara, or continuous left-to-right
  /// multi-cluster Malayalam word candidates (up to `maxStrokes` strokes).
  func recognize(
    _ strokes: [Stroke],
    trimFirstLeadIn: Bool,
    leftContext: String?,
    personal: HandwritingPersonal?,
    wordScorer: HandwritingCharLm? = nil,
    maxResults: Int
  ) -> Result {
    lock.lock()
    defer { lock.unlock() }
    if strokes.isEmpty {
      return .empty
    }
    let active = strokes.count <= HandwritingRecognizer.maxStrokes
      ? strokes
      : Array(strokes[0..<HandwritingRecognizer.maxStrokes])
    syncWordScorer(wordScorer)
    syncSessionCache(active, trimFirstLeadIn: trimFirstLeadIn)
    let want = max(1, min(maxResults, entries.count))
    if active.count == 1 {
      if !HandwritingRecognizer.rasterize(active, trimFirstLeadIn: trimFirstLeadIn, out: &imgBuf) {
        return .empty
      }
      return HandwritingRecognizer.suppressPreBaseAutoAccept(
        classifyRasterFromImgBuf(
          leftContext: leftContext,
          personal: personal,
          wordScorer: wordScorer,
          maxResults: want
        )
      )
    }
    return recognizeMultiStroke(
      active,
      trimFirstLeadIn: trimFirstLeadIn,
      leftContext: leftContext,
      personal: personal,
      wordScorer: wordScorer,
      want: want
    )
  }

  private func syncWordScorer(_ wordScorer: HandwritingCharLm?) {
    if wordScorer === cachedWordScorer {
      return
    }
    cachedWordScorer = wordScorer
    sessionEvalCache.map.removeAll(keepingCapacity: true)
    if let scorer = wordScorer {
      for i in 0..<entries.count {
        priorBuf[i] = scorer.scoreCharPrior(entries[i].text)
      }
    } else {
      for i in 0..<priorBuf.count {
        priorBuf[i] = 0
      }
    }
  }

  private func syncSessionCache(_ active: [Stroke], trimFirstLeadIn: Bool) {
    let n = active.count
    var same = 0
    while same < cachedStrokeCount
      && same < n
      && cachedStrokes[same] === active[same]
      && (same > 0 || cachedTrimFirst == trimFirstLeadIn)
    {
      same += 1
    }
    if same == 0 {
      sessionEvalCache.map.removeAll(keepingCapacity: true)
    } else if same < cachedStrokeCount {
      let invalidBits = ~((1 << same) - 1)
      let keysToRemove = sessionEvalCache.map.keys.filter { ($0 & invalidBits) != 0 }
      for k in keysToRemove {
        sessionEvalCache.map.removeValue(forKey: k)
      }
    }
    for i in 0..<n {
      cachedStrokes[i] = active[i]
    }
    if n < cachedStrokeCount {
      for i in n..<cachedStrokeCount {
        cachedStrokes[i] = nil
      }
    }
    cachedStrokeCount = n
    cachedTrimFirst = trimFirstLeadIn
  }

  static func isPreBaseSign(_ text: String) -> Bool {
    return text == "\u{0D46}"
      || text == "\u{0D47}"
      || text == "\u{0D48}"
      || text == "\u{0D4D}\u{0D30}"
  }

  static func hasDanglingPreBase(_ text: String?) -> Bool {
    guard let text = text else { return false }
    let units = Array(text.utf16)
    if units.isEmpty {
      return false
    }
    let last = units[units.count - 1]
    if last == 0x0D46 || last == 0x0D47 || last == 0x0D48 {
      // Valid when following a consonant (e.g. കേ); dangling only when standalone or after sign.
      if units.count == 1 {
        return true
      }
      let prev = units[units.count - 2]
      return !(prev >= 0x0D15 && prev <= 0x0D39)
    }
    return units.count == 2 && units[0] == 0x0D4D && units[1] == 0x0D30
  }

  private static func suppressPreBaseAutoAccept(_ res: Result) -> Result {
    if !res.autoAccept || res.isEmpty {
      return res
    }
    if isPreBaseSign(res.candidates[0].text) {
      return Result(candidates: res.candidates, embedding: res.embedding, autoAccept: false)
    }
    return res
  }

  private static func overlapXRatio(_ a: StrokeBox, _ b: StrokeBox) -> Float {
    let ov = min(a.maxX, b.maxX) - max(a.minX, b.minX)
    if ov <= 0 {
      return 0
    }
    return ov / min(a.w, b.w)
  }

  private static func overlapYRatio(_ a: StrokeBox, _ b: StrokeBox) -> Float {
    let ov = min(a.maxY, b.maxY) - max(a.minY, b.minY)
    if ov <= 0 {
      return 0
    }
    return ov / min(a.h, b.h)
  }

  private static func isSplitVowelPiece(_ t: String) -> Bool {
    return t == "\u{0D46}" || t == "\u{0D47}" || t == "\u{0D3E}" || t == "\u{0D57}"
  }

  private static func isCoreSign(_ t: String) -> Bool {
    return isSplitVowelPiece(t)
      || t == "\u{0D48}"
      || t == "\u{0D3F}"
      || t == "\u{0D40}"
      || t == "\u{0D41}"
      || t == "\u{0D42}"
      || t == "\u{0D43}"
      || t == "\u{0D4D}"
      || t == "\u{0D02}"
      || t == "\u{0D4D}\u{0D30}"
      || t == "\u{0D4D}\u{0D2F}"
      || t == "\u{0D4D}\u{0D35}"
  }

  private static func hasSplitVowel(_ t: String) -> Bool {
    for c in t.utf16 {
      if c == 0x0D4A || c == 0x0D4B || c == 0x0D48 || c == 0x0D57 {
        return true
      }
    }
    return false
  }

  /// Partitions strokes in arrival order into sequential writing layers (`0, 1, ...`) so
  /// writing a continuation below earlier ink (multi-line) or jumping back left on top of earlier
  /// ink (overwrite, e.g. പറ then ഞ്ഞ over പ) stays separated instead of fusing into one raster,
  /// while stacked conjuncts (റ്റ, ൻ്റ), upper-right chandrakkala (◌്), low trailing ◌ു loops,
  /// and quick left-side ◌െ additions remain in the same layer.
  static func segmentStrokeLayers(_ strokes: [Stroke]) -> [Int] {
    if strokes.isEmpty {
      return []
    }
    let n = strokes.count
    var boxes: [StrokeBox] = []
    boxes.reserveCapacity(n)
    for st in strokes {
      if st.count < 1 {
        boxes.append(StrokeBox(stroke: st, from: 0, minX: 0, maxX: 1, minY: 0, maxY: 1))
        continue
      }
      var x0 = st.xs[0], x1 = st.xs[0], y0 = st.ys[0], y1 = st.ys[0]
      if st.count > 1 {
        for p in 1..<st.count {
          if st.xs[p] < x0 { x0 = st.xs[p] }
          if st.xs[p] > x1 { x1 = st.xs[p] }
          if st.ys[p] < y0 { y0 = st.ys[p] }
          if st.ys[p] > y1 { y1 = st.ys[p] }
        }
      }
      boxes.append(StrokeBox(stroke: st, from: 0, minX: x0, maxX: x1, minY: y0, maxY: y1))
    }
    return segmentStrokeLayersFromBoxes(boxes)
  }

  private static func layerRefHeight(
    _ hs: [Float],
    count: Int,
    maxH: Float,
    scratch: inout [Float]
  ) -> Float {
    var kept = 0
    let cutoff = maxH * 0.40
    for i in 0..<count {
      if hs[i] >= cutoff {
        scratch[kept] = hs[i]
        kept += 1
      }
    }
    if kept == 0 {
      return max(Float(20.0), maxH)
    }
    scratch[0..<kept].sort()
    return max(Float(20.0), scratch[kept / 2])
  }

  private static func segmentStrokeLayersFromBoxes(_ boxes: [StrokeBox]) -> [Int] {
    let n = boxes.count
    var layers = [Int](repeating: 0, count: n)
    if n <= 1 {
      return layers
    }
    let first = boxes[0]
    var layerMinX = first.minX
    var layerMaxX = first.maxX
    var layerMinY = first.minY
    var layerMaxY = first.maxY
    var layerStart = 0
    var curLayer = 0
    var layerHs = [Float](repeating: 0, count: n)
    var scratch = [Float](repeating: 0, count: n)
    layerHs[0] = first.h
    var layerHCount = 1
    var maxLayerH = first.h

    for i in 1..<n {
      let b = boxes[i]
      let prev = boxes[i - 1]
      let refH = layerRefHeight(layerHs, count: layerHCount, maxH: maxLayerH, scratch: &scratch)
      let layerW = max(Float(1.0), layerMaxX - layerMinX)
      let layerH = max(Float(1.0), layerMaxY - layerMinY)
      let layerCount = i - layerStart
      let pauseMs: Int64
      if let bs = b.stroke, let ps = prev.stroke, bs.startMs > 0 && ps.endMs > 0 {
        pauseMs = bs.startMs - ps.endMs
      } else {
        pauseMs = 0
      }

      let vOv = max(Float(0.0), min(b.maxY, layerMaxY) - max(b.minY, layerMinY))
      let vOvRatio = vOv / min(b.h, layerH)
      let smallTrailingLoop =
        b.h < 0.65 * refH
        && b.w < 0.85 * refH
        && b.cx >= prev.cx - 0.15 * refH
        && b.minY <= prev.maxY + 0.25 * refH
      let pairMaxH = max(prev.h, b.h)
      let isStackedConjunct =
        (layerCount == 1 || (layerCount == 2 && layerW < 2.0 * refH))
        && abs(b.cx - prev.cx) <= 0.45 * max(prev.w, b.w)
        && overlapXRatio(b, prev) >= 0.38
        && b.minY <= prev.maxY + 0.50 * pairMaxH
        && (b.maxY - prev.minY) <= 2.35 * pairMaxH
      let belowLayer = vOvRatio < 0.22 && b.cy > layerMaxY + 0.08 * refH
      let carriageReturnLine =
        b.cx < prev.cx - 0.65 * refH
        && b.minY >= layerMinY + 0.72 * refH
        && vOvRatio < 0.30
      let newLine =
        !smallTrailingLoop && ((belowLayer && !isStackedConjunct) || carriageReturnLine)

      var overwrite = false
      if !newLine && !isUpperRightVirama(b, prev) {
        var hitsEarlierStroke = false
        if layerStart < i - 1 {
          for j in layerStart..<(i - 1) {
            let old = boxes[j]
            if overlapXRatio(b, old) >= 0.30 && overlapYRatio(b, old) >= 0.25 {
              hitsEarlierStroke = true
              break
            }
          }
        }
        let jumpedLeft = b.cx < layerMaxX - 1.0 * refH && b.cx < prev.minX - 0.20 * refH
        let jumpedLeftInWideStroke =
          layerCount == 1
          && layerW >= 2.0 * refH
          && b.cx < layerMaxX - 1.35 * refH
          && b.cx < prev.maxX - 1.25 * refH
        let quickPreBaseAdd =
          layerCount <= 2 && b.maxX <= layerMinX + 0.15 * refH && pauseMs < 450
        let stackedInOverwrite =
          curLayer > 0
          && overlapXRatio(b, prev) >= 0.55
          && overlapYRatio(b, prev) >= 0.55
          && pauseMs >= 450
        overwrite =
          stackedInOverwrite
          || (!quickPreBaseAdd
            && ((jumpedLeft
              && (hitsEarlierStroke
                || (layerW >= 1.65 * refH
                  && (b.maxX > layerMinX + 0.20 * refH || pauseMs >= 320))
                || (pauseMs >= 420 && overlapXRatio(b, prev) >= 0.25)))
              || jumpedLeftInWideStroke))
      }

      if newLine || overwrite {
        curLayer += 1
        layerStart = i
        layerMinX = b.minX
        layerMaxX = b.maxX
        layerMinY = b.minY
        layerMaxY = b.maxY
        layerHCount = 0
        maxLayerH = 0
      } else {
        if b.minX < layerMinX { layerMinX = b.minX }
        if b.maxX > layerMaxX { layerMaxX = b.maxX }
        if b.minY < layerMinY { layerMinY = b.minY }
        if b.maxY > layerMaxY { layerMaxY = b.maxY }
      }
      layers[i] = curLayer
      layerHs[layerHCount] = b.h
      layerHCount += 1
      if b.h > maxLayerH {
        maxLayerH = b.h
      }
    }
    return layers
  }

  private static func toGlobalMask(_ localMask: Int, _ origIdx: [Int]?) -> Int {
    guard let origIdx = origIdx else {
      return localMask
    }
    var gm = 0
    for i in 0..<origIdx.count {
      if (localMask & (1 << i)) != 0 {
        gm |= 1 << origIdx[i]
      }
    }
    return gm
  }

  private static func isUpperRightVirama(_ small: StrokeBox, _ big: StrokeBox) -> Bool {
    return small.h < big.h * 0.44
      && small.cy < big.minY + big.h * 0.36
      && small.cx >= big.cx - big.w * 0.05
  }

  private static func ufFind(_ parent: inout [Int], _ xIn: Int) -> Int {
    var x = xIn
    while parent[x] != x {
      parent[x] = parent[parent[x]]
      x = parent[x]
    }
    return x
  }

  private static func samePartition(_ a: [Int], _ b: [Int]) -> Bool {
    return a == b
  }

  private func recognizeMultiStroke(
    _ strokes: [Stroke],
    trimFirstLeadIn: Bool,
    leftContext: String?,
    personal: HandwritingPersonal?,
    wordScorer: HandwritingCharLm?,
    want: Int
  ) -> Result {
    var boxes: [StrokeBox] = []
    boxes.reserveCapacity(strokes.count)
    var allMinX = Float.infinity
    var allMaxX = -Float.infinity
    var allMinY = Float.infinity
    var allMaxY = -Float.infinity
    for i in 0..<strokes.count {
      let st = strokes[i]
      let from = (i == 0 && trimFirstLeadIn) ? HandwritingRecognizer.leadInTrimIndex(st.xs, st.ys, st.count) : 0
      if from >= st.count {
        continue
      }
      var x0 = Float.infinity
      var x1 = -Float.infinity
      var y0 = Float.infinity
      var y1 = -Float.infinity
      for p in from..<st.count {
        let x = st.xs[p]
        let y = st.ys[p]
        if x < x0 { x0 = x }
        if x > x1 { x1 = x }
        if y < y0 { y0 = y }
        if y > y1 { y1 = y }
      }
      boxes.append(StrokeBox(stroke: st, from: from, minX: x0, maxX: x1, minY: y0, maxY: y1))
      if x0 < allMinX { allMinX = x0 }
      if x1 > allMaxX { allMaxX = x1 }
      if y0 < allMinY { allMinY = y0 }
      if y1 > allMaxY { allMaxY = y1 }
    }
    let n = boxes.count
    if n < 1 {
      return .empty
    }
    let cache = (n == strokes.count) ? sessionEvalCache : EvalCache()
    let layers = HandwritingRecognizer.segmentStrokeLayersFromBoxes(boxes)
    let numLayers = layers[n - 1] + 1
    if numLayers >= 2 {
      return recognizeLayered(
        allBoxes: boxes,
        layers: layers,
        numLayers: numLayers,
        trimFirstLeadIn: trimFirstLeadIn,
        leftContext: leftContext,
        personal: personal,
        wordScorer: wordScorer,
        cache: cache,
        want: want
      )
    }
    var dummyGroups = 0
    return recognizeSingleLayer(
      strokes: strokes,
      boxes: boxes,
      origIdx: nil,
      trimFirstLeadIn: trimFirstLeadIn,
      allMinX: allMinX,
      allMaxX: allMaxX,
      allMinY: allMinY,
      allMaxY: allMaxY,
      leftContext: leftContext,
      personal: personal,
      wordScorer: wordScorer,
      cache: cache,
      applyWordBonus: true,
      want: want,
      groupCountOut: &dummyGroups
    )
  }

  private func recognizeLayered(
    allBoxes: [StrokeBox],
    layers: [Int],
    numLayers: Int,
    trimFirstLeadIn: Bool,
    leftContext: String?,
    personal: HandwritingPersonal?,
    wordScorer: HandwritingCharLm?,
    cache: EvalCache,
    want: Int
  ) -> Result {
    let beamWidth = 14
    let perLayerTop = 8
    var beam: [SeqState] = [SeqState(text: "", score: 0, aksharas: 0, danglingPre: false)]
    var totalGroups = 0
    var prevTop = leftContext ?? ""

    for li in 0..<numLayers {
      var lStrokes: [Stroke] = []
      var lBoxes: [StrokeBox] = []
      var origIdx: [Int] = []
      var x0 = Float.infinity, x1 = -Float.infinity
      var y0 = Float.infinity, y1 = -Float.infinity
      for i in 0..<allBoxes.count {
        if layers[i] != li {
          continue
        }
        let b = allBoxes[i]
        if let st = b.stroke {
          lStrokes.append(st)
        }
        lBoxes.append(b)
        origIdx.append(i)
        if b.minX < x0 { x0 = b.minX }
        if b.maxX > x1 { x1 = b.maxX }
        if b.minY < y0 { y0 = b.minY }
        if b.maxY > y1 { y1 = b.maxY }
      }
      let ln = lBoxes.count
      if ln == 0 {
        continue
      }
      var lCands: [Candidate]
      var lGroups = 1
      let isLastLayer = li == numLayers - 1
      if ln == 1 {
        if !HandwritingRecognizer.rasterize(lStrokes, trimFirstLeadIn: li == 0 && trimFirstLeadIn, out: &imgBuf) {
          continue
        }
        let single = classifyRasterFromImgBuf(
          leftContext: prevTop,
          personal: personal,
          wordScorer: wordScorer,
          maxResults: perLayerTop
        )
        lCands = []
        lCands.reserveCapacity(single.candidates.count)
        for c in single.candidates {
          if !isLastLayer && HandwritingRecognizer.isPreBaseSign(c.text) {
            continue
          }
          let lp = Float(log(Double(max(Float(1e-6), c.probability))))
          lCands.append(
            Candidate(
              classId: c.classId,
              text: c.text,
              display: c.display,
              hint: "",
              category: c.category,
              score: lp,
              probability: c.probability,
              circleHomoglyph: false,
              composite: true
            )
          )
        }
      } else {
        var gOut = 0
        let lr = recognizeSingleLayer(
          strokes: lStrokes,
          boxes: lBoxes,
          origIdx: origIdx,
          trimFirstLeadIn: li == 0 && trimFirstLeadIn,
          allMinX: x0,
          allMaxX: x1,
          allMinY: y0,
          allMaxY: y1,
          leftContext: prevTop,
          personal: personal,
          wordScorer: wordScorer,
          cache: cache,
          applyWordBonus: false,
          want: perLayerTop,
          groupCountOut: &gOut
        )
        lCands = lr.candidates
        lGroups = max(1, gOut)
      }
      if lCands.isEmpty {
        continue
      }
      totalGroups += lGroups
      var nextBeam: [SeqState] = []
      nextBeam.reserveCapacity(beam.count * lCands.count)
      for st in beam {
        if st.danglingPre {
          continue
        }
        let ctx = st.text.isEmpty ? prevTop : st.text
        for lc in lCands {
          let dang = HandwritingRecognizer.isPreBaseSign(lc.text)
          if !isLastLayer && dang {
            continue
          }
          let trans: Float = (wordScorer != nil && !dang)
            ? wordScorer!.scoreCharTransition(ctx, lc.text) * 0.45
            : 0
          nextBeam.append(
            SeqState(
              text: st.text + lc.text,
              score: st.score + lc.score * Float(lGroups) + trans,
              aksharas: st.aksharas + 1,
              danglingPre: dang
            )
          )
        }
      }
      if nextBeam.isEmpty {
        break
      }
      var dedup: [String: SeqState] = [:]
      dedup.reserveCapacity(nextBeam.count * 2)
      for st in nextBeam {
        if let old = dedup[st.text] {
          if st.score > old.score {
            dedup[st.text] = st
          }
        } else {
          dedup[st.text] = st
        }
      }
      beam = Array(dedup.values)
      beam.sort { $0.score > $1.score }
      if beam.count > beamWidth {
        beam = Array(beam[0..<beamWidth])
      }
      prevTop = beam[0].text
    }

    if beam.isEmpty || (beam.count == 1 && beam[0].text.isEmpty) {
      return .empty
    }
    let denom = max(1, totalGroups)
    var ranked: [Candidate] = []
    ranked.reserveCapacity(beam.count)
    for st in beam {
      if st.text.isEmpty {
        continue
      }
      var avg = st.score / Float(denom)
      let wb: Float = (wordScorer != nil && st.text.utf16.count >= 2) ? wordScorer!.scoreWord(st.text) : 0
      if st.danglingPre {
        avg -= 0.45
      }
      ranked.append(
        Candidate(
          classId: -1,
          text: st.text,
          display: st.text,
          hint: "",
          category: HandwritingRecognizer.catConjunct,
          score: avg + wb,
          probability: 0,
          circleHomoglyph: false,
          composite: true
        )
      )
    }
    if ranked.isEmpty {
      return .empty
    }
    ranked.sort { $0.score > $1.score }
    if ranked.count > want {
      ranked = Array(ranked[0..<want])
    }
    let maxS = ranked[0].score
    var sumExp = 0.0
    for c in ranked {
      sumExp += exp(Double(c.score - maxS))
    }
    var out: [Candidate] = []
    out.reserveCapacity(ranked.count)
    for c in ranked {
      let prob = Float(exp(Double(c.score - maxS)) / sumExp)
      out.append(
        Candidate(
          classId: -1,
          text: c.text,
          display: c.display,
          hint: "",
          category: HandwritingRecognizer.catConjunct,
          score: c.score,
          probability: prob,
          circleHomoglyph: false,
          composite: true
        )
      )
    }
    let first = out[0]
    let secondProb: Float = out.count > 1 ? out[1].probability : 0
    let secondScore: Float = out.count > 1 ? out[1].score : -Float.infinity
    let wordBonus: Float = (wordScorer != nil && first.text.utf16.count >= 2)
      ? wordScorer!.scoreWord(first.text)
      : 0
    let autoAccept = HandwritingRecognizer.shouldAutoAcceptMulti(
      first.text,
      first.score,
      secondScore,
      first.probability,
      secondProb,
      out.count,
      denom,
      wordBonus
    )
    return Result(candidates: out, embedding: nil, autoAccept: autoAccept)
  }

  private func recognizeSingleLayer(
    strokes: [Stroke],
    boxes: [StrokeBox],
    origIdx: [Int]?,
    trimFirstLeadIn: Bool,
    allMinX: Float,
    allMaxX: Float,
    allMinY: Float,
    allMaxY: Float,
    leftContext: String?,
    personal: HandwritingPersonal?,
    wordScorer: HandwritingCharLm?,
    cache: EvalCache,
    applyWordBonus: Bool,
    want: Int,
    groupCountOut: inout Int
  ) -> Result {
    let n = boxes.count
    let allW = max(Float(1.0), allMaxX - allMinX)
    let allH = max(Float(1.0), allMaxY - allMinY)

    // H1: merge horizontally overlapping strokes (such as stacked ൻ്റ or റ്റ), keeping compact
    // upper-right chandrakkala strokes separate so ക് splits cleanly.
    var parent = Array(0..<n)
    for i in 0..<n {
      if i + 1 < n {
        for j in (i + 1)..<n {
          let a = boxes[i]
          let b = boxes[j]
          if HandwritingRecognizer.overlapXRatio(a, b) >= 0.36
            && !HandwritingRecognizer.isUpperRightVirama(a, b)
            && !HandwritingRecognizer.isUpperRightVirama(b, a)
          {
            let ra = HandwritingRecognizer.ufFind(&parent, i)
            let rb = HandwritingRecognizer.ufFind(&parent, j)
            if ra != rb {
              parent[rb] = ra
            }
          }
        }
      }
    }
    var rootOrder: [Int] = []
    var rootToMask: [Int: Int] = [:]
    for i in 0..<n {
      let r = HandwritingRecognizer.ufFind(&parent, i)
      if rootToMask[r] == nil {
        rootOrder.append(r)
        rootToMask[r] = 1 << i
      } else {
        rootToMask[r]! |= 1 << i
      }
    }
    var h1 = rootOrder.map { rootToMask[$0]! }
    HandwritingRecognizer.sortMasksLeftToRight(&h1, boxes: boxes)
    groupCountOut = h1.count

    // Only run the single-glyph whole-canvas CNN when the strokes could plausibly be one glyph.
    let tryWhole = n <= 6 && allW <= allH * 3.4 && h1.count <= 4
    var whole = Result.empty
    if tryWhole && HandwritingRecognizer.rasterize(strokes, trimFirstLeadIn: trimFirstLeadIn, out: &imgBuf) {
      whole = classifyRasterFromImgBuf(
        leftContext: leftContext,
        personal: personal,
        wordScorer: wordScorer,
        maxResults: want
      )
    }
    if n < 2 {
      return HandwritingRecognizer.suppressPreBaseAutoAccept(whole)
    }

    var merged: [String: Candidate] = [:]
    // Seed with whole-set CNN candidates converted to log-probability space.
    for c in whole.candidates {
      let lp = Float(log(Double(max(Float(1e-6), c.probability))))
      merged[c.text] = Candidate(
        classId: c.classId,
        text: c.text,
        display: c.display,
        hint: c.hint,
        category: c.category,
        score: lp,
        probability: c.probability,
        circleHomoglyph: c.circleHomoglyph,
        composite: false
      )
    }

    var partitions: [[Int]] = []
    if h1.count >= 2 && h1.count <= 4 {
      partitions.append(h1)
    }
    // H2: unmerged individual strokes (2 to 4) catch wrapping signs such as ◌്ര+ക or ക+◌ി/◌ീ.
    if n >= 2 && n <= 4 {
      var h2 = (0..<n).map { 1 << $0 }
      HandwritingRecognizer.sortMasksLeftToRight(&h2, boxes: boxes)
      if !HandwritingRecognizer.samePartition(h1, h2) {
        partitions.append(h2)
      }
    }

    for masks in partitions {
      var evals: [GroupEval] = []
      evals.reserveCapacity(masks.count)
      var ok = true
      for mask in masks {
        if let ev = evalStrokeGroup(mask: mask, boxes: boxes, origIdx: origIdx, cache: cache) {
          evals.append(ev)
        } else {
          ok = false
          break
        }
      }
      if !ok {
        continue
      }
      let perPiece = masks.count >= 4 ? 3 : 6
      var chosen = [PieceHyp](repeating: PieceHyp(entryIdx: 0, logProb: 0), count: masks.count)
      searchAksharaCombos(
        evals: evals,
        depth: 0,
        perPiece: perPiece,
        sumLogP: 0,
        chosen: &chosen,
        allMinY: allMinY,
        allH: allH,
        leftContext: leftContext,
        wordScorer: wordScorer,
        merged: &merged
      )
    }

    // Continuous left-to-right multi-cluster beam decoding (e.g. ഞാൻ, കേരളം, മലയാളം).
    if h1.count >= 2 {
      var hs = h1.map { HandwritingRecognizer.unionBox($0, boxes: boxes).h }
      hs.sort()
      let medianH = max(Float(12.0), hs[hs.count / 2])
      recognizeContinuousSequence(
        h1: h1,
        boxes: boxes,
        origIdx: origIdx,
        cache: cache,
        allMinY: allMinY,
        allH: allH,
        medianH: medianH,
        leftContext: leftContext,
        wordScorer: wordScorer,
        applyWordBonus: applyWordBonus,
        merged: &merged
      )
    }
    if merged.isEmpty {
      return HandwritingRecognizer.suppressPreBaseAutoAccept(whole)
    }

    // Apply optional lexicon / subword-LM bonus to single-akshara composites as well when >= 3
    // groups were drawn (so whole words like ഞാൻ beat unrelated 1-akshara readings).
    if applyWordBonus, let scorer = wordScorer, h1.count >= 3 {
      let snapshot = Array(merged.values)
      for c in snapshot {
        if c.text.utf16.count >= 2 && c.composite && c.hint.isEmpty {
          let wb = scorer.scoreWord(c.text)
          if wb != 0 {
            merged[c.text] = Candidate(
              classId: c.classId,
              text: c.text,
              display: c.display,
              hint: "s",
              category: c.category,
              score: c.score + wb,
              probability: c.probability,
              circleHomoglyph: c.circleHomoglyph,
              composite: true
            )
          }
        }
      }
    }

    var ranked = Array(merged.values)
    ranked.sort { $0.score > $1.score }
    if ranked.count > want {
      ranked = Array(ranked[0..<want])
    }
    let maxS = ranked[0].score
    var sumExp = 0.0
    for c in ranked {
      sumExp += exp(Double(c.score - maxS))
    }
    var out: [Candidate] = []
    out.reserveCapacity(ranked.count)
    for c in ranked {
      let prob = Float(exp(Double(c.score - maxS)) / sumExp)
      let cleanHint = c.composite ? "" : c.hint
      out.append(
        Candidate(
          classId: c.classId,
          text: c.text,
          display: c.display,
          hint: cleanHint,
          category: c.category,
          score: c.score,
          probability: prob,
          circleHomoglyph: c.circleHomoglyph,
          composite: c.composite
        )
      )
    }
    let first = out[0]
    let secondProb: Float = out.count > 1 ? out[1].probability : 0
    let secondScore: Float = out.count > 1 ? out[1].score : -Float.infinity
    let wordBonus: Float = (wordScorer != nil && first.text.utf16.count >= 2)
      ? wordScorer!.scoreWord(first.text)
      : 0
    let autoAccept = HandwritingRecognizer.shouldAutoAcceptMulti(
      first.text,
      first.score,
      secondScore,
      first.probability,
      secondProb,
      out.count,
      h1.count,
      wordBonus
    )
    return Result(candidates: out, embedding: whole.embedding, autoAccept: autoAccept)
  }

  /// Decides whether a multi-stroke or continuous multi-cluster handwriting result should
  /// auto-accept after the settle timer.
  static func shouldAutoAcceptMulti(
    _ text: String?,
    _ firstScore: Float,
    _ secondScore: Float,
    _ firstProb: Float,
    _ secondProb: Float,
    _ candidateCount: Int,
    _ groupCount: Int,
    _ wordBonus: Float
  ) -> Bool {
    guard let text = text, !text.isEmpty, !isPreBaseSign(text), !hasDanglingPreBase(text) else {
      return false
    }
    if candidateCount <= 1 {
      return true
    }
    if firstProb >= 0.72 && (firstProb - secondProb) >= 0.28 {
      return true
    }
    let scoreGap = firstScore - secondScore
    let isMultiWord = groupCount >= 3 || (groupCount >= 2 && text.utf16.count >= 3)
    if !isMultiWord {
      return false
    }
    // Lexicon or personal words receive wordBonus >= 0.20 (frequent words >= 0.70).
    if wordBonus >= 0.20 {
      let minScore: Float = wordBonus >= 0.70 ? -2.4 : -1.8
      return scoreGap >= 0.35 && firstProb >= 0.22 && firstScore >= minScore
    }
    // Unlisted multi-cluster words (e.g. rare proper nouns) require a wider margin.
    return scoreGap >= 0.65 && firstProb >= 0.35 && firstScore >= -1.6
  }

  /// Decodes a left-to-right sequence of `H1` stroke groups into whole Malayalam words by
  /// running a beam DP over `1...4`-group aksharas (reusing `assembleAkshara`) plus tight
  /// adjacent-pair merges, then reranking finished hypotheses with `wordScorer`.
  private func recognizeContinuousSequence(
    h1: [Int],
    boxes: [StrokeBox],
    origIdx: [Int]?,
    cache: EvalCache,
    allMinY: Float,
    allH: Float,
    medianH: Float,
    leftContext: String?,
    wordScorer: HandwritingCharLm?,
    applyWordBonus: Bool,
    merged: inout [String: Candidate]
  ) {
    var singles: [GroupEval] = []
    singles.reserveCapacity(h1.count)
    for mask in h1 {
      if let ev = evalStrokeGroup(mask: mask, boxes: boxes, origIdx: origIdx, cache: cache) {
        singles.append(ev)
      }
    }
    let n = singles.count
    if n < 2 {
      return
    }

    // Optional merged adjacent pairs for tightly drawn 2-stroke single glyphs (e.g. ൻ്റ, റ്റ).
    var pairs = [GroupEval?](repeating: nil, count: n - 1)
    for i in 0..<(n - 1) {
      let a = singles[i].box
      let b = singles[i + 1].box
      let gap = b.minX - a.maxX
      if gap <= 0.16 * medianH
        && !HandwritingRecognizer.isUpperRightVirama(a, b)
        && !HandwritingRecognizer.isUpperRightVirama(b, a)
      {
        pairs[i] = evalStrokeGroup(
          mask: singles[i].mask | singles[i + 1].mask,
          boxes: boxes,
          origIdx: origIdx,
          cache: cache
        )
      }
    }

    var edges = [[SeqEdge]](repeating: [], count: n)
    for i in 0..<n {
      var el: [SeqEdge] = []
      el.reserveCapacity(16)
      // 1-group standalone glyph edges.
      let hyps = singles[i].hyps
      let lim = min(5, hyps.count)
      for h in 0..<lim {
        let e = entries[hyps[h].entryIdx]
        if e.text == "\u{0D4A}" || e.text == "\u{0D4B}" {
          continue
        }
        let pre = HandwritingRecognizer.isPreBaseSign(e.text)
        if pre {
          // Only keep a lone pre-base sign when it is the very last drawn group (writer mid-glyph).
          if i == n - 1 {
            el.append(SeqEdge(to: i + 1, text: e.text, score: hyps[h].logProb - 0.8, danglingPre: true))
          }
          continue
        }
        if e.category == HandwritingRecognizer.catSign {
          continue
        }
        el.append(SeqEdge(to: i + 1, text: e.text, score: hyps[h].logProb, danglingPre: false))
      }
      // 2-group merged single-glyph edges when horizontally close.
      if i + 1 < n, let pairEval = pairs[i] {
        let ph = pairEval.hyps
        let plim = min(4, ph.count)
        for h in 0..<plim {
          let e = entries[ph[h].entryIdx]
          if e.category == HandwritingRecognizer.catSign || HandwritingRecognizer.isPreBaseSign(e.text) {
            continue
          }
          el.append(SeqEdge(to: i + 2, text: e.text, score: ph[h].logProb * 2.0 - 0.25, danglingPre: false))
        }
      }
      // 2 to 4 group composed akshara edges reusing assembleAkshara.
      let maxK = min(4, n - i)
      if maxK >= 2 {
        for k in 2...maxK {
          let gap = singles[i + k - 1].box.minX - singles[i + k - 2].box.maxX
          if gap > 1.65 * medianH {
            break
          }
          let sub = Array(singles[i..<(i + k)])
          var local: [String: Candidate] = [:]
          let perPiece = k >= 4 ? 3 : 6
          var chosen = [PieceHyp](repeating: PieceHyp(entryIdx: 0, logProb: 0), count: k)
          searchAksharaCombos(
            evals: sub,
            depth: 0,
            perPiece: perPiece,
            sumLogP: 0,
            chosen: &chosen,
            allMinY: allMinY,
            allH: allH,
            leftContext: nil,
            wordScorer: nil,
            merged: &local
          )
          // Convert average log-prob back to additive total-group log-prob without multiplying bonus.
          for c in local.values {
            let totalSc = c.score * Float(k) - 0.22 * Float(k - 1)
            el.append(SeqEdge(to: i + k, text: c.text, score: totalSc, danglingPre: false))
          }
        }
      }
      // Also allow splitting a single 2-stroke merged H1 group (e.g. wrapping ◌്ര+ക or ക+◌ി).
      if singles[i].mask.nonzeroBitCount == 2 && n >= 2 {
        var split: [Int] = []
        split.reserveCapacity(2)
        for b in 0..<boxes.count where split.count < 2 {
          if (singles[i].mask & (1 << b)) != 0 {
            split.append(1 << b)
          }
        }
        if split.count == 2 {
          HandwritingRecognizer.sortMasksLeftToRight(&split, boxes: boxes)
          if let e0 = evalStrokeGroup(mask: split[0], boxes: boxes, origIdx: origIdx, cache: cache),
            let e1 = evalStrokeGroup(mask: split[1], boxes: boxes, origIdx: origIdx, cache: cache)
          {
            var local: [String: Candidate] = [:]
            var chosen = [PieceHyp](repeating: PieceHyp(entryIdx: 0, logProb: 0), count: 2)
            searchAksharaCombos(
              evals: [e0, e1],
              depth: 0,
              perPiece: 5,
              sumLogP: 0,
              chosen: &chosen,
              allMinY: allMinY,
              allH: allH,
              leftContext: nil,
              wordScorer: nil,
              merged: &local
            )
            for c in local.values {
              el.append(SeqEdge(to: i + 1, text: c.text, score: c.score - 0.15, danglingPre: false))
            }
          }
        }
      }
      edges[i] = el
    }

    let beamWidth = 14
    var beams = [[SeqState]](repeating: [], count: n + 1)
    beams[0].append(SeqState(text: "", score: 0, aksharas: 0, danglingPre: false))

    for i in 0..<n {
      var cur = beams[i]
      if cur.isEmpty {
        continue
      }
      if cur.count > 1 {
        var dedup: [String: SeqState] = [:]
        dedup.reserveCapacity(cur.count * 2)
        for st in cur {
          if let prev = dedup[st.text] {
            if st.score > prev.score {
              dedup[st.text] = st
            }
          } else {
            dedup[st.text] = st
          }
        }
        cur = Array(dedup.values)
        cur.sort { $0.score > $1.score }
        if cur.count > beamWidth {
          cur = Array(cur[0..<beamWidth])
        }
      }
      let el = edges[i]
      for st in cur {
        if st.danglingPre {
          continue
        }
        let ctx = i == 0 ? leftContext : st.text
        for ed in el {
          let stepPen: Float = i > 0 ? -0.10 : 0
          let lmBonus: Float = (wordScorer != nil && !ed.danglingPre)
            ? wordScorer!.scoreCharTransition(ctx, ed.text) * 0.45
            : 0
          beams[ed.to].append(
            SeqState(
              text: st.text + ed.text,
              score: st.score + ed.score + stepPen + lmBonus,
              aksharas: st.aksharas + 1,
              danglingPre: ed.danglingPre
            )
          )
        }
      }
      beams[i] = []
    }

    let fin = beams[n]
    if fin.isEmpty {
      return
    }
    var dedupFin: [String: SeqState] = [:]
    dedupFin.reserveCapacity(fin.count * 2)
    for st in fin {
      if st.aksharas < 2 || st.text.utf16.count < 2 {
        continue
      }
      if let prev = dedupFin[st.text] {
        if st.score > prev.score {
          dedupFin[st.text] = st
        }
      } else {
        dedupFin[st.text] = st
      }
    }
    var rankedFin = Array(dedupFin.values)
    rankedFin.sort { $0.score > $1.score }
    let lim = min(24, rankedFin.count)
    for i in 0..<lim {
      let st = rankedFin[i]
      var avg = st.score / Float(n)
      let wb: Float = (applyWordBonus && wordScorer != nil) ? wordScorer!.scoreWord(st.text) : 0
      if st.danglingPre {
        avg -= 0.45
      }
      let finalScore = avg + wb
      if let prev = merged[st.text] {
        if finalScore > prev.score {
          merged[st.text] = Candidate(
            classId: -1,
            text: st.text,
            display: st.text,
            hint: "s",
            category: HandwritingRecognizer.catConjunct,
            score: finalScore,
            probability: 0,
            circleHomoglyph: false,
            composite: true
          )
        }
      } else {
        merged[st.text] = Candidate(
          classId: -1,
          text: st.text,
          display: st.text,
          hint: "s",
          category: HandwritingRecognizer.catConjunct,
          score: finalScore,
          probability: 0,
          circleHomoglyph: false,
          composite: true
        )
      }
    }
  }

  private static func unionBox(_ mask: Int, boxes: [StrokeBox]) -> StrokeBox {
    var x0 = Float.infinity
    var x1 = -Float.infinity
    var y0 = Float.infinity
    var y1 = -Float.infinity
    for i in 0..<boxes.count {
      if (mask & (1 << i)) == 0 {
        continue
      }
      let b = boxes[i]
      if b.minX < x0 { x0 = b.minX }
      if b.maxX > x1 { x1 = b.maxX }
      if b.minY < y0 { y0 = b.minY }
      if b.maxY > y1 { y1 = b.maxY }
    }
    return StrokeBox(stroke: nil, from: 0, minX: x0, maxX: x1, minY: y0, maxY: y1)
  }

  private static func sortMasksLeftToRight(_ masks: inout [Int], boxes: [StrokeBox]) {
    var ub = masks.map { unionBox($0, boxes: boxes) }
    if masks.count <= 1 {
      return
    }
    for i in 1..<masks.count {
      let m = masks[i]
      let b = ub[i]
      var j = i - 1
      while j >= 0 && (ub[j].cx > b.cx || (ub[j].cx == b.cx && ub[j].minX > b.minX)) {
        masks[j + 1] = masks[j]
        ub[j + 1] = ub[j]
        j -= 1
      }
      masks[j + 1] = m
      ub[j + 1] = b
    }
  }

  private func evalStrokeGroup(
    mask: Int,
    boxes: [StrokeBox],
    origIdx: [Int]?,
    cache: EvalCache
  ) -> GroupEval? {
    let cacheKey = HandwritingRecognizer.toGlobalMask(mask, origIdx)
    if let hit = cache.map[cacheKey] {
      switch hit {
      case .empty:
        return nil
      case .hyps(let hyps):
        return GroupEval(mask: mask, box: HandwritingRecognizer.unionBox(mask, boxes: boxes), hyps: hyps)
      }
    }
    var sub: [Stroke] = []
    for i in 0..<boxes.count {
      if (mask & (1 << i)) == 0 {
        continue
      }
      let b = boxes[i]
      guard let st = b.stroke else { continue }
      if b.from == 0 {
        sub.append(st)
      } else {
        let len = st.count - b.from
        sub.append(
          Stroke(
            xs: Array(st.xs[b.from..<st.count]),
            ys: Array(st.ys[b.from..<st.count]),
            count: len,
            startMs: st.startMs,
            endMs: st.endMs
          )
        )
      }
    }
    if !HandwritingRecognizer.rasterize(sub, trimFirstLeadIn: false, out: &imgBuf) {
      cache.map[cacheKey] = .empty
      return nil
    }
    forwardRawFromImgBuf()
    let nc = entries.count
    var maxL = -Float.infinity
    for i in 0..<nc {
      if !HandwritingRecognizer.isModernMalayalamClass(entries[i].text) {
        logitsBuf[i] = -Float.infinity
        continue
      }
      let s = logitsBuf[i] + priorBuf[i]
      logitsBuf[i] = s
      if s > maxL {
        maxL = s
      }
    }
    if maxL == -Float.infinity {
      cache.map[cacheKey] = .empty
      return nil
    }
    var sumExp = 0.0
    for i in 0..<nc {
      if logitsBuf[i] == -Float.infinity {
        continue
      }
      sumExp += exp(Double(logitsBuf[i] - maxL))
    }
    let logZ = maxL + Float(log(sumExp))
    let k = min(8, nc)
    var picked = 0
    for i in 0..<nc {
      if logitsBuf[i] == -Float.infinity {
        continue
      }
      let tx = entries[i].text
      // Split two-part signs ◌ൊ and ◌ോ are never drawn as a standalone piece; keep slots for ◌െ/◌േ/◌ാ.
      if tx == "\u{0D4A}" || tx == "\u{0D4B}" {
        continue
      }
      let s = logitsBuf[i]
      if picked < k || s > logitsBuf[topIdx[picked - 1]] {
        var pos: Int
        if picked < k {
          pos = picked
          picked += 1
        } else {
          pos = picked - 1
        }
        while pos > 0 && s > logitsBuf[topIdx[pos - 1]] {
          topIdx[pos] = topIdx[pos - 1]
          pos -= 1
        }
        topIdx[pos] = i
      }
    }
    // Preserve the strongest split-vowel piece (◌െ/◌േ/◌ാ/◌ൗ) and core sign when reasonably close to
    // the top logit so lookalikes cannot prune the pieces needed to assemble കൊ, കോ, കൈ, or കൗ.
    var bestSplit = -1
    var bestSign = -1
    for i in 0..<nc {
      if logitsBuf[i] == -Float.infinity {
        continue
      }
      let tx = entries[i].text
      let split = HandwritingRecognizer.isSplitVowelPiece(tx)
      let sign = split || HandwritingRecognizer.isCoreSign(tx)
      if !sign {
        continue
      }
      var already = false
      for p in 0..<picked {
        if topIdx[p] == i {
          already = true
          break
        }
      }
      if already {
        continue
      }
      if split && (bestSplit < 0 || logitsBuf[i] > logitsBuf[bestSplit]) {
        bestSplit = i
      }
      if bestSign < 0 || logitsBuf[i] > logitsBuf[bestSign] {
        bestSign = i
      }
    }
    if bestSplit >= 0 && logitsBuf[bestSplit] >= maxL - 5.0 && picked < nc {
      topIdx[picked] = bestSplit
      picked += 1
    }
    if bestSign >= 0 && bestSign != bestSplit && logitsBuf[bestSign] >= maxL - 4.5 && picked < nc {
      topIdx[picked] = bestSign
      picked += 1
    }
    var hyps: [PieceHyp] = []
    hyps.reserveCapacity(picked)
    for i in 0..<picked {
      let id = topIdx[i]
      hyps.append(PieceHyp(entryIdx: id, logProb: logitsBuf[id] - logZ))
    }
    cache.map[cacheKey] = .hyps(hyps)
    return GroupEval(mask: mask, box: HandwritingRecognizer.unionBox(mask, boxes: boxes), hyps: hyps)
  }

  private func addCompositeCandidate(
    _ merged: inout [String: Candidate],
    akshara: String,
    score: Float
  ) {
    if let prev = merged[akshara], score <= prev.score {
      return
    }
    merged[akshara] = Candidate(
      classId: -1,
      text: akshara,
      display: akshara,
      hint: "",
      category: HandwritingRecognizer.catConjunct,
      score: score,
      probability: 0,
      circleHomoglyph: false,
      composite: true
    )
  }

  private func searchAksharaCombos(
    evals: [GroupEval],
    depth: Int,
    perPiece: Int,
    sumLogP: Float,
    chosen: inout [PieceHyp],
    allMinY: Float,
    allH: Float,
    leftContext: String?,
    wordScorer: HandwritingCharLm?,
    merged: inout [String: Candidate]
  ) {
    let k = evals.count
    if depth == k {
      let assembled = assembleAkshara(evals: evals, chosen: chosen, allMinY: allMinY, allH: allH)
      let baseScore = (sumLogP / Float(k)) - 0.12 * Float(k - 1)
      if let akshara = assembled.akshara {
        var sc = baseScore + assembled.bonus0 + (HandwritingRecognizer.hasSplitVowel(akshara) ? 0.18 : 0)
        if let scorer = wordScorer, leftContext != nil {
          sc += scorer.scoreCharTransition(leftContext, akshara) * 0.55
        }
        addCompositeCandidate(&merged, akshara: akshara, score: sc)
      }
      if let alt = assembled.alt {
        var sc = baseScore + assembled.bonus1 + (HandwritingRecognizer.hasSplitVowel(alt) ? 0.18 : 0)
        if let scorer = wordScorer, leftContext != nil {
          sc += scorer.scoreCharTransition(leftContext, alt) * 0.55
        }
        addCompositeCandidate(&merged, akshara: alt, score: sc)
      }
      return
    }
    let hyps = evals[depth].hyps
    let lim = min(perPiece, hyps.count)
    for i in 0..<hyps.count {
      if i >= lim && !HandwritingRecognizer.isSplitVowelPiece(entries[hyps[i].entryIdx].text) {
        continue
      }
      chosen[depth] = hyps[i]
      searchAksharaCombos(
        evals: evals,
        depth: depth + 1,
        perPiece: perPiece,
        sumLogP: sumLogP + hyps[i].logProb,
        chosen: &chosen,
        allMinY: allMinY,
        allH: allH,
        leftContext: leftContext,
        wordScorer: wordScorer,
        merged: &merged
      )
    }
  }

  private static func isFusedMedialVowel(_ t: String) -> Bool {
    return t == "\u{0D4D}\u{0D2F}\u{0D41}"
      || t == "\u{0D4D}\u{0D2F}\u{0D42}"
      || t == "\u{0D4D}\u{0D35}\u{0D41}"
      || t == "\u{0D4D}\u{0D35}\u{0D42}"
  }

  /// Reorders `2...4` left-to-right drawn Malayalam glyph pieces into logical Unicode order
  /// (e.g. `◌െ + ൻ്റ -> ൻ്റെ`, `ഞ + ◌ാ -> ഞാ`, `ദ + ◌്യു -> ദ്യു`, `◌േ + ക + ◌ാ -> കോ`,
  /// `◌െ + ◌െ + ക -> കൈ`), returning `nil` when invalid.
  private func assembleAkshara(
    evals: [GroupEval],
    chosen: [PieceHyp],
    allMinY: Float,
    allH: Float
  ) -> (akshara: String?, bonus0: Float, alt: String?, bonus1: Float) {
    let k = evals.count
    var texts = [String](repeating: "", count: k)
    var cats = [Int](repeating: 0, count: k)
    for i in 0..<k {
      let e = entries[chosen[i].entryIdx]
      texts[i] = e.text
      cats[i] = e.category
      // Split signs ◌ൊ and ◌ോ only exist as two-sided glyphs wrapping a consonant.
      if e.text == "\u{0D4A}" || e.text == "\u{0D4B}" {
        return (nil, 0, nil, 0)
      }
    }

    var idx = 0
    var pre = ""
    var preCount = 0
    while idx < k
      && (texts[idx] == "\u{0D46}" || texts[idx] == "\u{0D47}" || texts[idx] == "\u{0D48}")
    {
      let t = texts[idx]
      if preCount == 0 {
        pre = t
      } else if preCount == 1 && pre == "\u{0D46}" && t == "\u{0D46}" {
        pre = "\u{0D48}"
      } else {
        return (nil, 0, nil, 0)
      }
      preCount += 1
      idx += 1
    }

    var hasRakar = false
    var rakarIdx = -1
    if idx < k && texts[idx] == "\u{0D4D}\u{0D30}" {
      hasRakar = true
      rakarIdx = idx
      idx += 1
    }

    if idx >= k {
      return (nil, 0, nil, 0)
    }

    // Optional two-piece independent vowel ligatures (അ+ാ->ആ, ഇ+ൗ->ഈ, ഉ+ൗ->ഊ, െ+എ->ഐ, ഒ+ൗ->ഔ).
    if !hasRakar && cats[idx] == HandwritingRecognizer.catVowel {
      var v = texts[idx]
      let vIdx = idx
      idx += 1
      var anusvara = ""
      var circlePen: Float = 0
      if pre == "\u{0D46}" && v == "എ" {
        v = "ഐ"
        pre = ""
      } else if !pre.isEmpty {
        return (nil, 0, nil, 0)
      } else if idx < k && v == "അ" && texts[idx] == "\u{0D3E}" {
        v = "ആ"
        idx += 1
      } else if idx < k && v == "ഇ" && texts[idx] == "\u{0D57}" {
        v = "ഈ"
        idx += 1
      } else if idx < k && v == "ഉ" && texts[idx] == "\u{0D57}" {
        v = "ഊ"
        idx += 1
      } else if idx < k && v == "ഒ" && texts[idx] == "\u{0D57}" {
        v = "ഔ"
        idx += 1
      }
      if idx == k - 1 {
        if let a = HandwritingRecognizer.asTrailingAnusvara(texts[idx]) {
          if a != texts[idx] {
            circlePen = -0.10
          }
          anusvara = a
          idx += 1
        }
      }
      if idx != k || (v == texts[vIdx] && anusvara.isEmpty) {
        return (nil, 0, nil, 0)
      }
      let bonus = HandwritingRecognizer.overlapBonus(evals, rakarIdx: -1, baseIdx: -1, wrapPostIdx: -1, viramaIdx: -1) + circlePen
      return (v + anusvara, bonus, nil, 0)
    }

    var base: String
    var isCvLig = false
    let baseIdx = idx
    if cats[idx] == HandwritingRecognizer.catConsonant
      || cats[idx] == HandwritingRecognizer.catConjunct
      || cats[idx] == HandwritingRecognizer.catCvLig
    {
      base = texts[idx]
      isCvLig = cats[idx] == HandwritingRecognizer.catCvLig
      idx += 1
    } else if idx + 1 < k && texts[idx] == "ൻ" && texts[idx + 1] == "റ" {
      // Two-stroke separated ൻ + റ representing the ൻ്റ conjunct (e.g. inside ൻ്റെ).
      base = "ൻ്റ"
      idx += 2
    } else {
      return (nil, 0, nil, 0)
    }

    if hasRakar {
      if isCvLig || HandwritingRecognizer.endsWithRakar(base) {
        return (nil, 0, nil, 0)
      }
      base += "\u{0D4D}\u{0D30}"
    }

    var medial = ""
    var hasFusedMedialVowel = false
    if idx < k && (texts[idx] == "\u{0D4D}\u{0D2F}" || texts[idx] == "\u{0D4D}\u{0D35}") {
      if isCvLig {
        return (nil, 0, nil, 0)
      }
      medial = texts[idx]
      idx += 1
    } else if idx < k && HandwritingRecognizer.isFusedMedialVowel(texts[idx]) {
      if isCvLig {
        return (nil, 0, nil, 0)
      }
      medial = texts[idx]
      hasFusedMedialVowel = true
      idx += 1
    }

    var post = ""
    var wrapPostIdx = -1
    var viramaIdx = -1
    if idx < k && HandwritingRecognizer.isPostVowelOrVirama(texts[idx]) {
      if isCvLig || hasFusedMedialVowel {
        return (nil, 0, nil, 0)
      }
      if texts[idx] == "\u{0D4D}" {
        let vb = evals[idx].box
        if vb.h > allH * 0.68 || vb.cy > allMinY + allH * 0.60 {
          return (nil, 0, nil, 0)
        }
        viramaIdx = idx
      } else if texts[idx] == "\u{0D3F}" || texts[idx] == "\u{0D40}" || texts[idx] == "\u{0D41}" {
        wrapPostIdx = idx
      }
      post = texts[idx]
      idx += 1
    }

    var anusvara = ""
    var circlePen: Float = 0
    var trailingCircle = false
    var trailIdx = -1
    if idx == k - 1 && post != "\u{0D4D}" {
      if let a = HandwritingRecognizer.asTrailingAnusvara(texts[idx]) {
        if a != texts[idx] {
          circlePen = -0.10
        }
        trailingCircle = a == "\u{0D02}"
        trailIdx = idx
        anusvara = a
        idx += 1
      }
    }
    if idx != k {
      return (nil, 0, nil, 0)
    }

    guard let vowel = HandwritingRecognizer.combinePrePostVowel(pre, post, isCvLig: isCvLig || hasFusedMedialVowel) else {
      return (nil, 0, nil, 0)
    }
    // Traditional ◌ു loops (e.g. ദ്യു) drawn as a separate final small circle sit low or dip below
    // the base, unlike a full-height mid-line anusvara ◌ം (ദ്യം). Offer ◌ു and prefer it when low.
    if trailingCircle && pre.isEmpty && post.isEmpty && !isCvLig && !hasFusedMedialVowel {
      let tb = evals[trailIdx].box
      let bb = evals[baseIdx].box
      let clearlyLowLoop =
        (tb.h < bb.h * 0.58 && tb.cy > bb.cy + bb.h * 0.14)
        || (tb.h < bb.h * 0.72 && tb.maxY > bb.maxY + bb.h * 0.08)
      let mildlyLowLoop =
        !clearlyLowLoop && tb.h < bb.h * 0.74 && tb.cy > bb.cy + bb.h * 0.05
      if clearlyLowLoop {
        let ovLoop = HandwritingRecognizer.overlapBonus(evals, rakarIdx: rakarIdx, baseIdx: baseIdx, wrapPostIdx: trailIdx, viramaIdx: viramaIdx)
        let ovAnus = HandwritingRecognizer.overlapBonus(evals, rakarIdx: rakarIdx, baseIdx: baseIdx, wrapPostIdx: wrapPostIdx, viramaIdx: viramaIdx)
        return (base + medial + "\u{0D41}", ovLoop - 0.04, base + medial + anusvara, ovAnus + circlePen - 0.55)
      } else if mildlyLowLoop {
        let ovLoop = HandwritingRecognizer.overlapBonus(evals, rakarIdx: rakarIdx, baseIdx: baseIdx, wrapPostIdx: trailIdx, viramaIdx: viramaIdx)
        let ovAnus = HandwritingRecognizer.overlapBonus(evals, rakarIdx: rakarIdx, baseIdx: baseIdx, wrapPostIdx: wrapPostIdx, viramaIdx: viramaIdx)
        return (base + medial + anusvara, ovAnus + circlePen, base + medial + "\u{0D41}", ovLoop - 0.25)
      }
    }
    let bonus = HandwritingRecognizer.overlapBonus(evals, rakarIdx: rakarIdx, baseIdx: baseIdx, wrapPostIdx: wrapPostIdx, viramaIdx: viramaIdx) + circlePen
    return (base + medial + vowel + anusvara, bonus, nil, 0)
  }

  private static func endsWithRakar(_ s: String) -> Bool {
    let units = Array(s.utf16)
    let n = units.count
    return n >= 2 && units[n - 2] == 0x0D4D && units[n - 1] == 0x0D30
  }

  private static func asTrailingAnusvara(_ t: String) -> String? {
    if t == "\u{0D02}" || t == "\u{0D03}" {
      return t
    }
    if t == "ഠ" || t == "൦" {
      return "\u{0D02}"
    }
    return nil
  }

  private static func isPostVowelOrVirama(_ t: String) -> Bool {
    return t == "\u{0D3E}"
      || t == "\u{0D3F}"
      || t == "\u{0D40}"
      || t == "\u{0D41}"
      || t == "\u{0D42}"
      || t == "\u{0D43}"
      || t == "\u{0D57}"
      || t == "\u{0D4D}"
  }

  private static func combinePrePostVowel(_ pre: String, _ post: String, isCvLig: Bool) -> String? {
    if isCvLig {
      return (pre.isEmpty && post.isEmpty) ? "" : nil
    }
    if pre.isEmpty {
      return post
    }
    if post.isEmpty {
      return pre
    }
    if pre == "\u{0D46}" && post == "\u{0D3E}" {
      return "\u{0D4A}"
    }
    if pre == "\u{0D47}" && post == "\u{0D3E}" {
      return "\u{0D4B}"
    }
    if pre == "\u{0D46}" && post == "\u{0D57}" {
      return "\u{0D57}"
    }
    return nil
  }

  private static func overlapBonus(
    _ evals: [GroupEval],
    rakarIdx: Int,
    baseIdx: Int,
    wrapPostIdx: Int,
    viramaIdx: Int
  ) -> Float {
    var maxOv: Float = 0
    if evals.count >= 2 {
      for i in 0..<(evals.count - 1) {
        let wrapPair =
          (i == rakarIdx && i + 1 == baseIdx)
          || (i + 1 == wrapPostIdx)
          || (i + 1 == viramaIdx)
        if wrapPair {
          continue
        }
        let ov = overlapXRatio(evals[i].box, evals[i + 1].box)
        if ov > maxOv {
          maxOv = ov
        }
      }
    }
    if maxOv < 0.25 {
      return 0.65
    }
    if maxOv < 0.45 {
      return 0.15
    }
    return -0.85
  }

  /// Copies `ink` (`inW x inH`) into plane 0 of `out` and fills planes 1 and 2 with the
  /// undirected Sobel orientation field `(cos 2t, sin 2t)`, matching the C++ trainer.
  private static func fillOrientationChannels(
    _ ink: [Float],
    h: Int,
    w: Int,
    out: inout [Float]
  ) {
    let hw = h * w
    for i in 0..<hw {
      out[i] = ink[i]
    }
    for i in hw..<(3 * hw) {
      out[i] = 0
    }
    let c1Base = hw
    let c2Base = 2 * hw
    for y in 1..<(h - 1) {
      let rm = (y - 1) * w
      let rc = y * w
      let rp = (y + 1) * w
      for x in 1..<(w - 1) {
        let gx =
          -ink[rm + x - 1]
          + ink[rm + x + 1]
          - 2.0 * ink[rc + x - 1]
          + 2.0 * ink[rc + x + 1]
          - ink[rp + x - 1]
          + ink[rp + x + 1]
        let gy =
          -ink[rm + x - 1]
          - 2.0 * ink[rm + x]
          - ink[rm + x + 1]
          + ink[rp + x - 1]
          + 2.0 * ink[rp + x]
          + ink[rp + x + 1]
        let g2 = gx * gx + gy * gy
        if g2 < 1e-6 {
          continue
        }
        let inv: Float = 1.0 / (g2 + sobelEps)
        out[c1Base + rc + x] = (gx * gx - gy * gy) * inv
        out[c2Base + rc + x] = (2.0 * gx * gy) * inv
      }
    }
  }

  /// Raw un-reranked CNN forward pass (used for exact C++ parity tests).
  func forwardRaw(_ img: [Float], logitsOut: inout [Float], embOut: inout [Float]) {
    lock.lock()
    defer { lock.unlock() }
    let hw = modelInW * modelInH
    for i in 0..<hw {
      imgBuf[i] = img[i]
    }
    forwardRawFromImgBuf()
    for i in 0..<entries.count {
      logitsOut[i] = logitsBuf[i]
    }
    for i in 0..<embDim {
      embOut[i] = embBuf[i]
    }
  }

  private func forwardRawFromImgBuf() {
    let h2 = modelInH / 2, w2 = modelInW / 2
    let h3 = modelInH / 4, w3 = modelInW / 4
    let h4 = modelInH / 8, w4 = modelInW / 8
    let hp = modelInH / 16, wp = modelInW / 16
    if modelInCh == 3 {
      HandwritingRecognizer.fillOrientationChannels(imgBuf, h: modelInH, w: modelInW, out: &featBuf)
      HandwritingRecognizer.convRelu(layers[0], cin: modelInCh, h: modelInH, w: modelInW, input: featBuf, out: &bufA)
    } else {
      HandwritingRecognizer.convRelu(layers[0], cin: modelInCh, h: modelInH, w: modelInW, input: imgBuf, out: &bufA)
    }
    HandwritingRecognizer.maxPool2(c: c1, h: modelInH, w: modelInW, input: bufA, out: &bufB)
    HandwritingRecognizer.convRelu(layers[1], cin: c1, h: h2, w: w2, input: bufB, out: &bufA)
    HandwritingRecognizer.maxPool2(c: c2, h: h2, w: w2, input: bufA, out: &bufB)
    HandwritingRecognizer.convRelu(layers[2], cin: c2, h: h3, w: w3, input: bufB, out: &bufA)
    HandwritingRecognizer.maxPool2(c: c3, h: h3, w: w3, input: bufA, out: &bufB)
    HandwritingRecognizer.convRelu(layers[3], cin: c3, h: h4, w: w4, input: bufB, out: &bufA)
    // 2x2 average pool from h4xw4 -> hpxwp per channel.
    let h4w4 = h4 * w4
    let hpwp = hp * wp
    for c in 0..<c4 {
      let iBase = c * h4w4
      let oBase = c * hpwp
      for y in 0..<hp {
        let r0 = iBase + (2 * y) * w4
        let r1 = r0 + w4
        for x in 0..<wp {
          bufB[oBase + y * wp + x] = 0.25 * (
            bufA[r0 + 2 * x] + bufA[r0 + 2 * x + 1] + bufA[r1 + 2 * x] + bufA[r1 + 2 * x + 1]
          )
        }
      }
    }
    let poolFlat = c4 * hpwp
    let f1 = layers[4]
    for o in 0..<embDim {
      var sum = f1.bias[o]
      let sc = f1.scale[o]
      let wBase = o * poolFlat
      for k in 0..<poolFlat {
        sum += bufB[k] * (Float(f1.q[wBase + k]) * sc)
      }
      embBuf[o] = sum > 0 ? sum : 0
    }
    let f2 = layers[5]
    for o in 0..<f2.outCh {
      var sum = f2.bias[o]
      let sc = f2.scale[o]
      let wBase = o * embDim
      for k in 0..<embDim {
        sum += embBuf[k] * (Float(f2.q[wBase + k]) * sc)
      }
      logitsBuf[o] = sum
    }
  }

  private func classifyRasterFromImgBuf(
    leftContext: String?,
    personal: HandwritingPersonal?,
    wordScorer: HandwritingCharLm?,
    maxResults: Int
  ) -> Result {
    forwardRawFromImgBuf()
    let nc = entries.count
    let prev = HandwritingRecognizer.lastNonSpaceChar(leftContext)
    let atWordStart = HandwritingRecognizer.isWordStart(leftContext)
    let afterCons = prev >= 0x0D15 && prev <= 0x0D39
    let afterVirama = prev == 0x0D4D
    let afterVowelOrSign =
      (prev >= 0x0D05 && prev <= 0x0D14)
      || (prev >= 0x0D3E && prev <= 0x0D4C)
      || prev == 0x0D57
    let afterDigit = prev >= 0x0D66 && prev <= 0x0D6F

    let personalBoosts = personal?.boosts(for: embBuf)
    var maxScore = -Float.infinity
    for i in 0..<nc {
      let e = entries[i]
      if !HandwritingRecognizer.isModernMalayalamClass(e.text) {
        logitsBuf[i] = -Float.infinity
        continue
      }
      let prior: Float = (e.category == HandwritingRecognizer.catDigit && afterDigit) ? 0 : priorBuf[i]
      var s = logitsBuf[i] + 0.08 * e.prior + prior
      let isSign = (e.flags & HandwritingRecognizer.flagSign) != 0
      let isAnusvara = e.text == "\u{0D02}" || e.text == "\u{0D03}"
      let eUnits = Array(e.text.utf16)
      let isSubjoined = eUnits.count >= 2 && eUnits[0] == 0x0D4D
      let isVirama = e.text == "\u{0D4D}"
      if atWordStart {
        if isSign || e.category == HandwritingRecognizer.catChillu {
          s -= 2.4
        }
        if isAnusvara {
          s -= 1.2
        }
      } else if afterCons {
        if isSign {
          s += 0.9
        }
        if isAnusvara {
          s += 0.9
        }
      } else if afterVirama {
        if isSubjoined {
          s += 1.4
        } else if isVirama || isAnusvara || isSign {
          s -= 2.0
        }
      } else if afterVowelOrSign {
        if isAnusvara {
          s += 1.1
        } else if isSign {
          s -= 1.6
        }
      }
      if e.category == HandwritingRecognizer.catDigit && !afterDigit {
        s -= 0.7
      } else if e.category == HandwritingRecognizer.catDigit {
        s += 1.4
      }
      if let b = personalBoosts?[e.text] {
        s += b
      }
      logitsBuf[i] = s
      if s > maxScore {
        maxScore = s
      }
    }
    if maxScore == -Float.infinity {
      return .empty
    }
    if let scorer = wordScorer {
      let cutoff = maxScore - 6.5
      maxScore = -Float.infinity
      for i in 0..<nc {
        var s = logitsBuf[i]
        if s == -Float.infinity {
          continue
        }
        let e = entries[i]
        if s >= cutoff
          && e.category != HandwritingRecognizer.catDigit
          && !(atWordStart && HandwritingRecognizer.isPreBaseSign(e.text))
        {
          s += scorer.scoreCharTransition(leftContext, e.text) * 0.35
          logitsBuf[i] = s
        }
        if s > maxScore {
          maxScore = s
        }
      }
    }

    var sumExp = 0.0
    for i in 0..<nc {
      if logitsBuf[i] == -Float.infinity {
        continue
      }
      sumExp += exp(Double(logitsBuf[i] - maxScore))
    }
    let want = max(1, min(maxResults, nc))
    // Partial selection for top-K (nc ~ 331, want ~ 12..32).
    var picked = 0
    for i in 0..<nc {
      let s = logitsBuf[i]
      if s == -Float.infinity {
        continue
      }
      if picked < want || s > logitsBuf[topIdx[picked - 1]] {
        var pos: Int
        if picked < want {
          pos = picked
          picked += 1
        } else {
          pos = picked - 1
        }
        while pos > 0 && s > logitsBuf[topIdx[pos - 1]] {
          topIdx[pos] = topIdx[pos - 1]
          pos -= 1
        }
        topIdx[pos] = i
      }
    }

    var out: [Candidate] = []
    out.reserveCapacity(picked)
    for k in 0..<picked {
      let id = topIdx[k]
      let e = entries[id]
      let prob = Float(exp(Double(logitsBuf[id] - maxScore)) / sumExp)
      out.append(
        Candidate(
          classId: id,
          text: e.text,
          display: e.display,
          hint: e.hint,
          category: e.category,
          score: logitsBuf[id],
          probability: prob,
          circleHomoglyph: (e.flags & HandwritingRecognizer.flagCircleHomoglyph) != 0
        )
      )
    }

    var autoAccept = false
    if !out.isEmpty {
      let first = out[0]
      let secondProb: Float = out.count > 1 ? out[1].probability : 0
      if first.probability >= 0.78 && (first.probability - secondProb) >= 0.35 {
        autoAccept = true
      }
    }
    return Result(candidates: out, embedding: Array(embBuf[0..<embDim]), autoAccept: autoAccept)
  }

  private static let obscureClasses: Set<String> = [
    // Ultra-rare CV ligatures and non-native clusters in VMH1 v2 that should not steal
    // offline softmax slots from everyday traditional/reformed Malayalam clusters.
    "ക്ഷൂ", "ഭ്രു", "പ്രു", "ക്രു", "വ്യു", "ദ്യൂ", "ഭൃ", "ശൃ", "ഗ്ലൂ", "ബ്ദു",
    "ശ്ശൂ", "ബ്രു", "സ്കൃ", "ഴ്സ", "ഫൂ", "ച്ചൂ", "ന്തൂ", "ളൂ", "ധൂ", "ഹൂ",
    "ക്യു", "ത്യു", "മ്യു",
  ]

  /// True when every character belongs to modern everyday Malayalam: no archaic letters
  /// (ൠ, ഌ, ൡ, ഩ, ൿ, ൹, ഽ, ഀ, ഁ, ◌ൄ, ◌ൢ, ◌ൣ), no Malayalam or ASCII digits, no Latin, and no
  /// symbols/punctuation. Allows single internal spaces for multi-word candidates.
  static func isModernMalayalamCandidate(_ text: String?) -> Bool {
    guard let text = text else { return false }
    let units = Array(text.utf16)
    let n = units.count
    if n == 0 {
      return false
    }
    var hasModern = false
    for i in 0..<n {
      let c = units[i]
      if c == 0x0020 {
        if i == 0 || i == n - 1 || units[i - 1] == 0x0020 {
          return false
        }
        continue
      }
      if c == 0x200C || c == 0x200D {
        if i == 0 || i == n - 1 {
          return false
        }
        continue
      }
      if !isModernMalayalamChar(c) {
        return false
      }
      hasModern = true
    }
    return hasModern
  }

  /// True for a clean English handwriting candidate (ASCII letters plus optional non-adjacent
  /// internal apostrophes, hyphens, and single internal spaces; rejects symbols and bare digits).
  static func isCleanEnglishCandidate(_ text: String?) -> Bool {
    guard let text = text else { return false }
    let units = Array(text.utf16)
    let n = units.count
    if n == 0 || n > 64 {
      return false
    }
    var hasLetter = false
    for i in 0..<n {
      let c = units[i]
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
        hasLetter = true
      } else if c == 32 {
        if i == 0 || i == n - 1 || units[i - 1] == 32 {
          return false
        }
      } else if c == 39 || c == 45 { // '\'' or '-'
        if i == 0 || i == n - 1 || units[i - 1] == c || units[i - 1] == 32 {
          return false
        }
      } else {
        return false
      }
    }
    return hasLetter
  }

  private static func isModernMalayalamChar(_ c: UInt16) -> Bool {
    // Vowels അ..ഋ, എ..ഐ, ഒ..ഔ (excludes archaic ൠ U+0D60, ഌ U+0D0C, ൡ U+0D61).
    if (c >= 0x0D05 && c <= 0x0D0B)
      || (c >= 0x0D0E && c <= 0x0D10)
      || (c >= 0x0D12 && c <= 0x0D14)
    {
      return true
    }
    // Consonants ക..ന, പ..ഹ (excludes archaic ഩ U+0D29).
    if (c >= 0x0D15 && c <= 0x0D28) || (c >= 0x0D2A && c <= 0x0D39) {
      return true
    }
    // Modern atomic chillus ൺ ൻ ർ ൽ ൾ (excludes archaic ൿ U+0D7F).
    if c >= 0x0D7A && c <= 0x0D7E {
      return true
    }
    // Modern dependent vowel signs, virama, anusvara, visarga.
    return (c >= 0x0D3E && c <= 0x0D43)
      || (c >= 0x0D46 && c <= 0x0D48)
      || (c >= 0x0D4A && c <= 0x0D4D)
      || c == 0x0D57
      || c == 0x0D02
      || c == 0x0D03
  }

  /// True when a single VMH1 class should be eligible in offline handwriting recognition.
  static func isModernMalayalamClass(_ text: String) -> Bool {
    return isModernMalayalamCandidate(text) && !obscureClasses.contains(text)
  }

  private static func isWordStart(_ left: String?) -> Bool {
    guard let left = left, let last = left.utf16.last else {
      return true
    }
    return last < 0x0D00 || last > 0x0D7F
  }

  private static func lastNonSpaceChar(_ left: String?) -> UInt16 {
    guard let left = left, let last = left.utf16.last else {
      return 0
    }
    return last
  }

  private static func convRelu(
    _ l: Layer,
    cin: Int,
    h: Int,
    w: Int,
    input: [Float],
    out: inout [Float]
  ) {
    let cout = l.outCh
    let hw = h * w
    for oc in 0..<cout {
      let oBase = oc * hw
      let bias = l.bias[oc]
      let sc = l.scale[oc]
      for i in oBase..<(oBase + hw) {
        out[i] = bias
      }
      let wOc = oc * cin * 9
      for ic in 0..<cin {
        let iBase = ic * hw
        let wIc = wOc + ic * 9
        for ky in 0..<3 {
          let dy = ky - 1
          let y0 = dy < 0 ? 1 : 0
          let y1 = dy > 0 ? h - 1 : h
          let wRow = wIc + ky * 3
          for kx in 0..<3 {
            let qv = l.q[wRow + kx]
            if qv == 0 {
              continue
            }
            let wv = Float(qv) * sc
            let dx = kx - 1
            let x0 = dx < 0 ? 1 : 0
            let x1 = dx > 0 ? w - 1 : w
            for y in y0..<y1 {
              let orIdx = oBase + y * w
              let irIdx = iBase + (y + dy) * w
              for x in x0..<x1 {
                out[orIdx + x] += wv * input[irIdx + x + dx]
              }
            }
          }
        }
      }
      for i in oBase..<(oBase + hw) {
        if out[i] < 0 {
          out[i] = 0
        }
      }
    }
  }

  private static func maxPool2(
    c: Int,
    h: Int,
    w: Int,
    input: [Float],
    out: inout [Float]
  ) {
    let h2 = h / 2
    let w2 = w / 2
    let inHW = h * w
    let outHW = h2 * w2
    for ch in 0..<c {
      let ib = ch * inHW
      let ob = ch * outHW
      for y in 0..<h2 {
        let r0 = ib + (2 * y) * w
        let r1 = r0 + w
        let orIdx = ob + y * w2
        for x in 0..<w2 {
          let a = max(input[r0 + 2 * x], input[r0 + 2 * x + 1])
          let b = max(input[r1 + 2 * x], input[r1 + 2 * x + 1])
          out[orIdx + x] = max(a, b)
        }
      }
    }
  }
}
