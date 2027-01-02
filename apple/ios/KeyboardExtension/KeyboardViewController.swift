import UIKit

/// 100% offline iOS Custom Keyboard Extension for Varamozhi Keyboard (v1.65.13 parity, iOS 16+,
/// Swift 5, `RequestsOpenAccess = false`, `APPLICATION_EXTENSION_API_ONLY = YES`, extension-safe
/// APIs only, no custom Voice, no ML Kit, no Clipboard).
///
/// Orchestrates bilingual Malayalam (Mozhi 2 / Natural Malayalam) and English tap typing,
/// Latin-first search/English composing, 280ms short-pause live Malayalam form preview,
/// mid-word English editing, double-space period with 1-tap Undo, deferred auto-spacing,
/// `SelectionLetters` and `ScriptFlip`, bilingual glide decoding with off-main-thread live
/// look-ahead, Suggest bar & expanded Suggest list with prefix drill-down, dynamic akshara
/// equalizer live preview/accept/cancel, offline `VMH1` Malayalam handwriting, `EditUndoStack`,
/// Backspace left-swipe whole-word delete with recovery chips, buffer-wide tap-any-word
/// alternate lookup, 17-lesson `PhantomHint` idle demos, and `VM1-...` config code send/load.
final class KeyboardViewController: UIInputViewController, KeyboardViewDelegate {
  // MARK: - Constants

  private static let ownEditSeconds: TimeInterval = 0.60
  private static let liveFormPreviewDelaySeconds: TimeInterval = 0.28
  private static let selectionRestDelaySeconds: TimeInterval = 0.25
  private static let doubleSpacePeriodSeconds: TimeInterval = 0.45
  private static let contextReadUnits = 240
  private static let lookAheadWords = 3
  private static let lookAheadPool = 8
  private static let rewriteShownUnits = 28
  private static let maxWordTaps = 32

  // MARK: - Nested Helper Types

  /// A tapped word committed in a keyboard-chosen reading, kept until the next edit so a swap
  /// chip or Undo trains `FormMemory`.
  private final class FormCommit {
    let keys: String
    let choice: FormChooser.Choice
    var form: Int
    var text: String
    var automatic: Bool = true

    init(keys: String, choice: FormChooser.Choice) {
      self.keys = keys
      self.choice = choice
      self.form = choice.form
      self.text = choice.text
    }
  }

  /// What surrounding text and field traits indicate about the language of the next word.
  private struct BilingualContext {
    let after: Int
    let message: Float
    let text: Float
    let appLatin: Int
    let ownerLatin: Int
    let ownerLoan: Int
    let strictLatin: Bool

    var inEnglishRun: Bool { text >= MessageLanguage.clear }
    var prefersEnglishStart: Bool { message >= MessageLanguage.clear }

    func toFormLean() -> FormChooser.Lean {
      FormChooser.Lean.of(
        ownerLatin: ownerLatin,
        ownerLoan: ownerLoan,
        after: after,
        paragraphLatin: 0,
        appLatin: appLatin
      ).inMessage(message)
    }
  }

  // MARK: - Core Dependencies & UI

  private let session = MozhiSession(engine: .shared)
  private let store = PersonalStore.shared
  private let models = KeyboardModels.shared
  private var keyboardView: KeyboardView!
  private var heightConstraint: NSLayoutConstraint?
  private var isViewVisible = false

  // MARK: - Settings & Field Classification State

  private var settings: KeyboardSettings = .load()
  private var learnWords = true
  private var autoAcceptGlide = true
  private var typingPriority: TypingPriority = .auto
  private var showTips = true
  private var doubleSpacePeriod = true

  private var fieldProfile: FieldProfile = .neutral
  private var fieldAllowsLearning = true
  private var fieldCapSentences = false
  private var fieldCapWords = false
  private var lastAppliedNumericField: Bool?

  // MARK: - Decoder & Calibration Synchronization

  private let lookAheadQueue = DispatchQueue(
    label: "in.cibu.varamozhi.keyboard.lookahead",
    qos: .userInitiated
  )
  private let decoderLock = NSLock()
  private let lookAheadStateLock = NSLock()
  private var lookAheadStops = 0

  private var decoderWordsVersion = -1
  private var decoderEnglishWordsVersion = -1
  private var decoderWordsOn = false
  private var decoderEnglishWordsOn = false
  private var decoderCalibVersion = -1
  private var decoderCalibOn = false
  private weak var decoderCalibTarget: GlideDecoder?

  // Cached QWERTY geometry from `KeyboardView` so it is applied immediately once Stage 1 finishes.
  private var syncedKeyLetters: [UInt8] = []
  private var syncedKeyNormX: [Float] = []
  private var syncedKeyNormY: [Float] = []

  // MARK: - Composing, Bilingual Tap & Proxy Echo Tracking

  private var displayedOutput = ""
  private var lastComposingPrevOut = ""
  private var composingStartCtx = ""
  private var composingLatinFirst = false
  private var composingLatinStrict = false
  private var composingFormPreview = ""
  private var composingFormPreviewKeys = ""
  private var latinEditPrefix = ""
  private var latinEditHasSuffix = false
  private var liveFormPreviewWork: DispatchWorkItem?

  private var lastEditTime: TimeInterval = 0
  private var lastPlainSpaceTime: TimeInterval = 0
  private var ownContextBefore: String?
  private var prevOwnContextBefore: String?
  private var ownContextAfter: String?

  // Word-in-progress tracking for learning and tap suggestions.
  private var wordKeys = ""
  private var wordKeysKnown = true
  private var wordGlided = false
  private var wordGuessed = false
  private var wordDirty = false
  private var undoKeysLen = 0
  private var undoKeysKnown = true
  private var undoGlided = false
  private var undoDirty = false

  // FormChooser state for the active tapped word and last committed tapped word.
  private var pendingForm: FormChooser.Choice?
  private var pendingFormKeys = ""
  private var pendingFormMozhi = ""
  private var lastFormCommit: FormCommit?
  private var lastTapWord = ""
  private var lastTapWordAlts: [String] = []

  // Adaptive touch calibration (1-step delayed so backspaced typos are dropped) + spatial tap coords.
  private var pendingTapChar: UInt8 = 0
  private var pendingTapDx: Float = 0
  private var pendingTapDy: Float = 0
  private var lastTapChar: UInt8 = 0
  private var lastTapNormX: Float = 0
  private var lastTapNormY: Float = 0
  private var hasLastTapNorm = false
  private var wordTapX = [Float](repeating: .nan, count: KeyboardViewController.maxWordTaps)
  private var wordTapY = [Float](repeating: .nan, count: KeyboardViewController.maxWordTaps)
  private var wordTapCount = 0

  // Glide start/end coordinates for endpoint calibration and tap-word fusion.
  private var lastGlideStartX: Float = 0
  private var lastGlideStartY: Float = 0
  private var lastGlideEndX: Float = 0
  private var lastGlideEndY: Float = 0
  private var hasLastGlideStart = false
  private var hasLastGlideEnd = false
  private var glideEndsTappedWord = false

  // MARK: - Glide Undo, Deferred Auto-Space, History, Recovery & EditUndoStack

  private var lastGlidedText = ""
  private var lastGlideRestore = ""
  private var lastGlideAttached = false
  private var pendingSpaceBeforeTap = false
  private var pendingChunkLeft = ""
  private var pendingChunkText = ""
  private var pendingSpaceWord = ""
  private var pendingSpacePrevWord = ""
  private var pendingDrillDownLeft = ""
  private var pendingDrillDownItems: [SpacePrediction] = []

  private var recentCommit: RecentWord.RecentCommitContext?
  private let wordHistory = WordCandidateHistory()
  private let undoStack = EditUndoStack()
  private var lastUndoPushTime: TimeInterval = 0
  private var showCursorAlternates = false
  private var activeAltEntryId = -1

  private var deletedRecovery: [SpacePrediction] = []
  private var deletedRecoveryHistoryTexts: [String] = []
  private var lastDeletedRecoveryTime: TimeInterval = 0

  // Backspace left-swipe state.
  private var bkspSwipeActive = false
  private var bkspSwipeWordCount = 0
  private var bkspSwipeBefore = ""
  private var bkspSwipeRecentSnap: RecentWord.RecentCommitContext?

  private var suppressInsertDirectUndo = false
  private var lastInsertDirectRemoved = ""

  // Selected text -> `SelectionLetters` debounced chips.
  private var selectedTextSnapshot = ""
  private var inOtherLetters: [SpacePrediction] = []
  private var selectionWork: DispatchWorkItem?

  // MARK: - Dynamic Akshara Equalizer Live Preview State

  private var tunerPreviewActive = false
  private var tunerPreviewText = ""
  private var tunerPreviewAddedSpace = false
  private var tunerPreviewReplacedLeft = ""
  private var tunerPreviewReplacedRight = ""
  private var tunerPreviewTrailing = ""
  private var tunerPreviewReqDeleteLeft = 0
  private var tunerPreviewReqDeleteRight = 0
  private var tunerPreviewReqAttach = false
  private var tunerPreviewReqReplaceWord = false
  private var tunerPreviewSavedFormPreview = ""
  private var tunerPreviewSavedFormMozhi = ""
  private var tunerPreviewSavedFormKeys = ""
  private var tunerPreviewSavedFormChoice: FormChooser.Choice?

  // MARK: - Offline Handwriting Cache

  private var lastHwCandidates: [String] = []
  private var lastHwTopText = ""

  // MARK: - PhantomHint Idle Demo Scheduler

  private var phantomIdleWork: DispatchWorkItem?
  private var phantomErasingWord = ""
  private var hintPlayingId = PhantomHint.none
  private var hintPlayStartTime: TimeInterval = 0

  // MARK: - UIViewController Lifecycle

  deinit {
    liveFormPreviewWork?.cancel()
    selectionWork?.cancel()
    phantomIdleWork?.cancel()
    stopLookingAhead()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    settings = KeyboardSettings.load()
    applyTypingSettings(settings, replayTipsIfToggledOn: false)
    store.phantomHints.onAppVersion(
      PhantomHint.currentVersionCode,
      featuredHintOnUpgrade: PhantomHint.upgradeFeaturedHint
    )
    store.syncPhantomHintsIfDirty()

    keyboardView = KeyboardView(frame: .zero)
    keyboardView.translatesAutoresizingMaskIntoConstraints = false
    keyboardView.delegate = self
    keyboardView.applySettings(settings)
    view.addSubview(keyboardView)

    let initialHeight = keyboardView.preferredHeight(forWidth: view.bounds.width)
    let hc = keyboardView.heightAnchor.constraint(equalToConstant: initialHeight)
    hc.priority = .defaultHigh
    heightConstraint = hc

    NSLayoutConstraint.activate([
      keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      keyboardView.topAnchor.constraint(equalTo: view.topAnchor),
      keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      hc,
    ])

    syncCalibration()
    refreshFieldProfile(applyDefaultPage: true)
    syncKeyboardState()

    models.startLoading { [weak self] in
      self?.onModelsReady()
    }
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    updateHeightConstraintIfNeeded()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    updateHeightConstraintIfNeeded()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    isViewVisible = true
    let loaded = KeyboardSettings.load()
    let settingsChanged = loaded != settings
    settings = loaded
    applyTypingSettings(loaded, replayTipsIfToggledOn: false)

    lastGlideAttached = false
    pendingChunkLeft = ""
    pendingChunkText = ""
    pendingSpaceWord = ""
    pendingSpacePrevWord = ""
    pendingSpaceBeforeTap = false
    clearDeletedRecovery()
    resetTunerPreviewState(clearSavedForm: true)
    resetComposing()
    resetWord()
    snapshotOwnContext()

    refreshFieldProfile(applyDefaultPage: true)
    store.phantomHints.onSessionStart(
      newSession: true,
      eligible: isTransliterating() && !fieldProfile.shouldBypassTransliteration
    )
    phantomErasingWord = ""
    cancelPhantomHint()
    store.syncPhantomHintsIfDirty()

    if settingsChanged {
      keyboardView.applySettings(loaded)
    } else {
      keyboardView.refreshTheme()
    }
    keyboardView.clearAutoGlideUndo()
    keyboardView.resetShift()
    keyboardView.exitMalayalamPicker(clearUndo: true)
    keyboardView.restoreGlideLetters()
    syncCalibration()
    syncKeyboardState()
    updateHeightConstraintIfNeeded()
    refreshSpacePrediction()
    schedulePhantomIdle()
  }

  override func viewWillDisappear(_ animated: Bool) {
    isViewVisible = false
    cancelPhantomHint()
    cancelLiveFormPreviewTimer()
    forgetSelection()
    stopLookingAhead()
    if tunerPreviewActive {
      keyboardDidCancelEqualizer()
    }
    flushPendingTouch()
    endWord()
    store.syncPhantomHintsIfDirty()
    store.saveNow()

    recentCommit = nil
    lastFormCommit = nil
    pendingSpaceBeforeTap = false
    clearDeletedRecovery()
    bkspSwipeActive = false
    bkspSwipeWordCount = 0
    bkspSwipeBefore = ""
    bkspSwipeRecentSnap = nil
    undoStack.clear()
    lastUndoPushTime = 0
    composingStartCtx = ""
    syncUndoUi()

    keyboardView?.clearAutoGlideUndo()
    keyboardView?.setSpacePredictions([])
    keyboardView?.dismissGlideLetters()
    super.viewWillDisappear(animated)
  }

  override func textWillChange(_ textInput: UITextInput?) {
    super.textWillChange(textInput)
    store.saveNow()
  }

  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    handleProxyStateChange()
  }

  override func selectionWillChange(_ textInput: UITextInput?) {
    super.selectionWillChange(textInput)
  }

  override func selectionDidChange(_ textInput: UITextInput?) {
    super.selectionDidChange(textInput)
    handleProxyStateChange()
  }

  // MARK: - Model Readiness & Synchronization

  private func onModelsReady() {
    guard let dec = models.decoder else { return }
    applyCachedKeyLayout(to: dec)
    decoderLock.lock()
    syncDecoderWordsLocked(dec)
    decoderLock.unlock()
    if keyboardView != nil && !bkspSwipeActive {
      refreshSpacePrediction()
    }
  }

  private func applyCachedKeyLayout(to dec: GlideDecoder) {
    let n = min(syncedKeyLetters.count, min(syncedKeyNormX.count, syncedKeyNormY.count))
    guard n > 0 else { return }
    stopLookingAhead()
    decoderLock.lock()
    for i in 0..<n {
      let scalar = UnicodeScalar(syncedKeyLetters[i])
      dec.setKeyPosition(Character(scalar), normX: syncedKeyNormX[i], normY: syncedKeyNormY[i])
    }
    decoderLock.unlock()
  }

  private func syncDecoderWordsLocked(_ dec: GlideDecoder) {
    let wordsVer = store.version
    if wordsVer != decoderWordsVersion || learnWords != decoderWordsOn {
      dec.setPersonal(learnWords ? store.malayalamSnapshot() : .empty)
      decoderWordsVersion = wordsVer
      decoderWordsOn = learnWords
    }
    let enVer = store.englishVersion
    if enVer != decoderEnglishWordsVersion || learnWords != decoderEnglishWordsOn {
      dec.setPersonalEnglish(learnWords ? store.englishSnapshot() : .empty)
      decoderEnglishWordsVersion = enVer
      decoderEnglishWordsOn = learnWords
    }
    dec.setTypingPriority(typingPriority)
    dec.setMozhiHabit(learnWords ? store.forms.mozhiHabit() : TapReader.usualMozhiHabit)
    syncCalibrationLocked(dec)
  }

  private func syncCalibration() {
    let dec = models.decoder
    if let dec {
      decoderLock.lock()
      syncCalibrationLocked(dec)
      decoderLock.unlock()
    } else {
      syncCalibrationLocked(nil)
    }
  }

  private func syncCalibrationLocked(_ dec: GlideDecoder?) {
    let ver = store.calibrationVersion
    let on = learnWords && fieldAllowsLearning
    if ver != decoderCalibVersion || on != decoderCalibOn {
      let snap = on ? store.touchCalibrationSnapshot() : .identity
      if Thread.isMainThread {
        keyboardView?.setTouchCalibration(snap)
      } else {
        DispatchQueue.main.async { [weak self] in
          self?.keyboardView?.setTouchCalibration(snap)
        }
      }
      if let dec {
        dec.setTouchCalibration(snap)
        decoderCalibTarget = dec
      } else {
        decoderCalibTarget = nil
      }
      decoderCalibVersion = ver
      decoderCalibOn = on
    } else if let dec, dec !== decoderCalibTarget {
      let snap = on ? store.touchCalibrationSnapshot() : .identity
      dec.setTouchCalibration(snap)
      decoderCalibTarget = dec
    }
  }

  private func updateHeightConstraintIfNeeded() {
    guard let kv = keyboardView, let hc = heightConstraint else { return }
    let w = view.bounds.width
    let targetH = kv.preferredHeight(forWidth: w)
    if abs(hc.constant - targetH) > 0.5 {
      hc.constant = targetH
    }
  }

  // MARK: - Field Classification & Keyboard State

  private static func extractContentTypeRaw(_ contentType: UITextContentType?) -> String? {
    contentType?.rawValue
  }

  private func classifyCurrentField() -> FieldProfile {
    let proxy = textDocumentProxy
    let contentTypeRaw = proxy.textContentType.flatMap { Self.extractContentTypeRaw($0) }
    return FieldClassifier.classify(
      keyboardTypeRaw: (proxy.keyboardType ?? .default).rawValue,
      returnKeyTypeRaw: (proxy.returnKeyType ?? .default).rawValue,
      isSecureTextEntry: proxy.isSecureTextEntry ?? false,
      textContentTypeRaw: contentTypeRaw,
      autocorrectionTypeRaw: (proxy.autocorrectionType ?? .default).rawValue
    )
  }

  private func refreshFieldProfile(applyDefaultPage: Bool) {
    let proxy = textDocumentProxy
    let prevProfile = fieldProfile
    let profile = classifyCurrentField()
    fieldProfile = profile
    fieldAllowsLearning = profile.allowLearning && !(proxy.isSecureTextEntry ?? false)
    let autoCap = proxy.autocapitalizationType ?? .sentences
    let autoCorr = proxy.autocorrectionType ?? .default
    let capOk = !profile.shouldBypassTransliteration && autoCorr != .no
    fieldCapWords = capOk && autoCap == .words
    fieldCapSentences = capOk && !fieldCapWords && autoCap == .sentences

    if profile.kind != prevProfile.kind || profile.shouldBypassTransliteration != prevProfile.shouldBypassTransliteration {
      syncCalibration()
    }
    if applyDefaultPage || lastAppliedNumericField != profile.isNumeric {
      lastAppliedNumericField = profile.isNumeric
      keyboardView?.setDefaultPage(numeric: profile.isNumeric)
    }
  }

  private func isTransliterating() -> Bool {
    !fieldProfile.shouldBypassTransliteration
  }

  private func formChoiceActive() -> Bool {
    isTransliterating()
      && autoAcceptGlide
      && (keyboardView?.isSuggestionBarEnabled ?? false)
  }

  private func formLearningActive() -> Bool {
    learnWords && fieldAllowsLearning
  }

  private func learnAutoPreference() -> Bool {
    typingPriority == .auto && formLearningActive()
  }

  private func applyTypingSettings(_ s: KeyboardSettings, replayTipsIfToggledOn: Bool) {
    learnWords = s.learnWords
    autoAcceptGlide = s.autoAcceptGlide
    typingPriority = s.typingPriority
    doubleSpacePeriod = s.doubleSpacePeriod
    let wasTipsOff = !showTips
    showTips = s.showTips
    if !showTips {
      cancelPhantomHint()
    } else if replayTipsIfToggledOn && wasTipsOff {
      store.replayPhantomHints()
    }
    if let dec = models.decoder {
      decoderLock.lock()
      dec.setTypingPriority(typingPriority)
      decoderLock.unlock()
    }
  }

  private func syncKeyboardState() {
    guard let kv = keyboardView else { return }
    let ml = isTransliterating()
    session.malayalamMode = ml
    kv.updateState(
      malayalam: ml,
      showGlobe: settings.effectiveShowGlobe(needsInputModeSwitchKey: needsInputModeSwitchKey),
      returnKeyType: textDocumentProxy.returnKeyType ?? .default,
      bypassFieldKind: fieldProfile.bypassKind,
      numericField: fieldProfile.isNumeric
    )
    syncUndoUi()
  }

  private func syncUndoUi() {
    guard let kv = keyboardView else { return }
    let composing = session.isComposing
    let avail = isTransliterating() && (composing || !undoStack.isEmpty)
    let prominent = isTransliterating() && !composing && undoStack.hasProminentTop
    kv.setUndoState(available: avail, prominent: prominent)
  }

  // MARK: - Proxy Read / Edit Primitives (UTF-16 Safe)

  private func currentBeforeInput() -> String {
    textDocumentProxy.documentContextBeforeInput ?? ""
  }

  private func currentAfterInput() -> String {
    textDocumentProxy.documentContextAfterInput ?? ""
  }

  private func currentSelectedText() -> String {
    textDocumentProxy.selectedText ?? ""
  }

  private func noteEdit() {
    lastEditTime = CACurrentMediaTime()
    lastPlainSpaceTime = 0
    hintPlayingId = PhantomHint.none
    store.phantomHints.onUserInteraction()
  }

  private func snapshotOwnContext(knownBefore: String? = nil, knownAfter: String? = nil) {
    prevOwnContextBefore = ownContextBefore
    ownContextBefore = knownBefore ?? textDocumentProxy.documentContextBeforeInput
    ownContextAfter = knownAfter ?? textDocumentProxy.documentContextAfterInput
  }

  /// Replaces `oldText` immediately before the cursor with `newText` using minimal common-prefix
  /// diffing so Malayalam shaping never flickers and emoji/combining deletions stay accurate.
  private func replaceDisplayed(
    _ oldText: String,
    with newText: String,
    updateComposingDisplay: Bool = true
  ) {
    if oldText == newText {
      if updateComposingDisplay {
        displayedOutput = newText
      }
      return
    }
    let suffixToDelete: String
    let suffixToInsert: String
    let expectedPrefix: String

    if TextNearCursor.containsEmoji(oldText) || TextNearCursor.containsEmoji(newText) {
      let commonUtf16 = TextNearCursor.emojiSafeCommonPrefix(oldText, newText)
      expectedPrefix = Self.utf16Prefix(oldText, count: commonUtf16)
      suffixToDelete = Self.utf16DropFirst(oldText, count: commonUtf16)
      suffixToInsert = Self.utf16DropFirst(newText, count: commonUtf16)
    } else {
      let oldScalars = Array(oldText.unicodeScalars)
      let newScalars = Array(newText.unicodeScalars)
      var common = 0
      let limit = min(oldScalars.count, newScalars.count)
      while common < limit && oldScalars[common] == newScalars[common] {
        common += 1
      }
      expectedPrefix = String(String.UnicodeScalarView(oldScalars[..<common]))
      suffixToDelete = String(String.UnicodeScalarView(oldScalars[common...]))
      suffixToInsert = String(String.UnicodeScalarView(newScalars[common...]))
    }

    lastEditTime = CACurrentMediaTime()
    if !suffixToDelete.isEmpty {
      deleteSuffix(suffixToDelete, expectedPrefixBefore: expectedPrefix.isEmpty ? nil : expectedPrefix)
    }
    if !suffixToInsert.isEmpty {
      textDocumentProxy.insertText(suffixToInsert)
    }
    lastEditTime = CACurrentMediaTime()
    if updateComposingDisplay {
      displayedOutput = newText
    }
    snapshotOwnContext()
  }

  /// Estimates how many `UITextDocumentProxy.deleteBackward()` calls remove `suffix` on iOS
  /// (UIKit deletes per scalar for Malayalam combining clusters and per grapheme for emojis).
  private static func estimatedDeleteBackwardCount(for suffix: String) -> Int {
    var count = 0
    for ch in suffix {
      let scalars = ch.unicodeScalars
      if scalars.count > 1,
         let first = scalars.first,
         (first.value >= 0x0D00 && first.value <= 0x0D7F)
      {
        count += scalars.count
      } else {
        count += 1
      }
    }
    return count
  }

  /// Deletes `suffix` immediately before the cursor cleanly across both synchronous UIKit text
  /// controls and lagging/async editors without ever over-deleting Malayalam conjuncts or emojis.
  private func deleteSuffix(_ suffix: String, expectedPrefixBefore: String?) {
    let suffixLen = suffix.utf16.count
    guard suffixLen > 0 else { return }

    let estDeletes = Self.estimatedDeleteBackwardCount(for: suffix)
    let preBefore = textDocumentProxy.documentContextBeforeInput

    // When the live proxy already reflects `suffix`, verify step-by-step on synchronous hosts so
    // grapheme-deleting webviews and scalar-deleting UIKit fields both stop at the exact boundary.
    if let preBefore, Self.utf16EndsWith(preBefore, suffix) {
      let preLen = preBefore.utf16.count
      let fullExpected = Self.utf16DropLast(preBefore, count: suffixLen)
      let expectedTail = Self.utf16Suffix(fullExpected, count: min(24, fullExpected.utf16.count))

      textDocumentProxy.deleteBackward()
      let afterFirst = textDocumentProxy.documentContextBeforeInput

      if afterFirst == nil || afterFirst == preBefore {
        // Host updates `documentContextBeforeInput` asynchronously: finish with estimated count.
        if estDeletes > 1 {
          for _ in 1..<estDeletes {
            textDocumentProxy.deleteBackward()
          }
        }
        return
      }

      // Synchronous host: drive deletion until all `suffixLen` UTF-16 units are gone.
      let maxExtraSteps = max(estDeletes, suffixLen)
      var prevObserved = afterFirst!
      var prevRemaining = Self.remainingSuffixLength(
        observed: prevObserved,
        preLen: preLen,
        fullExpected: fullExpected,
        expectedTail: expectedTail,
        suffix: suffix,
        prevRemaining: suffixLen
      )

      var steps = 1
      while prevRemaining > 0 && steps < maxExtraSteps {
        textDocumentProxy.deleteBackward()
        steps += 1
        guard let cur = textDocumentProxy.documentContextBeforeInput else { break }
        if cur == prevObserved { break }
        let rem = Self.remainingSuffixLength(
          observed: cur,
          preLen: preLen,
          fullExpected: fullExpected,
          expectedTail: expectedTail,
          suffix: suffix,
          prevRemaining: prevRemaining
        )
        if rem >= prevRemaining { break }
        prevObserved = cur
        prevRemaining = rem
      }
      return
    }

    // Fallback when `documentContextBeforeInput` is hidden or lagging behind our own previous edit.
    for _ in 0..<estDeletes {
      textDocumentProxy.deleteBackward()
    }
    if let expectedPrefixBefore, !expectedPrefixBefore.isEmpty,
       let afterEst = textDocumentProxy.documentContextBeforeInput,
       afterEst != preBefore
    {
      let tail = Self.utf16Suffix(expectedPrefixBefore, count: min(24, expectedPrefixBefore.utf16.count))
      let maxExtra = suffix.unicodeScalars.count
      var prev = afterEst
      for _ in 0..<maxExtra {
        if Self.utf16EndsWith(prev, tail) && !Self.utf16EndsWith(prev, tail + suffix) {
          break
        }
        if Self.matchesExpectedPlusNonEmptyPrefix(observed: prev, expectedTail: tail, suffix: suffix) {
          textDocumentProxy.deleteBackward()
          guard let next = textDocumentProxy.documentContextBeforeInput, next != prev else { break }
          prev = next
        } else {
          break
        }
      }
    }
  }

  /// Determines how many UTF-16 code units of `suffix` still remain at the end of `observed`.
  private static func remainingSuffixLength(
    observed: String,
    preLen: Int,
    fullExpected: String,
    expectedTail: String,
    suffix: String,
    prevRemaining: Int
  ) -> Int {
    let suffixLen = suffix.utf16.count
    let obsLen = observed.utf16.count
    if obsLen < preLen {
      let deleted = preLen - obsLen
      return max(0, suffixLen - deleted)
    }
    // Proxy scrolled more text into its fixed read window from the left; match `expectedTail + suffix[..<k]`.
    if expectedTail.isEmpty {
      return observed.isEmpty ? 0 : min(prevRemaining, obsLen)
    }
    for k in stride(from: min(prevRemaining - 1, suffixLen), through: 1, by: -1) {
      let partial = utf16Prefix(suffix, count: k)
      if utf16EndsWith(observed, expectedTail + partial) {
        return k
      }
    }
    if utf16EndsWith(observed, expectedTail) {
      return 0
    }
    return 0
  }

  private static func matchesExpectedPlusNonEmptyPrefix(
    observed: String, expectedTail: String, suffix: String
  ) -> Bool {
    let suffixLen = suffix.utf16.count
    for k in stride(from: suffixLen, through: 1, by: -1) {
      if utf16EndsWith(observed, expectedTail + utf16Prefix(suffix, count: k)) {
        return true
      }
    }
    return false
  }

  /// Deletes `deleteLeftUtf16` UTF-16 units before the cursor and `deleteRightUtf16` UTF-16 units
  /// after the cursor, inserts `insert` before the cursor, and optionally inserts `insertAfterCursor`
  /// after the cursor (keeping the caret positioned between `insert` and `insertAfterCursor`).
  @discardableResult
  private func replaceRange(
    deleteLeftUtf16: Int,
    deleteRightUtf16: Int = 0,
    insert: String,
    insertAfterCursor: String = "",
    knownBefore: String? = nil
  ) -> (removedLeft: String, removedRight: String) {
    let rawBefore = currentBeforeInput()
    let before =
      (rawBefore.utf16.count >= deleteLeftUtf16 || knownBefore == nil)
      ? rawBefore
      : knownBefore!
    let after = deleteRightUtf16 > 0 ? currentAfterInput() : ""
    let actualLeft = min(max(0, deleteLeftUtf16), before.utf16.count)
    let actualRight = min(max(0, deleteRightUtf16), after.utf16.count)

    let removedLeft = actualLeft > 0 ? Self.utf16Suffix(before, count: actualLeft) : ""
    let removedRight = actualRight > 0 ? Self.utf16Prefix(after, count: actualRight) : ""
    let expectedBeforePrefix = actualLeft > 0 ? Self.utf16DropLast(before, count: actualLeft) : before

    lastEditTime = CACurrentMediaTime()
    if actualRight > 0 {
      textDocumentProxy.adjustTextPosition(byCharacterOffset: actualRight)
      deleteSuffix(
        removedLeft + removedRight,
        expectedPrefixBefore: expectedBeforePrefix.isEmpty ? nil : expectedBeforePrefix
      )
    } else if actualLeft > 0 {
      deleteSuffix(
        removedLeft,
        expectedPrefixBefore: expectedBeforePrefix.isEmpty ? nil : expectedBeforePrefix
      )
    }

    if !insert.isEmpty {
      textDocumentProxy.insertText(insert)
    }
    if !insertAfterCursor.isEmpty {
      textDocumentProxy.insertText(insertAfterCursor)
      textDocumentProxy.adjustTextPosition(byCharacterOffset: -insertAfterCursor.utf16.count)
    }
    lastEditTime = CACurrentMediaTime()

    let knownLeft = expectedBeforePrefix + insert
    let remainingAfter = Self.utf16DropFirst(after, count: actualRight)
    snapshotOwnContext(knownBefore: knownLeft, knownAfter: insertAfterCursor + remainingAfter)
    return (removedLeft, removedRight)
  }

  /// Inserts a separating space after the cursor when a whole word is inserted directly before
  /// another word, keeping the caret before that space (matching Android `partFromNextWord`).
  private func partFromNextWord(replaced: String?) {
    let after = textDocumentProxy.documentContextAfterInput
    guard TextNearCursor.needsSpaceAfter(after: after, selected: replaced) else { return }
    textDocumentProxy.insertText(" ")
    textDocumentProxy.adjustTextPosition(byCharacterOffset: -1)
    undoStack.alsoInsertedRight(" ")
    snapshotOwnContext(
      knownBefore: ownContextBefore,
      knownAfter: " " + (after ?? "")
    )
  }

  // MARK: - External Proxy Change & Tap-Any-Word Detection

  private func handleProxyStateChange() {
    refreshFieldProfile(applyDefaultPage: false)

    let curBefore = currentBeforeInput()
    let curAfter = currentAfterInput()
    let curSelected = currentSelectedText()
    let hasSelection = !curSelected.isEmpty
    let elapsed = CACurrentMediaTime() - lastEditTime

    // 1. Detect an active composing session being cleared or moved externally.
    if session.isComposing && elapsed > 0.08 {
      if hasSelection || (!displayedOutput.isEmpty && !Self.utf16EndsWith(curBefore, displayedOutput)) {
        resetComposing()
        resetWord()
      }
    }

    // 2. Detect box cleared to empty (e.g. host app Send button).
    let boxEmpty = curBefore.isEmpty && curAfter.isEmpty && !hasSelection
    let hadTextBefore = !(ownContextBefore ?? "").isEmpty || !(ownContextAfter ?? "").isEmpty
    if boxEmpty && hadTextBefore && !bkspSwipeActive {
      let now = CACurrentMediaTime()
      let ownBackspaceToZero =
        !deletedRecovery.isEmpty && (now - lastDeletedRecoveryTime) <= Self.ownEditSeconds
      let ownUndoToZero =
        !undoStack.isEmpty && (now - lastUndoPushTime) <= Self.ownEditSeconds
      let keepRecovery = ownBackspaceToZero ? deletedRecovery : []
      let keepRecoveryHist = ownBackspaceToZero ? deletedRecoveryHistoryTexts : []
      let keepRecoveryTime = ownBackspaceToZero ? lastDeletedRecoveryTime : 0
      var keepUndo: [EditUndoStack.Entry] = []
      if ownUndoToZero {
        while let e = undoStack.pop() {
          keepUndo.append(e)
        }
      }
      let keepUndoTime = ownUndoToZero ? lastUndoPushTime : 0

      if session.isComposing { resetComposing() }
      let hadTuner = tunerPreviewActive || !tunerPreviewText.isEmpty
      resetTunerPreviewState(clearSavedForm: true)
      resetWord()
      forgetGlide()
      clearWordHistory()
      if ownBackspaceToZero {
        deletedRecovery = keepRecovery
        deletedRecoveryHistoryTexts = keepRecoveryHist
        lastDeletedRecoveryTime = keepRecoveryTime
      }
      for e in keepUndo.reversed() {
        undoStack.push(e)
      }
      lastUndoPushTime = keepUndoTime
      syncUndoUi()
      keyboardView?.clearAutoGlideUndo()
      if hadTuner {
        keyboardView?.exitMalayalamPicker(clearUndo: false)
      }
      snapshotOwnContext(knownBefore: "", knownAfter: "")
      syncKeyboardState()
      refreshSpacePrediction()
      return
    }

    // 3. Detect user selection or external cursor tap (buffer-wide tap-any-word lookup).
    let matchesOwnEcho =
      curBefore == ownContextBefore || curBefore == prevOwnContextBefore
    let afterMatchesOwnEcho = curAfter == ownContextAfter
    let quickTapMove =
      !session.isComposing
      && !tunerPreviewActive
      && !bkspSwipeActive
      && !hasSelection
      && !matchesOwnEcho
      && elapsed > 0.14
      && (!wordHistory.isEmpty || (isTransliterating() && !fieldProfile.shouldBypassTransliteration))
    let externalMove =
      (hasSelection && !bkspSwipeActive)
      || (elapsed > Self.ownEditSeconds && (!matchesOwnEcho || !afterMatchesOwnEcho))
      || quickTapMove

    if externalMove && !bkspSwipeActive {
      if wordDirty {
        resetWord()
        forgetGlide()
        keyboardView?.clearAutoGlideUndo()
      }
      if tunerPreviewActive || !tunerPreviewText.isEmpty {
        resetTunerPreviewState(clearSavedForm: true)
        keyboardView?.exitMalayalamPicker(clearUndo: false)
      }
      recentCommit = nil
      lastFormCommit = nil
      pendingSpaceBeforeTap = false
      clearDeletedRecovery()
      undoStack.clear()
      lastUndoPushTime = 0
      syncUndoUi()
      cancelPhantomHint()
      store.phantomHints.resetBackspaceRun()
      phantomErasingWord = ""

      if !hasSelection && isTransliterating() && !fieldProfile.shouldBypassTransliteration {
        if TextNearCursor.hasWordCharEnding(curBefore) && TextNearCursor.wordGoesOn(curAfter) {
          store.phantomHints.recordExternalCursorMoveInWord()
        }
      }
      showCursorAlternates =
        !hasSelection && (!wordHistory.isEmpty || (isTransliterating() && !fieldProfile.shouldBypassTransliteration))
      activeAltEntryId = -1
      snapshotOwnContext(knownBefore: curBefore, knownAfter: curAfter)
      syncKeyboardState()
      refreshSpacePrediction()
      return
    }

    if elapsed <= Self.ownEditSeconds {
      ownContextBefore = curBefore
      ownContextAfter = curAfter
    }
    syncKeyboardState()
  }

  // MARK: - Reset & Pending State Helpers

  private func resetComposing() {
    cancelLiveFormPreviewTimer()
    session.reset()
    displayedOutput = ""
    lastComposingPrevOut = ""
    composingStartCtx = ""
    clearLatinComposing()
  }

  private func commitComposing() {
    cancelLiveFormPreviewTimer()
    if session.isComposing {
      session.commit()
    }
    displayedOutput = ""
    lastComposingPrevOut = ""
    composingStartCtx = ""
    clearLatinComposing()
  }

  private func clearLiveFormPreview() {
    cancelLiveFormPreviewTimer()
    composingFormPreview = ""
    composingFormPreviewKeys = ""
  }

  private func cancelLiveFormPreviewTimer() {
    liveFormPreviewWork?.cancel()
    liveFormPreviewWork = nil
  }

  private func clearLatinComposing() {
    clearLiveFormPreview()
    composingLatinFirst = false
    composingLatinStrict = false
    latinEditPrefix = ""
    latinEditHasSuffix = false
  }

  private func resetWord() {
    wordKeys = ""
    wordKeysKnown = true
    wordGlided = false
    wordGuessed = false
    wordDirty = false
    wordTapCount = 0
    hasLastTapNorm = false
    if !session.isComposing {
      clearLatinComposing()
    }
  }

  private func clearDeletedRecovery() {
    deletedRecovery = []
    deletedRecoveryHistoryTexts = []
    lastDeletedRecoveryTime = 0
  }

  private func clearCursorAlternates() {
    showCursorAlternates = false
    activeAltEntryId = -1
  }

  private func clearWordHistory() {
    wordHistory.clear()
    clearCursorAlternates()
    recentCommit = nil
    lastFormCommit = nil
    pendingSpaceBeforeTap = false
    clearDeletedRecovery()
    bkspSwipeRecentSnap = nil
    undoStack.clear()
    lastUndoPushTime = 0
    composingStartCtx = ""
    syncUndoUi()
    lastTapWord = ""
    lastTapWordAlts = []
  }

  private func forgetGlide() {
    flushPendingChunk()
    lastGlidedText = ""
    lastGlideRestore = ""
    lastGlideAttached = false
    pendingSpaceBeforeTap = false
    recentCommit = nil
    lastFormCommit = nil
    clearDeletedRecovery()
  }

  private func resetTunerPreviewState(clearSavedForm: Bool) {
    tunerPreviewActive = false
    tunerPreviewText = ""
    tunerPreviewAddedSpace = false
    tunerPreviewReplacedLeft = ""
    tunerPreviewReplacedRight = ""
    tunerPreviewTrailing = ""
    tunerPreviewReqDeleteLeft = 0
    tunerPreviewReqDeleteRight = 0
    tunerPreviewReqAttach = false
    tunerPreviewReqReplaceWord = false
    if clearSavedForm {
      tunerPreviewSavedFormPreview = ""
      tunerPreviewSavedFormMozhi = ""
      tunerPreviewSavedFormKeys = ""
      tunerPreviewSavedFormChoice = nil
    }
  }

  private func flushPendingChunk() {
    if !pendingChunkText.isEmpty {
      if learnWords && fieldAllowsLearning && isTransliterating() {
        store.learnMalayalamChunk(
          pendingChunkLeft,
          chunk: pendingChunkText,
          weight: GlidePersonal.weightChosen
        )
      }
      pendingChunkLeft = ""
      pendingChunkText = ""
    }
    if !pendingSpaceWord.isEmpty {
      if learnWords && fieldAllowsLearning && isTransliterating() {
        if FormChooser.isLatin(pendingSpaceWord) {
          store.learnEnglish(
            pendingSpaceWord,
            prevWord: pendingSpacePrevWord,
            weight: GlidePersonal.weightChosen
          )
        } else {
          store.learnMalayalam(
            pendingSpaceWord,
            prevWord: pendingSpacePrevWord,
            typed: "",
            weight: GlidePersonal.weightChosen
          )
        }
      }
      pendingSpaceWord = ""
      pendingSpacePrevWord = ""
    }
  }

  private func flushPendingTouch() {
    let ch = pendingTapChar
    guard ch != 0 else { return }
    let dx = pendingTapDx
    let dy = pendingTapDy
    pendingTapChar = 0
    if learnWords && fieldAllowsLearning && isTransliterating() {
      store.observeTouch(lowerAscii: ch, normDx: dx, normDy: dy)
      syncCalibration()
    }
  }

  private func dropPendingTouch() {
    pendingTapChar = 0
  }

  private func recordWordTapCoords(_ text: String) {
    let units = Array(text.utf16)
    for u in units {
      if wordTapCount < Self.maxWordTaps {
        let lowerU: UInt8 = (u >= 65 && u <= 90) ? UInt8(u + 32) : (u < 128 ? UInt8(u) : 0)
        if units.count == 1 && hasLastTapNorm && lowerU == lastTapChar {
          wordTapX[wordTapCount] = lastTapNormX
          wordTapY[wordTapCount] = lastTapNormY
        } else {
          wordTapX[wordTapCount] = .nan
          wordTapY[wordTapCount] = .nan
        }
        wordTapCount += 1
      }
    }
    hasLastTapNorm = false
  }

  private func keepComposingKeys() {
    guard session.isComposing, wordKeysKnown else { return }
    if let tail = TextNearCursor.wordKeysOf(session.raw) {
      wordKeys += tail
    } else {
      wordKeysKnown = false
    }
  }

  private func pushUndo(
    removed: String,
    removedRight: String = "",
    inserted: String,
    prominent: Bool
  ) {
    let beforeSize = undoStack.size
    let prevTop = undoStack.peek()
    undoStack.push(
      removed: removed,
      removedRight: removedRight,
      inserted: inserted,
      prominent: prominent,
      cursorAfter: -1
    )
    if undoStack.size != beforeSize || undoStack.peek() != prevTop {
      lastUndoPushTime = CACurrentMediaTime()
    }
    syncUndoUi()
  }

  private func activeComposingDisplay() -> String {
    guard session.isComposing else { return "" }
    if composingLatinFirst {
      return session.raw
    }
    if !composingFormPreview.isEmpty && session.raw == composingFormPreviewKeys {
      return composingFormPreview
    }
    return session.output
  }

  // MARK: - Word Ending & Personal Learning

  private func endWord() {
    flushPendingChunk()
    let savedTapWord = lastTapWord
    let savedTapAlts = lastTapWordAlts
    lastTapWord = ""
    lastTapWordAlts = []

    if wordDirty && isTransliterating() {
      let before = currentBeforeInput()
      let after = currentAfterInput()
      if let word = TextNearCursor.trailingWord(before), !TextNearCursor.wordGoesOn(after) {
        store.phantomHints.recordCommittedMalayalamWord(word, nowMs: Self.uptimeMs())
        if !fieldProfile.shouldBypassTransliteration
          && !wordGlided
          && !savedTapWord.isEmpty
          && !savedTapAlts.isEmpty
          && word == savedTapWord
        {
          wordHistory.record(start: -1, committed: word, rawCandidates: savedTapAlts)
        }
        let wordLen = word.utf16.count
        let precededByDigit =
          before.utf16.count > wordLen
          && TextNearCursor.endsWithAsciiDigit(Self.utf16DropLast(before, count: wordLen))
        if learnWords
          && fieldAllowsLearning
          && !precededByDigit
          && latinEditPrefix.isEmpty
          && !latinEditHasSuffix
        {
          let prevWord = TextNearCursor.precedingWord(before)
          var keys = ""
          if wordKeysKnown {
            let tail: String? = session.isComposing ? TextNearCursor.wordKeysOf(session.raw) : ""
            if let tail {
              keys = wordKeys + tail
            }
          }
          store.learnMalayalam(
            word,
            prevWord: prevWord,
            typed: keys,
            weight: (wordGlided && !wordGuessed) ? GlidePersonal.weightChosen : GlidePersonal.weightTyped
          )
        }
      }
    }
    resetWord()
  }

  private func learnEnglishIfEligible(_ text: String, beforeWord: String, weight: Int) {
    guard formLearningActive(),
          EnglishPersonal.isLearnable(text),
          !TextNearCursor.endsWithAsciiDigit(beforeWord)
    else { return }
    store.learnEnglish(
      text,
      prevWord: TextNearCursor.trailingLatinAnchor(beforeWord),
      weight: weight
    )
  }

  private func maybeCapitalizeLatin(beforeWord: String, text: String) -> String {
    guard !fieldProfile.shouldBypassTransliteration,
          typingPriority == .auto,
          FormChooser.isLatin(text)
    else { return text }
    return EnglishEngine.shouldAutoCapitalize(
      beforeWord: beforeWord,
      capSentences: fieldCapSentences,
      capWords: fieldCapWords,
      word: text
    )
      ? EnglishEngine.capitalizeFirst(text)
      : text
  }

  private func normalizeEnglishForLearning(
    _ text: String, beforeWord: String, typedLowercase: Bool
  ) -> String {
    guard FormChooser.isLatin(text), text.utf16.count >= 2 else { return text }
    let units = Array(text.utf16)
    guard units[0] >= 65 && units[0] <= 90 else { return text }
    for i in 1..<units.count {
      if units[i] >= 65 && units[i] <= 90 {
        return text
      }
    }
    let lower = Self.asciiLowercased(text)
    let canonical = models.decoder?.englishEngine().staticDisplayOf(lower)
    if typedLowercase
      && EnglishEngine.shouldAutoCapitalize(
        beforeWord: beforeWord,
        capSentences: fieldCapSentences,
        capWords: fieldCapWords,
        word: lower
      )
    {
      return canonical ?? lower
    }
    return text
  }

  // MARK: - Bilingual Context, FormChooser & 280ms Live Malayalam Preview

  private func bilingualContext(
    _ dec: GlideDecoder?, before: String, ontoNumber: Bool
  ) -> BilingualContext {
    let textVal: Float = dec.map { MessageLanguage.of(before, start: 0, words: $0.messageWords()) } ?? 0
    let open = textVal > MessageLanguage.malayalam / 2 && textVal < MessageLanguage.clear
    let appLatin =
      (open && typingPriority == .auto && !ontoNumber)
      ? FieldClassifier.effectiveLatin16(profile: fieldProfile, learned16: 0)
      : 0
    let ownerLatin = learnWords ? store.forms.latinLean : 0
    let ownerLoan = learnWords ? store.forms.loanLean : 0
    let start = MessageLanguage.startFrom(appLatin + ownerLatin)
    let messageVal: Float =
      dec.map { MessageLanguage.of(before, start: start, words: $0.messageWords()) } ?? start
    let strict =
      typingPriority == .auto
      && FieldClassifier.isStrictLatinComposing(profile: fieldProfile, learned16: 0)
    let after = ontoNumber ? FormChooser.afterLatin : (dec?.formAfter(before) ?? FormChooser.afterOther)
    return BilingualContext(
      after: after,
      message: messageVal,
      text: textVal,
      appLatin: appLatin,
      ownerLatin: ownerLatin,
      ownerLoan: ownerLoan,
      strictLatin: strict
    )
  }

  private func initLatinFirstForNewWord(dec: GlideDecoder?, beforeWord: String, text: String) {
    clearLatinComposing()
    guard typingPriority == .auto,
          isTransliterating(),
          let kv = keyboardView,
          TextNearCursor.isAsciiLetters(text)
    else { return }
    let ctx = bilingualContext(dec, before: beforeWord, ontoNumber: false)
    if !ctx.strictLatin && !kv.isSuggestionBarEnabled {
      return
    }
    let inEnRun = formChoiceActive() && ctx.inEnglishRun
    let appStart =
      (ctx.strictLatin || formChoiceActive()) && ctx.prefersEnglishStart && !ctx.inEnglishRun
    if inEnRun || appStart {
      composingLatinFirst = true
      composingLatinStrict = ctx.strictLatin
    }
  }

  private func formChoiceFor(
    _ dec: GlideDecoder, keys: String, mozhi: String, before: String
  ) -> FormChooser.Choice? {
    if EnglishEngine.endsWithLatinApostrophe(before) && EnglishEngine.isApostropheClitic(keys) {
      let alts = mozhi != keys ? [mozhi] : []
      return FormChooser.Choice(
        form: FormChooser.latin,
        text: keys,
        others: alts,
        mozhi: mozhi,
        latin: keys,
        loan: nil
      )
    }
    let ontoNumber = TextNearCursor.endsWithAsciiDigit(before)
    let lean = bilingualContext(dec, before: before, ontoNumber: ontoNumber).toFormLean()
    let remembered = learnWords ? store.forms.pickFor(keys) : nil
    let useCoords = wordTapCount == keys.utf16.count
    var choice = dec.chooseTappedWord(
      keys: keys,
      mozhi: mozhi,
      before: before,
      lean: lean,
      remembered: remembered,
      ontoNumber: ontoNumber,
      priority: typingPriority,
      tapX: useCoords ? wordTapX : nil,
      tapY: useCoords ? wordTapY : nil,
      tapCount: useCoords ? wordTapCount : 0
    )
    if let c = choice,
       !ontoNumber,
       !(composingLatinFirst && composingLatinStrict),
       c.form == FormChooser.latin,
       typingPriority == .auto,
       keys == Self.asciiLowercased(keys)
    {
      let capped = maybeCapitalizeLatin(beforeWord: before, text: c.text)
      if capped != c.text {
        var alts = c.others
        if !alts.contains(c.text) {
          alts.append(c.text)
        }
        choice = FormChooser.Choice(
          form: c.form,
          text: capped,
          others: alts,
          mozhi: c.mozhi,
          latin: capped,
          loan: c.loan,
          everyday: c.everyday,
          sure: c.sure
        )
      }
    }
    return choice
  }

  private static func liveMalayalamPreviewFor(
    priority: TypingPriority,
    formChoiceEnabled: Bool,
    latinFirst: Bool,
    choice: FormChooser.Choice?,
    keys: String,
    mozhi: String
  ) -> String? {
    guard formChoiceEnabled,
          !latinFirst,
          priority != .mozhi,
          let choice,
          keys.utf16.count >= 2,
          !mozhi.isEmpty,
          choice.form != FormChooser.mozhi,
          !choice.text.isEmpty,
          choice.text != mozhi,
          !FormChooser.isLatin(choice.text),
          !TextNearCursor.containsEmoji(choice.text)
    else { return nil }
    for u in choice.text.utf16 {
      if !((u >= 0x0D00 && u <= 0x0D7F) || u == 0x200C || u == 0x200D) {
        return nil
      }
    }
    return choice.text
  }

  private static func remapPredictionsForComposingPreview(
    _ preds: [SpacePrediction], fromLen: Int, toLen: Int
  ) -> [SpacePrediction] {
    var out: [SpacePrediction] = []
    out.reserveCapacity(preds.count)
    for p in preds {
      guard p.replaceWord && !p.isAlternate && p.deleteLeft == fromLen else { continue }
      if fromLen == toLen {
        out.append(p)
      } else {
        out.append(
          SpacePrediction(
            text: p.text,
            deleteLeft: toLen,
            deleteRight: p.deleteRight,
            attach: p.attach,
            replaceWord: p.replaceWord,
            isAlternate: p.isAlternate,
            insertWithoutSpace: p.insertWithoutSpace,
            display: p.display,
            score: p.score,
            isPrefixGroup: p.isPrefixGroup,
            groupMembers: p.groupMembers,
            isJoin: p.isJoin,
            isEmoji: p.isEmoji,
            reading: p.reading
          )
        )
      }
    }
    return out
  }

  private func scheduleLiveFormPreviewTimer() {
    cancelLiveFormPreviewTimer()
    let work = DispatchWorkItem { [weak self] in
      self?.applyLiveFormPreview()
    }
    liveFormPreviewWork = work
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Self.liveFormPreviewDelaySeconds,
      execute: work
    )
  }

  private func applyLiveFormPreview() {
    liveFormPreviewWork = nil
    guard session.isComposing,
          composingFormPreview.isEmpty,
          wordKeys.isEmpty,
          !wordGlided,
          wordKeysKnown,
          !TextNearCursor.containsEmoji(displayedOutput),
          composingStartCtx.isEmpty,
          latinEditPrefix.isEmpty,
          !latinEditHasSuffix,
          session.contextPrefix.isEmpty,
          !tunerPreviewActive,
          session.raw == pendingFormKeys,
          session.output == pendingFormMozhi,
          isTransliterating(),
          !bkspSwipeActive,
          let kv = keyboardView,
          kv.isAlphaPage,
          !kv.isHandwritingActive,
          !kv.isSettingsOpen
    else { return }

    let mozhi = session.output
    guard let preview = Self.liveMalayalamPreviewFor(
      priority: typingPriority,
      formChoiceEnabled: formChoiceActive(),
      latinFirst: composingLatinFirst,
      choice: pendingForm,
      keys: pendingFormKeys,
      mozhi: mozhi
    ) else { return }

    let sel = currentSelectedText()
    if !sel.isEmpty || TextNearCursor.wordGoesOn(currentAfterInput()) {
      return
    }
    let before = currentBeforeInput()
    guard Self.utf16EndsWith(before, mozhi) else { return }

    composingFormPreview = preview
    composingFormPreviewKeys = session.raw
    lastComposingPrevOut = mozhi
    noteEdit()
    replaceDisplayed(mozhi, with: preview)
    refreshSpacePrediction(knownLeft: Self.utf16DropLast(before, count: mozhi.utf16.count) + preview)
  }

  private static func resolveSplitFormMozhi(
    left: String, combinedKeys: String, transliterated: String
  ) -> String? {
    guard TextNearCursor.isAsciiLetters(combinedKeys),
          !transliterated.isEmpty,
          utf16EndsWith(left, transliterated)
    else { return nil }
    let prefixLen = left.utf16.count - transliterated.utf16.count
    if prefixLen > 0 {
      let before = utf16Prefix(left, count: prefixLen)
      if TextNearCursor.endsWithWordLetterOrDigit(before)
        && !TextNearCursor.endsWithAsciiDigit(before)
      {
        return nil
      }
    }
    return transliterated
  }

  @discardableResult
  private func endTappedWordWithForm(
    trailing: String,
    wordEnds: Bool,
    prevEditAge: TimeInterval
  ) -> Bool {
    var choice = pendingForm
    let contraction =
      choice != nil
      && trailing == "'"
      && typingPriority == .auto
      && EnglishEngine.beginsContraction(pendingFormKeys)
    if contraction, let c = choice,
       c.text.caseInsensitiveCompare(pendingFormKeys) != .orderedSame
    {
      choice = c.asTyped(pendingFormKeys == "i" ? "I" : pendingFormKeys)
    }

    let activeRaw = session.isComposing ? session.raw : ""
    let singleSpan =
      session.isComposing
      && wordKeys.isEmpty
      && activeRaw == pendingFormKeys
      && session.output == pendingFormMozhi
    let splitSpan =
      !wordKeys.isEmpty
      && !composingLatinFirst
      && !pendingFormMozhi.isEmpty
      && (wordKeys + activeRaw) == pendingFormKeys

    guard var finalChoice = choice,
          singleSpan || splitSpan,
          formChoiceActive(),
          !wordGlided,
          wordKeysKnown,
          !TextNearCursor.containsEmoji(displayedOutput),
          latinEditPrefix.isEmpty,
          !latinEditHasSuffix,
          !(composingLatinFirst && composingLatinStrict)
    else { return false }

    let keys = pendingFormKeys
    let curDisplay = singleSpan ? activeComposingDisplay() : pendingFormMozhi
    var chosen = finalChoice.text
    var changes = chosen != curDisplay
    if !changes && (finalChoice.others.isEmpty || trailing.isEmpty) {
      return false
    }

    if !currentSelectedText().isEmpty || TextNearCursor.wordGoesOn(currentAfterInput()) {
      return false
    }
    let before = currentBeforeInput()
    let beforeWord: String
    if Self.utf16EndsWith(before, curDisplay) {
      beforeWord = Self.utf16DropLast(before, count: curDisplay.utf16.count)
    } else if singleSpan
      && !lastComposingPrevOut.isEmpty
      && prevEditAge <= Self.ownEditSeconds
      && Self.utf16EndsWith(before, lastComposingPrevOut)
    {
      beforeWord = Self.utf16DropLast(before, count: lastComposingPrevOut.utf16.count)
    } else {
      return false
    }

    if contraction && keys == Self.asciiLowercased(keys) {
      chosen = maybeCapitalizeLatin(beforeWord: beforeWord, text: chosen)
      changes = chosen != curDisplay
    }
    if splitSpan
      && Self.resolveSplitFormMozhi(left: before, combinedKeys: keys, transliterated: pendingFormMozhi) == nil
    {
      return false
    }

    if keys.utf16.count == 1
      && !wordEnds
      && !contraction
      && !(EnglishEngine.endsWithLatinApostrophe(beforeWord)
        && EnglishEngine.isApostropheClitic(keys))
    {
      let dec = models.decoder
      if trailing == ".",
         let dec,
         typingPriority == .auto,
         TextNearCursor.isAsciiLetters(keys),
         !TextNearCursor.endsWithAsciiDigit(beforeWord),
         !(keys == "i" && dec.formAfter(beforeWord) == FormChooser.afterLatin && beforeWord.hasSuffix(" "))
      {
        let msg = bilingualContext(dec, before: beforeWord, ontoNumber: false).message
        let letterUnit = keys.utf16.first!
        let initText = LoneLetter.initial(letterUnit, message: msg)
        finalChoice = dec.letterAs(letterUnit, text: initText, mozhi: pendingFormMozhi)
        chosen = finalChoice.text
        changes = chosen != curDisplay
      } else if changes && dec?.formAfter(beforeWord) != FormChooser.afterLatin {
        return false
      }
    }

    flushPendingTouch()
    flushPendingChunk()
    let tapAlts = lastTapWordAlts
    lastTapWord = ""
    lastTapWordAlts = []

    if formLearningActive() && !contraction && !TextNearCursor.endsWithAsciiDigit(beforeWord) {
      if FormChooser.isLatin(chosen) {
        let learnText = normalizeEnglishForLearning(
          chosen,
          beforeWord: beforeWord,
          typedLowercase: keys == Self.asciiLowercased(keys)
        )
        store.learnEnglish(
          learnText,
          prevWord: TextNearCursor.trailingLatinAnchor(beforeWord),
          weight: GlidePersonal.weightTyped
        )
      } else {
        let learnKeys = TextNearCursor.wordKeysOf(keys) ?? ""
        store.learnMalayalam(
          chosen,
          prevWord: TextNearCursor.precedingWord(beforeWord + chosen),
          typed: learnKeys,
          weight: GlidePersonal.weightTyped
        )
      }
    }

    let wasPreviewed =
      singleSpan
      && !composingFormPreview.isEmpty
      && session.raw == composingFormPreviewKeys
      && chosen == composingFormPreview
      && chosen != pendingFormMozhi

    commitComposing()

    if changes {
      replaceRange(
        deleteLeftUtf16: curDisplay.utf16.count,
        insert: chosen + trailing,
        knownBefore: beforeWord + curDisplay
      )
      pushUndo(removed: curDisplay, inserted: chosen + trailing, prominent: true)
    } else if !trailing.isEmpty {
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.insertText(trailing)
      lastEditTime = CACurrentMediaTime()
      snapshotOwnContext(knownBefore: beforeWord + chosen + trailing)
      if wasPreviewed {
        pushUndo(removed: pendingFormMozhi, inserted: chosen + trailing, prominent: true)
      } else {
        pushUndo(removed: "", inserted: trailing, prominent: false)
      }
    }

    var historyTexts: [String] = [chosen]
    for other in finalChoice.others where !historyTexts.contains(other) {
      historyTexts.append(other)
    }
    for alt in tapAlts where !historyTexts.contains(alt) {
      historyTexts.append(alt)
    }
    let historyId = wordHistory.record(start: -1, committed: chosen, rawCandidates: historyTexts)
    recentCommit = RecentWord.buildFormCommitContext(
      choice: finalChoice,
      trailing: trailing,
      historyTexts: historyTexts,
      historyEntryId: historyId
    )
    if let dec = models.decoder, (trailing == " " || trailing.isEmpty) {
      if finalChoice.form == FormChooser.latin
        && TextNearCursor.isAsciiLetters(chosen)
        && chosen.utf16.count >= 3
        && !dec.englishEngine().isKnownSpelling(chosen)
      {
        let corrs = dec.englishEngine().correctSpelling(
          Self.asciiLowercased(chosen),
          rawKeys: chosen,
          tapX: nil,
          tapY: nil,
          tapCount: 0,
          maxResults: 2
        )
        recentCommit = RecentWord.prependSpellSwaps(
          base: recentCommit,
          committed: chosen,
          trailing: trailing,
          historyTexts: historyTexts,
          historyEntryId: historyId,
          correctionWords: corrs.map(\.word)
        )
      }
      if recentCommit != nil {
        let joins = dec.joinedTapPredictions(
          beforeWord: beforeWord,
          rawKeys: keys,
          currentDeleteLen: chosen.utf16.count,
          trailing: trailing,
          asAlt: true
        )
        recentCommit = RecentWord.appendJoinSwaps(base: recentCommit, joins: joins)
      }
    }

    lastFormCommit = FormCommit(keys: keys, choice: finalChoice)
    noteSpelling(choice: finalChoice, entered: chosen, weight: FormMemory.letStand)
    cancelLiveFormPreviewTimer()
    if changes || wasPreviewed {
      store.phantomHints.markUsed(PhantomHint.spaceAccept)
      store.syncPhantomHintsIfDirty()
    }
    store.phantomHints.recordCommittedMalayalamWord(chosen, nowMs: Self.uptimeMs())
    noteMixing(beforeWord + chosen)

    pendingForm = nil
    pendingFormKeys = ""
    pendingFormMozhi = ""
    resetWord()
    syncKeyboardState()
    refreshSpacePrediction(knownLeft: beforeWord + chosen + trailing)
    return true
  }

  private func noteFormPick(_ commit: FormCommit, text: String) {
    let to = commit.choice.formOf(text)
    noteSpelling(choice: commit.choice, entered: text, weight: FormMemory.corrected)
    if learnAutoPreference()
      && TapBar.formPicked(
        keys: commit.keys,
        mozhi: commit.choice.mozhi,
        choice: commit.choice,
        text: text
      ) >= 0
    {
      store.observeForm(keys: commit.keys, text: text)
      if to != commit.form {
        store.noteFormSwitch(from: commit.form, to: to, fromWasAutomatic: commit.automatic)
      }
    }
    commit.form = to
    commit.text = text
    commit.automatic = false
  }

  private func noteSpelling(choice: FormChooser.Choice?, entered: String, weight: Float) {
    guard let choice, let everyday = choice.everyday, learnAutoPreference() else { return }
    if entered == choice.mozhi {
      store.noteSpelling(asMozhi: true, weight: weight)
    } else if entered == everyday {
      store.noteSpelling(asMozhi: false, weight: weight)
    }
  }

  private func activeFormKeysMatching(_ word: String) -> String? {
    guard !word.isEmpty else { return nil }
    if pendingFormKeys.utf16.count >= 2 && store.forms.peekPick(pendingFormKeys) == word {
      return pendingFormKeys
    }
    if let fc = lastFormCommit, fc.keys.utf16.count >= 2 && store.forms.peekPick(fc.keys) == word {
      return fc.keys
    }
    if wordKeys.utf16.count >= 2 && store.forms.peekPick(wordKeys) == word {
      return wordKeys
    }
    return nil
  }

  // MARK: - Suggest Bar, Expanded Suggest List, SelectionLetters & ScriptFlip

  private func forgetSelection() {
    selectionWork?.cancel()
    selectionWork = nil
    selectedTextSnapshot = ""
    inOtherLetters = []
  }

  private static func offerOtherLetters(
    _ dec: GlideDecoder, selected: String
  ) -> [SpacePrediction] {
    var out: [SpacePrediction] = []
    if let ml = SelectionLetters.toMalayalam(selected, speller: dec.speller) {
      addRewriteChip(ml, into: &out)
    }
    if let en = SelectionLetters.toEnglishLetters(selected, speller: dec.speller) {
      addRewriteChip(en, into: &out)
    }
    return out
  }

  private static func addRewriteChip(_ text: String, into out: inout [SpacePrediction]) {
    let line = text.replacingOccurrences(of: "\n", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let units = Array(line.utf16)
    var end = min(rewriteShownUnits, units.count)
    while end > 0 && end < units.count && MalayalamText.isVowelOrTrailingMark(units[end]) {
      end -= 1
    }
    let shown =
      end < units.count
      ? (String(decoding: units[0..<end], as: UTF16.self) + "\u{2026}")
      : line
    out.append(
      SpacePrediction(
        text: text,
        deleteLeft: 0,
        attach: false,
        display: shown,
        score: 100 + out.count
      )
    )
  }

  private func replaceSelection(with text: String) {
    let selected = currentSelectedText()
    guard !selected.isEmpty else { return }
    noteEdit()
    resetWord()
    forgetGlide()
    store.phantomHints.markUsed(PhantomHint.otherLetters)
    store.syncPhantomHintsIfDirty()
    forgetSelection()

    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(text)
    lastEditTime = CACurrentMediaTime()
    snapshotOwnContext()
    pushUndo(removed: selected, inserted: text, prominent: true)
    syncKeyboardState()
    refreshSpacePrediction()
  }

  private func scriptFlipFor(_ dec: GlideDecoder, left: String) -> SpacePrediction? {
    guard formChoiceActive(), typingPriority == .auto else { return nil }
    let msg = bilingualContext(dec, before: left, ontoNumber: false).message
    guard let flip = ScriptFlip.find(
      left: left,
      message: msg,
      history: wordHistory,
      words: dec.messageWords()
    ) else { return nil }
    return SpacePrediction(
      text: flip.text,
      deleteLeft: flip.deleteLeft,
      deleteRight: 0,
      attach: true,
      replaceWord: true,
      isAlternate: true,
      display: "\(flip.from) \u{2192} \(flip.to)",
      score: 90
    )
  }

  private func refreshSpacePrediction(knownLeft: String? = nil, knownGoesOn: Bool? = nil) {
    defer {
      syncOpenSpacePickerIfNeeded()
      schedulePhantomIdle()
    }
    refreshSpacePredictionCore(knownLeft: knownLeft, knownGoesOn: knownGoesOn)
  }

  /// Keeps an already-open `spacePredPicker` synchronized when a folded `▸` prefix tile commits
  /// in place so live continuations and replacements refresh immediately without closing the pane.
  private func syncOpenSpacePickerIfNeeded() {
    guard let kv = keyboardView, kv.page == .spacePredPicker, !kv.glideTuneMode else { return }
    kv.activeSpacePickerItems = PrefixGroupClusterer.clusterSpacePredictions(kv.spacePredictions)
    kv.activeSpacePickerReplaceTarget = kv.barReplaceTarget
  }

  private func refreshSpacePredictionCore(knownLeft: String?, knownGoesOn: Bool?) {
    guard let kv = keyboardView else { return }
    stopLookingAhead()
    cancelLiveFormPreviewTimer()
    pendingForm = nil
    pendingFormKeys = ""
    pendingFormMozhi = ""
    kv.setSpaceChoice(nil)

    if !isTransliterating() || bkspSwipeActive {
      kv.setSpacePredictions([])
      return
    }

    let eager = kv.isSuggestionBarEnabled
    let rawBefore = currentBeforeInput()
    let rawAfter = currentAfterInput()
    let curOut = activeComposingDisplay()
    let recent = (CACurrentMediaTime() - lastEditTime) <= Self.ownEditSeconds
    let readBefore = Self.resolveKnownLeft(readLeft: rawBefore, knownLeft: knownLeft, recentOwnEdit: recent)
    let left = TextNearCursor.reconcileLeftWithComposing(
      left: readBefore,
      prevOut: lastComposingPrevOut,
      curOut: curOut,
      recentOwnEdit: recent
    )
    let goesOn = knownGoesOn ?? TextNearCursor.wordGoesOn(rawAfter)

    let dec = models.decoder
    syncSpacePickerFallback(dec, left: left, goesOn: goesOn)

    // Post-Backspace recovery chips (keeping contextual/quick emojis accessible!).
    if eager && !deletedRecovery.isEmpty {
      activeAltEntryId = -1
      let withEmojis = applyEmojiSuggestions(
        deletedRecovery,
        left: left,
        extraWord: nil,
        minInsertIndex: deletedRecovery.count,
        goesOn: false
      )
      kv.setSpacePredictions(withEmojis, inlineAltLimit: Int.max, replaceTarget: "")
      return
    }

    guard let dec else {
      models.startLoading { [weak self] in
        self?.onModelsReady()
      }
      if eager, let rc = recentCommit, !rc.replaceItems.isEmpty, curOut.isEmpty {
        activeAltEntryId = rc.historyEntryId
        kv.setSpacePredictions(
          rc.replaceItems,
          inlineAltLimit: rc.inlineAltLimit,
          replaceTarget: rc.committedWord
        )
        return
      }
      if wordDirty && !wordGlided && wordKeysKnown {
        let rawTail = session.isComposing ? TextNearCursor.trailingTapRaw(session.raw) : ""
        let combined = wordKeys.isEmpty ? rawTail : (wordKeys + rawTail)
        if !combined.isEmpty && !goesOn {
          kv.setSpacePredictions(
            composingLatinFirst
              ? []
              : GlideDecoder.fallbackVerbatimLatin(leftBeforeCursor: left, rawMozhiKeys: combined)
          )
          return
        }
      }
      kv.setSpacePredictions([])
      return
    }

    decoderLock.lock()
    syncDecoderWordsLocked(dec)
    decoderLock.unlock()

    // Selected text -> debounced `SelectionLetters` chips.
    let sel = currentSelectedText()
    if !sel.isEmpty {
      if sel != selectedTextSnapshot {
        selectedTextSnapshot = sel
        inOtherLetters = []
        selectionWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
          guard let self, let d = self.models.decoder, !self.selectedTextSnapshot.isEmpty else { return }
          self.inOtherLetters = Self.offerOtherLetters(d, selected: self.selectedTextSnapshot)
          self.keyboardView?.setSpacePredictions(self.inOtherLetters)
        }
        selectionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.selectionRestDelaySeconds, execute: work)
      }
      kv.setSpacePredictions(inOtherLetters)
      return
    }
    forgetSelection()

    // Buffer-wide tap-any-word alternate lookup & English spell correction at cursor.
    if showCursorAlternates && curOut.isEmpty {
      let match = !wordHistory.isEmpty
        ? wordHistory.lookup(leftBeforeCursor: left, rightAfterCursor: rawAfter, cursorPos: -1)
        : nil
      if let match {
        var alts = WordCandidateHistory.alternatesFor(match)
        let matchedText = match.entry.text
        if eager
          && TextNearCursor.isAsciiLetters(matchedText)
          && matchedText.utf16.count >= 3
          && !dec.englishEngine().isKnownSpelling(matchedText)
        {
          let corrs = dec.englishEngine().correctSpelling(
            Self.asciiLowercased(matchedText),
            rawKeys: matchedText,
            tapX: nil,
            tapY: nil,
            tapCount: 0,
            maxResults: 3
          )
          for corr in corrs {
            let cw = corr.word
            if cw.caseInsensitiveCompare(matchedText) != .orderedSame && !alts.contains(cw) {
              alts.append(cw)
            }
          }
        }
        RecentWord.promoteFirstAsciiLatinStrings(&alts, committedWord: matchedText)
        if !alts.isEmpty {
          activeAltEntryId = match.entry.id
          let lim = min(GlideDecoder.maxSpacePredictions, alts.count)
          var altPreds: [SpacePrediction] = []
          altPreds.reserveCapacity(lim + 8)
          for i in 0..<lim {
            let alt = alts[i]
            altPreds.append(
              SpacePrediction(
                text: alt,
                deleteLeft: match.deleteLeft,
                deleteRight: match.deleteRight,
                attach: true,
                replaceWord: true,
                isAlternate: true,
                display: alt,
                score: 100 + i
              )
            )
          }
          if match.deleteRight == 0 && !goesOn {
            RecentWord.appendUniquePredictions(
              into: &altPreds,
              extra: dec.predictNextList(
                left,
                wordGoesOn: false,
                maxResults: GlideDecoder.maxSpacePredictions,
                eagerAutofill: eager
              )
            )
          }
          kv.setSpacePredictions(altPreds, inlineAltLimit: Int.max, replaceTarget: matchedText)
          return
        }
      } else if eager && isTransliterating() && !fieldProfile.shouldBypassTransliteration {
        let spellAlts = dec.suggestEnglishWordAtCursor(left: left, after: rawAfter, maxResults: 4)
        if !spellAlts.isEmpty {
          activeAltEntryId = -1
          kv.setSpacePredictions(spellAlts, inlineAltLimit: Int.max, replaceTarget: "")
          return
        }
      }
      activeAltEntryId = -1
    }

    // Two-zone Replace | Continue / Next after a recent commit (+ optional `ScriptFlip` & drill-down).
    if eager,
       let rc = recentCommit,
       !rc.replaceItems.isEmpty,
       curOut.isEmpty,
       !goesOn,
       Self.utf16EndsWith(left, rc.expectedTrailing)
    {
      var combined: [SpacePrediction] = []
      combined.reserveCapacity(rc.replaceItems.count + GlideDecoder.maxSpacePredictions)
      let flip = scriptFlipFor(dec, left: left)
      if let flip {
        combined.append(flip)
      }
      combined.append(contentsOf: rc.replaceItems)
      if !pendingDrillDownItems.isEmpty && left == pendingDrillDownLeft {
        RecentWord.appendUniquePredictions(into: &combined, extra: pendingDrillDownItems)
      }
      RecentWord.appendUniquePredictions(
        into: &combined,
        extra: dec.predictNextList(
          left,
          wordGoesOn: false,
          maxResults: GlideDecoder.maxSpacePredictions,
          eagerAutofill: true
        )
      )
      let inlineLim = rc.inlineAltLimit + (flip != nil ? 1 : 0)
      combined = applyEmojiSuggestions(
        combined,
        left: left,
        extraWord: rc.committedWord,
        minInsertIndex: max(inlineLim, 2),
        goesOn: false
      )
      activeAltEntryId = rc.historyEntryId
      kv.setSpacePredictions(combined, inlineAltLimit: inlineLim, replaceTarget: rc.committedWord)
      return
    }
    activeAltEntryId = -1

    // Prefix drill-down items kept live after tapping a folded `▸` prefix chip.
    if !pendingDrillDownItems.isEmpty && !goesOn && left == pendingDrillDownLeft {
      var combined = pendingDrillDownItems
      RecentWord.appendUniquePredictions(
        into: &combined,
        extra: dec.predictNextList(
          left,
          wordGoesOn: false,
          maxResults: GlideDecoder.maxSpacePredictions,
          eagerAutofill: eager
        )
      )
      kv.setSpacePredictions(combined)
      return
    }
    pendingDrillDownLeft = ""
    pendingDrillDownItems = []

    // Active tap typing vs. next-word / suffix prediction.
    var preds: [SpacePrediction]
    var fromTap = false
    var formKeys: String?
    var formMozhi: String?
    var formDisplayLen = 0

    if wordDirty && !wordGlided && wordKeysKnown {
      let fullRaw = session.isComposing ? session.raw : ""
      let rawTail = TextNearCursor.trailingTapRaw(fullRaw)
      let rawTrimmed = rawTail.utf16.count != fullRaw.utf16.count

      if composingLatinFirst && session.isComposing {
        let curMl = session.output
        if !latinEditPrefix.isEmpty || latinEditHasSuffix {
          fromTap = true
          if !latinEditHasSuffix && !latinEditPrefix.isEmpty {
            preds = dec.suggestForLatinEdit(
              wholeWord: latinEditPrefix + fullRaw,
              typedRaw: fullRaw,
              typedMl: curMl,
              maxResults: GlideDecoder.maxSpacePredictions
            )
          } else if !curMl.isEmpty && curMl != fullRaw && !fullRaw.isEmpty {
            preds = [
              SpacePrediction(
                text: curMl,
                deleteLeft: fullRaw.utf16.count,
                attach: true,
                replaceWord: true,
                display: "+" + curMl,
                score: 196
              )
            ]
          } else {
            preds = []
          }
        } else if wordKeys.isEmpty && !rawTail.isEmpty {
          fromTap = true
          let beforeWord = Self.utf16EndsWith(left, curOut)
            ? Self.utf16DropLast(left, count: curOut.utf16.count)
            : left
          if !rawTrimmed
            && !goesOn
            && (TextNearCursor.isAsciiLetters(fullRaw) || WordShape.isHyphenated(fullRaw))
            && !TextNearCursor.containsEmoji(displayedOutput)
            && composingStartCtx.isEmpty
            && session.contextPrefix.isEmpty
            && !curOut.isEmpty
            && Self.utf16EndsWith(left, curOut)
            && formChoiceActive()
          {
            formKeys = fullRaw
            formMozhi = curMl
            formDisplayLen = curOut.utf16.count
          }
          let mlPreds = dec.suggestForTap(
            leftBeforeCursor: beforeWord + curMl,
            rawMozhiKeys: rawTail,
            tapX: rawTrimmed ? nil : wordTapX,
            tapY: rawTrimmed ? nil : wordTapY,
            tapCount: rawTrimmed ? 0 : min(wordTapCount, rawTail.utf16.count),
            wordGoesOn: goesOn,
            maxResults: GlideDecoder.maxSpacePredictions,
            eagerAutofill: eager
          )
          preds = dec.remapForLatinComposing(
            mlPreds,
            raw: fullRaw,
            curMl: curMl,
            tapX: rawTrimmed ? nil : wordTapX,
            tapY: rawTrimmed ? nil : wordTapY,
            tapCount: rawTrimmed ? 0 : min(wordTapCount, fullRaw.utf16.count),
            maxResults: GlideDecoder.maxSpacePredictions
          )
        } else {
          preds = dec.predictNextList(
            left,
            wordGoesOn: goesOn,
            maxResults: GlideDecoder.maxSpacePredictions,
            eagerAutofill: eager
          )
        }
      } else if !composingLatinFirst
        && !composingFormPreview.isEmpty
        && session.isComposing
        && wordKeys.isEmpty
        && !rawTail.isEmpty
        && session.raw == composingFormPreviewKeys
      {
        fromTap = true
        let curMl = session.output
        let beforeWord = Self.utf16EndsWith(left, curOut)
          ? Self.utf16DropLast(left, count: curOut.utf16.count)
          : left
        if !rawTrimmed
          && !goesOn
          && (TextNearCursor.isAsciiLetters(fullRaw) || WordShape.isHyphenated(fullRaw))
          && !TextNearCursor.containsEmoji(displayedOutput)
          && composingStartCtx.isEmpty
          && latinEditPrefix.isEmpty
          && !latinEditHasSuffix
          && session.contextPrefix.isEmpty
          && !curOut.isEmpty
          && Self.utf16EndsWith(left, curOut)
          && (formChoiceActive() || typingPriority != .auto)
        {
          formKeys = fullRaw
          formMozhi = curMl
          formDisplayLen = curOut.utf16.count
        }
        let mlPreds = dec.suggestForTap(
          leftBeforeCursor: beforeWord + curMl,
          rawMozhiKeys: rawTail,
          tapX: rawTrimmed ? nil : wordTapX,
          tapY: rawTrimmed ? nil : wordTapY,
          tapCount: rawTrimmed ? 0 : min(wordTapCount, rawTail.utf16.count),
          wordGoesOn: goesOn,
          maxResults: GlideDecoder.maxSpacePredictions,
          eagerAutofill: eager
        )
        preds = Self.remapPredictionsForComposingPreview(
          mlPreds,
          fromLen: curMl.utf16.count,
          toLen: curOut.utf16.count
        )
        RecentWord.appendUniquePredictions(
          into: &preds,
          extra: dec.predictNextList(
            left,
            wordGoesOn: goesOn,
            maxResults: GlideDecoder.maxSpacePredictions,
            eagerAutofill: eager
          )
        )
      } else if wordKeys.isEmpty && !rawTail.isEmpty {
        fromTap = true
        if !rawTrimmed
          && !goesOn
          && (TextNearCursor.isAsciiLetters(fullRaw) || WordShape.isHyphenated(fullRaw))
          && !TextNearCursor.containsEmoji(displayedOutput)
          && composingStartCtx.isEmpty
          && latinEditPrefix.isEmpty
          && !latinEditHasSuffix
          && session.contextPrefix.isEmpty
          && !curOut.isEmpty
          && Self.utf16EndsWith(left, curOut)
          && (formChoiceActive() || typingPriority != .auto)
        {
          formKeys = fullRaw
          formMozhi = session.output
          formDisplayLen = curOut.utf16.count
        }
        preds = dec.suggestForTap(
          leftBeforeCursor: left,
          rawMozhiKeys: rawTail,
          tapX: rawTrimmed ? nil : wordTapX,
          tapY: rawTrimmed ? nil : wordTapY,
          tapCount: rawTrimmed ? 0 : min(wordTapCount, rawTail.utf16.count),
          wordGoesOn: goesOn,
          maxResults: GlideDecoder.maxSpacePredictions,
          eagerAutofill: eager
        )
      } else if !wordKeys.isEmpty || !rawTail.isEmpty {
        fromTap = true
        let combined = wordKeys + rawTail
        preds = dec.suggestForTap(
          leftBeforeCursor: left,
          rawMozhiKeys: combined,
          tapX: nil,
          tapY: nil,
          tapCount: 0,
          wordGoesOn: goesOn,
          maxResults: GlideDecoder.maxSpacePredictions,
          eagerAutofill: eager
        )
        if !wordKeys.isEmpty
          && !rawTrimmed
          && !goesOn
          && !composingLatinFirst
          && !TextNearCursor.containsEmoji(displayedOutput)
          && latinEditPrefix.isEmpty
          && !latinEditHasSuffix
          && TextNearCursor.isAsciiLetters(combined)
          && (formChoiceActive() || typingPriority != .auto)
        {
          let splitMozhi = Self.resolveSplitFormMozhi(
            left: left,
            combinedKeys: combined,
            transliterated: session.engine.transliterateWord(combined)
          )
          if let splitMozhi {
            formKeys = combined
            formMozhi = splitMozhi
            formDisplayLen = splitMozhi.utf16.count
          }
        }
      } else {
        preds = dec.predictNextList(
          left,
          wordGoesOn: goesOn,
          maxResults: GlideDecoder.maxSpacePredictions,
          eagerAutofill: eager
        )
      }
    } else {
      preds = dec.predictNextList(
        left,
        wordGoesOn: goesOn,
        maxResults: GlideDecoder.maxSpacePredictions,
        eagerAutofill: eager
      )
    }

    var spaceChoice: String?
    if let fk = formKeys {
      let curMlForForm = formMozhi ?? (session.isComposing ? session.output : curOut)
      let dispLen = formDisplayLen > 0 ? formDisplayLen : curOut.utf16.count
      let beforeWord = Self.utf16DropLast(left, count: min(dispLen, left.utf16.count))
      let choice = formChoiceFor(dec, keys: fk, mozhi: curMlForForm, before: beforeWord)
      pendingForm = choice
      pendingFormKeys = fk
      pendingFormMozhi = curMlForForm

      if let choice {
        let explicit = typingPriority != .auto && !choice.others.isEmpty
        let spaceChanges =
          composingLatinFirst ? (choice.text != curOut) : (choice.form != FormChooser.mozhi)
        preds = TapBar.withReadings(
          preds,
          choice: choice,
          mozhiLen: dispLen,
          explicitPriority: (explicit || (composingLatinFirst && spaceChanges)) && !composingLatinStrict
        )
        if formChoiceActive()
          && !(composingLatinFirst && composingLatinStrict)
          && (spaceChanges || explicit)
        {
          spaceChoice = choice.text
        }
        if composingFormPreview.isEmpty
          && wordKeys.isEmpty
          && session.isComposing
          && !goesOn
          && !TextNearCursor.containsEmoji(displayedOutput)
          && composingStartCtx.isEmpty
          && latinEditPrefix.isEmpty
          && !latinEditHasSuffix
          && session.contextPrefix.isEmpty
          && session.raw == fk
          && session.output == curMlForForm
        {
          if let previewTarget = Self.liveMalayalamPreviewFor(
            priority: typingPriority,
            formChoiceEnabled: formChoiceActive(),
            latinFirst: composingLatinFirst,
            choice: choice,
            keys: fk,
            mozhi: curMlForForm
          ), previewTarget != curOut {
            scheduleLiveFormPreviewTimer()
          }
        }
      }

      let tapJoins = dec.joinedTapPredictions(
        beforeWord: beforeWord,
        rawKeys: fk,
        currentDeleteLen: dispLen,
        trailing: "",
        asAlt: false
      )
      if !tapJoins.isEmpty {
        var withJoin: [SpacePrediction] = []
        withJoin.reserveCapacity(preds.count + tapJoins.count)
        let insertAt = (spaceChoice != nil && !preds.isEmpty) ? 1 : 0
        for i in 0..<insertAt {
          withJoin.append(preds[i])
        }
        for j in tapJoins {
          if !RecentWord.containsDisplay(preds, display: j.display) {
            withJoin.append(j)
          }
        }
        for i in insertAt..<preds.count {
          withJoin.append(preds[i])
        }
        preds = withJoin
      }
    }

    if fromTap && !composingLatinFirst && !fieldProfile.shouldBypassTransliteration {
      let typedMozhi = formMozhi ?? (session.isComposing ? session.output : "")
      let typedDispLen = formDisplayLen > 0 ? formDisplayLen : curOut.utf16.count
      if !typedMozhi.isEmpty, typedDispLen > 0,
        let firstUnit = typedMozhi.utf16.first, MalayalamText.isMalayalamBlock(firstUnit)
      {
        var hasMozhiInLead = false
        for i in 0..<min(3, preds.count) {
          let sp = preds[i]
          if sp.replaceWord && !sp.isAlternate && !sp.isPrefixGroup && sp.text == typedMozhi {
            hasMozhiInLead = true
            break
          }
        }
        if !hasMozhiInLead {
          var withMozhi: [SpacePrediction] = []
          withMozhi.reserveCapacity(preds.count + 1)
          let topSc = preds.isEmpty ? 140 : max(0, preds[0].score - 1)
          withMozhi.append(
            SpacePrediction(
              text: typedMozhi, deleteLeft: typedDispLen, attach: true, replaceWord: true,
              display: typedMozhi, score: topSc
            )
          )
          for sp in preds {
            if sp.replaceWord && !sp.isAlternate && !sp.isPrefixGroup && sp.text == typedMozhi {
              continue
            }
            withMozhi.append(sp)
          }
          preds = withMozhi
        }
      }
    }

    if fromTap && !fieldProfile.shouldBypassTransliteration && !preds.isEmpty {
      let tok = WordCandidateHistory.trailingToken(left)
      if !tok.isEmpty {
        var rep: [String] = []
        for sp in preds {
          if sp.replaceWord && !sp.isAlternate && !sp.text.isEmpty && !rep.contains(sp.text) {
            rep.append(sp.text)
          }
        }
        if !rep.isEmpty {
          lastTapWord = tok
          lastTapWordAlts = rep
        } else {
          lastTapWord = ""
          lastTapWordAlts = []
        }
      }
    }

    if fromTap && !composingLatinFirst && !fieldProfile.shouldBypassTransliteration && preds.count > 3 {
      let latinTarget =
        (pendingForm != nil && !pendingForm!.mozhi.isEmpty && pendingForm!.mozhi == preds[2].text)
        ? 3
        : 2
      preds = GlideDecoder.promoteLatinIntoBarHead(preds, targetIdx: latinTarget)
    }

    let emojiHint = pendingForm?.text ?? formKeys
    let emojiInsertAt = fromTap ? (spaceChoice != nil ? 2 : 3) : 2
    preds = applyEmojiSuggestions(
      preds,
      left: left,
      extraWord: emojiHint,
      minInsertIndex: emojiInsertAt,
      goesOn: goesOn,
      maxEmojis: (fromTap && spaceChoice != nil) ? 1 : 2
    )
    let tapReplaceTarget = fromTap ? WordCandidateHistory.trailingToken(left) : ""
    kv.setSpaceChoice(spaceChoice)
    kv.setSpacePredictions(preds, inlineAltLimit: Int.max, replaceTarget: tapReplaceTarget)
  }

  private func syncSpacePickerFallback(_ dec: GlideDecoder?, left: String, goesOn: Bool) {
    guard let kv = keyboardView else { return }
    let needsSpace = TextNearCursor.hasWordCharEnding(left)
    let canPunct = !goesOn && Self.canAttachPickerPunctuation(left)
    let preferEnglish =
      !fieldProfile.shouldBypassTransliteration
      && dec != nil
      && !left.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && dec?.formAfter(left) == FormChooser.afterLatin
    let starters =
      dec?.commonStarters(preferEnglish: preferEnglish)
      ?? GlideDecoder.commonMalayalamStartersStatic()
    let emojis: [SpacePrediction]
    if fieldProfile.shouldBypassTransliteration || fieldProfile.emojiMode == FieldClassifier.emojiNone {
      emojis = []
    } else {
      let allowPersonal = learnWords && fieldAllowsLearning
      let recents = allowPersonal ? store.emojiRecents(limit: 12) : []
      emojis = EmojiSuggestions.quickBar(recents: recents, maxResults: 12)
    }
    kv.setSpacePickerFallback(
      starters: starters,
      emojis: emojis,
      bufferNeedsSpace: needsSpace,
      canAttachPunct: canPunct
    )
  }

  private func applyEmojiSuggestions(
    _ preds: [SpacePrediction],
    left: String,
    extraWord: String?,
    minInsertIndex: Int,
    goesOn: Bool,
    maxEmojis: Int = 2
  ) -> [SpacePrediction] {
    guard let kv = keyboardView,
          kv.isSuggestionBarEnabled,
          !fieldProfile.shouldBypassTransliteration,
          !goesOn,
          latinEditPrefix.isEmpty,
          !latinEditHasSuffix,
          fieldProfile.emojiMode != FieldClassifier.emojiNone
    else { return preds }

    let allowPersonal = learnWords && fieldAllowsLearning
    let scores = allowPersonal ? store.emojiUsageScores() : [:]
    let contextual = EmojiSuggestions.forContext(
      leftBeforeCursor: left,
      extraWord: extraWord,
      maxResults: maxEmojis,
      userScores: scores
    )
    if !contextual.isEmpty {
      return EmojiSuggestions.insertIntoBar(
        base: preds,
        emojis: contextual,
        minInsertIndex: minInsertIndex
      )
    }
    if preds.isEmpty
      && fieldProfile.emojiMode == FieldClassifier.emojiChat
      && EmojiSuggestions.shouldShowIdleQuickBar(left)
    {
      let recents = allowPersonal ? store.emojiRecents(limit: 12) : []
      return EmojiSuggestions.quickBar(recents: recents, maxResults: 12)
    }
    return preds
  }

  private static func canAttachPickerPunctuation(_ left: String) -> Bool {
    guard let last = left.utf16.last else { return false }
    if last >= 0x0D00 && last <= 0x0D7F { return true }
    guard let scalar = UnicodeScalar(last) else { return false }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
         .decimalNumber:
      return true
    default:
      return false
    }
  }

  private static func resolveKnownLeft(
    readLeft: String, knownLeft: String?, recentOwnEdit: Bool
  ) -> String {
    guard recentOwnEdit, let knownLeft else { return readLeft }
    if !knownLeft.isEmpty {
      let tail = utf16Suffix(knownLeft, count: min(16, knownLeft.utf16.count))
      if utf16EndsWith(readLeft, tail) {
        return readLeft
      }
    }
    return knownLeft
  }

  private static func shouldArmAutoSpace(
    _ dec: GlideDecoder?, text: String, allowUnlistedMultiAkshara: Bool
  ) -> Bool {
    if let dec {
      return dec.isCompleteWordForAutoSpace(
        text,
        allowUnlistedMultiAkshara: allowUnlistedMultiAkshara
      )
    }
    guard !text.isEmpty else { return false }
    var units = Array(text.utf16)
    while let last = units.last, last == 0x200C || last == 0x200D {
      units.removeLast()
    }
    guard let last = units.last else { return false }
    let lastStr = String(decoding: [last], as: UTF16.self)
    if MalayalamText.isJavaWhitespace(last) || TextNearCursor.startsWithClosingPunct(lastStr) {
      return false
    }
    if MalayalamText.isMalayalamBlock(last) {
      let trimmed = String(decoding: units, as: UTF16.self)
      let tok = WordCandidateHistory.trailingToken(trimmed)
      return allowUnlistedMultiAkshara && GlideDecoder.countMalayalamAksharas(tok) >= 2
    }
    return WordCandidateHistory.isWordChar(last)
  }

  private static func fallbackShouldInsertSpaceBeforeHandwriting(
    left: String, text: String
  ) -> Bool {
    guard TextNearCursor.hasWordCharEnding(left),
          let first = text.utf16.first
    else { return false }
    if TextNearCursor.isMalayalamCombiningSign(first)
      || TextNearCursor.startsWithClosingPunct(text)
    {
      return false
    }
    let prevTok = WordCandidateHistory.trailingToken(left)
    if prevTok.isEmpty { return true }
    return GlideDecoder.countMalayalamAksharas(prevTok) >= 2
      && GlideDecoder.countMalayalamAksharas(text) >= 2
  }

  // MARK: - PhantomHint Idle Scheduling (17 iOS Lessons, 6s / 4s / 3s Pairs of 2)

  private func phantomUnavailableMask() -> Int {
    var mask = PhantomHint.iosUnavailableMask
    if !settings.suggestionBar {
      mask |=
        (1 << PhantomHint.pullSuggest)
        | (1 << PhantomHint.undoEdit)
        | (1 << PhantomHint.swapScript)
    }
    return mask
  }

  private func cancelPhantomIdleTimer() {
    phantomIdleWork?.cancel()
    phantomIdleWork = nil
  }

  private func cancelPhantomHint() {
    cancelPhantomIdleTimer()
    hintPlayingId = PhantomHint.none
    keyboardView?.clearPhantomHint()
  }

  private func schedulePhantomIdle() {
    cancelPhantomIdleTimer()
    guard isViewVisible,
          showTips,
          isTransliterating(),
          !fieldProfile.shouldBypassTransliteration,
          let kv = keyboardView,
          !kv.isPhantomHintShown,
          !bkspSwipeActive,
          !tunerPreviewActive,
          !session.isComposing
    else { return }

    let unavailable = phantomUnavailableMask()
    guard store.phantomHints.canScheduleMoreInIdlePause(
      showTips: showTips,
      unavailableMask: unavailable
    ) else { return }

    let delaySec = Double(store.phantomHints.nextIdleDelayMs(unavailableMask: unavailable)) / 1000.0
    let work = DispatchWorkItem { [weak self] in
      self?.maybeShowPhantomHint()
    }
    phantomIdleWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delaySec, execute: work)
  }

  private func maybeShowPhantomHint() {
    phantomIdleWork = nil
    guard isViewVisible,
          showTips,
          isTransliterating(),
          !fieldProfile.shouldBypassTransliteration,
          let kv = keyboardView,
          kv.isAlphaPage,
          !kv.isSettingsOpen,
          !kv.isHandwritingActive,
          !kv.isPhantomHintShown,
          !bkspSwipeActive,
          !tunerPreviewActive,
          !session.isComposing
    else { return }

    let emptyBox =
      PhantomHint.isVisuallyBlank(textDocumentProxy.documentContextBeforeInput)
      && PhantomHint.isVisuallyBlank(textDocumentProxy.documentContextAfterInput)
    let unavailable = phantomUnavailableMask()
    let id = store.phantomHints.pickForIdle(
      showTips: showTips,
      emptyBox: emptyBox,
      unavailableMask: unavailable
    )
    guard id != PhantomHint.none else { return }
    let turn = store.phantomHints.shownCount(id)
    kv.showPhantomHint(id, turn: turn, onPreview: false)
    if kv.isPhantomHintShown {
      hintPlayingId = id
      hintPlayStartTime = CACurrentMediaTime()
      store.phantomHints.markShown(id)
      store.syncPhantomHintsIfDirty()
    }
  }

  private func noteMixing(_ text: String) {
    let tail = Self.utf16Suffix(text, count: min(60, text.utf16.count))
    if PhantomHint.isMixed(tail) {
      store.phantomHints.markUsed(PhantomHint.mix)
      store.syncPhantomHintsIfDirty()
    }
  }

  // MARK: - LookAhead Synchronization Helpers

  private func currentLookAheadStops() -> Int {
    lookAheadStateLock.lock()
    defer { lookAheadStateLock.unlock() }
    return lookAheadStops
  }

  private func stopLookingAhead() {
    lookAheadStateLock.lock()
    lookAheadStops += 1
    lookAheadStateLock.unlock()

    guard let dec = models.decoder else { return }
    dec.interrupted = true
    decoderLock.lock()
    dec.interrupted = false
    decoderLock.unlock()
  }

  private func textBeforeGlideLocked(_ dec: GlideDecoder) -> String {
    var left = currentBeforeInput()
    if !currentSelectedText().isEmpty {
      left += " "
    }
    let ctx = bilingualContext(dec, before: left, ontoNumber: false)
    dec.setEnglishLean(app16: ctx.appLatin, owner16: ctx.ownerLatin)
    return left
  }

  private func onceTappedWordEnds(_ left: String) -> String? {
    guard let pendingForm,
          session.isComposing,
          wordKeys.isEmpty,
          session.raw == pendingFormKeys
    else { return nil }
    let shown = activeComposingDisplay()
    guard pendingForm.text != shown, Self.utf16EndsWith(left, shown) else { return nil }
    return Self.utf16DropLast(left, count: shown.utf16.count) + pendingForm.text
  }

  private static func endsTappedWord(
    _ dec: GlideDecoder, left: String, goingOn: GlideDecoder.Result, after: GlideDecoder.Result
  ) -> Bool {
    if after.preferJoin, let first = after.join.first, FormChooser.isLatin(first.text) {
      return true
    }
    guard goingOn.preferJoin, !goingOn.join.isEmpty else { return true }
    let words = wordsOf(goingOn, left: left)
    guard let first = words.first else { return true }
    return !dec.isKnownMalayalamWordForFusion(first)
  }

  private static func wordsOf(_ found: GlideDecoder.Result, left: String) -> [String] {
    let joins = found.space.isEmpty || (found.preferJoin && !found.join.isEmpty)
    let list = joins ? found.join : found.space
    let before = joins ? WordCandidateHistory.trailingToken(left) : ""
    let beforeLen = before.utf16.count
    var words: [String] = []
    words.reserveCapacity(lookAheadWords)
    for c in list {
      if words.count >= lookAheadWords { break }
      let kept = c.deleteLeft <= beforeLen ? utf16DropLast(before, count: c.deleteLeft) : ""
      let combined = kept + c.text
      if !words.contains(combined) {
        words.append(combined)
      }
    }
    return words
  }

  // MARK: - KeyboardViewDelegate: Tap, Direct, Space, Backspace, Enter, Globe, Cursor

  func keyboardDidTapText(_ text: String) {
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    undoStack.clearProminence()
    clearCursorAlternates()
    keyboardView?.clearAutoGlideUndo()
    let hadPendingSpace = pendingSpaceBeforeTap
    forgetGlide()
    guard !text.isEmpty else { return }
    if keyboardView?.shiftState == .once,
       text.utf16.count == 1,
       let u = text.utf16.first,
       u >= 65 && u <= 90
    {
      store.phantomHints.recordShiftLetterTap()
    }
    cancelLiveFormPreviewTimer()

    if isTransliterating() && !TextNearCursor.containsWhitespace(text) {
      let prevEditAge = CACurrentMediaTime() - lastEditTime
      noteEdit()
      let wordKey = TextNearCursor.isWordKeyText(text)

      // Check deferred auto-space before the first letter/digit of a new word after a pick.
      var insertLeadingSpace = false
      var leadingSpaceBefore = ""
      if hadPendingSpace && !session.isComposing && TextNearCursor.startsWithAutoSpaceTrigger(text) {
        let sel = currentSelectedText()
        let beforeCtx = currentBeforeInput()
        let after1 = currentAfterInput()
        if TextNearCursor.shouldInsertDeferredSpace(
          text: text, before: beforeCtx, selected: sel, after: after1
        ) {
          insertLeadingSpace = true
          leadingSpaceBefore = beforeCtx
          flushPendingTouch()
          endWord()
        }
      }

      if !wordKey {
        let relKey = session.engine.relatedKey
        let relatedCycle =
          session.isComposing
          && !relKey.isEmpty
          && text == relKey
          && !session.getRelatedEmojis().isEmpty
        let standalone =
          !TextNearCursor.keepsComposingOpen(session.raw)
          && !TextNearCursor.startsMozhiPunctuation(text)
          && !relatedCycle
        if standalone && !insertLeadingSpace
          && endTappedWordWithForm(trailing: text, wordEnds: false, prevEditAge: prevEditAge)
        {
          hasLastTapNorm = false
          return
        }
        if !insertLeadingSpace {
          flushPendingTouch()
          endWord()
        }
        if standalone {
          hasLastTapNorm = false
          commitComposing()
          let toCommit = insertLeadingSpace ? (" " + text) : text
          lastEditTime = CACurrentMediaTime()
          textDocumentProxy.insertText(toCommit)
          lastEditTime = CACurrentMediaTime()
          let knownLeft = insertLeadingSpace ? (leadingSpaceBefore + toCommit) : nil
          snapshotOwnContext(knownBefore: knownLeft)
          pushUndo(removed: "", inserted: toCommit, prominent: false)
          syncKeyboardState()
          refreshSpacePrediction(knownLeft: knownLeft)
          return
        }
      }

      if insertLeadingSpace {
        composingStartCtx = ""
        initLatinFirstForNewWord(dec: models.decoder, beforeWord: leadingSpaceBefore + " ", text: text)
        session.append(text)
        let disp = activeComposingDisplay()
        lastComposingPrevOut = ""
        lastEditTime = CACurrentMediaTime()
        textDocumentProxy.insertText(" " + disp)
        lastEditTime = CACurrentMediaTime()
        displayedOutput = disp
        snapshotOwnContext(knownBefore: leadingSpaceBefore + " " + disp)
        pushUndo(removed: "", inserted: " ", prominent: false)
        recordWordTapCoords(text)
        wordDirty = true
        syncKeyboardState()
        refreshSpacePrediction(knownLeft: leadingSpaceBefore + " " + disp)
        return
      }

      if !session.isComposing {
        let selected = currentSelectedText()
        let beforeFull = currentBeforeInput()
        let before24 = Self.utf16Suffix(beforeFull, count: min(24, beforeFull.utf16.count))
        let after1 = currentAfterInput()
        let ctx = TextNearCursor.extractTrailingMalayalamContext(before24)
        let trailingLat = ctx.isEmpty ? FieldClassifier.trailingAsciiLatin(before24) : ""
        let afterAscii: Bool = {
          guard ctx.isEmpty, let first = after1.utf16.first else { return false }
          return Self.isAsciiLetter(first)
        }()

        if !selected.isEmpty {
          if wordKey {
            resetWord()
            if !trailingLat.isEmpty || afterAscii {
              if typingPriority == .auto && TextNearCursor.isAsciiLetters(text) {
                composingLatinFirst = true
                composingLatinStrict = true
              }
              latinEditPrefix = trailingLat
              latinEditHasSuffix = afterAscii
            } else if TextNearCursor.endsWithWordLetterOrDigit(before24)
              && !TextNearCursor.endsWithAsciiDigit(before24)
            {
              wordKeysKnown = false
            } else if !TextNearCursor.endsWithAsciiDigit(before24) {
              initLatinFirstForNewWord(dec: models.decoder, beforeWord: beforeFull, text: text)
            }
          }
        } else {
          let afterLatinApos = ctx.isEmpty && EnglishEngine.endsWithLatinApostrophe(before24)
          if wordKey && (!trailingLat.isEmpty || afterAscii || afterLatinApos) {
            // Mid-word English edit (e.g. `th| house -> that| house`, `la|er -> later`, `don'|t`).
            resetWord()
            if typingPriority == .auto && TextNearCursor.isAsciiLetters(text) {
              composingLatinFirst = true
              composingLatinStrict = true
            }
            latinEditPrefix = trailingLat
            latinEditHasSuffix = afterAscii
          } else if wordKey
            && ctx.isEmpty
            && (!TextNearCursor.endsWithWordLetterOrDigit(before24)
              || TextNearCursor.endsWithAsciiDigit(before24))
          {
            resetWord()
            if !TextNearCursor.endsWithAsciiDigit(before24) {
              initLatinFirstForNewWord(dec: models.decoder, beforeWord: beforeFull, text: text)
            }
          } else if wordKey
            && !wordDirty
            && (!ctx.isEmpty
              || (TextNearCursor.endsWithWordLetterOrDigit(before24)
                && !TextNearCursor.endsWithAsciiDigit(before24)))
          {
            clearLatinComposing()
            wordKeysKnown = false
          }

          if !ctx.isEmpty && MozhiSession.interactsWithContext(engine: session.engine, ctx: ctx, text: text) {
            composingStartCtx = ctx
            let out = session.startWithContext(ctx, text: text)
            lastComposingPrevOut = ctx
            displayedOutput = ctx
            replaceDisplayed(ctx, with: out)
            if wordKey {
              recordWordTapCoords(text)
            } else {
              hasLastTapNorm = false
            }
            wordDirty = wordDirty || wordKey
            syncKeyboardState()
            let knownLeft = Self.utf16DropLast(beforeFull, count: ctx.utf16.count) + out
            refreshSpacePrediction(knownLeft: knownLeft)
            return
          }
        }
      }

      let wasComposing = session.isComposing
      if !wasComposing {
        composingStartCtx = ""
      }
      let prevOut = wasComposing ? activeComposingDisplay() : ""
      let outMl = session.append(text)
      clearLiveFormPreview()

      if composingLatinFirst {
        let raw = session.raw
        let isLatinEdit = !latinEditPrefix.isEmpty || latinEditHasSuffix
        let hyphenOpen =
          raw.utf16.count >= 2
          && raw.hasSuffix("-")
          && TextNearCursor.isAsciiLetters(Self.utf16DropLast(raw, count: 1))
        if TextNearCursor.containsEmoji(outMl)
          || (!TextNearCursor.isAsciiLetters(raw) && !WordShape.isHyphenated(raw) && !hyphenOpen)
        {
          composingLatinFirst = false
        } else if !isLatinEdit && FieldClassifier.hasExplicitMozhiCapital(raw) {
          composingLatinFirst = false
        } else if !composingLatinStrict
          && !isLatinEdit
          && models.decoder?.shouldAutoFlipLatinToMalayalam(rawKeys: raw, mozhiOut: outMl) == true
        {
          composingLatinFirst = false
        }
      }

      let out = activeComposingDisplay()
      lastComposingPrevOut = prevOut
      replaceDisplayed(prevOut, with: out)
      if wordKey {
        recordWordTapCoords(text)
      } else {
        hasLastTapNorm = false
      }
      wordDirty = wordDirty || wordKey
      syncKeyboardState()
      refreshSpacePrediction()
      return
    }

    // Bypass field or whitespace text.
    var toCommit = text
    if hadPendingSpace && TextNearCursor.startsWithAutoSpaceTrigger(text) {
      if TextNearCursor.shouldInsertDeferredSpace(
        text: text,
        before: currentBeforeInput(),
        selected: currentSelectedText(),
        after: currentAfterInput()
      ) {
        toCommit = " " + text
      }
    }
    hasLastTapNorm = false
    flushPendingTouch()
    commitComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(toCommit)
    lastEditTime = CACurrentMediaTime()
    snapshotOwnContext()
    pushUndo(removed: "", inserted: toCommit, prominent: false)
    syncKeyboardState()
    refreshSpacePrediction()
  }

  func keyboardDidInsertDirect(_ text: String) {
    insertDirectCore(text, suppressUndo: false)
  }

  private func insertDirectCore(_ rawText: String, suppressUndo: Bool) {
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    clearCursorAlternates()
    keyboardView?.clearAutoGlideUndo()
    flushPendingTouch()
    let hadPendingSpace = pendingSpaceBeforeTap
    forgetGlide()
    guard !rawText.isEmpty else { return }
    cancelLiveFormPreviewTimer()

    let attachSign = rawText.utf16.first.map(TextNearCursor.isMalayalamCombiningSign) ?? false
    let prevEditAge = CACurrentMediaTime() - lastEditTime
    noteEdit()

    var wordText = true
    for unit in rawText.utf16 {
      if !GlidePersonal.isGlideChar(unit) {
        wordText = false
        break
      }
    }

    let baseBefore = currentBeforeInput()
    var insertLeadingSpace = false
    if hadPendingSpace
      && !attachSign
      && !suppressUndo
      && !session.isComposing
      && TextNearCursor.shouldInsertDeferredSpace(
        text: rawText,
        before: baseBefore,
        selected: currentSelectedText(),
        after: currentAfterInput()
      )
    {
      insertLeadingSpace = true
      endWord()
    }

    if wordText {
      wordKeysKnown = false
      wordDirty = true
    } else if !attachSign
      && !insertLeadingSpace
      && !suppressUndo
      && TextNearCursor.endsWordOnDirectInsert(rawText)
      && endTappedWordWithForm(trailing: rawText, wordEnds: false, prevEditAge: prevEditAge)
    {
      lastInsertDirectRemoved = ""
      return
    } else if !insertLeadingSpace {
      endWord()
    }

    let text = insertLeadingSpace ? (" " + rawText) : rawText
    var delVirama = false
    let baseDisplayed = session.isComposing ? activeComposingDisplay() : ""
    let reconciledBase = TextNearCursor.reconcileLeftWithComposing(
      left: baseBefore,
      prevOut: lastComposingPrevOut,
      curOut: baseDisplayed,
      recentOwnEdit: prevEditAge <= Self.ownEditSeconds
    )

    if session.isComposing {
      let base = activeComposingDisplay()
      commitComposing()
      if attachSign && TextNearCursor.endsWithConsonantVirama(base) {
        delVirama = true
      }
    } else if attachSign && TextNearCursor.endsWithConsonantVirama(baseBefore) {
      delVirama = true
    }

    lastEditTime = CACurrentMediaTime()
    if delVirama {
      deleteSuffix("\u{0D4D}", expectedPrefixBefore: nil)
    }
    textDocumentProxy.insertText(text)
    lastEditTime = CACurrentMediaTime()

    let knownLeft =
      (delVirama && !reconciledBase.isEmpty
        ? Self.utf16DropLast(reconciledBase, count: 1)
        : reconciledBase) + text
    snapshotOwnContext(knownBefore: knownLeft)
    lastInsertDirectRemoved = delVirama ? "\u{0D4D}" : ""
    if !suppressUndo && !suppressInsertDirectUndo {
      pushUndo(
        removed: lastInsertDirectRemoved,
        inserted: text,
        prominent: text.utf16.count > 1
      )
    }
    syncKeyboardState()
    refreshSpacePrediction(knownLeft: knownLeft)
  }

  func keyboardDidTapSpace() {
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    clearCursorAlternates()
    keyboardView?.clearAutoGlideUndo()
    flushPendingTouch()
    forgetGlide()

    let now = CACurrentMediaTime()
    let prevEditAge = now - lastEditTime
    let prevSpaceAge = lastPlainSpaceTime > 0 ? (now - lastPlainSpaceTime) : .greatestFiniteMagnitude
    let canDoubleSpace =
      doubleSpacePeriod
      && !fieldProfile.shouldBypassTransliteration
      && prevSpaceAge >= 0
      && prevSpaceAge <= Self.doubleSpacePeriodSeconds
      && !session.isComposing
      && wordKeys.isEmpty

    noteEdit()
    let cachedSpaceBefore = currentBeforeInput()
    if canDoubleSpace {
      let units = Array(cachedSpaceBefore.utf16)
      if units.count >= 2
        && units[units.count - 1] == 0x0020
        && TextNearCursor.isDoubleSpacePeriodAnchor(units[units.count - 2])
      {
        replaceRange(deleteLeftUtf16: 1, insert: ". ")
        recentCommit = nil
        pushUndo(removed: " ", inserted: ". ", prominent: true)
        syncKeyboardState()
        refreshSpacePrediction(knownLeft: Self.utf16DropLast(cachedSpaceBefore, count: 1) + ". ")
        return
      }
    }

    if endTappedWordWithForm(trailing: " ", wordEnds: true, prevEditAge: prevEditAge) {
      lastPlainSpaceTime = CACurrentMediaTime()
      return
    }

    endWord()
    let baseDisplayed = session.isComposing ? activeComposingDisplay() : ""
    let knownLeft: String
    if session.isComposing {
      let reconciled = TextNearCursor.reconcileLeftWithComposing(
        left: cachedSpaceBefore,
        prevOut: lastComposingPrevOut,
        curOut: baseDisplayed,
        recentOwnEdit: prevEditAge <= Self.ownEditSeconds
      )
      commitComposing()
      knownLeft = reconciled + " "
    } else {
      knownLeft = cachedSpaceBefore + " "
    }

    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(" ")
    lastEditTime = CACurrentMediaTime()
    snapshotOwnContext(knownBefore: knownLeft)
    pushUndo(removed: "", inserted: " ", prominent: false)
    lastPlainSpaceTime = CACurrentMediaTime()
    syncKeyboardState()
    refreshSpacePrediction(knownLeft: knownLeft)
  }

  func keyboardDidTapBackspace() {
    cancelPhantomHint()
    clearCursorAlternates()
    dropPendingTouch()

    let barSingleChar = (keyboardView?.isSuggestionBarEnabled ?? false) && isTransliterating()
    if !lastGlidedText.isEmpty && barSingleChar {
      // With the Suggest bar enabled, tapping Backspace deletes 1 character so users can tweak the
      // ending; swipe-left on Backspace deletes whole words.
      pendingChunkLeft = ""
      pendingChunkText = ""
      pendingSpaceWord = ""
      pendingSpacePrevWord = ""
      forgetGlide()
    } else if !lastGlidedText.isEmpty {
      // Suggest bar disabled: one Backspace undoes the whole glide/handwriting commit and reopens
      // the candidate picker if it was auto-accepted.
      pendingChunkLeft = ""
      pendingChunkText = ""
      pendingSpaceWord = ""
      pendingSpacePrevWord = ""
      let expected = lastGlidedText
      let restore = lastGlideRestore
      let reopenGlide = keyboardView?.lastAutoGlideResult
      let reopenGlideSnap = keyboardView?.lastAutoGlideStrokeSnapshot
      let reopenGlideAttach = keyboardView?.lastAutoGlideAttachMode ?? false
      let reopenGlideAltHw = keyboardView?.lastAutoGlideAltHw
      let reopenGlideStroke0 = keyboardView?.lastAutoGlideStroke0
      let reopenHw = keyboardView?.lastAutoHwResult
      let reopenHwAltGlide = keyboardView?.lastAutoHwAltGlide
      let reopenHwAltAttach = keyboardView?.lastAutoHwAltGlideAttach ?? false
      let reopenHwStroke0 = keyboardView?.lastAutoHwStroke0
      forgetGlide()

      let curBefore = currentBeforeInput()
      if curBefore.isEmpty || Self.utf16EndsWith(curBefore, expected) {
        noteEdit()
        store.phantomHints.recordErasedMalayalamWord(expected, nowMs: Self.uptimeMs())
        store.phantomHints.resetBackspaceRun()
        phantomErasingWord = ""
        if wordKeys.utf16.count > undoKeysLen {
          wordKeys = Self.utf16Prefix(wordKeys, count: undoKeysLen)
        }
        wordKeysKnown = undoKeysKnown
        wordGlided = undoGlided
        wordDirty = undoDirty

        replaceRange(
          deleteLeftUtf16: expected.utf16.count,
          insert: restore,
          knownBefore: curBefore.isEmpty ? expected : curBefore
        )
        pushUndo(removed: expected, inserted: restore, prominent: true)
        keyboardView?.clearAutoGlideUndo()
        if let reopenGlide {
          keyboardView?.openGlidePicker(
            reopenGlide,
            attachMode: reopenGlideAttach,
            stroke0: reopenGlideStroke0,
            altHw: reopenGlideAltHw,
            snapshot: reopenGlideSnap
          )
        } else if let reopenHw {
          keyboardView?.writing.openHandwritingPicker(
            result: reopenHw,
            altGlide: reopenHwAltGlide,
            altGlideAttach: reopenHwAltAttach,
            rawStroke0: reopenHwStroke0
          )
        }
        syncKeyboardState()
        refreshSpacePrediction()
        return
      }
      resetWord()
    }

    forgetGlide()
    keyboardView?.clearAutoGlideUndo()
    noteEdit()

    if session.isComposing {
      let prevOut = activeComposingDisplay()
      if prevOut.utf16.count > phantomErasingWord.utf16.count {
        phantomErasingWord = prevOut
      }
      store.phantomHints.recordBackspaceTap()
      session.backspace()
      clearLiveFormPreview()
      wordTapCount = min(wordTapCount, session.raw.utf16.count)
      if !session.isComposing && wordKeys.isEmpty && wordKeysKnown && !wordGlided {
        wordDirty = false
      }
      if session.isComposing {
        let disp = activeComposingDisplay()
        lastComposingPrevOut = prevOut
        replaceDisplayed(prevOut, with: disp)
      } else {
        let restored = session.output
        if !phantomErasingWord.isEmpty {
          store.phantomHints.recordErasedMalayalamWord(phantomErasingWord, nowMs: Self.uptimeMs())
          phantomErasingWord = ""
        }
        replaceDisplayed(prevOut, with: restored)
        resetComposing()
      }
      syncKeyboardState()
      refreshSpacePrediction()
      return
    }

    wordKeysKnown = false
    let selected = currentSelectedText()
    if !selected.isEmpty {
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.deleteBackward()
      lastEditTime = CACurrentMediaTime()
      snapshotOwnContext()
      pushUndo(removed: selected, inserted: "", prominent: true)
    } else {
      store.phantomHints.recordBackspaceTap()
      let before = currentBeforeInput()
      var removed = ""
      if !before.isEmpty {
        let units = Array(before.utf16)
        let n = units.count
        if n >= 2 && MalayalamText.isLowSurrogate(units[n - 1])
          && MalayalamText.isHighSurrogate(units[n - 2])
        {
          removed = String(decoding: units[(n - 2)..<n], as: UTF16.self)
        } else {
          removed = String(decoding: [units[n - 1]], as: UTF16.self)
        }
        if phantomErasingWord.isEmpty && PhantomHint.hasMalayalam(removed) {
          if let tw = TextNearCursor.trailingWord(before) {
            phantomErasingWord = tw
          }
        }
        let remPrefix = Self.utf16DropLast(before, count: removed.utf16.count)
        if !phantomErasingWord.isEmpty
          && (remPrefix.isEmpty || !TextNearCursor.hasWordCharEnding(remPrefix))
        {
          store.phantomHints.recordErasedMalayalamWord(phantomErasingWord, nowMs: Self.uptimeMs())
          phantomErasingWord = ""
        }
      }
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.deleteBackward()
      lastEditTime = CACurrentMediaTime()
      let postBefore = currentBeforeInput()
      // Capture actual deleted span when UIKit deleted a full emoji cluster on a single call.
      if !before.isEmpty && postBefore.utf16.count < before.utf16.count
        && Self.utf16StartsWith(before, postBefore)
      {
        removed = Self.utf16DropFirst(before, count: postBefore.utf16.count)
      }
      snapshotOwnContext(knownBefore: postBefore)
      if !removed.isEmpty {
        pushUndo(removed: removed, inserted: "", prominent: false)
      }
    }
    syncKeyboardState()
    refreshSpacePrediction()
  }

  func keyboardDidTapEnter() {
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    clearCursorAlternates()
    keyboardView?.clearAutoGlideUndo()
    flushPendingTouch()
    forgetGlide()
    if tunerPreviewActive {
      keyboardDidCancelEqualizer()
    }

    let prevEditAge = CACurrentMediaTime() - lastEditTime
    noteEdit()
    if !endTappedWordWithForm(trailing: "", wordEnds: false, prevEditAge: prevEditAge) {
      endWord()
      commitComposing()
    }
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText("\n")
    lastEditTime = CACurrentMediaTime()
    snapshotOwnContext()
    pushUndo(removed: "", inserted: "\n", prominent: false)
    syncKeyboardState()
    keyboardView?.setSpacePredictions([])
    schedulePhantomIdle()
  }

  func keyboardDidTapGlobe() {
    store.phantomHints.recordKeyboardSwitch()
    cancelPhantomHint()
    keyboardView?.clearAutoGlideUndo()
    flushPendingTouch()
    forgetGlide()
    endWord()
    commitComposing()
    advanceToNextInputMode()
  }

  func keyboardDidMoveCursor(_ steps: Int) {
    guard steps != 0 else { return }
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    store.phantomHints.markUsed(PhantomHint.spaceCursor)
    store.syncPhantomHintsIfDirty()
    if !undoStack.isEmpty {
      undoStack.clear()
      lastUndoPushTime = 0
      syncUndoUi()
    }
    clearCursorAlternates()
    keyboardView?.clearAutoGlideUndo()
    flushPendingTouch()
    forgetGlide()
    noteEdit()
    endWord()
    if session.isComposing {
      commitComposing()
      syncKeyboardState()
    }

    if steps < 0 {
      for _ in 0..<abs(steps) {
        let before = currentBeforeInput()
        guard !before.isEmpty else { break }
        let step = max(1, MalayalamText.prevAksharaStep(before))
        textDocumentProxy.adjustTextPosition(byCharacterOffset: -step)
      }
    } else {
      for _ in 0..<steps {
        let after = currentAfterInput()
        guard !after.isEmpty else { break }
        let step = max(1, MalayalamText.nextAksharaStep(after, start: 0))
        textDocumentProxy.adjustTextPosition(byCharacterOffset: step)
      }
    }
    snapshotOwnContext()
    refreshSpacePrediction()
  }

  // MARK: - KeyboardViewDelegate: Backspace Left-Swipe Whole-Word Delete

  func keyboardDidBackspaceSwipeSelect(_ wordCount: Int) {
    cancelPhantomHint()
    noteEdit()
    if !bkspSwipeActive {
      guard wordCount > 0 else { return }
      dropPendingTouch()
      bkspSwipeRecentSnap = recentCommit
      forgetGlide()
      commitComposing()
      bkspSwipeBefore = currentBeforeInput()
      bkspSwipeActive = true
    }
    bkspSwipeWordCount = max(0, wordCount)
    keyboardView?.setSpacePredictions([])
  }

  func keyboardDidBackspaceSwipeCommit(_ wordCount: Int) {
    let snap = bkspSwipeBefore
    let recentSnap = bkspSwipeRecentSnap
    bkspSwipeActive = false
    bkspSwipeWordCount = 0
    bkspSwipeBefore = ""
    bkspSwipeRecentSnap = nil

    let delLen = wordCount <= 0 ? 0 : MalayalamText.prevWordDeleteLen(snap, wordCount: wordCount)
    guard delLen > 0 else {
      refreshSpacePrediction()
      return
    }

    dropPendingTouch()
    forgetGlide()
    resetWord()
    noteEdit()

    let deletedText = Self.utf16Suffix(snap, count: delLen)
    let expectedPrefix = Self.utf16DropLast(snap, count: delLen)
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    store.phantomHints.markUsed(PhantomHint.backspaceSwipe)
    store.phantomHints.recordErasedMalayalamWord(deletedText, nowMs: Self.uptimeMs())
    store.syncPhantomHintsIfDirty()

    deleteSuffix(deletedText, expectedPrefixBefore: expectedPrefix.isEmpty ? nil : expectedPrefix)
    snapshotOwnContext(knownBefore: expectedPrefix)
    pushUndo(removed: deletedText, inserted: "", prominent: true)

    if wordCount == 1,
       let recentSnap,
       !recentSnap.wasAttach,
       !recentSnap.recoveryItems.isEmpty,
       deletedText.trimmingCharacters(in: .whitespacesAndNewlines)
         == recentSnap.expectedTrailing.trimmingCharacters(in: .whitespacesAndNewlines)
    {
      deletedRecovery = recentSnap.recoveryItems
      deletedRecoveryHistoryTexts = recentSnap.historyTexts
      lastDeletedRecoveryTime = CACurrentMediaTime()
    }

    syncKeyboardState()
    refreshSpacePrediction(knownLeft: expectedPrefix)
  }

  // MARK: - KeyboardViewDelegate: Layout & Touch Calibration

  func keyboardDidSyncGlideKeyLayout(_ letters: [UInt8], normX: [Float], normY: [Float]) {
    syncedKeyLetters = letters
    syncedKeyNormX = normX
    syncedKeyNormY = normY
    if let dec = models.decoder {
      applyCachedKeyLayout(to: dec)
    }
  }

  func keyboardDidObserveTouch(_ lowerAscii: UInt8, normDx: Float, normDy: Float) {
    flushPendingTouch()
    guard lowerAscii >= UInt8(ascii: "a") && lowerAscii <= UInt8(ascii: "z") else { return }
    pendingTapChar = lowerAscii
    pendingTapDx = normDx
    pendingTapDy = normDy
    if let dec = models.decoder {
      let ch = Character(UnicodeScalar(lowerAscii))
      lastTapChar = lowerAscii
      lastTapNormX = dec.rawKeyX(ch) + normDx
      lastTapNormY = dec.rawKeyY(ch) + normDy
      hasLastTapNorm = true
    } else {
      hasLastTapNorm = false
    }
  }

  // MARK: - KeyboardViewDelegate: Glide Decoding & Off-Main-Thread LookAhead

  func keyboardDidLookAhead(
    xs: [Float],
    ys: [Float],
    ms: [Int64],
    preview: String,
    completion: @escaping ([String], Bool) -> Void
  ) {
    guard let dec = models.decoder, isTransliterating(), !xs.isEmpty else {
      completion([], false)
      return
    }
    let leftBase = currentBeforeInput() + (currentSelectedText().isEmpty ? "" : " ")
    let ctx = bilingualContext(dec, before: leftBase, ontoNumber: false)
    let ended = onceTappedWordEnds(leftBase)
    let chunking = lastGlideAttached
    let priority = typingPriority
    let stops = currentLookAheadStops()
    let count = min(xs.count, min(ys.count, ms.count))

    lookAheadQueue.async { [weak self] in
      guard let self else {
        DispatchQueue.main.async { completion([], false) }
        return
      }
      var found: GlideDecoder.Result = .empty
      var readAfter = leftBase
      self.decoderLock.lock()
      if stops == self.currentLookAheadStops() {
        self.syncDecoderWordsLocked(dec)
        dec.setEnglishLean(app16: ctx.appLatin, owner16: ctx.ownerLatin)
        found = dec.decode(
          xs: xs,
          ys: ys,
          ms: ms,
          count: count,
          left: leftBase,
          chunking: chunking,
          maxResults: Self.lookAheadPool,
          preview: preview
        )
        if let ended {
          let after = dec.decode(
            xs: xs,
            ys: ys,
            ms: ms,
            count: count,
            left: ended,
            chunking: false,
            maxResults: Self.lookAheadPool,
            preview: preview
          )
          if Self.endsTappedWord(dec, left: leftBase, goingOn: found, after: after) {
            readAfter = ended
            found = after
          }
        }
        found = dec.prioritizeGlide(found, preview: preview, priority: priority)
      }
      self.decoderLock.unlock()

      let words = Self.wordsOf(found, left: readAfter)
      let sure = found.entersFirst()
      DispatchQueue.main.async {
        completion(words, sure)
      }
    }
  }

  func keyboardDidEndLookAhead(shown: Bool) {
    stopLookingAhead()
    if shown {
      refreshSpacePrediction()
    }
  }

  func keyboardDidDecodeGlide(
    xs: [Float],
    ys: [Float],
    ms: [Int64],
    startChar: UInt8,
    endChar: UInt8,
    maxResults: Int,
    preview: String
  ) -> GlideDecoder.Result {
    guard isTransliterating() else { return .empty }
    if models.decoder == nil {
      models.ensureLoadedSync(includeExtended: false)
      if let loaded = models.decoder {
        applyCachedKeyLayout(to: loaded)
      }
    }
    guard let dec = models.decoder else { return .empty }
    stopLookingAhead()

    let count = min(xs.count, min(ys.count, ms.count))
    hasLastGlideStart = count > 0
    hasLastGlideEnd = count > 1
    if hasLastGlideStart {
      lastGlideStartX = xs[0]
      lastGlideStartY = ys[0]
    }
    if hasLastGlideEnd {
      lastGlideEndX = xs[count - 1]
      lastGlideEndY = ys[count - 1]
    }

    decoderLock.lock()
    syncDecoderWordsLocked(dec)
    let left = textBeforeGlideLocked(dec)
    let ended = onceTappedWordEnds(left)
    var res = dec.decode(
      xs: xs,
      ys: ys,
      ms: ms,
      count: count,
      left: left,
      chunking: lastGlideAttached,
      maxResults: maxResults,
      preview: preview
    )
    glideEndsTappedWord = false
    if let ended {
      let after = dec.decode(
        xs: xs,
        ys: ys,
        ms: ms,
        count: count,
        left: ended,
        chunking: false,
        maxResults: maxResults,
        preview: preview
      )
      glideEndsTappedWord = Self.endsTappedWord(dec, left: left, goingOn: res, after: after)
      if glideEndsTappedWord {
        res = after
      }
    }
    if !res.isEmpty {
      res = dec.prioritizeGlide(res, preview: preview, priority: typingPriority)
      clearDeletedRecovery()
    }
    decoderLock.unlock()
    return res
  }

  func keyboardDidDecodeGlideWithPrefix(
    xs: [Float],
    ys: [Float],
    ms: [Int64],
    prefix: String,
    attachMode: Bool,
    maxResults: Int
  ) -> [GlideDecoder.Candidate] {
    guard isTransliterating(), !prefix.isEmpty else { return [] }
    if models.decoder == nil {
      models.ensureLoadedSync(includeExtended: false)
    }
    guard let dec = models.decoder else { return [] }
    stopLookingAhead()

    let count = min(xs.count, min(ys.count, ms.count))
    let left = currentBeforeInput()
    decoderLock.lock()
    syncDecoderWordsLocked(dec)
    let out = dec.decodeWithPrefix(
      xs: xs,
      ys: ys,
      ms: ms,
      count: count,
      left: left,
      attachMode: attachMode,
      prefix: prefix,
      maxResults: maxResults
    )
    decoderLock.unlock()
    return out
  }

  func keyboardDidCommitGlideCandidate(
    _ candidate: GlideDecoder.Candidate,
    list: [GlideDecoder.Candidate],
    otherList: [GlideDecoder.Candidate],
    hwAlts: [String],
    autoAccepted: Bool
  ) {
    keyboardDidCancelEqualizer()
    clearCursorAlternates()
    recentCommit = nil
    lastFormCommit = nil
    let spaceOwed = pendingSpaceBeforeTap
    pendingSpaceBeforeTap = false
    clearDeletedRecovery()
    guard !candidate.text.isEmpty else { return }

    let prevEditAge = CACurrentMediaTime() - lastEditTime
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    store.phantomHints.markUsed(PhantomHint.glide)
    if candidate.attach {
      store.phantomHints.markUsed(PhantomHint.glideJoin)
    }
    store.phantomHints.recordCommittedMalayalamWord(candidate.text, nowMs: Self.uptimeMs())
    store.syncPhantomHintsIfDirty()

    noteEdit()
    flushPendingTouch()
    flushPendingChunk()

    if !autoAccepted,
       !candidate.attach,
       learnAutoPreference(),
       let firstAlt = list.first
    {
      let firstLatin = FormChooser.isLatin(firstAlt.text)
      let pickedLatin = FormChooser.isLatin(candidate.text)
      if firstLatin != pickedLatin {
        store.noteFormSwitch(
          from: firstLatin ? FormChooser.latin : FormChooser.mozhi,
          to: firstLatin ? FormChooser.mozhi : FormChooser.latin,
          fromWasAutomatic: false
        )
      }
    }

    if hasLastGlideStart, !candidate.keys.isEmpty, let dec = models.decoder {
      let keyBytes = Array(candidate.keys.utf8)
      let firstKey = keyBytes[0]
      if firstKey >= UInt8(ascii: "a") && firstKey <= UInt8(ascii: "z") {
        let ch = Character(UnicodeScalar(firstKey))
        pendingTapChar = firstKey
        pendingTapDx = lastGlideStartX - dec.rawKeyX(ch)
        pendingTapDy = lastGlideStartY - dec.rawKeyY(ch)
      }
      if hasLastGlideEnd,
         keyBytes.count >= 2,
         learnWords,
         fieldAllowsLearning,
         !fieldProfile.shouldBypassTransliteration
      {
        let lastKey = keyBytes[keyBytes.count - 1]
        if lastKey >= UInt8(ascii: "a") && lastKey <= UInt8(ascii: "z") && lastKey != firstKey {
          let ch = Character(UnicodeScalar(lastKey))
          let edx = lastGlideEndX - dec.rawKeyX(ch)
          let edy = lastGlideEndY - dec.rawKeyY(ch)
          if abs(edx) <= 0.65 && abs(edy) <= 0.65 {
            store.observeTouch(lowerAscii: lastKey, normDx: edx, normDy: edy)
          }
        }
      }
    }
    hasLastGlideStart = false
    hasLastGlideEnd = false

    var before = currentBeforeInput()
    let selected = currentSelectedText()
    let joins =
      candidate.attach
      && TextNearCursor.hasWordCharEnding(before)
      && selected.isEmpty

    if (!joins || glideEndsTappedWord)
      && endTappedWordWithForm(trailing: "", wordEnds: true, prevEditAge: prevEditAge)
    {
      before = currentBeforeInput()
      recentCommit = nil
      lastFormCommit = nil
    }

    noteMixing(before + " " + candidate.text)
    let hasPrev =
      joins
      || TextNearCursor.needsSpaceBefore(before: before, selected: selected.isEmpty ? nil : selected)
      || (spaceOwed && before.isEmpty && prevEditAge <= Self.ownEditSeconds)
    let joinLeftWord = joins ? TextNearCursor.trailingWord(before) : nil
    glideEndsTappedWord = false

    if joins {
      keepComposingKeys()
    } else {
      endWord()
    }

    undoKeysLen = wordKeys.count
    undoKeysKnown = wordKeysKnown
    undoGlided = wordGlided
    undoDirty = wordDirty

    if joins && !wordDirty {
      wordKeysKnown = false
    }
    if candidate.keys.isEmpty {
      wordKeysKnown = false
    } else {
      wordKeys += candidate.keys
    }
    wordGlided = true
    wordGuessed = candidate.isGuess
    wordDirty = true
    commitComposing()

    let modeBridge = list.map {
      RecentWord.GlideCandidate($0, inlineReadings: $0.inlineReadings, promoteJoin: $0.promoteJoin)
    }
    let otherBridge = otherList.map {
      RecentWord.GlideCandidate($0, inlineReadings: $0.inlineReadings, promoteJoin: $0.promoteJoin)
    }
    let knownLeft: String

    if joins {
      let del = min(candidate.deleteLeft, before.utf16.count)
      let (removed, _) = replaceRange(deleteLeftUtf16: del, insert: candidate.text)
      knownLeft = Self.utf16DropLast(before, count: del) + candidate.text
      lastGlidedText = candidate.text
      lastGlideRestore = removed
      lastGlideAttached = true
      let fullJoined = TextNearCursor.trailingWord(knownLeft) ?? candidate.text
      pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
        models.decoder,
        text: fullJoined,
        allowUnlistedMultiAkshara: false
      )
      pendingChunkLeft = joinLeftWord ?? ""
      pendingChunkText = candidate.text
      pushUndo(removed: removed, inserted: candidate.text, prominent: true)

      var histId = -1
      let prevTok = joinLeftWord ?? WordCandidateHistory.trailingToken(before)
      if !fieldProfile.shouldBypassTransliteration && list.count >= 2 && !prevTok.isEmpty
        && prevTok.utf16.count >= del
      {
        let committedFull = Self.utf16DropLast(prevTok, count: del) + candidate.text
        var fullAlts: [String] = []
        fullAlts.reserveCapacity(list.count)
        for mc in list where mc.attach && !mc.text.isEmpty && prevTok.utf16.count >= mc.deleteLeft {
          fullAlts.append(Self.utf16DropLast(prevTok, count: mc.deleteLeft) + mc.text)
        }
        histId = wordHistory.record(start: -1, committed: committedFull, rawCandidates: fullAlts)
      }
      if !fieldProfile.shouldBypassTransliteration {
        recentCommit = RecentWord.buildGlideCommitContext(
          committed: RecentWord.GlideCandidate(
            candidate,
            inlineReadings: candidate.inlineReadings,
            promoteJoin: candidate.promoteJoin
          ),
          joins: true,
          hasPrev: hasPrev,
          prevTok: prevTok,
          removed: removed,
          modeAlts: modeBridge,
          otherModeAlts: otherBridge,
          extraWordAlts: hwAlts,
          autoAccepted: autoAccepted,
          historyEntryId: histId
        )
      }
    } else {
      let beforeForCap = hasPrev ? (before + " ") : before
      let commitWord = maybeCapitalizeLatin(beforeWord: beforeForCap, text: candidate.text)
      let commitCand =
        commitWord == candidate.text
        ? candidate
        : GlideDecoder.Candidate(
          text: commitWord,
          deleteLeft: candidate.deleteLeft,
          attach: candidate.attach,
          keys: candidate.keys,
          inlineReadings: candidate.inlineReadings,
          promoteJoin: candidate.promoteJoin,
          isGuess: candidate.isGuess
        )
      let toCommit = hasPrev ? (" " + commitWord) : commitWord
      learnEnglishIfEligible(
        candidate.text,
        beforeWord: beforeForCap,
        weight: GlidePersonal.weightChosen
      )

      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.insertText(toCommit)
      lastEditTime = CACurrentMediaTime()
      knownLeft = before + toCommit
      snapshotOwnContext(knownBefore: knownLeft)

      lastGlidedText = toCommit
      lastGlideRestore = ""
      lastGlideAttached = false
      pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
        models.decoder,
        text: candidate.text,
        allowUnlistedMultiAkshara: false
      )
      pushUndo(removed: selected, inserted: toCommit, prominent: true)
      partFromNextWord(replaced: selected.isEmpty ? nil : selected)

      var histId = -1
      if !fieldProfile.shouldBypassTransliteration {
        if list.count + hwAlts.count >= 2 {
          var fullAlts: [String] = []
          fullAlts.reserveCapacity(min(WordCandidateHistory.maxCandidates, list.count + hwAlts.count))
          for mc in list where !mc.text.isEmpty {
            fullAlts.append(mc.text)
          }
          for ea in hwAlts where !ea.isEmpty {
            fullAlts.append(ea)
          }
          histId = wordHistory.record(start: -1, committed: commitWord, rawCandidates: fullAlts)
        }
        let prevTok = hasPrev ? WordCandidateHistory.trailingToken(before) : ""
        recentCommit = RecentWord.buildGlideCommitContext(
          committed: RecentWord.GlideCandidate(
            commitCand,
            inlineReadings: commitCand.inlineReadings,
            promoteJoin: commitCand.promoteJoin
          ),
          joins: false,
          hasPrev: hasPrev,
          prevTok: prevTok,
          removed: "",
          modeAlts: modeBridge,
          otherModeAlts: otherBridge,
          extraWordAlts: hwAlts,
          autoAccepted: autoAccepted,
          historyEntryId: histId
        )
      }
    }

    syncKeyboardState()
    refreshSpacePrediction(knownLeft: knownLeft)
  }

  // MARK: - KeyboardViewDelegate: Suggest Bar & Suggest List Commits

  /// Recovers the folded `isPrefixGroup` prediction (including `groupMembers`) when
  /// `KeyboardView.commitSpacePickerItem` emits an unwrapped stem leaf while keeping the Suggest
  /// list open.
  private func resolveFoldedGroupForPickerLeaf(_ pred: SpacePrediction) -> SpacePrediction {
    guard !pred.isPrefixGroup,
          pred.insertWithoutSpace,
          let kv = keyboardView,
          kv.page == .spacePredPicker
    else { return pred }

    for row in kv.rows {
      for k in row {
        if let sp = k.spacePred,
           sp.isPrefixGroup,
           sp.text == pred.text,
           sp.attach == pred.attach,
           sp.replaceWord == pred.replaceWord,
           sp.deleteLeft == pred.deleteLeft
        {
          return sp
        }
      }
    }
    for row in kv.scrollRows {
      for k in row {
        if let sp = k.spacePred,
           sp.isPrefixGroup,
           sp.text == pred.text,
           sp.attach == pred.attach,
           sp.replaceWord == pred.replaceWord,
           sp.deleteLeft == pred.deleteLeft
        {
          return sp
        }
      }
    }
    return pred
  }

  func keyboardDidCommitSpacePrediction(_ incomingPred: SpacePrediction) {
    guard !incomingPred.text.isEmpty else { return }
    if inOtherLetters.contains(incomingPred) {
      replaceSelection(with: incomingPred.text)
      return
    }
    if incomingPred.isEmoji {
      keyboardDidCommitEmoji(incomingPred.text)
      return
    }

    let pred = resolveFoldedGroupForPickerLeaf(incomingPred)
    let swapEntryId = activeAltEntryId
    let prevRecent = recentCommit
    let prevForm = lastFormCommit
    lastFormCommit = nil

    var tapChoice = pendingForm
    var tapKeys = pendingFormKeys
    var tapMozhi = pendingFormMozhi
    var wasPreviewText = composingFormPreview
    var usedSavedTunerFormPreview = false
    if wasPreviewText.isEmpty && !tunerPreviewSavedFormPreview.isEmpty {
      wasPreviewText = tunerPreviewSavedFormPreview
      tapMozhi = tunerPreviewSavedFormMozhi
      tapKeys = tunerPreviewSavedFormKeys
      tapChoice = tunerPreviewSavedFormChoice
      usedSavedTunerFormPreview = true
    }
    tunerPreviewSavedFormPreview = ""
    tunerPreviewSavedFormMozhi = ""
    tunerPreviewSavedFormKeys = ""
    tunerPreviewSavedFormChoice = nil
    cancelLiveFormPreviewTimer()

    let wasLatinEdit = !latinEditPrefix.isEmpty || latinEditHasSuffix
    let tapActiveRaw = session.isComposing ? session.raw : ""
    let tapMatchesSpan =
      !tapKeys.isEmpty
      && pred.replaceWord
      && !pred.isAlternate
      && (usedSavedTunerFormPreview
        || (session.isComposing && wordKeys.isEmpty && tapActiveRaw == tapKeys)
        || (!wordKeys.isEmpty && !composingLatinFirst && (wordKeys + tapActiveRaw) == tapKeys))
    if !tapMatchesSpan {
      tapKeys = ""
      tapChoice = nil
    }

    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    if let tc = tapChoice,
       pred.text == tc.text,
       tc.form != FormChooser.mozhi,
       formChoiceActive()
    {
      store.phantomHints.recordManualSpaceChipTap()
    }
    if pred.isAlternate {
      store.phantomHints.markUsed(PhantomHint.swapScript)
      store.syncPhantomHintsIfDirty()
    }
    if !pred.isPrefixGroup {
      store.phantomHints.recordCommittedMalayalamWord(pred.text, nowMs: Self.uptimeMs())
    }

    let isStandaloneNextWord =
      !pred.attach && !pred.replaceWord && !(pred.isAlternate && pred.insertWithoutSpace)
    let isPunctChip =
      pred.attach
      && !pred.replaceWord
      && !pred.isPrefixGroup
      && pred.deleteLeft == 0
      && TextNearCursor.endsWordOnDirectInsert(pred.text)

    let prevEditAge = CACurrentMediaTime() - lastEditTime
    if (isStandaloneNextWord || isPunctChip) && session.isComposing && pendingForm != nil {
      endTappedWordWithForm(trailing: "", wordEnds: true, prevEditAge: prevEditAge)
    }

    pendingForm = nil
    pendingFormKeys = ""
    pendingFormMozhi = ""
    let prevRecovery = deletedRecovery
    let prevRecoveryHist = deletedRecoveryHistoryTexts
    keyboardDidCancelEqualizer()
    recentCommit = nil
    pendingSpaceBeforeTap = false
    clearDeletedRecovery()
    clearCursorAlternates()
    pendingDrillDownLeft = ""
    pendingDrillDownItems = []
    let prevShown = keyboardView?.spacePredictions ?? []

    noteEdit()
    flushPendingTouch()
    flushPendingChunk()

    let rawBefore = currentBeforeInput()
    let rawAfter = pred.deleteRight > 0 ? currentAfterInput() : ""
    let curComp = activeComposingDisplay()
    let prevCompOut = lastComposingPrevOut
    let beforeStr = TextNearCursor.reconcileLeftWithComposing(
      left: rawBefore.isEmpty ? curComp : rawBefore,
      prevOut: prevCompOut,
      curOut: curComp,
      recentOwnEdit: prevEditAge <= Self.ownEditSeconds
    )
    let hasPrev = TextNearCursor.hasWordCharEnding(beforeStr)
    let joinLeftWord = (pred.attach && !pred.replaceWord) ? TextNearCursor.trailingWord(beforeStr) : nil

    var typedRawKeys = ""
    if pred.replaceWord && wordKeysKnown {
      let tail: String? = session.isComposing ? TextNearCursor.wordKeysOf(session.raw) : ""
      if let tail {
        typedRawKeys = wordKeys + tail
      }
    }

    if pred.attach {
      commitComposing()
    } else {
      endWord()
      commitComposing()
    }

    undoKeysLen = wordKeys.count
    undoKeysKnown = wordKeysKnown
    undoGlided = wordGlided
    undoDirty = wordDirty

    var knownLeft: String?
    var knownGoesOn: Bool?

    if pred.replaceWord
      && pred.isAlternate
      && prevRecent != nil
      && !prevRecent!.trailing.isEmpty
      && pred.deleteRight == 0
      && pred.deleteLeft == prevRecent!.expectedTrailing.utf16.count
    {
      // Swap chip for a recently committed tapped word: replace the word and preserve its trailing
      // space or punctuation.
      let rc = prevRecent!
      let trail = rc.trailing
      guard Self.utf16EndsWith(beforeStr, rc.expectedTrailing) else {
        syncKeyboardState()
        refreshSpacePrediction()
        return
      }
      let delL = pred.deleteLeft
      replaceRange(deleteLeftUtf16: delL, insert: pred.text + trail, knownBefore: beforeStr)
      let updatedLeft = Self.utf16DropLast(beforeStr, count: delL) + pred.text + trail
      knownLeft = updatedLeft
      _ = wordHistory.replaceEntryText(entryId: swapEntryId, newStart: -1, newText: pred.text)
      pushUndo(removed: rc.expectedTrailing, inserted: pred.text + trail, prominent: true)
      if !fieldProfile.shouldBypassTransliteration {
        recentCommit = RecentWord.buildSwappedCommitContext(
          prev: rc,
          newWord: pred.text,
          historyEntryId: swapEntryId
        )
      }
      if let pf = prevForm, pf.text == rc.committedWord {
        noteFormPick(pf, text: pred.text)
        if formLearningActive() {
          if FormChooser.isLatin(pred.text) {
            learnEnglishIfEligible(
              pred.text,
              beforeWord: Self.utf16DropLast(beforeStr, count: delL),
              weight: GlidePersonal.weightChosen
            )
          } else {
            let learnKeys = TextNearCursor.wordKeysOf(pf.keys) ?? ""
            store.learnMalayalam(
              pred.text,
              prevWord: TextNearCursor.precedingWord(
                Self.utf16DropLast(updatedLeft, count: trail.utf16.count)
              ),
              typed: learnKeys,
              weight: GlidePersonal.weightChosen
            )
          }
        }
        lastFormCommit = pf
      }
      lastGlidedText = ""
      lastGlideRestore = ""
      lastGlideAttached = false
      resetWord()
    } else if pred.replaceWord {
      if pred.isAlternate
        && ((pred.deleteLeft > 0 && beforeStr.utf16.count < pred.deleteLeft)
          || (pred.deleteRight > 0 && rawAfter.utf16.count < pred.deleteRight))
      {
        syncKeyboardState()
        refreshSpacePrediction()
        return
      }
      var delL = min(max(0, pred.deleteLeft), beforeStr.utf16.count)
      if tapChoice != nil
        && !wasPreviewText.isEmpty
        && !pred.isAlternate
        && pred.deleteLeft == tapMozhi.utf16.count
        && pred.deleteLeft != wasPreviewText.utf16.count
        && Self.utf16EndsWith(beforeStr, wasPreviewText)
      {
        delL = wasPreviewText.utf16.count
      }
      let delR = min(max(0, pred.deleteRight), rawAfter.utf16.count)
      if delR > 0 {
        let afterTail = Self.utf16DropFirst(rawAfter, count: delR)
        knownGoesOn = TextNearCursor.wordGoesOn(afterTail)
      }

      let (removedL, removedR) = replaceRange(
        deleteLeftUtf16: delL,
        deleteRightUtf16: delR,
        insert: pred.text,
        knownBefore: beforeStr
      )
      let updatedLeft = Self.utf16DropLast(beforeStr, count: delL) + pred.text
      knownLeft = updatedLeft

      let crossWordSwap =
        pred.isJoin
        || pred.text.contains(" ")
        || (prevRecent?.wasAttach ?? false)

      if pred.isPrefixGroup {
        if !fieldProfile.shouldBypassTransliteration && delR == 0 {
          if pred.isAlternate, let pr = prevRecent, !crossWordSwap {
            recentCommit = RecentWord.buildSwappedCommitContext(
              prev: pr,
              newWord: pred.text,
              historyEntryId: swapEntryId
            )
          } else if !pred.isAlternate && !prevShown.isEmpty {
            var tapAlts: [String] = []
            for sp in prevShown where sp.replaceWord && !sp.isAlternate && !sp.text.isEmpty {
              if !tapAlts.contains(sp.text) { tapAlts.append(sp.text) }
            }
            let orig = removedL + removedR
            if !orig.isEmpty && !tapAlts.contains(orig) { tapAlts.append(orig) }
            if tapAlts.count >= 2 {
              recentCommit = RecentWord.buildWordCommitContext(
                committedWord: pred.text,
                expectedTrailing: pred.text,
                attached: false,
                rawAlts: tapAlts,
                historyTexts: tapAlts,
                autoAccepted: false,
                historyEntryId: -1
              )
            }
          }
        }
        let drillWord = TextNearCursor.trailingWord(updatedLeft) ?? pred.text
        let expanded = GlideDecoder.expandPrefixGroup(pred, currentWord: drillWord)
        if !expanded.isEmpty {
          pendingDrillDownLeft = updatedLeft
          pendingDrillDownItems = expanded
        }
      } else if pred.isAlternate {
        if !crossWordSwap {
          _ = wordHistory.replaceEntryText(entryId: swapEntryId, newStart: -1, newText: pred.text)
        }
        if !fieldProfile.shouldBypassTransliteration, !crossWordSwap, let pr = prevRecent, delR == 0 {
          recentCommit = RecentWord.buildSwappedCommitContext(
            prev: pr,
            newWord: pred.text,
            historyEntryId: swapEntryId
          )
          let wasLatin = FormChooser.isLatin(pr.committedWord)
          if learnAutoPreference() && wasLatin != FormChooser.isLatin(pred.text) {
            store.noteFormSwitch(
              from: wasLatin ? FormChooser.latin : FormChooser.mozhi,
              to: wasLatin ? FormChooser.mozhi : FormChooser.latin,
              fromWasAutomatic: pr.inlineAltLimit > 0
            )
          }
        }
      } else {
        let isJoinChip = pred.isJoin
        if !fieldProfile.shouldBypassTransliteration && !prevShown.isEmpty && !isJoinChip {
          var tapAlts: [String] = []
          for sp in prevShown where sp.replaceWord && !sp.isAlternate && !sp.text.isEmpty {
            if !tapAlts.contains(sp.text) { tapAlts.append(sp.text) }
          }
          let orig = removedL + removedR
          if !orig.isEmpty && !tapAlts.contains(orig) { tapAlts.append(orig) }
          let id = wordHistory.record(start: -1, committed: pred.text, rawCandidates: tapAlts)
          if let tc = tapChoice, (pred.text == tc.text || tc.others.contains(pred.text)) {
            let family = RecentWord.buildFormCommitContext(
              choice: tc,
              trailing: "",
              historyTexts: tapAlts,
              historyEntryId: id
            )
            recentCommit =
              pred.text == tc.text
              ? family
              : RecentWord.buildSwappedCommitContext(prev: family, newWord: pred.text, historyEntryId: id)
          }
          if recentCommit == nil && tapAlts.count >= 2 {
            recentCommit = RecentWord.buildWordCommitContext(
              committedWord: pred.text,
              expectedTrailing: pred.text,
              attached: false,
              rawAlts: tapAlts,
              historyTexts: tapAlts,
              autoAccepted: false,
              historyEntryId: id
            )
          }
        }

        let tapForm =
          (tapKeys.isEmpty || isJoinChip)
          ? -1
          : TapBar.formPicked(keys: tapKeys, mozhi: tapMozhi, choice: tapChoice, text: pred.text)
        let spaceText = tapChoice?.text ?? tapMozhi
        let singleNonWordLatin =
          FormChooser.isLatin(pred.text)
          && pred.text.utf16.count == 1
          && pred.text.caseInsensitiveCompare("a") != .orderedSame
          && pred.text.caseInsensitiveCompare("i") != .orderedSame
        if tapForm >= 0
          && !singleNonWordLatin
          && learnAutoPreference()
          && pred.text.caseInsensitiveCompare(spaceText) != .orderedSame
        {
          let spaceForm = tapChoice?.form ?? FormChooser.mozhi
          noteSpelling(choice: tapChoice, entered: pred.text, weight: FormMemory.corrected)
          store.observeForm(keys: tapKeys, text: pred.text)
          if tapForm != spaceForm {
            store.noteFormSwitch(from: spaceForm, to: tapForm, fromWasAutomatic: false)
          }
        }
      }

      lastGlidedText = pred.text
      lastGlideRestore = removedL + removedR
      pushUndo(removed: removedL, removedRight: removedR, inserted: pred.text, prominent: true)
      lastGlideAttached = pred.isJoin
      if !pred.isPrefixGroup && delR == 0 && FormChooser.isLatin(pred.text) && !pred.isJoin {
        let beforeRep = Self.utf16DropLast(beforeStr, count: delL)
        learnEnglishIfEligible(pred.text, beforeWord: beforeRep, weight: GlidePersonal.weightChosen)
      }
      if pred.isPrefixGroup {
        pendingSpaceBeforeTap = false
      } else if delR == 0 && knownGoesOn != true {
        let committed = pred.isJoin ? (TextNearCursor.trailingWord(updatedLeft) ?? pred.text) : pred.text
        pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
          models.decoder,
          text: committed,
          allowUnlistedMultiAkshara: true
        )
      }
      wordKeys = (!typedRawKeys.isEmpty && !wasLatinEdit) ? typedRawKeys : ""
      wordKeysKnown = !typedRawKeys.isEmpty && !wasLatinEdit
      wordTapCount = 0
      wordGlided = true
      wordGuessed = false
      wordDirty = true
    } else if pred.attach {
      // Sandhi continuation (`+suffix`) or punctuation chip.
      let del = min(max(0, pred.deleteLeft), beforeStr.utf16.count)
      let (removed, _) = replaceRange(deleteLeftUtf16: del, insert: pred.text, knownBefore: beforeStr)
      let updatedLeft = Self.utf16DropLast(beforeStr, count: del) + pred.text
      knownLeft = updatedLeft
      pushUndo(removed: removed, inserted: pred.text, prominent: true)
      lastGlidedText = pred.text
      lastGlideRestore = removed
      lastGlideAttached = true

      if pred.isPrefixGroup {
        pendingSpaceBeforeTap = false
        pendingChunkLeft = ""
        pendingChunkText = ""
        let drillWord = TextNearCursor.trailingWord(updatedLeft) ?? pred.text
        let expanded = GlideDecoder.expandPrefixGroup(pred, currentWord: drillWord)
        if !expanded.isEmpty {
          pendingDrillDownLeft = updatedLeft
          pendingDrillDownItems = expanded
        }
      } else if isPunctChip {
        pendingSpaceBeforeTap = true
        pendingChunkLeft = ""
        pendingChunkText = ""
        resetWord()
      } else {
        let fullAttached = TextNearCursor.trailingWord(updatedLeft) ?? pred.text
        pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
          models.decoder,
          text: fullAttached,
          allowUnlistedMultiAkshara: false
        )
        pendingChunkLeft = joinLeftWord ?? ""
        pendingChunkText = pred.text
      }
      if !isPunctChip {
        wordKeysKnown = false
        wordTapCount = 0
        wordGlided = true
        wordGuessed = false
        wordDirty = true
      }
    } else if pred.isAlternate && pred.insertWithoutSpace {
      // Post-Backspace recovery chip re-inserted cleanly without trailing space.
      let toCommit = hasPrev ? (" " + pred.text) : pred.text
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.insertText(toCommit)
      lastEditTime = CACurrentMediaTime()
      let updatedLeft = beforeStr + toCommit
      knownLeft = updatedLeft
      snapshotOwnContext(knownBefore: updatedLeft)
      pushUndo(removed: "", inserted: toCommit, prominent: true)

      lastGlidedText = toCommit
      lastGlideRestore = ""
      lastGlideAttached = false
      pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
        models.decoder,
        text: pred.text,
        allowUnlistedMultiAkshara: true
      )
      wordKeys = ""
      wordKeysKnown = false
      wordTapCount = 0
      wordGlided = true
      wordGuessed = false
      wordDirty = true

      if !fieldProfile.shouldBypassTransliteration && prevRecovery.count >= 2 {
        let histId =
          prevRecoveryHist.count >= 2
          ? wordHistory.record(start: -1, committed: pred.text, rawCandidates: prevRecoveryHist)
          : -1
        var rep: [SpacePrediction] = []
        var seen: Set<String> = [pred.text]
        let toCommitLen = toCommit.utf16.count
        let predLen = pred.text.utf16.count
        for rp in prevRecovery {
          if rp.display == pred.text || !seen.insert(rp.display).inserted { continue }
          if rp.attach {
            if hasPrev {
              rep.append(
                SpacePrediction(
                  text: rp.text,
                  deleteLeft: toCommitLen + rp.deleteLeft,
                  deleteRight: 0,
                  attach: true,
                  replaceWord: true,
                  isAlternate: true,
                  insertWithoutSpace: false,
                  display: rp.display,
                  score: 150 + rep.count
                ).asJoin()
              )
            }
          } else {
            rep.append(
              SpacePrediction(
                text: rp.text,
                deleteLeft: predLen,
                deleteRight: 0,
                attach: true,
                replaceWord: true,
                isAlternate: true,
                insertWithoutSpace: false,
                display: rp.display,
                score: 100 + rep.count
              )
            )
          }
        }
        if !rep.isEmpty {
          RecentWord.promoteFirstAsciiLatin(&rep, startIndex: 0, committedWord: pred.text)
          recentCommit = RecentWord.RecentCommitContext(
            committedWord: pred.text,
            expectedTrailing: toCommit,
            wasAttach: false,
            inlineAltLimit: RecentWord.inlineReplaceLimit,
            historyEntryId: histId,
            replaceItems: rep,
            recoveryItems: prevRecovery,
            historyTexts: prevRecoveryHist
          )
        }
      }
    } else {
      // Standalone next-word prediction (inserts leading space when following a word).
      let prevWord = TextNearCursor.trailingWordBeforeSpaces(beforeStr)
      let beforeForCap = hasPrev ? (beforeStr + " ") : beforeStr
      let nextText = maybeCapitalizeLatin(beforeWord: beforeForCap, text: pred.text)
      let toCommit = hasPrev ? (" " + nextText) : nextText
      lastEditTime = CACurrentMediaTime()
      textDocumentProxy.insertText(toCommit)
      lastEditTime = CACurrentMediaTime()
      let updatedLeft = beforeStr + toCommit
      knownLeft = updatedLeft
      snapshotOwnContext(knownBefore: updatedLeft)
      pushUndo(removed: "", inserted: toCommit, prominent: true)

      lastGlidedText = toCommit
      lastGlideRestore = ""
      lastGlideAttached = false
      partFromNextWord(replaced: nil)

      if pred.isPrefixGroup {
        pendingSpaceBeforeTap = false
        pendingSpaceWord = ""
        pendingSpacePrevWord = ""
        let drillWord = TextNearCursor.trailingWord(updatedLeft) ?? pred.text
        let expanded = GlideDecoder.expandPrefixGroup(pred, currentWord: drillWord)
        if !expanded.isEmpty {
          pendingDrillDownLeft = updatedLeft
          pendingDrillDownItems = expanded
        }
      } else {
        pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
          models.decoder,
          text: pred.text,
          allowUnlistedMultiAkshara: true
        )
        pendingSpaceWord = pred.text
        pendingSpacePrevWord = prevWord
      }
      resetWord()
    }

    syncKeyboardState()
    refreshSpacePrediction(knownLeft: knownLeft, knownGoesOn: knownGoesOn)
  }

  func keyboardDidCommitEmoji(_ emoji: String) {
    guard !emoji.isEmpty else { return }
    cancelLiveFormPreviewTimer()
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    keyboardDidCancelEqualizer()
    recentCommit = nil
    lastFormCommit = nil
    pendingForm = nil
    pendingFormKeys = ""
    pendingFormMozhi = ""
    pendingSpaceBeforeTap = false
    clearDeletedRecovery()
    clearCursorAlternates()
    pendingDrillDownLeft = ""
    pendingDrillDownItems = []

    let prevEditAge = CACurrentMediaTime() - lastEditTime
    noteEdit()
    flushPendingTouch()
    flushPendingChunk()
    endTappedWordWithForm(trailing: "", wordEnds: true, prevEditAge: prevEditAge)
    endWord()
    commitComposing()

    let before = currentBeforeInput()
    let needsSpace = TextNearCursor.hasWordCharEnding(before) && !TextNearCursor.endsWithEmoji(before)
    let toCommit = needsSpace ? (" " + emoji) : emoji

    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(toCommit)
    lastEditTime = CACurrentMediaTime()
    let knownLeft = before + toCommit
    snapshotOwnContext(knownBefore: knownLeft)
    pushUndo(removed: "", inserted: toCommit, prominent: false)
    lastGlidedText = toCommit
    lastGlideRestore = ""
    lastGlideAttached = false
    resetWord()

    store.recordEmojiUse(
      emoji,
      allowLearning: learnWords && fieldAllowsLearning && !fieldProfile.shouldBypassTransliteration
    )
    syncKeyboardState()
    refreshSpacePrediction(knownLeft: knownLeft, knownGoesOn: false)
  }

  // MARK: - KeyboardViewDelegate: Dynamic Akshara Equalizer

  func keyboardDidCreateEqualizerScorer(
    anchor: GlideDecoder.Candidate,
    deleteLeft: Int,
    attach: Bool,
    strokeSnapshot: GlideStrokeSnapshot?
  ) -> GlideSlotWordScorer? {
    guard let dec = models.decoder else { return nil }
    stopLookingAhead()

    var left = currentBeforeInput()
    if tunerPreviewActive && !tunerPreviewText.isEmpty && Self.utf16EndsWith(left, tunerPreviewText) {
      left = Self.utf16DropLast(left, count: tunerPreviewText.utf16.count)
      if tunerPreviewAddedSpace && left.hasSuffix(" ") {
        left = Self.utf16DropLast(left, count: 1)
      }
      if !tunerPreviewReplacedLeft.isEmpty {
        left += tunerPreviewReplacedLeft
      }
    }

    // Resolve `replaceWord` and `prefixMode` from the matching SpacePrediction when tuning from
    // the Suggest bar / Suggest list, or false when tuning directly from a fresh glide picker.
    var replaceWord = false
    var prefixMode = keyboardView?.tunerPrefixMode ?? false
    if let kv = keyboardView, kv.page != .glidePicker {
      let candidatesPool = kv.spaceTunerRawPool + kv.activeSpacePickerItems + kv.spacePredictions
      if let sp = KeyboardView.findSpacePredForTunerCand(anchor, rawPool: candidatesPool) {
        replaceWord = sp.replaceWord
        prefixMode = prefixMode || sp.isPrefixGroup
      } else {
        replaceWord = deleteLeft >= 2 || (deleteLeft > 0 && !attach)
      }
    }

    let strokeCount = strokeSnapshot?.xs.count ?? 0
    let useStroke = strokeCount >= 2 && (!replaceWord || wordGlided)
    var typedKeys = ""
    if !useStroke {
      if replaceWord && !wordGlided && wordKeysKnown {
        let rawTail = session.isComposing ? (TextNearCursor.wordKeysOf(session.raw) ?? "") : ""
        let combined = wordKeys + rawTail
        if !combined.isEmpty {
          typedKeys = combined
        }
      } else if !replaceWord && !anchor.keys.isEmpty {
        typedKeys = anchor.keys
      }
    }

    decoderLock.lock()
    syncDecoderWordsLocked(dec)
    let scorer = dec.createEqualizerScorer(
      leftBeforeCursor: left,
      replaceWord: replaceWord,
      replaceDeleteLeft: deleteLeft,
      prefixMode: prefixMode,
      typedKeys: typedKeys,
      strokeXs: useStroke ? strokeSnapshot?.xs : nil,
      strokeYs: useStroke ? strokeSnapshot?.ys : nil,
      strokeMs: useStroke ? strokeSnapshot?.ms : nil,
      strokeCount: useStroke ? strokeCount : 0
    )
    decoderLock.unlock()
    return scorer
  }

  func keyboardDidPreviewEqualizer(
    text: String,
    deleteLeft: Int,
    deleteRight: Int,
    attach: Bool,
    replaceWord: Bool
  ) {
    guard !text.isEmpty else {
      keyboardDidCancelEqualizer()
      return
    }
    let reqDelL = max(0, deleteLeft)
    let reqDelR = max(0, deleteRight)

    if tunerPreviewActive
      && (reqDelL != tunerPreviewReqDeleteLeft
        || reqDelR != tunerPreviewReqDeleteRight
        || attach != tunerPreviewReqAttach
        || replaceWord != tunerPreviewReqReplaceWord)
    {
      // Anchor changed role or span (e.g. Swap -> Sandhi or Sandhi -> Next): restore cleanly first.
      keyboardDidCancelEqualizer()
    }

    if !tunerPreviewActive {
      var actualDelL = reqDelL
      let actualDelR = reqDelR
      let hadLiveFormPreview =
        session.isComposing
        && replaceWord
        && !composingFormPreview.isEmpty
        && reqDelL == pendingFormMozhi.utf16.count
        && reqDelL != composingFormPreview.utf16.count
      var savedFormPreview = hadLiveFormPreview ? composingFormPreview : ""
      var savedFormMozhi = hadLiveFormPreview ? pendingFormMozhi : ""
      var savedFormKeys = hadLiveFormPreview ? pendingFormKeys : ""
      var savedFormChoice = hadLiveFormPreview ? pendingForm : nil

      keepComposingKeys()
      commitComposing()
      let beforeStr = currentBeforeInput()
      let afterStr = actualDelR > 0 ? currentAfterInput() : ""

      if hadLiveFormPreview && Self.utf16EndsWith(beforeStr, savedFormPreview) {
        actualDelL = savedFormPreview.utf16.count
      } else {
        savedFormPreview = ""
        savedFormMozhi = ""
        savedFormKeys = ""
        savedFormChoice = nil
      }

      // Never mutate text we cannot read back and restore losslessly on Cancel.
      if (actualDelL > 0 && beforeStr.utf16.count < actualDelL)
        || (actualDelR > 0 && afterStr.utf16.count < actualDelR)
      {
        return
      }

      let replacedL = actualDelL > 0 ? Self.utf16Suffix(beforeStr, count: actualDelL) : ""
      let replacedR = actualDelR > 0 ? Self.utf16Prefix(afterStr, count: actualDelR) : ""
      var preservedTrail = ""
      if replaceWord,
         actualDelR == 0,
         let rc = recentCommit,
         !rc.trailing.isEmpty,
         actualDelL == rc.expectedTrailing.utf16.count,
         Self.utf16EndsWith(beforeStr, rc.expectedTrailing)
      {
        preservedTrail = rc.trailing
      }
      let needSpace =
        !attach && !replaceWord && actualDelL == 0 && TextNearCursor.hasWordCharEnding(beforeStr)

      tunerPreviewActive = true
      tunerPreviewText = text
      tunerPreviewAddedSpace = needSpace
      tunerPreviewReplacedLeft = replacedL
      tunerPreviewReplacedRight = replacedR
      tunerPreviewTrailing = preservedTrail
      tunerPreviewReqDeleteLeft = reqDelL
      tunerPreviewReqDeleteRight = reqDelR
      tunerPreviewReqAttach = attach
      tunerPreviewReqReplaceWord = replaceWord
      tunerPreviewSavedFormPreview = savedFormPreview
      tunerPreviewSavedFormMozhi = savedFormMozhi
      tunerPreviewSavedFormKeys = savedFormKeys
      tunerPreviewSavedFormChoice = savedFormChoice

      noteEdit()
      let prefixInsert = (!preservedTrail.isEmpty ? "" : (needSpace ? " " : "")) + text
      replaceRange(
        deleteLeftUtf16: actualDelL,
        deleteRightUtf16: actualDelR,
        insert: prefixInsert,
        insertAfterCursor: preservedTrail
      )
      return
    }

    let prev = tunerPreviewText
    guard text != prev else { return }
    noteEdit()
    tunerPreviewText = text
    replaceDisplayed(prev, with: text, updateComposingDisplay: false)
  }

  func keyboardDidCancelEqualizer() {
    let wasActive = tunerPreviewActive
    let prev = tunerPreviewText
    let addedSpace = tunerPreviewAddedSpace
    let replacedL = tunerPreviewReplacedLeft
    let replacedR = tunerPreviewReplacedRight
    let trail = tunerPreviewTrailing
    resetTunerPreviewState(clearSavedForm: false)
    guard wasActive || !prev.isEmpty else { return }

    noteEdit()
    let before = currentBeforeInput()
    let expectedWithSpace = addedSpace ? (" " + prev) : prev
    var deleteLeftCount = 0
    if !prev.isEmpty {
      if Self.utf16EndsWith(before, expectedWithSpace) {
        deleteLeftCount = expectedWithSpace.utf16.count
      } else if Self.utf16EndsWith(before, prev) {
        deleteLeftCount = prev.utf16.count
      }
    }
    var deleteRightCount = 0
    if deleteLeftCount > 0 && !trail.isEmpty {
      let after = currentAfterInput()
      if Self.utf16StartsWith(after, trail) {
        deleteRightCount = trail.utf16.count
      }
    }
    if deleteLeftCount > 0 || deleteRightCount > 0 {
      replaceRange(
        deleteLeftUtf16: deleteLeftCount,
        deleteRightUtf16: deleteRightCount,
        insert: replacedL,
        insertAfterCursor: replacedR
      )
    }
  }

  func keyboardDidAcceptEqualizer(
    text: String,
    deleteLeft: Int,
    deleteRight: Int,
    attach: Bool,
    replaceWord: Bool
  ) {
    guard !text.isEmpty else { return }
    // Ensure any live preview is restored before applying the atomic final commit (safe no-op if
    // `KeyboardView` already called `keyboardDidCancelEqualizer()`).
    if tunerPreviewActive {
      keyboardDidCancelEqualizer()
    }
    store.phantomHints.markUsed(PhantomHint.equalizer)
    store.syncPhantomHintsIfDirty()

    let matchesRecentTrailingSwap =
      replaceWord
      && deleteRight == 0
      && recentCommit != nil
      && !recentCommit!.trailing.isEmpty
      && deleteLeft == recentCommit!.expectedTrailing.utf16.count
    let matchesCursorSwap = replaceWord && (deleteRight > 0 || activeAltEntryId > 0)
    let isAlt = matchesRecentTrailingSwap || matchesCursorSwap

    let pred = SpacePrediction(
      text: text,
      deleteLeft: max(0, deleteLeft),
      deleteRight: max(0, deleteRight),
      attach: attach,
      replaceWord: replaceWord,
      isAlternate: isAlt,
      display: (attach && !replaceWord) ? ("+" + text) : text,
      score: 0
    )
    keyboardDidCommitSpacePrediction(pred)
  }

  // MARK: - KeyboardViewDelegate: Offline Malayalam Handwriting

  func keyboardDidRecognizeHandwriting(
    strokes: [HandwritingRecognizer.Stroke],
    trimFirstLeadIn: Bool,
    maxResults: Int
  ) -> HandwritingRecognizer.Result {
    guard isTransliterating(), !strokes.isEmpty else { return .empty }
    guard let rec = models.handwriting ?? models.loadHandwritingSync() else { return .empty }

    let before = currentBeforeInput()
    let left = Self.utf16Suffix(before, count: min(8, before.utf16.count))
    let personal = learnWords ? store.handwriting : nil
    let dec = models.decoder
    if let dec {
      decoderLock.lock()
      syncDecoderWordsLocked(dec)
      decoderLock.unlock()
    }
    let result = rec.recognize(
      strokes,
      trimFirstLeadIn: trimFirstLeadIn,
      leftContext: left,
      personal: personal,
      wordScorer: dec,
      maxResults: maxResults
    )
    lastHwCandidates = result.candidates.map(\.text)
    lastHwTopText = result.candidates.first?.text ?? ""
    return result
  }

  func keyboardDidCommitHandwriting(
    _ candidate: HandwritingRecognizer.Candidate,
    embedding: [Float]?,
    replaceAutoGlide: Bool
  ) {
    keyboardDidCancelEqualizer()
    clearCursorAlternates()
    pendingSpaceBeforeTap = false
    guard !candidate.text.isEmpty else { return }

    // When picking a handwriting alternative from the dual strip after an auto-accepted glide,
    // first cleanly undo the auto-accepted glide so the handwritten word replaces it.
    var replacedGlideText = ""
    if replaceAutoGlide && !lastGlidedText.isEmpty {
      let expected = lastGlidedText
      let restore = lastGlideRestore
      pendingChunkLeft = ""
      pendingChunkText = ""
      let curBefore = currentBeforeInput()
      if Self.utf16EndsWith(curBefore, expected) {
        replacedGlideText = expected
        replaceRange(deleteLeftUtf16: expected.utf16.count, insert: restore)
      }
      forgetGlide()
      keyboardView?.clearAutoGlideUndo()
    }

    var text = candidate.text
    let wasTopChoice = (text == lastHwTopText)
    let alternatives = lastHwCandidates

    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    store.phantomHints.markUsed(PhantomHint.handwrite)
    store.phantomHints.recordCommittedMalayalamWord(text, nowMs: Self.uptimeMs())
    store.syncPhantomHintsIfDirty()

    let rawBefore = currentBeforeInput()
    let curOut = activeComposingDisplay()
    let recent = (CACurrentMediaTime() - lastEditTime) <= Self.ownEditSeconds
    let beforeReconciled = TextNearCursor.reconcileLeftWithComposing(
      left: rawBefore,
      prevOut: lastComposingPrevOut,
      curOut: curOut,
      recentOwnEdit: recent
    )

    let dec = models.decoder
    let needSpace =
      dec?.shouldInsertSpaceBeforeHandwriting(beforeReconciled, text)
      ?? Self.fallbackShouldInsertSpaceBeforeHandwriting(left: beforeReconciled, text: text)
    let prevTok = WordCandidateHistory.trailingToken(beforeReconciled)
    let beforeForCap = needSpace ? (beforeReconciled + " ") : beforeReconciled
    let origText = text
    if needSpace || prevTok.isEmpty {
      text = maybeCapitalizeLatin(beforeWord: beforeForCap, text: text)
    }
    let toCommit = needSpace ? (" " + text) : text

    learnEnglishIfEligible(origText, beforeWord: beforeForCap, weight: GlidePersonal.weightChosen)

    suppressInsertDirectUndo = true
    lastInsertDirectRemoved = ""
    insertDirectCore(toCommit, suppressUndo: true)
    suppressInsertDirectUndo = false

    let firstUnit = text.utf16.first ?? 0
    let hwProminent =
      needSpace || text.utf16.count > 1 || !TextNearCursor.isMalayalamCombiningSign(firstUnit)
    let undoRemoved = replacedGlideText.isEmpty ? lastInsertDirectRemoved : replacedGlideText
    pushUndo(removed: undoRemoved, inserted: toCommit, prominent: hwProminent || !replacedGlideText.isEmpty)

    if needSpace {
      wordKeys = ""
      wordKeysKnown = false
      wordGlided = false
      wordDirty = true
    }

    if hwProminent {
      lastGlidedText = toCommit
      lastGlideRestore = ""
      lastGlideAttached = !needSpace && !prevTok.isEmpty
      let fullHwWord = lastGlideAttached ? (prevTok + text) : text
      pendingSpaceBeforeTap = Self.shouldArmAutoSpace(
        dec,
        text: fullHwWord,
        allowUnlistedMultiAkshara: false
      )
    }

    if !fieldProfile.shouldBypassTransliteration && alternatives.count >= 2 {
      let attachedToMl =
        !needSpace
        && !prevTok.isEmpty
        && !TextNearCursor.isMalayalamCombiningSign(firstUnit)
        && (prevTok.utf16.first.map(MalayalamText.isMalayalamBlock) ?? false)
      let normAlts = alternatives.filter { !$0.isEmpty }
      let histId: Int
      let histTexts: [String]
      if attachedToMl {
        let fullAlts = normAlts.map { prevTok + $0 }
        histId = wordHistory.record(start: -1, committed: prevTok + text, rawCandidates: fullAlts)
        histTexts = fullAlts
      } else {
        histId = wordHistory.record(start: -1, committed: text, rawCandidates: normAlts)
        histTexts = normAlts
      }
      recentCommit = RecentWord.buildWordCommitContext(
        committedWord: text,
        expectedTrailing: toCommit,
        attached: attachedToMl,
        rawAlts: normAlts,
        historyTexts: histTexts,
        autoAccepted: false,
        historyEntryId: histId
      )
      if recentCommit != nil {
        refreshSpacePrediction(knownLeft: beforeReconciled + toCommit)
      }
    }

    if learnWords,
       fieldAllowsLearning,
       !fieldProfile.shouldBypassTransliteration,
       let embedding,
       (!wasTopChoice || candidate.probability < 0.78)
    {
      store.observeHandwriting(text, embedding: embedding)
    }
  }

  // MARK: - KeyboardViewDelegate: Undo, Vocabulary & Calibration

  func keyboardDidTapUndo() {
    cancelPhantomHint()
    store.phantomHints.resetBackspaceRun()
    phantomErasingWord = ""
    clearCursorAlternates()
    keyboardView?.clearAutoGlideUndo()
    dropPendingTouch()
    let undoneForm = lastFormCommit
    forgetGlide()

    if session.isComposing {
      let curOut = activeComposingDisplay()
      let restore = composingStartCtx
      resetComposing()
      resetWord()
      noteEdit()
      replaceDisplayed(curOut, with: restore)
      store.phantomHints.markUsed(PhantomHint.undoEdit)
      store.syncPhantomHintsIfDirty()
      syncKeyboardState()
      refreshSpacePrediction()
      return
    }

    guard let entry = undoStack.pop() else {
      syncUndoUi()
      return
    }
    let left = currentBeforeInput()
    guard entry.matches(leftBeforeCursor: left, currentCursor: -1) else {
      undoStack.clear()
      lastUndoPushTime = 0
      syncUndoUi()
      return
    }

    store.phantomHints.markUsed(PhantomHint.undoEdit)
    store.syncPhantomHintsIfDirty()
    pendingChunkLeft = ""
    pendingChunkText = ""
    pendingSpaceWord = ""
    pendingSpacePrevWord = ""
    pendingDrillDownLeft = ""
    pendingDrillDownItems = []

    if entry.removedRight.isEmpty,
       let undoneForm,
       undoneForm.automatic,
       undoneForm.form != FormChooser.mozhi,
       entry.removed == undoneForm.choice.mozhi,
       Self.utf16StartsWith(entry.inserted, undoneForm.text)
    {
      // Rejected auto-chosen reading: remember that these letters stay Mozhi.
      noteFormPick(undoneForm, text: undoneForm.choice.mozhi)
    }

    resetWord()
    noteEdit()

    let delLeft = entry.inserted.utf16.count
    var delRight = entry.insertedRight.utf16.count
    if delRight > 0 {
      let after = currentAfterInput()
      if !Self.utf16StartsWith(after, entry.insertedRight) {
        delRight = 0
      }
    }

    replaceRange(
      deleteLeftUtf16: delLeft,
      deleteRightUtf16: delRight,
      insert: entry.removed,
      insertAfterCursor: entry.removedRight
    )
    let knownLeft =
      (delLeft > 0 && left.utf16.count >= delLeft
        ? Self.utf16DropLast(left, count: delLeft)
        : left) + entry.removed
    syncKeyboardState()
    refreshSpacePrediction(knownLeft: knownLeft)
  }

  func keyboardDidForgetWord(_ word: String) -> Bool {
    guard !word.isEmpty else { return false }
    var removed = store.forgetWord(word)
    if let formKeys = activeFormKeysMatching(word), store.forgetForm(formKeys) {
      removed = true
    }
    if removed {
      store.saveNow()
      if let dec = models.decoder {
        decoderLock.lock()
        syncDecoderWordsLocked(dec)
        decoderLock.unlock()
      }
      refreshSpacePrediction()
    }
    return removed
  }

  func keyboardLearnedWords() -> [PersonalStore.LearnedWord] {
    store.listLearnedWords()
  }

  func keyboardDidForgetAllLearnedWords() {
    pendingChunkLeft = ""
    pendingChunkText = ""
    pendingSpaceWord = ""
    pendingSpacePrevWord = ""
    store.forgetVocabulary()
    resetWord()
    if let dec = models.decoder {
      decoderLock.lock()
      syncDecoderWordsLocked(dec)
      decoderLock.unlock()
    }
    refreshSpacePrediction()
  }

  func keyboardDidResetCalibration() {
    dropPendingTouch()
    store.resetCalibration()
    decoderCalibVersion = -1
    syncCalibration()
  }

  // MARK: - KeyboardViewDelegate: Settings, Height & Config Codes

  func keyboardDidChangeSettings(_ next: KeyboardSettings) {
    let priorityChanged = typingPriority != next.typingPriority
    let barChanged = settings.suggestionBar != next.suggestionBar
    settings = next
    applyTypingSettings(next, replayTipsIfToggledOn: true)
    next.save()
    syncCalibration()
    syncKeyboardState()
    keyboardDidChangeHeight()
    if priorityChanged || barChanged {
      refreshSpacePrediction()
    } else if showTips {
      schedulePhantomIdle()
    }
  }

  func keyboardDidChangeHeight() {
    updateHeightConstraintIfNeeded()
  }

  func keyboardDidSendConfigCode(_ code: String) -> Bool {
    let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    cancelPhantomHint()
    flushPendingTouch()
    forgetGlide()
    endWord()
    commitComposing()

    let before = currentBeforeInput()
    let needsSpace = TextNearCursor.hasWordCharEnding(before)
    let toCommit = needsSpace ? (" " + trimmed) : trimmed
    noteEdit()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(toCommit)
    lastEditTime = CACurrentMediaTime()
    snapshotOwnContext(knownBefore: before + toCommit)
    pushUndo(removed: "", inserted: toCommit, prominent: true)
    syncKeyboardState()
    return true
  }

  func keyboardDidLoadConfigCode() -> String? {
    let selected = currentSelectedText()
    if let res = LookConfigCodec.decodeConfig(selected) {
      return res.matched
    }
    let combined = currentBeforeInput() + currentAfterInput()
    if let res = LookConfigCodec.decodeConfig(combined) {
      return res.matched
    }
    return nil
  }

  // MARK: - KeyboardViewDelegate: PhantomHint Signals

  func keyboardDidNotifyHintActivity() {
    // Distinguish natural end-of-animation completion (`HintPainter.onFinished`) from user touches
    // so repeating pairs of 2 preserve the exact 3s breather and max-batch stop without touching
    // `KeyboardView.swift`.
    let naturalFinish: Bool = {
      guard hintPlayingId != PhantomHint.none else { return false }
      let dur = Double(PhantomHint.durationMs(for: hintPlayingId)) / 1000.0
      return (CACurrentMediaTime() - hintPlayStartTime) >= max(0.2, dur - 0.15)
    }()

    hintPlayingId = PhantomHint.none
    if !naturalFinish {
      store.phantomHints.onUserInteraction()
    }
    schedulePhantomIdle()
  }

  func keyboardDidDismissHint(_ hintId: Int) {
    hintPlayingId = PhantomHint.none
    store.phantomHints.markDismissed(hintId)
    cancelPhantomHint()
    store.syncPhantomHintsIfDirty()
    schedulePhantomIdle()
  }

  func keyboardDidUseHintFeature(_ hintId: Int) {
    hintPlayingId = PhantomHint.none
    store.phantomHints.markUsed(hintId)
    cancelPhantomHint()
    store.syncPhantomHintsIfDirty()
  }

  func keyboardDidToggleShowTips(_ enabled: Bool) {
    showTips = enabled
    settings.showTips = enabled
    settings.save()
    if !enabled {
      cancelPhantomHint()
    } else {
      store.replayPhantomHints()
      schedulePhantomIdle()
    }
  }

  // MARK: - UTF-16 & Monotonic Time Utilities

  private static func uptimeMs() -> Int64 {
    Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
  }

  private static func isAsciiLetter(_ u: UInt16) -> Bool {
    (u >= 65 && u <= 90) || (u >= 97 && u <= 122)
  }

  private static func asciiLowercased(_ s: String) -> String {
    var out: [UInt16] = []
    out.reserveCapacity(s.utf16.count)
    for u in s.utf16 {
      out.append((u >= 65 && u <= 90) ? (u + 32) : u)
    }
    return String(decoding: out, as: UTF16.self)
  }

  private static func utf16Prefix(_ s: String, count: Int) -> String {
    guard count > 0 else { return "" }
    let units = Array(s.utf16)
    let n = min(count, units.count)
    return String(decoding: units[0..<n], as: UTF16.self)
  }

  private static func utf16Suffix(_ s: String, count: Int) -> String {
    guard count > 0 else { return "" }
    let units = Array(s.utf16)
    let n = min(count, units.count)
    return String(decoding: units[(units.count - n)..<units.count], as: UTF16.self)
  }

  private static func utf16DropLast(_ s: String, count: Int) -> String {
    guard count > 0 else { return s }
    let units = Array(s.utf16)
    guard count < units.count else { return "" }
    return String(decoding: units[0..<(units.count - count)], as: UTF16.self)
  }

  private static func utf16DropFirst(_ s: String, count: Int) -> String {
    guard count > 0 else { return s }
    let units = Array(s.utf16)
    guard count < units.count else { return "" }
    return String(decoding: units[count..<units.count], as: UTF16.self)
  }

  private static func utf16EndsWith(_ text: String, _ suffix: String) -> Bool {
    let t = Array(text.utf16)
    let sf = Array(suffix.utf16)
    guard t.count >= sf.count else { return false }
    let off = t.count - sf.count
    for i in 0..<sf.count {
      if t[off + i] != sf[i] { return false }
    }
    return true
  }

  private static func utf16StartsWith(_ text: String, _ prefix: String) -> Bool {
    let t = Array(text.utf16)
    let pf = Array(prefix.utf16)
    guard t.count >= pf.count else { return false }
    for i in 0..<pf.count {
      if t[i] != pf[i] { return false }
    }
    return true
  }
}
