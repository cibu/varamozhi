import UIKit

/// 100% offline iOS Custom Keyboard Extension for Varamozhi Keyboard.
/// Mirrors Android Varamozhi Keyboard v1.6.1 including repositioned-cursor Malayalam context
/// adoption (e.g. `സ|നിൽ` + `u` -> `സുനിൽ`), sticky 4x9 phonetic picker, and full 118/118
/// Malayalam Unicode block symbol panes.
final class KeyboardViewController: UIInputViewController, KeyboardViewDelegate {
  private let session = MozhiSession(engine: .shared)
  private var glideDecoder: GlideDecoder?
  private var lastGlidedText = ""
  private var lastGlidedWasJoinPrefix = false
  private var keyboardView: KeyboardView!
  private var heightConstraint: NSLayoutConstraint?
  private var userMalayalamMode = true
  private var displayedOutput = ""
  private var lastEditTime: TimeInterval = 0

  override func viewDidLoad() {
    super.viewDidLoad()
    keyboardView = KeyboardView(frame: .zero)
    keyboardView.translatesAutoresizingMaskIntoConstraints = false
    keyboardView.delegate = self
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
      guard let url = Bundle.main.url(forResource: "mozhi_glide_dict", withExtension: "txt"),
            let dec = try? GlideDecoder.load(fromFile: url.path) else { return }
      DispatchQueue.main.async {
        self?.glideDecoder = dec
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
    lastGlidedWasJoinPrefix = false
    keyboardView.refreshTheme()
    syncKeyboardState()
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
      }
    }
    syncKeyboardState()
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
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    guard !text.isEmpty else { return }
    let hasWhitespace = text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) }
    if isTransliterating() && !hasWhitespace {
      if !session.isComposing {
        let hasSelection = !(textDocumentProxy.selectedText ?? "").isEmpty
        if !hasSelection {
          let ctx = MozhiSession.extractTrailingMalayalamContext(
            textDocumentProxy.documentContextBeforeInput)
          if !ctx.isEmpty && MozhiSession.interactsWithContext(engine: session.engine, ctx: ctx, text: text) {
            let out = session.startWithContext(ctx, text: text)
            displayedOutput = ctx
            replaceDisplayed(ctx, with: out)
            return
          }
        }
      }
      let prev = displayedOutput
      let out = session.append(text)
      replaceDisplayed(prev, with: out)
      return
    }
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(text)
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidInsertDirect(_ text: String) {
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    guard !text.isEmpty else { return }
    let attachSign = text.unicodeScalars.first.map(MozhiSession.isMalayalamCombiningSign) ?? false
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
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(" ")
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapBackspace() {
    lastGlidedWasJoinPrefix = false
    if !lastGlidedText.isEmpty {
      let toDelete = lastGlidedText
      lastGlidedText = ""
      lastEditTime = CACurrentMediaTime()
      deleteSuffix(toDelete, expectedPrefixBefore: "")
      lastEditTime = CACurrentMediaTime()
      return
    }
    if session.isComposing {
      let prev = displayedOutput
      session.backspace()
      let next = session.output
      replaceDisplayed(prev, with: next)
      if !session.isComposing {
        resetComposing()
      }
      return
    }
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.deleteBackward()
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapEnter() {
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText("\n")
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapGlobe() {
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    resetComposing()
    advanceToNextInputMode()
  }

  func keyboardDidToggleLanguage() {
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    resetComposing()
    userMalayalamMode.toggle()
    syncKeyboardState()
  }

  func keyboardDidMoveCursor(_ direction: Int) {
    lastGlidedText = ""
    lastGlidedWasJoinPrefix = false
    resetComposing()
    textDocumentProxy.adjustTextPosition(byCharacterOffset: direction)
  }

  func keyboardDidSyncGlideKeyLayout(_ lowerAscii: Character, normX: Float, normY: Float) {
    glideDecoder?.setKeyPosition(lowerAscii, normX: normX, normY: normY)
  }

  func keyboardDidPreviewGlide(
    xs: [Float], ys: [Float], startChar: Character?, endChar: Character?
  ) -> String? {
    guard isTransliterating(), let dec = glideDecoder else { return nil }
    return dec.decode(
      xs: xs, ys: ys, startChar: startChar, endChar: endChar, preferJoin: lastGlidedWasJoinPrefix
    )
  }

  func keyboardDidDecodeGlideCandidates(
    xs: [Float], ys: [Float], startChar: Character?, endChar: Character?, maxResults: Int
  ) -> [GlideDecoder.Candidate] {
    guard isTransliterating() else { return [] }
    if glideDecoder == nil,
       let url = Bundle.main.url(forResource: "mozhi_glide_dict", withExtension: "txt") {
      glideDecoder = try? GlideDecoder.load(fromFile: url.path)
    }
    guard let dec = glideDecoder else { return [] }
    return dec.decodeCandidates(
      xs: xs, ys: ys, startChar: startChar, endChar: endChar,
      preferJoin: lastGlidedWasJoinPrefix, maxResults: maxResults
    )
  }

  func keyboardIsGlideJoinContext() -> Bool {
    Self.hasWordCharEnding(textDocumentProxy.documentContextBeforeInput)
  }

  func keyboardIsGlideJoinPreferred() -> Bool {
    lastGlidedWasJoinPrefix
  }

  func keyboardDidCommitGlideCandidate(_ candidate: GlideDecoder.Candidate, attachNoSpace: Bool) {
    let word = candidate.word
    guard !word.isEmpty else { return }
    resetComposing()
    let before = textDocumentProxy.documentContextBeforeInput
    let hasPrev = Self.hasWordCharEnding(before)
    lastEditTime = CACurrentMediaTime()
    if attachNoSpace && hasPrev {
      // Automatic Malayalam -ം sandhi elision when joining M-class suffixes (കേരളം + ത്തിൽ -> കേരളത്തിൽ).
      if before?.unicodeScalars.last?.value == 0x0D02 && Self.isAnusvaraElidingSuffix(word) {
        textDocumentProxy.deleteBackward()
      }
      textDocumentProxy.insertText(word)
      lastGlidedText = word
    } else if hasPrev {
      let toCommit = " " + word
      textDocumentProxy.insertText(toCommit)
      lastGlidedText = toCommit
    } else {
      textDocumentProxy.insertText(word)
      lastGlidedText = word
    }
    lastEditTime = CACurrentMediaTime()
    lastGlidedWasJoinPrefix = candidate.joinPrefix
  }

  private static func hasWordCharEnding(_ before: String?) -> Bool {
    guard let prev = before?.unicodeScalars.last else { return false }
    let openPunct: Set<UInt32> = [0x28, 0x5B, 0x7B, 0x22, 0x27, 0x2F]
    return !CharacterSet.whitespacesAndNewlines.contains(prev) && !openPunct.contains(prev.value)
  }

  private static func isAnusvaraElidingSuffix(_ word: String) -> Bool {
    if word.hasPrefix("ത്ത") || word.hasPrefix("ങ്ങ") { return true }
    switch word {
    case "മാണ്", "മാണോ", "മായി", "മായിട്ട്", "മെന്ന്", "മില്ല", "മുണ്ട്", "മുള്ള", "മൊക്കെ":
      return true
    default:
      return false
    }
  }
}
