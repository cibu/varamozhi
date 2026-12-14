import CoreText
import UIKit

protocol KeyboardViewDelegate: AnyObject {
  func keyboardDidTapText(_ text: String)
  func keyboardDidInsertDirect(_ text: String)
  func keyboardDidTapSpace()
  func keyboardDidTapBackspace()
  func keyboardDidTapEnter()
  func keyboardDidTapGlobe()
  func keyboardDidToggleLanguage()
  func keyboardDidMoveCursor(_ direction: Int)
  func keyboardDidSyncGlideKeyLayout(_ lowerAscii: Character, normX: Float, normY: Float)
  /// Decodes a finished stroke into new-word and continuation suggestions.
  func keyboardDidDecodeGlide(
    xs: [Float], ys: [Float], startChar: Character?, endChar: Character?, maxResults: Int
  ) -> GlideDecoder.Result
  func keyboardDidCommitGlideCandidate(_ candidate: GlideDecoder.Candidate)
  /// The user changed a setting on the keyboard's own settings page.
  func keyboardDidChangeSettings(_ settings: KeyboardSettings)
  /// The keyboard toggled its inline settings page and needs its height updated.
  func keyboardDidChangeHeight()
  /// How many of the owner's words the keyboard has learned.
  func keyboardLearnedWordCount() -> Int
  /// Forgets every learned word.
  func keyboardDidForgetLearnedWords()
}

/// Compact QWERTY, 4-pane Malayalam symbols, sticky 4x9 diagonal-shaded Malayalam long-press
/// picker, an upward Shift flick, and full-pane glide suggestions. Theme, keycap shape, sizes,
/// colors and fonts come from `KeyboardSettings`, and row layout from `KeyGeometry`; touching and
/// holding `1#൧` opens `SettingsPanel` above the keys as a live preview.
///
/// On the letter and symbol pages a tap counts on the keycap and a little beyond it, not on the
/// whole of the key's share of the keyboard; a glide reads its path from those shares. The
/// letters glided so far are shown by a `GlideSignView` laid over the keys.
final class KeyboardView: UIView {
  weak var delegate: KeyboardViewDelegate?

  private enum Page {
    case alpha, sym1, sym2, sym3, sym4, mlPicker, glidePicker
  }

  private enum ShiftState {
    case off, once, caps
  }

  private enum KeyCode {
    case text, direct, shift, backspace, pageSym1, pageSym2, pageSym3, pageSym4, pageAlpha
    case globe, space, enter, pickerAlt, pickerClose, glideWord, glideJoinToggle, spacer
  }

  private enum GestureState {
    case none, flickUp, glide
  }

  private static let maxGlideCandidates = 24

  /// A tap counts on the keycap and a little beyond it: this share of the cap's height on every
  /// side, and never past the middle of the gap to the next key. A smaller cap asks for a more
  /// exact touch and a larger one forgives more. Example: a round cap 28 across takes taps up to
  /// 4.2 outside its edge.
  static let hitGrow: CGFloat = 0.15

  /// The q key shows ് small at its corner on a cap at least this wide and tall, else ് alone.
  private static let qHintMinSide: CGFloat = 24.5

  /// What the glide letters show while they are being placed in the settings.
  private static let glideSample = "varamozhi"

  /// How solid the sample letters are while they lie over the settings page's own controls.
  private static let ghostStrength: CGFloat = 0.38

  /// Space the glide letters keep from the top and the bottom of the keyboard.
  private static let glideTopMin: CGFloat = 2
  private static let glideBottomMin: CGFloat = 3

  private static let previewBanner = "Preview only (not the active keyboard)"
  private static let previewGlideRow = ["എൻ്റെ", "കേരളത്തിൽ", "മലയാളം", "സുഖം"]
  private static let previewPickerRow = ["ക", "ക്ക", "ഖ", "ക്ഷ", "ക്ര", "ൻ്റ", "\u{00A0}\u{0D47}"]
  private static let previewBannerHeight: CGFloat = 22
  private static let previewSampleRowHeight: CGFloat = 31
  private static let previewSamplesHeight: CGFloat = 2 * 31 + 5 + 8

  // The one flick: a short stroke straight up types the Shift form of the key (t↑ ട്, n↑ ൺ,
  // a↑ ആ, k↑ ക്ക്). Every other movement is a glide, so the two never compete.
  private static let flickUp: [String: MalayalamPickerCatalog.Alt] = [
    "q": .init(label: "ഖ്", text: "Q", direct: false),
    "a": .init(label: "ആ", text: "A", direct: false),
    "e": .init(label: "ഏ", text: "E", direct: false),
    "i": .init(label: "ഈ", text: "I", direct: false),
    "o": .init(label: "ഓ", text: "O", direct: false),
    "u": .init(label: "ഊ", text: "U", direct: false),
    "t": .init(label: "ട്", text: "T", direct: false),
    "d": .init(label: "ഡ്", text: "D", direct: false),
    "n": .init(label: "ൺ", text: "N", direct: false),
    "l": .init(label: "ൾ", text: "L", direct: false),
    "r": .init(label: "ഋ", text: "R", direct: false),
    "s": .init(label: "ശ്", text: "S", direct: false),
    "z": .init(label: "ഴ്", text: "Z", direct: false),
    "k": .init(label: "ക്ക്", text: "K", direct: false),
    "g": .init(label: "ഗ്ഗ്", text: "G", direct: false),
    "c": .init(label: "ച്ച്", text: "C", direct: false),
    "j": .init(label: "ജ്ജ്", text: "J", direct: false),
    "p": .init(label: "പ്പ്", text: "P", direct: false),
    "b": .init(label: "ബ്ബ്", text: "B", direct: false),
    "m": .init(label: "മ്മ്", text: "M", direct: false),
    "v": .init(label: "വ്വ്", text: "V", direct: false),
    "w": .init(label: "വ്വ്", text: "W", direct: false),
    "y": .init(label: "യ്യ്", text: "Y", direct: false),
    "f": .init(label: "ഭ്", text: "F", direct: false),
    "h": .init(label: "\u{00A0}\u{0D03}", text: "H", direct: false),
    "x": .init(label: "ക്സ്", text: "X", direct: false),
  ]

  private final class Key {
    let code: KeyCode
    let value: String
    let label: String
    let pickerKey: String?
    let pickerAlt: MalayalamPickerCatalog.Alt?
    let pickerShade: Float
    let glideCand: GlideDecoder.Candidate?
    let weight: CGFloat
    let special: Bool
    /// A small sign drawn at the cap's upper right when there is room (് on q), or nil.
    var corner: String?
    /// The key itself: as tall as its row and as wide as its slot less the gap.
    var bounds: CGRect = .zero
    /// Where a tap counts for this key: the keycap and a little beyond it.
    var hitBounds: CGRect = .zero
    /// The key's whole share of the keyboard, out to the middle of the gaps around it.
    var cellBounds: CGRect = .zero

    init(
      code: KeyCode,
      value: String = "",
      label: String = "",
      pickerKey: String? = nil,
      pickerAlt: MalayalamPickerCatalog.Alt? = nil,
      pickerShade: Float = -1,
      glideCand: GlideDecoder.Candidate? = nil,
      weight: CGFloat = 1.0,
      special: Bool = false
    ) {
      self.code = code
      self.value = value
      self.label = label
      self.pickerKey = pickerKey
      self.pickerAlt = pickerAlt
      self.pickerShade = pickerShade
      self.glideCand = glideCand
      self.weight = weight
      self.special = special
    }
  }

  private var topPad: CGFloat = 3
  private var bottomPad: CGFloat = 3
  private var sidePad: CGFloat = 3
  private var keyGapX: CGFloat = 3
  private var keyGapY: CGFloat = 6
  private let keyRadius: CGFloat = 5
  private let spaceDragThreshold: CGFloat = 16
  private let spaceStep: CGFloat = 14
  private let longPressDelay: TimeInterval = 0.32
  private let repeatInitialDelay: TimeInterval = 0.38
  private let repeatInterval: TimeInterval = 0.055
  private let doubleTapShiftWindow: TimeInterval = 0.32

  private var palette = KeyboardSettings.palette(theme: .varamozhi, dark: false)
  private(set) var settings = KeyboardSettings()
  private var geo = KeyGeometry()
  private var rows: [[Key]] = []
  private var keyHeight: CGFloat = 44
  private var keysTop: CGFloat = 0
  private var settingsOpen = false
  private var settingsPanel: SettingsPanel?
  private var page: Page = .alpha
  private var pickerBaseKey: String?
  private var pickerJustOpened = false
  private var glideResult = GlideDecoder.Result.empty
  private var glideCandidates: [GlideDecoder.Candidate] = []
  private var glideCanAttach = false
  private var glideAttachMode = false
  /// The last auto-accepted glide result so a single Backspace reopens its candidate pane.
  private var lastAutoGlideResult: GlideDecoder.Result?
  private var lastAutoGlideAttachMode = false
  private var draggingGlideSign = false
  private var glideDragOffset: CGPoint = .zero
  private var shiftState: ShiftState = .off
  private var lastShiftTapTime: TimeInterval = 0
  private var malayalamMode = true
  private var showGlobeKey = true
  private var returnTitle = "↵"

  private var activeTouch: UITouch?
  private var activeKey: Key?
  private var spaceDragging = false
  private var spaceAnchorX: CGFloat = 0
  private var backspaceRepeated = false
  private var longPressTimer: Timer?
  private var backspaceTimer: Timer?
  private let feedback = UIImpactFeedbackGenerator(style: .light)

  // Flick & Glide gesture state
  private var gestureStartKey: Key?
  /// True when the touch began on a keycap; one that began between caps can only glide.
  private var gestureFromCap = false
  private var gestureDownPt: CGPoint = .zero
  private var lastTouchPt: CGPoint = .zero
  private var gesturePathLen: CGFloat = 0
  private var gestureState: GestureState = .none
  private var activeFlickAlt: MalayalamPickerCatalog.Alt?
  private var glidePxPts: [CGPoint] = []
  private var glideNormX: [Float] = []
  private var glideNormY: [Float] = []
  private var glideKeyAt: [Character?] = []
  private var glideTimes: [TimeInterval] = []
  private var glideVisitedKeys = Set<String>()
  private var glidePreviewText: String?
  private var lastUnitW: CGFloat = 36
  // The glide letters are a view of their own, which outlives the touch so that it can fade away.
  private var glideSign: GlideSignView?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = true
    contentMode = .redraw
    recomputeGeometry(width: frame.width)
    refreshTheme()
    rebuildKeys()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    isMultipleTouchEnabled = true
    contentMode = .redraw
    recomputeGeometry(width: 0)
    refreshTheme()
    rebuildKeys()
  }

  deinit {
    cancelTimers()
  }

  private func geometry(forWidth width: CGFloat) -> KeyGeometry {
    var g = KeyGeometry()
    let basis = Float(width > 0 ? width : 390)
    g.compute(
      profile: .iphone,
      keycap: settings.keycap.rawValue,
      keyHeightDp: settings.keyHeight,
      rowGapDp: settings.rowGap,
      bottomGapDp: settings.bottomGap,
      widthPx: basis,
      density: 1
    )
    return g
  }

  private func recomputeGeometry(width: CGFloat) {
    geo = geometry(forWidth: width)
    topPad = CGFloat(geo.topPad)
    bottomPad = CGFloat(geo.bottomGap)
    sidePad = CGFloat(geo.sidePad)
    keyGapX = CGFloat(geo.gapX)
    keyGapY = CGFloat(geo.rowGap)
    keyHeight = CGFloat(geo.capH)
  }

  private func screenHeight() -> CGFloat {
    if let h = window?.windowScene?.screen.bounds.height, h > 0 { return h }
    if let h = window?.screen.bounds.height, h > 0 { return h }
    return 844
  }

  private func settingsPreviewHeight() -> CGFloat {
    let room = screenHeight() * 0.82 - SettingsPanel.height
    return max(120, min(304, room))
  }

  func preferredHeight(forWidth width: CGFloat) -> CGFloat {
    if settingsOpen {
      return ceil(SettingsPanel.height + settingsPreviewHeight())
    }
    return ceil(CGFloat(geometry(forWidth: width).height))
  }

  func refreshTheme() {
    palette = settings.palette(dark: isDarkMode)
    backgroundColor = palette.tray
    setNeedsDisplay()
    refreshGlideSignLook()
  }

  func clearAutoGlideUndo() {
    lastAutoGlideResult = nil
  }

  private func openGlidePicker(_ result: GlideDecoder.Result, attachMode: Bool) {
    glideResult = result
    // The toggle beside × switches between continuing the word and starting a new one.
    glideCanAttach = !result.join.isEmpty && !result.space.isEmpty
    glideAttachMode = attachMode
    glideCandidates = glideAttachMode ? result.join : result.space
    page = .glidePicker
    rebuildKeys()
    layoutKeys(width: bounds.width)
    setNeedsDisplay()
  }

  /// Applies settings loaded at start or changed on the settings page.
  func applySettings(_ next: KeyboardSettings) {
    settings = next
    refreshTheme()
    recomputeGeometry(width: bounds.width)
    rebuildKeys()
    layoutKeys(width: bounds.width)
    setNeedsDisplay()
    if let sign = glideSign, sign.isShowing {
      placeGlideSign()
    }
  }

  private func openSettings() {
    cancelTouchState()
    lastAutoGlideResult = nil
    if settingsPanel == nil {
      settingsPanel = SettingsPanel(host: self)
    }
    settingsOpen = true
    pickerJustOpened = true
    page = .alpha
    shiftState = .off
    pickerBaseKey = nil
    glideResult = .empty
    glideCandidates = []
    glideCanAttach = false
    glideAttachMode = false
    rebuildKeys()
    layoutKeys(width: bounds.width)
    delegate?.keyboardDidChangeHeight()
    setNeedsDisplay()
    if settingsPanel?.showsGlideLetters == true {
      // The Glide tab was left open: its sample letters come back with it.
      showGlideSign(Self.glideSample)
    }
  }

  private func closeSettings() {
    guard settingsOpen else { return }
    settingsOpen = false
    settingsPanel?.cancelTouch()
    fadeGlideSign()
    rebuildKeys()
    layoutKeys(width: bounds.width)
    delegate?.keyboardDidChangeHeight()
    setNeedsDisplay()
  }

  func updateState(malayalam: Bool, showGlobe: Bool, returnKeyType: UIReturnKeyType) {
    let nextReturn = Self.returnLabel(for: returnKeyType)
    if malayalamMode == malayalam && showGlobeKey == showGlobe && returnTitle == nextReturn {
      return
    }
    malayalamMode = malayalam
    showGlobeKey = showGlobe
    returnTitle = nextReturn
    if !malayalam && (page == .mlPicker || page == .glidePicker) {
      page = .alpha
      pickerBaseKey = nil
      pickerJustOpened = false
      lastAutoGlideResult = nil
      glideResult = .empty
      glideCandidates = []
      glideCanAttach = false
      glideAttachMode = false
    }
    rebuildKeys()
    layoutKeys(width: bounds.width)
    setNeedsDisplay()
  }

  func exitMalayalamPicker() {
    closeSettings()
    lastAutoGlideResult = nil
    if page == .mlPicker || page == .glidePicker || pickerBaseKey != nil
      || !glideCandidates.isEmpty
    {
      page = .alpha
      pickerBaseKey = nil
      pickerJustOpened = false
      glideResult = .empty
      glideCandidates = []
      glideCanAttach = false
      glideAttachMode = false
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    }
  }

  func resetShift() {
    if shiftState != .off {
      shiftState = .off
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
      refreshTheme()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.width > 0 {
      recomputeGeometry(width: bounds.width)
      if page == .glidePicker {
        rebuildKeys()
      }
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
      if let sign = glideSign, sign.isShowing {
        // The keyboard changed size under letters that are on show (the settings page opening
        // or closing, the phone turning): they keep their place over the keys.
        placeGlideSign()
      }
    }
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      removeGlideSign()
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      restoreGlideLetters()
    }
  }

  private static func returnLabel(for type: UIReturnKeyType) -> String {
    switch type {
    case .search, .google, .yahoo: return "Search"
    case .go: return "Go"
    case .send: return "Send"
    case .next: return "Next"
    case .done: return "Done"
    default: return "↵"
    }
  }

  // MARK: - Key Construction

  private func makeAlphaKey(_ base: String, upper: Bool) -> Key {
    let ch = upper ? base.uppercased() : base
    if malayalamMode && MalayalamPickerCatalog.hasKey(base) {
      let key = Key(code: .text, value: ch, label: ch, pickerKey: base)
      if base == "q" && !upper {
        // q types the virama, as ` does, and the sign rides on the key as a reminder.
        key.corner = "\u{00A0}\u{0D4D}"
      }
      return key
    }
    return Key(code: .text, value: ch, label: ch)
  }

  private func buildMalayalamPickerRows() {
    guard let base = pickerBaseKey else { return }
    let matrix = MalayalamPickerCatalog.buildMatrix(for: base)
    let closeStartCol = MalayalamPickerCatalog.gridCols - MalayalamPickerCatalog.closeSpanCols
    for r in 0..<MalayalamPickerCatalog.gridRows {
      var row: [Key] = []
      row.reserveCapacity(MalayalamPickerCatalog.gridCols)
      for c in 0..<MalayalamPickerCatalog.gridCols {
        if r == MalayalamPickerCatalog.gridRows - 1 && c == closeStartCol {
          row.append(
            Key(
              code: .pickerClose,
              weight: CGFloat(MalayalamPickerCatalog.closeSpanCols),
              special: true
            ))
          break
        }
        if let tile = matrix[r][c] {
          row.append(
            Key(
              code: .pickerAlt,
              label: tile.alt.label,
              pickerAlt: tile.alt,
              pickerShade: tile.shade,
              weight: 1.0,
              special: false
            ))
        }
      }
      rows.append(row)
    }
  }

  private func makeSimpleRow(_ values: [String]) -> [Key] {
    values.map { Key(code: .text, value: $0, label: $0) }
  }

  private func makeDirectRow(_ values: [String]) -> [Key] {
    values.map { Key(code: .direct, value: $0, label: SymbolPanes.displayLabelForDirect($0)) }
  }

  private func makeSymbolThirdRow(switchCode: KeyCode, switchLabel: String, values: [String]) -> [Key] {
    var row: [Key] = [Key(code: switchCode, label: switchLabel, weight: 1.5, special: true)]
    for s in values {
      row.append(
        Key(
          code: .direct,
          value: s,
          label: SymbolPanes.displayLabelForDirect(s),
          weight: 0.778
        ))
    }
    row.append(Key(code: .backspace, weight: 1.5, special: true))
    return row
  }

  private func buildGlidePickerRows() {
    let totalRows = MalayalamPickerCatalog.gridRows
    let closeWeight: CGFloat = 1.6
    let toggleWeight: CGFloat = glideCanAttach ? 1.6 : 0.0
    let rightControls = closeWeight + toggleWeight
    let width = bounds.width > 0 ? bounds.width : 390
    let usableW = width - 2 * sidePad
    let unitW = max(28, usableW / 10.0)
    let measureSize = min(16.0, CGFloat(geo.glyphBasis) * 0.45)

    let count = glideCandidates.count
    let labels: [String] = glideCandidates.map { cand in
      glideAttachMode ? ("\u{2026}" + cand.text) : cand.text
    }
    let desiredW: [CGFloat] = labels.map { label in
      let textW = settings.attributedLabel(label, size: measureSize, color: palette.ink).size().width
      let units = (textW + 14) / unitW
      return max(1.85, min(4.6, units))
    }

    var rowIndices: [[Int]] = Array(repeating: [], count: totalRows)
    var cursor = 0
    for r in 0..<totalRows where cursor < count {
      let budget: CGFloat = (r == totalRows - 1) ? (10.0 - rightControls) : 10.0
      let minItems = (r == totalRows - 1) ? 1 : 2
      var used: CGFloat = 0
      while cursor < count {
        let w = desiredW[cursor]
        if !rowIndices[r].isEmpty && rowIndices[r].count >= minItems && used + w > budget + 0.35 {
          break
        }
        rowIndices[r].append(cursor)
        used += w
        cursor += 1
        if used >= budget - 0.15 { break }
      }
    }

    if count >= 4 && count <= 8 && rowIndices[totalRows - 1].isEmpty {
      rowIndices = Array(repeating: [], count: totalRows)
      let perRow = max(1, (count + totalRows - 1) / totalRows)
      var idx = 0
      for r in 0..<totalRows where idx < count {
        let cap = (r == totalRows - 1) ? max(1, perRow - 1) : perRow
        for _ in 0..<cap where idx < count {
          rowIndices[r].append(idx)
          idx += 1
        }
      }
      while idx < count {
        rowIndices[totalRows - 1].append(idx)
        idx += 1
      }
    }

    for r in 0..<totalRows {
      let idxs = rowIndices[r]
      var row: [Key] = []
      let rowWeightSum = idxs.reduce(CGFloat(0)) { $0 + desiredW[$1] }
      let targetSpan: CGFloat = (r == totalRows - 1) ? (10.0 - rightControls) : 10.0
      var acc: CGFloat = 0
      for (pos, i) in idxs.enumerated() {
        let w = rowWeightSum > 0 ? (desiredW[i] / rowWeightSum) * targetSpan : targetSpan
        let midXFrac = Float((acc + w * 0.5) / 10.0)
        let shade: Float = (r == 0 && pos == 0)
          ? 0.0
          : max(0.0, min(1.0, (Float(r) / Float(totalRows - 1)) * 0.62 + midXFrac * 0.48))
        let cand = glideCandidates[i]
        row.append(
          Key(
            code: .glideWord,
            value: cand.text,
            label: labels[i],
            pickerShade: shade,
            glideCand: cand,
            weight: w
          )
        )
        acc += w
      }
      if r == totalRows - 1 {
        if row.isEmpty {
          row.append(Key(code: .spacer, weight: 10.0 - rightControls, special: true))
        }
        if glideCanAttach {
          row.append(Key(code: .glideJoinToggle, weight: toggleWeight, special: true))
        }
        row.append(Key(code: .pickerClose, weight: closeWeight, special: true))
      } else if row.isEmpty {
        row.append(Key(code: .spacer, weight: 10.0, special: true))
      }
      rows.append(row)
    }
  }

  private func rebuildKeys() {
    rows.removeAll(keepingCapacity: true)
    if page == .mlPicker {
      buildMalayalamPickerRows()
      return
    }
    if page == .glidePicker {
      buildGlidePickerRows()
      return
    }
    switch page {
    case .alpha:
      let upper = shiftState != .off
      rows.append(SymbolPanes.row1Alpha.map { makeAlphaKey($0, upper: upper) })

      var r2: [Key] = [Key(code: .text, value: ":", label: ":", weight: 0.5, special: true)]
      r2.append(contentsOf: SymbolPanes.row2Alpha.map { makeAlphaKey($0, upper: upper) })
      r2.append(Key(code: .text, value: "-", label: "-", weight: 0.5, special: true))
      rows.append(r2)

      var r3: [Key] = [Key(code: .shift, weight: 1.5, special: true)]
      r3.append(contentsOf: SymbolPanes.row3Alpha.map { makeAlphaKey($0, upper: upper) })
      r3.append(Key(code: .backspace, weight: 1.5, special: true))
      rows.append(r3)

    case .sym1:
      rows.append(makeSimpleRow(SymbolPanes.row1Digits))
      rows.append(makeSimpleRow(SymbolPanes.sym1Row2))
      var r3: [Key] = [Key(code: .pageSym2, label: "%₹൧", weight: 1.5, special: true)]
      for s in SymbolPanes.sym1Row3 {
        r3.append(Key(code: .text, value: s, label: s, weight: 0.778))
      }
      r3.append(Key(code: .backspace, weight: 1.5, special: true))
      rows.append(r3)

    case .sym2:
      rows.append(makeDirectRow(SymbolPanes.sym2MlDigits))
      rows.append(makeSimpleRow(SymbolPanes.sym2Signs))
      rows.append(makeSymbolThirdRow(switchCode: .pageSym3, switchLabel: "൰൳൘", values: SymbolPanes.sym2Row3))

    case .sym3:
      rows.append(makeDirectRow(SymbolPanes.sym3Row1))
      rows.append(makeDirectRow(SymbolPanes.sym3Row2))
      rows.append(
        makeSymbolThirdRow(
          switchCode: .pageSym4, switchLabel: "൹ൠ൏", values: SymbolPanes.sym3Row3))

    case .sym4:
      rows.append(makeDirectRow(SymbolPanes.sym4Row1))
      rows.append(makeDirectRow(SymbolPanes.sym4Row2))
      rows.append(makeSymbolThirdRow(switchCode: .pageSym1, switchLabel: "1#൧", values: SymbolPanes.sym4Row3))

    case .mlPicker, .glidePicker:
      break
    }

    let bottom: [Key] = [
      Key(
        code: page == .alpha ? .pageSym1 : .pageAlpha,
        label: page == .alpha ? "1#൧" : "abc",
        weight: 1.25,
        special: true
      ),
      Key(
        code: .globe,
        label: showGlobeKey ? "" : (malayalamMode ? "En" : "മ"),
        weight: 1.0,
        special: true
      ),
      Key(code: .text, value: ",", label: ",", weight: 0.85, special: true),
      Key(code: .space, value: " ", label: malayalamMode ? "വരമൊഴി" : "English", weight: 3.6),
      Key(code: .text, value: "?", label: "?", weight: 0.85, special: true),
      Key(code: .text, value: ".", label: ".", weight: 0.85, special: true),
      Key(code: .enter, label: returnTitle, weight: 1.6, special: true),
    ]
    rows.append(bottom)
  }

  private func layoutKeys(width: CGFloat) {
    guard width > 0 else { return }
    let usableW = width - 2 * sidePad
    lastUnitW = max(1, (usableW - 9 * keyGapX) / 10.0)
    let rowPitch = max(1, keyHeight + keyGapY)
    keysTop = settingsOpen ? (preferredHeight(forWidth: width) - CGFloat(geo.height)) : 0
    var y = keysTop + topPad
    for (r, row) in rows.enumerated() {
      let totalWeight = row.reduce(CGFloat(0)) { $0 + $1.weight }
      let gaps = CGFloat(max(0, row.count - 1)) * keyGapX
      let unitW = (usableW - gaps) / max(1, totalWeight)
      var x = sidePad
      for (c, key) in row.enumerated() {
        let kw = unitW * key.weight
        key.bounds = CGRect(x: x, y: y, width: kw, height: keyHeight)
        let hitLeft = c == 0 ? -24 : x - keyGapX / 2
        let hitRight = c == row.count - 1 ? width + 24 : x + kw + keyGapX / 2
        let hitTop = r == 0 ? -24 : y - keyGapY / 2
        let hitBottom = r == rows.count - 1 ? max(bounds.height, y + keyHeight + bottomPad) + 48 : y + keyHeight + keyGapY / 2
        key.cellBounds = CGRect(
          x: hitLeft, y: hitTop, width: hitRight - hitLeft, height: hitBottom - hitTop)
        if page == .alpha, let pk = key.pickerKey, pk.count == 1, let ch = pk.first, ch >= "a", ch <= "z" {
          let nx = Float((key.bounds.midX - sidePad) / max(1, lastUnitW + keyGapX))
          let ny = Float((key.bounds.midY - keysTop - topPad - keyHeight * 0.5) / rowPitch)
          delegate?.keyboardDidSyncGlideKeyLayout(ch, normX: nx, normY: ny)
        }
        x += kw + keyGapX
      }
      if (page == .mlPicker || page == .glidePicker) && r == rows.count - 1
        && row.count >= 2
      {
        let closeKey = row[row.count - 1]
        let prevKey = row[row.count - 2]
        if closeKey.code == .pickerClose {
          let bias = keyGapX * 0.5
          closeKey.cellBounds = CGRect(
            x: closeKey.cellBounds.minX - bias,
            y: closeKey.cellBounds.minY,
            width: closeKey.cellBounds.width + bias,
            height: closeKey.cellBounds.height
          )
          prevKey.cellBounds = CGRect(
            x: prevKey.cellBounds.minX,
            y: prevKey.cellBounds.minY,
            width: prevKey.cellBounds.width - bias,
            height: prevKey.cellBounds.height
          )
        }
      }
      // On the letter and symbol pages a tap must land on the keycap or just beside it. The
      // pickers show words and letters on tiles that fill their cells, so there the cell counts.
      let tiles = page == .mlPicker || page == .glidePicker
      let shape = settings.keycap
      for key in row {
        if tiles {
          key.hitBounds = key.cellBounds
          continue
        }
        let cap = capRect(for: key, shape: shape)
        let grow = Self.hitGrow * cap.height
        let cell = key.cellBounds
        let left = max(cell.minX, cap.minX - grow)
        let top = max(cell.minY, cap.minY - grow)
        let right = min(cell.maxX, cap.maxX + grow)
        let bottom = min(cell.maxY, cap.maxY + grow)
        key.hitBounds = CGRect(x: left, y: top, width: right - left, height: bottom - top)
      }
      y += keyHeight + keyGapY
    }
  }

  /// The key a tap at this point types: the one whose keycap, grown a little, holds it.
  private func findKey(at pt: CGPoint) -> Key? {
    for row in rows {
      for key in row where key.code != .spacer && key.hitBounds.contains(pt) {
        return key
      }
    }
    return nil
  }

  /// The key whose share of the keyboard holds this point: how a glide reads its path.
  private func findKeyLoose(at pt: CGPoint) -> Key? {
    for row in rows {
      for key in row where key.code != .spacer && key.cellBounds.contains(pt) {
        return key
      }
    }
    return nil
  }

  // MARK: - Touch Handling

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first else { return }
    if settingsOpen {
      pickerJustOpened = false
      let pt = touch.location(in: self)
      activeTouch = touch
      if settingsPanel?.showsGlideLetters == true {
        if let sign = glideSign, sign.isShowing, sign.frame.insetBy(dx: -8, dy: -8).contains(pt) {
          draggingGlideSign = true
          glideDragOffset = CGPoint(x: sign.frame.midX - pt.x, y: sign.frame.midY - pt.y)
          feedback.impactOccurred()
          return
        }
        if pt.y >= SettingsPanel.height {
          draggingGlideSign = true
          glideDragOffset = .zero
          moveGlideSign(to: pt)
          return
        }
      }
      draggingGlideSign = false
      settingsPanel?.handleTouch(.began, at: pt)
      return
    }
    if activeTouch != nil, let prev = activeKey,
       !pickerJustOpened, page != .mlPicker, page != .glidePicker,
       !spaceDragging, gestureState == .none,
       prev.code != .backspace, prev.code != .shift {
      commitKey(prev)
    }
    cancelTouchState()
    let pt = touch.location(in: self)
    activeTouch = touch
    lastTouchPt = pt
    spaceAnchorX = pt.x
    let key = findKey(at: pt)
    // A glide may begin between two keycaps: the key whose cell it is starts the glide, though
    // a tap there types nothing.
    let start = key ?? findKeyLoose(at: pt)
    gestureFromCap = key != nil
    if let k = start, page == .alpha, malayalamMode, shiftState == .off,
       k.code == .text, k.pickerKey != nil {
      gestureStartKey = k
      gestureDownPt = pt
      appendGlidePoint(pt, under: k)
    }
    switchActiveKey(key, anchorX: pt.x)
    if key != nil {
      feedback.impactOccurred()
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    if settingsOpen {
      if pickerJustOpened { return }
      guard let touch = activeTouch, touches.contains(touch) else { return }
      let pt = touch.location(in: self)
      if draggingGlideSign {
        moveGlideSign(to: CGPoint(x: pt.x + glideDragOffset.x, y: pt.y + glideDragOffset.y))
        return
      }
      settingsPanel?.handleTouch(.moved, at: pt)
      return
    }
    guard let touch = activeTouch, touches.contains(touch) else { return }
    let pt = touch.location(in: self)
    lastTouchPt = pt
    if pickerJustOpened { return }

    if let key = activeKey, key.code == .space {
      let dx = pt.x - spaceAnchorX
      if !spaceDragging && abs(dx) >= spaceDragThreshold {
        spaceDragging = true
        cancelTimers()
        spaceAnchorX = pt.x
      }
      if spaceDragging {
        var stepDx = pt.x - spaceAnchorX
        while abs(stepDx) >= spaceStep {
          let dir = stepDx > 0 ? 1 : -1
          delegate?.keyboardDidMoveCursor(dir)
          feedback.impactOccurred()
          spaceAnchorX += CGFloat(dir) * spaceStep
          stepDx = pt.x - spaceAnchorX
        }
      }
      return
    }
    if activeKey?.code == .backspace { return }
    if let key = activeKey, key.code == .pickerClose {
      let slop: CGFloat = 18
      if key.bounds.insetBy(dx: -slop, dy: -slop).contains(pt) {
        return
      }
    }
    if handleAlphaGestureMove(pt) {
      return
    }
    // A finger that rolls off its keycap keeps the key while it stays in that key's cell.
    if let key = activeKey, key.cellBounds.contains(pt) {
      return
    }

    let moved = pt.y >= -16 ? findKey(at: pt) : nil
    if moved !== activeKey {
      switchActiveKey(moved, anchorX: pt.x)
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    if settingsOpen {
      if pickerJustOpened {
        pickerJustOpened = false
        activeTouch = nil
        draggingGlideSign = false
        return
      }
      guard let touch = activeTouch, touches.contains(touch) else { return }
      activeTouch = nil
      if draggingGlideSign {
        draggingGlideSign = false
        return
      }
      settingsPanel?.handleTouch(.ended, at: touch.location(in: self))
      return
    }
    guard let touch = activeTouch, touches.contains(touch) else { return }
    if pickerJustOpened {
      pickerJustOpened = false
      activeTouch = nil
      activeKey = nil
      setNeedsDisplay()
      return
    }
    if gestureState == .glide && glideNormX.count >= 2 {
      let upPt = touch.location(in: self)
      let endKey = upPt.y >= -16 ? findKeyLoose(at: upPt) : nil
      if let lastPt = glidePxPts.last, hypot(upPt.x - lastPt.x, upPt.y - lastPt.y) >= 1 {
        appendGlidePoint(upPt, under: endKey)
      }
      let startChar = Self.letterChar(of: gestureStartKey)
      let endChar = Self.letterChar(of: endKey)
      let xs = glideNormX
      let ys = glideNormY
      cancelTouchState()
      let result = delegate?.keyboardDidDecodeGlide(
        xs: xs, ys: ys, startChar: startChar, endChar: endChar, maxResults: Self.maxGlideCandidates
      ) ?? .empty
      if !result.isEmpty {
        let attachMode = result.space.isEmpty || (result.preferJoin && !result.join.isEmpty)
        let list = attachMode ? result.join : result.space
        if settings.autoAcceptGlide && result.autoAccept, let first = list.first {
          lastAutoGlideResult = result
          lastAutoGlideAttachMode = attachMode
          feedback.impactOccurred()
          delegate?.keyboardDidCommitGlideCandidate(first)
          releaseOneShotShift()
        } else {
          lastAutoGlideResult = nil
          feedback.impactOccurred()
          openGlidePicker(result, attachMode: attachMode)
        }
      }
      return
    }
    if gestureState == .flickUp, let picked = activeFlickAlt {
      lastAutoGlideResult = nil
      cancelTouchState()
      feedback.impactOccurred()
      if picked.direct {
        delegate?.keyboardDidInsertDirect(picked.text)
      } else {
        delegate?.keyboardDidTapText(picked.text)
      }
      releaseOneShotShift()
      return
    }
    let released = activeKey
    let skip = spaceDragging || backspaceRepeated
    cancelTouchState()
    if let released, !skip {
      commitKey(released)
    }
  }

  private func handleAlphaGestureMove(_ pt: CGPoint) -> Bool {
    guard let startKey = gestureStartKey, page == .alpha, malayalamMode, let base = startKey.pickerKey else {
      return false
    }
    let prevPt = glidePxPts.last ?? gestureDownPt
    let seg = hypot(pt.x - prevPt.x, pt.y - prevPt.y)
    if seg >= 3 {
      gesturePathLen += seg
      let under = pt.y >= -16 ? findKeyLoose(at: pt) : nil
      appendGlidePoint(pt, under: under)
    }
    let dx = pt.x - gestureDownPt.x
    let dy = pt.y - gestureDownPt.y
    let absDx = abs(dx)
    let absDy = abs(dy)
    let dist = hypot(dx, dy)

    if dist >= 14 || gesturePathLen >= 16 {
      longPressTimer?.invalidate()
      longPressTimer = nil
    }

    if gestureState == .glide {
      updateGlidePreview()
      setNeedsDisplay()
      return true
    }

    // A flick is a short, straight stroke upward. Anything else that travels is a glide. A touch
    // that began between two keycaps can only glide.
    let upward = dy < 0 && absDy >= 1.5 * absDx
    let straight = gesturePathLen <= dist * 1.24 + 5
    let candFlick: MalayalamPickerCatalog.Alt? = upward && gestureFromCap ? Self.flickUp[base] : nil
    let briskOffEdge = straight && candFlick != nil && pt.y < topPad

    let maxFlickDist = (keyHeight + keyGapY) * 1.3
    let inFlickRange = dist >= 18 && (briskOffEdge || dist <= maxFlickDist)

    // Glide once the stroke goes further than one row, touches 3+ keys, bends, or heads in
    // any direction but up.
    let enterGlide = !briskOffEdge && (
      gesturePathLen > maxFlickDist * 1.08
        || glideVisitedKeys.count >= 3
        || (dist >= 24 && (!straight || candFlick == nil) && pt.y >= -8)
    )

    if enterGlide {
      gestureState = .glide
      activeFlickAlt = nil
      activeKey = nil
      updateGlidePreview()
      setNeedsDisplay()
      return true
    }

    if straight && inFlickRange, let flick = candFlick {
      if gestureState != .flickUp || activeFlickAlt != flick {
        gestureState = .flickUp
        activeFlickAlt = flick
        // The glide letters show a flick too: the capital of the key.
        showGlideSign(flick.text)
        setNeedsDisplay()
      }
      return true
    }

    if dist < 18 && gestureState != .none {
      gestureState = .none
      activeFlickAlt = nil
      fadeGlideSign()
      setNeedsDisplay()
      return true
    }
    // While undecided between 12 and 24 points, avoid jumping onto a neighboring key.
    return dist >= 12
  }

  private func appendGlidePoint(_ pt: CGPoint, under: Key?) {
    if let pk = under?.pickerKey, pk.count == 1, let ch = pk.first, ch >= "a", ch <= "z" {
      glideVisitedKeys.insert(pk)
    }
    if glidePxPts.count >= 160 {
      var newPts = [glidePxPts[0]]
      var newX = [glideNormX[0]]
      var newY = [glideNormY[0]]
      var newKeys = [glideKeyAt[0]]
      var newTimes = [glideTimes[0]]
      var i = 2
      while i < glidePxPts.count {
        newPts.append(glidePxPts[i])
        newX.append(glideNormX[i])
        newY.append(glideNormY[i])
        newKeys.append(glideKeyAt[i])
        newTimes.append(glideTimes[i])
        i += 2
      }
      glidePxPts = newPts
      glideNormX = newX
      glideNormY = newY
      glideKeyAt = newKeys
      glideTimes = newTimes
    }
    let rowPitch = max(1, keyHeight + keyGapY)
    glidePxPts.append(pt)
    glideNormX.append(Float((pt.x - sidePad) / max(1, lastUnitW + keyGapX)))
    glideNormY.append(Float((pt.y - keysTop - topPad - keyHeight * 0.5) / rowPitch))
    glideKeyAt.append(Self.letterChar(of: under))
    glideTimes.append(CACurrentMediaTime())
  }

  private static func letterChar(of key: Key?) -> Character? {
    guard let key, key.code == .text, let pk = key.pickerKey, pk.count == 1,
          let ch = pk.first, ch >= "a", ch <= "z" else {
      return nil
    }
    return ch
  }

  private func updateGlidePreview() {
    guard !glidePxPts.isEmpty else { return }
    let letters = buildGlidedLetterPreview()
    if !letters.isEmpty && letters != glidePreviewText {
      glidePreviewText = letters
      showGlideSign(letters)
    }
  }

  /// Builds the live Latin letter trace (start key + turning/dwell keys + current key under finger)
  /// shown by the glide letters while gliding.
  private func buildGlidedLetterPreview() -> String {
    var out = ""
    var lastEmitted: Character? = nil
    if let startChar = Self.letterChar(of: gestureStartKey) {
      out.append(startChar)
      lastEmitted = startChar
    }

    let n = glidePxPts.count
    if n >= 3 {
      let armDist = 18.0
      let minArm = 10.0
      let minCornerSpacing = 20.0
      let minAngleRad = 36.0 * Double.pi / 180.0

      var angles = Array(repeating: 0.0, count: n)
      for i in 1..<(n - 1) {
        let ix = Double(glidePxPts[i].x)
        let iy = Double(glidePxPts[i].y)
        var a = i - 1
        while a > 0 && hypot(ix - Double(glidePxPts[a].x), iy - Double(glidePxPts[a].y)) < armDist {
          a -= 1
        }
        var b = i + 1
        while b < n - 1 && hypot(Double(glidePxPts[b].x) - ix, Double(glidePxPts[b].y) - iy) < armDist {
          b += 1
        }
        let v1x = ix - Double(glidePxPts[a].x)
        let v1y = iy - Double(glidePxPts[a].y)
        let v2x = Double(glidePxPts[b].x) - ix
        let v2y = Double(glidePxPts[b].y) - iy
        let n1 = hypot(v1x, v1y)
        let n2 = hypot(v2x, v2y)
        if n1 < minArm || n2 < minArm { continue }
        let cosV = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (n1 * n2)))
        angles[i] = acos(cosV)
      }

      var mark = Array(repeating: false, count: n)
      var lastMarkX = Double(glidePxPts[0].x)
      var lastMarkY = Double(glidePxPts[0].y)
      for i in 1..<(n - 1) {
        let ix = Double(glidePxPts[i].x)
        let iy = Double(glidePxPts[i].y)
        if angles[i] >= minAngleRad && angles[i] >= angles[i - 1] && angles[i] >= angles[i + 1]
            && hypot(ix - lastMarkX, iy - lastMarkY) >= minCornerSpacing {
          mark[i] = true
          lastMarkX = ix
          lastMarkY = iy
        }
      }

      // Also capture deliberate dwells (>= 80ms on a collinear key without turning).
      var runStart = 1
      while runStart < n - 1 {
        let k = glideKeyAt[runStart]
        var runEnd = runStart
        while runEnd + 1 < n - 1 && glideKeyAt[runEnd + 1] == k {
          runEnd += 1
        }
        if k != nil && (glideTimes[runEnd] - glideTimes[runStart]) >= 0.08 {
          mark[runStart] = true
        }
        runStart = runEnd + 1
      }

      for i in 1..<(n - 1) where mark[i] {
        if let k = glideKeyAt[i], k != lastEmitted {
          out.append(k)
          lastEmitted = k
        }
      }
    }

    let under = lastTouchPt.y >= -16 ? findKeyLoose(at: lastTouchPt) : nil
    if let curChar = Self.letterChar(of: under), curChar != lastEmitted {
      out.append(curChar)
    }

    if out.count > 24 {
      return String(out.suffix(24))
    }
    return out
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    if settingsOpen {
      pickerJustOpened = false
      activeTouch = nil
      draggingGlideSign = false
      settingsPanel?.handleTouch(.cancelled, at: .zero)
      return
    }
    cancelTouchState()
  }

  /// Repositions the sample glide letters directly on the keyboard to the dragged center point.
  private func moveGlideSign(to center: CGPoint) {
    let stage = makeGlideStage()
    guard stage.width > 0, stage.height > 0 else { return }
    let tx = max(0, min(1, center.x / stage.width))
    let ty = max(0, min(1, (center.y - keysTop) / stage.height))
    let gx = Int((tx * CGFloat(KeyboardSettings.glidePosMax)).rounded())
    let gy = Int((ty * CGFloat(KeyboardSettings.glidePosMax)).rounded())
    if gx != settings.glideX || gy != settings.glideY {
      var next = settings
      next.glideX = gx
      next.glideY = gy
      settingsPanelDidChange(next)
    }
  }

  private func switchActiveKey(_ key: Key?, anchorX: CGFloat) {
    cancelTimers()
    activeKey = key
    spaceAnchorX = anchorX
    if let key {
      if key.code == .backspace {
        backspaceTimer = Timer.scheduledTimer(withTimeInterval: repeatInitialDelay, repeats: false) { [weak self] _ in
          guard let self, self.activeKey?.code == .backspace else { return }
          self.lastAutoGlideResult = nil
          self.backspaceRepeated = true
          self.feedback.impactOccurred()
          self.delegate?.keyboardDidTapBackspace()
          self.backspaceTimer = Timer.scheduledTimer(withTimeInterval: self.repeatInterval, repeats: true) { [weak self] _ in
            guard let self, self.activeKey?.code == .backspace else { return }
            self.feedback.impactOccurred()
            self.delegate?.keyboardDidTapBackspace()
          }
        }
      } else if key.code == .globe {
        longPressTimer = Timer.scheduledTimer(withTimeInterval: longPressDelay + 0.1, repeats: false) { [weak self] _ in
          guard let self, self.activeKey?.code == .globe else { return }
          self.cancelTouchState()
          self.feedback.impactOccurred()
          self.delegate?.keyboardDidToggleLanguage()
        }
      } else if key.code == .pageSym1 || key.code == .pageAlpha {
        let held = key.code
        longPressTimer = Timer.scheduledTimer(withTimeInterval: longPressDelay + 0.12, repeats: false) { [weak self] _ in
          guard let self, self.activeKey?.code == held else { return }
          self.feedback.impactOccurred()
          self.openSettings()
        }
      } else if let pk = key.pickerKey {
        longPressTimer = Timer.scheduledTimer(withTimeInterval: longPressDelay, repeats: false) { [weak self] _ in
          guard let self, self.activeKey?.pickerKey == pk else { return }
          self.pickerBaseKey = pk
          self.pickerJustOpened = true
          self.page = .mlPicker
          self.activeKey = nil
          self.cancelTimers()
          self.feedback.impactOccurred()
          self.rebuildKeys()
          self.layoutKeys(width: self.bounds.width)
          self.setNeedsDisplay()
        }
      }
    }
    setNeedsDisplay()
  }

  private func cancelTimers() {
    longPressTimer?.invalidate()
    longPressTimer = nil
    backspaceTimer?.invalidate()
    backspaceTimer = nil
  }

  private func cancelTouchState() {
    cancelTimers()
    fadeGlideSign()
    activeTouch = nil
    activeKey = nil
    pickerJustOpened = false
    spaceDragging = false
    backspaceRepeated = false
    gestureStartKey = nil
    gestureState = .none
    activeFlickAlt = nil
    gesturePathLen = 0
    glidePxPts.removeAll(keepingCapacity: true)
    glideNormX.removeAll(keepingCapacity: true)
    glideNormY.removeAll(keepingCapacity: true)
    glideKeyAt.removeAll(keepingCapacity: true)
    glideTimes.removeAll(keepingCapacity: true)
    glideVisitedKeys.removeAll(keepingCapacity: true)
    glidePreviewText = nil
    setNeedsDisplay()
  }

  private func commitKey(_ key: Key) {
    if key.code != .backspace {
      lastAutoGlideResult = nil
    }
    switch key.code {
    case .text:
      delegate?.keyboardDidTapText(key.value)
      releaseOneShotShift()
    case .direct:
      delegate?.keyboardDidInsertDirect(key.value)
    case .shift:
      handleShiftTap()
    case .backspace:
      if let recover = lastAutoGlideResult {
        let recoverAttach = lastAutoGlideAttachMode
        lastAutoGlideResult = nil
        delegate?.keyboardDidTapBackspace()
        openGlidePicker(recover, attachMode: recoverAttach)
      } else {
        delegate?.keyboardDidTapBackspace()
      }
    case .pageSym1:
      page = .sym1; rebuildKeys(); layoutKeys(width: bounds.width); setNeedsDisplay()
    case .pageSym2:
      page = .sym2; rebuildKeys(); layoutKeys(width: bounds.width); setNeedsDisplay()
    case .pageSym3:
      page = .sym3; rebuildKeys(); layoutKeys(width: bounds.width); setNeedsDisplay()
    case .pageSym4:
      page = .sym4; rebuildKeys(); layoutKeys(width: bounds.width); setNeedsDisplay()
    case .pageAlpha:
      page = .alpha; rebuildKeys(); layoutKeys(width: bounds.width); setNeedsDisplay()
    case .globe:
      if showGlobeKey {
        delegate?.keyboardDidTapGlobe()
      } else {
        delegate?.keyboardDidToggleLanguage()
      }
    case .space:
      delegate?.keyboardDidTapSpace()
    case .enter:
      delegate?.keyboardDidTapEnter()
    case .pickerAlt:
      page = .alpha
      pickerBaseKey = nil
      if let alt = key.pickerAlt {
        if alt.direct {
          delegate?.keyboardDidInsertDirect(alt.text)
        } else {
          delegate?.keyboardDidTapText(alt.text)
        }
        releaseOneShotShift()
      }
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    case .glideWord:
      page = .alpha
      glideResult = .empty
      glideCandidates = []
      glideCanAttach = false
      glideAttachMode = false
      if let cand = key.glideCand {
        delegate?.keyboardDidCommitGlideCandidate(cand)
        releaseOneShotShift()
      }
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    case .glideJoinToggle:
      if glideCanAttach && page == .glidePicker {
        glideAttachMode.toggle()
        glideCandidates = glideAttachMode ? glideResult.join : glideResult.space
        feedback.impactOccurred()
        rebuildKeys()
        layoutKeys(width: bounds.width)
        setNeedsDisplay()
      }
    case .pickerClose:
      exitMalayalamPicker()
    case .spacer:
      break
    }
  }

  private func releaseOneShotShift() {
    if shiftState == .once {
      shiftState = .off
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    }
  }

  private func handleShiftTap() {
    let now = CACurrentMediaTime()
    if shiftState == .off {
      shiftState = .once
      lastShiftTapTime = now
    } else if shiftState == .once && (now - lastShiftTapTime) <= doubleTapShiftWindow {
      shiftState = .caps
    } else {
      shiftState = .off
    }
    rebuildKeys()
    layoutKeys(width: bounds.width)
    setNeedsDisplay()
  }

  // MARK: - Glide letters

  /// The keyboard's own area as the place the glide letters can be put, measured from the top
  /// of the keys. At 100 percent the letters are a bar as wide as the keys and as tall as one
  /// row, and until they are placed the bar lies across the space-bar row.
  private func makeGlideStage() -> KeyboardSettings.GlideStage {
    var stage = KeyboardSettings.GlideStage()
    let bottomRowTop = topPad + 3 * (keyHeight + keyGapY)
    stage.width = bounds.width
    stage.height = CGFloat(geo.height)
    stage.baseW = max(1, bounds.width - 2 * sidePad)
    stage.baseH = keyHeight
    stage.autoX = bounds.width / 2
    stage.autoY = bottomRowTop + keyHeight / 2
    stage.edge = sidePad
    stage.topMin = Self.glideTopMin
    // Never more than the room there is under the space bar, so that a bar of the usual size
    // in its usual place lies exactly on that row.
    stage.bottomMin = min(
      Self.glideBottomMin, max(0, stage.height - bottomRowTop - keyHeight))
    return stage
  }

  /// Shows the glide letters at full strength where the owner put them: the letters passed so
  /// far, the capital of a flicked key, or a sample while they are being placed.
  private func showGlideSign(_ letters: String) {
    guard window != nil, bounds.width > 0 else { return }
    let sign: GlideSignView
    if let existing = glideSign {
      sign = existing
    } else {
      sign = GlideSignView(frame: .zero)
      addSubview(sign)
      glideSign = sign
    }
    sign.show(letters)
    placeGlideSign()
  }

  /// Puts the glide letters where the settings say, in the keyboard's present colors and font.
  private func placeGlideSign() {
    guard let sign = glideSign else { return }
    sign.setLook(
      background: palette.actionBg, ink: palette.actionInk, settings: settings,
      baseHeight: keyHeight)
    let stage = makeGlideStage()
    let h = settings.glideSignHeight(in: stage)
    let maxW = max(1, stage.width - 2 * stage.edge)
    let wantW = sign.preferredWidth(forHeight: h, maxWidth: maxW)
    let signFrame =
      settings.glideSignRect(in: stage, desiredWidth: wantW).offsetBy(dx: 0, dy: keysTop)
    sign.frame = signFrame
    // While the settings page is open it covers the upper rows of the keys. Sample letters
    // whose place is over the page's controls are shown see-through, so the controls stay
    // readable.
    let overPage = settingsOpen && signFrame.maxY > 0 && signFrame.minY < SettingsPanel.height
    sign.setStrength(overPage ? Self.ghostStrength : 1)
    sign.setNeedsDisplay()
  }

  /// Gives letters that are on show the keyboard's present colors.
  private func refreshGlideSignLook() {
    if let sign = glideSign, sign.isShowing {
      placeGlideSign()
    }
  }

  /// Lets the glide letters fade away, if they are on show and not already going. The sample on
  /// the Glide tab of the settings stays for as long as that tab is open.
  private func fadeGlideSign() {
    if settingsOpen && settingsPanel?.showsGlideLetters == true { return }
    glideSign?.fadeAway()
  }

  private func removeGlideSign() {
    glideSign?.removeNow()
  }

  /// Takes the glide letters away at once: the keyboard is being hidden.
  func dismissGlideLetters() {
    removeGlideSign()
  }

  /// The keyboard is on show again: the sample letters of a Glide tab that was left open come
  /// back with it.
  func restoreGlideLetters() {
    if settingsOpen && settingsPanel?.showsGlideLetters == true {
      showGlideSign(Self.glideSample)
    }
  }

  // MARK: - Drawing

  override func draw(_ rect: CGRect) {
    guard let ctx = UIGraphicsGetCurrentContext() else { return }
    palette.tray.setFill()
    ctx.fill(bounds)

    palette.topBorder.setFill()
    ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 1))

    // Under the settings page only whole rows are shown; a row the page or banner would cut is left out.
    let firstVisibleTop: CGFloat = settingsOpen ? (SettingsPanel.height + Self.previewBannerHeight + 2) : -.infinity
    for row in rows {
      guard let first = row.first, first.bounds.minY >= firstVisibleTop else { continue }
      for key in row {
        drawKey(key, in: ctx)
      }
    }
    if settingsOpen {
      if settingsPanel?.showsTouchAreas == true {
        drawTouchAreas(firstVisibleTop: firstVisibleTop)
      }
      let sampleStartY = keysTop - Self.previewSamplesHeight
      drawPreviewSampleRows(startY: sampleStartY, minTop: firstVisibleTop, in: ctx)
      drawPreviewBanner(top: SettingsPanel.height, in: ctx)
      settingsPanel?.draw(in: ctx, width: bounds.width)
    }
    if gestureState == .glide && glidePxPts.count >= 2 {
      drawGlideTrail(in: ctx)
    } else if gestureState == .flickUp,
              let flick = activeFlickAlt, let startKey = gestureStartKey {
      let badgeTop = max(topPad + 2, startKey.bounds.minY - 38)
      drawFloatingBadge(
        text: "↑ \(flick.label)",
        anchorX: startKey.bounds.midX,
        topY: badgeTop,
        in: ctx
      )
    }
  }

  /// Clear non-interactive banner so users never mistake the look preview for the active keyboard.
  private func drawPreviewBanner(top: CGFloat, in ctx: CGContext) {
    let h = Self.previewBannerHeight
    KeyboardSettings.blend(palette.tray, palette.trayInk, t: 0.06).setFill()
    ctx.fill(CGRect(x: 0, y: top, width: bounds.width, height: h))
    palette.topBorder.setFill()
    ctx.fill(CGRect(x: 0, y: top, width: bounds.width, height: 1))
    ctx.fill(CGRect(x: 0, y: top + h - 1, width: bounds.width, height: 1))
    let color = KeyboardSettings.blend(palette.trayInk, palette.tray, t: 0.34)
    drawText(
      Self.previewBanner,
      in: CGRect(x: 8, y: top, width: max(10, bounds.width - 16), height: h),
      size: 11.5,
      color: color,
      strong: false,
      ctx: ctx
    )
  }

  /// Draws two sample shaded Malayalam candidate and long-press rows above the preview keys so
  /// users can inspect their Malayalam font, bold weight, theme gradient, and appearance live.
  private func drawPreviewSampleRows(startY: CGFloat, minTop: CGFloat, in ctx: CGContext) {
    let padX = sidePad
    let gapX: CGFloat = 4
    let rowH = Self.previewSampleRowHeight
    let rowGap: CGFloat = 5
    let usableW = max(1, bounds.width - 2 * padX)
    let radius = settings.keycap == .circle ? rowH / 2 : keyRadius
    let sampleRows = [Self.previewGlideRow, Self.previewPickerRow]
    let shadeStarts: [Float] = [0.0, 0.48]
    let shadeEnds: [Float] = [0.44, 0.96]
    for r in 0..<sampleRows.count {
      let y = startY + 4 + CGFloat(r) * (rowH + rowGap)
      if y < minTop { continue }
      let items = sampleRows[r]
      let tileW = (usableW - CGFloat(items.count - 1) * gapX) / CGFloat(items.count)
      for i in 0..<items.count {
        let frac: Float = items.count <= 1 ? 0 : Float(i) / Float(items.count - 1)
        let shade = shadeStarts[r] + (shadeEnds[r] - shadeStarts[r]) * frac
        let bg = pickerFill(shade: shade)
        let fg = blendColor(palette.pickerInkNear, palette.pickerInkFar, t: CGFloat(shade))
        let tile = CGRect(x: padX + CGFloat(i) * (tileW + gapX), y: y, width: tileW, height: rowH)
        palette.keyShadow.setFill()
        UIBezierPath(roundedRect: tile.offsetBy(dx: 0, dy: 1), cornerRadius: radius).fill()
        bg.setFill()
        UIBezierPath(roundedRect: tile, cornerRadius: radius).fill()
        let baseSize: CGFloat = r == 0 ? 14.5 : 16.0
        drawText(items[i], in: tile, size: baseSize, color: fg, strong: false, ctx: ctx)
      }
    }
  }

  /// Outlines where a tap counts for each key, so that the size sliders show what they do.
  private func drawTouchAreas(firstVisibleTop: CGFloat) {
    palette.accentBg.withAlphaComponent(0.5).setStroke()
    for row in rows {
      guard let first = row.first, first.bounds.minY >= firstVisibleTop else { continue }
      for key in row where key.code != .spacer {
        let outline = UIBezierPath(
          roundedRect: key.hitBounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5)
        outline.lineWidth = 1
        outline.stroke()
      }
    }
  }

  private func drawGlideTrail(in ctx: CGContext) {
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let start = max(1, glidePxPts.count - 36)
    let span = max(1, glidePxPts.count - start)
    for i in start..<glidePxPts.count {
      let frac = CGFloat(i - start + 1) / CGFloat(span)
      palette.accentBg.withAlphaComponent(0.18 + 0.72 * frac).setStroke()
      ctx.setLineWidth(2.2 + 4.8 * frac)
      ctx.beginPath()
      ctx.move(to: glidePxPts[i - 1])
      ctx.addLine(to: glidePxPts[i])
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  /// A small badge centered on `anchorX`, kept inside the keyboard's left and right edges.
  private func drawFloatingBadge(text: String, anchorX: CGFloat, topY: CGFloat, in ctx: CGContext) {
    let attr = settings.attributedLabel(text, size: 18, color: palette.accentInk, strong: true)
    let size = attr.size()
    let w = min(bounds.width - 24, max(44, size.width + 24))
    let h: CGFloat = 34
    let left = max(8, min(bounds.width - w - 8, anchorX - w / 2))
    let box = CGRect(x: left, y: topY, width: w, height: h)
    let path = UIBezierPath(roundedRect: box, cornerRadius: 8)
    palette.accentBg.setFill()
    path.fill()
    let drawRect = CGRect(
      x: box.minX + (box.width - size.width) / 2,
      y: box.minY + (box.height - size.height) / 2,
      width: size.width,
      height: size.height
    )
    attr.draw(in: drawRect)
  }

  private func blendColor(_ a: UIColor, _ b: UIColor, t: CGFloat) -> UIColor {
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    let c = max(0, min(1, t))
    return UIColor(
      red: r1 + (r2 - r1) * c,
      green: g1 + (g2 - g1) * c,
      blue: b1 + (b2 - b1) * c,
      alpha: a1 + (a2 - a1) * c
    )
  }

  private func pickerFill(shade: Float) -> UIColor {
    let s = CGFloat(max(0, min(1, shade)))
    return s <= 0.5
      ? blendColor(palette.pickerNear, palette.pickerMid, t: s * 2)
      : blendColor(palette.pickerMid, palette.pickerFar, t: (s - 0.5) * 2)
  }

  /// Minimum height-to-width ratio kept by portrait rectangular letter keys when shrunk.
  private static let rectMinAspect: CGFloat = 1.45

  /// The drawn keycap of a key. Round and square caps stay as wide as they are tall and never
  /// wider than a letter slot; rectangular caps keep a tall Gboard-like portrait proportion even
  /// when the user lowers the key height slider; wider keys match the side margin.
  private func capRect(for key: Key, shape: KeyboardSettings.Keycap) -> CGRect {
    let b = key.bounds
    if shape == .rect {
      let tile = key.pickerShade >= 0 || key.code == .pickerClose || key.code == .glideJoinToggle
      let capMaxW = CGFloat(geo.capMaxW)
      if !tile && capMaxW <= CGFloat(geo.square) * 1.15 {
        let targetW = min(capMaxW, b.height / Self.rectMinAspect)
        if targetW < capMaxW - 0.01 {
          if key.weight <= 1.05 {
            let w = min(targetW, b.width)
            return CGRect(x: b.midX - w / 2, y: b.minY, width: w, height: b.height)
          }
          let margin = max(0, (capMaxW - targetW) / 2)
          let halfW = max(targetW / 2, b.width / 2 - margin)
          return CGRect(x: b.midX - halfW, y: b.minY, width: halfW * 2, height: b.height)
        }
      }
      return b
    }
    guard shape == .circle || shape == .square else { return b }
    let capMaxW = CGFloat(geo.capMaxW)
    let d = min(b.height, capMaxW)
    if key.weight <= 1.05 {
      let side = min(d, b.width)
      return CGRect(x: b.midX - side / 2, y: b.midY - side / 2, width: side, height: side)
    }
    let margin = max(0, (capMaxW - d) / 2)
    let halfW = max(d / 2, b.width / 2 - margin)
    return CGRect(x: b.midX - halfW, y: b.midY - d / 2, width: halfW * 2, height: d)
  }

  private func drawKey(_ key: Key, in ctx: CGContext) {
    if key.code == .spacer { return }
    let pressed = (key === activeKey)
    // Pages whose key colors carry meaning (the shaded pickers) always keep a keycap.
    let shaded = key.pickerShade >= 0 || key.code == .pickerClose || key.code == .glideJoinToggle
    let shape = settings.keycap
    let bare = shape == .bare && !shaded
    let r = capRect(for: key, shape: shape)
    let radius = shape == .circle ? r.height / 2 : keyRadius

    let bg: UIColor
    if pressed {
      bg = palette.keyPressed
    } else if key.code == .enter {
      bg = palette.actionBg
    } else if key.code == .shift && shiftState != .off {
      bg = palette.accentBg
    } else if key.code == .pickerClose {
      bg = palette.pickerCloseBg
    } else if (key.code == .pickerAlt || key.code == .glideWord) && key.pickerShade >= 0 {
      bg = pickerFill(shade: key.pickerShade)
    } else if key.special {
      bg = palette.specialBg
    } else {
      bg = palette.keyBg
    }

    let marked = pressed || key.code == .enter || (key.code == .shift && shiftState != .off)
    let fg = (bare && !marked) ? palette.trayInk : palette.ink
    if bare {
      // No keycaps: only a pressed key, the action key and an active Shift show a shape.
      if marked {
        bg.setFill()
        UIBezierPath(roundedRect: r, cornerRadius: keyRadius).fill()
      } else if key.code == .space {
        // The space bar still needs to be findable: a thin rule marks where it is.
        palette.keyShadow.setFill()
        ctx.fill(CGRect(x: r.minX + 10, y: r.maxY - 7, width: max(0, r.width - 20), height: 1.5))
      }
    } else {
      palette.keyShadow.setFill()
      UIBezierPath(roundedRect: r.offsetBy(dx: 0, dy: 1), cornerRadius: radius).fill()
      bg.setFill()
      UIBezierPath(roundedRect: r, cornerRadius: radius).fill()
    }

    switch key.code {
    case .shift:
      drawShiftIcon(in: r, ctx: ctx, color: shiftState != .off ? palette.accentInk : fg)
    case .backspace:
      drawBackspaceIcon(in: r, ctx: ctx, color: fg)
    case .globe where showGlobeKey:
      drawGlobeIcon(in: r, ctx: ctx, color: fg)
    case .pickerClose:
      drawCloseIcon(in: r, ctx: ctx, color: palette.pickerCloseInk)
    case .glideJoinToggle:
      // The key shows what a tap switches to, not what is listed now.
      drawJoinToggleIcon(in: r, ctx: ctx, color: fg, toJoin: !glideAttachMode)
    default:
      drawLabel(for: key, in: r, ctx: ctx, bare: bare, pressed: pressed, fg: fg, bg: bg)
    }
  }

  private func drawLabel(
    for key: Key, in rect: CGRect, ctx: CGContext, bare: Bool, pressed: Bool, fg: UIColor,
    bg: UIColor
  ) {
    let text = key.label
    guard !text.isEmpty else { return }

    let color: UIColor
    if key.code == .enter {
      color = pressed ? palette.ink : palette.actionInk
    } else if key.code == .space {
      color = (bare && !pressed) ? blendColor(palette.trayInk, palette.tray, t: 0.42) : palette.mutedInk
    } else if (key.code == .pickerAlt || key.code == .glideWord) && key.pickerShade >= 0 {
      color = blendColor(palette.pickerInkNear, palette.pickerInkFar, t: CGFloat(key.pickerShade))
    } else {
      color = fg
    }

    let glyphBasis = CGFloat(geo.glyphBasis)
    let textScale = min(1, glyphBasis / max(1, CGFloat(geo.square)))
    var fontSize: CGFloat = (key.weight < 0.7 ? 16 : 19) * textScale
    var strong = false
    if key.code == .space {
      fontSize = 13.5 * textScale
    } else if key.code == .enter {
      fontSize = (text.count > 1 ? 13 : 19) * textScale
      strong = true
    } else if key.code == .pageSym1 || key.code == .pageSym2 || key.code == .pageSym3
      || key.code == .pageSym4 || key.code == .pageAlpha || key.code == .globe {
      fontSize = (text.count >= 4 ? 11.5 : 13.5) * textScale
      strong = true
    } else if key.code == .glideWord {
      fontSize = min(16.0, glyphBasis * 0.45)
    } else if key.code == .pickerAlt {
      fontSize = (text.count >= 3 ? 14 : 16.5) * textScale
    } else if key.code == .direct {
      fontSize = 16.5 * textScale
    }
    if let corner = key.corner {
      drawLabelWithCorner(
        text, corner: corner, in: rect, size: fontSize, color: color, capColor: bg, ctx: ctx)
      return
    }
    drawText(text, in: rect, size: fontSize, color: color, strong: strong, ctx: ctx)
  }

  /// The q key: q with the sign it types (്) small at its upper right, or the sign alone on a
  /// cap too small for both.
  private func drawLabelWithCorner(
    _ text: String, corner: String, in rect: CGRect, size: CGFloat, color: UIColor,
    capColor: UIColor, ctx: CGContext
  ) {
    if min(rect.width, rect.height) < Self.qHintMinSide {
      drawText(corner, in: rect, size: size, color: color, strong: false, ctx: ctx)
      return
    }
    // Both are placed from the size of the letter, so the pair looks the same on every shape
    // of cap: the letter a little left of the middle, the sign up beside its shoulder.
    drawText(
      text, in: rect.offsetBy(dx: -size * 0.1, dy: size * 0.03), size: size, color: color,
      strong: false, ctx: ctx)
    drawText(
      corner, in: rect.offsetBy(dx: size * 0.42, dy: -size * 0.36), size: size * 0.8,
      color: blendColor(color, capColor, t: 0.2), strong: false, ctx: ctx)
  }

  /// Draws `text` centered in `rect` in the chosen fonts, shrinking it to fit the width.
  private func drawText(
    _ text: String, in rect: CGRect, size fontSize: CGFloat, color: UIColor, strong: Bool,
    ctx: CGContext
  ) {
    let maxW = rect.width - 4
    // Optically center NBSP-prefixed combining marks using tight ink bounds so invisible NBSP
    // advance width never shifts signs off-center or shrinks them unnecessarily.
    if text.unicodeScalars.first?.value == 0x00A0 && text.unicodeScalars.count > 1 {
      func makeLine(_ size: CGFloat) -> CTLine {
        CTLineCreateWithAttributedString(
          settings.attributedLabel(text, size: size, color: color, strong: strong, forCoreText: true))
      }
      ctx.saveGState()
      ctx.translateBy(x: rect.midX, y: rect.midY)
      ctx.scaleBy(x: 1, y: -1)
      ctx.textMatrix = .identity
      ctx.textPosition = .zero
      var line = makeLine(fontSize)
      var imgBounds = CTLineGetImageBounds(line, ctx)
      if imgBounds.width > maxW && maxW > 6 {
        let scale = max(0.65, maxW / imgBounds.width)
        line = makeLine(fontSize * scale)
        imgBounds = CTLineGetImageBounds(line, ctx)
      }
      if !imgBounds.isEmpty {
        ctx.textPosition = CGPoint(x: -imgBounds.midX, y: -imgBounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return
      }
      ctx.restoreGState()
    }

    var attr = settings.attributedLabel(text, size: fontSize, color: color, strong: strong)
    var size = attr.size()
    if size.width > maxW && maxW > 6 {
      let scale = max(0.65, maxW / size.width)
      attr = settings.attributedLabel(text, size: fontSize * scale, color: color, strong: strong)
      size = attr.size()
    }
    let drawRect = CGRect(
      x: rect.minX + (rect.width - size.width) / 2,
      y: rect.minY + (rect.height - size.height) / 2,
      width: size.width,
      height: size.height
    )
    attr.draw(in: drawRect)
  }

  private func drawShiftIcon(in r: CGRect, ctx: CGContext, color: UIColor) {
    let cx = r.midX
    let cy = r.midY
    let s = min(8.0, CGFloat(geo.glyphBasis) * 0.22)
    ctx.saveGState()
    color.setStroke()
    color.setFill()
    ctx.setLineWidth(1.8)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx, y: cy - s))
    ctx.addLine(to: CGPoint(x: cx + s, y: cy + 1))
    ctx.addLine(to: CGPoint(x: cx + s * 0.42, y: cy + 1))
    ctx.addLine(to: CGPoint(x: cx + s * 0.42, y: cy + s * 0.85))
    ctx.addLine(to: CGPoint(x: cx - s * 0.42, y: cy + s * 0.85))
    ctx.addLine(to: CGPoint(x: cx - s * 0.42, y: cy + 1))
    ctx.addLine(to: CGPoint(x: cx - s, y: cy + 1))
    ctx.closePath()
    if shiftState == .caps {
      ctx.fillPath()
      ctx.fill(CGRect(x: cx - s * 0.6, y: cy + s + 1.5, width: s * 1.2, height: 2))
    } else {
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  private func drawBackspaceIcon(in r: CGRect, ctx: CGContext, color: UIColor) {
    let cx = r.midX
    let cy = r.midY
    let w = min(10.0, CGFloat(geo.glyphBasis) * 0.27)
    let h = w * 0.65
    ctx.saveGState()
    color.setStroke()
    ctx.setLineWidth(1.7)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - w, y: cy))
    ctx.addLine(to: CGPoint(x: cx - w * 0.4, y: cy - h))
    ctx.addLine(to: CGPoint(x: cx + w * 0.9, y: cy - h))
    ctx.addLine(to: CGPoint(x: cx + w * 0.9, y: cy + h))
    ctx.addLine(to: CGPoint(x: cx - w * 0.4, y: cy + h))
    ctx.closePath()
    ctx.strokePath()

    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - w * 0.05, y: cy - w * 0.28))
    ctx.addLine(to: CGPoint(x: cx + w * 0.5, y: cy + w * 0.28))
    ctx.move(to: CGPoint(x: cx + w * 0.5, y: cy - w * 0.28))
    ctx.addLine(to: CGPoint(x: cx - w * 0.05, y: cy + w * 0.28))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawGlobeIcon(in r: CGRect, ctx: CGContext, color: UIColor) {
    let cx = r.midX
    let cy = r.midY
    let rad = min(8.5, CGFloat(geo.glyphBasis) * 0.22)
    ctx.saveGState()
    color.setStroke()
    ctx.setLineWidth(1.4)
    ctx.strokeEllipse(in: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2))
    ctx.strokeEllipse(in: CGRect(x: cx - rad * 0.48, y: cy - rad, width: rad * 0.96, height: rad * 2))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - rad, y: cy))
    ctx.addLine(to: CGPoint(x: cx + rad, y: cy))
    ctx.move(to: CGPoint(x: cx - rad * 0.82, y: cy - rad * 0.48))
    ctx.addLine(to: CGPoint(x: cx + rad * 0.82, y: cy - rad * 0.48))
    ctx.move(to: CGPoint(x: cx - rad * 0.82, y: cy + rad * 0.48))
    ctx.addLine(to: CGPoint(x: cx + rad * 0.82, y: cy + rad * 0.48))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawCloseIcon(in r: CGRect, ctx: CGContext, color: UIColor) {
    let cx = r.midX
    let cy = r.midY
    let s = min(5.5, CGFloat(geo.glyphBasis) * 0.18)
    ctx.saveGState()
    color.setStroke()
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - s, y: cy - s))
    ctx.addLine(to: CGPoint(x: cx + s, y: cy + s))
    ctx.move(to: CGPoint(x: cx + s, y: cy - s))
    ctx.addLine(to: CGPoint(x: cx - s, y: cy + s))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// The key beside × in the glide suggestions. `toJoin` draws a tie, for switching to words
  /// that continue the text before the cursor; otherwise a space bar, for switching to words
  /// that start afresh after a space.
  private func drawJoinToggleIcon(in r: CGRect, ctx: CGContext, color: UIColor, toJoin: Bool) {
    let cx = r.midX
    let cy = r.midY
    let s = min(8.5, CGFloat(geo.glyphBasis) * 0.24)
    ctx.saveGState()
    color.setStroke()
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    if toJoin {
      // Tie-arc (join without space): two short segments bridged by a smooth bottom curve.
      ctx.move(to: CGPoint(x: cx - s * 1.05, y: cy - s * 0.15))
      ctx.addLine(to: CGPoint(x: cx - s * 0.42, y: cy - s * 0.15))
      ctx.addQuadCurve(
        to: CGPoint(x: cx + s * 0.42, y: cy - s * 0.15),
        control: CGPoint(x: cx, y: cy + s * 0.85)
      )
      ctx.addLine(to: CGPoint(x: cx + s * 1.05, y: cy - s * 0.15))
    } else {
      // Spacebar bracket icon (insert space before word).
      ctx.move(to: CGPoint(x: cx - s, y: cy - s * 0.25))
      ctx.addLine(to: CGPoint(x: cx - s, y: cy + s * 0.35))
      ctx.addLine(to: CGPoint(x: cx + s, y: cy + s * 0.35))
      ctx.addLine(to: CGPoint(x: cx + s, y: cy - s * 0.25))
    }
    ctx.strokePath()
    ctx.restoreGState()
  }
}

extension KeyboardView: SettingsPanelHost {
  var currentSettings: KeyboardSettings { settings }
  var currentPalette: KeyboardSettings.Palette { palette }
  var isDarkMode: Bool {
    settings.resolveDark(systemDark: traitCollection.userInterfaceStyle == .dark)
  }
  var currentGeometry: KeyGeometry { geo }
  var glideStage: KeyboardSettings.GlideStage { makeGlideStage() }
  var learnedWordCount: Int { delegate?.keyboardLearnedWordCount() ?? 0 }

  func settingsPanelDidChange(_ next: KeyboardSettings) {
    var clean = next
    clean.sanitize()
    applySettings(clean)
    delegate?.keyboardDidChangeSettings(clean)
  }

  func settingsPanelDidTapDone() {
    closeSettings()
  }

  func settingsPanelNeedsRedraw() {
    setNeedsDisplay()
  }

  func settingsPanelTapFeedback() {
    feedback.impactOccurred()
  }

  func settingsPanelShowGlideSample(_ show: Bool) {
    if show {
      showGlideSign(Self.glideSample)
    } else {
      fadeGlideSign()
    }
  }

  func settingsPanelForgetLearnedWords() {
    delegate?.keyboardDidForgetLearnedWords()
  }
}
