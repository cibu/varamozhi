import Foundation

/// Per-key Gaussian touch drift calibration packed in exactly 208 bytes (26 keys × 8 bytes).
///
/// One-handed thumb typing introduces systematic per-key offsets (typically 0.10 to 0.25 key
/// widths) that depend on hand size, thumb posture, and key position. This class maintains an
/// online exponential moving average of `(muX, muY, sigmaX, sigmaY, count)` per Latin key
/// (`a..z`), shrunk hierarchically toward the writer's global thumb offset and toward zero
/// when observations are scarce.
///
/// Nothing ever leaves the device. Port of Android `TouchCalibration.java` with bit-identical
/// 208-byte little-endian binary serialization.
final class TouchCalibration {
  static let keyCount = 26
  static let bytesPerKey = 8
  static let byteSize = keyCount * bytesPerKey // 208 bytes exact

  static let defaultSigma: Float = 0.25
  static let minSigma: Float = 0.12
  static let maxSigma: Float = 0.55
  static let maxMu: Float = 0.35
  static let maxObs: Float = 0.65

  private static let keyPriorN: Float = 6.0
  private static let globalPriorN: Float = 16.0
  private static let steadyAlpha: Float = 0.05
  private static let maxCount = 65535

  /// Lock-free immutable view read by `GlideDecoder` and keyboard touch hit-testing.
  struct Snapshot: Equatable {
    static let identity = Snapshot(
      muX: [Float](repeating: 0, count: TouchCalibration.keyCount),
      muY: [Float](repeating: 0, count: TouchCalibration.keyCount),
      sigmaX: [Float](repeating: TouchCalibration.defaultSigma, count: TouchCalibration.keyCount),
      sigmaY: [Float](repeating: TouchCalibration.defaultSigma, count: TouchCalibration.keyCount),
      active: false
    )

    /// Effective shrunk mean touch offset (key-width / key-row units) per key `a..z`.
    let muX: [Float]
    let muY: [Float]
    /// Effective shrunk touch standard deviation per key `a..z`.
    let sigmaX: [Float]
    let sigmaY: [Float]
    /// True when at least one key has calibrated observations.
    let active: Bool
  }

  private var muX = [Float](repeating: 0, count: keyCount)
  private var muY = [Float](repeating: 0, count: keyCount)
  private var varX = [Float](repeating: defaultSigma * defaultSigma, count: keyCount)
  private var varY = [Float](repeating: defaultSigma * defaultSigma, count: keyCount)
  private var count = [Int](repeating: 0, count: keyCount)
  private var _totalCount = 0
  private var _version = 0

  init() {
    resetArrays()
  }

  private func resetArrays() {
    let defVar = TouchCalibration.defaultSigma * TouchCalibration.defaultSigma
    for i in 0..<TouchCalibration.keyCount {
      muX[i] = 0
      muY[i] = 0
      varX[i] = defVar
      varY[i] = defVar
      count[i] = 0
    }
    _totalCount = 0
  }

  var version: Int { _version }

  var totalCount: Int { _totalCount }

  func countOf(_ keyIdx: Int) -> Int {
    return (keyIdx >= 0 && keyIdx < TouchCalibration.keyCount) ? count[keyIdx] : 0
  }

  var isEmpty: Bool { _totalCount == 0 }

  func clear() {
    if _totalCount > 0 {
      resetArrays()
      _version += 1
    }
  }

  /// Records one confirmed touch offset `(dx, dy)` (in key-width / key-row units from the
  /// geometric center of `keyIdx`). Wild outliers outside `maxObs` are ignored so an
  /// accidental neighbor touch never corrupts calibration.
  @discardableResult
  func observe(keyIdx: Int, dx: Float, dy: Float) -> Bool {
    if keyIdx < 0 || keyIdx >= TouchCalibration.keyCount {
      return false
    }
    if dx.isNaN || dy.isNaN || abs(dx) > TouchCalibration.maxObs
      || abs(dy) > TouchCalibration.maxObs
    {
      return false
    }
    let n = count[keyIdx]
    let alpha: Float = n < 20 ? (1.0 / Float(n + 2)) : TouchCalibration.steadyAlpha
    let mx = TouchCalibration.clamp(
      muX[keyIdx] + alpha * (dx - muX[keyIdx]), -TouchCalibration.maxMu, TouchCalibration.maxMu)
    let my = TouchCalibration.clamp(
      muY[keyIdx] + alpha * (dy - muY[keyIdx]), -TouchCalibration.maxMu, TouchCalibration.maxMu)
    let ex = dx - mx
    let ey = dy - my
    let minV = TouchCalibration.minSigma * TouchCalibration.minSigma
    let maxV = TouchCalibration.maxSigma * TouchCalibration.maxSigma
    muX[keyIdx] = mx
    muY[keyIdx] = my
    varX[keyIdx] = TouchCalibration.clamp(varX[keyIdx] + alpha * (ex * ex - varX[keyIdx]), minV, maxV)
    varY[keyIdx] = TouchCalibration.clamp(varY[keyIdx] + alpha * (ey * ey - varY[keyIdx]), minV, maxV)
    if n < TouchCalibration.maxCount {
      count[keyIdx] = n + 1
      _totalCount += 1
    }
    _version += 1
    return true
  }

  @discardableResult
  func observe(lowerAscii: UInt8, dx: Float, dy: Float) -> Bool {
    return observe(keyIdx: Int(lowerAscii) - Int(UInt8(ascii: "a")), dx: dx, dy: dy)
  }

  @discardableResult
  func observe(char: Unicode.Scalar, dx: Float, dy: Float) -> Bool {
    guard char.value >= 0x61 && char.value <= 0x7A else { return false }
    return observe(keyIdx: Int(char.value - 0x61), dx: dx, dy: dy)
  }

  /// Builds a lock-free snapshot with hierarchical empirical-Bayes shrinkage: each key shrinks
  /// toward the writer's global thumb offset, which in turn shrinks toward zero until enough
  /// observations accumulate.
  func snapshot() -> Snapshot {
    if _totalCount == 0 {
      return Snapshot.identity
    }
    var sumX: Float = 0
    var sumY: Float = 0
    var sumN = 0
    for i in 0..<TouchCalibration.keyCount {
      if count[i] > 0 {
        sumX += muX[i] * Float(count[i])
        sumY += muY[i] * Float(count[i])
        sumN += count[i]
      }
    }
    let gScale: Float = sumN > 0 ? (Float(sumN) / (Float(sumN) + TouchCalibration.globalPriorN)) : 0
    let gMuX: Float = sumN > 0 ? (sumX / Float(sumN)) * gScale : 0
    let gMuY: Float = sumN > 0 ? (sumY / Float(sumN)) * gScale : 0

    var outMx = [Float](repeating: 0, count: TouchCalibration.keyCount)
    var outMy = [Float](repeating: 0, count: TouchCalibration.keyCount)
    var outSx = [Float](repeating: 0, count: TouchCalibration.keyCount)
    var outSy = [Float](repeating: 0, count: TouchCalibration.keyCount)
    for i in 0..<TouchCalibration.keyCount {
      let n = Float(count[i])
      let denom = n + TouchCalibration.keyPriorN
      outMx[i] = TouchCalibration.clamp(
        (n * muX[i] + TouchCalibration.keyPriorN * gMuX) / denom,
        -TouchCalibration.maxMu,
        TouchCalibration.maxMu
      )
      outMy[i] = TouchCalibration.clamp(
        (n * muY[i] + TouchCalibration.keyPriorN * gMuY) / denom,
        -TouchCalibration.maxMu,
        TouchCalibration.maxMu
      )
      let w = n / denom
      let sx = varX[i].squareRoot()
      let sy = varY[i].squareRoot()
      outSx[i] = TouchCalibration.clamp(
        TouchCalibration.defaultSigma + (sx - TouchCalibration.defaultSigma) * w,
        TouchCalibration.minSigma,
        TouchCalibration.maxSigma
      )
      outSy[i] = TouchCalibration.clamp(
        TouchCalibration.defaultSigma + (sy - TouchCalibration.defaultSigma) * w,
        TouchCalibration.minSigma,
        TouchCalibration.maxSigma
      )
    }
    return Snapshot(muX: outMx, muY: outMy, sigmaX: outSx, sigmaY: outSy, active: true)
  }

  /// Serializes all 26 keys into an exact 208-byte array (little-endian).
  func toBytes() -> [UInt8] {
    var out = [UInt8](repeating: 0, count: TouchCalibration.byteSize)
    for i in 0..<TouchCalibration.keyCount {
      let off = i * TouchCalibration.bytesPerKey
      let mx = TouchCalibration.javaRound(
        TouchCalibration.clamp(muX[i], -TouchCalibration.maxMu, TouchCalibration.maxMu) * 1000.0)
      let my = TouchCalibration.javaRound(
        TouchCalibration.clamp(muY[i], -TouchCalibration.maxMu, TouchCalibration.maxMu) * 1000.0)
      let sx = TouchCalibration.javaRound(
        TouchCalibration.clamp(
          varX[i].squareRoot(), TouchCalibration.minSigma, TouchCalibration.maxSigma) * 250.0)
      let sy = TouchCalibration.javaRound(
        TouchCalibration.clamp(
          varY[i].squareRoot(), TouchCalibration.minSigma, TouchCalibration.maxSigma) * 250.0)
      let n = max(0, min(TouchCalibration.maxCount, count[i]))
      let mxU = UInt16(bitPattern: Int16(truncatingIfNeeded: mx))
      let myU = UInt16(bitPattern: Int16(truncatingIfNeeded: my))
      out[off] = UInt8(mxU & 0xFF)
      out[off + 1] = UInt8((mxU >> 8) & 0xFF)
      out[off + 2] = UInt8(myU & 0xFF)
      out[off + 3] = UInt8((myU >> 8) & 0xFF)
      out[off + 4] = UInt8(sx & 0xFF)
      out[off + 5] = UInt8(sy & 0xFF)
      out[off + 6] = UInt8(n & 0xFF)
      out[off + 7] = UInt8((n >> 8) & 0xFF)
    }
    return out
  }

  /// Serializes all 26 keys into an exact 208-byte `Data` blob.
  func toData() -> Data {
    return Data(toBytes())
  }

  /// Restores from a 208-byte array; malformed or wrong-size input returns an empty calibration.
  static func fromBytes(_ data: [UInt8]?) -> TouchCalibration {
    let cal = TouchCalibration()
    guard let data, data.count == byteSize else { return cal }
    var total = 0
    for i in 0..<keyCount {
      let off = i * bytesPerKey
      let mxU = UInt16(data[off]) | (UInt16(data[off + 1]) << 8)
      let myU = UInt16(data[off + 2]) | (UInt16(data[off + 3]) << 8)
      let mx = Int16(bitPattern: mxU)
      let my = Int16(bitPattern: myU)
      let sx = Int(data[off + 4])
      let sy = Int(data[off + 5])
      let n = Int(data[off + 6]) | (Int(data[off + 7]) << 8)
      cal.muX[i] = clamp(Float(mx) / 1000.0, -maxMu, maxMu)
      cal.muY[i] = clamp(Float(my) / 1000.0, -maxMu, maxMu)
      let sxf = clamp(sx > 0 ? Float(sx) / 250.0 : defaultSigma, minSigma, maxSigma)
      let syf = clamp(sy > 0 ? Float(sy) / 250.0 : defaultSigma, minSigma, maxSigma)
      cal.varX[i] = sxf * sxf
      cal.varY[i] = syf * syf
      cal.count[i] = n
      total += n
    }
    cal._totalCount = total
    return cal
  }

  /// Restores from a 208-byte `Data` blob; malformed or wrong-size input returns an empty calibration.
  static func fromData(_ data: Data?) -> TouchCalibration {
    guard let data, data.count == byteSize else { return TouchCalibration() }
    return fromBytes([UInt8](data))
  }

  /// Atomically writes calibration data to `url`, removing the file if empty.
  func save(to url: URL) throws {
    if isEmpty {
      if FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
      }
      return
    }
    try toData().write(to: url, options: .atomic)
  }

  /// Loads calibration data from `url`, returning an empty calibration if missing or invalid.
  static func load(from url: URL) -> TouchCalibration {
    guard let data = try? Data(contentsOf: url) else { return TouchCalibration() }
    return fromData(data)
  }

  private static func javaRound(_ x: Float) -> Int {
    return Int((x + 0.5).rounded(.down))
  }

  private static func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
    return v < lo ? lo : (v > hi ? hi : v)
  }
}
