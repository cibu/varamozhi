import Foundation

/// Zero-copy, little-endian read-only buffer views backed by an `mmap`'d `NSData` mapping.
///
/// iOS Keyboard Extensions face a strict ~48 to 60 MB dirty-memory Jetsam ceiling. Keeping large
/// read-only model tables (`mozhi_glide_model.bin`, `mozhi_translit_model.bin`,
/// `swipe_reader.bin`, `mozhi_handwriting_model.bin`, `english_quiet_words.bin`) inside clean
/// file-backed `mmap` pages lets the extension run the full 300k-word bilingual stack using
/// minimal dirty heap RAM while matching Java `ByteBuffer.order(LITTLE_ENDIAN)` bit for bit.
final class MappedFile: @unchecked Sendable {
  private let storage: NSData
  let count: Int
  let rawBuffer: UnsafeRawBufferPointer

  init(contentsOf url: URL) throws {
    let ns = try NSData(contentsOf: url, options: .mappedIfSafe)
    self.storage = ns
    self.count = ns.length
    self.rawBuffer = UnsafeRawBufferPointer(start: ns.bytes, count: ns.length)
  }

  init(data: Data) {
    let ns = NSData(data: data)
    self.storage = ns
    self.count = ns.length
    self.rawBuffer = UnsafeRawBufferPointer(start: ns.bytes, count: ns.length)
  }

  @inline(__always)
  func u8(at byteOffset: Int) -> UInt8 {
    rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: UInt8.self)
  }

  @inline(__always)
  func i8(at byteOffset: Int) -> Int8 {
    rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: Int8.self)
  }

  @inline(__always)
  func u16LE(at byteOffset: Int) -> UInt16 {
    UInt16(littleEndian: rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: UInt16.self))
  }

  @inline(__always)
  func i16LE(at byteOffset: Int) -> Int16 {
    Int16(littleEndian: rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: Int16.self))
  }

  @inline(__always)
  func i32LE(at byteOffset: Int) -> Int32 {
    Int32(littleEndian: rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: Int32.self))
  }

  @inline(__always)
  func u32LE(at byteOffset: Int) -> UInt32 {
    UInt32(littleEndian: rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: UInt32.self))
  }

  @inline(__always)
  func i64LE(at byteOffset: Int) -> Int64 {
    Int64(littleEndian: rawBuffer.loadUnaligned(fromByteOffset: byteOffset, as: Int64.self))
  }

  @inline(__always)
  func f32LE(at byteOffset: Int) -> Float {
    Float(bitPattern: u32LE(at: byteOffset))
  }
}

/// Zero-copy read-only view over `count` `UInt8` values inside a `MappedFile`.
struct MappedUInt8Slice {
  let file: MappedFile?
  let byteOffset: Int
  let count: Int

  static let empty = MappedUInt8Slice(file: nil, byteOffset: 0, count: 0)

  var isEmpty: Bool { count == 0 }

  @inline(__always)
  subscript(_ index: Int) -> UInt8 {
    file!.u8(at: byteOffset + index)
  }
}

/// Zero-copy read-only view over `count` signed `Int8` values inside a `MappedFile`.
struct MappedInt8Slice {
  let file: MappedFile?
  let byteOffset: Int
  let count: Int

  static let empty = MappedInt8Slice(file: nil, byteOffset: 0, count: 0)

  var isEmpty: Bool { count == 0 }

  @inline(__always)
  subscript(_ index: Int) -> Int8 {
    file!.i8(at: byteOffset + index)
  }
}

/// Zero-copy read-only view over `count` little-endian `UInt16` (UTF-16) values inside a `MappedFile`.
struct MappedUInt16Slice {
  let file: MappedFile?
  let byteOffset: Int
  let count: Int

  static let empty = MappedUInt16Slice(file: nil, byteOffset: 0, count: 0)

  var isEmpty: Bool { count == 0 }

  @inline(__always)
  subscript(_ index: Int) -> UInt16 {
    file!.u16LE(at: byteOffset + (index << 1))
  }

  func string(from start: Int, to end: Int) -> String {
    guard end > start, let file = file else { return "" }
    var units = [UInt16]()
    units.reserveCapacity(end - start)
    var off = byteOffset + (start << 1)
    for _ in start..<end {
      units.append(file.u16LE(at: off))
      off += 2
    }
    return String(utf16CodeUnits: units, count: units.count)
  }

  func copyUnits(from start: Int, to end: Int) -> [UInt16] {
    guard end > start, let file = file else { return [] }
    var units = [UInt16]()
    units.reserveCapacity(end - start)
    var off = byteOffset + (start << 1)
    for _ in start..<end {
      units.append(file.u16LE(at: off))
      off += 2
    }
    return units
  }
}

/// Zero-copy read-only view over `count` little-endian `Int32` values inside a `MappedFile`.
struct MappedInt32Slice {
  let file: MappedFile?
  let byteOffset: Int
  let count: Int

  static let empty = MappedInt32Slice(file: nil, byteOffset: 0, count: 0)

  var isEmpty: Bool { count == 0 }

  @inline(__always)
  subscript(_ index: Int) -> Int32 {
    file!.i32LE(at: byteOffset + (index << 2))
  }

  /// Binary searches a sorted ascending slice for `target`, returning index or `-1`.
  @inline(__always)
  func binarySearch(_ target: Int32) -> Int {
    guard let file = file, count > 0 else { return -1 }
    var lo = 0
    var hi = count - 1
    while lo <= hi {
      let mid = (lo + hi) >> 1
      let v = file.i32LE(at: byteOffset + (mid << 2))
      if v < target {
        lo = mid + 1
      } else if v > target {
        hi = mid - 1
      } else {
        return mid
      }
    }
    return -1
  }
}

/// Zero-copy read-only view over `count` little-endian IEEE-754 `Float` values inside a `MappedFile`.
struct MappedFloatSlice {
  let file: MappedFile?
  let byteOffset: Int
  let count: Int

  static let empty = MappedFloatSlice(file: nil, byteOffset: 0, count: 0)

  var isEmpty: Bool { count == 0 }

  @inline(__always)
  subscript(_ index: Int) -> Float {
    file!.f32LE(at: byteOffset + (index << 2))
  }
}

/// Sequential little-endian binary reader over a `MappedFile`, mirroring Java `ByteBuffer`.
struct BinaryCursor {
  enum ReadError: Error {
    case truncated(String)
    case invalidFormat(String)
  }

  let file: MappedFile
  var position: Int = 0

  var remaining: Int { file.count - position }

  mutating func skip(_ byteCount: Int) throws {
    guard byteCount >= 0 && position + byteCount <= file.count else {
      throw ReadError.truncated("skip(\(byteCount)) at \(position)/\(file.count)")
    }
    position += byteCount
  }

  mutating func readU8() throws -> UInt8 {
    guard position + 1 <= file.count else {
      throw ReadError.truncated("readU8 at \(position)/\(file.count)")
    }
    let v = file.u8(at: position)
    position += 1
    return v
  }

  mutating func readI8() throws -> Int8 {
    guard position + 1 <= file.count else {
      throw ReadError.truncated("readI8 at \(position)/\(file.count)")
    }
    let v = file.i8(at: position)
    position += 1
    return v
  }

  mutating func readU16() throws -> UInt16 {
    guard position + 2 <= file.count else {
      throw ReadError.truncated("readU16 at \(position)/\(file.count)")
    }
    let v = file.u16LE(at: position)
    position += 2
    return v
  }

  mutating func readI16() throws -> Int16 {
    guard position + 2 <= file.count else {
      throw ReadError.truncated("readI16 at \(position)/\(file.count)")
    }
    let v = file.i16LE(at: position)
    position += 2
    return v
  }

  mutating func readI32() throws -> Int32 {
    guard position + 4 <= file.count else {
      throw ReadError.truncated("readI32 at \(position)/\(file.count)")
    }
    let v = file.i32LE(at: position)
    position += 4
    return v
  }

  mutating func readU32() throws -> UInt32 {
    guard position + 4 <= file.count else {
      throw ReadError.truncated("readU32 at \(position)/\(file.count)")
    }
    let v = file.u32LE(at: position)
    position += 4
    return v
  }

  mutating func readF32() throws -> Float {
    guard position + 4 <= file.count else {
      throw ReadError.truncated("readF32 at \(position)/\(file.count)")
    }
    let v = file.f32LE(at: position)
    position += 4
    return v
  }

  mutating func sliceU8(count: Int) throws -> MappedUInt8Slice {
    guard count >= 0 && position + count <= file.count else {
      throw ReadError.truncated("sliceU8(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return .empty }
    let slice = MappedUInt8Slice(file: file, byteOffset: position, count: count)
    position += count
    return slice
  }

  mutating func sliceI8(count: Int) throws -> MappedInt8Slice {
    guard count >= 0 && position + count <= file.count else {
      throw ReadError.truncated("sliceI8(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return .empty }
    let slice = MappedInt8Slice(file: file, byteOffset: position, count: count)
    position += count
    return slice
  }

  mutating func sliceU16(count: Int) throws -> MappedUInt16Slice {
    let bytes = count * 2
    guard count >= 0 && position + bytes <= file.count else {
      throw ReadError.truncated("sliceU16(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return .empty }
    let slice = MappedUInt16Slice(file: file, byteOffset: position, count: count)
    position += bytes
    return slice
  }

  mutating func sliceI32(count: Int) throws -> MappedInt32Slice {
    let bytes = count * 4
    guard count >= 0 && position + bytes <= file.count else {
      throw ReadError.truncated("sliceI32(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return .empty }
    let slice = MappedInt32Slice(file: file, byteOffset: position, count: count)
    position += bytes
    return slice
  }

  mutating func sliceF32(count: Int) throws -> MappedFloatSlice {
    let bytes = count * 4
    guard count >= 0 && position + bytes <= file.count else {
      throw ReadError.truncated("sliceF32(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return .empty }
    let slice = MappedFloatSlice(file: file, byteOffset: position, count: count)
    position += bytes
    return slice
  }

  mutating func copyU8(count: Int) throws -> [UInt8] {
    guard count >= 0 && position + count <= file.count else {
      throw ReadError.truncated("copyU8(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return [] }
    var out = [UInt8](repeating: 0, count: count)
    for i in 0..<count { out[i] = file.u8(at: position + i) }
    position += count
    return out
  }

  mutating func copyI8(count: Int) throws -> [Int8] {
    guard count >= 0 && position + count <= file.count else {
      throw ReadError.truncated("copyI8(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return [] }
    var out = [Int8](repeating: 0, count: count)
    for i in 0..<count { out[i] = file.i8(at: position + i) }
    position += count
    return out
  }

  mutating func copyI32(count: Int) throws -> [Int32] {
    let bytes = count * 4
    guard count >= 0 && position + bytes <= file.count else {
      throw ReadError.truncated("copyI32(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return [] }
    var out = [Int32](repeating: 0, count: count)
    for i in 0..<count { out[i] = file.i32LE(at: position + (i << 2)) }
    position += bytes
    return out
  }

  mutating func copyF32(count: Int) throws -> [Float] {
    let bytes = count * 4
    guard count >= 0 && position + bytes <= file.count else {
      throw ReadError.truncated("copyF32(\(count)) at \(position)/\(file.count)")
    }
    if count == 0 { return [] }
    var out = [Float](repeating: 0, count: count)
    for i in 0..<count { out[i] = file.f32LE(at: position + (i << 2)) }
    position += bytes
    return out
  }

  /// Reads a 1-byte length prefix followed by UTF-16LE code units.
  mutating func readShortUtf16Units() throws -> [UInt16] {
    let len = Int(try readU8())
    let bytes = len * 2
    guard position + bytes <= file.count else {
      throw ReadError.truncated("readShortUtf16Units(\(len)) at \(position)/\(file.count)")
    }
    if len == 0 { return [] }
    var units = [UInt16](repeating: 0, count: len)
    for i in 0..<len { units[i] = file.u16LE(at: position + (i << 1)) }
    position += bytes
    return units
  }

  mutating func readShortUtf16() throws -> String {
    let units = try readShortUtf16Units()
    return String(utf16CodeUnits: units, count: units.count)
  }

  /// Reads a 1-byte length prefix followed by lowercase ASCII key indices (`c - 'a'`).
  mutating func readKeys() throws -> [UInt8] {
    let len = Int(try readU8())
    guard position + len <= file.count else {
      throw ReadError.truncated("readKeys(\(len)) at \(position)/\(file.count)")
    }
    var out = [UInt8](repeating: 0, count: len)
    for i in 0..<len {
      let ch = file.u8(at: position + i)
      out[i] = ch >= 97 ? (ch - 97) : 0
    }
    position += len
    return out
  }
}
