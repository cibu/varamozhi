import UIKit

/// 100% offline iOS Custom Keyboard Extension for Varamozhi Keyboard.
/// Mirrors Android Varamozhi Keyboard v1.6.1 including repositioned-cursor Malayalam context
/// adoption (e.g. `സ|നിൽ` + `u` -> `സുനിൽ`), sticky 4x9 phonetic picker, and full 118/118
/// Malayalam Unicode block symbol panes.
final class KeyboardViewController: UIInputViewController, KeyboardViewDelegate {
  private let session = MozhiSession(engine: .shared)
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
    guard !text.isEmpty else { return }
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(text)
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapSpace() {
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText(" ")
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapBackspace() {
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
    resetComposing()
    lastEditTime = CACurrentMediaTime()
    textDocumentProxy.insertText("\n")
    lastEditTime = CACurrentMediaTime()
  }

  func keyboardDidTapGlobe() {
    resetComposing()
    advanceToNextInputMode()
  }

  func keyboardDidToggleLanguage() {
    resetComposing()
    userMalayalamMode.toggle()
    syncKeyboardState()
  }

  func keyboardDidMoveCursor(_ direction: Int) {
    resetComposing()
    textDocumentProxy.adjustTextPosition(byCharacterOffset: direction)
  }
}
