import Foundation

/// One prediction surfaced on the Space bar pill, Suggest bar, or expanded chooser pane.
/// Mirrors Android `GlideDecoder.SpacePrediction` (v1.65.13) as a standalone value type so
/// `RecentWord`, `EmojiSuggestions`, and Layer 1B engines share one clean type with zero
/// circular dependencies.
struct SpacePrediction: Equatable {
  /// Text to insert when committed.
  let text: String
  /// UTF-16 characters before the cursor to replace first (sandhi stem change or whole-word fix).
  let deleteLeft: Int
  /// UTF-16 characters after the cursor to replace (non-zero when swapping a tapped word mid-span).
  let deleteRight: Int
  /// True for an attached suffix/completion or whole-word replacement (no trailing space).
  let attach: Bool
  /// True when this replaces the entire typed word (Manglish alternate, typo fix, completion).
  let replaceWord: Bool
  /// True when surfaced as a saved alternate for a word tapped anywhere in the buffer.
  let isAlternate: Bool
  /// True when a standalone insert chip (e.g. post-Backspace recovery) omits a trailing space.
  let insertWithoutSpace: Bool
  /// True when this Suggest-bar chip collapses multiple continuations sharing a common prefix.
  let isPrefixGroup: Bool
  /// Underlying leaf predictions when `isPrefixGroup` is true, or `nil` otherwise.
  let groupMembers: [SpacePrediction]?
  /// True when this chip is a cross-word join swap replacing the previous word boundary.
  let isJoin: Bool
  /// True when this chip is a contextual or quick-reaction emoji suggestion.
  let isEmoji: Bool
  /// Another way to read all the typed letters, not a longer word that begins with them.
  let reading: Bool
  /// Compact label drawn on the pill or strip (never begins with a lone combining mark).
  let display: String
  /// Confidence score in sixteenths of a nat (lower is more certain).
  let score: Int

  init(
    text: String,
    deleteLeft: Int = 0,
    deleteRight: Int = 0,
    attach: Bool = false,
    replaceWord: Bool = false,
    isAlternate: Bool = false,
    insertWithoutSpace: Bool = false,
    display: String? = nil,
    score: Int = 0,
    isPrefixGroup: Bool = false,
    groupMembers: [SpacePrediction]? = nil,
    isJoin: Bool = false,
    isEmoji: Bool = false,
    reading: Bool = false
  ) {
    self.text = text
    self.deleteLeft = deleteLeft
    self.deleteRight = deleteRight
    self.attach = attach
    self.replaceWord = replaceWord
    self.isAlternate = isAlternate
    self.insertWithoutSpace = insertWithoutSpace
    self.isPrefixGroup = isPrefixGroup
    self.groupMembers = groupMembers
    self.isJoin = isJoin
    self.isEmoji = isEmoji
    self.reading = reading
    self.display = display ?? text
    self.score = score
  }

  func withScore(_ newScore: Int) -> SpacePrediction {
    if newScore == score { return self }
    return SpacePrediction(
      text: text,
      deleteLeft: deleteLeft,
      deleteRight: deleteRight,
      attach: attach,
      replaceWord: replaceWord,
      isAlternate: isAlternate,
      insertWithoutSpace: insertWithoutSpace,
      display: display,
      score: newScore,
      isPrefixGroup: isPrefixGroup,
      groupMembers: groupMembers,
      isJoin: isJoin,
      isEmoji: isEmoji,
      reading: reading
    )
  }

  func asJoin() -> SpacePrediction {
    if isJoin { return self }
    return SpacePrediction(
      text: text,
      deleteLeft: deleteLeft,
      deleteRight: deleteRight,
      attach: attach,
      replaceWord: replaceWord,
      isAlternate: isAlternate,
      insertWithoutSpace: insertWithoutSpace,
      display: display,
      score: score,
      isPrefixGroup: isPrefixGroup,
      groupMembers: groupMembers,
      isJoin: true,
      isEmoji: isEmoji,
      reading: reading
    )
  }

  func withText(_ newText: String) -> SpacePrediction {
    return withTextAndDelete(newText, deleteLeft: deleteLeft)
  }

  func withTextAndDelete(_ newText: String, deleteLeft newDeleteLeft: Int) -> SpacePrediction {
    let nextDisplay =
      (attach && !replaceWord && display.hasPrefix("+")) ? ("+" + newText) : newText
    return SpacePrediction(
      text: newText,
      deleteLeft: newDeleteLeft,
      deleteRight: deleteRight,
      attach: attach,
      replaceWord: replaceWord,
      isAlternate: isAlternate,
      insertWithoutSpace: insertWithoutSpace,
      display: nextDisplay,
      score: score,
      isPrefixGroup: isPrefixGroup,
      groupMembers: groupMembers,
      isJoin: isJoin,
      isEmoji: isEmoji,
      reading: reading
    )
  }

  static func emoji(_ emoji: String, score: Int) -> SpacePrediction {
    return SpacePrediction(
      text: emoji,
      deleteLeft: 0,
      deleteRight: 0,
      attach: false,
      replaceWord: false,
      isAlternate: false,
      insertWithoutSpace: false,
      display: emoji,
      score: score,
      isPrefixGroup: false,
      groupMembers: nil,
      isJoin: false,
      isEmoji: true,
      reading: false
    )
  }
}

/// The word just entered and what may take its place: which chips the Suggest bar offers right
/// after a tapped, glided, or handwritten word, and which come back when that word is erased.
/// Pure functions; the controller keeps the `RecentCommitContext` until the next word.
///
/// Port of Android `RecentWord.java` with exact algorithmic parity.
enum RecentWord {
  /// Matches Android `VaramozhiImeService.INLINE_REPLACE_LIMIT`.
  static let inlineReplaceLimit = 2

  /// Lightweight value bridge for `FormChooser.Choice` (Layer 1B).
  struct FormChoice: Equatable {
    let text: String
    let others: [String]
    let sure: Bool

    init(text: String, others: [String], sure: Bool = false) {
      self.text = text
      self.others = others
      self.sure = sure
    }
  }

  /// Lightweight value bridge for `GlideDecoder.Candidate` (with v1.65.13 `inlineReadings` and
  /// `promoteJoin` metadata). Construct directly from an existing `GlideDecoder.Candidate` or
  /// from Layer 1B's updated `GlideDecoder.Candidate`.
  struct GlideCandidate: Equatable {
    let text: String
    let deleteLeft: Int
    let attach: Bool
    let inlineReadings: Int
    let promoteJoin: Bool

    init(
      text: String,
      deleteLeft: Int = 0,
      attach: Bool = false,
      inlineReadings: Int = 0,
      promoteJoin: Bool = false
    ) {
      self.text = text
      self.deleteLeft = deleteLeft
      self.attach = attach
      self.inlineReadings = inlineReadings
      self.promoteJoin = promoteJoin
    }

    init(
      _ candidate: GlideDecoder.Candidate,
      inlineReadings: Int = 0,
      promoteJoin: Bool = false
    ) {
      self.text = candidate.text
      self.deleteLeft = candidate.deleteLeft
      self.attach = candidate.attach
      self.inlineReadings = inlineReadings
      self.promoteJoin = promoteJoin
    }
  }

  /// Snapshot of the most recently committed glide, tap, or handwriting result so the Suggest bar
  /// can show inline replacement chips (with Latin promoted to slot 0) alongside continuations,
  /// and so one Backspace tap can restore the full candidate list as tap-to-insert recovery chips.
  struct RecentCommitContext: Equatable {
    let committedWord: String
    let expectedTrailing: String
    let wasAttach: Bool
    let inlineAltLimit: Int
    let historyEntryId: Int
    let replaceItems: [SpacePrediction]
    let recoveryItems: [SpacePrediction]
    let historyTexts: [String]
    /// What follows the word in the text and is kept when a swap chip replaces it: the space or
    /// punctuation after a tapped word (`buildFormCommitContext`); empty for a glide.
    let trailing: String

    init(
      committedWord: String,
      expectedTrailing: String,
      wasAttach: Bool,
      inlineAltLimit: Int,
      historyEntryId: Int,
      replaceItems: [SpacePrediction],
      recoveryItems: [SpacePrediction],
      historyTexts: [String],
      trailing: String = ""
    ) {
      self.committedWord = committedWord
      self.expectedTrailing = expectedTrailing
      self.wasAttach = wasAttach
      self.inlineAltLimit = inlineAltLimit
      self.historyEntryId = historyEntryId
      self.replaceItems = replaceItems
      self.recoveryItems = recoveryItems
      self.historyTexts = historyTexts
      self.trailing = trailing
    }
  }

  /// Promotes the first pure-ASCII Latin chip from `startIndex...` to `startIndex` when the
  /// committed word itself is non-Latin (matches `VaramozhiImeService.promoteFirstAsciiLatin`).
  static func promoteFirstAsciiLatin(
    _ items: inout [SpacePrediction], startIndex: Int, committedWord: String
  ) {
    if TextNearCursor.isPureAsciiLatin(committedWord) || items.count <= startIndex + 1 {
      return
    }
    for i in startIndex..<items.count {
      if TextNearCursor.isPureAsciiLatin(items[i].display) {
        if i != startIndex {
          let latin = items.remove(at: i)
          items.insert(latin, at: startIndex)
        }
        return
      }
    }
  }

  /// String-list counterpart of `promoteFirstAsciiLatin`.
  static func promoteFirstAsciiLatinStrings(_ items: inout [String], committedWord: String) {
    if TextNearCursor.isPureAsciiLatin(committedWord) || items.count <= 1 {
      return
    }
    for i in 0..<items.count {
      if TextNearCursor.isPureAsciiLatin(items[i]) {
        if i != 0 {
          let latin = items.remove(at: i)
          items.insert(latin, at: 0)
        }
        return
      }
    }
  }

  /// The swap chips for a tapped word entered as `choice.text` and followed by `trailing`: each
  /// replaces the word and keeps what follows it.
  static func buildFormCommitContext(
    choice: FormChoice,
    trailing: String,
    historyTexts: [String],
    historyEntryId: Int
  ) -> RecentCommitContext? {
    let committed = choice.text
    let committedLen = committed.utf16.count
    let trailingLen = trailing.utf16.count
    var replace: [SpacePrediction] = []
    var recovery: [SpacePrediction] = []
    replace.reserveCapacity(choice.others.count)
    recovery.reserveCapacity(choice.others.count + 1)
    recovery.append(
      SpacePrediction(
        text: committed,
        deleteLeft: 0,
        deleteRight: 0,
        attach: false,
        replaceWord: false,
        isAlternate: true,
        insertWithoutSpace: true,
        display: committed,
        score: 50
      ))
    for (i, other) in choice.others.enumerated() {
      replace.append(
        SpacePrediction(
          text: other,
          deleteLeft: committedLen + trailingLen,
          deleteRight: 0,
          attach: true,
          replaceWord: true,
          isAlternate: true,
          insertWithoutSpace: false,
          display: other,
          score: 100 + i
        ))
      recovery.append(
        SpacePrediction(
          text: other,
          deleteLeft: 0,
          deleteRight: 0,
          attach: false,
          replaceWord: false,
          isAlternate: true,
          insertWithoutSpace: true,
          display: other,
          score: 60 + i
        ))
    }
    if replace.isEmpty {
      return nil
    }
    return RecentCommitContext(
      committedWord: committed,
      expectedTrailing: committed + trailing,
      wasAttach: false,
      inlineAltLimit: choice.sure ? 1 : max(inlineReplaceLimit, replace.count),
      historyEntryId: historyEntryId,
      replaceItems: replace,
      recoveryItems: recovery,
      historyTexts: historyTexts,
      trailing: trailing
    )
  }

  /// Prepends up to two English spell-correction swap chips right after committing a Latin word.
  /// Pass `corrs.map(\.word)` from `EnglishEngine.Suggestion` (Layer 1B).
  static func prependSpellSwaps(
    base: RecentCommitContext?,
    committed: String,
    trailing: String,
    historyTexts: [String],
    historyEntryId: Int,
    correctionWords: [String]?
  ) -> RecentCommitContext? {
    guard let correctionWords, !correctionWords.isEmpty else {
      return base
    }
    let delL = committed.utf16.count + trailing.utf16.count
    let baseReplace = base?.replaceItems ?? []
    let baseRecovery = base?.recoveryItems ?? []
    var replace: [SpacePrediction] = []
    replace.reserveCapacity(baseReplace.count + correctionWords.count)
    var recovery: [SpacePrediction] = []
    recovery.reserveCapacity(baseRecovery.count + correctionWords.count + 1)
    var nextHistory = historyTexts
    if baseRecovery.isEmpty {
      recovery.append(
        SpacePrediction(
          text: committed,
          deleteLeft: 0,
          deleteRight: 0,
          attach: false,
          replaceWord: false,
          isAlternate: true,
          insertWithoutSpace: true,
          display: committed,
          score: 50
        ))
    } else {
      recovery.append(contentsOf: baseRecovery)
    }
    var added = 0
    for w in correctionWords {
      if added >= 2 { break }
      if w.isEmpty || w.caseInsensitiveCompare(committed) == .orderedSame {
        continue
      }
      replace.append(
        SpacePrediction(
          text: w,
          deleteLeft: delL,
          deleteRight: 0,
          attach: true,
          replaceWord: true,
          isAlternate: true,
          insertWithoutSpace: false,
          display: w,
          score: 96 + added
        ))
      if !containsDisplay(recovery, display: w) {
        recovery.append(
          SpacePrediction(
            text: w,
            deleteLeft: 0,
            deleteRight: 0,
            attach: false,
            replaceWord: false,
            isAlternate: true,
            insertWithoutSpace: true,
            display: w,
            score: 55 + added
          ))
      }
      if !nextHistory.contains(w) {
        nextHistory.append(w)
      }
      added += 1
    }
    if added == 0 {
      return base
    }
    for p in baseReplace {
      if !containsDisplay(replace, display: p.display) {
        replace.append(p)
      }
    }
    let limit = max(inlineReplaceLimit, replace.count)
    return RecentCommitContext(
      committedWord: committed,
      expectedTrailing: committed + trailing,
      wasAttach: false,
      inlineAltLimit: limit,
      historyEntryId: historyEntryId,
      replaceItems: replace,
      recoveryItems: recovery,
      historyTexts: nextHistory,
      trailing: trailing
    )
  }

  /// Inserts one-tap `+suffix` chips into a tapped word's post-commit swap context.
  static func appendJoinSwaps(
    base: RecentCommitContext?, joins: [SpacePrediction]?
  ) -> RecentCommitContext? {
    guard let base, let joins, !joins.isEmpty else {
      return base
    }
    var replace: [SpacePrediction] = []
    replace.reserveCapacity(base.replaceItems.count + joins.count)
    let insertAt = min(1, base.replaceItems.count)
    for i in 0..<insertAt {
      replace.append(base.replaceItems[i])
    }
    for j in joins {
      if !containsDisplay(base.replaceItems, display: j.display) {
        replace.append(j.asJoin())
      }
    }
    for i in insertAt..<base.replaceItems.count {
      replace.append(base.replaceItems[i])
    }
    return RecentCommitContext(
      committedWord: base.committedWord,
      expectedTrailing: base.expectedTrailing,
      wasAttach: base.wasAttach,
      inlineAltLimit: max(base.inlineAltLimit, replace.count),
      historyEntryId: base.historyEntryId,
      replaceItems: replace,
      recoveryItems: base.recoveryItems,
      historyTexts: base.historyTexts,
      trailing: base.trailing
    )
  }

  static func containsDisplay(_ list: [SpacePrediction], display: String) -> Bool {
    return list.contains { $0.display == display }
  }

  static func buildGlideCommitContext(
    committed: GlideCandidate?,
    joins: Bool,
    hasPrev: Bool,
    prevTok: String?,
    removed: String?,
    modeAlts: [GlideCandidate]?,
    otherModeAlts: [GlideCandidate]?,
    extraWordAlts: [String]?,
    autoAccepted: Bool,
    historyEntryId: Int
  ) -> RecentCommitContext? {
    guard let committed, !committed.text.isEmpty else { return nil }
    let safePrev = prevTok ?? ""
    let safePrevUnits = Array(safePrev.utf16)
    let safeRemoved = removed ?? ""
    let safeRemovedUnits = Array(safeRemoved.utf16)
    let committedLen = committed.text.utf16.count
    let maxCands = WordCandidateHistory.maxCandidates

    var replace: [SpacePrediction] = []
    var recovery: [SpacePrediction] = []
    var seenReplace = Set<String>()
    var seenRecovery = Set<String>()
    var history: [String] = []
    var seenHistory = Set<String>()

    func addHistory(_ s: String) {
      if seenHistory.insert(s).inserted {
        history.append(s)
      }
    }

    let committedWord: String
    let expectedTrailing: String
    var promotedJoins = 0

    if joins {
      committedWord = "+" + committed.text
      expectedTrailing = committed.text
      let remLen = safeRemovedUnits.count
      if !safePrevUnits.isEmpty && safePrevUnits.count >= remLen {
        addHistory(utf16Prefix(safePrevUnits, count: safePrevUnits.count - remLen) + committed.text)
      }
      recovery.append(
        SpacePrediction(
          text: committed.text,
          deleteLeft: remLen,
          deleteRight: 0,
          attach: true,
          replaceWord: false,
          isAlternate: true,
          insertWithoutSpace: true,
          display: committedWord,
          score: 50
        ))
      seenRecovery.insert(committedWord)

      if let modeAlts {
        for mc in modeAlts {
          if replace.count >= maxCands { break }
          if !mc.attach || mc.text.isEmpty || mc.text == committed.text
            || safePrevUnits.count < mc.deleteLeft
          {
            continue
          }
          let disp = "+" + mc.text
          let delL: Int
          let ins: String
          if mc.deleteLeft <= remLen {
            delL = committedLen
            ins = utf16Prefix(safeRemovedUnits, count: remLen - mc.deleteLeft) + mc.text
          } else {
            delL = committedLen + (mc.deleteLeft - remLen)
            ins = mc.text
          }
          if seenReplace.insert(disp).inserted {
            replace.append(
              SpacePrediction(
                text: ins,
                deleteLeft: delL,
                deleteRight: 0,
                attach: true,
                replaceWord: true,
                isAlternate: true,
                insertWithoutSpace: false,
                display: disp,
                score: 100 + replace.count
              ).asJoin())
          }
          if seenRecovery.insert(disp).inserted && recovery.count < maxCands {
            recovery.append(
              SpacePrediction(
                text: mc.text,
                deleteLeft: mc.deleteLeft,
                deleteRight: 0,
                attach: true,
                replaceWord: false,
                isAlternate: true,
                insertWithoutSpace: true,
                display: disp,
                score: 60 + recovery.count
              ))
          }
          if !safePrevUnits.isEmpty {
            addHistory(utf16Prefix(safePrevUnits, count: safePrevUnits.count - mc.deleteLeft) + mc.text)
          }
        }
      }

      var otherAdded = 0
      if let otherModeAlts {
        for oc in otherModeAlts {
          if replace.count >= maxCands || otherAdded >= 8 { break }
          if oc.text.isEmpty { continue }
          let disp = oc.text
          if seenReplace.insert(disp).inserted {
            replace.append(
              SpacePrediction(
                text: safeRemoved + " " + oc.text,
                deleteLeft: committedLen,
                deleteRight: 0,
                attach: true,
                replaceWord: true,
                isAlternate: true,
                insertWithoutSpace: false,
                display: disp,
                score: 150 + replace.count
              ))
            otherAdded += 1
          }
          if seenRecovery.insert(disp).inserted && recovery.count < maxCands {
            recovery.append(
              SpacePrediction(
                text: oc.text,
                deleteLeft: 0,
                deleteRight: 0,
                attach: false,
                replaceWord: false,
                isAlternate: true,
                insertWithoutSpace: true,
                display: disp,
                score: 110 + recovery.count
              ))
          }
        }
      }

      if let extraWordAlts {
        for ea in extraWordAlts {
          if replace.count >= maxCands { break }
          if ea.isEmpty || !seenReplace.insert(ea).inserted { continue }
          replace.append(
            SpacePrediction(
              text: safeRemoved + " " + ea,
              deleteLeft: committedLen,
              deleteRight: 0,
              attach: true,
              replaceWord: true,
              isAlternate: true,
              insertWithoutSpace: false,
              display: ea,
              score: 180 + replace.count
            ))
          if seenRecovery.insert(ea).inserted && recovery.count < maxCands {
            recovery.append(
              SpacePrediction(
                text: ea,
                deleteLeft: 0,
                deleteRight: 0,
                attach: false,
                replaceWord: false,
                isAlternate: true,
                insertWithoutSpace: true,
                display: ea,
                score: 140 + recovery.count
              ))
          }
        }
      }
    } else {
      committedWord = committed.text
      expectedTrailing = hasPrev ? (" " + committed.text) : committed.text
      let expectedTrailingLen = expectedTrailing.utf16.count
      addHistory(committedWord)
      seenReplace.insert(committedWord)
      recovery.append(
        SpacePrediction(
          text: committedWord,
          deleteLeft: 0,
          deleteRight: 0,
          attach: false,
          replaceWord: false,
          isAlternate: true,
          insertWithoutSpace: true,
          display: committedWord,
          score: 50
        ))
      seenRecovery.insert(committedWord)

      if let modeAlts {
        for mc in modeAlts {
          if replace.count >= maxCands { break }
          if mc.attach || mc.text.isEmpty { continue }
          addHistory(mc.text)
          if seenReplace.insert(mc.text).inserted {
            replace.append(
              SpacePrediction(
                text: mc.text,
                deleteLeft: committedLen,
                deleteRight: 0,
                attach: true,
                replaceWord: true,
                isAlternate: true,
                insertWithoutSpace: false,
                display: mc.text,
                score: 100 + replace.count
              ))
          }
          if seenRecovery.insert(mc.text).inserted && recovery.count < maxCands {
            recovery.append(
              SpacePrediction(
                text: mc.text,
                deleteLeft: 0,
                deleteRight: 0,
                attach: false,
                replaceWord: false,
                isAlternate: true,
                insertWithoutSpace: true,
                display: mc.text,
                score: 60 + recovery.count
              ))
          }
        }
      }

      if hasPrev, let otherModeAlts {
        var otherAdded = 0
        for oc in otherModeAlts {
          if replace.count >= maxCands || otherAdded >= 8 { break }
          if !oc.attach || oc.text.isEmpty || safePrevUnits.count < oc.deleteLeft {
            continue
          }
          let disp = "+" + oc.text
          if seenReplace.insert(disp).inserted {
            let joinChip = SpacePrediction(
              text: oc.text,
              deleteLeft: expectedTrailingLen + oc.deleteLeft,
              deleteRight: 0,
              attach: true,
              replaceWord: true,
              isAlternate: true,
              insertWithoutSpace: false,
              display: disp,
              score: 150 + replace.count
            ).asJoin()
            if oc.promoteJoin && promotedJoins == 0 {
              replace.insert(joinChip, at: 0)
              promotedJoins += 1
            } else {
              replace.append(joinChip)
            }
            otherAdded += 1
          }
          if seenRecovery.insert(disp).inserted && recovery.count < maxCands {
            recovery.append(
              SpacePrediction(
                text: oc.text,
                deleteLeft: oc.deleteLeft,
                deleteRight: 0,
                attach: true,
                replaceWord: false,
                isAlternate: true,
                insertWithoutSpace: true,
                display: disp,
                score: 110 + recovery.count
              ))
          }
        }
      }

      if let extraWordAlts {
        for ea in extraWordAlts {
          if replace.count >= maxCands { break }
          if ea.isEmpty { continue }
          addHistory(ea)
          if seenReplace.insert(ea).inserted {
            replace.append(
              SpacePrediction(
                text: ea,
                deleteLeft: committedLen,
                deleteRight: 0,
                attach: true,
                replaceWord: true,
                isAlternate: true,
                insertWithoutSpace: false,
                display: ea,
                score: 180 + replace.count
              ))
          }
          if seenRecovery.insert(ea).inserted && recovery.count < maxCands {
            recovery.append(
              SpacePrediction(
                text: ea,
                deleteLeft: 0,
                deleteRight: 0,
                attach: false,
                replaceWord: false,
                isAlternate: true,
                insertWithoutSpace: true,
                display: ea,
                score: 140 + recovery.count
              ))
          }
        }
      }
    }

    if replace.isEmpty {
      return nil
    }
    promoteFirstAsciiLatin(&replace, startIndex: 0, committedWord: committedWord)
    promoteFirstAsciiLatin(&recovery, startIndex: 1, committedWord: committedWord)
    return RecentCommitContext(
      committedWord: committedWord,
      expectedTrailing: expectedTrailing,
      wasAttach: joins,
      inlineAltLimit: autoAccepted
        ? (max(inlineReplaceLimit, committed.inlineReadings) + promotedJoins)
        : 0,
      historyEntryId: historyEntryId,
      replaceItems: replace,
      recoveryItems: recovery,
      historyTexts: history
    )
  }

  static func buildWordCommitContext(
    committedWord: String?,
    expectedTrailing: String?,
    attached: Bool,
    rawAlts: [String]?,
    historyTexts: [String]?,
    autoAccepted: Bool,
    historyEntryId: Int,
    trailing: String = ""
  ) -> RecentCommitContext? {
    guard let committedWord, !committedWord.isEmpty, let rawAlts, rawAlts.count >= 2 else {
      return nil
    }
    let committedLen = committedWord.utf16.count
    let trailingLen = trailing.utf16.count
    let maxCands = WordCandidateHistory.maxCandidates
    var replace: [SpacePrediction] = []
    var recovery: [SpacePrediction] = []
    var seen = Set<String>([committedWord])
    recovery.append(
      SpacePrediction(
        text: committedWord,
        deleteLeft: 0,
        deleteRight: 0,
        attach: attached,
        replaceWord: false,
        isAlternate: true,
        insertWithoutSpace: true,
        display: committedWord,
        score: 50
      ))
    for alt in rawAlts {
      if replace.count >= maxCands { break }
      if alt.isEmpty || !seen.insert(alt).inserted { continue }
      replace.append(
        SpacePrediction(
          text: alt,
          deleteLeft: committedLen + trailingLen,
          deleteRight: 0,
          attach: true,
          replaceWord: true,
          isAlternate: true,
          insertWithoutSpace: false,
          display: alt,
          score: 100 + replace.count
        ))
      if recovery.count < maxCands {
        recovery.append(
          SpacePrediction(
            text: alt,
            deleteLeft: 0,
            deleteRight: 0,
            attach: attached,
            replaceWord: false,
            isAlternate: true,
            insertWithoutSpace: true,
            display: alt,
            score: 60 + recovery.count
          ))
      }
    }
    if replace.isEmpty {
      return nil
    }
    promoteFirstAsciiLatin(&replace, startIndex: 0, committedWord: committedWord)
    promoteFirstAsciiLatin(&recovery, startIndex: 1, committedWord: committedWord)
    let hist: [String]
    if let historyTexts, !historyTexts.isEmpty {
      hist = historyTexts
    } else {
      hist = rawAlts
    }
    let exp: String
    if let expectedTrailing, !expectedTrailing.isEmpty {
      exp = expectedTrailing
    } else {
      exp = committedWord + trailing
    }
    return RecentCommitContext(
      committedWord: committedWord,
      expectedTrailing: exp,
      wasAttach: attached,
      inlineAltLimit: autoAccepted ? inlineReplaceLimit : 0,
      historyEntryId: historyEntryId,
      replaceItems: replace,
      recoveryItems: recovery,
      historyTexts: hist,
      trailing: trailing
    )
  }

  static func buildSwappedCommitContext(
    prev: RecentCommitContext?, newWord: String?, historyEntryId: Int
  ) -> RecentCommitContext? {
    guard let prev, !prev.wasAttach, let newWord, !newWord.isEmpty else {
      return nil
    }
    let newLen = newWord.utf16.count
    let lenDelta = newLen - prev.committedWord.utf16.count
    let trail = prev.trailing.utf16.count
    var replace: [SpacePrediction] = []
    replace.reserveCapacity(prev.replaceItems.count)
    var seen = Set<String>([newWord, prev.committedWord])
    replace.append(
      SpacePrediction(
        text: prev.committedWord,
        deleteLeft: newLen + trail,
        deleteRight: 0,
        attach: true,
        replaceWord: true,
        isAlternate: true,
        insertWithoutSpace: false,
        display: prev.committedWord,
        score: 100
      ))
    for old in prev.replaceItems {
      if old.display == newWord || !seen.insert(old.display).inserted {
        continue
      }
      let nextDel = old.isJoin ? max(0, old.deleteLeft + lenDelta) : (newLen + trail)
      let rebuilt = SpacePrediction(
        text: old.text,
        deleteLeft: nextDel,
        deleteRight: 0,
        attach: true,
        replaceWord: true,
        isAlternate: true,
        insertWithoutSpace: false,
        display: old.display,
        score: 100 + replace.count
      )
      replace.append(old.isJoin ? rebuilt.asJoin() : rebuilt)
    }
    var recovery: [SpacePrediction] = []
    recovery.reserveCapacity(prev.recoveryItems.count)
    recovery.append(
      SpacePrediction(
        text: newWord,
        deleteLeft: 0,
        deleteRight: 0,
        attach: false,
        replaceWord: false,
        isAlternate: true,
        insertWithoutSpace: true,
        display: newWord,
        score: 50
      ))
    for old in prev.recoveryItems {
      if old.display != newWord {
        recovery.append(old)
      }
    }
    return RecentCommitContext(
      committedWord: newWord,
      expectedTrailing: newWord + prev.trailing,
      wasAttach: false,
      inlineAltLimit: max(inlineReplaceLimit, prev.inlineAltLimit),
      historyEntryId: historyEntryId,
      replaceItems: replace,
      recoveryItems: recovery,
      historyTexts: prev.historyTexts,
      trailing: prev.trailing
    )
  }

  static func appendUniquePredictions(
    into out: inout [SpacePrediction], extra: [SpacePrediction]?
  ) {
    guard let extra, !extra.isEmpty else { return }
    var seen = Set<String>(minimumCapacity: out.count * 2 + 1)
    for item in out {
      seen.insert(item.display)
    }
    for sp in extra {
      if seen.insert(sp.display).inserted {
        out.append(sp)
      }
    }
  }

  private static func utf16Prefix(_ units: [UInt16], count: Int) -> String {
    guard count > 0 else { return "" }
    let n = min(count, units.count)
    let slice = Array(units[0..<n])
    return String(utf16CodeUnits: slice, count: slice.count)
  }
}
