import Foundation

/// Thread-safe, 100% on-device personal data store inside the keyboard extension's Application
/// Support directory (`RequestsOpenAccess = false`, zero network, no App Group).
///
/// Manages all 7 personal adaptation stores matching Android `v1.65.13`:
/// - `GlidePersonal` (`learned_words.tsv`)
/// - `EnglishPersonal` (`english_words.bin`)
/// - `FormMemory` (`form_memory.tsv`)
/// - `TouchCalibration` (`touch_cal.bin`)
/// - `HandwritingPersonal` (`hw_personal.bin`)
/// - `EmojiPickerData.UsageState` (`emoji_usage.txt`)
/// - `PhantomHint` (`phantom_hints.txt`)
///
/// Mutations coalesce into a debounced asynchronous atomic write on a dedicated serial queue;
/// call `saveNow()` from `viewWillDisappear` and `textWillChange` to flush immediately.
final class PersonalStore {
  static let shared = PersonalStore()

  static let wordsFileName = "learned_words.tsv"
  static let englishFileName = "english_words.bin"
  static let formsFileName = "form_memory.tsv"
  static let calibrationFileName = "touch_cal.bin"
  static let handwritingFileName = "hw_personal.bin"
  static let emojiUsageFileName = "emoji_usage.txt"
  static let phantomHintsFileName = "phantom_hints.txt"

  private static let saveDelaySeconds: TimeInterval = 4.0
  private static let secondsPerDay: TimeInterval = 86_400

  /// Unified learned-word row exposed to inline "My words" management UI.
  struct LearnedWord: Equatable {
    let text: String
    let keys: String
    let count: Int
    let day: Int
    let isEnglish: Bool
  }

  private let lock = NSRecursiveLock()
  private let writer = DispatchQueue(
    label: "in.cibu.varamozhi.keyboard.personal-store",
    qos: .utility
  )
  private let directory: URL?

  private let wordsURL: URL?
  private let englishURL: URL?
  private let formsURL: URL?
  private let calibrationURL: URL?
  private let handwritingURL: URL?
  private let emojiUsageURL: URL?
  private let phantomHintsURL: URL?

  let words: GlidePersonal
  let english: EnglishPersonal
  let forms: FormMemory
  let calibration: TouchCalibration
  let handwriting: HandwritingPersonal
  private(set) var emojiUsage: EmojiPickerData.UsageState
  let phantomHints: PhantomHint

  private var wordsUnsaved = false
  private var englishUnsaved = false
  private var formsUnsaved = false
  private var calibrationUnsaved = false
  private var handwritingUnsaved = false
  private var emojiUnsaved = false
  private var phantomUnsaved = false

  // Guards against clobbering an existing file on disk if initial read failed transiently.
  private var wordsReadFailed = false
  private var englishReadFailed = false
  private var formsReadFailed = false
  private var calibrationReadFailed = false
  private var handwritingReadFailed = false
  private var emojiReadFailed = false
  private var phantomReadFailed = false

  private var pendingSaveWork: DispatchWorkItem?

  convenience init() {
    self.init(directory: Self.locateDirectory())
  }

  init(directory: URL?) {
    self.directory = directory
    wordsURL = directory?.appendingPathComponent(Self.wordsFileName)
    englishURL = directory?.appendingPathComponent(Self.englishFileName)
    formsURL = directory?.appendingPathComponent(Self.formsFileName)
    calibrationURL = directory?.appendingPathComponent(Self.calibrationFileName)
    handwritingURL = directory?.appendingPathComponent(Self.handwritingFileName)
    emojiUsageURL = directory?.appendingPathComponent(Self.emojiUsageFileName)
    phantomHintsURL = directory?.appendingPathComponent(Self.phantomHintsFileName)

    let (wordsData, wordsErr) = Self.readData(wordsURL)
    wordsReadFailed = wordsErr
    words = GlidePersonal.parse(wordsData.map { String(decoding: $0, as: UTF8.self) })

    let (englishData, englishErr) = Self.readData(englishURL)
    englishReadFailed = englishErr
    english = englishData.map { EnglishPersonal.parseBinary($0) } ?? EnglishPersonal()

    let (formsData, formsErr) = Self.readData(formsURL)
    formsReadFailed = formsErr
    forms = FormMemory.fromData(formsData)

    let (calData, calErr) = Self.readData(calibrationURL)
    calibrationReadFailed = calErr
    calibration = TouchCalibration.fromData(calData)

    let (hwData, hwErr) = Self.readData(handwritingURL)
    handwritingReadFailed = hwErr
    handwriting = hwData.map { HandwritingPersonal.fromData($0) } ?? HandwritingPersonal()

    let (emojiData, emojiErr) = Self.readData(emojiUsageURL)
    emojiReadFailed = emojiErr
    emojiUsage = EmojiPickerData.UsageState.fromData(emojiData)

    let (phantomData, phantomErr) = Self.readData(phantomHintsURL)
    phantomReadFailed = phantomErr
    let ph = PhantomHint()
    if let phantomData, !phantomData.isEmpty {
      ph.load(String(decoding: phantomData, as: UTF8.self))
    }
    phantomHints = ph
  }

  // MARK: - Counts, Versions & Thread-Safe Snapshots

  var size: Int {
    lock.lock()
    defer { lock.unlock() }
    return words.size
  }

  var englishSize: Int {
    lock.lock()
    defer { lock.unlock() }
    return english.size
  }

  var vocabularyCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return words.size + english.size + forms.size
  }

  var calibrationCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return handwriting.size + (calibration.isEmpty ? 0 : 1)
  }

  var totalCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return words.totalCount + english.totalCount + handwriting.size + forms.size
  }

  var version: Int {
    lock.lock()
    defer { lock.unlock() }
    return words.version
  }

  var englishVersion: Int {
    lock.lock()
    defer { lock.unlock() }
    return english.version
  }

  var formsVersion: Int {
    lock.lock()
    defer { lock.unlock() }
    return forms.version
  }

  var calibrationVersion: Int {
    lock.lock()
    defer { lock.unlock() }
    return calibration.version
  }

  var handwritingVersion: Int {
    lock.lock()
    defer { lock.unlock() }
    return handwriting.version
  }

  func malayalamSnapshot() -> GlidePersonal.Snapshot {
    lock.lock()
    defer { lock.unlock() }
    return words.snapshot()
  }

  func englishSnapshot() -> EnglishPersonal.Snapshot {
    lock.lock()
    defer { lock.unlock() }
    return english.snapshot()
  }

  func touchCalibrationSnapshot() -> TouchCalibration.Snapshot {
    lock.lock()
    defer { lock.unlock() }
    return calibration.snapshot()
  }

  func emojiRecents(limit: Int = EmojiPickerData.maxRecents) -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return emojiUsage.ranked(limit: limit)
  }

  func emojiUsageScores() -> [String: Int] {
    lock.lock()
    defer { lock.unlock() }
    return emojiUsage.scoreSnapshot()
  }

  // MARK: - Learning & Adaptation

  private static func currentDay() -> Int {
    Int(Date().timeIntervalSince1970 / secondsPerDay)
  }

  /// Counts one more Malayalam word use following `prevWord`, written with `typed` keys.
  @discardableResult
  func learnMalayalam(
    _ text: String,
    prevWord: String = "",
    typed: String = "",
    weight: Int = GlidePersonal.weightTyped
  ) -> Bool {
    lock.lock()
    let changed = words.learn(
      text,
      prevWord: prevWord,
      typed: typed,
      weight: weight,
      day: Self.currentDay()
    )
    if changed {
      wordsUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return changed
  }

  /// Compatibility alias for `learnMalayalam(_:prevWord:typed:weight:)`.
  @discardableResult
  func learn(_ text: String, prevWord: String = "", typed: String, weight: Int) -> Bool {
    learnMalayalam(text, prevWord: prevWord, typed: typed, weight: weight)
  }

  /// Counts an attached Malayalam subword/morpheme continuation and its cluster frequencies.
  @discardableResult
  func learnMalayalamChunk(
    _ leftContext: String,
    chunk: String,
    weight: Int = GlidePersonal.weightChosen
  ) -> Bool {
    lock.lock()
    let changed = words.learnChunk(leftContext, chunk: chunk, weight: weight, day: Self.currentDay())
    if changed {
      wordsUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return changed
  }

  /// Compatibility alias for `learnMalayalamChunk(_:chunk:weight:)`.
  @discardableResult
  func learnChunk(_ leftContext: String, chunk: String, weight: Int) -> Bool {
    learnMalayalamChunk(leftContext, chunk: chunk, weight: weight)
  }

  /// Counts one more English word use following `prevWord` (stored in `english_words.bin`).
  @discardableResult
  func learnEnglish(
    _ text: String,
    prevWord: String = "",
    weight: Int = GlidePersonal.weightTyped
  ) -> Bool {
    lock.lock()
    let changed = english.learn(text, prevWord: prevWord, weight: weight, day: Self.currentDay())
    if changed {
      englishUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return changed
  }

  /// Remembers that typing `keys` should produce `text` (`FormMemory`).
  func observeForm(keys: String, text: String) {
    lock.lock()
    let before = forms.version
    forms.remember(keys, text)
    if forms.version != before {
      formsUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
  }

  /// Notes that the user switched between reading forms (`FormMemory.form*`).
  func noteFormSwitch(from: Int, to: Int, fromWasAutomatic: Bool) {
    lock.lock()
    let before = forms.version
    forms.noteSwitch(from: from, to: to, fromWasAutomatic: fromWasAutomatic)
    if forms.version != before {
      formsUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
  }

  /// Notes whether a Mozhi-vs-natural word was spelled by Mozhi rules (`FormMemory.noteSpelling`).
  func noteSpelling(asMozhi: Bool, weight: Float) {
    lock.lock()
    let before = forms.version
    forms.noteSpelling(asMozhi: asMozhi, weight: weight)
    if forms.version != before {
      formsUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
  }

  /// Records one confirmed Latin-key touch offset in normalized key-width / key-row units.
  @discardableResult
  func observeTouch(_ lowerAscii: Character, normDx: Float, normDy: Float) -> Bool {
    guard let byte = lowerAscii.asciiValue else { return false }
    return observeTouch(lowerAscii: byte, normDx: normDx, normDy: normDy)
  }

  @discardableResult
  func observeTouch(lowerAscii: UInt8, normDx: Float, normDy: Float) -> Bool {
    lock.lock()
    let changed = calibration.observe(lowerAscii: lowerAscii, dx: normDx, dy: normDy)
    if changed {
      calibrationUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return changed
  }

  @discardableResult
  func observeTouch(keyIdx: Int, normDx: Float, normDy: Float) -> Bool {
    lock.lock()
    let changed = calibration.observe(keyIdx: keyIdx, dx: normDx, dy: normDy)
    if changed {
      calibrationUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return changed
  }

  /// Records one confirmed handwriting choice embedding so similar strokes rank higher next time.
  @discardableResult
  func observeHandwriting(_ text: String, embedding: [Float]) -> Bool {
    lock.lock()
    let changed = handwriting.observe(text, embedding: embedding)
    if changed {
      handwritingUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return changed
  }

  /// Records a picked emoji into personalized frecency usage (no-op when `allowLearning == false`).
  func recordEmojiUse(_ emoji: String, allowLearning: Bool = true) {
    guard allowLearning, !emoji.isEmpty else { return }
    lock.lock()
    emojiUsage.record(emoji)
    emojiUnsaved = true
    scheduleSaveLocked()
    lock.unlock()
  }

  /// Marks `phantomHints` dirty if any hint state changed and schedules a debounced save.
  func markPhantomHintsDirty() {
    lock.lock()
    _ = phantomHints.consumeDirty()
    phantomUnsaved = true
    scheduleSaveLocked()
    lock.unlock()
  }

  /// Checks `phantomHints.consumeDirty()` and schedules a save when state has changed.
  func syncPhantomHintsIfDirty() {
    lock.lock()
    if phantomHints.consumeDirty() {
      phantomUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
  }

  /// Resets all persisted phantom-hint progress and flushes immediately.
  func resetPhantomHints() {
    lock.lock()
    phantomHints.reset()
    phantomReadFailed = false
    phantomUnsaved = true
    lock.unlock()
    saveNow()
  }

  /// Clears retired/dismissed hints and queues the replay tour when `Show tips` is re-enabled.
  func replayPhantomHints() {
    lock.lock()
    phantomHints.onShowTipsEnabled()
    _ = phantomHints.consumeDirty()
    phantomReadFailed = false
    phantomUnsaved = true
    lock.unlock()
    saveNow()
  }

  // MARK: - Word Management (Inline "My words")

  func isLearnedWord(_ text: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return words.containsWord(text) || english.containsWord(text)
  }

  /// Inserts or merges a word into the appropriate store (English or Malayalam) and persists.
  @discardableResult
  func putWord(_ text: String, keys: String = "", count: Int = 2) -> Int {
    let day = Self.currentDay()
    lock.lock()
    let result: Int
    if EnglishPersonal.isLearnable(text) {
      result = english.mergeWord(text, count: count, day: day)
      if result >= 0 {
        englishUnsaved = true
      }
    } else {
      result = words.mergeWord(text, typedKeys: keys, count: count, day: day)
      if result >= 0 {
        wordsUnsaved = true
      }
    }
    lock.unlock()
    if result >= 0 {
      saveNow()
    }
    return result
  }

  /// Replaces an existing learned word (supporting edits within or across Malayalam/English).
  @discardableResult
  func replaceWord(_ oldText: String, with newText: String, keys: String = "") -> Bool {
    let day = Self.currentDay()
    let oldEn = EnglishPersonal.isLearnable(oldText)
    let newEn = EnglishPersonal.isLearnable(newText)
    lock.lock()
    var ok = false
    if oldEn && newEn {
      ok = english.replaceWord(oldText, newText, day: day)
      if ok { englishUnsaved = true }
    } else if !oldEn && !newEn {
      ok = words.replaceWord(oldText, newText: newText, typedKeys: keys, day: day)
      if ok { wordsUnsaved = true }
    } else {
      let count = oldEn ? max(1, english.countOf(oldText)) : max(1, words.countOf(oldText))
      let inserted =
        newEn
        ? english.mergeWord(newText, count: count, day: day)
        : words.mergeWord(newText, typedKeys: keys, count: count, day: day)
      if inserted != -1 {
        if oldEn {
          _ = english.forget(oldText)
        } else {
          _ = words.forget(oldText)
        }
        wordsUnsaved = true
        englishUnsaved = true
        ok = true
      }
    }
    lock.unlock()
    if ok {
      saveNow()
    }
    return ok
  }

  /// Returns a merged snapshot of all learned Malayalam and English words sorted by frequency,
  /// recency, and text for inline "My words" management.
  func listLearnedWords() -> [LearnedWord] {
    lock.lock()
    let ml = words.listWords()
    let en = english.listWords()
    lock.unlock()

    var out: [LearnedWord] = []
    out.reserveCapacity(ml.count + en.count)
    for w in ml {
      out.append(LearnedWord(text: w.text, keys: w.keys, count: w.count, day: w.day, isEnglish: false))
    }
    for w in en {
      out.append(LearnedWord(text: w.text, keys: w.keys, count: w.count, day: w.day, isEnglish: true))
    }
    out.sort { a, b in
      if a.count != b.count { return a.count > b.count }
      if a.day != b.day { return a.day > b.day }
      return a.text.localizedStandardCompare(b.text) == .orderedAscending
    }
    return out
  }

  /// Forgets `text` from both Malayalam and English stores if present.
  @discardableResult
  func forgetWord(_ text: String) -> Bool {
    lock.lock()
    let rmMl = words.forget(text)
    let rmEn = english.forget(text)
    if !rmMl && !rmEn {
      lock.unlock()
      return false
    }
    if rmMl { wordsUnsaved = true }
    if rmEn { englishUnsaved = true }
    scheduleSaveLocked()
    lock.unlock()
    return true
  }

  /// Forgets one saved spelling/form choice from `FormMemory`.
  @discardableResult
  func forgetForm(_ keys: String) -> Bool {
    lock.lock()
    let removed = forms.forget(keys)
    if removed {
      formsUnsaved = true
      scheduleSaveLocked()
    }
    lock.unlock()
    return removed
  }

  /// Forgets all learned Malayalam words, bigrams, morphemes, and clusters.
  func forgetMalayalam() {
    lock.lock()
    words.clear()
    wordsReadFailed = false
    wordsUnsaved = true
    lock.unlock()
    saveNow()
  }

  /// Forgets all learned English words and bigrams.
  func forgetEnglish() {
    lock.lock()
    english.clear()
    englishReadFailed = false
    englishUnsaved = true
    lock.unlock()
    saveNow()
  }

  /// Clears Malayalam words, English words, and form choices while keeping calibration intact.
  func forgetVocabulary() {
    lock.lock()
    words.clear()
    english.clear()
    forms.clear()
    wordsReadFailed = false
    englishReadFailed = false
    formsReadFailed = false
    wordsUnsaved = true
    englishUnsaved = true
    formsUnsaved = true
    lock.unlock()
    saveNow()
  }

  /// Resets touch drift calibration and handwriting prototypes while keeping learned words.
  func resetCalibration() {
    lock.lock()
    calibration.clear()
    handwriting.clear()
    calibrationReadFailed = false
    handwritingReadFailed = false
    calibrationUnsaved = true
    handwritingUnsaved = true
    lock.unlock()
    saveNow()
  }

  /// Clears personalized emoji frecency history.
  func forgetEmojiUsage() {
    lock.lock()
    emojiUsage = EmojiPickerData.UsageState()
    emojiReadFailed = false
    emojiUnsaved = true
    lock.unlock()
    saveNow()
  }

  /// Resets all learned words, form choices, calibration, handwriting prototypes, and emoji usage.
  func forgetAll() {
    lock.lock()
    words.clear()
    english.clear()
    forms.clear()
    calibration.clear()
    handwriting.clear()
    emojiUsage = EmojiPickerData.UsageState()
    wordsReadFailed = false
    englishReadFailed = false
    formsReadFailed = false
    calibrationReadFailed = false
    handwritingReadFailed = false
    emojiReadFailed = false
    wordsUnsaved = true
    englishUnsaved = true
    formsUnsaved = true
    calibrationUnsaved = true
    handwritingUnsaved = true
    emojiUnsaved = true
    lock.unlock()
    saveNow()
  }

  // MARK: - Debounced Async Atomic Persistence

  private func scheduleSaveLocked() {
    pendingSaveWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      self?.saveNow()
    }
    pendingSaveWork = work
    writer.asyncAfter(deadline: .now() + Self.saveDelaySeconds, execute: work)
  }

  /// Flushes every dirty store atomically on the background writer queue.
  /// Call from `viewWillDisappear` and `textWillChange`.
  func saveNow() {
    lock.lock()
    pendingSaveWork?.cancel()
    pendingSaveWork = nil

    if phantomHints.consumeDirty() {
      phantomUnsaved = true
    }

    let writeWords = wordsUnsaved && !wordsReadFailed
    let writeEnglish = englishUnsaved && !englishReadFailed
    let writeForms = formsUnsaved && !formsReadFailed
    let writeCalib = calibrationUnsaved && !calibrationReadFailed
    let writeHw = handwritingUnsaved && !handwritingReadFailed
    let writeEmoji = emojiUnsaved && !emojiReadFailed
    let writePhantom = phantomUnsaved && !phantomReadFailed

    if !writeWords && !writeEnglish && !writeForms && !writeCalib && !writeHw && !writeEmoji
      && !writePhantom
    {
      lock.unlock()
      return
    }

    var jobs: [(url: URL, data: Data, empty: Bool, markRetry: () -> Void)] = []

    if writeWords, let url = wordsURL {
      wordsUnsaved = false
      let data = Data(words.serialize().utf8)
      let empty = words.isEmpty
      jobs.append((url, data, empty, { [weak self] in self?.setUnsaved { $0.wordsUnsaved = true } }))
    }
    if writeEnglish, let url = englishURL {
      englishUnsaved = false
      let data = english.serializeBinary()
      let empty = english.isEmpty
      jobs.append((url, data, empty, { [weak self] in self?.setUnsaved { $0.englishUnsaved = true } }))
    }
    if writeForms, let url = formsURL {
      formsUnsaved = false
      let data = forms.toData()
      let empty = forms.isEmpty
      jobs.append((url, data, empty, { [weak self] in self?.setUnsaved { $0.formsUnsaved = true } }))
    }
    if writeCalib, let url = calibrationURL {
      calibrationUnsaved = false
      let data = calibration.toData()
      let empty = calibration.isEmpty
      jobs.append((url, data, empty, { [weak self] in self?.setUnsaved { $0.calibrationUnsaved = true } }))
    }
    if writeHw, let url = handwritingURL {
      handwritingUnsaved = false
      let data = handwriting.toData()
      let empty = handwriting.isEmpty
      jobs.append((url, data, empty, { [weak self] in self?.setUnsaved { $0.handwritingUnsaved = true } }))
    }
    if writeEmoji, let url = emojiUsageURL {
      emojiUnsaved = false
      let data = emojiUsage.toData()
      let empty = emojiUsage.isEmpty
      jobs.append((url, data, empty, { [weak self] in self?.setUnsaved { $0.emojiUnsaved = true } }))
    }
    if writePhantom, let url = phantomHintsURL {
      phantomUnsaved = false
      let data = Data(phantomHints.serialize().utf8)
      jobs.append((url, data, false, { [weak self] in self?.setUnsaved { $0.phantomUnsaved = true } }))
    }
    lock.unlock()

    guard !jobs.isEmpty else { return }
    writer.async {
      for job in jobs {
        if !Self.writeAtomically(job.data, to: job.url, empty: job.empty) {
          job.markRetry()
        }
      }
    }
  }

  /// Synchronously flushes all queued writes (for unit tests and clean teardown).
  func flushSync() {
    saveNow()
    writer.sync {}
  }

  private func setUnsaved(_ mutate: (PersonalStore) -> Void) {
    lock.lock()
    mutate(self)
    lock.unlock()
  }

  // MARK: - Container File I/O

  private static func locateDirectory() -> URL? {
    let fm = FileManager.default
    guard
      let dir = try? fm.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )
    else {
      return nil
    }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
    return dir
  }

  /// Returns `(data, readFailed)`. Missing files yield `(nil, false)`.
  private static func readData(_ url: URL?) -> (Data?, Bool) {
    guard let url else { return (nil, false) }
    guard FileManager.default.fileExists(atPath: url.path) else { return (nil, false) }
    do {
      return (try Data(contentsOf: url), false)
    } catch {
      return (nil, true)
    }
  }

  private static func writeAtomically(_ data: Data, to url: URL, empty: Bool) -> Bool {
    let fm = FileManager.default
    if empty {
      if fm.fileExists(atPath: url.path) {
        do {
          try fm.removeItem(at: url)
        } catch {
          return false
        }
      }
      return true
    }
    do {
      let parent = url.deletingLastPathComponent()
      if !fm.fileExists(atPath: parent.path) {
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
      }
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }
}
