import Foundation

/// How English a row of letters looks: `github` looks English, `varunnundo` does not,
/// though no word list has either.
///
/// Counts which letter follows which two in the words of the English lists. Where two letters
/// were seldom seen together, the last one alone speaks, and then the letter itself (Witten-Bell).
final class EnglishLetters {
  /// Stands for the edge of a word, before the first letter and after the last.
  private static let edge = 26
  private static let signs = 27

  /// How often a letter was seen, by itself, after one letter and after two.
  private var alone = [Int32](repeating: 0, count: EnglishLetters.signs)
  private var afterOne = [Int32](repeating: 0, count: EnglishLetters.signs * EnglishLetters.signs)
  private var afterTwo = [Int32](
    repeating: 0,
    count: EnglishLetters.signs * EnglishLetters.signs * EnglishLetters.signs
  )

  /// How many letters followed: all of them, and how many different ones.
  private var all: Int32 = 0
  private var allKinds: Int32 = 0
  private var afterOneAll = [Int32](repeating: 0, count: EnglishLetters.signs)
  private var afterOneKinds = [Int32](repeating: 0, count: EnglishLetters.signs)
  private var afterTwoAll = [Int32](repeating: 0, count: EnglishLetters.signs * EnglishLetters.signs)
  private var afterTwoKinds = [Int32](
    repeating: 0,
    count: EnglishLetters.signs * EnglishLetters.signs
  )

  init() {}

  /// Counts one word; anything but small letters is passed over.
  func add(_ lower: String) {
    var a = Self.edge
    var b = Self.edge
    for u in lower.utf16 {
      let c = Int(u) - 97
      if c < 0 || c > Self.edge {
        continue
      }
      stepAdd(a: &a, b: &b, c: c)
    }
    stepAdd(a: &a, b: &b, c: Self.edge)
  }

  /// The cost of the letters as an English word, in nats: about 2.5 for each when they fit.
  func cost(_ lower: String) -> Float {
    var a = Self.edge
    var b = Self.edge
    var total = 0.0
    for u in lower.utf16 {
      let c = Int(u) - 97
      if c < 0 || c > Self.edge {
        continue
      }
      stepCost(a: &a, b: &b, c: c, total: &total)
    }
    stepCost(a: &a, b: &b, c: Self.edge, total: &total)
    return Float(total)
  }

  @inline(__always)
  private func stepAdd(a: inout Int, b: inout Int, c: Int) {
    if alone[c] == 0 {
      allKinds += 1
    }
    alone[c] += 1
    all += 1

    let bc = b * Self.signs + c
    if afterOne[bc] == 0 {
      afterOneKinds[b] += 1
    }
    afterOne[bc] += 1
    afterOneAll[b] += 1

    let ab = a * Self.signs + b
    let abc = ab * Self.signs + c
    if afterTwo[abc] == 0 {
      afterTwoKinds[ab] += 1
    }
    afterTwo[abc] += 1
    afterTwoAll[ab] += 1

    a = b
    b = c
  }

  @inline(__always)
  private func stepCost(a: inout Int, b: inout Int, c: Int, total: inout Double) {
    var p = Self.blend(alone[c], of: all, kinds: allKinds, otherwise: 1.0 / Double(Self.signs))
    p = Self.blend(
      afterOne[b * Self.signs + c],
      of: afterOneAll[b],
      kinds: afterOneKinds[b],
      otherwise: p
    )
    let ab = a * Self.signs + b
    p = Self.blend(
      afterTwo[ab * Self.signs + c],
      of: afterTwoAll[ab],
      kinds: afterTwoKinds[ab],
      otherwise: p
    )
    total -= log(p)
    a = b
    b = c
  }

  /// The more different letters followed, the more an unseen one is to be expected.
  @inline(__always)
  private static func blend(_ seen: Int32, of: Int32, kinds: Int32, otherwise: Double) -> Double {
    if of == 0 {
      return otherwise
    }
    let k = Double(kinds)
    return (Double(seen) + k * otherwise) / (Double(of) + k)
  }
}
