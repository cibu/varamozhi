import Foundation

/// Callback protocol mirroring Java `EnglishPhoneticIndex.BucketScanner`.
protocol EnglishPhoneticBucketScanner {
  func scan(_ keys: [UInt8], len: Int, extraPen: Int)
}

/// Pure Manglish and Indian-English phonetic key canonicalization helpers used when probing
/// the `VMG4` lexicon during tap typing.
enum EnglishPhoneticIndex {
  typealias BucketScanner = EnglishPhoneticBucketScanner

  /// Maps everyday Manglish long vowels (`ee -> i`, `oo -> u`) into collapsed keys (`0...25`).
  static func buildManglishVowelCanon(_ raw: String, out: inout [UInt8], maxKeyLen: Int) -> Int {
    let units = Array(raw.utf16)
    let n = units.count
    var len = 0
    var i = 0
    while i < n && len < maxKeyLen {
      var c = units[i]
      if c >= 65 && c <= 90 {
        c += 32
      }
      if c < 97 || c > 122 {
        i += 1
        continue
      }
      if c == 101 && i + 1 < n && (units[i + 1] == 101 || units[i + 1] == 69) { // ee -> i
        c = 105
        i += 1
      } else if c == 111 && i + 1 < n && (units[i + 1] == 111 || units[i + 1] == 79) { // oo -> u
        c = 117
        i += 1
      }
      let k = UInt8(c - 97)
      if len == 0 || out[len - 1] != k {
        out[len] = k
        len += 1
      }
      i += 1
    }
    return len
  }

  /// Maps everyday Manglish vocalic-r (`ru -> ri` or `ru -> r`) and `w -> v` into the canonical
  /// `VMG4` template keys (so `hrudayam -> hridayam -> ഹൃദയം` and
  /// `suhruth -> suhrth -> സുഹൃത്ത്`).
  static func buildManglishVocalicRCanon(
    _ input: [UInt8],
    inLen: Int,
    out: inout [UInt8],
    dropU: Bool,
    maxKeyLen: Int
  ) -> Int {
    let keyW: UInt8 = 22 // 'w' - 'a'
    let keyV: UInt8 = 21 // 'v' - 'a'
    let keyR: UInt8 = 17 // 'r' - 'a'
    let keyU: UInt8 = 20 // 'u' - 'a'
    let keyI: UInt8 = 8  // 'i' - 'a'

    var len = 0
    var i = 0
    while i < inLen && len < maxKeyLen {
      var k = input[i]
      if k == keyW {
        k = keyV
      }
      if len == 0 || out[len - 1] != k {
        out[len] = k
        len += 1
      }
      if k == keyR && i + 1 < inLen && input[i + 1] == keyU {
        if !dropU && len < maxKeyLen {
          if out[len - 1] != keyI {
            out[len] = keyI
            len += 1
          }
        }
        i += 1
      }
      i += 1
    }
    return len
  }

  /// Maps Malayalam intervocalic/post-sonorant voiced stops (`d -> t`, `g -> k`, `b -> p`) to
  /// the unvoiced canonical keys stored in `VMG4` templates (so `veedu -> vitu -> വീട്`,
  /// `nadu -> natu -> നാട്`, `kadal -> katal -> കടൽ`).
  static func buildManglishVoiceCanon(
    _ input: [UInt8],
    inLen: Int,
    out: inout [UInt8],
    maxKeyLen: Int
  ) -> Int {
    let keyB: UInt8 = 1
    let keyD: UInt8 = 3
    let keyG: UInt8 = 6
    let keyK: UInt8 = 10
    let keyM: UInt8 = 12
    let keyN: UInt8 = 13
    let keyP: UInt8 = 15
    let keyT: UInt8 = 19

    var len = 0
    var i = 0
    while i < inLen && len < maxKeyLen {
      var k = input[i]
      if i > 0 {
        if k == keyD {
          k = keyT
        } else if k == keyG && input[i - 1] != keyN {
          k = keyK
        } else if k == keyB && input[i - 1] != keyM {
          k = keyP
        }
      }
      if len == 0 || out[len - 1] != k {
        out[len] = k
        len += 1
      }
      i += 1
    }
    return len
  }

  /// Probes the `VMG4` lexicon via `scanner` using systematic Indian-English grapheme-to-Manglish
  /// normalizations (`c->k/s`, `ck->k`, `g+e/i->j`, `ph->f`, `x->ks`, `w->v`, `tion/sion->shan`,
  /// `ture->char`, silent final `e`, magic-`e`, `er/or->ar`, final `y->i`, English schwa
  /// `u/e/o->a`) so even English loanwords outside the curated alias list surface cleanly during
  /// letter-by-letter typing.
  static func scanTapEnglishPhonetic(
    _ raw: String,
    qKeys: [UInt8],
    qLen: Int,
    maxKeyLen: Int,
    scanner: (_ keys: [UInt8], _ len: Int, _ extraPen: Int) -> Void
  ) {
    if maxKeyLen <= 0 {
      return
    }
    var lower = [UInt8](repeating: 0, count: maxKeyLen)
    var n = 0
    for u in raw.utf16 {
      if n >= maxKeyLen {
        break
      }
      var c = u
      if c >= 65 && c <= 90 {
        c += 32
      }
      if c >= 97 && c <= 122 {
        lower[n] = UInt8(c)
        n += 1
      }
    }
    if n < 3 {
      return
    }
    var v0 = [UInt8](repeating: 0, count: maxKeyLen)
    let l0 = buildEnglishPhoneticKeys(lower, n: n, schwaPass: false, out: &v0, maxKeyLen: maxKeyLen)
    if l0 >= 2 && !sameKeySeq(v0, l0, qKeys, qLen) {
      scanner(v0, l0, 8)
    }
    var v1 = [UInt8](repeating: 0, count: maxKeyLen)
    let l1 = buildEnglishPhoneticKeys(lower, n: n, schwaPass: true, out: &v1, maxKeyLen: maxKeyLen)
    if l1 >= 2 && !sameKeySeq(v1, l1, qKeys, qLen) && !sameKeySeq(v1, l1, v0, l0) {
      scanner(v1, l1, 12)
    }
  }

  /// Protocol-based overload of `scanTapEnglishPhonetic`.
  static func scanTapEnglishPhonetic(
    _ raw: String,
    qKeys: [UInt8],
    qLen: Int,
    maxKeyLen: Int,
    scanner: BucketScanner
  ) {
    scanTapEnglishPhonetic(raw, qKeys: qKeys, qLen: qLen, maxKeyLen: maxKeyLen) { keys, len, pen in
      scanner.scan(keys, len: len, extraPen: pen)
    }
  }

  static func sameKeySeq(_ a: [UInt8], _ aLen: Int, _ b: [UInt8], _ bLen: Int) -> Bool {
    if aLen != bLen || aLen < 0 {
      return false
    }
    for i in 0..<aLen {
      if a[i] != b[i] {
        return false
      }
    }
    return true
  }

  @inline(__always)
  private static func isAsciiVowel(_ c: UInt8) -> Bool {
    c == 97 || c == 101 || c == 105 || c == 111 || c == 117 // a e i o u
  }

  @inline(__always)
  private static func emitCollapsed(_ out: inout [UInt8], _ len: Int, _ c: UInt8, _ maxKeyLen: Int) -> Int {
    if c < 97 || c > 122 || len >= maxKeyLen {
      return len
    }
    let k = c - 97
    if len > 0 && out[len - 1] == k {
      return len
    }
    out[len] = k
    return len + 1
  }

  @inline(__always)
  private static func emitCollapsedStr(_ out: inout [UInt8], _ len: Int, _ s: StaticString, _ maxKeyLen: Int) -> Int {
    s.withUTF8Buffer { buf in
      var cur = len
      for i in 0..<buf.count {
        cur = emitCollapsed(&out, cur, buf[i], maxKeyLen)
      }
      return cur
    }
  }

  @inline(__always)
  private static func matchBytes(_ a: [UInt8], _ n: Int, _ pos: Int, _ lit: StaticString) -> Bool {
    lit.withUTF8Buffer { buf in
      let m = buf.count
      if pos + m > n {
        return false
      }
      for i in 0..<m {
        if a[pos + i] != buf[i] {
          return false
        }
      }
      return true
    }
  }

  /// Converts a lowercase ASCII English word (`a[0..<n]`) to collapsed Manglish lookup keys.
  private static func buildEnglishPhoneticKeys(
    _ a: [UInt8],
    n: Int,
    schwaPass: Bool,
    out: inout [UInt8],
    maxKeyLen: Int
  ) -> Int {
    var len = 0
    var end = n
    // Detect magic-e (save->sev, file->fail, close->klos, delete->dilit) and silent trailing e.
    var magicE = false
    var magicVowelIdx = -1
    if end >= 4
      && a[end - 1] == 101 // 'e'
      && !isAsciiVowel(a[end - 2])
      && a[end - 2] != 108 // 'l'
      && !matchBytes(a, end, end - 3, "age")
      && !matchBytes(a, end, end - 4, "ture")
    {
      end -= 1
      let vi = end - 2
      if vi >= 0 && isAsciiVowel(a[vi]) && (vi == 0 || !isAsciiVowel(a[vi - 1])) {
        magicE = true
        magicVowelIdx = vi
      } else if end >= 3
        && !isAsciiVowel(a[end - 2])
        && isAsciiVowel(a[end - 3])
        && a[end - 3] == 97 // 'a'
      {
        // paste -> pest, taste -> test, change -> cheinj
        magicE = true
        magicVowelIdx = end - 3
      }
    }

    var i = 0
    while i < end {
      let c = a[i]
      if i == 0 {
        if matchBytes(a, end, 0, "kn") {
          len = emitCollapsed(&out, len, 110, maxKeyLen) // 'n'
          i += 2
          continue
        }
        if matchBytes(a, end, 0, "wr") {
          len = emitCollapsed(&out, len, 114, maxKeyLen) // 'r'
          i += 2
          continue
        }
        if matchBytes(a, end, 0, "wh") {
          len = emitCollapsed(&out, len, 118, maxKeyLen) // 'v'
          i += 2
          continue
        }
        if matchBytes(a, end, 0, "ps") {
          len = emitCollapsed(&out, len, 115, maxKeyLen) // 's'
          i += 2
          continue
        }
        if schwaPass && c == 117 && end >= 3 && !isAsciiVowel(a[1]) { // 'u'
          len = emitCollapsed(&out, len, 97, maxKeyLen) // 'a'
          i += 1
          continue
        }
      }

      if matchBytes(a, end, i, "tion") || matchBytes(a, end, i, "sion") {
        len = emitCollapsedStr(&out, len, "shan", maxKeyLen)
        i += 4
        continue
      }
      if matchBytes(a, n, i, "ture") && i + 4 == n {
        len = emitCollapsedStr(&out, len, "char", maxKeyLen)
        break
      }
      if matchBytes(a, n, i, "age") && i + 3 == n && n >= 4 {
        len = emitCollapsedStr(&out, len, "ej", maxKeyLen)
        break
      }
      if matchBytes(a, end, i, "igh") {
        len = emitCollapsedStr(&out, len, "ai", maxKeyLen)
        i += 3
        continue
      }
      if matchBytes(a, end, i, "dge") {
        len = emitCollapsed(&out, len, 106, maxKeyLen) // 'j'
        i += 3
        continue
      }
      if matchBytes(a, end, i, "dg") {
        len = emitCollapsed(&out, len, 106, maxKeyLen) // 'j'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ck") {
        len = emitCollapsed(&out, len, 107, maxKeyLen) // 'k'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ph") {
        len = emitCollapsed(&out, len, 102, maxKeyLen) // 'f'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "qu") {
        len = emitCollapsedStr(&out, len, "kv", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ch") {
        len = emitCollapsedStr(&out, len, "ch", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "sh") {
        len = emitCollapsedStr(&out, len, "sh", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "th") {
        len = emitCollapsedStr(&out, len, "th", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ee") {
        len = emitCollapsed(&out, len, 105, maxKeyLen) // 'i'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ea") {
        len = emitCollapsed(&out, len, schwaPass ? 101 : 105, maxKeyLen) // 'e' : 'i'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "oo") {
        len = emitCollapsed(&out, len, 117, maxKeyLen) // 'u'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "oa") {
        len = emitCollapsed(&out, len, 111, maxKeyLen) // 'o'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ou") {
        len = emitCollapsedStr(&out, len, "au", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ow") {
        len = emitCollapsedStr(&out, len, (i + 2 == end) ? "o" : "au", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ai") || matchBytes(a, end, i, "ay") {
        len = emitCollapsedStr(&out, len, schwaPass ? "e" : "ei", maxKeyLen)
        i += 2
        continue
      }
      if matchBytes(a, end, i, "au") || matchBytes(a, end, i, "aw") {
        len = emitCollapsed(&out, len, 111, maxKeyLen) // 'o'
        i += 2
        continue
      }
      if matchBytes(a, end, i, "ew") {
        len = emitCollapsedStr(&out, len, "yu", maxKeyLen)
        i += 2
        continue
      }
      if i + 2 == end && (c == 101 || c == 111) && a[i + 1] == 114 { // er / or
        len = emitCollapsedStr(&out, len, "ar", maxKeyLen)
        i += 2
        continue
      }
      if i + 2 == n && c == 108 && a[i + 1] == 101 && i >= 2 && !isAsciiVowel(a[i - 1]) { // le
        len = emitCollapsedStr(&out, len, "il", maxKeyLen)
        break
      }

      if magicE && i == magicVowelIdx {
        if c == 97 { // 'a'
          len = emitCollapsed(&out, len, 101, maxKeyLen) // 'e'
        } else if c == 105 { // 'i'
          len = emitCollapsedStr(&out, len, "ai", maxKeyLen)
        } else if c == 101 { // 'e'
          len = emitCollapsed(&out, len, 105, maxKeyLen) // 'i'
        } else {
          len = emitCollapsed(&out, len, c, maxKeyLen)
        }
        i += 1
        continue
      }

      if c == 120 { // 'x'
        len = emitCollapsedStr(&out, len, "ks", maxKeyLen)
      } else if c == 119 { // 'w'
        len = emitCollapsed(&out, len, 118, maxKeyLen) // 'v'
      } else if c == 122 { // 'z'
        len = emitCollapsed(&out, len, 115, maxKeyLen) // 's'
      } else if c == 113 { // 'q'
        len = emitCollapsed(&out, len, 107, maxKeyLen) // 'k'
      } else if c == 99 { // 'c'
        let next: UInt8 = i + 1 < n ? a[i + 1] : 0
        len = emitCollapsed(
          &out,
          len,
          (next == 101 || next == 105 || next == 121) ? 115 : 107, // 's' : 'k'
          maxKeyLen
        )
      } else if c == 103 { // 'g'
        let next: UInt8 = i + 1 < n ? a[i + 1] : 0
        len = emitCollapsed(
          &out,
          len,
          (next == 101 || next == 105 || next == 121) ? 106 : 103, // 'j' : 'g'
          maxKeyLen
        )
      } else if c == 121 && i == end - 1 { // final 'y'
        len = emitCollapsedStr(&out, len, (schwaPass && n <= 6) ? "ai" : "i", maxKeyLen)
      } else if schwaPass && c == 117 && i > 0 { // 'u'
        len = emitCollapsed(&out, len, 97, maxKeyLen) // 'a'
      } else if schwaPass && (c == 101 || c == 111) && i > 0 && i + 1 < end && !isAsciiVowel(a[i + 1]) {
        len = emitCollapsed(&out, len, 97, maxKeyLen) // 'a'
      } else {
        len = emitCollapsed(&out, len, c, maxKeyLen)
      }
      i += 1
    }
    return len
  }
}
