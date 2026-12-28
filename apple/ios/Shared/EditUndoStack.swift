import Foundation

/// Bounded per-field, in-memory undo stack for keyboard edits.
///
/// Each entry stores the text that was deleted (`Entry.removed`, `Entry.removedRight`) and the text
/// that replaced it (`Entry.inserted`, `Entry.insertedRight`) so `undo` can reverse the edit after
/// verifying that the live editor still ends with `inserted`.
///
/// Port of Android `EditUndoStack.java` with exact parity.
final class EditUndoStack {
  static let maxDepth = 16

  struct Entry: Equatable {
    let removed: String
    let removedRight: String
    let inserted: String
    /// What the edit put after the cursor: a space, or nothing.
    let insertedRight: String
    /// True for multi-character edits (swaps, commits, whole-word deletes) that should reveal ↶.
    let prominent: Bool
    /// Expected cursor offset right after the edit, or `-1` when unknown.
    let cursorAfter: Int

    init(
      removed: String,
      removedRight: String = "",
      inserted: String,
      insertedRight: String = "",
      prominent: Bool,
      cursorAfter: Int
    ) {
      self.removed = removed
      self.removedRight = removedRight
      self.inserted = inserted
      self.insertedRight = insertedRight
      self.prominent = prominent
      self.cursorAfter = cursorAfter
    }

    /// True when the editor text before the cursor still matches what this edit inserted.
    func matches(leftBeforeCursor: String?, currentCursor: Int) -> Bool {
      if cursorAfter >= 0 && currentCursor >= 0 && currentCursor != cursorAfter {
        return false
      }
      if inserted.isEmpty {
        return true
      }
      guard let leftBeforeCursor else { return false }
      // Compare exact UTF-16 suffix (matching Java String.endsWith without canonical folding).
      let leftUnits = Array(leftBeforeCursor.utf16)
      let insUnits = Array(inserted.utf16)
      if leftUnits.count < insUnits.count {
        return false
      }
      let offset = leftUnits.count - insUnits.count
      for i in 0..<insUnits.count {
        if leftUnits[offset + i] != insUnits[i] {
          return false
        }
      }
      return true
    }
  }

  private var stack: [Entry] = []

  init() {
    stack.reserveCapacity(EditUndoStack.maxDepth)
  }

  func push(removed: String?, inserted: String?, prominent: Bool, cursorAfter: Int) {
    push(
      removed: removed,
      removedRight: "",
      inserted: inserted,
      prominent: prominent,
      cursorAfter: cursorAfter
    )
  }

  func push(
    removed: String?,
    removedRight: String?,
    inserted: String?,
    prominent: Bool,
    cursorAfter: Int
  ) {
    let rem = removed ?? ""
    let remR = removedRight ?? ""
    let ins = inserted ?? ""
    if rem.isEmpty && remR.isEmpty && ins.isEmpty {
      return
    }
    if remR.isEmpty && rem == ins {
      return
    }
    push(
      Entry(
        removed: rem,
        removedRight: remR,
        inserted: ins,
        insertedRight: "",
        prominent: prominent,
        cursorAfter: cursorAfter
      ))
  }

  func push(_ entry: Entry) {
    if stack.count >= EditUndoStack.maxDepth {
      stack.removeFirst()
    }
    stack.append(entry)
  }

  /// The last edit put this after the cursor, too.
  func alsoInsertedRight(_ text: String) {
    guard let last = stack.popLast() else { return }
    stack.append(
      Entry(
        removed: last.removed,
        removedRight: last.removedRight,
        inserted: last.inserted,
        insertedRight: text,
        prominent: last.prominent,
        cursorAfter: last.cursorAfter
      ))
  }

  func peek() -> Entry? {
    return stack.last
  }

  func pop() -> Entry? {
    return stack.popLast()
  }

  func clear() {
    stack.removeAll(keepingCapacity: true)
  }

  func clearProminence() {
    guard let top = stack.last, top.prominent else { return }
    stack[stack.count - 1] = Entry(
      removed: top.removed,
      removedRight: top.removedRight,
      inserted: top.inserted,
      insertedRight: top.insertedRight,
      prominent: false,
      cursorAfter: top.cursorAfter
    )
  }

  var isEmpty: Bool { stack.isEmpty }

  var size: Int { stack.count }

  var hasProminentTop: Bool {
    return stack.last?.prominent ?? false
  }
}
