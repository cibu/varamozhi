import CoreGraphics
import CoreText
import UIKit

/// Snapshot of a glide stroke retained for on-demand akshara equalizer re-scoring.
struct GlideStrokeSnapshot: Equatable {
  let xs: [Float]
  let ys: [Float]
  let ms: [Int64]
}

/// Complete delegate protocol connecting `KeyboardView` to `KeyboardViewController`.
protocol KeyboardViewDelegate: AnyObject {
  func keyboardDidTapText(_ text: String)
  func keyboardDidInsertDirect(_ text: String)
  func keyboardDidTapSpace()
  func keyboardDidTapBackspace()
  func keyboardDidTapEnter()
  func keyboardDidTapGlobe()
  func keyboardDidMoveCursor(_ steps: Int)
  func keyboardDidBackspaceSwipeSelect(_ wordCount: Int)
  func keyboardDidBackspaceSwipeCommit(_ wordCount: Int)
  func keyboardDidSyncGlideKeyLayout(_ letters: [UInt8], normX: [Float], normY: [Float])
  func keyboardDidObserveTouch(_ lowerAscii: UInt8, normDx: Float, normDy: Float)

  func keyboardDidLookAhead(
    xs: [Float],
    ys: [Float],
    ms: [Int64],
    preview: String,
    completion: @escaping ([String], Bool) -> Void
  )
  func keyboardDidEndLookAhead(shown: Bool)
  func keyboardDidDecodeGlide(
    xs: [Float],
    ys: [Float],
    ms: [Int64],
    startChar: UInt8,
    endChar: UInt8,
    maxResults: Int,
    preview: String
  ) -> GlideDecoder.Result
  func keyboardDidDecodeGlideWithPrefix(
    xs: [Float],
    ys: [Float],
    ms: [Int64],
    prefix: String,
    attachMode: Bool,
    maxResults: Int
  ) -> [GlideDecoder.Candidate]

  func keyboardDidCommitGlideCandidate(
    _ candidate: GlideDecoder.Candidate,
    list: [GlideDecoder.Candidate],
    otherList: [GlideDecoder.Candidate],
    hwAlts: [String],
    autoAccepted: Bool
  )
  func keyboardDidCommitSpacePrediction(_ pred: SpacePrediction)
  func keyboardDidCommitEmoji(_ emoji: String)

  func keyboardDidCreateEqualizerScorer(
    anchor: GlideDecoder.Candidate,
    deleteLeft: Int,
    attach: Bool,
    strokeSnapshot: GlideStrokeSnapshot?
  ) -> GlideSlotWordScorer?
  func keyboardDidPreviewEqualizer(
    text: String,
    deleteLeft: Int,
    deleteRight: Int,
    attach: Bool,
    replaceWord: Bool
  )
  func keyboardDidAcceptEqualizer(
    text: String,
    deleteLeft: Int,
    deleteRight: Int,
    attach: Bool,
    replaceWord: Bool
  )
  func keyboardDidCancelEqualizer()

  func keyboardDidRecognizeHandwriting(
    strokes: [HandwritingRecognizer.Stroke],
    trimFirstLeadIn: Bool,
    maxResults: Int
  ) -> HandwritingRecognizer.Result
  func keyboardDidCommitHandwriting(
    _ candidate: HandwritingRecognizer.Candidate,
    embedding: [Float]?,
    replaceAutoGlide: Bool
  )

  func keyboardDidTapUndo()
  func keyboardDidForgetWord(_ word: String) -> Bool
  func keyboardLearnedWords() -> [PersonalStore.LearnedWord]
  func keyboardDidForgetAllLearnedWords()
  func keyboardDidResetCalibration()

  func keyboardDidChangeSettings(_ settings: KeyboardSettings)
  func keyboardDidChangeHeight()
  func keyboardDidSendConfigCode(_ code: String) -> Bool
  func keyboardDidLoadConfigCode() -> String?

  func keyboardDidNotifyHintActivity()
  func keyboardDidDismissHint(_ hintId: Int)
  func keyboardDidUseHintFeature(_ hintId: Int)
  func keyboardDidToggleShowTips(_ enabled: Bool)
}

/// Complete v1.65.13-parity UIKit Malayalam + English keyboard view for iOS 16+
/// (`RequestsOpenAccess = false`, `APPLICATION_EXTENSION_API_ONLY = YES`, extension-safe APIs
/// only, zero custom Voice mic key).
///
/// Split cleanly across four cohesive files:
/// - `KeyboardView.swift`: core layout, keys, gesture engine, drawing, `GlideSignView`, `HintPainter`,
///   `SettingsPanelHost`, and VoiceOver accessibility.
/// - `KeyboardView+SuggestBar.swift`: auto-hiding `36pt` Suggest bar with `v1.65.10` uniform
///   baseline/size typography, two-zone Replace/Continue/Next layout, pull-down expand, and direct
///   equalizer long-press.
/// - `KeyboardView+Picker.swift`: zero-gap mosaic candidate panes (`spacePredPicker`, `glidePicker`,
///   `emoji`), compact top-header akshara equalizer, titleless top punct/emoji strip, `v1.65.11`
///   uniform mosaic coloring on `▸` tiles, and 8-category visual Emoji picker.
/// - `HandwritingPad.swift`: 100% offline Malayalam handwriting pad & dual `glideHwStrip`.
final class KeyboardView: UIView, UIInputViewAudioFeedback {
  // MARK: - Constants

  static let suggestionBarHeightPt: CGFloat = 36
  static let candidateRowHeightPt: CGFloat = 36
  static let candidateTextPt: CGFloat = 13.5
  static let pickerSectionHeaderPt: CGFloat = 22
  static let pickerSectionGapPt: CGFloat = 5
  static let pickerInlineSectionGapPt: CGFloat = 3
  static let pickerTopHeaderPt: CGFloat = 32
  static let pickerTopCtrlW: CGFloat = 1.05
  static let tunerCtrlBackW: CGFloat = 1.05
  static let tunerCtrlAcceptW: CGFloat = 1.05
  static let tunerCtrlCloseW: CGFloat = 1.05
  static let maxTunerAnchors = 10
  static let maxGlideCandidates = 48
  static let maxGlidePoints = 160
  static let lookAheadKeys = 3
  static let lookAheadEveryMs: Int64 = 160
  static let altOpenEmoji = "\u{263A}"
  static let previewBannerHeightPt: CGFloat = 28

  static let previewSuggestions: [SpacePrediction] = [
    SpacePrediction(text: "കേരളം", display: "കേരളം", score: 10),
    SpacePrediction(text: "കേരളത്തിൽ", display: "കേരളത്തിൽ", score: 20),
    SpacePrediction(text: "ത്തിൽ", deleteLeft: 1, attach: true, display: "+ത്തിൽ", score: 30),
    SpacePrediction(text: "ത്തിലെ", deleteLeft: 1, attach: true, display: "+ത്തിലെ", score: 40),
    SpacePrediction(text: "ത്തിൻ്റെ", deleteLeft: 1, attach: true, display: "+ത്തിൻ്റെ", score: 50),
    SpacePrediction(text: "ത്തിലേക്ക്", deleteLeft: 1, attach: true, display: "+ത്തിലേക്ക്", score: 60),
  ]

  private static let previewCandidateMosaic: [GlideDecoder.Candidate] = [
    GlideDecoder.Candidate(text: "കേരളം", deleteLeft: 0, attach: false, keys: "keralam"),
    GlideDecoder.Candidate(text: "കേരളത്തിൽ", deleteLeft: 0, attach: false, keys: "keralaththil"),
    GlideDecoder.Candidate(text: "കേരളത്തിലെ", deleteLeft: 0, attach: false, keys: "keralaththile"),
    GlideDecoder.Candidate(text: "കേരളത്തിൻ്റെ", deleteLeft: 0, attach: false, keys: "keralaththinte"),
    GlideDecoder.Candidate(text: "കേരളീയർ", deleteLeft: 0, attach: false, keys: "keraleeyar"),
    GlideDecoder.Candidate(text: "കേരളീയ", deleteLeft: 0, attach: false, keys: "keraleeya"),
    GlideDecoder.Candidate(text: "കേൾക്കാം", deleteLeft: 0, attach: false, keys: "kelkkaam"),
    GlideDecoder.Candidate(text: "കേൾക്കാൻ", deleteLeft: 0, attach: false, keys: "kelkkaan"),
    GlideDecoder.Candidate(text: "കേൾക്കും", deleteLeft: 0, attach: false, keys: "kelkkum"),
    GlideDecoder.Candidate(text: "കേട്ടിട്ടുണ്ട്", deleteLeft: 0, attach: false, keys: "kettittund"),
    GlideDecoder.Candidate(text: "കേട്ടോ", deleteLeft: 0, attach: false, keys: "ketto"),
    GlideDecoder.Candidate(text: "കേസ്", deleteLeft: 0, attach: false, keys: "kes"),
  ]

  /// Short upward flick on any alpha key types the Shift form (`a↑ ആ`, `t↑ ട്`, `n↑ ൺ`, `k↑ ക്ക്`).
  private static let flickUpMap: [String: MalayalamPickerCatalog.Alt] = [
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

  // MARK: - Nested Enums & Helper Types

  enum Page: Int {
    case alpha = 0
    case sym1 = 1
    case sym2 = 2
    case sym3 = 3
    case sym4 = 4
    case numpad = 5
    case mlPicker = 6
    case glidePicker = 7
    case spacePredPicker = 8
    case emoji = 9
  }

  enum ShiftState: Int {
    case off = 0
    case once = 1
    case caps = 2
  }

  enum KeyCode: Int {
    case text
    case direct
    case shift
    case backspace
    case pageSym1
    case pageSym2
    case pageSym3
    case pageSym4
    case pageAlpha
    case globe
    case space
    case enter
    case pickerAlt
    case pickerClose
    case glideWord
    case glideJoinToggle
    case spacer
    case spacePredItem
    case sectionHeader
    case glideGroup
    case glideBack
    case glideTune
    case glideSlotAccept
    case glideSlotOpt
    case glideSlotAnchor
    case emojiCat
    case emojiItem
    case pickerUndo
  }

  enum GestureState: Int {
    case none = 0
    case flickUp = 1
    case glide = 5
  }

  enum TouchMode: Int {
    case idle
    case barTouch
    case barDrag
    case barPull
    case pickerScrollY
    case tunerScrollX
    case spaceDrag
    case spaceFlick
    case backspaceSwipe
    case longPressPopup
  }

  enum RunScript: Int {
    case neutral = 0
    case latin = 1
    case malayalam = 2
    case danda = 3
    case greek = 4
    case latinExt = 5
  }

  enum TunerRole: Int {
    case swap
    case sandhi
    case next
  }

  final class Key {
    let code: KeyCode
    let value: String
    let label: String
    let pickerKey: String?
    let pickerAlt: MalayalamPickerCatalog.Alt?
    let pickerShade: Float
    let glideCand: GlideDecoder.Candidate?
    let spacePred: SpacePrediction?
    let alts: [MalayalamPickerCatalog.Alt]?
    let weight: CGFloat
    let special: Bool

    var bounds: CGRect = .zero
    var cellBounds: CGRect = .zero
    var hitBounds: CGRect = .zero

    /// Packed coordinates on `.glideSlotOpt` (`(col << 8) | optIdx`) or category index on `.emojiCat`.
    var extraIndex: Int = -1
    /// Accent highlight on selected equalizer header/options and active emoji category tab.
    var tileAccent: Bool = false
    /// Leading `⇄` cue on equalizer swap headers/anchors.
    var leadingSwapCue: Bool = false
    /// Leading `␣` cue on equalizer next-word headers/anchors and Suggest-list Next items.
    var leadingSpaceCue: Bool = false
    /// True on Row-0 inline section headers in `spacePredPicker`.
    var inlineSectionHeader: Bool = false

    init(
      code: KeyCode,
      value: String = "",
      label: String = "",
      pickerKey: String? = nil,
      pickerAlt: MalayalamPickerCatalog.Alt? = nil,
      pickerShade: Float = -1,
      glideCand: GlideDecoder.Candidate? = nil,
      spacePred: SpacePrediction? = nil,
      alts: [MalayalamPickerCatalog.Alt]? = nil,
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
      self.spacePred = spacePred
      self.alts = alts
      self.weight = weight
      self.special = special
    }
  }

  struct GlidePrefixFrame {
    let prefix: String
    let candidates: [GlideDecoder.Candidate]
  }

  struct SpacePickerSection {
    let headerLabel: String
    let inlineHeaderW: CGFloat
    let items: [SpacePrediction]
    let desiredW: [CGFloat]
    let packed: [[Int]]
    let leadingSpaceCue: Bool
    let compactSymbols: Bool
  }

  struct SpaceTunerResolved {
    let anchorPred: SpacePrediction
    let anchorCand: GlideDecoder.Candidate
    let rawPool: [SpacePrediction]
    let candPool: [GlideDecoder.Candidate]
    let prefixMode: Bool
  }

  // MARK: - Delegate & Core State

  weak var delegate: KeyboardViewDelegate?

  var settings: KeyboardSettings = .load()
  lazy var settingsHistory: SettingsHistory = settings.loadHistory()
  var palette: KeyboardSettings.UIPalette = KeyboardSettings().uiPalette(dark: false)
  let bgCache = BackgroundRenderer.Cache()

  var page: Page = .alpha
  var shiftState: ShiftState = .off
  var malayalamMode: Bool = true
  var needsInputModeSwitchKey: Bool = false
  var returnKeyType: UIReturnKeyType = .default
  var bypassFieldKind: Int = FieldClassifier.bypassNone
  var numericField: Bool = false
  var symLastWasDigit: Bool = false

  /// True when used as a static/interactive look preview outside live typing.
  var previewOnly: Bool = false
  var lookPreview: Bool {
    get { previewOnly }
    set { previewOnly = newValue }
  }
  var compactPreview: Bool = false

  // MARK: - Geometry & Layout State

  var geo = KeyGeometry()
  var keysTop: CGFloat = 0
  var sidePad: CGFloat = 3
  var topPad: CGFloat = 4
  var bottomPad: CGFloat = 3
  var keyGapX: CGFloat = 3
  var keyGapY: CGFloat = 6
  var keyHeight: CGFloat = 46
  var keyRadius: CGFloat = 7
  var lastUnitW: CGFloat = 36
  var lastLayoutWidth: CGFloat = 0
  var lastLaidOutPage: Page = .alpha

  var rows: [[Key]] = []
  var scrollRows: [[Key]] = []
  var pickerControls: [Key] = []
  var pickerScrollable: Bool = false
  var pickerScrollY: CGFloat = 0
  var pickerMaxScrollY: CGFloat = 0
  var pickerViewportTop: CGFloat = 0
  var pickerViewportBottom: CGFloat = 0
  var pickerScrollDownY: CGFloat = 0
  var pickerScrollStartY: CGFloat = 0
  var pickerJustOpened: Bool = false
  var pickerTouchInViewport: Bool = false

  var tunerScrollX: CGFloat = 0
  var tunerMaxScrollX: CGFloat = 0
  var tunerScrollDownX: CGFloat = 0
  var tunerScrollStartX: CGFloat = 0
  var tunerHeaderDividerY: CGFloat = -1

  // MARK: - Suggest Bar State

  var spacePredictions: [SpacePrediction] = []
  var visibleBarPredictions: [SpacePrediction] = []
  var visibleBarAltCount: Int = 0
  var barInlineAltLimit: Int = RecentWord.inlineReplaceLimit
  var spacePrediction: SpacePrediction?
  var spaceChoice: String = ""
  var barReplaceTarget: String = ""
  var pickerFallbackStarters: [SpacePrediction] = []
  var pickerFallbackEmojis: [SpacePrediction] = []
  var pickerBufferNeedsSpace: Bool = false
  var pickerCanAttachPunct: Bool = false
  var undoAvailable: Bool = false
  var undoProminent: Bool = false

  var barScrollX: CGFloat = 0
  var barMaxScrollX: CGFloat = 0
  var barViewportLeft: CGFloat = 0
  var barViewportRight: CGFloat = 0
  var barLayoutDirty: Bool = true
  var barLayoutWidth: CGFloat = 0
  var barChipRects: [CGRect] = []
  var barUndoRect: CGRect = .zero
  var barExpandRect: CGRect = .zero
  var barExpandActive: Bool = false
  var barUndoActive: Bool = false
  var barDownPt: CGPoint = .zero
  var barScrollStartX: CGFloat = 0
  var activeBarSlot: Int = -1
  var barLongPressTimer: Timer?
  var spacePillRect: CGRect = .zero

  // MARK: - Picker, Equalizer, Emoji & Top Strip State

  var mlPickerBaseKey: String = ""
  var glideResult: GlideDecoder.Result = .empty
  var glideCandidates: [GlideDecoder.Candidate] = []
  var glideCanAttach: Bool = false
  var glideAttachMode: Bool = false
  var glidePrefixStack: [GlidePrefixFrame] = []
  var glideStrokeSnapshot: GlideStrokeSnapshot?
  var glideSlotTuner: GlideSlotTuner?
  var activeTunerScorer: GlideSlotWordScorer?
  var glideTuneMode: Bool = false
  var glideTunerPreviewActive: Bool = false
  var tunerAnchors: [GlideDecoder.Candidate] = []
  var tunerHeaderRows: Int = 1
  var tunerReturnToAlpha: Bool = false
  var tunerPrefixMode: Bool = false
  var spaceTunerSource: SpacePrediction?
  var spaceTunerPool: [GlideDecoder.Candidate] = []
  var spaceTunerRawPool: [SpacePrediction] = []
  var glideTunerPool: [GlideDecoder.Candidate] = []

  var activeSpacePickerItems: [SpacePrediction] = []
  var activeSpacePickerReplaceTarget: String = ""
  var spacePickerIncludesBarHeight: Bool = false
  var spacePickerPrefix: String = ""
  var spacePickerPrefixCat: Int = -1

  var pickerTopStripTop: CGFloat = 0
  var pickerTopStripBottom: CGFloat = 0
  var pickerTopStripViewportLeft: CGFloat = 0
  var pickerTopStripViewportRight: CGFloat = 0
  var pickerTopStripPunctCount: Int = 0
  var pickerTopStripItems: [SpacePrediction] = []
  var pickerTopStripRects: [CGRect] = []
  var pickerTopStripScrollX: CGFloat = 0
  var pickerTopStripMaxScrollX: CGFloat = 0
  var pickerTopStripTouching: Bool = false
  var pickerTopStripDragging: Bool = false
  var pickerTopStripDownX: CGFloat = 0
  var pickerTopStripStartScrollX: CGFloat = 0
  var pickerTopStripPressed: Int = -1

  var emojiCategory: Int = 0

  // MARK: - Pending Forget Pill State

  var pendingForgetWord: String?
  var pendingTuneCandidate: GlideDecoder.Candidate?
  var pendingSpaceTunePred: SpacePrediction?
  var pendingSpaceTunePool: [SpacePrediction] = []
  var pendingSpaceTuneFromBar: Bool = false
  var forgetTuneRect: CGRect = .zero
  var forgetConfirmRect: CGRect = .zero
  var forgetCancelRect: CGRect = .zero
  var forgetDismissTimer: Timer?

  // MARK: - Dual Glide / Handwriting & Auto-Glide Undo State

  var glideAltHwResult: HandwritingRecognizer.Result = .empty
  var glideAltHwStroke0: HandwritingRecognizer.Stroke?
  var glideAltHwReplacesAutoCommit: Bool = false

  var lastAutoGlideResult: GlideDecoder.Result?
  var lastAutoGlideStrokeSnapshot: GlideStrokeSnapshot?
  var lastAutoGlideAttachMode: Bool = false
  var lastAutoGlideAltHw: HandwritingRecognizer.Result?
  var lastAutoGlideStroke0: HandwritingRecognizer.Stroke?
  var lastAutoGlideHwPlausible: Bool = false

  var lastAutoHwResult: HandwritingRecognizer.Result?
  var lastAutoHwStroke0: HandwritingRecognizer.Stroke?
  var lastAutoHwAltGlide: GlideDecoder.Result?
  var lastAutoHwAltGlideAttach: Bool = false

  // MARK: - Touch, Gesture & Glide State

  var touchMode: TouchMode = .idle
  var activeTouch: UITouch?
  var activeKey: Key?
  var tapDownKey: Key?
  var tapDownPt: CGPoint = .zero
  var lastTouchPt: CGPoint = .zero
  var gestureStartKey: Key?
  var gestureDownPt: CGPoint = .zero
  var gesturePathLen: CGFloat = 0
  var gestureState: GestureState = .none
  var activeFlickAlt: MalayalamPickerCatalog.Alt?
  var lastShiftTapTime: CFTimeInterval = 0
  var lastSpaceTapTime: CFTimeInterval = 0

  var glidePxPts: [CGPoint] = []
  var glideNormX: [Float] = []
  var glideNormY: [Float] = []
  var glideTimeMs: [Int64] = []
  var glideVisitedMask: UInt32 = 0
  var glidePreviewWord: String = ""
  var strokeNumber: Int = 0
  var lookingAhead: Bool = false
  var lookedAheadMs: Int64 = 0
  var wordsOnTheWay: Bool = false
  var wordOnLift: String = ""
  private var lookAheadTimer: Timer?

  /// Smooth mid-glide Suggest-bar resize screen-Y anchoring (`v1.65.12`/`v1.65.13`), strictly on `.alpha`.
  var touchRawYAnchored: Bool = false
  private var touchGridDistFromBottom: CGFloat = 0

  // Space cursor slide & Backspace swipe-left state.
  var spaceDownPt: CGPoint = .zero
  var spaceDragAccumX: CGFloat = 0
  var spaceDragMoved: Bool = false
  var backspaceSwipeWords: Int = 0
  private var backspaceRepeatTimer: Timer?

  // Long-press timer & inline alt-character popup state.
  private var longPressTimer: Timer?
  var longPressOriginPt: CGPoint = .zero
  private var popupAnchorKey: Key?
  private var popupAlts: [MalayalamPickerCatalog.Alt] = []
  private var popupRect: CGRect = .zero
  private var popupCellRects: [CGRect] = []
  private var popupSelectedIndex: Int = 0
  private var keyPreviewKey: Key?

  // Touch calibration snapshot & last synced glide layout.
  var touchCalib: TouchCalibration.Snapshot = .identity
  private var syncedKeyLayoutWidth: CGFloat = -1
  private var syncedKeyLayoutHeight: CGFloat = -1
  private var syncedKeyLayoutNumberRow: Bool = false

  // MARK: - Subcomponents (`HandwritingPad`, `SettingsPanel`, `GlideSignView`, `HintPainter`)

  lazy var writing = HandwritingPad(view: self)
  lazy var settingsPanel = SettingsPanel(host: self)
  var settingsOpen: Bool = false
  var settingsPreviewMode: SettingsPreviewMode = .normal
  private var settingsShowingGlideSample: Bool = false
  private var settingsSavedPage: Page = .alpha

  let glideSignView = GlideSignView(frame: .zero)
  let hintPainter = HintPainter()
  var hintAvailable: Bool = true

  private let hapticGenerator = UIImpactFeedbackGenerator(style: .light)
  private var cachedAccessibilityElements: [UIAccessibilityElement] = []

  // MARK: - UIInputViewAudioFeedback

  var enableInputClicksWhenVisible: Bool {
    settings.keySoundEnabled
  }

  // MARK: - Init & Lifecycle

  override init(frame: CGRect) {
    super.init(frame: frame)
    commonInit()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    commonInit()
  }

  deinit {
    cancelTimers()
    forgetDismissTimer?.invalidate()
    hintPainter.clear()
    writing.closeHandwriting()
  }

  private func commonInit() {
    isOpaque = false
    backgroundColor = .clear
    isMultipleTouchEnabled = false
    contentMode = .redraw

    KeyboardSettings.registerBundledFonts()
    palette = settings.uiPalette(dark: isDarkMode)

    glideSignView.isHidden = true
    glideSignView.dragStageProvider = { [weak self] in
      self?.makeGlideDragStage() ?? GlideSignView.DragStage(
        containerBounds: .zero, keysTop: 0, edgeInset: 6, topMin: 4, bottomMin: 4)
    }
    glideSignView.onPlaced = { [weak self] normX, normY, isFinal in
      guard let self else { return }
      var next = self.settings
      next.glideX = normX
      next.glideY = normY
      self.applySettingsFromPanel(next, recordHistory: isFinal)
      self.updateGlideSignVisualState()
    }
    glideSignView.onSnapHaptic = { [weak self] in
      self?.performKeyHaptic()
    }
    addSubview(glideSignView)

    hintPainter.onNeedsDisplay = { [weak self] in
      self?.setNeedsDisplay()
    }
    hintPainter.onFinished = { [weak self] in
      self?.delegate?.keyboardDidNotifyHintActivity()
    }

    rebuildKeys()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = bounds.width
    guard w > 1 else { return }
    if settingsOpen {
      settingsPanel.layout(width: w)
    }
    layoutKeys(width: w)
    positionGlideSign()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle {
      refreshTheme()
    }
  }

  // MARK: - Public State Queries & API (for `KeyboardViewController`)

  var isDarkMode: Bool {
    settings.resolveDark(systemDark: traitCollection.userInterfaceStyle == .dark)
  }

  var isAlphaPage: Bool { page == .alpha }
  var isSettingsOpen: Bool { settingsOpen }
  var isHandwritingActive: Bool { writing.hwActive }
  var isPhantomHintShown: Bool { hintPainter.isShown }

  var showGlobeSwitchAvailable: Bool {
    settings.effectiveShowGlobe(needsInputModeSwitchKey: needsInputModeSwitchKey)
  }

  func showingBarPreview() -> Bool {
    settingsOpen && settingsPanel.isShowingBarPreview
  }

  func showingCandidatePreview() -> Bool {
    settingsOpen && settingsPanel.isShowingCandidatePreview
  }

  func isBarTouch() -> Bool {
    touchMode == .barTouch || touchMode == .barDrag || touchMode == .barPull
  }

  func isPickerScrolling() -> Bool {
    touchMode == .pickerScrollY || touchMode == .tunerScrollX
  }

  /// Computes the desired total height of `KeyboardView` for `width` (including inline `SettingsPanel`,
  /// auto-hiding `36pt` Suggest bar, or carried-over Suggest-bar height on expanded pickers).
  func preferredHeight(forWidth width: CGFloat) -> CGFloat {
    let w = width > 1 ? width : max(320, bounds.width)
    recomputeGeometry(forWidth: w)
    var h = CGFloat(geo.height)
    if hasSuggestionBarSpace() {
      h += Self.suggestionBarHeightPt - topPadTrim()
    } else if isCandidatePickerPage() && spacePickerIncludesBarHeight {
      h += spacePickerExtraHeight()
    }
    if settingsOpen {
      h += settingsPanel.height
    } else if lookPreview {
      h += Self.previewBannerHeightPt
    }
    return ceil(max(120, h))
  }

  func refreshTheme() {
    palette = settings.uiPalette(dark: isDarkMode)
    bgCache.invalidate()
    syncGlideSignLook()
    if settingsOpen {
      settingsPanel.layout(width: bounds.width)
    }
    setNeedsDisplay()
  }

  func applySettings(_ next: KeyboardSettings) {
    let prevRows = settings.numberRow
    let prevGlobe = settings.showGlobe
    let prevHeight = preferredHeight(forWidth: bounds.width)
    let prevBar = settings.suggestionBar
    settings = next
    palette = settings.uiPalette(dark: isDarkMode)
    bgCache.invalidate()
    syncGlideSignLook()
    if prevRows != next.numberRow || prevGlobe != next.showGlobe || prevBar != next.suggestionBar {
      rebuildKeys()
    }
    if bounds.width > 1 {
      if settingsOpen {
        settingsPanel.layout(width: bounds.width)
      }
      layoutKeys(width: bounds.width)
      positionGlideSign()
    }
    let nextHeight = preferredHeight(forWidth: bounds.width)
    if abs(nextHeight - prevHeight) > 0.5 {
      delegate?.keyboardDidChangeHeight()
    }
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func updateState(
    malayalam: Bool,
    showGlobe: Bool,
    returnKeyType: UIReturnKeyType,
    bypassFieldKind: Int = FieldClassifier.bypassNone,
    numericField: Bool = false
  ) {
    let changed =
      malayalamMode != malayalam
      || needsInputModeSwitchKey != showGlobe
      || self.returnKeyType != returnKeyType
      || self.bypassFieldKind != bypassFieldKind
      || self.numericField != numericField
    malayalamMode = malayalam
    needsInputModeSwitchKey = showGlobe
    self.returnKeyType = returnKeyType
    self.bypassFieldKind = bypassFieldKind
    self.numericField = numericField
    if changed {
      rebuildKeys()
      if bounds.width > 1 {
        layoutKeys(width: bounds.width)
      }
      setNeedsDisplay()
      rebuildAccessibilityElements()
    }
  }

  func setTouchCalibration(_ snapshot: TouchCalibration.Snapshot) {
    touchCalib = snapshot
  }

  func setSpacePredictions(
    _ predictions: [SpacePrediction],
    inlineAltLimit: Int = RecentWord.inlineReplaceLimit,
    replaceTarget: String = ""
  ) {
    let hadBar = hasSuggestionBarSpace()
    if wordsOnTheWay {
      wordsOnTheWay = false
      wordOnLift = ""
    }
    barInlineAltLimit = max(0, inlineAltLimit)
    spacePredictions = predictions
    barReplaceTarget = replaceTarget
    spacePrediction = predictions.first(where: { !$0.isPrefixGroup && !$0.isEmoji && !Self.isReplaceAlternate($0) })
      ?? predictions.first(where: { !$0.isPrefixGroup && !$0.isEmoji })
    rebuildVisibleBarPredictions()
    barScrollX = 0
    barLayoutDirty = true

    let nowBar = hasSuggestionBarSpace()
    if hadBar != nowBar {
      if bounds.width > 1 {
        layoutKeys(width: bounds.width)
      }
      delegate?.keyboardDidChangeHeight()
    } else if bounds.width > 1 {
      updateSuggestionBarRects(width: bounds.width)
    }
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func setSpaceChoice(_ choice: String?) {
    let next = choice ?? ""
    if spaceChoice != next {
      spaceChoice = next
      barLayoutDirty = true
      if bounds.width > 1 {
        updateSuggestionBarRects(width: bounds.width)
      }
      setNeedsDisplay()
    }
  }

  func setSpacePickerFallback(
    starters: [SpacePrediction],
    emojis: [SpacePrediction],
    bufferNeedsSpace: Bool,
    canAttachPunct: Bool
  ) {
    pickerFallbackStarters = starters
    pickerFallbackEmojis = emojis
    pickerBufferNeedsSpace = bufferNeedsSpace
    pickerCanAttachPunct = canAttachPunct
    if page == .spacePredPicker {
      rebuildKeys()
      if bounds.width > 1 { layoutKeys(width: bounds.width) }
      setNeedsDisplay()
    }
  }

  func setUndoState(available: Bool, prominent: Bool) {
    let hadBar = hasSuggestionBarSpace()
    if undoAvailable == available && undoProminent == prominent { return }
    undoAvailable = available
    undoProminent = prominent
    barLayoutDirty = true
    let nowBar = hasSuggestionBarSpace()
    if hadBar != nowBar {
      if bounds.width > 1 { layoutKeys(width: bounds.width) }
      delegate?.keyboardDidChangeHeight()
    } else if page == .spacePredPicker {
      rebuildKeys()
      if bounds.width > 1 { layoutKeys(width: bounds.width) }
    } else if bounds.width > 1 {
      updateSuggestionBarRects(width: bounds.width)
    }
    setNeedsDisplay()
  }

  func setDefaultPage(numeric: Bool) {
    numericField = numeric
    let target: Page = numeric ? .numpad : .alpha
    if page != target && !settingsOpen {
      let hadBar = reservesBarHeight()
      writing.closeHandwriting()
      clearGlidePickerAssist(clearStroke: true)
      clearGlideAltHw()
      page = target
      finishPageChange(hadBarSpace: hadBar)
    }
  }

  func exitMalayalamPicker(clearUndo: Bool = false) {
    if clearUndo {
      clearAutoGlideUndo()
    }
    if page == .mlPicker || page == .glidePicker || page == .spacePredPicker || page == .emoji {
      let hadBar = reservesBarHeight()
      clearGlidePickerAssist(clearStroke: false)
      clearGlideAltHw()
      page = numericField ? .numpad : .alpha
      spacePickerIncludesBarHeight = false
      finishPageChange(hadBarSpace: hadBar)
    }
  }

  func resetShift() {
    if shiftState != .off {
      shiftState = .off
      if page == .alpha {
        rebuildKeys()
        if bounds.width > 1 { layoutKeys(width: bounds.width) }
        setNeedsDisplay()
      }
    }
  }

  func clearAutoGlideUndo() {
    lastAutoGlideResult = nil
    lastAutoGlideStrokeSnapshot = nil
    lastAutoGlideAttachMode = false
    lastAutoGlideAltHw = nil
    lastAutoGlideStroke0 = nil
    lastAutoGlideHwPlausible = false
    lastAutoHwResult = nil
    lastAutoHwStroke0 = nil
    lastAutoHwAltGlide = nil
    lastAutoHwAltGlideAttach = false
  }

  func dismissGlideLetters() {
    glideSignView.removeNow()
  }

  func restoreGlideLetters() {
    if settingsShowingGlideSample {
      showGlideSignSample()
    }
  }

  func openSettings() {
    guard !settingsOpen else { return }
    cancelTouchState()
    hintPainter.clear()
    writing.closeHandwriting()
    dismissPendingForget()
    settingsSavedPage = (page == .alpha || page == .numpad) ? page : .alpha
    settingsOpen = true
    page = .alpha
    settingsPanel.open(width: max(320, bounds.width))
    rebuildKeys()
    if bounds.width > 1 {
      layoutKeys(width: bounds.width)
    }
    delegate?.keyboardDidChangeHeight()
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func closeSettings() {
    guard settingsOpen else { return }
    settingsOpen = false
    settingsShowingGlideSample = false
    settingsPreviewMode = .normal
    settingsPanel.close()
    glideSignView.isDraggable = false
    glideSignView.removeNow()
    page = numericField ? .numpad : settingsSavedPage
    rebuildKeys()
    if bounds.width > 1 {
      layoutKeys(width: bounds.width)
    }
    delegate?.keyboardDidChangeHeight()
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func showPhantomHint(_ tipId: Int, turn: Int = 0, onPreview: Bool = false) {
    guard hintAvailable, page == .alpha, !settingsOpen, !writing.hwActive else { return }
    hintPainter.play(tip: tipId, turn: turn, onPreview: onPreview)
    setNeedsDisplay()
  }

  func clearPhantomHint() {
    if hintPainter.isShown {
      hintPainter.clear()
      setNeedsDisplay()
    }
  }

  // MARK: - Geometry & Key Layout (`v1.65.12`/`v1.65.13` Smooth Mid-Glide Resize)

  func recomputeGeometry(forWidth width: CGFloat) {
    let w = max(240, width)
    // Reserve the 36pt Suggest bar inside the 50% screen ceiling so turning the bar on/off never
    // resizes the keys.
    let screenH = max(
      568,
      window?.windowScene?.screen.bounds.height ?? 852
    )
    let reserveBar: CGFloat = settings.suggestionBar ? Self.suggestionBarHeightPt : 0
    let maxKeysH = max(120, screenH * CGFloat(KeyGeometry.maxScreenHeightFraction) - reserveBar)
    geo.compute(
      profile: .iphone,
      fields: settings.fields,
      widthPx: Float(w),
      maxHeightPx: Float(maxKeysH),
      density: 1.0
    )
    sidePad = CGFloat(geo.sidePad)
    keyGapX = CGFloat(geo.gapX)
    keyGapY = CGFloat(geo.rowGap)
    topPad = CGFloat(geo.topPad)
    bottomPad = CGFloat(geo.bottomGap)
    keyHeight = CGFloat(geo.capH)
    keyRadius = settings.keycap == .circle
      ? keyHeight * 0.5
      : min(8, max(4, keyHeight * 0.14))
  }

  func layoutKeys(width: CGFloat) {
    guard width > 1 else { return }
    let prevKeysTop = keysTop
    let prevBarH = suggestionBarHeight()
    let prevEffTopPad = effectiveTopPad()
    let prevPage = lastLaidOutPage

    recomputeGeometry(forWidth: width)
    let panelTop: CGFloat = settingsOpen ? settingsPanel.height : (lookPreview ? Self.previewBannerHeightPt : 0)
    keysTop = panelTop
    let barH = suggestionBarHeight()
    let effTopPad = effectiveTopPad()
    let gridTop = keysTop + barH + effTopPad
    let prevGridTop = prevKeysTop + prevBarH + prevEffTopPad
    let gridTopDy = gridTop - prevGridTop

    // v1.65.12/v1.65.13: Smooth mid-glide Suggest-bar resize rebasing strictly on `.alpha`!
    // Never shift during `touchesBegan`, settings, bar touches, or candidate pickers.
    if prevPage == .alpha && page == .alpha
      && abs(gridTopDy) > 0.5
      && activeTouch != nil
      && !settingsOpen
      && !isBarTouch()
    {
      tapDownPt.y += gridTopDy
      lastTouchPt.y += gridTopDy
      gestureDownPt.y += gridTopDy
      writing.hwDownPt.y += gridTopDy
      spaceDownPt.y += gridTopDy
      longPressOriginPt.y += gridTopDy
      pickerScrollDownY += gridTopDy
      for i in 0..<glidePxPts.count {
        glidePxPts[i].y += gridTopDy
      }
    }

    lastLayoutWidth = width
    lastLaidOutPage = page

    let usableW = max(1, width - 2 * sidePad)
    lastUnitW = usableW / 10.0

    if showingCandidatePreview() {
      layoutSettingsCandidatePreview(width: width)
      return
    }

    if isCandidatePickerPage() {
      layoutCandidatePickerKeys(width: width)
      updateSuggestionBarRects(width: width)
      return
    }

    if page == .mlPicker {
      layoutMalayalamPicker(width: width)
      updateSuggestionBarRects(width: width)
      return
    }

    let rowCount = rows.count
    let shape = settings.keycap
    for r in 0..<rowCount {
      let row = rows[r]
      guard !row.isEmpty else { continue }
      let rowTop = gridTop + CGFloat(r) * (keyHeight + keyGapY)
      var totalWeight: CGFloat = 0
      for k in row { totalWeight += k.weight }
      if totalWeight <= 0 { totalWeight = CGFloat(row.count) }

      var x = sidePad
      let halfGapX = keyGapX * 0.5
      let halfGapY = keyGapY * 0.5
      for (ci, k) in row.enumerated() {
        let slotW = usableW * (k.weight / totalWeight)
        let left = x + halfGapX
        let right = x + slotW - halfGapX
        let capW = max(1, right - left)

        let drawRect: CGRect
        if shape == .circle && k.weight <= 1.05 && !k.special {
          let side = min(capW, keyHeight)
          let cx = x + slotW * 0.5
          let cy = rowTop + keyHeight * 0.5
          drawRect = CGRect(x: cx - side * 0.5, y: cy - side * 0.5, width: side, height: side)
        } else {
          drawRect = CGRect(x: left, y: rowTop, width: capW, height: keyHeight)
        }
        k.bounds = drawRect

        let hitL = (ci == 0 || row[ci - 1].code == .spacer) ? 0 : x
        let hitR = (ci == row.count - 1 || row[ci + 1].code == .spacer) ? width : (x + slotW)
        let hitT = r == 0 ? (rowTop - effTopPad) : (rowTop - halfGapY)
        let hitB = r == rowCount - 1 ? (rowTop + keyHeight + bottomPad) : (rowTop + keyHeight + halfGapY)
        k.hitBounds = CGRect(x: hitL, y: hitT, width: max(1, hitR - hitL), height: max(1, hitB - hitT))
        x += slotW
      }
    }

    updateSuggestionBarRects(width: width)
    if page == .alpha && !settingsOpen && !lookPreview {
      syncGlideKeyLayoutIfNeeded(width: width)
    }
    if writing.hwActive {
      writing.layoutHandwritingRects(width: width)
    }
  }

  private func layoutMalayalamPicker(width: CGFloat) {
    let usableW = max(1, width - 2 * sidePad)
    let totalH = max(120, CGFloat(geo.height) - topPad - bottomPad)
    let nRows = max(1, rows.count)
    let rowH = totalH / CGFloat(nRows)
    let top0 = keysTop + topPad
    for (r, row) in rows.enumerated() {
      let y = top0 + CGFloat(r) * rowH
      var totalW: CGFloat = 0
      for k in row { totalW += k.weight }
      if totalW <= 0 { totalW = CGFloat(row.count) }
      var x = sidePad
      for k in row {
        let kw = usableW * (k.weight / totalW)
        let rect = CGRect(x: x, y: y, width: kw, height: rowH)
        k.bounds = rect
        k.hitBounds = rect
        x += kw
      }
    }
  }

  private func layoutSettingsCandidatePreview(width: CGFloat) {
    // Build a read-only 4-row zero-gap mosaic preview so the user sees Cand 1 -> Cand 2 live.
    rows.removeAll(keepingCapacity: true)
    scrollRows.removeAll(keepingCapacity: true)
    pickerControls.removeAll(keepingCapacity: true)
    pickerScrollable = false

    let usableW = max(1, width - 2 * sidePad)
    let totalH = max(120, CGFloat(geo.height) - topPad - bottomPad)
    let nRows = 4
    let colsPerRow = 3
    let rowH = totalH / CGFloat(nRows)
    let top0 = keysTop + topPad
    let items = Self.previewCandidateMosaic
    let total = items.count
    for r in 0..<nRows {
      var row: [Key] = []
      let y = top0 + CGFloat(r) * rowH
      let cw = usableW / CGFloat(colsPerRow)
      for c in 0..<colsPerRow {
        let idx = r * colsPerRow + c
        guard idx < total else { continue }
        let cand = items[idx]
        let shade = total <= 1 ? Float(0) : Float(idx) / Float(total - 1)
        let k = Key(
          code: .glideWord, value: cand.text, label: cand.text,
          pickerShade: shade, glideCand: cand, weight: 10.0 / CGFloat(colsPerRow))
        let rect = CGRect(x: sidePad + CGFloat(c) * cw, y: y, width: cw, height: rowH)
        k.bounds = rect
        k.hitBounds = rect
        row.append(k)
      }
      rows.append(row)
    }
  }

  private func syncGlideKeyLayoutIfNeeded(width: CGFloat) {
    guard abs(width - syncedKeyLayoutWidth) > 0.5
      || abs(keyHeight - syncedKeyLayoutHeight) > 0.5
      || settings.numberRow != syncedKeyLayoutNumberRow
    else { return }

    let pitch = max(1, keyHeight + keyGapY)
    let unitW = max(1, lastUnitW)
    let alphaTop = keysTop + suggestionBarHeight() + alphaTopPadPx()
    var letters: [UInt8] = []
    var xs: [Float] = []
    var ys: [Float] = []
    letters.reserveCapacity(26)
    xs.reserveCapacity(26)
    ys.reserveCapacity(26)
    for row in rows {
      for k in row {
        guard let pk = k.pickerKey, pk.utf8.count == 1, let b = pk.utf8.first,
          b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z")
        else { continue }
        letters.append(b)
        xs.append(Float((k.bounds.midX - sidePad) / unitW))
        ys.append(Float((k.bounds.midY - alphaTop) / pitch))
      }
    }
    guard letters.count == 26 else { return }
    syncedKeyLayoutWidth = width
    syncedKeyLayoutHeight = keyHeight
    syncedKeyLayoutNumberRow = settings.numberRow
    delegate?.keyboardDidSyncGlideKeyLayout(letters, normX: xs, normY: ys)
  }

  // MARK: - Key Construction

  func rebuildKeys() {
    rows.removeAll(keepingCapacity: true)
    if showingCandidatePreview() {
      return
    }
    if page == .mlPicker {
      resetPickerScroll()
      buildMalayalamPickerRows()
      return
    }
    if page == .glidePicker {
      buildCandidatePickerRows(forGlide: true)
      return
    }
    if page == .spacePredPicker {
      buildCandidatePickerRows(forGlide: false)
      return
    }
    if page == .emoji {
      buildEmojiPickerRows()
      return
    }
    resetPickerScroll()
    if page == .numpad {
      buildNumpadRows()
      return
    }

    if page == .alpha {
      if settings.numberRow {
        rows.append(makeSimpleRow(SymbolPanes.row1Digits))
      }
      let upper = shiftState != .off
      var r1: [Key] = []
      r1.reserveCapacity(10)
      for i in 0..<SymbolPanes.row1Alpha.count {
        let base = SymbolPanes.row1Alpha[i]
        let digit = settings.numberRow ? nil : SymbolPanes.row1Digits[i]
        r1.append(makeAlphaKey(base: base, digitAlt: digit, upper: upper))
      }
      rows.append(r1)

      // Classic 9-key staggered home row: 0.5-unit edge spacers keep QWERTY stagger and
      // extend 'a' and 'l' hitBounds to the screen edges for forgiving thumb taps.
      var r2: [Key] = []
      r2.reserveCapacity(11)
      r2.append(Key(code: .spacer, weight: 0.5, special: true))
      for base in SymbolPanes.row2Alpha {
        r2.append(makeAlphaKey(base: base, digitAlt: nil, upper: upper))
      }
      r2.append(Key(code: .spacer, weight: 0.5, special: true))
      rows.append(r2)

      var r3: [Key] = []
      r3.reserveCapacity(9)
      r3.append(Key(code: .shift, weight: 1.5, special: true))
      for base in SymbolPanes.row3Alpha {
        r3.append(makeAlphaKey(base: base, digitAlt: nil, upper: upper))
      }
      r3.append(Key(code: .backspace, weight: 1.5, special: true))
      rows.append(r3)
    } else {
      let panes = SymbolPanes.panes(numberRow: settings.numberRow)
      let paneIdx: Int = {
        switch page {
        case .sym1: return 0
        case .sym2: return min(1, panes.count - 1)
        case .sym3: return min(2, panes.count - 1)
        case .sym4: return min(3, panes.count - 1)
        default: return 0
        }
      }()
      let spec = panes[paneIdx]
      for rSpec in spec.upperRows {
        rows.append(rSpec.direct ? makeDirectRow(rSpec.keys) : makeSimpleRow(rSpec.keys))
      }
      let nextCode = pageCode(forSymIndex: spec.nextPaneIndex)
      rows.append(
        makeSymbolSwitcherRow(
          switchCode: nextCode,
          switchLabel: spec.nextSwitchLabel,
          rowSpec: spec.switcherRow
        )
      )
    }

    // Bottom row (NO custom Voice mic key on iOS!): keep '?' while tightening flanking
    // punctuation so Space gains ~20% width on standard iPhones.
    let globe = showGlobeSwitchAvailable
    let symW: CGFloat = globe ? 1.20 : 1.35
    let punctL: CGFloat = globe ? 0.75 : 0.80
    let globeW: CGFloat = globe ? 0.90 : 0
    let spaceW: CGFloat = globe ? 4.15 : 4.75
    let qW: CGFloat = globe ? 0.75 : 0.80
    let dotW: CGFloat = globe ? 0.75 : 0.80
    let enterW: CGFloat = globe ? 1.50 : 1.50

    var bottom: [Key] = []
    bottom.reserveCapacity(7)
    bottom.append(
      Key(
        code: page == .alpha ? .pageSym1 : .pageAlpha,
        value: "",
        label: page == .alpha ? SymbolPanes.alphaSwitcherLabel(numberRow: settings.numberRow) : "abc",
        weight: symW,
        special: true
      )
    )
    bottom.append(
      Key(
        code: .text,
        value: ",",
        label: ",",
        alts: [
          MalayalamPickerCatalog.Alt(label: ":", text: ":", direct: false),
          MalayalamPickerCatalog.Alt(label: Self.altOpenEmoji, text: Self.altOpenEmoji, direct: true),
          MalayalamPickerCatalog.Alt(label: ";", text: ";", direct: true),
          MalayalamPickerCatalog.Alt(label: "\\", text: "\\", direct: false),
          MalayalamPickerCatalog.Alt(label: "`", text: "`", direct: false),
        ],
        weight: punctL,
        special: true
      )
    )
    if globe {
      bottom.append(Key(code: .globe, weight: globeW, special: true))
    }
    bottom.append(
      Key(
        code: .space,
        value: " ",
        label: malayalamMode ? "വരമൊഴി" : "English",
        weight: spaceW,
        special: false
      )
    )
    bottom.append(makeBottomAuxPunctKey(weight: qW))
    bottom.append(
      Key(
        code: .text,
        value: ".",
        label: ".",
        alts: [
          MalayalamPickerCatalog.Alt(label: "-", text: "-", direct: false),
          MalayalamPickerCatalog.Alt(label: "_", text: "_", direct: false),
          MalayalamPickerCatalog.Alt(label: "/", text: "/", direct: true),
          MalayalamPickerCatalog.Alt(label: "\u{2026}", text: "\u{2026}", direct: true),
          MalayalamPickerCatalog.Alt(label: "~", text: "~", direct: false),
        ],
        weight: dotW,
        special: true
      )
    )
    bottom.append(Key(code: .enter, weight: enterW, special: true))
    rows.append(bottom)
  }

  private func pageCode(forSymIndex idx: Int) -> KeyCode {
    switch idx {
    case 1: return .pageSym1
    case 2: return .pageSym2
    case 3: return .pageSym3
    case 4: return .pageSym4
    default: return .pageSym1
    }
  }

  private func makeAlphaKey(base: String, digitAlt: String?, upper: Bool) -> Key {
    let ch = upper ? base.uppercased() : base
    var alts: [MalayalamPickerCatalog.Alt]?
    if let digitAlt {
      alts = [MalayalamPickerCatalog.Alt(label: digitAlt, text: digitAlt, direct: false)]
    }
    return Key(
      code: .text,
      value: ch,
      label: ch,
      pickerKey: base,
      alts: alts,
      weight: 1.0,
      special: false
    )
  }

  private func makeSimpleRow(_ chars: [String]) -> [Key] {
    chars.map { s in
      Key(code: .text, value: s, label: s, alts: SymbolPanes.altsForSymbol(s), weight: 1.0, special: false)
    }
  }

  private func makeDirectRow(_ chars: [String]) -> [Key] {
    chars.map { s in
      Key(
        code: .direct,
        value: s,
        label: SymbolPanes.displayLabelForDirect(s),
        alts: SymbolPanes.altsForSymbol(s),
        weight: 1.0,
        special: false
      )
    }
  }

  private func makeSymbolSwitcherRow(
    switchCode: KeyCode, switchLabel: String, rowSpec: SymbolPanes.RowSpec
  ) -> [Key] {
    let count = max(1, rowSpec.keys.count)
    let perKeyW = 7.0 / CGFloat(count)
    var row: [Key] = []
    row.reserveCapacity(count + 2)
    row.append(Key(code: switchCode, label: switchLabel, weight: 1.5, special: true))
    for s in rowSpec.keys {
      if rowSpec.direct {
        row.append(
          Key(
            code: .direct,
            value: s,
            label: SymbolPanes.displayLabelForDirect(s),
            alts: SymbolPanes.altsForSymbol(s),
            weight: perKeyW,
            special: false
          )
        )
      } else {
        row.append(
          Key(
            code: .text,
            value: s,
            label: s,
            alts: SymbolPanes.altsForSymbol(s),
            weight: perKeyW,
            special: false
          )
        )
      }
    }
    row.append(Key(code: .backspace, weight: 1.5, special: true))
    return row
  }

  private func makeBottomAuxPunctKey(weight: CGFloat) -> Key {
    if page == .alpha && bypassFieldKind == FieldClassifier.bypassEmail {
      return Key(code: .direct, value: "@", label: "@", alts: directAlts(["?", "_", "-"]), weight: weight, special: true)
    }
    if page == .alpha && bypassFieldKind == FieldClassifier.bypassURI {
      return Key(code: .direct, value: "/", label: "/", alts: directAlts(["?", ":", "&", "="]), weight: weight, special: true)
    }
    return Key(code: .text, value: "?", label: "?", weight: weight, special: true)
  }

  private func buildNumpadRows() {
    for specRow in SymbolPanes.numpadRows {
      var row: [Key] = []
      row.reserveCapacity(specRow.count)
      for s in specRow {
        let alts = s.alts.isEmpty ? nil : directAlts(s.alts)
        switch s.kind {
        case .direct(let ch):
          row.append(Key(code: .direct, value: ch, label: s.label, alts: alts, weight: CGFloat(s.weight), special: s.special))
        case .backspace:
          row.append(Key(code: .backspace, weight: CGFloat(s.weight), special: true))
        case .pageSym(let lbl):
          row.append(Key(code: .pageSym1, label: lbl, weight: CGFloat(s.weight), special: true))
        case .enter:
          row.append(Key(code: .enter, weight: CGFloat(s.weight), special: true))
        }
      }
      rows.append(row)
    }
  }

  private func buildMalayalamPickerRows() {
    let matrix = MalayalamPickerCatalog.buildMatrix(for: mlPickerBaseKey)
    let closeStartCol = MalayalamPickerCatalog.gridCols - MalayalamPickerCatalog.closeSpanCols
    for r in 0..<MalayalamPickerCatalog.gridRows {
      var row: [Key] = []
      row.reserveCapacity(MalayalamPickerCatalog.gridCols)
      for c in 0..<MalayalamPickerCatalog.gridCols {
        if r == MalayalamPickerCatalog.gridRows - 1 && c == closeStartCol {
          row.append(Key(code: .pickerClose, weight: CGFloat(MalayalamPickerCatalog.closeSpanCols), special: true))
          break
        }
        if let tile = matrix[r][c] {
          row.append(
            Key(
              code: .pickerAlt,
              value: tile.alt.text,
              label: tile.alt.label,
              pickerAlt: tile.alt,
              pickerShade: tile.shade,
              weight: 1.0,
              special: false
            )
          )
        } else {
          row.append(Key(code: .spacer, weight: 1.0, special: true))
        }
      }
      rows.append(row)
    }
  }

  private func directAlts(_ values: [String]) -> [MalayalamPickerCatalog.Alt] {
    values.map { MalayalamPickerCatalog.Alt(label: $0, text: $0, direct: true) }
  }

  // MARK: - Page & Picker Open/Close Helpers

  func finishPageChange(hadBarSpace: Bool) {
    rebuildKeys()
    if bounds.width > 1 {
      layoutKeys(width: bounds.width)
    }
    let nowBarSpace = reservesBarHeight()
    if hadBarSpace != nowBarSpace {
      delegate?.keyboardDidChangeHeight()
    }
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func openMalayalamPicker(for baseKey: String) {
    guard MalayalamPickerCatalog.hasKey(baseKey) else { return }
    let hadBar = reservesBarHeight()
    dismissKeyPopup()
    mlPickerBaseKey = baseKey
    page = .mlPicker
    performKeyHaptic()
    delegate?.keyboardDidUseHintFeature(PhantomHint.longPress)
    finishPageChange(hadBarSpace: hadBar)
  }

  func closeGlidePicker() {
    clearGlidePickerAssist(clearStroke: false)
    clearGlideAltHw()
    let hadBar = reservesBarHeight()
    page = .alpha
    pickerScrollY = 0
    glideResult = .empty
    glideCandidates = []
    glideCanAttach = false
    glideAttachMode = false
    spacePickerIncludesBarHeight = false
    finishPageChange(hadBarSpace: hadBar)
  }

  func exitGlideTunerMode() {
    glideTuneMode = false
    glideSlotTuner = nil
    activeTunerScorer = nil
    spaceTunerSource = nil
    spaceTunerPool = []
    spaceTunerRawPool = []
    glideTunerPool = []
    tunerAnchors = []
    tunerHeaderRows = 1
    tunerHeaderDividerY = -1
    tunerReturnToAlpha = false
    tunerPrefixMode = false
    tunerScrollX = 0
    tunerMaxScrollX = 0
    if touchMode == .tunerScrollX { touchMode = .idle }
    clearGlideTunerPreview()
    pickerScrollY = 0
    rebuildKeys()
    if bounds.width > 1 { layoutKeys(width: bounds.width) }
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func findPickerControl(at pt: CGPoint) -> Key? {
    for ctrl in pickerControls where ctrl.code != .spacer {
      if ctrl.hitBounds.contains(pt) || ctrl.bounds.contains(pt) {
        return ctrl
      }
    }
    return nil
  }

  // MARK: - Hit Testing

  func findKey(at pt: CGPoint) -> Key? {
    if isCandidatePickerPage() {
      if let ctrl = findPickerControl(at: pt) {
        return ctrl
      }
      if pickerScrollable && pt.y >= pickerViewportTop && pt.y <= pickerViewportBottom {
        let sy = pt.y + pickerScrollY
        let optClipR = bounds.width - sidePad - 6
        for row in scrollRows {
          let xScroll = tunerMaxScrollX > 0 && Self.isTunerOptionRow(row)
          if xScroll && (pt.x < sidePad - 2 || pt.x > optClipR + 2) { continue }
          let sx = xScroll ? (pt.x + tunerScrollX) : pt.x
          for k in row where k.code != .spacer && k.code != .sectionHeader {
            if k.hitBounds.contains(CGPoint(x: sx, y: sy)) {
              return k
            }
          }
        }
        return nil
      }
    }

    var rawHit: Key?
    for row in rows {
      for k in row where k.code != .spacer && k.code != .sectionHeader {
        if k.hitBounds.contains(pt) {
          rawHit = k
          break
        }
      }
      if rawHit != nil { break }
    }

    guard page == .alpha, touchCalib.active, lastUnitW > 0 else {
      return rawHit
    }
    if let rawHit, letterByteOf(rawHit) == 0 {
      return rawHit
    }

    let pitch = max(1, keyHeight + keyGapY)
    var best: Key?
    var bestD2 = CGFloat.greatestFiniteMagnitude
    for row in rows {
      for k in row {
        let b = letterByteOf(k)
        guard b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z") else { continue }
        let idx = Int(b - UInt8(ascii: "a"))
        let cx = k.bounds.midX + CGFloat(touchCalib.muX[idx]) * lastUnitW
        let cy = k.bounds.midY + CGFloat(touchCalib.muY[idx]) * pitch
        let sx = max(0.12, CGFloat(touchCalib.sigmaX[idx])) * lastUnitW
        let sy = max(0.12, CGFloat(touchCalib.sigmaY[idx])) * pitch
        let dx = (pt.x - cx) / sx
        let dy = (pt.y - cy) / sy
        let d2 = dx * dx + dy * dy
        if d2 < bestD2 {
          bestD2 = d2
          best = k
        }
      }
    }
    if let best, bestD2 <= 6.25 {
      return best
    }
    return rawHit
  }

  func findKeyLoose(at pt: CGPoint) -> Key? {
    if let exact = findKey(at: pt) { return exact }
    var best: Key?
    var bestD2 = CGFloat.greatestFiniteMagnitude
    for row in rows {
      for k in row where k.code != .spacer && k.code != .sectionHeader {
        let dx = pt.x - k.bounds.midX
        let dy = pt.y - k.bounds.midY
        let d2 = dx * dx + dy * dy
        if d2 < bestD2 {
          bestD2 = d2
          best = k
        }
      }
    }
    return best
  }

  func letterByteOf(_ k: Key?) -> UInt8 {
    guard let pk = k?.pickerKey, pk.utf8.count == 1, let b = pk.utf8.first,
      b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z")
    else { return 0 }
    return b
  }

  // MARK: - Touch Handling & Gesture Engine

  private func eventYInCurrentLayout(localY: CGFloat) -> CGFloat {
    // v1.65.12/v1.65.13: Screen-bottom-anchored Y compensation strictly while dragging on `.alpha`
    // so mid-glide Suggest-bar open/close never causes a 36pt coordinate jump.
    if touchRawYAnchored && page == .alpha && !settingsOpen && !isBarTouch() {
      let currentGridTop = keysTop + suggestionBarHeight() + effectiveTopPad()
      let distFromBottom = bounds.height - localY
      return currentGridTop + (touchGridDistFromBottom - distFromBottom)
    }
    return localY
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first else { return }
    let rawPt = touch.location(in: self)

    // 1. Settings panel owns touches inside its top region.
    if settingsOpen {
      if settingsPanel.onTouch(phase: .began, point: rawPt) {
        activeTouch = touch
        return
      }
      if showingCandidatePreview() {
        return
      }
    }

    // 2. Phantom hint tap handling: only `×` or caption consumes the tap; all other touches clear
    //    the hint and pass straight through to the keyboard beneath!
    if hintPainter.isShown {
      let id = hintPainter.shown
      if hintPainter.isCloseTap(at: rawPt) {
        hintPainter.clear()
        delegate?.keyboardDidDismissHint(id)
        setNeedsDisplay()
        return
      }
      if hintPainter.isCaptionTap(at: rawPt) {
        hintPainter.clear()
        setNeedsDisplay()
        return
      }
      hintPainter.clear()
    }
    delegate?.keyboardDidNotifyHintActivity()

    // 3. Pending forget pill overlay.
    if pendingForgetWord != nil {
      if handlePendingForgetTap(at: rawPt) {
        return
      }
      dismissPendingForget()
    }

    // 4. Active handwriting pad owns all touches until closed.
    if writing.hwActive {
      activeTouch = touch
      writing.handleTouchBegan(touch, event: event)
      return
    }

    // 5. Dual glide/handwriting strip docked inside candidate pickers.
    if writing.hasGlideHwStrip {
      let hit = writing.hitTestGlideHwStrip(at: rawPt)
      if hit != -2 {
        activeTouch = touch
        writing.glideHwTouching = true
        writing.glideHwPressed = hit
        setNeedsDisplay()
        return
      }
    }

    // 6. Scrollable top punct/emoji strip inside `spacePredPicker`.
    if hasPickerTopStrip() && rawPt.y >= pickerTopStripTop - 4 && rawPt.y <= pickerTopStripBottom + 2 {
      activeTouch = touch
      pickerTopStripTouching = true
      pickerTopStripDragging = false
      pickerTopStripDownX = rawPt.x
      pickerTopStripStartScrollX = pickerTopStripScrollX
      pickerTopStripPressed = hitPickerTopStripSlot(at: rawPt)
      setNeedsDisplay()
      return
    }

    // 7. Auto-hiding Suggest bar above Row 0 on `.alpha`.
    if showsSuggestionBar() && rawPt.y >= keysTop && rawPt.y < keysTop + Self.suggestionBarHeightPt {
      activeTouch = touch
      beginBarTouch(at: CGPoint(x: rawPt.x, y: rawPt.y - keysTop))
      return
    }

    // 8. Normal key grid / candidate picker touch.
    activeTouch = touch
    touchMode = .idle
    touchRawYAnchored = false
    if page == .alpha && !settingsOpen {
      let gridTop = keysTop + suggestionBarHeight() + effectiveTopPad()
      touchRawYAnchored = true
      touchGridDistFromBottom = bounds.height - gridTop
    }

    let pt = rawPt // Never shift touchesBegan!
    tapDownPt = pt
    lastTouchPt = pt
    gestureDownPt = pt
    gesturePathLen = 0
    gestureState = .none
    activeFlickAlt = nil
    backspaceSwipeWords = 0
    spaceDragMoved = false
    spaceDragAccumX = 0

    let k = findKey(at: pt)
    activeKey = k
    tapDownKey = k
    gestureStartKey = k
    longPressOriginPt = pt

    if isCandidatePickerPage() {
      pickerScrollDownY = pt.y
      pickerScrollStartY = pickerScrollY
      tunerScrollDownX = pt.x
      tunerScrollStartX = tunerScrollX
      if let k, k.code == .glideWord || k.code == .spacePredItem || k.code == .glideGroup {
        scheduleCandidateLongPress(for: k)
      }
      setNeedsDisplay()
      return
    }

    if let k {
      if k.code == .space {
        spaceDownPt = pt
        writing.hwDownPt = pt
        writing.hwOriginKey = k
      } else if k.code == .backspace {
        writing.hwDownPt = pt
        writing.hwOriginKey = k
        scheduleBackspaceRepeat()
      } else if HandwritingPad.isHandwritingStartKey(k) {
        writing.hwDownPt = pt
        writing.hwOriginKey = k
        if k.code == .pageSym1 || k.code == .pageAlpha {
          scheduleSettingsLongPress()
        } else if let alts = k.alts, !alts.isEmpty {
          schedulePopupLongPress(for: k)
        }
      } else if page == .alpha && letterByteOf(k) != 0 {
        // Alpha letter key: ready for tap, flick-up, long-press Malayalam picker, or glide.
        keyPreviewKey = k
        beginGlideTrack(at: pt, key: k, event: event)
        scheduleAlphaLongPress(for: k)
      } else {
        keyPreviewKey = k.special ? nil : k
        if let alts = k.alts, !alts.isEmpty {
          schedulePopupLongPress(for: k)
        }
      }
    }
    setNeedsDisplay()
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = activeTouch, touches.contains(touch) else { return }
    let rawPt = touch.location(in: self)

    if settingsOpen {
      if settingsPanel.onTouch(phase: .moved, point: rawPt) {
        return
      }
      if showingCandidatePreview() { return }
    }

    if writing.hwActive {
      writing.handleTouchMoved(touch, event: event)
      return
    }

    if writing.glideHwTouching {
      let hit = writing.hitTestGlideHwStrip(at: rawPt)
      if hit != writing.glideHwPressed {
        writing.glideHwPressed = hit
        setNeedsDisplay()
      }
      return
    }

    if pickerTopStripTouching {
      let dx = rawPt.x - pickerTopStripDownX
      if !pickerTopStripDragging && abs(dx) > 8 && pickerTopStripMaxScrollX > 0 {
        pickerTopStripDragging = true
        pickerTopStripPressed = -1
      }
      if pickerTopStripDragging {
        pickerTopStripScrollX = max(0, min(pickerTopStripMaxScrollX, pickerTopStripStartScrollX - dx))
        setNeedsDisplay()
      } else {
        let hit = hitPickerTopStripSlot(at: rawPt)
        if hit != pickerTopStripPressed {
          pickerTopStripPressed = hit
          setNeedsDisplay()
        }
      }
      return
    }

    if isBarTouch() {
      moveBarTouch(to: CGPoint(x: rawPt.x, y: rawPt.y - keysTop))
      return
    }

    let pt = CGPoint(x: rawPt.x, y: eventYInCurrentLayout(localY: rawPt.y))

    // Inline long-press alt popup sliding.
    if touchMode == .longPressPopup {
      updatePopupSelection(at: pt)
      setNeedsDisplay()
      return
    }

    // Candidate picker vertical scroll / horizontal equalizer scroll.
    if isCandidatePickerPage() {
      let dx = pt.x - tapDownPt.x
      let dy = pt.y - pickerScrollDownY
      if touchMode == .idle {
        if tunerMaxScrollX > 0 && abs(dx) > 10 && abs(dx) > abs(dy) * 1.2
          && pt.y >= pickerViewportTop && pt.y <= pickerViewportBottom
        {
          cancelTimers()
          touchMode = .tunerScrollX
          activeKey = nil
        } else if pickerScrollable && abs(dy) > 10 {
          cancelTimers()
          touchMode = .pickerScrollY
          activeKey = nil
        }
      }
      if touchMode == .tunerScrollX {
        tunerScrollX = max(0, min(tunerMaxScrollX, tunerScrollStartX - (pt.x - tunerScrollDownX)))
        setNeedsDisplay()
      } else if touchMode == .pickerScrollY {
        pickerScrollY = max(0, min(pickerMaxScrollY, pickerScrollStartY - dy))
        setNeedsDisplay()
      }
      lastTouchPt = pt
      return
    }

    // Space bar cursor slide / upward flick / handwriting trigger.
    if let downK = tapDownKey, downK.code == .space {
      let dx = pt.x - spaceDownPt.x
      let dy = pt.y - spaceDownPt.y
      if touchMode == .idle {
        if dy < -26 && abs(dy) > abs(dx) * 1.35 {
          if !lookPreview && !settingsOpen && malayalamMode {
            // Upward drag from Space: if Space pill prediction exists and drag stays short, flick
            // accepts prediction; deeper drag opens offline handwriting pad!
            if spacePrediction != nil && !settings.suggestionBar && dy > -56 {
              touchMode = .spaceFlick
            } else {
              writing.hwOriginKey = downK
              writing.enterHandwriting(at: pt)
              return
            }
          }
        } else if abs(dx) > 14 && abs(dx) > abs(dy) * 1.2 {
          touchMode = .spaceDrag
          spaceDragMoved = true
          spaceDragAccumX = 0
          lastTouchPt = pt
          delegate?.keyboardDidUseHintFeature(PhantomHint.spaceCursor)
        }
      } else if touchMode == .spaceFlick {
        if dy < -56 && !lookPreview && !settingsOpen && malayalamMode {
          writing.hwOriginKey = downK
          writing.enterHandwriting(at: pt)
          return
        } else if dy > -14 {
          touchMode = .idle
        }
      } else if touchMode == .spaceDrag {
        spaceDragAccumX += pt.x - lastTouchPt.x
        let stepPx: CGFloat = 14
        while abs(spaceDragAccumX) >= stepPx {
          let dir = spaceDragAccumX > 0 ? 1 : -1
          spaceDragAccumX -= CGFloat(dir) * stepPx
          delegate?.keyboardDidMoveCursor(dir)
          performKeyHaptic()
        }
      }
      lastTouchPt = pt
      setNeedsDisplay()
      return
    }

    // Backspace swipe-left whole-word delete OR upward handwriting trigger.
    if let downK = tapDownKey, downK.code == .backspace {
      let dx = pt.x - tapDownPt.x
      let dy = pt.y - tapDownPt.y
      if touchMode == .idle {
        if dy < -28 && abs(dy) > abs(dx) * 1.4 && !lookPreview && !settingsOpen && malayalamMode && page == .alpha {
          cancelTimers()
          writing.hwOriginKey = downK
          writing.enterHandwriting(at: pt)
          return
        }
        if dx < -22 && abs(dx) > abs(dy) * 1.3 {
          cancelTimers()
          touchMode = .backspaceSwipe
          delegate?.keyboardDidUseHintFeature(PhantomHint.backspaceSwipe)
        }
      }
      if touchMode == .backspaceSwipe {
        let count = max(0, Int(floor((-dx - 16) / 34)) + 1)
        if count != backspaceSwipeWords {
          backspaceSwipeWords = count
          delegate?.keyboardDidBackspaceSwipeSelect(count)
          performKeyHaptic()
        }
      }
      lastTouchPt = pt
      setNeedsDisplay()
      return
    }

    // Other meta keys (`:`, `-`, `,`, `.`, `1#൧`, etc.) dragging upward into handwriting pad.
    if let downK = tapDownKey, page == .alpha, HandwritingPad.isHandwritingStartKey(downK),
      !lookPreview, !settingsOpen, malayalamMode
    {
      let dx = pt.x - writing.hwDownPt.x
      let dy = pt.y - writing.hwDownPt.y
      if dy < -28 && abs(dy) > abs(dx) * 1.35 && pt.y < downK.bounds.minY - 4 {
        cancelTimers()
        writing.hwOriginKey = downK
        writing.enterHandwriting(at: pt)
        return
      }
    }

    // Alpha letter gesture: flick-up Shift OR continuous glide (with 120Hz coalesced touch draining).
    if page == .alpha, let startK = gestureStartKey, letterByteOf(startK) != 0 {
      if let coalesced = event?.coalescedTouches(for: touch), !coalesced.isEmpty {
        for ct in coalesced {
          let rawC = ct.location(in: self)
          let cPt = CGPoint(x: rawC.x, y: eventYInCurrentLayout(localY: rawC.y))
          processAlphaMove(to: cPt, timestamp: ct.timestamp)
        }
      } else {
        processAlphaMove(to: pt, timestamp: touch.timestamp)
      }
      setNeedsDisplay()
      return
    }

    // Standard key tracking (symbol/numpad/ML picker).
    let movedDist = hypot(pt.x - longPressOriginPt.x, pt.y - longPressOriginPt.y)
    if movedDist > 12 {
      cancelTimers()
    }
    let cur = findKey(at: pt)
    if cur !== activeKey {
      activeKey = cur
      if let cur, !cur.special, page != .mlPicker {
        keyPreviewKey = cur
      } else {
        keyPreviewKey = nil
      }
    }
    lastTouchPt = pt
    setNeedsDisplay()
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = activeTouch, touches.contains(touch) else { return }
    let rawPt = touch.location(in: self)

    if settingsOpen {
      if settingsPanel.onTouch(phase: .ended, point: rawPt) {
        activeTouch = nil
        return
      }
      if showingCandidatePreview() {
        activeTouch = nil
        return
      }
    }

    if writing.hwActive {
      writing.handleTouchEnded(touch, event: event)
      activeTouch = nil
      return
    }

    if writing.glideHwTouching {
      let hit = writing.hitTestGlideHwStrip(at: rawPt)
      writing.glideHwTouching = false
      writing.glideHwPressed = -2
      activeTouch = nil
      if hit == -1 {
        let hwRes = glideAltHwResult
        let stroke0 = glideAltHwStroke0
        let altG = glideResult.isEmpty ? nil : glideResult
        let altAttach = glideAttachMode
        exitMalayalamPicker(clearUndo: false)
        writing.openHandwritingFromStroke(
          rawStroke0: stroke0,
          result: hwRes,
          altGlide: altG,
          altGlideAttach: altAttach,
          suppressAuto: true
        )
      } else if hit >= 0 && hit < glideAltHwResult.candidates.count {
        let cand = glideAltHwResult.candidates[hit]
        let emb = glideAltHwResult.embedding
        let replaceAuto = glideAltHwReplacesAutoCommit
        exitMalayalamPicker(clearUndo: false)
        performKeyHaptic()
        delegate?.keyboardDidCommitHandwriting(cand, embedding: emb, replaceAutoGlide: replaceAuto)
        releaseOneShotShift()
      }
      setNeedsDisplay()
      return
    }

    if pickerTopStripTouching {
      let wasDrag = pickerTopStripDragging
      let hit = wasDrag ? -1 : hitPickerTopStripSlot(at: rawPt)
      pickerTopStripTouching = false
      pickerTopStripDragging = false
      pickerTopStripPressed = -1
      activeTouch = nil
      if hit >= 0 && hit < pickerTopStripItems.count {
        commitPickerTopStripItem(pickerTopStripItems[hit])
      }
      setNeedsDisplay()
      return
    }

    if isBarTouch() {
      endBarTouch()
      return
    }

    let pt = CGPoint(x: rawPt.x, y: eventYInCurrentLayout(localY: rawPt.y))
    cancelTimers()

    if touchMode == .longPressPopup {
      commitPopupSelection()
      cancelTouchState()
      setNeedsDisplay()
      return
    }

    if touchMode == .pickerScrollY || touchMode == .tunerScrollX {
      cancelTouchState()
      setNeedsDisplay()
      return
    }

    if touchMode == .backspaceSwipe {
      let words = backspaceSwipeWords
      cancelTouchState()
      delegate?.keyboardDidBackspaceSwipeCommit(words)
      setNeedsDisplay()
      return
    }

    if touchMode == .spaceDrag {
      cancelTouchState()
      setNeedsDisplay()
      return
    }

    if touchMode == .spaceFlick {
      let pred = spacePrediction
      cancelTouchState()
      if let pred {
        performKeyHaptic()
        delegate?.keyboardDidCommitSpacePrediction(pred)
      }
      setNeedsDisplay()
      return
    }

    if gestureState == .flickUp, let alt = activeFlickAlt {
      cancelTouchState()
      performKeyHaptic()
      delegate?.keyboardDidUseHintFeature(PhantomHint.flickUp)
      if alt.direct {
        delegate?.keyboardDidInsertDirect(alt.text)
      } else {
        delegate?.keyboardDidTapText(alt.text)
      }
      releaseOneShotShift()
      setNeedsDisplay()
      return
    }

    if gestureState == .glide && glidePxPts.count >= 2 {
      finishGlide(at: pt, timestamp: touch.timestamp)
      setNeedsDisplay()
      return
    }

    let hitKey = findKey(at: pt) ?? activeKey
    let downK = tapDownKey
    let downPt = tapDownPt
    cancelTouchState()

    if let k = hitKey {
      // Record touch calibration offset on clean alpha taps.
      if page == .alpha, k === downK, let b = Optional(letterByteOf(k)), b != 0,
        lastUnitW > 0, keyHeight + keyGapY > 0
      {
        let ndx = Float((downPt.x - k.bounds.midX) / lastUnitW)
        let ndy = Float((downPt.y - k.bounds.midY) / (keyHeight + keyGapY))
        delegate?.keyboardDidObserveTouch(b, normDx: ndx, normDy: ndy)
      }
      activateKey(k)
    }
    setNeedsDisplay()
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = activeTouch, touches.contains(touch) else { return }
    let rawPt = touch.location(in: self)
    if settingsOpen {
      _ = settingsPanel.onTouch(phase: .cancelled, point: rawPt)
    }
    if writing.hwActive {
      writing.handleTouchCancelled()
    }
    if touchMode == .backspaceSwipe && backspaceSwipeWords > 0 {
      delegate?.keyboardDidBackspaceSwipeCommit(0)
    }
    writing.glideHwTouching = false
    writing.glideHwPressed = -2
    pickerTopStripTouching = false
    pickerTopStripDragging = false
    pickerTopStripPressed = -1
    cancelTouchState()
    setNeedsDisplay()
  }

  func cancelTimers() {
    longPressTimer?.invalidate()
    longPressTimer = nil
    barLongPressTimer?.invalidate()
    barLongPressTimer = nil
    backspaceRepeatTimer?.invalidate()
    backspaceRepeatTimer = nil
    lookAheadTimer?.invalidate()
    lookAheadTimer = nil
  }

  func cancelTouchState() {
    cancelTimers()
    dropWordsOnTheWay()
    activeTouch = nil
    activeKey = nil
    tapDownKey = nil
    gestureStartKey = nil
    keyPreviewKey = nil
    gestureState = .none
    activeFlickAlt = nil
    touchMode = .idle
    touchRawYAnchored = false
    activeBarSlot = -1
    barExpandActive = false
    barUndoActive = false
    backspaceSwipeWords = 0
    spaceDragMoved = false
    glidePxPts.removeAll(keepingCapacity: true)
    glideNormX.removeAll(keepingCapacity: true)
    glideNormY.removeAll(keepingCapacity: true)
    glideTimeMs.removeAll(keepingCapacity: true)
    glideVisitedMask = 0
    glidePreviewWord = ""
    dismissKeyPopup()
    fadeGlideSign()
  }

  func dismissKeyPopup() {
    popupAnchorKey = nil
    popupAlts.removeAll(keepingCapacity: true)
    popupRect = .zero
    popupCellRects.removeAll(keepingCapacity: true)
    popupSelectedIndex = 0
    keyPreviewKey = nil
  }

  // MARK: - Long-Press Timers & Inline Alt Popup

  private func scheduleAlphaLongPress(for key: Key) {
    cancelTimers()
    let delay = Double(settings.longPressSpeed.pickerDelayMs) / 1000.0
    longPressTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      guard let self, self.gestureState == .none, self.tapDownKey === key else { return }
      if self.malayalamMode, let pk = key.pickerKey, MalayalamPickerCatalog.hasKey(pk) {
        self.cancelTouchState()
        self.openMalayalamPicker(for: pk)
      } else if let alts = key.alts, !alts.isEmpty {
        self.showInlinePopup(for: key, alts: alts)
      }
    }
  }

  private func schedulePopupLongPress(for key: Key) {
    cancelTimers()
    let delay = Double(settings.longPressSpeed.popupDelayMs) / 1000.0
    longPressTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      guard let self, self.tapDownKey === key, let alts = key.alts, !alts.isEmpty else { return }
      self.showInlinePopup(for: key, alts: alts)
    }
  }

  private func scheduleSettingsLongPress() {
    cancelTimers()
    let delay = Double(settings.longPressSpeed.switcherDelayMs) / 1000.0
    longPressTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      guard let self, !self.lookPreview, !self.settingsOpen else { return }
      self.performKeyHaptic()
      self.delegate?.keyboardDidUseHintFeature(PhantomHint.settings)
      self.openSettings()
    }
  }

  private func scheduleBackspaceRepeat() {
    cancelTimers()
    backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
      guard let self, self.touchMode == .idle, self.tapDownKey?.code == .backspace else { return }
      self.delegate?.keyboardDidTapBackspace()
      self.performKeyHaptic()
      self.backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: true) { [weak self] _ in
        guard let self, self.touchMode == .idle, self.tapDownKey?.code == .backspace else { return }
        self.delegate?.keyboardDidTapBackspace()
      }
    }
  }

  private func scheduleCandidateLongPress(for key: Key) {
    cancelTimers()
    let delay = Double(settings.longPressSpeed.popupDelayMs) / 1000.0
    longPressTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      guard let self, self.touchMode == .idle, self.activeKey === key else { return }
      if key.code == .glideGroup {
        self.openGlidePrefixTuner(prefix: key.value)
      } else if key.code == .glideWord, let cand = key.glideCand {
        self.handleCandidateLongPress(
          target: cand.text, tuneCand: cand, spacePred: nil, spacePool: [], fromBar: false)
      } else if key.code == .spacePredItem, let pred = key.spacePred {
        self.handleCandidateLongPress(
          target: pred.isPrefixGroup ? nil : pred.text,
          tuneCand: nil,
          spacePred: pred,
          spacePool: self.activeSpacePickerItems,
          fromBar: false
        )
      }
    }
  }

  private func showInlinePopup(for key: Key, alts: [MalayalamPickerCatalog.Alt]) {
    touchMode = .longPressPopup
    keyPreviewKey = nil
    popupAnchorKey = key
    popupAlts = alts
    popupSelectedIndex = 0
    performKeyHaptic()

    let cellW = max(36, min(46, key.bounds.width * 1.05))
    let cellH: CGFloat = 40
    let pad: CGFloat = 4
    let totalW = CGFloat(alts.count) * cellW + 2 * pad
    let totalH = cellH + 2 * pad
    let left = max(sidePad + 2, min(bounds.width - sidePad - 2 - totalW, key.bounds.midX - totalW * 0.5))
    let top = max(keysTop + 2, key.bounds.minY - totalH - 6)
    popupRect = CGRect(x: left, y: top, width: totalW, height: totalH)
    popupCellRects = (0..<alts.count).map { i in
      CGRect(x: left + pad + CGFloat(i) * cellW, y: top + pad, width: cellW, height: cellH)
    }
    setNeedsDisplay()
  }

  private func updatePopupSelection(at pt: CGPoint) {
    guard !popupCellRects.isEmpty else { return }
    var bestIdx = 0
    var bestDist = CGFloat.greatestFiniteMagnitude
    for (i, r) in popupCellRects.enumerated() {
      let d = abs(pt.x - r.midX)
      if d < bestDist {
        bestDist = d
        bestIdx = i
      }
    }
    popupSelectedIndex = bestIdx
  }

  private func commitPopupSelection() {
    guard popupSelectedIndex >= 0 && popupSelectedIndex < popupAlts.count else { return }
    let alt = popupAlts[popupSelectedIndex]
    performKeyHaptic()
    if alt.text == Self.altOpenEmoji {
      openEmojiPicker()
      return
    }
    if alt.direct {
      delegate?.keyboardDidInsertDirect(alt.text)
    } else {
      delegate?.keyboardDidTapText(alt.text)
    }
    maybeAutoReturnFromSymbolPane(text: alt.text)
  }

  // MARK: - Glide Tracking, Live LookAhead & Decoding

  private func beginGlideTrack(at pt: CGPoint, key: Key, event: UIEvent?) {
    strokeNumber += 1
    glidePxPts.removeAll(keepingCapacity: true)
    glideNormX.removeAll(keepingCapacity: true)
    glideNormY.removeAll(keepingCapacity: true)
    glideTimeMs.removeAll(keepingCapacity: true)
    glideVisitedMask = 0
    glidePreviewWord = ""
    let ms = Self.timestampMs(event?.timestamp)
    appendGlidePoint(pt, under: key, ms: ms)
  }

  private func processAlphaMove(to pt: CGPoint, timestamp: TimeInterval) {
    let step = hypot(pt.x - lastTouchPt.x, pt.y - lastTouchPt.y)
    gesturePathLen += step
    lastTouchPt = pt

    let dx = pt.x - gestureDownPt.x
    let dy = pt.y - gestureDownPt.y
    let dist = hypot(dx, dy)

    if gestureState == .none {
      if dist > 12 {
        cancelTimers()
      }
      if dist >= 18 {
        let upRatio = -dy / max(1, abs(dx))
        let under = findKeyLoose(at: pt)
        if dy < -18 && upRatio >= 1.65 && dist < keyHeight * 1.45,
          let pk = gestureStartKey?.pickerKey,
          let flick = Self.flickUpMap[pk]
        {
          gestureState = .flickUp
          activeFlickAlt = flick
          keyPreviewKey = nil
          showGlideSign(flick.label)
        } else if under !== gestureStartKey || dist >= 26 {
          gestureState = .glide
          activeFlickAlt = nil
          keyPreviewKey = nil
          appendGlidePoint(pt, under: under, ms: Self.timestampMs(timestamp))
          updateGlidePreview(under: under)
        }
      }
      return
    }

    if gestureState == .flickUp {
      let upRatio = -dy / max(1, abs(dx))
      if dist > keyHeight * 1.75 || upRatio < 1.15 || dy > -10 {
        // Upgraded from straight upward flick into a real glide stroke.
        gestureState = .glide
        activeFlickAlt = nil
        let under = findKeyLoose(at: pt)
        appendGlidePoint(pt, under: under, ms: Self.timestampMs(timestamp))
        updateGlidePreview(under: under)
      }
      return
    }

    if gestureState == .glide {
      let under = findKeyLoose(at: pt)
      if let last = glidePxPts.last, hypot(pt.x - last.x, pt.y - last.y) >= 1.5 {
        appendGlidePoint(pt, under: under, ms: Self.timestampMs(timestamp))
        updateGlidePreview(under: under)
      }
    }
  }

  private func appendGlidePoint(_ pt: CGPoint, under: Key?, ms: Int64) {
    let b = letterByteOf(under)
    if b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z") {
      glideVisitedMask |= (1 << UInt32(b - UInt8(ascii: "a")))
    }
    if glidePxPts.count >= Self.maxGlidePoints {
      var dst = 1
      var src = 2
      while src < glidePxPts.count - 1 {
        glidePxPts[dst] = glidePxPts[src]
        glideNormX[dst] = glideNormX[src]
        glideNormY[dst] = glideNormY[src]
        glideTimeMs[dst] = glideTimeMs[src]
        dst += 1
        src += 2
      }
      glidePxPts[dst] = glidePxPts[glidePxPts.count - 1]
      glideNormX[dst] = glideNormX[glideNormX.count - 1]
      glideNormY[dst] = glideNormY[glideNormY.count - 1]
      glideTimeMs[dst] = glideTimeMs[glideTimeMs.count - 1]
      let newCount = dst + 1
      glidePxPts.removeSubrange(newCount...)
      glideNormX.removeSubrange(newCount...)
      glideNormY.removeSubrange(newCount...)
      glideTimeMs.removeSubrange(newCount...)
    }
    let pitch = max(1, keyHeight + keyGapY)
    let unitW = max(1, lastUnitW)
    let alphaTop = keysTop + suggestionBarHeight() + alphaTopPadPx()
    glidePxPts.append(pt)
    glideNormX.append(Float((pt.x - sidePad) / unitW))
    glideNormY.append(Float((pt.y - alphaTop) / pitch))
    glideTimeMs.append(ms)
  }

  private func updateGlidePreview(under: Key?) {
    if let pk = under?.pickerKey, !pk.isEmpty {
      if !glidePreviewWord.hasSuffix(pk) {
        glidePreviewWord.append(pk)
      }
    }
    if !glidePreviewWord.isEmpty {
      showGlideSign(glidePreviewWord)
    }
    lookAhead()
  }

  private func lookAhead() {
    guard settings.suggestionBar, !lookPreview, !settingsOpen,
      glideVisitedMask.nonzeroBitCount >= Self.lookAheadKeys
    else { return }

    lookAheadTimer?.invalidate()
    let now = Self.uptimeMs()
    let wait = lookedAheadMs + Self.lookAheadEveryMs - now
    if lookingAhead || wait > 0 {
      let delaySec = max(0.02, Double(wait) / 1000.0)
      lookAheadTimer = Timer.scheduledTimer(withTimeInterval: delaySec, repeats: false) { [weak self] _ in
        if self?.gestureState == .glide {
          self?.lookAhead()
        }
      }
      return
    }
    lookingAhead = true
    lookedAheadMs = now
    let xs = glideNormX
    let ys = glideNormY
    let ms = glideTimeMs
    let preview = glidePreviewWord
    let stroke = strokeNumber
    delegate?.keyboardDidLookAhead(xs: xs, ys: ys, ms: ms, preview: preview) { [weak self] words, sure in
      DispatchQueue.main.async {
        guard let self else { return }
        self.lookingAhead = false
        if stroke == self.strokeNumber && self.gestureState == .glide && !words.isEmpty {
          self.showWordsOnTheWay(words, sure: sure)
        }
      }
    }
  }

  private func showWordsOnTheWay(_ words: [String], sure: Bool) {
    let chips = words.enumerated().map { idx, w in
      SpacePrediction(text: w, display: w, score: 100 + idx)
    }
    setSpaceChoice(nil)
    setSpacePredictions(chips)
    wordsOnTheWay = true
    wordOnLift = sure ? (words.first ?? "") : ""
    if bounds.width > 1 {
      updateSuggestionBarRects(width: bounds.width)
    }
    setNeedsDisplay()
  }

  private func dropWordsOnTheWay() {
    let shown = wordsOnTheWay
    wordsOnTheWay = false
    wordOnLift = ""
    if shown || lookingAhead {
      lookingAhead = false
      delegate?.keyboardDidEndLookAhead(shown: shown)
    }
  }

  private func finishGlide(at pt: CGPoint, timestamp: TimeInterval) {
    let endKey = pt.y >= keysTop - 16 ? findKeyLoose(at: pt) : nil
    if let last = glidePxPts.last, hypot(pt.x - last.x, pt.y - last.y) >= 1.0 {
      appendGlidePoint(pt, under: endKey, ms: Self.timestampMs(timestamp))
    }
    let startChar = letterByteOf(gestureStartKey)
    let endChar = letterByteOf(endKey)
    let n = glidePxPts.count
    let pxX = glidePxPts.map { Float($0.x) }
    let pxY = glidePxPts.map { Float($0.y) }
    let nx = glideNormX
    let ny = glideNormY
    let ms = glideTimeMs
    let distinct = glideVisitedMask.nonzeroBitCount
    let shape = StrokeIntent.extract(
      pxX: pxX, pxY: pxY, normX: nx, normY: ny, count: n, distinctKeys: distinct)
    let longEnough = gesturePathLen >= 34
    let preview = glidePreviewWord
    cancelTouchState()

    let words =
      delegate?.keyboardDidDecodeGlide(
        xs: nx, ys: ny, ms: ms, startChar: startChar, endChar: endChar,
        maxResults: Self.maxGlideCandidates, preview: preview)
      ?? .empty
    let hasWords = !words.isEmpty
    let attachMode = hasWords && (words.space.isEmpty || (words.preferJoin && !words.join.isEmpty))

    var stroke: HandwritingRecognizer.Stroke?
    var letters: HandwritingRecognizer.Result = .empty
    let clearlyWord =
      hasWords && words.autoAccept && settings.autoAcceptGlide
      && !(attachMode ? words.join : words.space).isEmpty
      && StrokeIntent.isGlideAnyway(shape, glide: StrokeIntent.Evidence.of(glide: words, drawn: nil))
    if !clearlyWord && longEnough && !settingsOpen && !lookPreview && malayalamMode
      && max(Self.extentOf(pxX), Self.extentOf(pxY)) >= 20
    {
      let s = HandwritingRecognizer.Stroke(
        xs: pxX, ys: pxY, count: n, startMs: ms.first ?? 0, endMs: ms.last ?? 0, ts: ms)
      stroke = s
      if let read = delegate?.keyboardDidRecognizeHandwriting(
        strokes: [s], trimFirstLeadIn: false, maxResults: HandwritingPad.maxResults)
      {
        letters = read
      }
    }

    let meant = StrokeIntent.classify(shape, StrokeIntent.Evidence.of(glide: words, drawn: letters))
    if !letters.isEmpty && meant.primary == StrokeIntent.modeHandwriting, let stroke {
      writing.openHandwritingFromStroke(
        rawStroke0: stroke,
        result: letters,
        altGlide: hasWords ? words : nil,
        altGlideAttach: attachMode,
        suppressAuto: meant.ambiguous
      )
    } else if hasWords {
      let snap = GlideStrokeSnapshot(xs: nx, ys: ny, ms: ms)
      enterGlidedWord(
        words: words, attachMode: attachMode, stroke: stroke,
        letters: letters, meant: meant, snapshot: snap)
    }
  }

  private func enterGlidedWord(
    words: GlideDecoder.Result,
    attachMode: Bool,
    stroke: HandwritingRecognizer.Stroke?,
    letters: HandwritingRecognizer.Result,
    meant: StrokeIntent.Decision,
    snapshot: GlideStrokeSnapshot
  ) {
    clearAutoGlideUndo()
    performKeyHaptic()
    let list = attachMode ? words.join : words.space
    let otherList = attachMode ? words.space : words.join
    let single = list.count == 1
    let enter =
      !list.isEmpty && !meant.ambiguous && settings.autoAcceptGlide
      && (single || words.entersFirst())
    if !enter {
      openGlidePicker(
        words, attachMode: attachMode, stroke0: stroke,
        altHw: letters.isEmpty ? nil : letters, snapshot: snapshot)
      return
    }
    let maybeDrawn = !letters.isEmpty && meant.isPlausiblyDrawn
    if list.count > 1 || !otherList.isEmpty || maybeDrawn {
      lastAutoGlideResult = words
      lastAutoGlideStrokeSnapshot = snapshot
      lastAutoGlideAttachMode = (single && !otherList.isEmpty) ? !attachMode : attachMode
      lastAutoGlideAltHw = letters.isEmpty ? nil : letters
      lastAutoGlideStroke0 = letters.isEmpty ? nil : stroke
      lastAutoGlideHwPlausible = maybeDrawn
    }
    let first = list[0]
    delegate?.keyboardDidCommitGlideCandidate(
      words.autoAccept ? first : first.asGuess(),
      list: list,
      otherList: otherList,
      hwAlts: HandwritingPad.collectHwTexts(maybeDrawn ? letters : nil),
      autoAccepted: true
    )
    delegate?.keyboardDidUseHintFeature(PhantomHint.glide)
    if attachMode {
      delegate?.keyboardDidUseHintFeature(PhantomHint.glideJoin)
    }
    releaseOneShotShift()
  }

  private static func extentOf(_ v: [Float]) -> Float {
    guard let first = v.first else { return 0 }
    var lo = first
    var hi = first
    for x in v {
      if x < lo { lo = x }
      if x > hi { hi = x }
    }
    return hi - lo
  }

  // MARK: - Key Activation & Symbol Auto-Return (`v1.50.1`)

  private func activateKey(_ k: Key) {
    performKeyHaptic()
    switch k.code {
    case .text:
      if k.value == "," || k.value == "." || k.value == "?" {
        symLastWasDigit = false
      }
      delegate?.keyboardDidTapText(k.value)
      releaseOneShotShift()
      maybeAutoReturnFromSymbolPane(text: k.value)

    case .direct:
      delegate?.keyboardDidInsertDirect(k.value)
      releaseOneShotShift()
      maybeAutoReturnFromSymbolPane(text: k.value)

    case .shift:
      let now = CACurrentMediaTime()
      if shiftState == .once && (now - lastShiftTapTime) < 0.35 {
        shiftState = .caps
      } else if shiftState == .off {
        shiftState = .once
      } else {
        shiftState = .off
      }
      lastShiftTapTime = now
      rebuildKeys()
      if bounds.width > 1 { layoutKeys(width: bounds.width) }

    case .backspace:
      delegate?.keyboardDidTapBackspace()

    case .space:
      let now = CACurrentMediaTime()
      if settings.doubleSpacePeriod && (now - lastSpaceTapTime) < 0.35 && spaceChoice.isEmpty {
        lastSpaceTapTime = 0
      } else {
        lastSpaceTapTime = now
      }
      delegate?.keyboardDidTapSpace()

    case .enter:
      delegate?.keyboardDidTapEnter()

    case .globe:
      delegate?.keyboardDidTapGlobe()

    case .pageSym1:
      switchPage(to: .sym1)
    case .pageSym2:
      switchPage(to: .sym2)
    case .pageSym3:
      switchPage(to: .sym3)
    case .pageSym4:
      switchPage(to: .sym4)
    case .pageAlpha:
      switchPage(to: numericField && page == .sym1 ? .numpad : .alpha)

    case .pickerAlt:
      if let alt = k.pickerAlt {
        if alt.direct {
          delegate?.keyboardDidInsertDirect(alt.text)
        } else {
          delegate?.keyboardDidTapText(alt.text)
        }
      }
      exitMalayalamPicker(clearUndo: false)

    case .pickerClose:
      if glideTuneMode {
        delegate?.keyboardDidCancelEqualizer()
        if tunerReturnToAlpha {
          closeSpacePredPicker()
        } else {
          exitGlideTunerMode()
        }
      } else if page == .glidePicker {
        closeGlidePicker()
      } else if page == .spacePredPicker {
        closeSpacePredPicker()
      } else {
        exitMalayalamPicker(clearUndo: false)
      }

    case .pickerUndo:
      closeSpacePredPicker()
      delegate?.keyboardDidTapUndo()

    case .glideWord:
      if let cand = k.glideCand {
        let list = glideAttachMode ? glideResult.join : glideResult.space
        let other = glideAttachMode ? glideResult.space : glideResult.join
        let hwAlts = HandwritingPad.collectHwTexts(glideAltHwResult.isEmpty ? nil : glideAltHwResult)
        closeGlidePicker()
        delegate?.keyboardDidCommitGlideCandidate(
          cand, list: list, otherList: other, hwAlts: hwAlts, autoAccepted: false)
        releaseOneShotShift()
      }

    case .glideGroup:
      if !k.value.isEmpty {
        drillIntoGlidePrefix(k.value)
      }

    case .glideBack:
      if glideTuneMode {
        delegate?.keyboardDidCancelEqualizer()
        if tunerReturnToAlpha {
          closeSpacePredPicker()
        } else {
          exitGlideTunerMode()
        }
      } else if page == .spacePredPicker {
        if !spacePickerPrefix.isEmpty {
          spacePickerPrefix = ""
          spacePickerPrefixCat = -1
          pickerScrollY = 0
          rebuildKeys()
          if bounds.width > 1 { layoutKeys(width: bounds.width) }
        } else {
          closeSpacePredPicker()
        }
      } else if !glidePrefixStack.isEmpty {
        glidePrefixStack.removeLast()
        pickerScrollY = 0
        rebuildKeys()
        if bounds.width > 1 { layoutKeys(width: bounds.width) }
      } else {
        closeGlidePicker()
      }

    case .glideTune:
      if let first = currentGlideFrameCandidates().first ?? glideCandidates.first {
        openGlideTunerOn(first)
      }

    case .glideJoinToggle:
      if glideCanAttach {
        glideAttachMode.toggle()
        glideCandidates = glideAttachMode ? glideResult.join : glideResult.space
        glidePrefixStack.removeAll(keepingCapacity: true)
        refreshGlideSlotTuner()
        pickerScrollY = 0
        rebuildKeys()
        if bounds.width > 1 { layoutKeys(width: bounds.width) }
      }

    case .glideSlotAccept:
      acceptGlideTuner()

    case .glideSlotOpt:
      if let t = glideSlotTuner, k.extraIndex >= 0 {
        let col = k.extraIndex >> 8
        let optIdx = k.extraIndex & 0xFF
        let changed = t.selectAndUpdate(slot: col, option: optIdx, overrideScorer: activeTunerScorer)
        if changed {
          syncGlideTunerPreview()
          rebuildKeys()
          if bounds.width > 1 { layoutKeys(width: bounds.width) }
        }
      }

    case .glideSlotAnchor:
      if let cand = k.glideCand {
        switchTunerAnchor(to: cand)
      }

    case .spacePredItem:
      if let pred = k.spacePred {
        commitSpacePickerItem(pred)
      }

    case .emojiCat:
      if k.extraIndex >= 0 && k.extraIndex < EmojiPickerData.categoryCount {
        emojiCategory = k.extraIndex
        pickerScrollY = 0
        rebuildKeys()
        if bounds.width > 1 { layoutKeys(width: bounds.width) }
      }

    case .emojiItem:
      if !k.value.isEmpty {
        delegate?.keyboardDidCommitEmoji(k.value)
      }

    case .spacer, .sectionHeader:
      break
    }
  }

  private func switchPage(to next: Page) {
    let hadBar = reservesBarHeight()
    page = next
    symLastWasDigit = false
    finishPageChange(hadBarSpace: hadBar)
  }

  private func drillIntoGlidePrefix(_ prefix: String) {
    let cur = currentGlideFrameCandidates()
    var sub = cur.filter { $0.text.hasPrefix(prefix) }
    if let snap = glideStrokeSnapshot,
      let extra = delegate?.keyboardDidDecodeGlideWithPrefix(
        xs: snap.xs, ys: snap.ys, ms: snap.ms, prefix: prefix,
        attachMode: glideAttachMode, maxResults: Self.maxGlideCandidates),
      !extra.isEmpty
    {
      var seen = Set(sub.map(\.text))
      for c in extra where seen.insert(c.text).inserted {
        sub.append(c)
      }
    }
    guard !sub.isEmpty else { return }
    glidePrefixStack.append(GlidePrefixFrame(prefix: prefix, candidates: sub))
    pickerScrollY = 0
    rebuildKeys()
    if bounds.width > 1 { layoutKeys(width: bounds.width) }
  }

  private func switchTunerAnchor(to cand: GlideDecoder.Candidate) {
    if spaceTunerSource != nil {
      if let matched = Self.findSpacePredForTunerCand(cand, rawPool: spaceTunerRawPool) {
        openSpaceTunerOn(
          pred: matched,
          rawPool: spaceTunerRawPool,
          returnToAlpha: tunerReturnToAlpha,
          inheritPrefixMode: tunerPrefixMode
        )
      }
    } else {
      openGlideTunerOn(cand, poolOverride: glideTunerPool.isEmpty ? nil : glideTunerPool, prefixMode: tunerPrefixMode)
    }
  }

  private func acceptGlideTuner() {
    guard let t = glideSlotTuner else {
      exitGlideTunerMode()
      return
    }
    let assembled = t.assembledCandidate()
    let sp = spaceTunerSource
    let delLeft = sp.map { max(0, $0.deleteLeft) } ?? assembled.deleteLeft
    let delRight = sp.map { max(0, $0.deleteRight) } ?? 0
    let attach = sp?.attach ?? assembled.attach
    let replace = sp?.replaceWord ?? (delLeft > 0 || delRight > 0)
    clearGlidePickerAssist(clearStroke: false)
    clearGlideAltHw()
    let hadBar = reservesBarHeight()
    page = .alpha
    spacePickerIncludesBarHeight = false
    finishPageChange(hadBarSpace: hadBar)
    delegate?.keyboardDidAcceptEqualizer(
      text: assembled.text, deleteLeft: delLeft, deleteRight: delRight,
      attach: attach, replaceWord: replace)
    releaseOneShotShift()
  }

  private func commitSpacePickerItem(_ pred: SpacePrediction) {
    // Immediate commit on folded `▸` prefix chips while keeping Suggest list open so subsequent
    // continuations/replacements stay one tap away (`v1.65.9`).
    if pred.isPrefixGroup {
      let stem = pred.text
      let members = pred.groupMembers ?? []
      if !stem.isEmpty {
        let leaf = SpacePrediction(
          text: stem,
          deleteLeft: pred.deleteLeft,
          deleteRight: pred.deleteRight,
          attach: pred.attach,
          replaceWord: pred.replaceWord,
          isAlternate: pred.isAlternate,
          insertWithoutSpace: true,
          display: stem,
          score: pred.score
        )
        delegate?.keyboardDidCommitSpacePrediction(leaf)
        if members.count > 1 {
          spacePickerPrefix = stem
          pickerScrollY = 0
          rebuildKeys()
          if bounds.width > 1 { layoutKeys(width: bounds.width) }
          return
        }
      }
      closeSpacePredPicker()
      return
    }
    if pred.isEmoji {
      delegate?.keyboardDidCommitEmoji(pred.text)
      closeSpacePredPicker()
      return
    }
    delegate?.keyboardDidCommitSpacePrediction(pred)
    closeSpacePredPicker()
  }

  private func commitPickerTopStripItem(_ item: SpacePrediction) {
    performKeyHaptic()
    if item.isEmoji {
      delegate?.keyboardDidCommitEmoji(item.text)
    } else {
      delegate?.keyboardDidCommitSpacePrediction(item)
    }
    closeSpacePredPicker()
  }

  func releaseOneShotShift() {
    if shiftState == .once {
      shiftState = .off
      if page == .alpha {
        rebuildKeys()
        if bounds.width > 1 { layoutKeys(width: bounds.width) }
      }
    }
  }

  private func maybeAutoReturnFromSymbolPane(text: String) {
    guard page == .sym1 || page == .sym2 || page == .sym3 || page == .sym4 else { return }
    if Self.isDigitOrNumberText(text) {
      symLastWasDigit = true
      return
    }
    let goAlpha = Self.shouldReturnToAlphaAfterSymbol(text, lastWasDigit: symLastWasDigit)
    symLastWasDigit = false
    if goAlpha {
      switchPage(to: .alpha)
    }
  }

  static func isDigitOrNumberText(_ text: String) -> Bool {
    guard let first = text.unicodeScalars.first else { return false }
    let cat = first.properties.generalCategory
    return cat == .decimalNumber || cat == .letterNumber || cat == .otherNumber
  }

  static func shouldReturnToAlphaAfterSymbol(_ text: String, lastWasDigit: Bool) -> Bool {
    guard let first = text.unicodeScalars.first else { return false }
    if lastWasDigit && (text == "." || text == ",") {
      return false
    }
    switch first.properties.generalCategory {
    case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
      .initialPunctuation, .finalPunctuation, .otherPunctuation:
      return true
    default:
      return false
    }
  }

  private func handlePendingForgetTap(at pt: CGPoint) -> Bool {
    guard let word = pendingForgetWord else { return false }
    if !forgetTuneRect.isEmpty && forgetTuneRect.contains(pt) {
      let tc = pendingTuneCandidate
      let sp = pendingSpaceTunePred
      let pool = pendingSpaceTunePool
      let fromBar = pendingSpaceTuneFromBar
      dismissPendingForget()
      if let tc {
        openGlideTunerOn(tc)
      } else if let sp {
        openSpaceTunerOn(pred: sp, rawPool: pool, returnToAlpha: fromBar)
      }
      return true
    }
    if !forgetConfirmRect.isEmpty && forgetConfirmRect.contains(pt) {
      dismissPendingForget()
      if delegate?.keyboardDidForgetWord(word) == true {
        removeForgottenFromVisibleLists(word)
        performKeyHaptic()
      }
      return true
    }
    if !forgetCancelRect.isEmpty && forgetCancelRect.contains(pt) {
      dismissPendingForget()
      return true
    }
    return false
  }

  func performKeyHaptic() {
    if settings.hapticFeedback {
      hapticGenerator.impactOccurred(intensity: 0.65)
    }
    if settings.keySoundEnabled {
      UIDevice.current.playInputClick()
    }
  }

  // MARK: - GlideSignView Integration

  func syncGlideSignLook() {
    let font = settings.latinUIFont(size: 18, strong: true)
    glideSignView.setLook(palette: palette.raw, font: font, fields: settings.fields, strong: true)
  }

  func makeGlideStage() -> KeyboardSettings.GlideStage {
    let w = max(1, bounds.width)
    let h = max(1, bounds.height)
    let kbTop = keysTop
    let gridTop = keysTop + suggestionBarHeight() + effectiveTopPad()
    let baseH = max(32, min(46, keyHeight * 0.84))
    let baseW = max(92, min(w * 0.45, 160))
    return KeyboardSettings.GlideStage(
      width: w,
      height: h,
      keyboardTop: kbTop,
      keysTop: gridTop,
      baseW: baseW,
      baseH: baseH,
      autoX: w * 0.5,
      autoY: gridTop + baseH * 0.5,
      edge: sidePad + 4,
      topMin: 4,
      bottomMin: bottomPad + 4
    )
  }

  private func makeGlideDragStage() -> GlideSignView.DragStage {
    let s = makeGlideStage()
    return GlideSignView.DragStage(
      containerBounds: bounds,
      keysTop: s.keysTop,
      edgeInset: s.edge,
      topMin: s.topMin,
      bottomMin: s.bottomMin
    )
  }

  func showGlideSign(_ text: String) {
    guard !text.isEmpty else { return }
    syncGlideSignLook()
    glideSignView.show(text)
    positionGlideSign()
    updateGlideSignVisualState()
  }

  func fadeGlideSign() {
    if !settingsShowingGlideSample && glideSignView.isShowing {
      glideSignView.fadeAway()
    }
  }

  private func showGlideSignSample() {
    syncGlideSignLook()
    glideSignView.isDraggable = true
    glideSignView.show("varamozhi")
    positionGlideSign()
    updateGlideSignVisualState()
  }

  func positionGlideSign() {
    guard glideSignView.isShowing, bounds.width > 1, bounds.height > 1 else { return }
    let stage = makeGlideStage()
    let h = settings.glideSignHeight(in: stage)
    let maxW = max(1, stage.width - 2 * stage.edge)
    let desiredW = glideSignView.preferredWidth(forHeight: h, maxWidth: maxW)
    let rect = settings.glideSignRect(in: stage, desiredWidth: desiredW)
    glideSignView.frame = rect
    bringSubviewToFront(glideSignView)
    updateGlideSignVisualState()
  }

  private func updateGlideSignVisualState() {
    // Softly ghost the sample pill when it overlaps the inline Settings panel so controls stay readable.
    if settingsOpen && settingsShowingGlideSample && glideSignView.frame.minY < settingsPanel.height {
      glideSignView.setStrength(0.62)
    } else {
      glideSignView.setStrength(1.0)
    }
  }

  // MARK: - Main Drawing

  override func draw(_ rect: CGRect) {
    guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 1, bounds.height > 1 else { return }
    let dark = isDarkMode

    // 1. Background fill + stacked custom gradients.
    let trayRect = CGRect(x: 0, y: keysTop, width: bounds.width, height: max(0, bounds.height - keysTop))
    BackgroundRenderer.drawBackground(
      in: ctx, rect: trayRect, settings: settings, dark: dark, palette: palette, cache: bgCache)

    if !settingsOpen && !lookPreview {
      ctx.setFillColor(palette.topBorder.cgColor)
      ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 0.5))
    }

    // 2. Inline Settings panel (or static look preview banner).
    if settingsOpen {
      settingsPanel.draw(in: ctx)
    } else if lookPreview {
      drawPreviewBanner(in: ctx)
    }

    // 3. Suggest bar (on `.alpha` when non-empty or Undo prominent).
    if showsSuggestionBar() && !showingCandidatePreview() {
      drawSuggestionBar(in: ctx, barTop: keysTop)
    }

    // 4. Keys or Candidate Picker Mosaic.
    if showingCandidatePreview() {
      drawCandidatePreviewMosaic(in: ctx)
    } else if isCandidatePickerPage() {
      drawCandidatePicker(in: ctx)
    } else {
      drawStandardRows(in: ctx)
    }

    // 5. Active glide comet trail over `.alpha` keys.
    if gestureState == .glide && glidePxPts.count >= 2 {
      drawGlideTrail(in: ctx)
    }

    // 6. Active key preview badge or inline long-press alt popup (clamped inside `bounds`).
    if touchMode == .longPressPopup && !popupRect.isEmpty {
      drawInlinePopup(in: ctx)
    } else if let previewK = keyPreviewKey, !settingsOpen, page != .mlPicker, !isCandidatePickerPage() {
      drawKeyPreviewBadge(previewK, in: ctx)
    }

    // 7. Pending forget pill overlay.
    if pendingForgetWord != nil {
      drawPendingForgetPill(in: ctx)
    }

    // 8. 30fps Phantom hint overlay (below handwriting pad).
    if hintPainter.isShown && !writing.hwActive {
      hintPainter.draw(in: ctx, lookup: buildHintLayoutLookup())
    }

    // 9. Offline Malayalam handwriting pad overlay.
    if writing.hwActive {
      writing.drawHandwritingOverlay(in: ctx)
    }
  }

  private func drawPreviewBanner(in ctx: CGContext) {
    let r = CGRect(x: 0, y: 0, width: bounds.width, height: Self.previewBannerHeightPt)
    ctx.setFillColor(palette.tray.cgColor)
    ctx.fill(r)
    ctx.setFillColor(palette.topBorder.cgColor)
    ctx.fill(CGRect(x: 0, y: r.maxY - 0.5, width: r.width, height: 0.5))
    drawFittedCenteredLabel(
      "Live preview",
      in: r,
      baseSize: compactPreview ? 11 : 12,
      maxWidth: r.width - 16,
      maxHeight: r.height - 6,
      color: palette.trayMutedInk,
      strong: false,
      in: ctx
    )
  }

  private func drawStandardRows(in ctx: CGContext) {
    let isMlPicker = page == .mlPicker
    for row in rows {
      for k in row where k.code != .spacer {
        if isMlPicker {
          drawMalayalamPickerTile(k, in: ctx)
        } else {
          drawKey(k, in: ctx)
        }
      }
    }
  }

  private func drawCandidatePreviewMosaic(in ctx: CGContext) {
    let bgAlpha = keyCapAlpha()
    for row in rows {
      for k in row {
        let base = pickerShadeColor(k.pickerShade)
        let fill = bgAlpha < 0.999 ? base.withAlphaComponent(bgAlpha) : base
        ctx.setFillColor(fill.cgColor)
        ctx.fill(k.bounds)
        let fg = KeyboardSettings.contrastInk(for: base)
        drawFittedCenteredLabel(
          k.label,
          in: k.bounds,
          baseSize: Self.candidateTextPt,
          maxWidth: max(12, k.bounds.width - 8),
          maxHeight: max(12, k.bounds.height - 6),
          color: fg,
          strong: false,
          in: ctx
        )
      }
    }
  }

  private func drawCandidatePicker(in ctx: CGContext) {
    // 1. Top punct/emoji strip on `spacePredPicker`.
    if hasPickerTopStrip() {
      drawPickerTopStrip(in: ctx)
    }
    // 2. Dual glide/handwriting strip.
    if writing.hasGlideHwStrip {
      writing.drawGlideHwStrip(in: ctx)
    }
    // 3. Fixed rows (headers / equalizer anchor rows / emoji tabs).
    for row in rows {
      for k in row where k.code != .spacer {
        drawCandidateKey(k, in: ctx)
      }
    }
    // Thin separator between equalizer anchor header rows and column option rows.
    if glideTuneMode && tunerHeaderDividerY > 0 {
      ctx.setFillColor(palette.topBorder.withAlphaComponent(isDarkMode ? 0.55 : 0.45).cgColor)
      ctx.fill(CGRect(x: sidePad, y: tunerHeaderDividerY, width: max(0, bounds.width - 2 * sidePad), height: 1.0))
    }
    // 4. Vertically (and optionally horizontally) scrollable candidate/equalizer rows.
    if pickerScrollable && pickerViewportBottom > pickerViewportTop {
      let viewport = CGRect(
        x: 0, y: pickerViewportTop, width: bounds.width, height: pickerViewportBottom - pickerViewportTop)
      ctx.saveGState()
      ctx.clip(to: viewport)
      for row in scrollRows {
        let xScroll = tunerMaxScrollX > 0 && Self.isTunerOptionRow(row)
        ctx.saveGState()
        if xScroll {
          let optClip = CGRect(
            x: sidePad, y: pickerViewportTop,
            width: max(1, bounds.width - 2 * sidePad - 6),
            height: viewport.height)
          ctx.clip(to: optClip)
          ctx.translateBy(x: -tunerScrollX, y: -pickerScrollY)
        } else {
          ctx.translateBy(x: 0, y: -pickerScrollY)
        }
        for k in row where k.code != .spacer {
          let visMinY = k.bounds.minY - pickerScrollY
          let visMaxY = k.bounds.maxY - pickerScrollY
          if visMaxY < pickerViewportTop - 4 || visMinY > pickerViewportBottom + 4 { continue }
          drawCandidateKey(k, in: ctx)
        }
        ctx.restoreGState()
      }
      ctx.restoreGState()

      drawPickerScrollbarAndFade(in: ctx)
      if tunerMaxScrollX > 0 {
        drawHorizontalStripFadesAndThumb(
          in: ctx,
          viewL: sidePad,
          viewR: bounds.width - sidePad - 6,
          fadeTop: pickerViewportTop,
          bottom: pickerViewportBottom,
          scrollX: tunerScrollX,
          maxScrollX: tunerMaxScrollX,
          baseStripColor: palette.tray
        )
      }
    }
    // 5. Floating bordered action controls (`[↶][←]`, `[←][🎛️][+/␣][×]`, `[←][✓][×]`).
    for ctrl in pickerControls {
      drawPickerControlButton(ctrl, in: ctx)
    }
  }

  private func drawMalayalamPickerTile(_ k: Key, in ctx: CGContext) {
    let pressed = k === activeKey
    let r = k.bounds
    if k.code == .pickerClose {
      let bg = pressed ? palette.keyPressed : palette.pickerCloseBg
      ctx.setFillColor(bg.cgColor)
      ctx.fill(r)
      KeyIconPainter.drawClose(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), color: palette.pickerCloseInk)
      return
    }
    let base = pickerShadeColor(k.pickerShade)
    let fill = pressed ? palette.keyPressed : base
    ctx.setFillColor(fill.cgColor)
    ctx.fill(r)
    let fg = pressed ? palette.ink : KeyboardSettings.contrastInk(for: base)
    drawFittedCenteredLabel(
      k.label,
      in: r,
      baseSize: min(17, r.height * 0.46),
      maxWidth: max(12, r.width - 4),
      maxHeight: max(12, r.height - 4),
      color: fg,
      strong: false,
      in: ctx
    )
  }

  private func drawCandidateKey(_ k: Key, in ctx: CGContext) {
    let r = k.bounds
    let pressed = k === activeKey

    // Section header (inline row 0 label or full-width bar).
    if k.code == .sectionHeader {
      let bg = KeyboardSettings.blend(palette.tray, palette.trayInk, t: isDarkMode ? 0.08 : 0.05)
      ctx.setFillColor(bg.cgColor)
      ctx.fill(r)
      if k.label.contains("\n") {
        let lines = k.label.split(separator: "\n", maxSplits: 1).map(String.init)
        let topR = CGRect(x: r.minX + 3, y: r.minY + 2, width: max(8, r.width - 6), height: r.height * 0.44)
        let botR = CGRect(x: r.minX + 3, y: r.minY + r.height * 0.46, width: max(8, r.width - 6), height: r.height * 0.48)
        drawFittedCenteredLabel(
          lines[0], in: topR, baseSize: 9.5, maxWidth: topR.width, maxHeight: topR.height,
          color: palette.trayMutedInk, strong: true, in: ctx)
        if lines.count > 1 {
          drawFittedCenteredLabel(
            lines[1], in: botR, baseSize: 11.0, maxWidth: botR.width, maxHeight: botR.height,
            color: palette.trayInk, strong: false, in: ctx)
        }
      } else {
        drawFittedCenteredLabel(
          k.label, in: r.insetBy(dx: 4, dy: 2), baseSize: 10.5,
          maxWidth: max(10, r.width - 8), maxHeight: max(10, r.height - 4),
          color: palette.trayMutedInk, strong: true, in: ctx)
      }
      return
    }

    // Emoji category tab.
    if k.code == .emojiCat {
      let bg = k.tileAccent ? palette.accentBg : (pressed ? palette.keyPressed : palette.tray)
      ctx.setFillColor(bg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerRadius: 6).cgPath)
      ctx.fillPath()
      drawFittedCenteredLabel(
        k.label, in: r, baseSize: 16, maxWidth: r.width - 4, maxHeight: r.height - 4,
        color: k.tileAccent ? palette.accentInk : palette.trayInk, strong: false, in: ctx)
      return
    }

    // Emoji grid item.
    if k.code == .emojiItem {
      if pressed {
        ctx.setFillColor(palette.keyPressed.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerRadius: 6).cgPath)
        ctx.fillPath()
      }
      drawFittedCenteredLabel(
        k.label, in: r, baseSize: 22, maxWidth: r.width - 4, maxHeight: r.height - 4,
        color: palette.ink, strong: false, in: ctx)
      return
    }

    // Equalizer selected header pill (`.glideSlotAccept` with label).
    if k.code == .glideSlotAccept && !k.label.isEmpty {
      let bg = pressed ? palette.keyPressed : palette.accentBg
      let fg = pressed ? palette.ink : palette.accentInk
      ctx.setFillColor(bg.cgColor)
      ctx.fill(r)
      drawCandidateLabelWithOptionalCue(k, in: r, color: fg, strong: true, in: ctx)
      return
    }

    // Equalizer option cell (`.glideSlotOpt`): blank visually when empty (`v1.65.8`), accent tint when selected.
    if k.code == .glideSlotOpt {
      let bg: UIColor
      let fg: UIColor
      if pressed {
        bg = palette.keyPressed
        fg = palette.ink
      } else if k.tileAccent {
        bg = palette.accentBg
        fg = palette.accentInk
      } else {
        bg = pickerShadeColor(k.pickerShade)
        fg = KeyboardSettings.contrastInk(for: bg)
      }
      ctx.setFillColor(bg.cgColor)
      ctx.fill(r)
      if !k.label.isEmpty {
        drawFittedCenteredLabel(
          k.label, in: r.insetBy(dx: 2, dy: 2), baseSize: Self.candidateTextPt,
          maxWidth: max(8, r.width - 4), maxHeight: max(10, r.height - 4),
          color: fg, strong: k.tileAccent, in: ctx)
      }
      return
    }

    // Bottom-right emoji picker action buttons (`.pageAlpha`, `.backspace`, `.pickerClose`).
    if k.code == .pageAlpha || k.code == .backspace || k.code == .pickerClose {
      drawPickerControlButton(k, in: ctx)
      return
    }

    // Standard zero-gap mosaic tile (`.glideWord`, `.glideGroup`, `.spacePredItem`, `.glideSlotAnchor`).
    // v1.65.11: `▸` prefix tiles share the exact `Cand 1..Cand 2` mosaic gradient (`tileAccent` is false)
    // and regular font weight!
    let base: UIColor =
      k.tileAccent
      ? KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: isDarkMode ? 0.24 : 0.14)
      : pickerShadeColor(k.pickerShade)
    let fill = pressed ? palette.keyPressed : base
    ctx.setFillColor(fill.cgColor)
    ctx.fill(r)
    let fg = pressed ? palette.ink : KeyboardSettings.contrastInk(for: base)
    drawCandidateLabelWithOptionalCue(k, in: r, color: fg, strong: false, in: ctx)
  }

  private func drawCandidateLabelWithOptionalCue(
    _ k: Key,
    in r: CGRect,
    color: UIColor,
    strong: Bool,
    in ctx: CGContext
  ) {
    let hasSwap = k.leadingSwapCue
    let hasSpace = !hasSwap && k.leadingSpaceCue
    if hasSwap || hasSpace {
      let iconW: CGFloat = hasSwap ? 10 : 8
      let iconGap: CGFloat = 3
      let padX: CGFloat = 4
      let availTextW = max(10, r.width - 2 * padX - iconW - iconGap)
      let textW = min(availTextW, measureVisualWidth(k.label, size: Self.candidateTextPt, strong: strong))
      let totalW = iconW + iconGap + textW
      let startX = r.midX - totalW * 0.5
      let cueColor = color.withAlphaComponent(strong ? 0.88 : 0.65)
      if hasSwap {
        KeyIconPainter.drawSwapCue(
          in: ctx, center: CGPoint(x: startX + iconW * 0.5, y: r.midY), width: iconW, color: cueColor)
      } else {
        KeyIconPainter.drawSpaceCue(
          in: ctx, center: CGPoint(x: startX + iconW * 0.5, y: r.midY + 2), width: iconW, color: cueColor)
      }
      let labelR = CGRect(
        x: startX + iconW + iconGap, y: r.minY + 2, width: max(10, r.maxX - padX - (startX + iconW + iconGap)),
        height: max(10, r.height - 4))
      drawFittedCenteredLabel(
        k.label, in: labelR, baseSize: Self.candidateTextPt,
        maxWidth: labelR.width, maxHeight: labelR.height, color: color, strong: strong, in: ctx)
    } else {
      drawFittedCenteredLabel(
        k.label, in: r.insetBy(dx: 4, dy: 2), baseSize: Self.candidateTextPt,
        maxWidth: max(12, r.width - 8), maxHeight: max(12, r.height - 4),
        color: color, strong: strong, in: ctx)
    }
  }

  private func drawPickerControlButton(_ ctrl: Key, in ctx: CGContext) {
    let r = ctrl.bounds.insetBy(dx: 1.5, dy: 1.5)
    let pressed = ctrl === activeKey
    let isAccept = ctrl.code == .glideSlotAccept
    let bg: UIColor
    let fg: UIColor
    if pressed {
      bg = palette.keyPressed
      fg = palette.ink
    } else if isAccept {
      bg = palette.accentBg
      fg = palette.accentInk
    } else if ctrl.code == .pickerClose {
      bg = palette.pickerCloseBg
      fg = palette.pickerCloseInk
    } else {
      bg = KeyboardSettings.blend(palette.tray, palette.keyBg, t: isDarkMode ? 0.72 : 0.84)
      fg = palette.ink
    }

    ctx.setFillColor(bg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 6).cgPath)
    ctx.fillPath()

    ctx.setStrokeColor(palette.topBorder.withAlphaComponent(isDarkMode ? 0.45 : 0.35).cgColor)
    ctx.setLineWidth(0.75)
    ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 6).cgPath)
    ctx.strokePath()

    switch ctrl.code {
    case .glideBack:
      KeyIconPainter.drawBackArrow(in: ctx, box: r, color: fg)
    case .glideTune:
      KeyIconPainter.drawTuneColumns(in: ctx, box: r, color: fg)
    case .glideJoinToggle:
      KeyIconPainter.drawJoinToggle(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), color: fg, toJoin: !glideAttachMode)
    case .glideSlotAccept:
      KeyIconPainter.drawCheck(in: ctx, box: r, color: fg)
    case .pickerUndo:
      KeyIconPainter.drawUndoCue(in: ctx, center: CGPoint(x: r.midX, y: r.midY), size: 15, color: fg)
    case .backspace:
      KeyIconPainter.drawBackspace(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), color: fg)
    case .pageAlpha:
      drawFittedCenteredLabel(
        ctrl.label, in: r, baseSize: 13, maxWidth: r.width - 6, maxHeight: r.height - 4,
        color: fg, strong: true, in: ctx)
    default:
      KeyIconPainter.drawClose(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), color: fg)
    }
  }

  private func drawKey(_ k: Key, in ctx: CGContext) {
    let r = k.bounds
    let pressed = k === activeKey
    let shape = settings.keycap
    let bare = shape == .bare
    let ovalCap = shape == .circle && abs(r.width - r.height) < 1.5
    let radius = shape == .circle ? min(r.width, r.height) * 0.5 : keyRadius
    let capAlpha = keyCapAlpha()

    let baseBg: UIColor
    let fg: UIColor
    switch k.code {
    case .enter:
      baseBg = pressed ? palette.keyPressed : palette.actionBg
      fg = pressed ? palette.ink : palette.actionInk
    case .shift where shiftState != .off:
      baseBg = palette.accentBg
      fg = palette.accentInk
    default:
      if k.special {
        baseBg = pressed ? palette.keyPressed : palette.specialBg
        fg = bare && !pressed ? palette.trayInk : palette.specialInk
      } else {
        baseBg = pressed ? palette.keyPressed : palette.keyBg
        fg = bare && !pressed ? palette.trayInk : palette.ink
      }
    }

    if !bare || pressed {
      if !bare && !pressed {
        drawKeyShadow(in: ctx, rect: r, radius: radius, ovalCap: ovalCap, alphaScale: capAlpha)
      }
      let fill = capAlpha < 0.999 && !pressed ? baseBg.withAlphaComponent(capAlpha) : baseBg
      ctx.setFillColor(fill.cgColor)
      drawCapShape(in: ctx, rect: r, radius: radius, ovalCap: ovalCap)
    }

    // Special icons & Space bar with prediction pill.
    switch k.code {
    case .shift:
      let st: KeyIconPainter.ShiftVisualState =
        shiftState == .caps ? .capsLock : (shiftState == .once ? .on : .off)
      KeyIconPainter.drawShift(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), state: st, color: fg)
      return

    case .backspace:
      KeyIconPainter.drawBackspace(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), color: fg)
      return

    case .globe:
      KeyIconPainter.drawGlobe(
        in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
        iconScale: iconFontScale(strong: true), color: fg)
      return

    case .enter:
      if let label = returnActionLabel() {
        drawFittedCenteredLabel(
          label, in: r.insetBy(dx: 4, dy: 2), baseSize: 13.5,
          maxWidth: max(12, r.width - 8), maxHeight: max(12, r.height - 6),
          color: fg, strong: true, in: ctx)
      } else {
        KeyIconPainter.drawReturn(
          in: ctx, box: r, glyphBasis: CGFloat(geo.glyphBasis),
          iconScale: iconFontScale(strong: true), color: fg)
      }
      return

    case .space:
      if !settings.suggestionBar, let pred = spacePrediction, !pred.display.isEmpty, page == .alpha {
        drawSpaceWithPrediction(in: ctx, key: k, pred: pred, bare: bare, pressed: pressed, keyBg: baseBg)
      } else {
        spacePillRect = .zero
        drawFittedCenteredLabel(
          k.label, in: r.insetBy(dx: 6, dy: 2), baseSize: 12.5,
          maxWidth: max(16, r.width - 12), maxHeight: max(12, r.height - 6),
          color: bare && !pressed ? palette.trayMutedInk : palette.mutedInk, strong: false, in: ctx)
      }
      return

    default:
      break
    }

    // Subtle top-right `്` (virama) hint on `q` in Malayalam mode (`v1.56+`).
    if page == .alpha && malayalamMode && k.pickerKey == "q" {
      let hintColor = (bare && !pressed ? palette.trayMutedInk : palette.mutedInk).withAlphaComponent(0.75)
      let hintRect = CGRect(x: r.maxX - 13, y: r.minY + 2, width: 11, height: 11)
      drawFittedCenteredLabel(
        "\u{00A0}\u{0D4D}", in: hintRect, baseSize: 9.5, maxWidth: 11, maxHeight: 11,
        color: hintColor, strong: false, in: ctx)
    }

    // Standard text / symbol keycap label.
    let basis = CGFloat(geo.glyphBasis)
    let isLetter = k.code == .text && k.label.count == 1 && !k.special
    let basePt: CGFloat = isLetter ? min(22, basis * 0.50) : min(16.5, basis * 0.39)
    drawFittedCenteredLabel(
      k.label,
      in: r.insetBy(dx: 2, dy: 2),
      baseSize: basePt,
      maxWidth: max(10, r.width - 4),
      maxHeight: max(10, r.height - 4),
      color: fg,
      strong: k.special,
      in: ctx
    )
  }

  private func drawSpaceWithPrediction(
    in ctx: CGContext,
    key k: Key,
    pred: SpacePrediction,
    bare: Bool,
    pressed: Bool,
    keyBg: UIColor
  ) {
    let r = k.bounds
    let padX: CGFloat = settings.keycap == .circle ? min(8, r.height * 0.22) : 4.5
    let padY = max(3, r.height * 0.13)
    let availW = max(24, r.width - 2 * padX)
    let pillH = max(18, r.height - 2 * padY)
    let arrowSlot: CGFloat = 10.5
    let pillPadX: CGFloat = 6.5

    let baseSize = min(12.5, pillH * 0.52)
    let textW = min(max(16, availW - arrowSlot - 2 * pillPadX), measureVisualWidth(pred.display, size: baseSize, strong: false))
    let pillW = min(availW, textW + arrowSlot + 2 * pillPadX)
    let brandGap: CGFloat = 4
    let showBrand = (availW - pillW - brandGap) >= 36 && !k.label.isEmpty

    let pillRight = r.maxX - padX
    var pillLeft = showBrand ? (pillRight - pillW) : (r.midX - pillW * 0.5)
    if showBrand {
      pillLeft = max(r.minX + padX + 36 + brandGap, pillLeft)
    }
    spacePillRect = CGRect(x: pillLeft, y: r.minY + padY, width: pillRight - pillLeft, height: pillH)
    let pillR = settings.keycap == .circle ? pillH * 0.5 : min(6, pillH * 0.5)

    let pillBg: UIColor
    let pillFg: UIColor
    let arrowFg: UIColor
    if touchMode == .spaceFlick {
      pillBg = palette.accentBg
      pillFg = palette.accentInk
      arrowFg = palette.accentInk
    } else {
      let baseSurface = bare && !pressed ? palette.tray : keyBg
      pillBg =
        bare && !pressed
        ? KeyboardSettings.blend(palette.tray, palette.trayInk, t: 0.12)
        : KeyboardSettings.blend(baseSurface, palette.accentBg, t: isDarkMode ? 0.22 : 0.14)
      pillFg = bare && !pressed ? palette.trayInk : palette.ink
      arrowFg = KeyboardSettings.blend(pillFg, palette.accentBg, t: 0.55)
    }

    if showBrand {
      let brandR = CGRect(x: r.minX + padX, y: r.minY, width: max(10, pillLeft - brandGap - (r.minX + padX)), height: r.height)
      drawFittedCenteredLabel(
        k.label, in: brandR, baseSize: 11, maxWidth: brandR.width, maxHeight: r.height - 6,
        color: bare && !pressed ? palette.trayMutedInk : palette.mutedInk, strong: false, in: ctx)
    }

    ctx.setFillColor(pillBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: spacePillRect, cornerRadius: pillR).cgPath)
    ctx.fillPath()

    KeyIconPainter.drawUpArrow(
      in: ctx,
      center: CGPoint(x: spacePillRect.minX + pillPadX + arrowSlot * 0.45, y: spacePillRect.midY),
      size: 4.0,
      color: arrowFg
    )
    let labelR = CGRect(
      x: spacePillRect.minX + pillPadX + arrowSlot,
      y: spacePillRect.minY,
      width: max(8, spacePillRect.width - 2 * pillPadX - arrowSlot),
      height: spacePillRect.height
    )
    drawFittedCenteredLabel(
      pred.display, in: labelR, baseSize: baseSize,
      maxWidth: labelR.width, maxHeight: labelR.height - 4,
      color: pillFg, strong: touchMode == .spaceFlick, in: ctx)
  }

  private func drawKeyShadow(
    in ctx: CGContext, rect r: CGRect, radius: CGFloat, ovalCap: Bool, alphaScale: CGFloat
  ) {
    let depth = settings.shadowDepth
    guard depth != .off, alphaScale > 0.01 else { return }
    let dir = max(0, min(ShadowDirection.count - 1, settings.shadowDir))
    let dxUnit = CGFloat(ShadowDirection.dx[dir])
    let dyUnit = CGFloat(ShadowDirection.dy[dir])

    if depth == .subtle {
      let shR = r.offsetBy(dx: dxUnit * 1.0, dy: dyUnit * 1.0)
      let col = alphaScale < 0.999 ? palette.keyShadow.withAlphaComponent(alphaScale) : palette.keyShadow
      ctx.setFillColor(col.cgColor)
      drawCapShape(in: ctx, rect: shR, radius: radius, ovalCap: ovalCap)
      return
    }
    let deep = depth == .deep
    let layers = deep ? 3 : 2
    let maxOff: CGFloat = deep ? 3.6 : 2.2
    let alphas: [CGFloat] = deep ? [0.22, 0.42, 0.72] : [0.34, 0.72]
    for i in 0..<layers {
      let frac = CGFloat(layers - i) / CGFloat(layers)
      let ox = dxUnit * maxOff * frac
      let oy = dyUnit * maxOff * frac
      let spread = CGFloat(layers - 1 - i) * 0.65
      let shR = r.insetBy(dx: -spread, dy: -spread).offsetBy(dx: ox, dy: oy)
      ctx.setFillColor(palette.keyShadow.withAlphaComponent(alphas[i] * alphaScale).cgColor)
      drawCapShape(in: ctx, rect: shR, radius: radius + spread * 0.5, ovalCap: ovalCap)
    }
  }

  private func drawCapShape(in ctx: CGContext, rect: CGRect, radius: CGFloat, ovalCap: Bool) {
    if ovalCap {
      ctx.fillEllipse(in: rect)
    } else {
      ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: min(radius, min(rect.width, rect.height) * 0.5)).cgPath)
      ctx.fillPath()
    }
  }

  private func drawGlideTrail(in ctx: CGContext) {
    let n = glidePxPts.count
    guard n >= 2 else { return }
    let tailStart = max(0, n - 24)
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for i in (tailStart + 1)..<n {
      let frac = CGFloat(i - tailStart) / CGFloat(max(1, n - 1 - tailStart))
      ctx.setStrokeColor(palette.accentBg.withAlphaComponent(0.18 + 0.62 * frac).cgColor)
      ctx.setLineWidth(2.0 + 4.5 * frac)
      ctx.beginPath()
      ctx.move(to: glidePxPts[i - 1])
      ctx.addLine(to: glidePxPts[i])
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  private func drawKeyPreviewBadge(_ k: Key, in ctx: CGContext) {
    guard !k.label.isEmpty else { return }
    let w = max(40, k.bounds.width * 1.18)
    let h = max(44, k.bounds.height * 1.05)
    let left = max(sidePad + 2, min(bounds.width - sidePad - 2 - w, k.bounds.midX - w * 0.5))
    let top = max(keysTop + 2, k.bounds.minY - h - 6)
    let r = CGRect(x: left, y: top, width: w, height: h)

    ctx.setFillColor(palette.popupBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 8).cgPath)
    ctx.fillPath()
    ctx.setStrokeColor(palette.popupBorder.cgColor)
    ctx.setLineWidth(1.0)
    ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 8).cgPath)
    ctx.strokePath()

    drawFittedCenteredLabel(
      k.label, in: r, baseSize: 22, maxWidth: r.width - 6, maxHeight: r.height - 6,
      color: palette.ink, strong: true, in: ctx)
  }

  private func drawInlinePopup(in ctx: CGContext) {
    ctx.setFillColor(palette.popupBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: popupRect, cornerRadius: 9).cgPath)
    ctx.fillPath()
    ctx.setStrokeColor(palette.popupBorder.cgColor)
    ctx.setLineWidth(1.0)
    ctx.addPath(UIBezierPath(roundedRect: popupRect, cornerRadius: 9).cgPath)
    ctx.strokePath()

    for (i, cell) in popupCellRects.enumerated() where i < popupAlts.count {
      let sel = i == popupSelectedIndex
      if sel {
        ctx.setFillColor(palette.popupSelect.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: cell.insetBy(dx: 1, dy: 1), cornerRadius: 6).cgPath)
        ctx.fillPath()
      }
      drawFittedCenteredLabel(
        popupAlts[i].label, in: cell, baseSize: 17, maxWidth: cell.width - 4, maxHeight: cell.height - 4,
        color: sel ? palette.accentInk : palette.ink, strong: sel, in: ctx)
    }
  }

  private func drawPendingForgetPill(in ctx: CGContext) {
    guard let word = pendingForgetWord else { return }
    let hasTune = pendingTuneCandidate != nil || pendingSpaceTunePred != nil
    let h: CGFloat = 34
    let pad: CGFloat = 6
    let btnW: CGFloat = 62
    let cancelW: CGFloat = 30
    let tuneW: CGFloat = hasTune ? 54 : 0
    let wordW = min(140, max(50, measureVisualWidth(word, size: 13.5, strong: true) + 14))
    let totalW = min(bounds.width - 12, wordW + tuneW + btnW + cancelW + pad * 4)
    let left = (bounds.width - totalW) * 0.5
    let top = keysTop + 2
    let pillR = CGRect(x: left, y: top, width: totalW, height: h)

    ctx.setFillColor(palette.popupBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: pillR, cornerRadius: 10).cgPath)
    ctx.fillPath()
    ctx.setStrokeColor(palette.popupBorder.cgColor)
    ctx.setLineWidth(1.0)
    ctx.addPath(UIBezierPath(roundedRect: pillR, cornerRadius: 10).cgPath)
    ctx.strokePath()

    var x = pillR.minX + pad
    let labelR = CGRect(x: x, y: top, width: max(20, pillR.maxX - pad - cancelW - btnW - tuneW - pad * 2 - x), height: h)
    drawFittedCenteredLabel(
      word, in: labelR, baseSize: 13.5, maxWidth: labelR.width, maxHeight: h - 6,
      color: palette.ink, strong: true, in: ctx)
    x = labelR.maxX + pad

    if hasTune {
      forgetTuneRect = CGRect(x: x, y: top + 3, width: tuneW, height: h - 6)
      ctx.setFillColor(palette.specialBg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: forgetTuneRect, cornerRadius: 7).cgPath)
      ctx.fillPath()
      drawFittedCenteredLabel(
        "Tune", in: forgetTuneRect, baseSize: 12, maxWidth: tuneW - 4, maxHeight: h - 8,
        color: palette.ink, strong: true, in: ctx)
      x = forgetTuneRect.maxX + 4
    } else {
      forgetTuneRect = .zero
    }

    forgetConfirmRect = CGRect(x: x, y: top + 3, width: btnW, height: h - 6)
    ctx.setFillColor(palette.accentBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: forgetConfirmRect, cornerRadius: 7).cgPath)
    ctx.fillPath()
    drawFittedCenteredLabel(
      "Forget", in: forgetConfirmRect, baseSize: 12, maxWidth: btnW - 4, maxHeight: h - 8,
      color: palette.accentInk, strong: true, in: ctx)

    forgetCancelRect = CGRect(x: forgetConfirmRect.maxX + 4, y: top + 3, width: cancelW, height: h - 6)
    KeyIconPainter.drawClose(
      in: ctx, box: forgetCancelRect, glyphBasis: 28, iconScale: 1.0, color: palette.mutedInk)
  }

  private func returnActionLabel() -> String? {
    switch returnKeyType {
    case .search, .google, .yahoo: return "Search"
    case .send: return "Send"
    case .go: return "Go"
    case .next: return "Next"
    case .done: return "Done"
    case .join: return "Join"
    case .route: return "Route"
    case .continue: return "Continue"
    default: return nil
    }
  }

  func keyCapAlpha() -> CGFloat {
    let pct = max(KeyboardSettings.keyOpacityMin, min(KeyboardSettings.keyOpacityMax, settings.keyOpacity))
    return CGFloat(pct) / 100.0
  }

  func iconFontScale(strong: Bool) -> CGFloat {
    min(1.45, max(0.85, settings.latinUserFontScale * (strong ? 1.0 : 0.96)))
  }

  // MARK: - Mixed-Script CoreText Typography (`v1.65.10` `hasLatinScript` Gating)

  static func scriptOf(_ c: UInt16) -> RunScript {
    if c == 0x0964 || c == 0x0965 { return .danda }
    if (c >= 0x0D00 && c <= 0x0D7F) || c == 0x200C || c == 0x200D { return .malayalam }
    if c >= 0x0370 && c <= 0x03FF { return .greek }
    if (c >= 0x2190 && c <= 0x21FF) || (c >= 0x25A0 && c <= 0x25FF && c != 0x25CC) {
      return .greek
    }
    if (c >= 0x0100 && c <= 0x024F) || (c >= 0x1E00 && c <= 0x1EFF) || (c >= 0x2200 && c <= 0x22FF) {
      return .latinExt
    }
    if c == 0x0020 || c == 0x00A0 || c == 0x25CC || c == 0x2026 || c == 0x002E || c == 0x002B {
      return .neutral
    }
    return .latin
  }

  /// Returns the single script of `text`, or `nil` when multiple scripts are mixed.
  static func scriptOfText(_ text: String) -> RunScript? {
    var found: RunScript = .neutral
    for c in text.utf16 {
      let sc = scriptOf(c)
      if sc == .neutral { continue }
      if found == .neutral {
        found = sc
      } else if found != sc {
        return nil
      }
    }
    return found == .neutral ? .latin : found
  }

  static func hasLatinScript(_ text: String) -> Bool {
    for c in text.utf16 {
      let sc = scriptOf(c)
      if sc == .latin || sc == .latinExt { return true }
    }
    return false
  }

  static func runEnd(_ units: [UInt16], start: Int) -> Int {
    var run: RunScript = .neutral
    var i = start
    while i < units.count {
      let sc = scriptOf(units[i])
      if sc != .neutral {
        if run == .neutral {
          run = sc
        } else if sc != run {
          break
        }
      }
      i += 1
    }
    return max(start + 1, i)
  }

  static func runScript(_ units: [UInt16], start: Int, end: Int) -> RunScript {
    for i in start..<end {
      let sc = scriptOf(units[i])
      if sc != .neutral { return sc }
    }
    return .latin
  }

  private func keyRunAttributes(
    script: RunScript,
    baseSize: CGFloat,
    color: UIColor,
    strong: Bool,
    matchLatinScale: Bool
  ) -> [NSAttributedString.Key: Any] {
    let ctColorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
    switch script {
    case .danda:
      let opt = CGFloat(MlFontSpec.opticalScale(font: KeyboardSettings.MlFont.notoSans.rawValue, heavy: settings.bold || strong))
      let font = KeyboardSettings.mlUIFont(
        font: .notoSans, size: max(1, baseSize * opt * settings.mlUserFontScale), heavy: settings.bold || strong)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]

    case .malayalam:
      let userScale = matchLatinScale ? settings.latinUserFontScale : settings.mlUserFontScale
      let font = settings.mlUIFont(
        size: max(1, baseSize * settings.mlFontScale(strong: strong) * userScale), strong: strong)
      var attrs: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: color, ctColorKey: color.cgColor,
      ]
      if settings.mlNeedsFakeBold(strong: strong) {
        attrs[.strokeColor] = color.cgColor
        attrs[.strokeWidth] = -3.0
      }
      return attrs

    case .greek:
      // v1.65.10: Malayalam labels carrying geometric `▸` keep Malayalam scale (`!matchLatinScale`).
      let scale = matchLatinScale ? settings.latinUserFontScale : (settings.mlUserFontScale * 0.85)
      let font = UIFont.systemFont(
        ofSize: max(1, baseSize * scale), weight: (settings.bold || strong) ? .bold : .regular)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]

    case .latinExt where settings.latinFont == .notoSans:
      let font = UIFont.systemFont(
        ofSize: max(1, baseSize * settings.latinUserFontScale), weight: (settings.bold || strong) ? .bold : .regular)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]

    case .latin, .latinExt, .neutral:
      let font = settings.latinUIFont(
        size: max(1, baseSize * settings.latinKeyFontScale(strong: strong)), strong: strong)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]
    }
  }

  private func buildKeyAttributedString(
    _ text: String, baseSize: CGFloat, color: UIColor, strong: Bool
  ) -> NSAttributedString {
    if let single = Self.scriptOfText(text) {
      let attrs = keyRunAttributes(
        script: single, baseSize: baseSize, color: color, strong: strong, matchLatinScale: false)
      return NSAttributedString(string: text, attributes: attrs)
    }
    let matchLatin = Self.hasLatinScript(text)
    let out = NSMutableAttributedString()
    let units = Array(text.utf16)
    var start = 0
    while start < units.count {
      let end = Self.runEnd(units, start: start)
      let sub = String(decoding: units[start..<end], as: UTF16.self)
      let rScript = Self.runScript(units, start: start, end: end)
      let attrs = keyRunAttributes(
        script: rScript, baseSize: baseSize, color: color, strong: strong, matchLatinScale: matchLatin)
      out.append(NSAttributedString(string: sub, attributes: attrs))
      start = end
    }
    return out
  }

  func measureVisualWidth(_ text: String, size: CGFloat, strong: Bool) -> CGFloat {
    guard !text.isEmpty else { return 0 }
    let attr = buildKeyAttributedString(text, baseSize: size, color: .black, strong: strong)
    let line = CTLineCreateWithAttributedString(attr)
    let adv = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    let img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    if text.utf16.count > 1 && text.utf16.first == 0x00A0 && !img.isEmpty {
      return img.width
    }
    return max(adv, img.isEmpty ? 0 : img.width)
  }

  func drawFittedCenteredLabel(
    _ text: String,
    in rect: CGRect,
    baseSize: CGFloat,
    maxWidth: CGFloat,
    maxHeight: CGFloat,
    color: UIColor,
    strong: Bool,
    in ctx: CGContext
  ) {
    guard !text.isEmpty, rect.width > 1, rect.height > 1 else { return }
    let minSz: CGFloat = 6.5
    var sz = max(minSz, baseSize)
    var attr = buildKeyAttributedString(text, baseSize: sz, color: color, strong: strong)
    var line = CTLineCreateWithAttributedString(attr)
    var img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    var adv = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    var curW = max(adv, img.isEmpty ? 0 : img.width)
    var curH = img.isEmpty ? sz : img.height

    for _ in 0..<4 {
      guard sz > minSz, (curW > maxWidth && curW > 0) || (curH > maxHeight && curH > 0) else { break }
      let sx = curW > maxWidth ? (maxWidth / curW) : 1.0
      let sy = curH > maxHeight ? (maxHeight / curH) : 1.0
      sz = max(minSz, sz * min(sx, sy) * 0.96)
      attr = buildKeyAttributedString(text, baseSize: sz, color: color, strong: strong)
      line = CTLineCreateWithAttributedString(attr)
      img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
      adv = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
      curW = max(adv, img.isEmpty ? 0 : img.width)
      curH = img.isEmpty ? sz : img.height
    }

    let drawX: CGFloat =
      !img.isEmpty
      ? (rect.midX - img.midX)
      : (rect.midX - adv * 0.5)
    let baselineY: CGFloat =
      !img.isEmpty
      ? (rect.midY + img.midY)
      : (rect.midY + sz * 0.34)

    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: drawX, y: baselineY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
  }

  // MARK: - HintPainter Lookup Bridge

  private func buildHintLayoutLookup() -> HintLayoutLookup {
    var spaceR: CGRect = .zero
    var bkspR: CGRect = .zero
    var enterR: CGRect = .zero
    var symR: CGRect = .zero
    var commaR: CGRect = .zero
    for row in rows {
      for k in row {
        switch k.code {
        case .space: spaceR = k.bounds
        case .backspace: bkspR = k.bounds
        case .enter: enterR = k.bounds
        case .pageSym1, .pageAlpha: symR = k.bounds
        case .text where k.value == ",": commaR = k.bounds
        default: break
        }
      }
    }
    let barRect: CGRect =
      showsSuggestionBar()
      ? CGRect(x: 0, y: keysTop, width: bounds.width, height: Self.suggestionBarHeightPt)
      : .zero
    let effBg = BackgroundRenderer.effectiveBackgroundColor(settings: settings, dark: isDarkMode, palette: palette)
    let effInk = KeyboardSettings.contrastInk(for: effBg)
    return HintLayoutLookup(
      bounds: bounds,
      keysTop: keysTop + suggestionBarHeight(),
      sidePad: sidePad,
      bottomPad: bottomPad,
      keyRadius: keyRadius,
      keycap: settings.keycap.rawValue,
      keyOpacity: settings.keyOpacity,
      suggestBarRect: barRect,
      spaceRect: spaceR,
      backspaceRect: bkspR,
      enterRect: enterR,
      symRect: symR,
      commaRect: commaR,
      isDarkMode: isDarkMode,
      palette: HintPalette(keyboardPalette: palette.raw),
      bgEffectiveColor: effBg,
      bgEffectiveInk: effInk,
      keyFrameForName: { [weak self] name in
        guard let self else { return nil }
        for row in self.rows {
          for k in row {
            if k.pickerKey == name || k.value == name || k.label == name {
              return k.bounds
            }
          }
        }
        return nil
      },
      labelFont: { [weak self] size, strong in
        self?.settings.latinUIFont(size: size, strong: strong) ?? UIFont.systemFont(ofSize: size)
      },
      mlFont: { [weak self] size, strong in
        self?.settings.mlUIFont(size: size, strong: strong) ?? UIFont.systemFont(ofSize: size)
      },
      mlNeedsFakeBold: { [weak self] strong in
        self?.settings.mlNeedsFakeBold(strong: strong) ?? false
      },
      externalHandwritingAvailable: false
    )
  }

  // MARK: - VoiceOver Accessibility (`UIAccessibilityElement`)

  override var isAccessibilityElement: Bool {
    get { false }
    set {}
  }

  override var accessibilityElements: [Any]? {
    get {
      if cachedAccessibilityElements.isEmpty {
        rebuildAccessibilityElements()
      }
      return cachedAccessibilityElements
    }
    set {}
  }

  func rebuildAccessibilityElements() {
    var elems: [UIAccessibilityElement] = []
    guard bounds.width > 1, bounds.height > 1 else {
      cachedAccessibilityElements = elems
      return
    }

    if writing.hwActive {
      cachedAccessibilityElements = writing.accessibilityElements(in: self)
      return
    }

    if showsSuggestionBar() {
      let preds = barPredictions()
      for (i, r) in barChipRects.enumerated() where i < preds.count {
        let vis = r.offsetBy(dx: -barScrollX, dy: keysTop)
        guard vis.maxX > barViewportLeft && vis.minX < barViewportRight else { continue }
        let el = UIAccessibilityElement(accessibilityContainer: self)
        el.accessibilityFrameInContainerSpace = vis
        el.accessibilityLabel = preds[i].display
        el.accessibilityTraits = .button
        elems.append(el)
      }
      if !barUndoRect.isEmpty {
        let el = UIAccessibilityElement(accessibilityContainer: self)
        el.accessibilityFrameInContainerSpace = barUndoRect.offsetBy(dx: 0, dy: keysTop)
        el.accessibilityLabel = "Undo"
        el.accessibilityTraits = .button
        elems.append(el)
      }
      if !barExpandRect.isEmpty {
        let el = UIAccessibilityElement(accessibilityContainer: self)
        el.accessibilityFrameInContainerSpace = barExpandRect.offsetBy(dx: 0, dy: keysTop)
        el.accessibilityLabel = "Expand suggestions"
        el.accessibilityTraits = .button
        elems.append(el)
      }
    }

    for row in rows {
      for k in row where k.code != .spacer && k.code != .sectionHeader && !k.bounds.isEmpty {
        let el = UIAccessibilityElement(accessibilityContainer: self)
        el.accessibilityFrameInContainerSpace = k.bounds
        el.accessibilityLabel = accessibilityLabelForKey(k)
        el.accessibilityTraits = k.code == .space || k.code == .text || k.code == .direct ? .keyboardKey : .button
        elems.append(el)
      }
    }
    for ctrl in pickerControls where !ctrl.bounds.isEmpty {
      let el = UIAccessibilityElement(accessibilityContainer: self)
      el.accessibilityFrameInContainerSpace = ctrl.bounds
      el.accessibilityLabel = accessibilityLabelForKey(ctrl)
      el.accessibilityTraits = .button
      elems.append(el)
    }
    cachedAccessibilityElements = elems
  }

  private func accessibilityLabelForKey(_ k: Key) -> String {
    switch k.code {
    case .shift: return shiftState == .caps ? "Caps Lock" : (shiftState == .once ? "Shift on" : "Shift")
    case .backspace: return "Delete"
    case .space: return "Space"
    case .enter: return returnActionLabel() ?? "Return"
    case .globe: return "Next keyboard"
    case .pickerClose: return "Close"
    case .glideBack: return "Back"
    case .glideTune: return "Letter equalizer"
    case .glideJoinToggle: return glideAttachMode ? "Switch to new word" : "Switch to join word"
    case .glideSlotAccept: return k.label.isEmpty ? "Accept" : k.label
    case .pickerUndo: return "Undo"
    default: return k.label.isEmpty ? k.value : k.label
    }
  }

  // MARK: - Monotonic Time Helpers

  private static func uptimeMs() -> Int64 {
    Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
  }

  private static func timestampMs(_ ts: TimeInterval?) -> Int64 {
    if let ts, ts > 0 { return Int64(ts * 1000.0) }
    return uptimeMs()
  }
}

// MARK: - SettingsPanelHost Conformance

extension KeyboardView: SettingsPanelHost {
  var currentSettings: KeyboardSettings { settings }
  var currentPalette: KeyboardSettings.UIPalette { palette }
  var currentGeometry: KeyGeometry { geo }
  var glideStage: KeyboardSettings.GlideStage { makeGlideStage() }
  var learnedWordCount: Int { delegate?.keyboardLearnedWords().count ?? 0 }
  var canUndoSettings: Bool { settingsHistory.canUndo }
  var canRedoSettings: Bool { settingsHistory.canRedo }

  private func applySettingsFromPanel(_ next: KeyboardSettings, recordHistory: Bool) {
    if recordHistory {
      next.recordHistory(settingsHistory)
    }
    next.save()
    applySettings(next)
    delegate?.keyboardDidChangeSettings(next)
  }

  func settingsPanelDidChange(_ next: KeyboardSettings) {
    applySettingsFromPanel(next, recordHistory: !settingsPanel.isDraggingSize)
    if settingsShowingGlideSample {
      showGlideSignSample()
    }
  }

  func settingsPanelDidTapDone() {
    settings.persistCustomThemeIfNeeded()
    settings.recordHistory(settingsHistory)
    settings.save()
    closeSettings()
  }

  func settingsPanelDidTapUndo() {
    var next = settings
    if next.undo(using: settingsHistory) {
      next.save()
      applySettings(next)
      delegate?.keyboardDidChangeSettings(next)
    }
  }

  func settingsPanelDidTapRedo() {
    var next = settings
    if next.redo(using: settingsHistory) {
      next.save()
      applySettings(next)
      delegate?.keyboardDidChangeSettings(next)
    }
  }

  func settingsPanelDidTapReset() {
    var next = settings
    next.reset()
    applySettingsFromPanel(next, recordHistory: true)
  }

  func settingsPanelNeedsRedraw() {
    setNeedsDisplay()
  }

  func settingsPanelTapFeedback() {
    performKeyHaptic()
  }

  func settingsPanelShowGlideSample(_ show: Bool) {
    settingsShowingGlideSample = show
    if show {
      showGlideSignSample()
    } else {
      glideSignView.isDraggable = false
      glideSignView.removeNow()
    }
  }

  func settingsPanelDidChangePreviewMode(_ mode: SettingsPreviewMode) {
    let hadBar = hasSuggestionBarSpace()
    settingsPreviewMode = mode
    rebuildKeys()
    if bounds.width > 1 {
      layoutKeys(width: bounds.width)
    }
    if hadBar != hasSuggestionBarSpace() {
      delegate?.keyboardDidChangeHeight()
    }
    setNeedsDisplay()
  }

  func settingsPanelDidToggleShowTips(_ enabled: Bool) {
    delegate?.keyboardDidToggleShowTips(enabled)
  }

  func settingsPanelLearnedWords() -> [PersonalStore.LearnedWord] {
    delegate?.keyboardLearnedWords() ?? []
  }

  func settingsPanelForgetWord(_ word: String) {
    if delegate?.keyboardDidForgetWord(word) == true {
      removeForgottenFromVisibleLists(word)
    }
  }

  func settingsPanelForgetLearnedWords() {
    delegate?.keyboardDidForgetAllLearnedWords()
  }

  func settingsPanelResetCalibration() {
    delegate?.keyboardDidResetCalibration()
  }

  func settingsPanelSendConfigCode(_ code: String) -> Bool {
    delegate?.keyboardDidSendConfigCode(code) ?? false
  }

  func settingsPanelLoadConfigCode() -> String? {
    delegate?.keyboardDidLoadConfigCode()
  }
}
