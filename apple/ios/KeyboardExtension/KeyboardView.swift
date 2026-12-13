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
  func keyboardDidPreviewGlide(
    xs: [Float], ys: [Float], startChar: Character?, endChar: Character?
  ) -> String?
  func keyboardDidDecodeGlideCandidates(
    xs: [Float], ys: [Float], startChar: Character?, endChar: Character?, maxResults: Int
  ) -> [GlideDecoder.Candidate]
  func keyboardIsGlideJoinContext() -> Bool
  func keyboardIsGlideJoinPreferred() -> Bool
  func keyboardDidCommitGlideCandidate(_ candidate: GlideDecoder.Candidate, attachNoSpace: Bool)
}

/// Compact square-key QWERTY, 4-pane Malayalam symbols, sticky 4x9 diagonal-shaded
/// Malayalam long-press picker, 4-direction principled flicks, and full-pane glide suggestions.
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
    case none, flickUp, flickDown, flickLeft, flickRight, glide
    var isFlick: Bool {
      switch self {
      case .flickUp, .flickDown, .flickLeft, .flickRight: return true
      default: return false
      }
    }
    var arrow: String {
      switch self {
      case .flickUp: return "↑"
      case .flickDown: return "↓"
      case .flickLeft: return "←"
      case .flickRight: return "→"
      default: return ""
      }
    }
  }

  private static let maxGlideCandidates = 24

  // Principled 4-direction Mozhi flick maps matching Android v1.8.0:
  //   ↑ Up    = Shift / Uppercase (X)
  //   ← Left  = Aspirated (x+h) / front diphthong
  //   → Right = Shift + Aspirated (X+h) / alt vowel
  //   ↓ Down  = Double (xx) / vocalic-R sign / nasal cluster / independent vowels
  private static let flickUp: [String: MalayalamPickerCatalog.Alt] = [
    "`": .init(label: "~", text: "~", direct: false),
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

  private static let flickLeft: [String: MalayalamPickerCatalog.Alt] = [
    "`": .init(label: "ZWNJ", text: "||", direct: false),
    "k": .init(label: "ഖ്", text: "kh", direct: false),
    "g": .init(label: "ഘ്", text: "gh", direct: false),
    "c": .init(label: "ഛ്", text: "chh", direct: false),
    "j": .init(label: "ഝ്", text: "jh", direct: false),
    "t": .init(label: "ത്", text: "th", direct: false),
    "d": .init(label: "ധ്", text: "dh", direct: false),
    "p": .init(label: "ഫ്", text: "ph", direct: false),
    "b": .init(label: "ഭ്", text: "bh", direct: false),
    "s": .init(label: "ഷ്", text: "sh", direct: false),
    "z": .init(label: "ഴ്", text: "zh", direct: false),
    "x": .init(label: "ക്ഷ്", text: "xh", direct: false),
    "h": .init(label: "\u{00A0}\u{0D03}", text: "hh", direct: false),
    "n": .init(label: "ഞ്", text: "nj", direct: false),
    "a": .init(label: "ഐ", text: "ai", direct: false),
    "e": .init(label: "ഐ", text: "ai", direct: false),
    "i": .init(label: "ഐ", text: "ai", direct: false),
    "o": .init(label: "ഔ", text: "au", direct: false),
    "u": .init(label: "ഔ", text: "au", direct: false),
  ]

  private static let flickRight: [String: MalayalamPickerCatalog.Alt] = [
    "`": .init(label: "ZWJ", text: "++", direct: false),
    "t": .init(label: "ഠ്", text: "Th", direct: false),
    "d": .init(label: "ഢ്", text: "Dh", direct: false),
    "c": .init(label: "ച്ഛ്", text: "Ch", direct: false),
    "s": .init(label: "ഴ്", text: "Sh", direct: false),
    "n": .init(label: "ണ്ണ്", text: "Nh", direct: false),
    "l": .init(label: "ള്ള്", text: "llh", direct: false),
    "k": .init(label: "ക്ഷ്", text: "ksh", direct: false),
    "g": .init(label: "ങ്", text: "ng", direct: false),
    "j": .init(label: "ജ്ഞ്", text: "jnj", direct: false),
    "b": .init(label: "ബ്ഭ്", text: "Bh", direct: false),
    "x": .init(label: "ക്ഷ്", text: "Xh", direct: false),
    "a": .init(label: "ഔ", text: "au", direct: false),
    "e": .init(label: "ഈ", text: "ee", direct: false),
    "o": .init(label: "ഊ", text: "oo", direct: false),
    "u": .init(label: "ഋ", text: "R", direct: false),
  ]

  private static let flickDown: [String: MalayalamPickerCatalog.Alt] = [
    "`": .init(label: "_", text: "_", direct: false),
    "t": .init(label: "ഥ്", text: "thh", direct: false),
    "d": .init(label: "ദ്ദ്", text: "dd", direct: false),
    "n": .init(label: "ന്ന്", text: "nn", direct: false),
    "l": .init(label: "ല്ല്", text: "ll", direct: false),
    "s": .init(label: "സ്സ്", text: "ss", direct: false),
    "z": .init(label: "ശ്ശ്", text: "zz", direct: false),
    "r": .init(label: "\u{00A0}\u{0D43}", text: "\u{0D43}", direct: true),
    "k": .init(label: "ൿ", text: "k#", direct: false),
    "g": .init(label: "ങ്ങ്", text: "nng", direct: false),
    "c": .init(label: "ഞ്ച്", text: "nch", direct: false),
    "j": .init(label: "ഞ്ജ്", text: "njj", direct: false),
    "p": .init(label: "മ്പ്", text: "mp", direct: false),
    "m": .init(label: "മ്പ്", text: "mp", direct: false),
    "a": .init(label: "അ", text: "അ", direct: true),
    "e": .init(label: "എ", text: "എ", direct: true),
    "i": .init(label: "ഇ", text: "ഇ", direct: true),
    "o": .init(label: "ഒ", text: "ഒ", direct: true),
    "u": .init(label: "ഉ", text: "ഉ", direct: true),
  ]

  private struct Palette {
    var tray: UIColor
    var topBorder: UIColor
    var keyBg: UIColor
    var keyPressed: UIColor
    var keyShadow: UIColor
    var specialBg: UIColor
    var actionBg: UIColor
    var actionInk: UIColor
    var accentBg: UIColor
    var accentInk: UIColor
    var ink: UIColor
    var mutedInk: UIColor
    var pickerNear: UIColor
    var pickerMid: UIColor
    var pickerFar: UIColor
    var pickerInkNear: UIColor
    var pickerInkFar: UIColor
    var pickerCloseBg: UIColor
    var pickerCloseInk: UIColor

    static func light() -> Palette {
      Palette(
        tray: hex(0xEAE4DA),
        topBorder: hex(0xD9D1C5),
        keyBg: hex(0xFAF7F2),
        keyPressed: hex(0xE2DACD),
        keyShadow: hex(0xC8BFB1),
        specialBg: hex(0xDDD5C8),
        actionBg: hex(0x16213A),
        actionInk: hex(0xFAF7F2),
        accentBg: hex(0xE09F3E),
        accentInk: hex(0x16213A),
        ink: hex(0x16213A),
        mutedInk: hex(0x647082),
        pickerNear: hex(0xF8DFAA),
        pickerMid: hex(0xECE3D3),
        pickerFar: hex(0xC8BFB0),
        pickerInkNear: hex(0x16213A),
        pickerInkFar: hex(0x16213A),
        pickerCloseBg: hex(0x16213A),
        pickerCloseInk: hex(0xFAF7F2)
      )
    }

    static func dark() -> Palette {
      Palette(
        tray: hex(0x141923),
        topBorder: hex(0x283245),
        keyBg: hex(0x252E3F),
        keyPressed: hex(0x344056),
        keyShadow: hex(0x0D1118),
        specialBg: hex(0x1D2535),
        actionBg: hex(0xE09F3E),
        actionInk: hex(0x16213A),
        accentBg: hex(0xE09F3E),
        accentInk: hex(0x16213A),
        ink: hex(0xF4F1EA),
        mutedInk: hex(0x94A3B8),
        pickerNear: hex(0x425474),
        pickerMid: hex(0x2C384E),
        pickerFar: hex(0x1C2433),
        pickerInkNear: hex(0xFCE6BA),
        pickerInkFar: hex(0xA8B6CA),
        pickerCloseBg: hex(0x2D384D),
        pickerCloseInk: hex(0xEBC27A)
      )
    }

    private static func hex(_ rgb: UInt32) -> UIColor {
      UIColor(
        red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
        green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
        blue: CGFloat(rgb & 0xFF) / 255.0,
        alpha: 1.0
      )
    }
  }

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
    var bounds: CGRect = .zero
    var hitBounds: CGRect = .zero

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

  private let topPad: CGFloat = 3
  private let bottomPad: CGFloat = 3
  private let sidePad: CGFloat = 3
  private let keyGapX: CGFloat = 3
  private let keyGapY: CGFloat = 3
  private let keyRadius: CGFloat = 5
  private let spaceDragThreshold: CGFloat = 16
  private let spaceStep: CGFloat = 14
  private let longPressDelay: TimeInterval = 0.32
  private let repeatInitialDelay: TimeInterval = 0.38
  private let repeatInterval: TimeInterval = 0.055
  private let doubleTapShiftWindow: TimeInterval = 0.32

  private var palette: Palette = .light()
  private var rows: [[Key]] = []
  private var keyHeight: CGFloat = 44
  private var page: Page = .alpha
  private var pickerBaseKey: String?
  private var pickerJustOpened = false
  private var glideCandidates: [GlideDecoder.Candidate] = []
  private var glideCanAttach = false
  private var glideAttachMode = false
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

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = true
    contentMode = .redraw
    refreshTheme()
    rebuildKeys()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    isMultipleTouchEnabled = true
    contentMode = .redraw
    refreshTheme()
    rebuildKeys()
  }

  deinit {
    cancelTimers()
  }

  func preferredHeight(forWidth width: CGFloat) -> CGFloat {
    let basis: CGFloat = width > 0 ? width : 390
    let kh = computeSquareKeyHeight(forWidth: basis)
    return ceil(topPad + 4 * kh + 3 * keyGapY + bottomPad)
  }

  func refreshTheme() {
    let isDark = traitCollection.userInterfaceStyle == .dark
    palette = isDark ? .dark() : .light()
    backgroundColor = palette.tray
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
      glideCandidates = []
      glideCanAttach = false
      glideAttachMode = false
    }
    rebuildKeys()
    layoutKeys(width: bounds.width)
    setNeedsDisplay()
  }

  func exitMalayalamPicker() {
    if page == .mlPicker || page == .glidePicker || pickerBaseKey != nil || !glideCandidates.isEmpty {
      page = .alpha
      pickerBaseKey = nil
      pickerJustOpened = false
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
      keyHeight = computeSquareKeyHeight(forWidth: bounds.width)
      if page == .glidePicker {
        rebuildKeys()
      }
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    }
  }

  private func computeSquareKeyHeight(forWidth width: CGFloat) -> CGFloat {
    let colW = (width - 2 * sidePad - 9 * keyGapX) / 10.0
    return max(38, min(54, floor(colW * 1.12)))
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
    let ch = base == "`" ? (upper ? "~" : "`") : (upper ? base.uppercased() : base)
    let label = (base == "`" && malayalamMode && !upper) ? "\u{00A0}\u{0D4D}" : ch
    if malayalamMode && MalayalamPickerCatalog.hasKey(base) {
      return Key(code: .text, value: ch, label: label, pickerKey: base)
    }
    return Key(code: .text, value: ch, label: label)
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
    let font = UIFont.systemFont(ofSize: min(16.0, keyHeight * 0.45), weight: .regular)
    let attrs: [NSAttributedString.Key: Any] = [.font: font]

    let count = glideCandidates.count
    let labels: [String] = glideCandidates.map { cand in
      glideAttachMode ? ("\u{2026}" + cand.word) : cand.word
    }
    let desiredW: [CGFloat] = labels.map { label in
      let textW = (label as NSString).size(withAttributes: attrs).width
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
            value: cand.word,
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
      rows.append(makeSymbolThirdRow(switchCode: .pageSym1, switchLabel: "#1൧", values: SymbolPanes.sym4Row3))

    case .mlPicker, .glidePicker:
      break
    }

    let bottom: [Key] = [
      Key(
        code: page == .alpha ? .pageSym1 : .pageAlpha,
        label: page == .alpha ? "#1൧" : "abc",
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
    var y = topPad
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
        key.hitBounds = CGRect(
          x: hitLeft, y: hitTop, width: hitRight - hitLeft, height: hitBottom - hitTop)
        if page == .alpha, let pk = key.pickerKey, pk.count == 1, let ch = pk.first, ch >= "a", ch <= "z" {
          let nx = Float((key.bounds.midX - sidePad) / max(1, lastUnitW + keyGapX))
          let ny = Float((key.bounds.midY - topPad - keyHeight * 0.5) / rowPitch)
          delegate?.keyboardDidSyncGlideKeyLayout(ch, normX: nx, normY: ny)
        }
        x += kw + keyGapX
      }
      if (page == .mlPicker || page == .glidePicker) && r == rows.count - 1 && row.count >= 2 {
        let closeKey = row[row.count - 1]
        let prevKey = row[row.count - 2]
        if closeKey.code == .pickerClose {
          let bias = keyGapX * 0.5
          closeKey.hitBounds = CGRect(
            x: closeKey.hitBounds.minX - bias,
            y: closeKey.hitBounds.minY,
            width: closeKey.hitBounds.width + bias,
            height: closeKey.hitBounds.height
          )
          prevKey.hitBounds = CGRect(
            x: prevKey.hitBounds.minX,
            y: prevKey.hitBounds.minY,
            width: prevKey.hitBounds.width - bias,
            height: prevKey.hitBounds.height
          )
        }
      }
      y += keyHeight + keyGapY
    }
  }

  private func findKey(at pt: CGPoint) -> Key? {
    for row in rows {
      for key in row where key.code != .spacer && key.hitBounds.contains(pt) {
        return key
      }
    }
    return nil
  }

  // MARK: - Touch Handling

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first else { return }
    if activeTouch != nil, let prev = activeKey,
       !pickerJustOpened, page != .mlPicker, page != .glidePicker, !spaceDragging, gestureState == .none,
       prev.code != .backspace, prev.code != .shift {
      commitKey(prev)
    }
    cancelTouchState()
    let pt = touch.location(in: self)
    activeTouch = touch
    lastTouchPt = pt
    spaceAnchorX = pt.x
    let key = findKey(at: pt)
    if let k = key, page == .alpha, malayalamMode, shiftState == .off,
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

    let moved = pt.y >= -16 ? findKey(at: pt) : nil
    if moved !== activeKey {
      switchActiveKey(moved, anchorX: pt.x)
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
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
      let endKey = upPt.y >= -16 ? findKey(at: upPt) : nil
      if let lastPt = glidePxPts.last, hypot(upPt.x - lastPt.x, upPt.y - lastPt.y) >= 1 {
        appendGlidePoint(upPt, under: endKey)
      }
      let startChar = Self.letterChar(of: gestureStartKey)
      let endChar = Self.letterChar(of: endKey)
      let xs = glideNormX
      let ys = glideNormY
      cancelTouchState()
      let cands = delegate?.keyboardDidDecodeGlideCandidates(
        xs: xs, ys: ys, startChar: startChar, endChar: endChar, maxResults: Self.maxGlideCandidates
      ) ?? []
      if !cands.isEmpty {
        glideCandidates = cands
        glideCanAttach = delegate?.keyboardIsGlideJoinContext() ?? false
        let preferJoin = delegate?.keyboardIsGlideJoinPreferred() ?? false
        glideAttachMode = glideCanAttach && (preferJoin || cands[0].boundSuffix)
        page = .glidePicker
        feedback.impactOccurred()
        rebuildKeys()
        layoutKeys(width: bounds.width)
        setNeedsDisplay()
      }
      return
    }
    if gestureState.isFlick, let picked = activeFlickAlt {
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
      let under = pt.y >= -16 ? findKey(at: pt) : nil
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

    let canGlide = (base != "`")
    let vertical = absDy >= 1.5 * absDx
    let horizontal = absDx >= 1.5 * absDy
    let straight = gesturePathLen <= dist * 1.24 + 5

    var candState: GestureState = .none
    var candFlick: MalayalamPickerCatalog.Alt?
    if vertical {
      candState = dy < 0 ? .flickUp : .flickDown
      candFlick = dy < 0 ? Self.flickUp[base] : Self.flickDown[base]
    } else if horizontal {
      candState = dx < 0 ? .flickLeft : .flickRight
      candFlick = dx < 0 ? Self.flickLeft[base] : Self.flickRight[base]
    }

    let briskOffEdge = straight && candFlick != nil && (
      (candState == .flickUp && pt.y < topPad)
        || (candState == .flickDown && pt.y > bounds.height - bottomPad)
        || (candState == .flickLeft && pt.x < sidePad)
        || (candState == .flickRight && pt.x > bounds.width - sidePad)
    )

    let maxFlickDist = vertical ? (keyHeight * 1.45) : (max(30, lastUnitW) * 1.18)
    let inFlickRange = dist >= 18 && (briskOffEdge || dist <= maxFlickDist)

    let enterGlide = canGlide && !briskOffEdge && (
      gesturePathLen > maxFlickDist * 1.08
        || glideVisitedKeys.count >= 3
        || (dist >= 24 && ((!vertical && !horizontal) || !straight || candFlick == nil) && pt.y >= -8)
    )

    if enterGlide {
      gestureState = .glide
      activeFlickAlt = nil
      activeKey = nil
      updateGlidePreview()
      setNeedsDisplay()
      return true
    }

    if (vertical || horizontal) && straight && inFlickRange, let flick = candFlick {
      if gestureState != candState || activeFlickAlt != flick {
        gestureState = candState
        activeFlickAlt = flick
        setNeedsDisplay()
      }
      return true
    }

    if dist < 18 && gestureState != .none {
      gestureState = .none
      activeFlickAlt = nil
      setNeedsDisplay()
      return true
    }
    return dist >= 12
  }

  private func appendGlidePoint(_ pt: CGPoint, under: Key?) {
    if let pk = under?.pickerKey, pk.count == 1, pk != "`" {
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
    glideNormY.append(Float((pt.y - topPad - keyHeight * 0.5) / rowPitch))
    glideKeyAt.append(Self.letterChar(of: under))
    glideTimes.append(CACurrentMediaTime())
  }

  private static func letterChar(of key: Key?) -> Character? {
    guard let key, key.code == .text, let pk = key.pickerKey, pk.count == 1,
          let ch = pk.first, ch >= "a", ch <= "z", ch != "q" else {
      return nil
    }
    return ch
  }

  private func updateGlidePreview() {
    guard !glidePxPts.isEmpty else { return }
    let letters = buildGlidedLetterPreview()
    if !letters.isEmpty {
      glidePreviewText = letters
    }
  }

  /// Builds the live Latin letter trace (start key + turning/dwell keys + current key under finger)
  /// displayed in the floating badge while gliding.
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

    let under = lastTouchPt.y >= -16 ? findKey(at: lastTouchPt) : nil
    if let curChar = Self.letterChar(of: under), curChar != lastEmitted {
      out.append(curChar)
    }

    if out.count > 24 {
      return String(out.suffix(24))
    }
    return out
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    cancelTouchState()
  }

  private func switchActiveKey(_ key: Key?, anchorX: CGFloat) {
    cancelTimers()
    activeKey = key
    spaceAnchorX = anchorX
    if let key {
      if key.code == .backspace {
        backspaceTimer = Timer.scheduledTimer(withTimeInterval: repeatInitialDelay, repeats: false) { [weak self] _ in
          guard let self, self.activeKey?.code == .backspace else { return }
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
    switch key.code {
    case .text:
      delegate?.keyboardDidTapText(key.value)
      releaseOneShotShift()
    case .direct:
      delegate?.keyboardDidInsertDirect(key.value)
    case .shift:
      handleShiftTap()
    case .backspace:
      delegate?.keyboardDidTapBackspace()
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
      let attach = glideCanAttach && glideAttachMode
      page = .alpha
      glideCandidates = []
      glideCanAttach = false
      glideAttachMode = false
      if let cand = key.glideCand {
        delegate?.keyboardDidCommitGlideCandidate(cand, attachNoSpace: attach)
        releaseOneShotShift()
      }
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    case .glideJoinToggle:
      if glideCanAttach && page == .glidePicker {
        glideAttachMode.toggle()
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

  // MARK: - Drawing

  override func draw(_ rect: CGRect) {
    guard let ctx = UIGraphicsGetCurrentContext() else { return }
    palette.tray.setFill()
    ctx.fill(bounds)

    palette.topBorder.setFill()
    ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 1))

    for row in rows {
      for key in row {
        drawKey(key, in: ctx)
      }
    }
    if gestureState == .glide && glidePxPts.count >= 2 {
      drawGlideTrail(in: ctx)
      if let preview = glidePreviewText, !preview.isEmpty {
        drawFloatingBadge(text: preview, centerX: bounds.midX, topY: topPad + 2, in: ctx)
      }
    } else if gestureState.isFlick,
              let flick = activeFlickAlt, let startKey = gestureStartKey {
      let badgeTop = max(topPad + 2, startKey.bounds.minY - 38)
      drawFloatingBadge(
        text: "\(gestureState.arrow) \(flick.label)",
        centerX: startKey.bounds.midX,
        topY: badgeTop,
        in: ctx
      )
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

  private func drawFloatingBadge(text: String, centerX: CGFloat, topY: CGFloat, in ctx: CGContext) {
    let font = UIFont.systemFont(ofSize: 18, weight: .semibold)
    let size = (text as NSString).size(withAttributes: [.font: font])
    let w = min(bounds.width - 24, max(44, size.width + 24))
    let h: CGFloat = 34
    let left = max(8, min(bounds.width - w - 8, centerX - w / 2))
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
    (text as NSString).draw(in: drawRect, withAttributes: [.font: font, .foregroundColor: palette.accentInk])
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

  private func drawKey(_ key: Key, in ctx: CGContext) {
    if key.code == .spacer { return }
    let pressed = (key === activeKey)
    let r = key.bounds
    let shadowRect = r.offsetBy(dx: 0, dy: 1)
    let shadowPath = UIBezierPath(roundedRect: shadowRect, cornerRadius: keyRadius)
    palette.keyShadow.setFill()
    shadowPath.fill()

    let bg: UIColor
    if pressed {
      bg = palette.keyPressed
    } else if key.code == .enter {
      bg = palette.actionBg
    } else if key.code == .shift && shiftState != .off {
      bg = palette.accentBg
    } else if key.code == .pickerClose {
      bg = palette.pickerCloseBg
    } else if key.code == .glideJoinToggle {
      bg = glideAttachMode ? palette.accentBg : palette.specialBg
    } else if (key.code == .pickerAlt || key.code == .glideWord) && key.pickerShade >= 0 {
      bg = pickerFill(shade: key.pickerShade)
    } else if key.special {
      bg = palette.specialBg
    } else {
      bg = palette.keyBg
    }

    let path = UIBezierPath(roundedRect: r, cornerRadius: keyRadius)
    bg.setFill()
    path.fill()

    switch key.code {
    case .shift:
      drawShiftIcon(in: r, ctx: ctx, color: shiftState != .off ? palette.accentInk : palette.ink)
    case .backspace:
      drawBackspaceIcon(in: r, ctx: ctx, color: palette.ink)
    case .globe where showGlobeKey:
      drawGlobeIcon(in: r, ctx: ctx, color: palette.ink)
    case .pickerClose:
      drawCloseIcon(in: r, ctx: ctx, color: palette.pickerCloseInk)
    case .glideJoinToggle:
      drawJoinToggleIcon(
        in: r, ctx: ctx,
        color: glideAttachMode ? palette.accentInk : palette.ink,
        joinActive: glideAttachMode
      )
    default:
      drawLabel(for: key, in: r, ctx: ctx)
    }
  }

  private func drawLabel(for key: Key, in rect: CGRect, ctx: CGContext) {
    let text = key.label
    guard !text.isEmpty else { return }

    let color: UIColor
    if key.code == .enter {
      color = palette.actionInk
    } else if key.code == .space {
      color = palette.mutedInk
    } else if (key.code == .pickerAlt || key.code == .glideWord) && key.pickerShade >= 0 {
      color = blendColor(palette.pickerInkNear, palette.pickerInkFar, t: CGFloat(key.pickerShade))
    } else {
      color = palette.ink
    }

    var fontSize: CGFloat = 19
    var weight: UIFont.Weight = .regular
    if key.code == .space {
      fontSize = 13.5
    } else if key.code == .enter {
      fontSize = text.count > 1 ? 13 : 19
      weight = .semibold
    } else if key.code == .pageSym1 || key.code == .pageSym2 || key.code == .pageSym3
      || key.code == .pageSym4 || key.code == .pageAlpha || key.code == .globe {
      fontSize = text.count >= 4 ? 11.5 : 13.5
      weight = .medium
    } else if key.code == .glideWord {
      fontSize = min(16.0, keyHeight * 0.45)
    } else if key.code == .pickerAlt {
      fontSize = text.count >= 3 ? 14 : 16.5
    } else if key.code == .direct {
      fontSize = 16.5
    }

    let maxW = rect.width - 4
    // Optically center NBSP-prefixed combining marks using tight ink bounds so invisible NBSP
    // advance width never shifts signs off-center or shrinks them unnecessarily.
    if text.unicodeScalars.first?.value == 0x00A0 && text.unicodeScalars.count > 1 {
      var font = UIFont.systemFont(ofSize: fontSize, weight: weight)
      func makeLine(_ f: UIFont) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
          .font: f,
          .foregroundColor: color,
          NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
      }
      ctx.saveGState()
      ctx.translateBy(x: rect.midX, y: rect.midY)
      ctx.scaleBy(x: 1, y: -1)
      ctx.textMatrix = .identity
      ctx.textPosition = .zero
      var line = makeLine(font)
      var imgBounds = CTLineGetImageBounds(line, ctx)
      if imgBounds.width > maxW && maxW > 6 {
        let scale = max(0.65, maxW / imgBounds.width)
        font = UIFont.systemFont(ofSize: fontSize * scale, weight: weight)
        line = makeLine(font)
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

    var font = UIFont.systemFont(ofSize: fontSize, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    var size = (text as NSString).size(withAttributes: attrs)
    if size.width > maxW && maxW > 6 {
      let scale = max(0.65, maxW / size.width)
      font = UIFont.systemFont(ofSize: fontSize * scale, weight: weight)
      size = (text as NSString).size(withAttributes: [.font: font, .foregroundColor: color])
    }
    let drawRect = CGRect(
      x: rect.minX + (rect.width - size.width) / 2,
      y: rect.minY + (rect.height - size.height) / 2,
      width: size.width,
      height: size.height
    )
    (text as NSString).draw(in: drawRect, withAttributes: [.font: font, .foregroundColor: color])
  }

  private func drawShiftIcon(in r: CGRect, ctx: CGContext, color: UIColor) {
    let cx = r.midX
    let cy = r.midY
    let s: CGFloat = 8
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
    ctx.saveGState()
    color.setStroke()
    ctx.setLineWidth(1.7)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - 10, y: cy))
    ctx.addLine(to: CGPoint(x: cx - 4, y: cy - 6.5))
    ctx.addLine(to: CGPoint(x: cx + 9, y: cy - 6.5))
    ctx.addLine(to: CGPoint(x: cx + 9, y: cy + 6.5))
    ctx.addLine(to: CGPoint(x: cx - 4, y: cy + 6.5))
    ctx.closePath()
    ctx.strokePath()

    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - 0.5, y: cy - 2.8))
    ctx.addLine(to: CGPoint(x: cx + 5, y: cy + 2.8))
    ctx.move(to: CGPoint(x: cx + 5, y: cy - 2.8))
    ctx.addLine(to: CGPoint(x: cx - 0.5, y: cy + 2.8))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawGlobeIcon(in r: CGRect, ctx: CGContext, color: UIColor) {
    let cx = r.midX
    let cy = r.midY
    let rad: CGFloat = 8.5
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
    let s: CGFloat = 5.5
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

  private func drawJoinToggleIcon(in r: CGRect, ctx: CGContext, color: UIColor, joinActive: Bool) {
    let cx = r.midX
    let cy = r.midY
    let s = min(8.5, keyHeight * 0.24)
    ctx.saveGState()
    color.setStroke()
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    if joinActive {
      // Tie-arc (attach without space): two short segments bridged by a smooth bottom curve.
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
