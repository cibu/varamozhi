import Foundation

/// Classifies a single continuous stroke starting on an `a-z` key as either QWERTY glide typing
/// (`modeGlide`) or Malayalam handwriting (`modeHandwriting`), and flags borderline strokes as
/// `ambiguous` so auto-accept stays suppressed and both candidate sets are shown immediately.
///
/// Uses scale-invariant resampled geometry (aspect ratio, normalized key-grid extent, tortuosity,
/// cumulative and net signed turning angle, smooth-curvature fraction, self-intersections, and
/// endpoint closure) combined with both decoders' confidence.
/// Port of Android `StrokeIntent.java` (v1.65.13) with exact algorithmic parity.
enum StrokeIntent {
  static let modeGlide = 0
  static let modeHandwriting = 1

  private static let resampleN = 40
  private static let pi = Float.pi
  private static let twoPi = Float(2.0 * Double.pi)

  /// Weight of each number of `describe(_:_:)`: a logistic regression on 3,000 real and made-up
  /// glides and 1,500 drawn letters laid over the keys (`scripts/fit_stroke_intent.py`).
  private static let weights: [Float] = [
    4.4981, -0.9501, -0.7644, -0.5548, 0.4152, 0.0623, 1.2856,
    -0.8208, -0.0844, 0.4958, 0.6397, 4.5463, -1.1034, -3.7171,
    0.1957, 0.1992, 0.5081,
  ]
  private static let bias: Float = -1.4808
  /// From here on a stroke is taken for a letter: two glides in a thousand get there.
  private static let hwThreshold: Float = 0.25
  /// Margin around `hwThreshold` within which auto-accept is suppressed.
  private static let ambiguousMargin: Float = 0.90
  /// Below this the drawn letter is not even offered.
  private static let clearlyGlide: Float = -2.5

  private static let minScore: Float = -1.0
  private static let maxScore: Float = 12.0
  /// From here on the numbers of `describe(_:_:)` are about the drawn letter.
  private static let letterNumbers = 14

  struct Features: Equatable {
    let pathLenPx: Float
    let aspect: Float // bw / bh in pixels (wide for glides, compact/tall for glyphs)
    let normW: Float // bounding width in QWERTY key-column units
    let normH: Float // bounding height in QWERTY row-pitch units
    let tortuosity: Float // pathLen / diag
    let closedRatio: Float // chord(start, end) / pathLen
    let totalTurnRad: Float // sum |dtheta| over smoothed resampled tangents
    let netTurnRad: Float // |sum dtheta| (large for loops/spirals, cancels on zig-zags)
    let smoothCurveFrac: Float // fraction of steps turning smoothly in [0.10, 0.72] rad
    let selfIntersections: Int // capped at 6
    let distinctKeys: Int
  }

  struct Decision: Equatable {
    let primary: Int
    /// Close enough to call that nothing is entered unasked and both are offered.
    let ambiguous: Bool
    /// Above zero for handwriting, below for a glide.
    let hwLogOdds: Float

    /// True when the drawn letter is worth offering beside the glided word.
    var isPlausiblyDrawn: Bool {
      return hwLogOdds > StrokeIntent.clearlyGlide
    }
  }

  static func extract(
    pxX: [Float],
    pxY: [Float],
    normX: [Float],
    normY: [Float],
    count: Int,
    distinctKeys: Int
  ) -> Features {
    let n = min(count, min(pxX.count, min(pxY.count, min(normX.count, normY.count))))
    if n < 2 {
      return Features(
        pathLenPx: 0.0,
        aspect: 1.0,
        normW: 0.0,
        normH: 0.0,
        tortuosity: 1.0,
        closedRatio: 1.0,
        totalTurnRad: 0.0,
        netTurnRad: 0.0,
        smoothCurveFrac: 0.0,
        selfIntersections: 0,
        distinctKeys: distinctKeys
      )
    }
    var cum = [Float](repeating: 0.0, count: n)
    var minX = pxX[0]
    var maxX = pxX[0]
    var minY = pxY[0]
    var maxY = pxY[0]
    var nMinX = normX[0]
    var nMaxX = normX[0]
    var nMinY = normY[0]
    var nMaxY = normY[0]
    for i in 1..<n {
      cum[i] =
        cum[i - 1]
        + Float(Foundation.hypot(Double(pxX[i] - pxX[i - 1]), Double(pxY[i] - pxY[i - 1])))
      if pxX[i] < minX { minX = pxX[i] }
      if pxX[i] > maxX { maxX = pxX[i] }
      if pxY[i] < minY { minY = pxY[i] }
      if pxY[i] > maxY { maxY = pxY[i] }
      if normX[i] < nMinX { nMinX = normX[i] }
      if normX[i] > nMaxX { nMaxX = normX[i] }
      if normY[i] < nMinY { nMinY = normY[i] }
      if normY[i] > nMaxY { nMaxY = normY[i] }
    }
    let total = cum[n - 1]
    let bw = max(1.0, maxX - minX)
    let bh = max(1.0, maxY - minY)
    let diag = max(1.0, Float(Foundation.hypot(Double(bw), Double(bh))))
    let chord = Float(Foundation.hypot(Double(pxX[n - 1] - pxX[0]), Double(pxY[n - 1] - pxY[0])))
    if total < 1.0 {
      return Features(
        pathLenPx: total,
        aspect: bw / bh,
        normW: nMaxX - nMinX,
        normH: nMaxY - nMinY,
        tortuosity: 1.0,
        closedRatio: 1.0,
        totalTurnRad: 0.0,
        netTurnRad: 0.0,
        smoothCurveFrac: 0.0,
        selfIntersections: 0,
        distinctKeys: distinctKeys
      )
    }

    // Uniformly resample to resampleN points so touch-sampling jitter does not inflate curvature.
    var rx = [Float](repeating: 0.0, count: resampleN)
    var ry = [Float](repeating: 0.0, count: resampleN)
    rx[0] = pxX[0]
    ry[0] = pxY[0]
    rx[resampleN - 1] = pxX[n - 1]
    ry[resampleN - 1] = pxY[n - 1]
    var src = 1
    for k in 1..<(resampleN - 1) {
      let target = total * Float(k) / Float(resampleN - 1)
      while src < n - 1 && cum[src] < target {
        src += 1
      }
      let seg = max(1e-5, cum[src] - cum[src - 1])
      let u = max(0.0, min(1.0, (target - cum[src - 1]) / seg))
      rx[k] = pxX[src - 1] + (pxX[src] - pxX[src - 1]) * u
      ry[k] = pxY[src - 1] + (pxY[src] - pxY[src - 1]) * u
    }

    // Turning angles over a 2-step tangent chord (smooths 1-step finger wobble).
    var totalTurn: Float = 0.0
    var signedTurn: Float = 0.0
    var smoothSteps = 0
    var angleSteps = 0
    var prevAng: Float = 0.0
    var hasPrev = false
    for i in 0..<(resampleN - 2) {
      let vx = rx[i + 2] - rx[i]
      let vy = ry[i + 2] - ry[i]
      if vx * vx + vy * vy < 1e-4 {
        continue
      }
      let ang = Float(Foundation.atan2(Double(vy), Double(vx)))
      if hasPrev {
        var d = ang - prevAng
        while d > pi { d -= twoPi }
        while d < -pi { d += twoPi }
        let ad = abs(d)
        totalTurn += ad
        signedTurn += d
        if ad >= 0.10 && ad <= 0.72 {
          smoothSteps += 1
        }
        angleSteps += 1
      }
      prevAng = ang
      hasPrev = true
    }
    let smoothFrac: Float = angleSteps > 0 ? (Float(smoothSteps) / Float(angleSteps)) : 0.0

    var xings = 0
    var i = 0
    while i < resampleN - 4 && xings < 6 {
      var j = i + 3
      while j < resampleN - 1 && xings < 6 {
        if !(i == 0 && j == resampleN - 2) {
          if segmentsIntersect(
            ax: rx[i], ay: ry[i], bx: rx[i + 1], by: ry[i + 1],
            cx: rx[j], cy: ry[j], dx: rx[j + 1], dy: ry[j + 1]
          ) {
            xings += 1
          }
        }
        j += 1
      }
      i += 1
    }

    return Features(
      pathLenPx: total,
      aspect: bw / bh,
      normW: nMaxX - nMinX,
      normH: nMaxY - nMinY,
      tortuosity: total / diag,
      closedRatio: chord / total,
      totalTurnRad: totalTurn,
      netTurnRad: abs(signedTurn),
      smoothCurveFrac: smoothFrac,
      selfIntersections: xings,
      distinctKeys: distinctKeys
    )
  }

  private static func segmentsIntersect(
    ax: Float, ay: Float, bx: Float, by: Float,
    cx: Float, cy: Float, dx: Float, dy: Float
  ) -> Bool {
    let d1 = cross(ox: cx, oy: cy, ax: dx, ay: dy, bx: ax, by: ay)
    let d2 = cross(ox: cx, oy: cy, ax: dx, ay: dy, bx: bx, by: by)
    if (d1 >= 0.0 && d2 >= 0.0) || (d1 <= 0.0 && d2 <= 0.0) {
      return false
    }
    let d3 = cross(ox: ax, oy: ay, ax: bx, ay: by, bx: cx, by: cy)
    let d4 = cross(ox: ax, oy: ay, ax: bx, ay: by, bx: dx, by: dy)
    return (d3 > 0.0 && d4 < 0.0) || (d3 < 0.0 && d4 > 0.0)
  }

  private static func cross(
    ox: Float, oy: Float, ax: Float, ay: Float, bx: Float, by: Float
  ) -> Float {
    return (ax - ox) * (by - oy) - (ay - oy) * (bx - ox)
  }

  /// What the two ways of reading a stroke made of it.
  final class Evidence {
    /// The glide decoder has words for it...
    var words: Bool
    /// ... would enter the first one unasked...
    var sure: Bool
    /// ... and that word is this far from the stroke, in sixteenths of a nat, ...
    var fit16: Int
    /// ... and goes over so many keys.
    var letters: Int
    /// The letter reader has letters for it,
    var drawn: Bool
    /// ... with these chances and this score for the best two.
    var chance: Float
    var nextChance: Float
    var score: Float

    init(
      words: Bool = false,
      sure: Bool = false,
      fit16: Int = 999,
      letters: Int = 0,
      drawn: Bool = false,
      chance: Float = 0.0,
      nextChance: Float = 0.0,
      score: Float = 0.0
    ) {
      self.words = words
      self.sure = sure
      self.fit16 = fit16
      self.letters = letters
      self.drawn = drawn
      self.chance = chance
      self.nextChance = nextChance
      self.score = score
    }

    static func of(
      glide: GlideDecoder.Result?,
      drawn: HandwritingRecognizer.Result?
    ) -> Evidence {
      let e = Evidence()
      if let glide, !glide.isEmpty {
        e.words = true
        e.sure = glide.autoAccept
        e.fit16 = glide.bestFit16
        e.letters = glide.bestKeyLen
      }
      if let drawn, !drawn.isEmpty {
        e.drawn = true
        e.chance = drawn.candidates[0].probability
        e.nextChance = drawn.candidates.count > 1 ? drawn.candidates[1].probability : 0.0
        e.score = drawn.candidates[0].score
      }
      return e
    }
  }

  /// The numbers that decide, shape first, then the glide, then the letter; see `weights`.
  static func describe(_ f: Features, _ e: Evidence) -> [Float] {
    let fit = Float(min(e.fit16, 500)) / 100.0
    return [
      f.smoothCurveFrac,
      min(f.normW, 8.5),
      min(f.normH, 3.0),
      min(f.aspect, 5.5),
      min(f.tortuosity, 6.0),
      f.closedRatio,
      min(f.totalTurnRad, 30.0) / 10.0,
      min(f.netTurnRad, 20.0) / 10.0,
      Float(f.selfIntersections),
      Float(f.distinctKeys) / 10.0,
      fit,
      fit / Float(max(1, e.letters)),
      e.sure ? 1.0 : 0.0,
      Float(e.letters) / 10.0,
      e.chance,
      max(0.0, e.chance - e.nextChance),
      max(minScore, min(maxScore, e.score)),
    ]
  }

  private static func logOdds(_ f: Features, _ e: Evidence) -> Float {
    let x = describe(f, e)
    var z = bias
    for i in 0..<x.count {
      z += weights[i] * x[i]
    }
    return z
  }

  /// True when the stroke is a glide whatever letter it may look like, so that the letter reader
  /// need not be asked: the decision would be the same, only later.
  static func isGlideAnyway(_ f: Features, glide: Evidence) -> Bool {
    let likeliest = Evidence(
      words: glide.words,
      sure: glide.sure,
      fit16: glide.fit16,
      letters: glide.letters,
      drawn: true,
      chance: 1.0,
      nextChance: 0.0,
      score: maxScore
    )
    return glide.words && logOdds(f, likeliest) <= clearlyGlide
  }

  static func classify(_ f: Features, _ e: Evidence) -> Decision {
    if !e.drawn {
      return Decision(primary: modeGlide, ambiguous: false, hwLogOdds: -8.0)
    }
    if !e.words {
      // Avoid popping open the handwriting pad on an unrecognized straight, wide accidental swipe.
      let plausible =
        f.smoothCurveFrac >= 0.22
        || e.chance >= 0.50
        || e.score >= 4.0
        || (f.closedRatio < 0.25 && f.totalTurnRad >= 4.0 && f.normW <= 4.0)
      return Decision(
        primary: plausible ? modeHandwriting : modeGlide,
        ambiguous: false,
        hwLogOdds: plausible ? 8.0 : -4.0
      )
    }
    let z = logOdds(f, e)
    return Decision(
      primary: z >= hwThreshold ? modeHandwriting : modeGlide,
      ambiguous: abs(z - hwThreshold) < ambiguousMargin,
      hwLogOdds: z
    )
  }
}
