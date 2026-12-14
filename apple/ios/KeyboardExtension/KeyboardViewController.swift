import UIKit

/// 100% offline iOS Custom Keyboard Extension for Varamozhi Keyboard.
/// Mirrors the Android Varamozhi Keyboard: repositioned-cursor Malayalam context adoption
/// (e.g. `സ|നിൽ` + `u` -> `സുനിൽ`), sticky 4x9 phonetic picker, full 118/118 Malayalam Unicode
/// block symbol panes, glide typing with sandhi that leans towards the owner's own words, and a
/// settings page inside the keyboard.
final class KeyboardViewController: UIInputViewController, KeyboardViewDelegate {
  private let session = MozhiSession(engine: .shared)
  private var glideDecoder: GlideDecoder? {
    didSet {
      // A decoder that has just been loaded has not been given the owner's words yet.
      decoderWordsVersion = -1
    }
  }
  // The last glide commit, so that one backspace undoes it whole: what it inserted, what
  // sandhi removed before that, and whether it continued the word before it.
  private var lastGlidedText = ""
  private var lastGlideRestore = ""
  private var lastGlideAttached = false
  // Pending joined glide chunk to learn once the writer moves on (dropped if undone by Backspace).
  private var pendingChunkLeft = ""
  private var pendingChunkText = ""
  private var keyboardView: KeyboardView!
  private var heightConstraint: NSLayoutConstraint?
  private var userMalayalamMode = true
  private var displayedOutput = ""
  private var lastEditTime: TimeInterval = 0

  // -----------------------------------------------------------------------------------------
  // Learning the owner's words. When a word ends (space, punctuation, Return, the next glided
  // word) the word before the cursor is counted, together with the keys it was written with
  // when those are known. Glide suggestions then lean towards it. Nothing is learned in English
  // mode, in a field that is not transliterated, or when learning is switched off.
  // -----------------------------------------------------------------------------------------

  /// A change of text or cursor this long after the last key press was made by the owner's
  /// finger, not by this keyboard.
  private static let ownEditSeconds: TimeInterval = 0.6
  /// How much text before the cursor is read to find the word that has ended, in UTF-16 units.
  private static let wordReadUnits = 28
  /// How much text before the cursor is read for preceding-word LM context, in UTF-16 units.
  private static let contextReadUnits = 80

  private let store = PersonalStore.shared
  private var learnWords = true
  /// What the decoder last took from the store: the version of the words, and whether any.
  private var decoderWordsVersion = -1
  private var decoderWordsOn = false
  /// Keys of the part of the word in progress that is already committed.
  private var wordKeys = ""
  private var wordKeysKnown = true
  /// True when a glide suggestion was chosen for the word in progress.
  private var wordGlided = false
  /// True when something has been written since the last word ended.
  private var wordDirty = false
  // The same four, as they were before the last glide, for when one backspace undoes it.
  private var undoKeysLen = 0
  private var undoKeysKnown = true
  private var undoGlided = false
  private var undoDirty = false
  /// The text before the cursor as this keyboard's own edits last left it, for telling a change
  /// made by the owner's finger from the echo of one made here.
  private var ownContextBefore: String?

  private func resetWord() {
    wordKeys = ""
    wordKeysKnown = true
    wordGlided = false
    wordDirty = false
  }

  /// True for a key that writes part of a word: a letter or one of Mozhi's in-word signs.
  private static func isWordKey(_ c: Unicode.Scalar) -> Bool {
    switch c.value {
    case 0x61...0x7A, 0x41...0x5A:  // a to z, A to Z
      return true
    case 0x60, 0x7E, 0x5F, 0x2D, 0x5E, 0x23:  // ` ~ _ - ^ #
      return true
    default:
      return false
    }
  }

  private static func isWordKeyText(_ text: String) -> Bool {
    if text.isEmpty { return false }
    for scalar in text.unicodeScalars {
      if !isWordKey(scalar) { return false }
    }
    return true
  }

  /// The letter keys of the last word in `raw` as a glide would pass them, or nil when the word
  /// was written with keys a glide has no use for (`_ - ^ #`). The virama keys (`q`, backtick
  /// and `~`) are left out: a glide writes that word without them.
  /// Example: `amma,avanq` gives `avan`.
  static func wordKeysOf(_ raw: String) -> String? {
    let scalars = Array(raw.unicodeScalars)
    var start = scalars.count
    while start > 0 && isWordKey(scalars[start - 1]) {
      start -= 1
    }
    var keys = ""
    for i in start..<scalars.count {
      var v = scalars[i].value
      if v == 0x71 || v == 0x60 || v == 0x7E {  // q ` ~
        continue
      }
      if v >= 0x41 && v <= 0x5A {
        v += 32
      }
      if v < 0x61 || v > 0x7A {
        return nil
      }
      keys.unicodeScalars.append(Unicode.Scalar(UInt8(v)))
    }
    return keys
  }

  /// The word at the end of `before`: its last run of characters a glide can write. Nil when
  /// there is none, or when the run is only the tail of something a glide cannot write (a
  /// joiner or a rare letter stands just before it). Only the last `wordReadUnits` UTF-16 units
  /// of `before` are read.
  static func trailingWord(_ before: String?) -> String? {
    guard let before else { return nil }
    var units = Array(before.utf16)
    if units.count > wordReadUnits {
      units.removeFirst(units.count - wordReadUnits)
    }
    let end = units.count
    var start = end
    while start > 0 && GlidePersonal.isGlideChar(units[start - 1]) {
      start -= 1
    }
    if start == end {
      return nil
    }
    if start > 0 {
      let prev = units[start - 1]
      if (prev >= 0x0D00 && prev <= 0x0D7F) || prev == 0x200C || prev == 0x200D {
        return nil
      }
    } else if end >= wordReadUnits {
      // The run fills all that was read: the word starts further back than that.
      return nil
    }
    return String(decoding: units[start..<end], as: UTF16.self)
  }

  /// The Malayalam word immediately before the trailing word in `before`, stopping at sentence
  /// breaks (`. ? ! \n`). Returns empty string when none exists.
  static func precedingWord(_ before: String?) -> String {
    guard let before, !before.isEmpty else { return "" }
    var units = Array(before.utf16)
    if units.count > contextReadUnits {
      units.removeFirst(units.count - contextReadUnits)
    }
    var i = units.count
    while i > 0 && GlidePersonal.isGlideChar(units[i - 1]) {
      i -= 1
    }
    if i == units.count { return "" }
    while i > 0 && !GlidePersonal.isGlideChar(units[i - 1]) {
      let sep = units[i - 1]
      if sep == 0x002E || sep == 0x003F || sep == 0x0021 || sep == 0x000A {
        return ""
      }
      if (sep >= 0x0D00 && sep <= 0x0D7F) || sep == 0x200C || sep == 0x200D {
        return ""
      }
      i -= 1
    }
    let end = i
    while i > 0 && GlidePersonal.isGlideChar(units[i - 1]) {
      i -= 1
    }
    if i == end { return "" }
    if i > 0 {
      let prev = units[i - 1]
      if (prev >= 0x0D00 && prev <= 0x0D7F) || prev == 0x200C || prev == 0x200D {
        return ""
      }
    }
    let w = String(decoding: units[i..<end], as: UTF16.self)
    return GlidePersonal.isLearnable(w) ? w : ""
  }

  /// True when the text after the cursor goes on with the word: the cursor stands inside a
  /// word, and what is before it is only a piece of that word. Example: in സു|നിൽ the piece സു
  /// is not a word of its own.
  static func wordGoesOn(_ after: String?) -> Bool {
    guard let unit = after?.utf16.first else { return false }
    return (unit >= 0x0D00 && unit <= 0x0D7F) || unit == 0x200C || unit == 0x200D
  }

  /// Adds the keys of the composing text, which is about to be committed, to the word's keys.
  private func keepComposingKeys() {
    guard session.isComposing, wordKeysKnown else { return }
    if let tail = Self.wordKeysOf(session.raw) {
      wordKeys += tail
    } else {
      wordKeysKnown = false
    }
  }

  private func flushPendingChunk() {
    if !pendingChunkText.isEmpty {
      if learnWords && isTransliterating() {
        store.learnChunk(pendingChunkLeft, chunk: pendingChunkText, weight: GlidePersonal.weightChosen)
      }
      pendingChunkLeft = ""
      pendingChunkText = ""
    }
  }

  /// The word before the cursor has ended: counts it among the owner's words, LM transitions,
  /// subwords/morphemes, and consonant clusters.
  private func endWord() {
    flushPendingChunk()
    if wordDirty && learnWords && isTransliterating() {
      let before = textDocumentProxy.documentContextBeforeInput
      if let word = Self.trailingWord(before),
         !Self.wordGoesOn(textDocumentProxy.documentContextAfterInput) {
        let prevWord = Self.precedingWord(before)
        var keys = ""
        if wordKeysKnown {
          let tail: String? = session.isComposing ? Self.wordKeysOf(session.raw) : ""
          if let tail {
            keys = wordKeys + tail
          }
        }
        store.learn(
          word, prevWord: prevWord, typed: keys,
          weight: wordGlided ? GlidePersonal.weightChosen : GlidePersonal.weightTyped)
      }
    }
    resetWord()
  }

  /// Gives the decoder the owner's words when they have changed since it last took them.
  private func syncDecoderWords(_ dec: GlideDecoder) {
    if store.version != decoderWordsVersion || learnWords != decoderWordsOn {
      dec.setPersonal(learnWords ? store.words.snapshot() : GlidePersonal.Snapshot.empty)
      decoderWordsVersion = store.version
      decoderWordsOn = learnWords
    }
  }

  /// The text or the cursor changed. A change soon after a key press is the echo of this
  /// keyboard's own edit. A later one that leaves other text before the cursor was made by
  /// hand: the cursor was put somewhere else, and what is before it now is another word.
  private func noteOutsideChange() {
    let before = textDocumentProxy.documentContextBeforeInput
    if CACurrentMediaTime() - lastEditTime <= Self.ownEditSeconds {
      ownContextBefore = before
      return
    }
    if wordDirty && before != ownContextBefore {
      resetWord()
      keyboardView?.clearAutoGlideUndo()
    }
    ownContextBefore = before
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    let loaded = KeyboardSettings.load()
    learnWords = loaded.learnWords
    keyboardView = KeyboardView(frame: .zero)
    keyboardView.translatesAutoresizingMaskIntoConstraints = false
    keyboardView.delegate = self
    keyboardView.applySettings(loaded)
    view.addSubview(keyboardView)

    let h = keyboardView.preferredHeight(forWidth: view.bounds.width)
    let hc = keyboardView.heightAnchor.constraint(equalToConstant: h)
    hc.priority = .defaultHigh
    heightConstraint = hc

    NSLayoutConstraint.activate([
      keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      keyboardView.topAnchor.constraint(equalTo: view.topAnchor),
      keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      hc,
    ])
    syncKeyboardState()
    loadGlideDecoderAsync()
  }

  private func loadGlideDecoderAsync() {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let url = Bundle.main.url(forResource: "mozhi_glide_model", withExtension: "bin"),
            let dec = try? GlideDecoder.load(fromFile: url.path) else { return }
      DispatchQueue.main.async {
        // A glide that came first has loaded a decoder of its own; that one stays.
        guard let self, self.glideDecoder == nil else { return }
        self.glideDecoder = dec
      }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let targetH = keyboardView.preferredHeight(forWidth: view.bounds.width)
    if let hc = heightConstraint, abs(hc.constant - targetH) > 0.5 {
      hc.constant = targetH
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    lastGlideAttached = false
    pendingChunkLeft = ""
    pendingChunkText = ""
    resetWord()
    keyboardView.clearAutoGlideUndo()
    keyboardView.refreshTheme()
    keyboardView.restoreGlideLetters()
    syncKeyboardState()
  }

  override func viewWillDisappear(_ animated: Bool) {
    // The keyboard is being put away: the word in progress, if it is still there, is finished.
    endWord()
    store.saveNow()
    keyboardView.dismissGlideLetters()
    super.viewWillDisappear(animated)
  }

  override func textWillChange(_ textInput: UITextInput?) {
    super.textWillChange(textInput)
  }

  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    let elapsed = CACurrentMediaTime() - lastEditTime
    if session.isComposing && elapsed > 0.08 {
      let before = textDocumentProxy.documentContextBeforeInput ?? ""
      let hasSelection = !(textDocumentProxy.selectedText ?? "").isEmpty
      if hasSelection || !before.hasSuffix(displayedOutput) {
        resetComposing()
        resetWord()
      }
    }
    noteOutsideChange()
    syncKeyboardState()
  }

  override func selectionDidChange(_ textInput: UITextInput?) {
    super.selectionDidChange(textInput)
    noteOutsideChange()
  }

  private func isTransliterating() -> Bool {
    guard userMalayalamMode else { return false }
    if textDocumentProxy.isSecureTextEntry == true { return false }
    switch textDocumentProxy.keyboardType ?? .default {
    case .URL, .emailAddress, .asciiCapable, .numberPad, .phonePad, .decimalPad, .numbersAndPunctuation:
      return false
    default:
      return true
    }
  }

  private func syncKeyboardState() {
    guard let kv = keyboardView else { return }
    let ml = isTransliterating()
    session.malayalamMode = ml
    kv.updateState(
      malayalam: ml,
      showGlobe: needsInputModeSwitchKey,
      returnKeyType: textDocumentProxy.returnKeyType ?? .default
    )
  }

  private func resetComposing() {
    session.reset()
    displayedOutput = ""
  }

  private func forgetGlide() {
    flushPendingChunk()
    lastGlidedText = ""
    lastGlideRestore = ""
    lastGlideAttached = false
  }

  /// Replaces `oldText` immediately before the caret with `newText` using minimal common-prefix
  /// diffing so Malayalam shaping never flickers and emoji/combining deletions stay accurate.
  private func replaceDisplayed(_ oldText: String, with newText: String) {
    let oldScalars = Array(oldText.unicodeScalars)
    let newScalars = Array(newText.unicodeScalars)
    var common = 0
    let limit = min(oldScalars.count, newScalars.count)
    while common < limit && oldScalars[common] == newScalars[common] {
      common += 1
    }

    let suffixToDelete = String(String.UnicodeScalarView(oldScalars[common...]))
    let suffixToInsert = String(String.UnicodeScalarView(newScalars[common...]))

    lastEditTime = CACurrentMediaTime()
    if !suffixToDelete.isEmpty {
      deleteSuffix(suffixToDelete, expectedPrefixBefore: String(String.UnicodeScalarView(oldScalars[..<common])))
    }
    if !suffixToInsert.isEmpty {
      textDocumentProxy.insertText(suffixToInsert)
    }
    lastEditTime = CACurrentMediaTime()
    displayedOutput = newText
  }

  private func deleteSuffix(_ suffix: String, expectedPrefixBefore: String) {
    // UIKit deletes 1 scalar per call for Indic combining characters, and 1 grapheme for emojis.
    var estDeletes = 0
    for ch in suffix {
      let scalars = ch.unicodeScalars
      if scalars.count > 1, let first = scalars.first,
         (first.value >= 0x0D00 && first.value <= 0x0D7F) {
        estDeletes += scalars.count
      } else {
        estDeletes += 1
      }
    }
    for _ in 0..<estDeletes {
      textDocumentProxy.deleteBackward()
    }
    // Safety verification against documentContextBeforeInput in case a host app grouped or split
    // a combining sequence differently from the estimate (bounded tightly to avoid over-deleting).
    if !expectedPrefixBefore.isEmpty {
      let maxExtra = suffix.unicodeScalars.count
      for _ in 0..<maxExtra {
        guard let before = textDocumentProxy.documentContextBeforeInput else { break }
        if before.hasSuffix(expectedPrefixBefore) { break }
        if before.hasSuffix(expectedPrefixBefore + suffix) {
          textDocumentProxy.deleteBackward()
        } else {
          break
        }
      }
    }
  }

  // MARK: - KeyboardViewDelegate

  func keyboardDidTapText(_ text: String) {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    guard !text.isEmpty else { return }
    let hasWhitespace = text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) }
    if isTransliterating() && !hasWhitespace {
      let wordKey = Self.isWordKeyText(text)
      if !wordKey {
        // Punctuation or a digit: the word before it has ended.
        endWord()
      }
      if !session.isComposing {
        let hasSelection = !(textDocumentProxy.selectedText ?? "").isEmpty
        if !hasSelection {
          let ctx = MozhiSession.extractTrailingMalayalamContext(
            textDocumentProxy.documentContextBeforeInput)
          if wordKey && !wordDirty && !ctx.isEmpty {
            // Adding to a word that was already there: the keys of the whole are not known.
            wordKeysKnown = false
          }
          if !ctx.isEmpty && MozhiSession.interactsWithContext(engine: session.engine, ctx: ctx, text: text) {
            let out = session.startWithContext(ctx, text: text)
            displayedOutput = ctx
            replaceDisplayed(ctx, with: out)
            wordDirty = wordDirty || wordKey
            return
          }
        }
      }
      let prev = displayedOutput
      let out = session.append(text)
      replaceDisplayed(prev, with: out)
      wordDirty = wordDirty || wordKey
      return
    }
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(text)
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidInsertDirect(_ text: String) {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    guard !text.isEmpty else { return }
    let attachSign = text.unicodeScalars.first.map(MozhiSession.isMalayalamCombiningSign) ?? false
    var wordText = true
    for unit in text.utf16 {
      if !GlidePersonal.isGlideChar(unit) {
        wordText = false
        break
      }
    }
    if wordText {
      // A letter or sign picked from a pane belongs to the word, but no keys stand for it.
      wordKeysKnown = false
      wordDirty = true
    } else {
      endWord()
    }
    if session.isComposing {
      let base = session.output
      resetComposing()
      if attachSign, base.unicodeScalars.last?.value == 0x0D4D {
        lastEditTime = CACurrentMediaTime()
        textDocumentProxy.deleteBackward()
      }
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.insertText(text)
      lastEditTime = CACurrentMediaTime()
      return
    }
    if attachSign, let before = textDocumentProxy.documentContextBeforeInput,
       before.unicodeScalars.last?.value == 0x0D4D {
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.deleteBackward()
    }
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(text)
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapSpace() {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    endWord()
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(" ")
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapBackspace() {
    if !lastGlidedText.isEmpty {
      // Undo the whole glide: remove what it wrote and put back what sandhi had replaced.
      // Drop any pending chunk learning so rejected auto-accepts never pollute personal patterns.
      pendingChunkLeft = ""
      pendingChunkText = ""
      let toDelete = lastGlidedText
      let restore = lastGlideRestore
      forgetGlide()
      // The glided word was not wanted: the word in progress is what it was before the glide.
      if wordKeys.count > undoKeysLen {
        wordKeys = String(wordKeys.prefix(undoKeysLen))
      }
      wordKeysKnown = undoKeysKnown
      wordGlided = undoGlided
      wordDirty = undoDirty
      lastEditTime = CACurrentMediaTime()
      deleteSuffix(toDelete, expectedPrefixBefore: "")
      if !restore.isEmpty {
        textDocumentProxy.insertText(restore)
      }
      lastEditTime = CACurrentMediaTime()
      return
    }
    forgetGlide()
    if session.isComposing {
      let prev = displayedOutput
      session.backspace()
      if !session.isComposing && wordKeys.isEmpty && wordKeysKnown && !wordGlided {
        // Everything typed for this word is gone again: nothing is in progress.
        wordDirty = false
      }
      let next = session.output
      replaceDisplayed(prev, with: next)
      if !session.isComposing {
        resetComposing()
      }
      return
    }
    // Deleting what was already committed: the keys no longer match what is left.
    wordKeysKnown = false
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.deleteBackward()
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapEnter() {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    endWord()
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText("\n")
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapGlobe() {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    endWord()
    resetComposing()
    advanceToNextInputMode()
  }

  func keyboardDidToggleLanguage() {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    // The word is finished in the mode it was written in.
    endWord()
    resetComposing()
    userMalayalamMode.toggle()
    syncKeyboardState()
  }

  func keyboardDidMoveCursor(_ direction: Int) {
    keyboardView?.clearAutoGlideUndo()
    forgetGlide()
    // Moving the cursor away finishes the word it was after.
    endWord()
    resetComposing()
    textDocumentProxy.adjustTextPosition(byCharacterOffset: direction)
  }

  func keyboardDidSyncGlideKeyLayout(_ lowerAscii: Character, normX: Float, normY: Float) {
    glideDecoder?.setKeyPosition(lowerAscii, normX: normX, normY: normY)
  }

  func keyboardDidDecodeGlide(
    xs: [Float], ys: [Float], startChar: Character?, endChar: Character?, maxResults: Int
  ) -> GlideDecoder.Result {
    guard isTransliterating() else { return .empty }
    if glideDecoder == nil,
       let url = Bundle.main.url(forResource: "mozhi_glide_model", withExtension: "bin") {
      glideDecoder = try? GlideDecoder.load(fromFile: url.path)
    }
    guard let dec = glideDecoder else { return .empty }
    syncDecoderWords(dec)
    // The decoder reads up to 3 preceding words before the cursor for the subword 3-gram LM and
    // to decide whether this stroke continues the current word with sandhi.
    let before = textDocumentProxy.documentContextBeforeInput ?? ""
    return dec.decode(
      xs: xs, ys: ys, startChar: startChar, endChar: endChar,
      left: String(before.suffix(Self.contextReadUnits)),
      chunking: lastGlideAttached, maxResults: maxResults
    )
  }

  func keyboardDidCommitGlideCandidate(_ candidate: GlideDecoder.Candidate) {
    guard !candidate.text.isEmpty else { return }
    flushPendingChunk()
    let before = textDocumentProxy.documentContextBeforeInput ?? ""
    let hasPrev = Self.hasWordCharEnding(before)
    let joins = candidate.attach && hasPrev
    let joinLeftWord = joins ? Self.trailingWord(before) : nil
    if joins {
      keepComposingKeys()
    } else {
      // A new word begins, so the one before it has ended.
      endWord()
    }
    undoKeysLen = wordKeys.count
    undoKeysKnown = wordKeysKnown
    undoGlided = wordGlided
    undoDirty = wordDirty
    if joins && !wordDirty {
      // Continuing a word that was already there: the keys of the whole are not known.
      wordKeysKnown = false
    }
    if candidate.keys.isEmpty {
      wordKeysKnown = false
    } else {
      wordKeys += candidate.keys
    }
    wordGlided = true
    wordDirty = true
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    if joins {
      // Sandhi may replace the end of the word: യാസർ + ഇൻ്റെ deletes ർ and writes റിൻ്റെ.
      var removed = ""
      let units = Array(before.utf16)
      if candidate.deleteLeft > 0 && units.count >= candidate.deleteLeft {
        let keep = units.count - candidate.deleteLeft
        removed = String(decoding: units[keep...], as: UTF16.self)
        deleteSuffix(removed, expectedPrefixBefore: String(decoding: units[..<keep], as: UTF16.self))
      }
      textDocumentProxy.insertText(candidate.text)
      lastGlidedText = candidate.text
      lastGlideRestore = removed
      lastGlideAttached = true
      pendingChunkLeft = joinLeftWord ?? ""
      pendingChunkText = candidate.text
    } else {
      let toCommit = hasPrev ? " " + candidate.text : candidate.text
      textDocumentProxy.insertText(toCommit)
      lastGlidedText = toCommit
      lastGlideRestore = ""
      lastGlideAttached = false
    }
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidChangeSettings(_ settings: KeyboardSettings) {
    learnWords = settings.learnWords
    settings.save()
    keyboardDidChangeHeight()
  }

  func keyboardDidChangeHeight() {
    let targetH = keyboardView.preferredHeight(forWidth: view.bounds.width)
    if let hc = heightConstraint, abs(hc.constant - targetH) > 0.5 {
      hc.constant = targetH
    }
  }

  func keyboardLearnedWordCount() -> Int {
    store.totalCount
  }

  func keyboardDidForgetLearnedWords() {
    pendingChunkLeft = ""
    pendingChunkText = ""
    store.forgetAll()
    resetWord()
  }

  private static func hasWordCharEnding(_ before: String?) -> Bool {
    guard let prev = before?.unicodeScalars.last else { return false }
    let openPunct: Set<UInt32> = [0x28, 0x5B, 0x7B, 0x22, 0x27, 0x2F]
    return !CharacterSet.whitespacesAndNewlines.contains(prev) && !openPunct.contains(prev.value)
  }
}
