import Foundation

/// In-memory, per-field history of committed words and multi-word phrases alongside their ranked
/// alternate candidates. Enables tapping any earlier word in the current text box (whether
/// auto-accepted or manually chosen from handwriting, glide, or tap suggestions) to display and
/// swap its alternatives in place in the Suggest bar, not only the immediately preceding word.
///
/// Kept strictly in RAM and cleared when leaving or clearing the input field. All offsets and
/// delete counts are UTF-16 code units matching Java `String` and `UITextDocumentProxy`.
/// Port of Android `WordCandidateHistory.java` with exact algorithmic parity.
final class WordCandidateHistory {
  static let maxEntries = 128
  static let maxCandidates = 24

  final class Entry {
    let id: Int
    /// Inclusive UTF-16 offset in the editor when known, or `-1` if unanchored.
    var start: Int
    /// Exclusive UTF-16 offset in the editor when known, or `-1` if unanchored.
    var end: Int
    /// Currently visible committed text in the buffer.
    var text: String
    /// Unique candidate strings in original rank order, always including `text`.
    var candidates: [String]

    init(id: Int, start: Int, end: Int, text: String, candidates: [String]) {
      self.id = id
      self.start = start
      self.end = end
      self.text = text
      self.candidates = candidates
    }
  }

  struct Match {
    let entry: Entry
    let deleteLeft: Int
    let deleteRight: Int
  }

  private var entries: [Entry] = []
  private var nextId = 1

  init() {}

  func clear() {
    entries.removeAll(keepingCapacity: true)
  }

  var size: Int { entries.count }

  var isEmpty: Bool { entries.isEmpty }

  /// Records `committed` together with `rawCandidates` at UTF-16 offset `start` (or `-1` when
  /// the cursor offset is unknown). Returns the assigned entry ID, or `-1` when fewer than two
  /// distinct candidate strings are present.
  @discardableResult
  func record(start: Int, committed: String?, rawCandidates: [String]?) -> Int {
    guard let committed, !committed.isEmpty, let rawCandidates, !rawCandidates.isEmpty else {
      return -1
    }
    var dedup: [String] = []
    var seen = Set<String>()
    dedup.reserveCapacity(min(WordCandidateHistory.maxCandidates, rawCandidates.count + 1))
    for c in rawCandidates {
      if dedup.count >= WordCandidateHistory.maxCandidates {
        break
      }
      if !c.isEmpty && seen.insert(c).inserted {
        dedup.append(c)
      }
    }
    if !seen.contains(committed) {
      var reordered: [String] = [committed]
      for c in dedup {
        if reordered.count >= WordCandidateHistory.maxCandidates {
          break
        }
        reordered.append(c)
      }
      dedup = reordered
    }
    if dedup.count < 2 {
      return -1
    }
    let committedLen = committed.utf16.count
    let end = start >= 0 ? start + committedLen : -1
    if start >= 0 {
      entries.removeAll { e in
        e.start >= 0 && e.start < end && e.end > start
      }
    }
    let added = Entry(id: nextId, start: start, end: end, text: committed, candidates: dedup)
    nextId += 1
    entries.append(added)
    while entries.count > WordCandidateHistory.maxEntries {
      entries.removeFirst()
    }
    return added.id
  }

  /// Shifts tracked offsets after a buffer edit replacing `removedLen` UTF-16 chars starting at
  /// `editStart` with `insertedLen` chars, dropping anchored entries overlapped by the edit so
  /// stale candidates are never offered for manually rewritten text.
  func applyEdit(editStart: Int, removedLen: Int, insertedLen: Int) {
    if editStart < 0 || entries.isEmpty {
      return
    }
    let rem = max(0, removedLen)
    let ins = max(0, insertedLen)
    let editEnd = editStart + rem
    let delta = ins - rem
    var i = 0
    while i < entries.count {
      let e = entries[i]
      if e.start < 0 {
        i += 1
        continue
      }
      if e.start >= editEnd {
        e.start += delta
        e.end += delta
        i += 1
      } else if e.end <= editStart {
        // Strictly before the edit; unchanged.
        i += 1
      } else {
        entries.remove(at: i)
      }
    }
  }

  /// Updates an existing entry in place after the user swaps it to `newText`, preserving all
  /// saved candidates (including the previous word) so the user can tap again and switch back.
  @discardableResult
  func replaceEntryText(entryId: Int, newStart: Int, newText: String?) -> Bool {
    guard entryId > 0, let newText, !newText.isEmpty else {
      return false
    }
    var target: Entry? = nil
    for i in stride(from: entries.count - 1, through: 0, by: -1) {
      if entries[i].id == entryId {
        target = entries[i]
        break
      }
    }
    guard let target else {
      return false
    }
    let oldEnd = target.end
    let newLen = newText.utf16.count
    let delta = newLen - target.text.utf16.count
    target.text = newText
    if !target.candidates.contains(newText) {
      if target.candidates.count >= WordCandidateHistory.maxCandidates {
        target.candidates.removeLast()
      }
      target.candidates.insert(newText, at: 0)
    }
    if newStart >= 0 {
      if target.start >= 0 && oldEnd >= 0 && delta != 0 {
        for other in entries where other !== target && other.start >= oldEnd {
          other.start += delta
          other.end += delta
        }
      }
      target.start = newStart
      target.end = newStart + newLen
    } else {
      target.start = -1
      target.end = -1
    }
    return true
  }

  /// Looks up the saved entry covering the cursor in `leftBeforeCursor + rightAfterCursor`.
  /// Every returned `Match` is verified directly against the live text at word boundaries so
  /// stale offsets or lagging editors can never delete the wrong characters.
  func lookup(leftBeforeCursor: String?, rightAfterCursor: String?, cursorPos: Int) -> Match? {
    if entries.isEmpty {
      return nil
    }
    let leftUnits = Array((leftBeforeCursor ?? "").utf16)
    let rightUnits = Array((rightAfterCursor ?? "").utf16)
    let combined = leftUnits + rightUnits
    if combined.isEmpty {
      return nil
    }
    let pivot = leftUnits.count
    var wStart = pivot
    while wStart > 0 && WordCandidateHistory.isWordChar(combined[wStart - 1]) {
      wStart -= 1
    }
    var wEnd = pivot
    while wEnd < combined.count && WordCandidateHistory.isWordChar(combined[wEnd]) {
      wEnd += 1
    }
    let wordUnits = Array(combined[wStart..<wEnd])

    // 1. Verified exact-offset match (prefers single-word over enclosing multi-word phrase).
    if cursorPos >= 0 {
      var bestPhrase: Match? = nil
      for i in stride(from: entries.count - 1, through: 0, by: -1) {
        let e = entries[i]
        let textUnits = Array(e.text.utf16)
        if e.start >= 0
          && e.start <= cursorPos
          && cursorPos <= e.end
          && (e.end - e.start) == textUnits.count
        {
          let pos = pivot - (cursorPos - e.start)
          if WordCandidateHistory.matchesAt(combined, pos: pos, pivot: pivot, textUnits: textUnits) {
            let m = Match(entry: e, deleteLeft: pivot - pos, deleteRight: pos + textUnits.count - pivot)
            if !textUnits.contains(0x0020) {
              return m
            }
            if bestPhrase == nil {
              bestPhrase = m
            }
          }
        }
      }
      if let bestPhrase {
        return bestPhrase
      }
    }

    if wordUnits.isEmpty {
      return nil
    }

    // 2. Verified single-word text match (handles editors with shifted or missing cursor offsets).
    for i in stride(from: entries.count - 1, through: 0, by: -1) {
      let e = entries[i]
      let textUnits = Array(e.text.utf16)
      if !textUnits.contains(0x0020) && textUnits == wordUnits {
        return Match(entry: e, deleteLeft: pivot - wStart, deleteRight: wEnd - pivot)
      }
    }

    // 3. Verified multi-word phrase match spanning the cursor.
    for i in stride(from: entries.count - 1, through: 0, by: -1) {
      let e = entries[i]
      let textUnits = Array(e.text.utf16)
      let len = textUnits.count
      if !textUnits.contains(0x0020) || len > combined.count {
        continue
      }
      let lo = max(0, pivot - len)
      let hi = min(pivot, combined.count - len)
      if lo <= hi {
        for pos in lo...hi {
          if WordCandidateHistory.matchesAt(combined, pos: pos, pivot: pivot, textUnits: textUnits) {
            return Match(entry: e, deleteLeft: pivot - pos, deleteRight: pos + len - pivot)
          }
        }
      }
    }
    return nil
  }

  /// The readings of the word `text` when it was last entered here; empty when unknown.
  func candidatesOf(_ text: String) -> [String] {
    for i in stride(from: entries.count - 1, through: 0, by: -1) {
      if entries[i].text == text {
        return entries[i].candidates
      }
    }
    return []
  }

  /// Returns the alternate candidates for `match`, excluding its currently committed text.
  static func alternatesFor(_ match: Match?) -> [String] {
    guard let match else { return [] }
    var out: [String] = []
    out.reserveCapacity(match.entry.candidates.count)
    for c in match.entry.candidates {
      if c != match.entry.text {
        out.append(c)
      }
    }
    return out
  }

  /// Returns the trailing word token in `left`, or `""` when none ends it.
  static func trailingToken(_ left: String?) -> String {
    guard let left, !left.isEmpty else { return "" }
    let units = Array(left.utf16)
    let end = units.count
    var start = end
    while start > 0 && isWordChar(units[start - 1]) {
      start -= 1
    }
    if start >= end {
      return ""
    }
    let slice = Array(units[start..<end])
    return String(utf16CodeUnits: slice, count: slice.count)
  }

  static func isWordChar(_ c: UInt16) -> Bool {
    if (c >= 0x0D00 && c <= 0x0D7F) || c == 0x200C || c == 0x200D {
      return true
    }
    guard let scalar = Unicode.Scalar(c) else { return false }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
      .decimalNumber:
      return true
    default:
      return false
    }
  }

  private static func matchesAt(
    _ combined: [UInt16], pos: Int, pivot: Int, textUnits: [UInt16]
  ) -> Bool {
    let len = textUnits.count
    if pos < 0 || pos + len > combined.count || pivot < pos || pivot > pos + len {
      return false
    }
    for i in 0..<len {
      if combined[pos + i] != textUnits[i] {
        return false
      }
    }
    if pos > 0 && isWordChar(combined[pos - 1]) {
      return false
    }
    return pos + len == combined.count || !isWordChar(combined[pos + len])
  }
}
