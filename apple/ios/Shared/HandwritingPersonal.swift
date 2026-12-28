import Foundation

/// Compact on-device handwriting prototype memory (strictly private, cleared by Forget).
///
/// Stores up to `maxPrototypes` recent L2-normalized `int8`-quantized CNN embeddings paired with
/// the Malayalam character the owner chose for that drawing (~19 KB max). At recognition time,
/// matching prototypes add a smooth cosine-similarity boost so the keyboard adapts to the owner's
/// personal stroke quirks after a single correction.
final class HandwritingPersonal {
  private static let magic: Int32 = 0x32504856 // "VHP2" little-endian (128-dim v2 CNN embeddings)
  static let maxPrototypes = 192
  static let embDim = 128
  private static let cosThreshold: Float = 0.56
  private static let boostWeight: Float = 5.2

  private struct Proto {
    let text: String
    let vec: [Int8] // length embDim, unit vector scaled by 127
  }

  private let lock = NSLock()
  private var protos: [Proto] = []
  private var versionValue: Int = 0

  init() {}

  var isEmpty: Bool {
    lock.lock()
    defer { lock.unlock() }
    return protos.isEmpty
  }

  var size: Int {
    lock.lock()
    defer { lock.unlock() }
    return protos.count
  }

  var version: Int {
    lock.lock()
    defer { lock.unlock() }
    return versionValue
  }

  func clear() {
    lock.lock()
    defer { lock.unlock() }
    if !protos.isEmpty {
      protos.removeAll()
      versionValue += 1
    }
  }

  /// Records one confirmed `(embedding, chosenText)` pair (LRU-evicted past 192 entries).
  @discardableResult
  func observe(_ text: String, embedding: [Float]) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if text.isEmpty || embedding.count != HandwritingPersonal.embDim {
      return false
    }
    guard let q = HandwritingPersonal.quantizeUnit(embedding) else {
      return false
    }
    // Replace a near-duplicate prototype for the same character instead of filling the ring buffer.
    var i = protos.count - 1
    while i >= 0 {
      let p = protos[i]
      if p.text == text && HandwritingPersonal.cosine(q, p.vec) >= 0.94 {
        protos.remove(at: i)
        break
      }
      i -= 1
    }
    protos.append(Proto(text: text, vec: q))
    while protos.count > HandwritingPersonal.maxPrototypes {
      protos.removeFirst()
    }
    versionValue += 1
    return true
  }

  /// Computes per-character logit boosts for the given raw embedding (`nil` if none match).
  func boosts(for embedding: [Float]) -> [String: Float]? {
    lock.lock()
    defer { lock.unlock() }
    if protos.isEmpty || embedding.count != HandwritingPersonal.embDim {
      return nil
    }
    guard let q = HandwritingPersonal.quantizeUnit(embedding) else {
      return nil
    }
    var out: [String: Float]? = nil
    for p in protos {
      let cos = HandwritingPersonal.cosine(q, p.vec)
      if cos <= HandwritingPersonal.cosThreshold {
        continue
      }
      let boost = HandwritingPersonal.boostWeight
        * (cos - HandwritingPersonal.cosThreshold)
        / (1.0 - HandwritingPersonal.cosThreshold)
      if out == nil {
        out = [:]
        out?.reserveCapacity(8)
      }
      if let prev = out?[p.text] {
        if boost > prev {
          out?[p.text] = boost
        }
      } else {
        out?[p.text] = boost
      }
    }
    return out
  }

  /// Serializes prototypes into the `VHP2` little-endian binary format (empty `Data` when empty).
  func toBytes() -> [UInt8] {
    lock.lock()
    defer { lock.unlock() }
    if protos.isEmpty {
      return []
    }
    var out: [UInt8] = []
    out.reserveCapacity(8 + protos.count * (HandwritingPersonal.embDim + 8))
    HandwritingPersonal.appendI32LE(&out, HandwritingPersonal.magic)
    HandwritingPersonal.appendI32LE(&out, Int32(protos.count))
    for p in protos {
      let tb = Array(p.text.utf8)
      if tb.count > 255 {
        continue
      }
      out.append(UInt8(tb.count))
      out.append(contentsOf: tb)
      for v in p.vec {
        out.append(UInt8(bitPattern: v))
      }
    }
    return out
  }

  func toData() -> Data {
    let bytes = toBytes()
    return Data(bytes)
  }

  static func fromBytes(_ bytes: [UInt8]) -> HandwritingPersonal {
    let hp = HandwritingPersonal()
    if bytes.count < 8 {
      return hp
    }
    let magic = readI32LE(bytes, at: 0)
    if magic != HandwritingPersonal.magic {
      return hp
    }
    let rawCount = Int(readI32LE(bytes, at: 4))
    let count = min(HandwritingPersonal.maxPrototypes, max(0, rawCount))
    var pos = 8
    for _ in 0..<count {
      if pos + 1 > bytes.count {
        break
      }
      let len = Int(bytes[pos])
      pos += 1
      if len == 0 || pos + len + HandwritingPersonal.embDim > bytes.count {
        break
      }
      let text = String(decoding: bytes[pos..<(pos + len)], as: UTF8.self)
      pos += len
      var vec = [Int8](repeating: 0, count: HandwritingPersonal.embDim)
      for k in 0..<HandwritingPersonal.embDim {
        vec[k] = Int8(bitPattern: bytes[pos + k])
      }
      pos += HandwritingPersonal.embDim
      hp.protos.append(Proto(text: text, vec: vec))
    }
    return hp
  }

  static func fromData(_ data: Data) -> HandwritingPersonal {
    if data.count < 8 {
      return HandwritingPersonal()
    }
    let bytes: [UInt8] = data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return [] }
      return Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: raw.count))
    }
    return fromBytes(bytes)
  }

  private static func quantizeUnit(_ emb: [Float]) -> [Int8]? {
    var norm2 = 0.0
    for i in 0..<HandwritingPersonal.embDim {
      let d = Double(emb[i])
      norm2 += d * d
    }
    if norm2 < 1e-8 {
      return nil
    }
    let inv = Float(127.0 / norm2.squareRoot())
    var q = [Int8](repeating: 0, count: HandwritingPersonal.embDim)
    for i in 0..<HandwritingPersonal.embDim {
      let v = Int((emb[i] * inv + 0.5).rounded(.down))
      q[i] = Int8(max(-127, min(127, v)))
    }
    return q
  }

  private static func cosine(_ a: [Int8], _ b: [Int8]) -> Float {
    var dot = 0
    for i in 0..<HandwritingPersonal.embDim {
      dot += Int(a[i]) * Int(b[i])
    }
    return Float(dot) * (1.0 / (127.0 * 127.0))
  }

  private static func appendI32LE(_ out: inout [UInt8], _ v: Int32) {
    let u = UInt32(bitPattern: v)
    out.append(UInt8(u & 0xFF))
    out.append(UInt8((u >> 8) & 0xFF))
    out.append(UInt8((u >> 16) & 0xFF))
    out.append(UInt8((u >> 24) & 0xFF))
  }

  private static func readI32LE(_ bytes: [UInt8], at pos: Int) -> Int32 {
    let u: UInt32 =
      UInt32(bytes[pos])
      | (UInt32(bytes[pos + 1]) << 8)
      | (UInt32(bytes[pos + 2]) << 16)
      | (UInt32(bytes[pos + 3]) << 24)
    return Int32(bitPattern: u)
  }
}
