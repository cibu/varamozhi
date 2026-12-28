import Foundation

/// Pure-Swift scheduler and self-retiring state for quiet, contextual idle phantom hints.
///
/// Hints never write to `UITextDocumentProxy`. When `Show tips` is on and the keyboard is calm
/// (not composing), the idle demo cycles through all 17 applicable iOS features in repeating pairs
/// of 2 (`6_000ms` initial wait, `4_000ms` replay wait after toggling `Show tips`, `3_000ms`
/// breathers), starting with an unused feature (or an active teachable-moment trigger) before
/// walking round-robin through every available tip. The Android-only `voice` lesson (ID `9`) is
/// permanently unavailable on iOS since iOS omits a custom mic key.
///
/// Explicit `×` dismissals skip individual tips until `Show tips` is toggled off and back on,
/// which resets all state and replays from the start. Persistence supports `VPH5` serialization
/// with backwards-compatible loading of `VPH1`, `VPH2`, `VPH3`, `VPH4`, and `VPH5` strings.
///
/// Port of Android `PhantomHint.java` (v1.65.13) with exact timing and state parity.
final class PhantomHint {
  static let prefKey = "phantom_hint_state"
  private static let formatTagV1 = "VPH1"
  private static let formatTagV2 = "VPH2"
  private static let formatTagV3 = "VPH3"
  private static let formatTagV4 = "VPH4"
  private static let formatTag = "VPH5"
  private static let v1Count = 7
  private static let v3Count = 11
  private static let v4Count = 13

  /// Number of genuine uses of a feature before its idle tip retires permanently.
  static let usesToRetire = 2
  /// Number of distinct demos shown back-to-back in each idle burst.
  static let tipsPerIdleBatch = 2
  /// Maximum idle batches shown during one uninterrupted idle pause before resting.
  static let maxIdleBatches = 9
  /// Safety ceiling for one uninterrupted idle pause (covers all 17 iOS lessons in pairs of 2).
  static let maxTipsPerIdlePause = tipsPerIdleBatch * maxIdleBatches

  static let none = -1
  static let spaceAccept = 0
  static let flickUp = 1
  static let backspaceSwipe = 2
  static let spaceCursor = 3
  static let equalizer = 4
  static let handwrite = 5
  static let glide = 6
  static let longPress = 7
  static let emoji = 8
  /// Android-only custom mic voice dictation lesson; permanently masked unavailable on iOS.
  static let voice = 9
  static let settings = 10
  /// English and Malayalam in one line, without a language key.
  static let mix = 11
  /// Selected text can be put in the other letters.
  static let otherLetters = 12
  /// Glide a Malayalam ending right onto the previous word (sandhi join).
  static let glideJoin = 13
  /// Glide acronyms and tap the ⇄ bar chip to swap between Malayalam and English.
  static let swapScript = 14
  /// Pull down the Suggest bar (or tap ▾) to see all words and + continuations.
  static let pullSuggest = 15
  /// Hold the comma key for the visual Emoji picker.
  static let emojiPicker = 16
  /// Tap ↶ on the right of the Suggest bar to undo an edit or word deletion.
  static let undoEdit = 17
  static let count = 18

  /// Permanently unavailable bitmask on iOS (omits Android-only `voice` lesson).
  static let iosUnavailableMask = 1 << voice
  /// Number of applicable iOS lessons (all 18 except `voice`).
  static let iosLessonCount = count - 1

  /// Featured hint queued once (if unused) when existing users upgrade into this release.
  static let currentVersionCode = 118
  static let upgradeFeaturedHint = otherLetters

  /// Timing for repeating 2-demo idle bursts with a calm 6s initial wait and 3s breathers.
  static let idleDelayMs: Int64 = 6_000
  static let nextTipDelayMs: Int64 = 3_000
  static let nextBatchDelayMs: Int64 = 3_000
  static let replayDelayMs: Int64 = 4_000
  static let defaultDurationMs: Int64 = 4_800
  static let frameIntervalMs: Int64 = 33

  /// How long each live animated demo plays so both motion and outcome read clearly.
  static func durationMs(for id: Int) -> Int64 {
    switch id {
    case mix:
      return 6_800
    case glideJoin, swapScript, pullSuggest, equalizer, otherLetters:
      return 5_600
    case glide, handwrite, undoEdit:
      return 5_400
    case longPress, spaceCursor, voice, emojiPicker:
      return 5_000
    default:
      return defaultDurationMs
    }
  }

  private static let glideWords: [(letters: String, word: String)] = [
    ("keralam", "കേരളം"),
    ("thanks", "thanks"),
    ("sukham", "സുഖം"),
    ("friday", "Friday"),
  ]

  static func glideLetters(turn: Int) -> String {
    let n = glideWords.count
    return glideWords[((turn % n) + n) % n].letters
  }

  static func glideWord(turn: Int) -> String {
    let n = glideWords.count
    return glideWords[((turn % n) + n) % n].word
  }

  /// The suggestion chip that the tip highlights or taps beside the mock text box; `""` if none.
  static func chipOf(_ id: Int) -> String {
    switch id {
    case spaceAccept:
      return "സ്കൂൾ"
    case otherLetters:
      return "ഞാൻ വരാം"
    case swapScript:
      return "\u{21C4} cpm"
    case undoEdit:
      return "\u{21B6} Undo"
    default:
      return ""
    }
  }

  static let selectDragEnd: Float = 0.44
  static let chipTappedAt: Float = 0.64
  static let swapGlideEnd: Float = 0.42
  static let swapTapAt: Float = 0.68
  static let undoEraseEnd: Float = 0.34
  static let undoTapAt: Float = 0.66
  static let joinGlideStart: Float = 0.14
  static let joinGlideEnd: Float = 0.58
  static let joinSnapAt: Float = 0.64

  private static let mixedLine: [(keys: String, word: String)] = [
    ("naale", "നാളെ"),
    ("deadline", "deadline"),
    ("aanu", "ആണ്"),
  ]
  static let mixTypedAt: Float = 0.90

  /// The keys that a tip taps one after another, Space as a blank; `""` when it taps none.
  static func tappedKeys(_ id: Int) -> String {
    if id == emoji {
      return ":flame"
    }
    if id != mix {
      return ""
    }
    var out = ""
    for item in mixedLine {
      out += item.keys + " "
    }
    return out
  }

  /// How many keys have been tapped at `rawT`: at least one, the first is on its way.
  static func tapsDone(_ id: Int, rawT: Float) -> Int {
    let keys = tappedKeys(id).utf16.count
    let end: Float = id == mix ? mixTypedAt : 0.70
    let t = rawT.isFinite ? max(0, min(1, rawT)) : 0
    return max(1, min(keys, 1 + Int(t / end * Float(keys))))
  }

  static let glideMoveEnd: Float = 0.64
  static let glideSnapAt: Float = 0.70
  static let staticProgress: Float = 0.78
  static let maxStoredShows = 9
  private static let allMask = (1 << count) - 1

  /// Teachable-moment thresholds (prioritize the matching tip on the very next idle pause).
  static let spaceAcceptTaps = 2
  static let shiftLetterTaps = 2
  static let backspaceRunThreshold = 3
  static let cursorMoves = 1
  static let keyboardSwitches = 2
  static let eraseRetypeWindowMs: Int64 = 60_000

  private static let triggerOrder: [Int] = [
    mix, spaceAccept, flickUp, backspaceSwipe, spaceCursor, equalizer,
  ]

  /// Continuous round-robin tour order across all 17 applicable iOS keyboard features.
  static let idleOrder: [Int] = [
    glide,
    mix,
    glideJoin,
    swapScript,
    pullSuggest,
    spaceAccept,
    handwrite,
    backspaceSwipe,
    undoEdit,
    flickUp,
    longPress,
    spaceCursor,
    equalizer,
    otherLetters,
    emojiPicker,
    emoji,
    settings,
  ]
  private static let nonEmptyStartIndex = 4 // pullSuggest, spaceAccept

  /// Snapshot of the simulated inline input-buffer preview drawn alongside a phantom gesture.
  struct BufferFrame: Equatable {
    let text: String
    /// UTF-16 caret offset in `text`, or `-1` to hide the caret.
    let caret: Int
    /// Inclusive UTF-16 start offset of highlighted span, or `-1` when none.
    let selStart: Int
    /// Exclusive UTF-16 end offset of highlighted span.
    let selEnd: Int
    /// True when the highlight marks text about to be erased (uses destructive tint).
    let selDelete: Bool
    /// Where the word still being typed begins (underlined), or `-1`.
    let composeFrom: Int
    /// True when drawn as a mini text-entry box; false when drawn as an action chip or plain text.
    let isBuffer: Bool
    /// True when rendered directly as inline prose with no surrounding box or chip outline.
    let plainText: Bool

    static func box(_ text: String, caret: Int) -> BufferFrame {
      return BufferFrame(
        text: text, caret: caret, selStart: -1, selEnd: -1, selDelete: false,
        composeFrom: -1, isBuffer: true, plainText: false
      )
    }

    static func composingBox(_ before: String, word: String) -> BufferFrame {
      let text = before + word
      return BufferFrame(
        text: text, caret: text.utf16.count, selStart: -1, selEnd: -1, selDelete: false,
        composeFrom: before.utf16.count, isBuffer: true, plainText: false
      )
    }

    static func selectedBox(
      _ text: String, caret: Int, start: Int, end: Int, delete: Bool
    ) -> BufferFrame {
      return BufferFrame(
        text: text, caret: caret, selStart: start, selEnd: end, selDelete: delete,
        composeFrom: -1, isBuffer: true, plainText: false
      )
    }

    static func chip(_ text: String) -> BufferFrame {
      return BufferFrame(
        text: text, caret: -1, selStart: -1, selEnd: -1, selDelete: false,
        composeFrom: -1, isBuffer: false, plainText: false
      )
    }

    static func plain(_ text: String) -> BufferFrame {
      return BufferFrame(
        text: text, caret: -1, selStart: -1, selEnd: -1, selDelete: false,
        composeFrom: -1, isBuffer: false, plainText: true
      )
    }
  }

  // Persisted state.
  private var _usedMask = 0
  private var _dismissedMask = 0
  private var shownCounts = [Int](repeating: 0, count: count)
  private var usedCounts = [Int](repeating: 0, count: count)
  private var _consecutiveIgnored = 0
  private var _sessionCount = 0
  private var lastVersionCode = 0
  private var upgradeHint = none

  // Transient per-process and per-session tracking.
  private var sessionShownCount = 0
  private var idlePauseShownCount = 0
  private var lastShownId = none
  private var pendingMask = 0
  private var spaceChipTapCount = 0
  private var shiftLetterCount = 0
  private var backspaceRun = 0
  private var cursorMoveCount = 0
  private var keyboardSwitchCount = 0
  private var lastErasedWord = ""
  private var lastErasedAtMs: Int64 = 0
  private var dirty = false

  init() {}

  func reset() {
    _usedMask = 0
    _dismissedMask = 0
    for i in 0..<PhantomHint.count {
      shownCounts[i] = 0
      usedCounts[i] = 0
    }
    _consecutiveIgnored = 0
    _sessionCount = 0
    lastVersionCode = 0
    upgradeHint = PhantomHint.none
    sessionShownCount = 0
    idlePauseShownCount = 0
    lastShownId = PhantomHint.none
    pendingMask = 0
    spaceChipTapCount = 0
    shiftLetterCount = 0
    backspaceRun = 0
    cursorMoveCount = 0
    keyboardSwitchCount = 0
    lastErasedWord = ""
    lastErasedAtMs = 0
    dirty = false
  }

  /// Serializes persisted state into one tab-separated `VPH5` string.
  func serialize() -> String {
    var shownStr = ""
    shownStr.reserveCapacity(PhantomHint.count)
    var usedStr = ""
    usedStr.reserveCapacity(PhantomHint.count)
    for i in 0..<PhantomHint.count {
      shownStr.append(String(max(0, min(9, shownCounts[i]))))
      usedStr.append(String(max(0, min(9, usedCounts[i]))))
    }
    let up = PhantomHint.isValidId(upgradeHint) ? upgradeHint : PhantomHint.none
    return "\(PhantomHint.formatTag)\t\(_usedMask & PhantomHint.allMask)\t\(_dismissedMask & PhantomHint.allMask)\t\(shownStr)\t\(max(0, _consecutiveIgnored))\t\(max(0, _sessionCount))\t\(max(0, lastVersionCode))\t\(up)\t\(usedStr)"
  }

  /// Restores persisted state from `serialize()` (supports `VPH1`, `VPH2`, `VPH3`, `VPH4`, `VPH5`).
  /// Malformed input resets cleanly.
  func load(_ raw: String?) {
    reset()
    guard let raw, !raw.isEmpty else { return }
    let parts = raw.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    if parts.count < 8 {
      return
    }
    let expectedLen: Int
    if parts[0] == PhantomHint.formatTag {
      expectedLen = PhantomHint.count
    } else if parts[0] == PhantomHint.formatTagV4 {
      expectedLen = PhantomHint.v4Count
    } else if parts[0] == PhantomHint.formatTagV3 || parts[0] == PhantomHint.formatTagV2 {
      expectedLen = PhantomHint.v3Count
    } else if parts[0] == PhantomHint.formatTagV1 {
      expectedLen = PhantomHint.v1Count
    } else {
      return
    }
    let hasUsedCounts = parts.count >= 9 && parts[8].utf16.count == expectedLen
    let shownUnits = Array(parts[3].utf16)
    if shownUnits.count != expectedLen {
      return
    }
    let usedUnits = hasUsedCounts ? Array(parts[8].utf16) : []
    guard
      let uRaw = Int(parts[1]),
      let dRaw = Int(parts[2]),
      let ignoredRaw = Int(parts[4]),
      let sessionsRaw = Int(parts[5]),
      let verRaw = Int(parts[6]),
      let upRaw = Int(parts[7])
    else {
      reset()
      return
    }
    let mask = (1 << expectedLen) - 1
    let u = uRaw & mask
    let d = dRaw & mask
    var counts = [Int](repeating: 0, count: PhantomHint.count)
    var uCounts = [Int](repeating: 0, count: PhantomHint.count)
    for i in 0..<expectedLen {
      let ch = shownUnits[i]
      if ch < 0x0030 || ch > 0x0039 {
        return
      }
      counts[i] = min(PhantomHint.maxStoredShows, Int(ch - 0x0030))
      if hasUsedCounts {
        let uc = usedUnits[i]
        if uc < 0x0030 || uc > 0x0039 {
          return
        }
        uCounts[i] = Int(uc - 0x0030)
      } else if (u & (1 << i)) != 0 {
        uCounts[i] = PhantomHint.usesToRetire
      }
    }
    let ignored = max(0, min(999, ignoredRaw))
    let sessions = max(0, min(1_000_000, sessionsRaw))
    let ver = max(0, verRaw)
    let up = PhantomHint.isValidId(upRaw) ? upRaw : PhantomHint.none

    _usedMask = u
    _dismissedMask = d
    shownCounts = counts
    usedCounts = uCounts
    _consecutiveIgnored = ignored
    _sessionCount = sessions
    lastVersionCode = ver
    upgradeHint = (PhantomHint.isValidId(up) && !isDismissed(up)) ? up : PhantomHint.none
    dirty = false
  }

  func consumeDirty() -> Bool {
    let was = dirty
    dirty = false
    return was
  }

  /// Queues at most one unused featured hint when upgrading from an older app `versionCode`.
  func onAppVersion(_ versionCode: Int, featuredHintOnUpgrade: Int) {
    if versionCode <= 0 {
      return
    }
    if lastVersionCode > 0 && lastVersionCode < versionCode {
      if isEligible(featuredHintOnUpgrade) && upgradeHint != featuredHintOnUpgrade {
        upgradeHint = featuredHintOnUpgrade
        dirty = true
      }
      if _consecutiveIgnored != 0 {
        _consecutiveIgnored = 0
        dirty = true
      }
    }
    if lastVersionCode != versionCode {
      lastVersionCode = versionCode
      dirty = true
    }
  }

  /// Starts or restarts an input-view session; only fresh eligible sessions advance the counter.
  func onSessionStart(newSession: Bool, eligible: Bool) {
    backspaceRun = 0
    idlePauseShownCount = 0
    if newSession || (eligible && _sessionCount == 0) {
      sessionShownCount = 0
      if eligible && _sessionCount < 1_000_000 {
        _sessionCount += 1
        dirty = true
      }
    }
  }

  /// Resets the per-idle-pause cap whenever the user actively touches or types on the keyboard.
  func onUserInteraction() {
    idlePauseShownCount = 0
  }

  /// Re-enabling Show tips clears retired hints and queues a replayable hint on next idle.
  func onShowTipsEnabled() {
    _usedMask = 0
    _dismissedMask = 0
    for i in 0..<PhantomHint.count {
      shownCounts[i] = 0
      usedCounts[i] = 0
    }
    _consecutiveIgnored = 0
    if _sessionCount < 1 {
      _sessionCount = 1
    }
    upgradeHint = PhantomHint.glide
    sessionShownCount = 0
    idlePauseShownCount = 0
    lastShownId = PhantomHint.none
    pendingMask = 0
    spaceChipTapCount = 0
    shiftLetterCount = 0
    backspaceRun = 0
    cursorMoveCount = 0
    keyboardSwitchCount = 0
    lastErasedWord = ""
    dirty = true
  }

  /// Serialized replay seed written when Show tips is switched back on.
  static func replaySeed(versionCode: Int) -> String {
    let h = PhantomHint()
    h.lastVersionCode = max(0, versionCode)
    h.onShowTipsEnabled()
    return h.serialize()
  }

  /// True when `raw` is a fresh replay seed produced by `replaySeed(versionCode:)`.
  static func isReplaySeed(_ raw: String?) -> Bool {
    guard let raw, !raw.isEmpty else { return false }
    let h = PhantomHint()
    h.load(raw)
    return h._usedMask == 0
      && h._dismissedMask == 0
      && h._consecutiveIgnored == 0
      && h._sessionCount == 1
      && h.upgradeHint == glide
  }

  /// True when a queued replay or upgrade hint is waiting to play on the next eligible idle.
  var hasQueuedReplay: Bool {
    return PhantomHint.isValidId(upgradeHint)
      && (PhantomHint.iosUnavailableMask & (1 << upgradeHint)) == 0
      && !isDismissed(upgradeHint)
  }

  /// Delay before the next idle demo: `6_000ms` before the first demo of an idle stretch,
  /// `4_000ms` after toggling Show tips on, `3_000ms` between the two demos in a pair and before
  /// starting the next pair of two different demos.
  func nextIdleDelayMs(unavailableMask: Int = 0) -> Int64 {
    if hasQueuedReplay {
      return PhantomHint.replayDelayMs
    }
    if idlePauseShownCount == 0 {
      return PhantomHint.idleDelayMs
    }
    if (idlePauseShownCount % PhantomHint.tipsPerIdleBatch) == 0 {
      return PhantomHint.nextBatchDelayMs
    }
    if !hasAnotherEligible(excluding: lastShownId, unavailableMask: unavailableMask) {
      return PhantomHint.nextBatchDelayMs
    }
    return PhantomHint.nextTipDelayMs
  }

  /// True when another idle demo can still play during the current uninterrupted idle stretch.
  func canScheduleMoreInIdlePause(showTips: Bool, unavailableMask: Int = 0) -> Bool {
    if !showTips {
      return false
    }
    if canCycle(upgradeHint, unavailableMask: unavailableMask) {
      return true
    }
    if idlePauseShownCount >= PhantomHint.maxTipsPerIdlePause {
      return false
    }
    for id in PhantomHint.triggerOrder {
      if (pendingMask & (1 << id)) != 0 && canCycle(id, unavailableMask: unavailableMask) {
        return true
      }
    }
    if _sessionCount < 1 {
      return false
    }
    for id in PhantomHint.idleOrder {
      if canCycle(id, unavailableMask: unavailableMask) {
        return true
      }
    }
    return false
  }

  private func hasAnotherEligible(excluding excludeId: Int, unavailableMask: Int) -> Bool {
    for id in PhantomHint.idleOrder {
      if id != excludeId && canCycle(id, unavailableMask: unavailableMask) {
        return true
      }
    }
    return false
  }

  /// Records a genuine use of `id`; retires the feature permanently after `usesToRetire` real uses.
  func markUsed(_ id: Int) {
    if !PhantomHint.isValidId(id) {
      return
    }
    idlePauseShownCount = 0
    let bit = 1 << id
    if usedCounts[id] < 9 {
      usedCounts[id] += 1
      dirty = true
    }
    if usedCounts[id] >= PhantomHint.usesToRetire && (_usedMask & bit) == 0 {
      _usedMask |= bit
      dirty = true
    }
    pendingMask &= ~bit
    if upgradeHint == id {
      upgradeHint = PhantomHint.none
      dirty = true
    }
    if _consecutiveIgnored != 0 {
      _consecutiveIgnored = 0
      dirty = true
    }
    resetCounterFor(id)
  }

  /// Retires `id` after an explicit tap on its dismiss `×` button.
  func markDismissed(_ id: Int) {
    if !PhantomHint.isValidId(id) {
      return
    }
    let bit = 1 << id
    if (_dismissedMask & bit) == 0 {
      _dismissedMask |= bit
      dirty = true
    }
    pendingMask &= ~bit
    if upgradeHint == id {
      upgradeHint = PhantomHint.none
      dirty = true
    }
    resetCounterFor(id)
  }

  func recordManualSpaceChipTap() {
    guard isEligible(PhantomHint.spaceAccept) else { return }
    spaceChipTapCount += 1
    if spaceChipTapCount >= PhantomHint.spaceAcceptTaps {
      pendingMask |= (1 << PhantomHint.spaceAccept)
    }
  }

  func recordShiftLetterTap() {
    guard isEligible(PhantomHint.flickUp) else { return }
    shiftLetterCount += 1
    if shiftLetterCount >= PhantomHint.shiftLetterTaps {
      pendingMask |= (1 << PhantomHint.flickUp)
    }
  }

  func recordBackspaceTap() {
    guard isEligible(PhantomHint.backspaceSwipe) else {
      backspaceRun = 0
      return
    }
    backspaceRun += 1
    if backspaceRun >= PhantomHint.backspaceRunThreshold {
      pendingMask |= (1 << PhantomHint.backspaceSwipe)
    }
  }

  func resetBackspaceRun() {
    backspaceRun = 0
  }

  /// Whoever leaves for another keyboard may not know that this one writes both languages.
  func recordKeyboardSwitch() {
    if isEligible(PhantomHint.mix) {
      keyboardSwitchCount += 1
      if keyboardSwitchCount >= PhantomHint.keyboardSwitches {
        pendingMask |= (1 << PhantomHint.mix)
      }
    }
  }

  func recordExternalCursorMoveInWord() {
    guard isEligible(PhantomHint.spaceCursor) else { return }
    cursorMoveCount += 1
    if cursorMoveCount >= PhantomHint.cursorMoves {
      pendingMask |= (1 << PhantomHint.spaceCursor)
    }
  }

  func recordErasedMalayalamWord(_ word: String?, nowMs: Int64) {
    guard isEligible(PhantomHint.equalizer), let word else {
      lastErasedWord = ""
      return
    }
    let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.utf16.count >= 3 && PhantomHint.hasMalayalam(trimmed) {
      lastErasedWord = trimmed
      lastErasedAtMs = nowMs
    }
  }

  func recordCommittedMalayalamWord(_ word: String?, nowMs: Int64) {
    if lastErasedWord.isEmpty {
      return
    }
    let prev = lastErasedWord
    let age = nowMs - lastErasedAtMs
    lastErasedWord = ""
    guard isEligible(PhantomHint.equalizer), age >= 0, age <= PhantomHint.eraseRetypeWindowMs,
      let word
    else {
      return
    }
    if PhantomHint.isSimilarMalayalamWord(prev, word.trimmingCharacters(in: .whitespacesAndNewlines))
    {
      pendingMask |= (1 << PhantomHint.equalizer)
    }
  }

  func isDismissed(_ id: Int) -> Bool {
    return PhantomHint.isValidId(id) && (_dismissedMask & (1 << id)) != 0
  }

  /// True when `id` has neither been retired nor explicitly dismissed with `×` (and is available on iOS).
  func isEligible(_ id: Int) -> Bool {
    if !PhantomHint.isValidId(id) {
      return false
    }
    let bit = 1 << id
    if (PhantomHint.iosUnavailableMask & bit) != 0 {
      return false
    }
    return (_usedMask & bit) == 0 && (_dismissedMask & bit) == 0
  }

  private func canCycle(_ id: Int, unavailableMask: Int) -> Bool {
    let effectiveUnavailable = unavailableMask | PhantomHint.iosUnavailableMask
    return isEligible(id) && (effectiveUnavailable & (1 << id)) == 0
  }

  /// Picks the next demo tip during an idle pause, or `PhantomHint.none`.
  func pickForIdle(showTips: Bool, emptyBox: Bool, unavailableMask: Int = 0) -> Int {
    if !showTips {
      return PhantomHint.none
    }
    if canCycle(upgradeHint, unavailableMask: unavailableMask) {
      return upgradeHint
    }
    if idlePauseShownCount >= PhantomHint.maxTipsPerIdlePause {
      return PhantomHint.none
    }
    for id in PhantomHint.triggerOrder {
      if (pendingMask & (1 << id)) != 0 && canCycle(id, unavailableMask: unavailableMask) {
        return id
      }
    }
    if _sessionCount < 1 {
      return PhantomHint.none
    }
    let order = PhantomHint.idleOrder
    if lastShownId == PhantomHint.none {
      let start = emptyBox ? 0 : PhantomHint.nonEmptyStartIndex
      var bestUnused = PhantomHint.none
      var bestUnusedCount = Int.max
      for step in 0..<order.count {
        let id = order[(start + step) % order.count]
        if !canCycle(id, unavailableMask: unavailableMask) {
          continue
        }
        let c = shownCounts[id]
        if c < bestUnusedCount {
          bestUnusedCount = c
          bestUnused = id
        }
      }
      return bestUnused
    }
    var start = 0
    for i in 0..<order.count {
      if order[i] == lastShownId {
        start = (i + 1) % order.count
        break
      }
    }
    for step in 0..<order.count {
      let id = order[(start + step) % order.count]
      if canCycle(id, unavailableMask: unavailableMask) {
        return id
      }
    }
    return PhantomHint.none
  }

  /// Records that `id` started displaying and advances the round-robin cursor.
  func markShown(_ id: Int) {
    if !PhantomHint.isValidId(id) {
      return
    }
    sessionShownCount += 1
    idlePauseShownCount += 1
    lastShownId = id
    let bit = 1 << id
    pendingMask &= ~bit
    if upgradeHint == id {
      upgradeHint = PhantomHint.none
    }
    if shownCounts[id] < PhantomHint.maxStoredShows {
      shownCounts[id] += 1
    }
    if _consecutiveIgnored < 999 {
      _consecutiveIgnored += 1
    }
    resetCounterFor(id)
    dirty = true
  }

  private func resetCounterFor(_ id: Int) {
    switch id {
    case PhantomHint.spaceAccept:
      spaceChipTapCount = 0
    case PhantomHint.flickUp:
      shiftLetterCount = 0
    case PhantomHint.backspaceSwipe:
      backspaceRun = 0
    case PhantomHint.spaceCursor:
      cursorMoveCount = 0
    case PhantomHint.equalizer:
      lastErasedWord = ""
    case PhantomHint.mix:
      keyboardSwitchCount = 0
    default:
      break
    }
  }

  var usedMask: Int { _usedMask }

  /// The features used at least once, one bit each.
  var triedMask: Int {
    var mask = 0
    for i in 0..<PhantomHint.count {
      if usedCounts[i] > 0 {
        mask |= 1 << i
      }
    }
    return mask
  }

  var dismissedMask: Int { _dismissedMask }

  func shownCount(_ id: Int) -> Int {
    return PhantomHint.isValidId(id) ? shownCounts[id] : 0
  }

  var consecutiveIgnored: Int { _consecutiveIgnored }

  var sessionCount: Int { _sessionCount }

  static func isValidId(_ id: Int) -> Bool {
    return id >= 0 && id < count
  }

  /// Short plain-language lead-in placed beside the simulated input buffer or chip.
  static func shortLabelOf(_ id: Int) -> String {
    switch id {
    case glide: return "Glide"
    case glideJoin: return "Join ending"
    case swapScript: return "Glide & swap"
    case pullSuggest: return "Pull down"
    case mix: return "Mix freely"
    case otherLetters: return "Select text"
    case flickUp: return "Flick up"
    case longPress: return "Hold key"
    case spaceAccept: return "Tap Space to accept"
    case backspaceSwipe: return "Swipe \u{2190} Backspace"
    case undoEdit: return "Undo"
    case spaceCursor: return "Slide Space"
    case equalizer: return "Hold a suggestion to fix a letter"
    case handwrite: return "Handwrite"
    case emojiPicker: return "Hold ,"
    case emoji: return "Emoji"
    case voice: return "Voice"
    case settings: return "Hold 1#൧"
    default: return ""
    }
  }

  /// Widest text string rendered inside the mock buffer box so box width never jitters.
  static func maxBufferText(
    _ id: Int, turn: Int, externalHandwriting: Bool = false, isStatic: Bool = false
  ) -> String {
    switch id {
    case glide:
      return isStatic ? "\(glideLetters(turn: turn)) → \(glideWord(turn: turn))" : glideLetters(turn: turn)
    case glideJoin:
      return isStatic ? "കേരളം + il → കേരളത്തിൽ" : "കേരളത്തിൽ "
    case swapScript:
      return isStatic ? "cpm → സിപിഎം / cpm" : "സിപിഎം"
    case pullSuggest:
      return isStatic ? "പടം +ത്തിൻ്റെ → പടത്തിൻ്റെ" : "പടത്തിൻ്റെ "
    case mix:
      return isStatic ? "naale → നാളെ deadline" : "നാളെ deadline aanu"
    case otherLetters:
      return "njan varam"
    case flickUp:
      return isStatic ? "a → ആ" : "ആ"
    case longPress:
      return "ക്ഷ"
    case spaceAccept:
      return isStatic ? "(replaces സ്ചൂൽ)" : "സ്കൂൾ "
    case backspaceSwipe:
      return isStatic ? "Swipe from Backspace to delete last word" : "നല്ല വീട്"
    case undoEdit:
      return isStatic ? "നല്ല → നല്ല വീട്" : "നല്ല വീട്"
    case spaceCursor:
      return "സനിൽ"
    case equalizer:
      return isStatic ? "അമ്രുതം → അമൃതം" : "അമ്രുതം"
    case handwrite:
      return externalHandwriting ? "Gboard" : "വര"
    case emojiPicker:
      return isStatic ? "Hold , → \u{1F64F}" : "\u{1F64F}"
    case emoji:
      return isStatic ? ":flame → \u{1F525}" : ":flame"
    case voice:
      return (turn % 2 == 1) ? "Where are you?" : "എൻ്റെ വീട്"
    case settings:
      return "Themes · Fonts · Tips"
    default:
      return ""
    }
  }

  /// What the pretend text box shows once the ghost finger has reached `visited` letters.
  static func glideBufferFrame(
    turn: Int, visited: Int, rawT: Float, isStatic: Bool
  ) -> BufferFrame {
    let letters = glideLetters(turn: turn)
    let word = glideWord(turn: turn)
    if isStatic {
      return BufferFrame.box("\(letters) → \(word)", caret: -1)
    }
    if rawT < glideSnapAt {
      let len = max(1, min(letters.utf16.count, visited))
      let prefix = String(letters.prefix(len))
      return BufferFrame.composingBox("", word: prefix)
    }
    return BufferFrame.box(word + " ", caret: word.utf16.count + 1)
  }

  private static func mixedLineAfter(taps: Int) -> BufferFrame {
    var done = ""
    var left = taps
    for item in mixedLine {
      let keyLen = item.keys.utf16.count
      if left <= keyLen {
        return BufferFrame.composingBox(done, word: String(item.keys.prefix(left)))
      }
      done += item.word + " "
      left -= keyLen + 1
      if left == 0 {
        break
      }
    }
    return BufferFrame.box(done, caret: done.utf16.count)
  }

  /// Computes the animated (or static reduced-motion) mock input-buffer snapshot for `id` at
  /// normalized gesture progress `rawT` in `[0, 1]`.
  static func bufferFrame(
    _ id: Int, turn: Int, rawT: Float, isStatic: Bool, externalHandwriting: Bool = false
  ) -> BufferFrame {
    let p = max(0, min(1, rawT))
    switch id {
    case glide:
      let n = glideLetters(turn: turn).utf16.count
      let u = max(0, min(1, p / glideMoveEnd))
      let visited = max(1, min(n, 1 + Int(u * (Float(n) - 0.001))))
      return glideBufferFrame(turn: turn, visited: visited, rawT: p, isStatic: isStatic)
    case glideJoin:
      if isStatic {
        return BufferFrame.box("കേരളം + il → കേരളത്തിൽ", caret: -1)
      }
      if p < joinGlideStart {
        return BufferFrame.box("കേരളം", caret: 5)
      }
      if p < joinSnapAt {
        let u = max(0, min(1, (p - joinGlideStart) / (joinGlideEnd - joinGlideStart)))
        return BufferFrame.composingBox("കേരളം", word: u < 0.55 ? "i" : "il")
      }
      if p < 0.84 {
        // "കേരളത്തിൽ ": UTF-16 indices 4..<9 are "ത്തിൽ".
        return BufferFrame.selectedBox("കേരളത്തിൽ ", caret: 10, start: 4, end: 9, delete: false)
      }
      return BufferFrame.box("കേരളത്തിൽ ", caret: 10)
    case swapScript:
      if isStatic {
        return BufferFrame.box("cpm → സിപിഎം / cpm", caret: -1)
      }
      if p < swapGlideEnd {
        let len = p < 0.14 ? 1 : (p < 0.28 ? 2 : 3)
        return BufferFrame.composingBox("", word: String("cpm".prefix(len)))
      }
      if p < swapTapAt {
        return BufferFrame.box("സിപിഎം", caret: 6)
      }
      return BufferFrame.box("cpm ", caret: 4)
    case pullSuggest:
      if isStatic {
        return BufferFrame.box("പടം +ത്തിൻ്റെ → പടത്തിൻ്റെ", caret: -1)
      }
      if p < 0.68 {
        return BufferFrame.box("പടം", caret: 3)
      }
      if p < 0.86 {
        // "പടത്തിൻ്റെ ": UTF-16 indices 2..<10 are "ത്തിൻ്റെ".
        return BufferFrame.selectedBox("പടത്തിൻ്റെ ", caret: 11, start: 2, end: 10, delete: false)
      }
      return BufferFrame.box("പടത്തിൻ്റെ ", caret: 11)
    case mix:
      return isStatic
        ? BufferFrame.box("naale → നാളെ deadline", caret: -1)
        : mixedLineAfter(taps: tapsDone(mix, rawT: p))
    case otherLetters:
      if isStatic {
        return BufferFrame.selectedBox("njan varam", caret: -1, start: 0, end: 10, delete: false)
      }
      if p < 0.12 {
        return BufferFrame.box("njan varam", caret: 10)
      }
      if p < 0.28 {
        return BufferFrame.selectedBox("njan varam", caret: -1, start: 0, end: 4, delete: false)
      }
      return p < chipTappedAt
        ? BufferFrame.selectedBox("njan varam", caret: -1, start: 0, end: 10, delete: false)
        : BufferFrame.box("ഞാൻ വരാം", caret: 8)
    case flickUp:
      if isStatic {
        return BufferFrame.box("a → ആ", caret: -1)
      }
      return p < 0.50 ? BufferFrame.box(" ", caret: 0) : BufferFrame.box("ആ", caret: 1)
    case longPress:
      if isStatic {
        return BufferFrame.box("ക്ഷ", caret: 3)
      }
      return p < 0.62 ? BufferFrame.box(" ", caret: 0) : BufferFrame.box("ക്ഷ", caret: 3)
    case spaceAccept:
      if isStatic {
        return BufferFrame.plain("(replaces സ്ചൂൽ)")
      }
      return p < 0.54
        ? BufferFrame.composingBox("", word: "സ്ചൂൽ")
        : BufferFrame.box("സ്കൂൾ ", caret: 6)
    case backspaceSwipe:
      if isStatic {
        return BufferFrame.plain("Swipe from Backspace to delete last word")
      }
      if p < 0.22 {
        return BufferFrame.box("നല്ല വീട്", caret: 9)
      }
      if p < 0.60 {
        return BufferFrame.selectedBox("നല്ല വീട്", caret: -1, start: 5, end: 9, delete: true)
      }
      return BufferFrame.box("നല്ല ", caret: 5)
    case undoEdit:
      if isStatic {
        return BufferFrame.box("നല്ല → നല്ല വീട്", caret: -1)
      }
      if p < 0.10 {
        return BufferFrame.box("നല്ല വീട്", caret: 9)
      }
      if p < undoEraseEnd {
        return BufferFrame.selectedBox("നല്ല വീട്", caret: -1, start: 5, end: 9, delete: true)
      }
      if p < undoTapAt {
        return BufferFrame.box("നല്ല ", caret: 5)
      }
      return BufferFrame.box("നല്ല വീട്", caret: 9)
    case spaceCursor:
      // "സനിൽ" UTF-16: 0:സ, 1:ന, 2:◌ി, 3:ൽ (never split between ന and ◌ി).
      if isStatic {
        return BufferFrame.box("സനിൽ", caret: 1)
      }
      if p < 0.18 {
        return BufferFrame.box("സനിൽ", caret: 4)
      }
      if p < 0.36 {
        return BufferFrame.box("സനിൽ", caret: 3)
      }
      if p < 0.68 {
        return BufferFrame.box("സനിൽ", caret: 1)
      }
      return BufferFrame.box("സനിൽ", caret: 3)
    case equalizer:
      // "അമ്രുതം": 1..<5 is "മ്രു"; "അമൃതം": 1..<3 is "മൃ".
      if isStatic {
        return BufferFrame.box("അമ്രുതം → അമൃതം", caret: -1)
      }
      if p < 0.28 {
        return BufferFrame.box("അമ്രുതം", caret: 7)
      }
      if p < 0.62 {
        return BufferFrame.selectedBox("അമ്രുതം", caret: -1, start: 1, end: 5, delete: false)
      }
      if p < 0.82 {
        return BufferFrame.selectedBox("അമൃതം", caret: -1, start: 1, end: 3, delete: false)
      }
      return BufferFrame.box("അമൃതം", caret: 5)
    case handwrite:
      if externalHandwriting {
        return BufferFrame.chip("Gboard")
      }
      if isStatic {
        return BufferFrame.box("വര", caret: 2)
      }
      if p < 0.44 {
        return BufferFrame.box(" ", caret: 0)
      }
      if p < 0.74 {
        return BufferFrame.box("വ", caret: 1)
      }
      return BufferFrame.box("വര", caret: 2)
    case emojiPicker:
      if isStatic {
        return BufferFrame.box("Hold , → \u{1F64F}", caret: -1)
      }
      return p < 0.64 ? BufferFrame.box(" ", caret: 0) : BufferFrame.box("\u{1F64F}", caret: 2)
    case emoji:
      if isStatic {
        return BufferFrame.box(":flame → \u{1F525}", caret: -1)
      }
      if p < 0.70 {
        let len = tapsDone(emoji, rawT: p)
        return BufferFrame.composingBox("", word: String(tappedKeys(emoji).prefix(len)))
      }
      return BufferFrame.box("\u{1F525}", caret: 2)
    case voice:
      if turn % 2 == 1 {
        if isStatic { return BufferFrame.box("Where are you?", caret: 14) }
        if p < 0.26 { return BufferFrame.composingBox("", word: "…") }
        if p < 0.56 { return BufferFrame.composingBox("", word: "Where are") }
        return BufferFrame.box("Where are you?", caret: 14)
      }
      if isStatic { return BufferFrame.box("എൻ്റെ വീട്", caret: 10) }
      if p < 0.26 { return BufferFrame.composingBox("", word: "…") }
      if p < 0.56 { return BufferFrame.composingBox("", word: "എൻ്റെ") }
      return BufferFrame.box("എൻ്റെ വീട്", caret: 10)
    case settings:
      return BufferFrame.chip("Themes · Fonts · Tips")
    default:
      return BufferFrame.box("", caret: -1)
    }
  }

  /// All 17 applicable iOS tips for the companion app's walkthrough page, in usefulness order.
  static let pageOrder: [Int] = [
    glide, mix, glideJoin, swapScript, pullSuggest, spaceAccept, handwrite,
    backspaceSwipe, undoEdit, flickUp, longPress, spaceCursor, equalizer, otherLetters,
    emojiPicker, emoji, settings,
  ]

  /// Text to try a tip on, for those that need some; else `""`.
  static func practiceText(_ id: Int) -> String {
    switch id {
    case otherLetters: return "njan naale varam"
    case glideJoin: return "കേരളം"
    case pullSuggest: return "പടം"
    case backspaceSwipe, spaceCursor, undoEdit: return "ഞാൻ നാളെ വരാം "
    default: return ""
    }
  }

  /// What a tip is about, and what to do, for the app's walkthrough page.
  static func titleAndHow(_ id: Int) -> (title: String, how: String) {
    switch id {
    case glide:
      return ("Glide a word", "Slide over k e r a l a m without lifting: കേരളം")
    case mix:
      return (
        "Mix English and Malayalam",
        "naale deadline aanu gives നാളെ deadline ആണ്. There is no language key."
      )
    case glideJoin:
      return (
        "Join endings by gliding",
        "After കേരളം, glide i l to attach +ത്തിൽ seamlessly: കേരളത്തിൽ"
      )
    case swapScript:
      return (
        "Glide acronyms & swap script",
        "Glide c p m for സിപിഎം, then tap ⇄ cpm on the bar to switch scripts"
      )
    case pullSuggest:
      return (
        "Pull down for all suggestions",
        "Drag down from the Suggest bar (or tap ▾) to browse all words and + endings"
      )
    case spaceAccept:
      return ("Take the suggested word", "Space enters the suggestion that stands out")
    case voice:
      return ("Speak", "Tap the mic and talk continuously, in Malayalam or English")
    case handwrite:
      return ("Write by hand", "Drag up from Space, then draw Malayalam or English")
    case backspaceSwipe:
      return ("Erase a whole word", "Swipe left from Backspace; further for more words")
    case undoEdit:
      return ("Undo on the bar", "Tap ↶ at the right of the Suggest bar to restore an edit")
    case flickUp:
      return ("Flick a key up", "for its capital: a gives ആ, t gives ട്")
    case longPress:
      return ("Hold a key", "for more letters: k gives ക്ഷ")
    case spaceCursor:
      return ("Move the cursor", "Slide along the space bar")
    case equalizer:
      return ("Fix one letter of a word", "Hold a suggestion: മ്രു becomes മൃ")
    case otherLetters:
      return (
        "Change the letters of a text",
        "Select njan varam and tap ഞാൻ വരാം, or the other way round"
      )
    case emojiPicker:
      return ("Open the Emoji picker", "Hold , for categories of emojis (and quick emojis in chats)")
    case emoji:
      return ("Find an emoji by name", "Type :flame for \u{1F525}")
    case settings:
      return ("Make it yours", "Hold 1#൧ for themes, fonts, layout and sizes")
    default:
      return ("", "")
    }
  }

  /// Plain-language one-line summary for accessibility and fallback labels.
  static func captionOf(_ id: Int) -> String {
    switch id {
    case spaceAccept: return "Tap Space to accept highlighted word"
    case flickUp: return "Flick up on a → ആ"
    case longPress: return "Hold k → ക്ഷ"
    case backspaceSwipe: return "Swipe from Backspace to delete last word"
    case undoEdit: return "Tap ↶ on the Suggest bar to undo"
    case spaceCursor: return "Slide Space → move cursor"
    case equalizer: return "Hold a suggestion to fix a letter"
    case handwrite: return "Drag up from Space → write വര"
    case glide: return "Glide letters → കേരളം"
    case glideJoin: return "Glide il after കേരളം → കേരളത്തിൽ"
    case swapScript: return "Glide cpm → സിപിഎം, tap ⇄ cpm to switch script"
    case pullSuggest: return "Pull down the Suggest bar for full list and + endings"
    case mix: return "Type naale deadline aanu → നാളെ deadline ആണ്, no language key"
    case otherLetters: return "Select njan varam → ഞാൻ വരാം"
    case emojiPicker: return "Hold , → open Emoji picker"
    case emoji: return "Type :flame → \u{1F525}"
    case voice: return "Tap mic → speak Malayalam or English"
    case settings: return "Hold 1#൧ → Customize"
    default: return ""
    }
  }

  static func captionAtTop(_ id: Int) -> Bool {
    switch id {
    case spaceAccept, backspaceSwipe, undoEdit, pullSuggest, spaceCursor, equalizer,
      handwrite, emojiPicker, voice, settings:
      return true
    default:
      return false
    }
  }

  /// Smooth fade-in and fade-out opacity envelope in `[0, 1]` over normalized `p`.
  static func envelope(_ p: Float) -> Float {
    if p <= 0 || p >= 1 {
      return 0
    }
    if p < 0.08 {
      let t = p / 0.08
      return t * t * (3 - 2 * t)
    }
    if p > 0.88 {
      let t = (1 - p) / 0.12
      return t * t * (3 - 2 * t)
    }
    return 1
  }

  /// True when `text` is empty or contains only whitespace and invisible format characters.
  static func isVisuallyBlank(_ text: String?) -> Bool {
    guard let text else { return true }
    for c in text.utf16 {
      if MalayalamText.isJavaWhitespace(c)
        || c == 0x00A0
        || c == 0x200B
        || c == 0x200C
        || c == 0x200D
        || c == 0x2060
        || c == 0xFEFF
      {
        continue
      }
      return false
    }
    return true
  }

  /// True for a text with a Malayalam letter and an English word: `നാളെ deadline`.
  static func isMixed(_ text: String) -> Bool {
    var latin = 0
    var word = false
    for c in text.utf16 {
      let isLat = (c >= 0x0061 && c <= 0x007A) || (c >= 0x0041 && c <= 0x005A)
      latin = isLat ? (latin + 1) : 0
      if latin >= 2 {
        word = true
      }
    }
    return word && hasMalayalam(text)
  }

  static func hasMalayalam(_ s: String?) -> Bool {
    guard let s else { return false }
    for c in s.utf16 {
      if c >= 0x0D00 && c <= 0x0D7F {
        return true
      }
    }
    return false
  }

  /// True when two distinct Malayalam words look like a spelling correction of the same word
  /// (for example, `അമ്രുതം` -> `അമൃതം` or `ഭാഗമായി` -> `പാകമായി`).
  static func isSimilarMalayalamWord(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b, a != b else { return false }
    let ua = Array(a.utf16)
    let ub = Array(b.utf16)
    let la = ua.count
    let lb = ub.count
    let minLen = min(la, lb)
    if minLen < 3 || max(la, lb) > 24 || !hasMalayalam(a) || !hasMalayalam(b) {
      return false
    }
    let sameFirst = ua[0] == ub[0]
    let limit = sameFirst ? (minLen >= 5 ? 3 : 2) : 2
    if abs(la - lb) > limit {
      return false
    }
    return boundedEditDistance(ua, ub, limit: limit) <= limit
  }

  private static func boundedEditDistance(_ a: [UInt16], _ b: [UInt16], limit: Int) -> Int {
    let la = a.count
    let lb = b.count
    var prev = [Int](0...lb)
    var curr = [Int](repeating: 0, count: lb + 1)
    for i in 1...la {
      curr[0] = i
      var rowMin = i
      let ca = a[i - 1]
      for j in 1...lb {
        let cost = ca == b[j - 1] ? 0 : 1
        let val = min(min(prev[j] + 1, curr[j - 1] + 1), prev[j - 1] + cost)
        curr[j] = val
        if val < rowMin {
          rowMin = val
        }
      }
      if rowMin > limit {
        return limit + 1
      }
      swap(&prev, &curr)
    }
    return prev[lb]
  }
}
