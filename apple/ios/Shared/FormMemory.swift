import Foundation

/// What the owner chose before among the readings of the letters they typed, and which way they
/// lean in general.
///
/// Three things are kept; the first two change only when the owner taps a suggestion:
/// 1. Per word: the reading chosen for exactly these letters (`pin` as `pin`), so that the same
///    letters give the same reading from then on (access-ordered LRU, capped at `maxWords`).
/// 2. In general: how much more or less than most the owner wants English words in Latin letters,
///    and in Malayalam letters. Each choice moves one of them a step within fixed bounds.
/// 3. How they spell Malayalam: by the rules of Mozhi (`njaan`) or as they feel like it (`njan`).
///    Every word that the two would read differently is a vote (`noteSpelling`).
///
/// Persisted as UTF-8 text (`VFM1<TAB>latin<TAB>loan[<TAB>mozhi<TAB>everyday]\n` followed by
/// `letters<TAB>reading\n` in least-recently-used-first order) with `Data` load/save helpers.
/// Port of Android `FormMemory.java` with exact algorithmic parity.
final class FormMemory {
  static let maxWords = 1500

  /// The owner's lean towards Latin letters stays within this many sixteenths of a nat.
  static let maxLatinLean16 = 64
  static let maxLoanLean16 = 48
  /// Choosing Latin letters over what was entered moves the lean this far towards them.
  static let toLatinStep16 = 8
  /// Turning down Latin letters the keyboard entered by itself moves it further the other way.
  static let fromLatinStep16 = 12
  static let loanStep16 = 8

  /// Older votes on how the owner spells fade: about the last fifty count.
  private static let voteFades: Float = 0.98
  /// What the keyboard entered and the owner let stand counts little; a correction counts fully.
  static let letStand: Float = 0.25
  static let corrected: Float = 1.5
  private static let minMozhiHabit: Float = -0.5
  private static let maxMozhiHabit: Float = 4.0

  /// Matches `TapReader.USUAL_MOZHI_HABIT` so `FormMemory` has no Layer 1B compile dependency.
  static let usualMozhiHabit: Float = 1.5

  /// Form codes matching `FormChooser.{MOZHI, LATIN, LOAN, REMEMBERED, NATURAL}`.
  static let formMozhi = 0
  static let formLatin = 1
  static let formLoan = 2
  static let formRemembered = 3
  static let formNatural = 4

  private static let header = "VFM1"

  // Doubly-linked list node backing an O(1) access-ordered LRU map matching Java LinkedHashMap(..., true).
  private final class Node {
    let key: String
    var value: String
    var prev: Node?
    var next: Node?

    init(key: String, value: String) {
      self.key = key
      self.value = value
    }
  }

  private var map: [String: Node] = [:]
  private var head: Node? // least recently used
  private var tail: Node? // most recently used

  private var _latinLean: Int = 0
  private var _loanLean: Int = 0
  private var mozhiVotes: Float = 0
  private var everydayVotes: Float = 0
  private var _version: Int = 0

  init() {}

  /// Changes whenever what is remembered changes.
  var version: Int { _version }

  var size: Int { map.count }

  var isEmpty: Bool {
    return map.isEmpty && _latinLean == 0 && _loanLean == 0
      && mozhiVotes == 0 && everydayVotes == 0
  }

  /// How much likelier than most this owner is to spell by the rules of Mozhi, in nats.
  func mozhiHabit() -> Float {
    let odds = (Double(mozhiVotes) + 1.5) / (Double(everydayVotes) + 1.5)
    let habit = FormMemory.usualMozhiHabit + Float(Foundation.log(odds))
    return max(FormMemory.minMozhiHabit, min(FormMemory.maxMozhiHabit, habit))
  }

  /// Counts a word whose letters say one thing in Mozhi and another in everyday spelling.
  /// - Parameters:
  ///   - asMozhi: True when the word in the text is what Mozhi says.
  ///   - weight: `FormMemory.letStand` or `FormMemory.corrected`.
  func noteSpelling(asMozhi: Bool, weight: Float) {
    mozhiVotes = mozhiVotes * FormMemory.voteFades + (asMozhi ? weight : 0)
    everydayVotes = everydayVotes * FormMemory.voteFades + (asMozhi ? 0 : weight)
    _version += 1
  }

  /// Added to the cost of Latin letters: negative when the owner wants them more than most.
  var latinLean: Int { _latinLean }

  /// Added to the cost of an English word in Malayalam letters.
  var loanLean: Int { _loanLean }

  /// The reading the owner chose for exactly these letters, or `nil` (updates LRU recency).
  func pickFor(_ keys: String?) -> String? {
    guard let keys, let node = map[keys] else { return nil }
    moveToTail(node)
    return node.value
  }

  func containsPick(_ keys: String?) -> Bool {
    guard let keys else { return false }
    return map[keys] != nil
  }

  /// Reads the remembered reading without updating LRU recency order.
  func peekPick(_ keys: String?) -> String? {
    guard let keys else { return nil }
    return map[keys]?.value
  }

  /// True when `keys` and `text` form a valid, control-character-free choice row.
  static func isValidPick(_ keys: String?, _ text: String?) -> Bool {
    guard let keys, let text else { return false }
    let kLen = keys.utf16.count
    let tLen = text.utf16.count
    if kLen < 2 || kLen > 40 || tLen == 0 || tLen > 60 {
      return false
    }
    for c in keys.utf16 {
      if c < 0x20 || c == 0x7F { return false }
    }
    for c in text.utf16 {
      if c < 0x20 || c == 0x7F { return false }
    }
    return true
  }

  /// Removes the remembered reading for `keys`, if any.
  @discardableResult
  func forget(_ keys: String?) -> Bool {
    guard let keys, let node = map.removeValue(forKey: keys) else { return false }
    unlink(node)
    _version += 1
    return true
  }

  /// Snapshot copy of all remembered choices in least-recently-used-first order.
  func listPicks() -> [(key: String, value: String)] {
    var out: [(key: String, value: String)] = []
    out.reserveCapacity(map.count)
    var cur = head
    while let node = cur {
      out.append((key: node.key, value: node.value))
      cur = node.next
    }
    return out
  }

  /// Remembers that `keys` are to be entered as `text`. A single letter is never remembered:
  /// `I` is the English word in one sentence and ഈ in the next.
  func remember(_ keys: String?, _ text: String?) {
    guard let keys, let text, FormMemory.isValidPick(keys, text) else { return }
    if let existing = map[keys] {
      let old = existing.value
      existing.value = text
      moveToTail(existing)
      if text != old {
        _version += 1
      }
    } else {
      let node = Node(key: keys, value: text)
      map[keys] = node
      appendTail(node)
      _version += 1
      if map.count > FormMemory.maxWords, let oldest = head {
        map.removeValue(forKey: oldest.key)
        unlink(oldest)
      }
    }
  }

  /// Notes that the owner replaced a reading of form `from` with one of form `to`
  /// (`formMozhi`, `formLatin`, `formLoan`, `formRemembered`, `formNatural`).
  func noteSwitch(from: Int, to: Int, fromWasAutomatic: Bool) {
    var latin = _latinLean
    var loan = _loanLean
    if to == FormMemory.formLatin && from != FormMemory.formLatin {
      latin -= FormMemory.toLatinStep16
      if from == FormMemory.formLoan {
        loan += FormMemory.loanStep16
      }
    } else if from == FormMemory.formLatin && to != FormMemory.formLatin {
      latin += fromWasAutomatic ? FormMemory.fromLatinStep16 : FormMemory.toLatinStep16
      if to == FormMemory.formLoan {
        loan -= FormMemory.loanStep16
      }
    } else if to == FormMemory.formLoan && from != FormMemory.formLoan {
      loan -= FormMemory.loanStep16
    } else if from == FormMemory.formLoan && to != FormMemory.formLoan {
      loan += FormMemory.loanStep16
    }
    latin = max(-FormMemory.maxLatinLean16, min(FormMemory.maxLatinLean16, latin))
    loan = max(-FormMemory.maxLoanLean16, min(FormMemory.maxLoanLean16, loan))
    if latin != _latinLean || loan != _loanLean {
      _latinLean = latin
      _loanLean = loan
      _version += 1
    }
  }

  func clear() {
    if !isEmpty {
      _version += 1
    }
    map.removeAll()
    head = nil
    tail = nil
    _latinLean = 0
    _loanLean = 0
    mozhiVotes = 0
    everydayVotes = 0
  }

  func serialize() -> String {
    var out = "\(FormMemory.header)\t\(_latinLean)\t\(_loanLean)"
    if mozhiVotes > 0 || everydayVotes > 0 {
      out += "\t\(mozhiVotes)\t\(everydayVotes)"
    }
    out += "\n"
    var cur = head
    while let node = cur {
      out += "\(node.key)\t\(node.value)\n"
      cur = node.next
    }
    return out
  }

  /// Serializes to UTF-8 `Data` for atomic disk persistence.
  func toData() -> Data {
    return Data(serialize().utf8)
  }

  /// Parses from UTF-8 `Data`; malformed data returns an empty `FormMemory`.
  static func fromData(_ data: Data?) -> FormMemory {
    guard let data, !data.isEmpty else { return FormMemory() }
    return parse(String(decoding: data, as: UTF8.self))
  }

  /// Atomically writes to `url`, removing the file if empty.
  func save(to url: URL) throws {
    if isEmpty {
      if FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
      }
      return
    }
    try toData().write(to: url, options: .atomic)
  }

  /// Loads from `url`, returning an empty `FormMemory` if missing or unreadable.
  static func load(from url: URL) -> FormMemory {
    guard let data = try? Data(contentsOf: url) else { return FormMemory() }
    return fromData(data)
  }

  /// Reads what `serialize()` wrote; lines it cannot read are left out.
  static func parse(_ text: String?) -> FormMemory {
    let m = FormMemory()
    guard let text, !text.isEmpty else { return m }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    for (i, rawLine) in lines.enumerated() {
      var line = String(rawLine)
      if line.hasSuffix("\r") {
        line.removeLast()
      }
      let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      if i == 0 {
        if f.count < 3 || f[0] != header {
          return m
        }
        m._latinLean = clampParse(f[1], bound: maxLatinLean16)
        m._loanLean = clampParse(f[2], bound: maxLoanLean16)
        if f.count >= 5 {
          m.mozhiVotes = parseVotes(f[3])
          m.everydayVotes = parseVotes(f[4])
        }
      } else if f.count == 2 && f[0].utf16.count >= 2 && !f[1].isEmpty && m.map.count < maxWords {
        m.putInternal(f[0], f[1])
      }
    }
    return m
  }

  private func putInternal(_ key: String, _ value: String) {
    if let existing = map[key] {
      existing.value = value
      moveToTail(existing)
    } else {
      let node = Node(key: key, value: value)
      map[key] = node
      appendTail(node)
    }
  }

  private func appendTail(_ node: Node) {
    node.prev = tail
    node.next = nil
    if let t = tail {
      t.next = node
    } else {
      head = node
    }
    tail = node
  }

  private func unlink(_ node: Node) {
    let p = node.prev
    let n = node.next
    if let p {
      p.next = n
    } else {
      head = n
    }
    if let n {
      n.prev = p
    } else {
      tail = p
    }
    node.prev = nil
    node.next = nil
  }

  private func moveToTail(_ node: Node) {
    if tail === node { return }
    unlink(node)
    appendTail(node)
  }

  private static func parseVotes(_ s: String) -> Float {
    guard let v = Float(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return 0 }
    return (v >= 0 && v < 1000) ? v : 0 // also false for NaN
  }

  private static func clampParse(_ s: String, bound: Int) -> Int {
    guard let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return 0 }
    return max(-bound, min(bound, v))
  }
}
