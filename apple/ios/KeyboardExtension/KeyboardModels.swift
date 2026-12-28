import Foundation

/// Lazy, staggered off-main-thread `mmap` model loader for the iOS Keyboard Extension,
/// mirroring Android `KeyboardModels.java` + `ModelFiles.java` (omitting ML Kit and Android voice
/// phoneme lists).
///
/// Design invariants for iOS Keyboard Extensions:
/// - Instant Mozhi typing (`< 5 ms`): `VaramozhiCoreEngine.shared` uses embedded C++ rules and
///   never waits on disk models.
/// - Low dirty RAM (`< 20 MB`): large read-only binaries (`mozhi_glide_model.bin`,
///   `mozhi_translit_model.bin`, `swipe_reader.bin`, `mozhi_handwriting_model.bin`, and
///   `english_quiet_words.bin`) stay in clean file-backed `mmap` pages via `MappedFile`.
/// - Staggered loading: Stage 1 loads core decoding models on a `.userInitiated` serial queue and
///   invokes `onReady` on the main queue; Stage 2 enriches `english_spell_words.txt`,
///   `english_quiet_words.bin`, and `mozhi_spellings.tsv` asynchronously at background priority.
final class KeyboardModels {
  static let shared = KeyboardModels()

  private let lock = NSLock()
  private let loaderQueue = DispatchQueue(
    label: "in.cibu.varamozhi.keyboard.model-loader",
    qos: .userInitiated
  )
  private let extendedQueue = DispatchQueue(
    label: "in.cibu.varamozhi.keyboard.model-loader-extended",
    qos: .utility
  )

  private let preferredBundle: Bundle?
  private let resourceDirectory: URL?

  private var _decoder: GlideDecoder?
  private var _transliterator: Transliterator?
  private var _handwriting: HandwritingRecognizer?
  private var _isReady = false
  private var _isExtendedReady = false
  private var _loadStarted = false
  private var _extendedStarted = false
  private var readyCallbacks: [() -> Void] = []

  init(bundle: Bundle? = nil, resourceDirectory: URL? = nil) {
    self.preferredBundle = bundle
    self.resourceDirectory = resourceDirectory
  }

  /// Offline bilingual glide, tap, and next-word decoder (`nil` until Stage 1 finishes).
  var decoder: GlideDecoder? {
    lock.lock()
    defer { lock.unlock() }
    return _decoder
  }

  /// Offline Joint-Multigram WFST Manglish-to-Malayalam transliterator (`nil` until Stage 1 finishes).
  var transliterator: Transliterator? {
    lock.lock()
    defer { lock.unlock() }
    return _transliterator
  }

  /// Offline `VMH1` Malayalam handwriting CNN recognizer (`nil` until loaded).
  var handwriting: HandwritingRecognizer? {
    lock.lock()
    defer { lock.unlock() }
    return _handwriting
  }

  /// True once Stage 1 core models are loaded and ready for glide, tap, and handwriting use.
  var isReady: Bool {
    lock.lock()
    defer { lock.unlock() }
    return _isReady
  }

  /// True once Stage 2 enrichment (`english_spell_words.txt`, `english_quiet_words.bin`, and
  /// `mozhi_spellings.tsv`) has completed.
  var isExtendedReady: Bool {
    lock.lock()
    defer { lock.unlock() }
    return _isExtendedReady
  }

  /// Starts staggered off-main-thread `mmap` loading if not already started, invoking `onReady` on
  /// the main thread as soon as Stage 1 models are available (immediately if already ready).
  func startLoading(onReady: @escaping () -> Void = {}) {
    lock.lock()
    if _isReady {
      lock.unlock()
      DispatchQueue.main.async(execute: onReady)
      return
    }
    readyCallbacks.append(onReady)
    if _loadStarted {
      lock.unlock()
      return
    }
    _loadStarted = true
    lock.unlock()

    loaderQueue.async { [weak self] in
      guard let self else { return }
      self.loadStage1Sync()
      self.startStage2Async()
    }
  }

  /// Synchronously loads all Stage 1 models (and optionally Stage 2 extended resources) for tests
  /// or immediate on-demand callers. Safe to call multiple times.
  func ensureLoadedSync(includeExtended: Bool = true) {
    loaderQueue.sync {
      if !self.isReady {
        self.loadStage1Sync()
      }
    }
    if includeExtended {
      extendedQueue.sync {
        if !self.isExtendedReady {
          self.loadStage2Sync()
        }
      }
    }
  }

  /// Ensures `handwriting` is loaded synchronously (fast `< 2 ms` `mmap` of 214 KB `VMH1`).
  @discardableResult
  func loadHandwritingSync() -> HandwritingRecognizer? {
    if let existing = handwriting {
      return existing
    }
    return loaderQueue.sync {
      if let existing = self.handwriting {
        return existing
      }
      let loaded = self.readHandwriting()
      self.lock.lock()
      self._handwriting = loaded
      self.lock.unlock()
      return loaded
    }
  }

  // MARK: - Staged `mmap` Loading

  private func loadStage1Sync() {
    let dec = readDecoder()
    let translit = dec?.transliterator ?? readTransliterator()
    let hw = readHandwriting()

    lock.lock()
    if _decoder == nil { _decoder = dec }
    if _transliterator == nil { _transliterator = translit }
    if _handwriting == nil { _handwriting = hw }
    let loadedOk = _decoder != nil
    if loadedOk {
      _isReady = true
    } else {
      // Allow a future `startLoading` call to retry if loading failed transiently.
      _loadStarted = false
    }
    let callbacks = readyCallbacks
    readyCallbacks.removeAll()
    lock.unlock()

    guard loadedOk, !callbacks.isEmpty else { return }
    DispatchQueue.main.async {
      for cb in callbacks {
        cb()
      }
    }
  }

  private func startStage2Async() {
    lock.lock()
    if _extendedStarted || _isExtendedReady || _decoder == nil {
      lock.unlock()
      return
    }
    _extendedStarted = true
    lock.unlock()

    extendedQueue.async { [weak self] in
      self?.loadStage2Sync()
    }
  }

  private func loadStage2Sync() {
    guard let dec = decoder else { return }
    // Load extended English spell vocabulary + quiet words first so tap typing never stalls.
    dec.englishEngine().ensureSpellLoaded()
    if let url = locateResource("mozhi_spellings", withExtension: "tsv"),
       let spellings = try? Spellings.load(contentsOf: url)
    {
      dec.setSpellings(spellings)
    }
    lock.lock()
    _isExtendedReady = true
    lock.unlock()
  }

  // MARK: - Individual Resource Readers

  private func readDecoder() -> GlideDecoder? {
    guard let glideURL = locateResource("mozhi_glide_model", withExtension: "bin"),
          let glideMapped = try? MappedFile(contentsOf: glideURL),
          let made = try? GlideDecoder.load(mappedFile: glideMapped)
    else {
      return nil
    }

    // Wire instant embedded C++ Mozhi transliteration rules.
    made.setMozhiReader { raw in
      VaramozhiCoreEngine.shared.transliterateWord(raw)
    }

    if let swipeURL = locateResource("swipe_reader", withExtension: "bin"),
       let swipeMapped = try? MappedFile(contentsOf: swipeURL),
       let reader = try? SwipeReader.load(mappedFile: swipeMapped)
    {
      made.setSwipeReader(reader)
    }

    if let translit = readTransliterator() {
      made.setTransliterator(translit)
    }

    if let url = locateResource("english_glide_words", withExtension: "txt") {
      try? made.loadEnglishWords(contentsOf: url)
    }
    if let url = locateResource("english_common_words", withExtension: "txt") {
      try? made.loadCommonEnglishWords(contentsOf: url)
    }
    if let url = locateResource("english_bigrams", withExtension: "tsv") {
      try? made.loadEnglishBigrams(contentsOf: url)
    }
    if let url = locateResource("english_pronunciations", withExtension: "tsv") {
      try? made.loadPronunciations(contentsOf: url)
    }
    if let url = locateResource("abbreviations", withExtension: "txt") {
      try? made.loadAbbreviations(contentsOf: url)
    }

    // Lazy loader for extended English spell list + mmap'd quiet words (triggered in Stage 2
    // or on-demand if a query arrives before Stage 2 finishes).
    let spellURL = locateResource("english_spell_words", withExtension: "txt")
    let quietURL = locateResource("english_quiet_words", withExtension: "bin")
    made.setLazySpellLoader { [weak made] in
      guard let made else { return }
      if let spellURL {
        try? made.loadSpellEnglishWords(contentsOf: spellURL)
      }
      if let quietURL, let quietMapped = try? MappedFile(contentsOf: quietURL) {
        try? made.englishEngine().loadQuietWords(from: quietMapped)
      }
    }

    return made
  }

  private func readTransliterator() -> Transliterator? {
    guard let url = locateResource("mozhi_translit_model", withExtension: "bin"),
          let mapped = try? MappedFile(contentsOf: url)
    else {
      return nil
    }
    return try? Transliterator.load(mappedFile: mapped)
  }

  private func readHandwriting() -> HandwritingRecognizer? {
    guard let url = locateResource("mozhi_handwriting_model", withExtension: "bin"),
          let mapped = try? MappedFile(contentsOf: url)
    else {
      return nil
    }
    return try? HandwritingRecognizer.load(mappedFile: mapped)
  }

  // MARK: - Bundle & Directory Resource Discovery

  private func locateResource(_ name: String, withExtension ext: String) -> URL? {
    if let dir = resourceDirectory {
      let candidate = dir.appendingPathComponent("\(name).\(ext)")
      if FileManager.default.fileExists(atPath: candidate.path) {
        return candidate
      }
    }

    var bundles: [Bundle] = []
    if let preferredBundle {
      bundles.append(preferredBundle)
    }
    let own = Bundle(for: KeyboardModels.self)
    if !bundles.contains(where: { $0 === own }) {
      bundles.append(own)
    }
    if !bundles.contains(where: { $0 === Bundle.main }) {
      bundles.append(Bundle.main)
    }

    let subdirs: [String?] = [nil, "Resources"]
    for bundle in bundles {
      for subdir in subdirs {
        if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdir) {
          return url
        }
      }
    }
    return nil
  }
}
