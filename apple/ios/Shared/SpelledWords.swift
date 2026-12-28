import Foundation

/// Minimal protocol bridged by `SwipeReader.Reading.GroupFollower` (Layer 1B) so `SpelledWords`
/// can follow pronunciation groups along a swipe path without a direct compile-time dependency on
/// `SwipeReader`.
protocol SwipeGroupFollower: AnyObject {
  func set(depth: Int, group: Spellings.Group, last: Int, floor: Float) -> Float
  func atEnd(after depth: Int) -> Float
}

/// Minimal protocol bridged by `SwipeReader.Reading` (Layer 1B) for `SpelledWords.find` and
/// `SpelledWords.spell`.
protocol SwipeReadingProtocol {
  func makeGroupFollower(longest: Int) -> SwipeGroupFollower
  func chanceAt(_ worst: Float) -> Float
  func costOf(_ chance: Double) -> Float
  func spell(bySound: [Spellings.Group], asInEnglish: [Spellings.Group]) -> [UInt8]
}

/// Callback receiving words found by `SpelledWords.find`.
protocol SpelledWordsFinder {
  /// - Parameters:
  ///   - word: Index in the word list.
  ///   - fit16: Distance from the glide, in sixteenths of a nat.
  /// - Returns: The most that further words may cost (updated search bound).
  func found(word: Int, fit16: Int) -> Int
}

/// A list of Malayalam words that can be found in a glide in every way people spell them: ഉദ്യോഗം as
/// `udyogam` or `udhyogam`, നടക്കുന്നുണ്ട് as `nadakkunnundu`, `natakkunnuntu`, `nadakkunund`, ...
///
/// The words stand in alphabetical order, and each is stored as what it has more than the word
/// before. So words that begin alike are followed along the glide together, and a beginning that the
/// glide does not show rules all of them out at once: of 300,000 words a few thousand groups of
/// letters are looked at.
///
/// Port of Android `SpelledWords.java` with exact algorithmic parity.
final class SpelledWords {
  typealias Finder = SpelledWordsFinder

  static let maxGroups = 40
  private static let intMax = Int(Int32.max)

  let size: Int
  /// The groups of every word except those it shares with the word before, all in a row; ...
  private let groups: [UInt8]
  /// ... how many each word shares, and how many of its own it has there.
  private let shared: [UInt8]
  private let own: [UInt8]
  private let cost: [UInt8]
  /// What the commonest word costs of those that go on as each word does behind what it shares.
  private let leastOnBranch: [UInt8]

  /// - Parameters:
  ///   - spellings: Divides words into pronunciation groups.
  ///   - letters: UTF-16 code units of all words, concatenated.
  ///   - start: Start UTF-16 offset of each word, plus end offset of the last word (`count == cost.count + 1`).
  ///   - cost: Unigram cost of each word, `0...255`.
  init(spellings: Spellings, letters: [UInt16], start: [Int], cost: [UInt8]) {
    self.cost = cost
    self.size = cost.count
    var sharedArr = [UInt8](repeating: 0, count: size)
    var ownArr = [UInt8](repeating: 0, count: size)
    var all = [UInt8]()
    all.reserveCapacity(letters.count)
    var before = [UInt8](repeating: 0, count: SpelledWords.maxGroups)
    var now = [UInt8](repeating: 0, count: SpelledWords.maxGroups)
    var had = 0
    for w in 0..<size {
      let n = spellings.split(letters, from: start[w], to: start[w + 1], out: &now)
      var same = 0
      while same < n && same < had && now[same] == before[same] {
        same += 1
      }
      if n > same {
        all.append(contentsOf: now[same..<n])
      }
      sharedArr[w] = UInt8(same)
      ownArr[w] = UInt8(n - same)
      swap(&before, &now)
      had = n
    }
    self.shared = sharedArr
    self.own = ownArr
    self.groups = all
    self.leastOnBranch = SpelledWords.computeLeastOnBranch(size: size, shared: sharedArr, cost: cost)
  }

  /// Zero-copy initializer reading word letters, offsets, and costs directly from memory-mapped slices.
  init(
    spellings: Spellings,
    letters: MappedUInt16Slice,
    start: MappedInt32Slice,
    cost: MappedUInt8Slice
  ) {
    let count = cost.count
    self.size = count
    var costArr = [UInt8](repeating: 0, count: count)
    var sharedArr = [UInt8](repeating: 0, count: count)
    var ownArr = [UInt8](repeating: 0, count: count)
    var all = [UInt8]()
    all.reserveCapacity(letters.count)
    var before = [UInt8](repeating: 0, count: SpelledWords.maxGroups)
    var now = [UInt8](repeating: 0, count: SpelledWords.maxGroups)
    var had = 0
    for w in 0..<count {
      costArr[w] = cost[w]
      let from = Int(start[w])
      let to = Int(start[w + 1])
      let n = spellings.split(letters, from: from, to: to, out: &now)
      var same = 0
      while same < n && same < had && now[same] == before[same] {
        same += 1
      }
      if n > same {
        all.append(contentsOf: now[same..<n])
      }
      sharedArr[w] = UInt8(same)
      ownArr[w] = UInt8(n - same)
      swap(&before, &now)
      had = n
    }
    self.cost = costArr
    self.shared = sharedArr
    self.own = ownArr
    self.groups = all
    self.leastOnBranch = SpelledWords.computeLeastOnBranch(
      size: count, shared: sharedArr, cost: costArr)
  }

  /// Builds from alphabetically sorted Swift strings and integer costs (`0...255`).
  static func of(spellings: Spellings, words: [String], cost: [Int]) -> SpelledWords {
    var start = [Int](repeating: 0, count: words.count + 1)
    var costs = [UInt8](repeating: 0, count: words.count)
    var letters = [UInt16]()
    for i in 0..<words.count {
      letters.append(contentsOf: words[i].utf16)
      start[i + 1] = letters.count
      costs[i] = UInt8(max(0, min(255, cost[i])))
    }
    return SpelledWords(spellings: spellings, letters: letters, start: start, cost: costs)
  }

  /// Every word begins a new branch behind what it shares with the word before.
  private static func computeLeastOnBranch(size: Int, shared: [UInt8], cost: [UInt8]) -> [UInt8] {
    var least = cost
    var open = [Int](repeating: 0, count: maxGroups + 1)
    var depth = [Int](repeating: 0, count: maxGroups + 1)
    var top = 0
    for w in 0...size {
      let at = w < size ? Int(shared[w]) : -1
      while top > 0 && depth[top - 1] >= at {
        top -= 1
        let done = open[top]
        if top > 0 {
          let around = open[top - 1]
          if least[done] < least[around] {
            least[around] = least[done]
          }
        }
      }
      if w < size {
        open[top] = w
        depth[top] = at
        top += 1
      }
    }
    return least
  }

  /// Finds the words that a glide may spell.
  /// - Parameters:
  ///   - glide: Swipe reading implementing `SwipeReadingProtocol`.
  ///   - spelt: Group spellings (`spellings.bySound` or `spellings.asInEnglish`).
  ///   - limit16: Maximum total cost (distance from glide + word cost).
  ///   - farthest16: Maximum distance from the glide.
  ///   - finder: Closure receiving `(word, fit16)` and returning updated `limit16`.
  func find(
    glide: SwipeReadingProtocol,
    spelt: [Spellings.Group],
    limit16: Int,
    farthest16: Int,
    finder: (_ word: Int, _ fit16: Int) -> Int
  ) {
    let follow = glide.makeGroupFollower(longest: SpelledWords.maxGroups)
    var word = [Spellings.Group?](repeating: nil, count: SpelledWords.maxGroups)
    var limit = limit16
    var at = 0 // index in `groups`
    var followed = 0 // groups of the last word looked at that have been followed
    var w = 0
    while w < size {
      let sh = Int(shared[w])
      let ow = Int(own[w])
      let count = sh + ow
      for d in sh..<count {
        word[d] = spelt[Int(groups[at])]
        at += 1
      }
      let floorVal = glide.chanceAt(
        Float(min(farthest16, limit - Int(leastOnBranch[w]))) / 16.0)
      var d = min(sh, followed)
      while d < count {
        guard let grp = word[d] else { break }
        let prevEnd = d == 0 ? -1 : (word[d - 1]?.end ?? -1)
        if follow.set(depth: d + 1, group: grp, last: prevEnd, floor: floorVal) >= floorVal {
          d += 1
        } else {
          break
        }
      }
      followed = d
      if d < count {
        // Nothing that begins like this is meant.
        w += 1
        while w < size && Int(shared[w]) > d {
          at += Int(own[w])
          w += 1
        }
        continue
      }
      if count > 0 {
        let nats = glide.costOf(Double(follow.atEnd(after: count)))
        let fit: Int
        if !nats.isFinite || nats > Float(farthest16) / 16.0 {
          fit = SpelledWords.intMax
        } else {
          fit = Int((16.0 * max(-1_000_000.0, nats) + 0.5).rounded(.down))
        }
        if fit <= farthest16 && fit + Int(cost[w]) <= limit {
          limit = min(limit, finder(w, fit))
        }
      }
      w += 1
    }
  }

  /// Protocol-based overload mirroring Java's `SpelledWords.Finder`.
  func find(
    glide: SwipeReadingProtocol,
    spelt: [Spellings.Group],
    limit16: Int,
    farthest16: Int,
    finder: SpelledWordsFinder
  ) {
    find(glide: glide, spelt: spelt, limit16: limit16, farthest16: farthest16) { w, fit in
      finder.found(word: w, fit16: fit)
    }
  }

  /// The letters with which a glide most likely spells a word, `0...25`; empty if it cannot.
  static func spell(
    spellings: Spellings, glide: SwipeReadingProtocol, word: String
  ) -> [UInt8] {
    var ids = [UInt8](repeating: 0, count: maxGroups)
    let letters = Array(word.utf16)
    let n = spellings.split(letters, from: 0, to: letters.count, out: &ids)
    var bySound = [Spellings.Group]()
    var asInEnglish = [Spellings.Group]()
    bySound.reserveCapacity(n)
    asInEnglish.reserveCapacity(n)
    for i in 0..<n {
      let id = Int(ids[i])
      bySound.append(spellings.bySound[id])
      asInEnglish.append(spellings.asInEnglish[id])
    }
    return glide.spell(bySound: bySound, asInEnglish: asInEnglish)
  }
}
