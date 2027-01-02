import CoreGraphics
import Foundation
import UIKit

enum SettingsPreviewMode: Int {
  case normal
  case suggestBar
  case candidateGrid
  case glideSign
}

protocol SettingsPanelHost: AnyObject {
  var currentSettings: KeyboardSettings { get }
  var currentPalette: KeyboardSettings.UIPalette { get }
  var isDarkMode: Bool { get }
  var currentGeometry: KeyGeometry { get }
  var glideStage: KeyboardSettings.GlideStage { get }
  var learnedWordCount: Int { get }
  var canUndoSettings: Bool { get }
  var canRedoSettings: Bool { get }
  var showGlobeSwitchAvailable: Bool { get }
  func settingsPanelDidChange(_ next: KeyboardSettings)
  func settingsPanelDidTapDone()
  func settingsPanelDidTapUndo()
  func settingsPanelDidTapRedo()
  func settingsPanelDidTapReset()
  func settingsPanelNeedsRedraw()
  func settingsPanelTapFeedback()
  func settingsPanelShowGlideSample(_ show: Bool)
  func settingsPanelDidChangePreviewMode(_ mode: SettingsPreviewMode)
  func settingsPanelDidToggleShowTips(_ enabled: Bool)
  func settingsPanelLearnedWords() -> [PersonalStore.LearnedWord]
  func settingsPanelForgetWord(_ word: String)
  func settingsPanelForgetLearnedWords()
  func settingsPanelResetCalibration()
  func settingsPanelSendConfigCode(_ code: String) -> Bool
  func settingsPanelLoadConfigCode() -> String?
}

/// Inline keyboard settings panel with full Android Varamozhi Keyboard v1.65.13 parity adapted for
/// iOS 16+ (`RequestsOpenAccess = false`, `APPLICATION_EXTENSION_API_ONLY = YES`).
///
/// Five top tabs (`Style`, `Layout`, `Color`, `Font`, `Typing`) sit above a live keyboard preview
/// with reserved-slot Undo / Redo / circular Reset / Done controls so inactive actions hide
/// cleanly without layout shift.
final class SettingsPanel {
  enum TouchPhase {
    case began, moved, ended, cancelled
  }

  private static let panelHeight: CGFloat = 240

  private static let tabStyle = 0
  private static let tabLayout = 1
  private static let tabColor = 2
  private static let tabFont = 3
  private static let tabTyping = 4
  private static let tabNames = ["Style", "Layout", "Color", "Font", "Typing"]
  private static let tabWeights: [CGFloat] = [0.19, 0.235, 0.195, 0.185, 0.195]

  private static let styleSubThemes = 0
  private static let styleSubGradient = 1
  private static let styleSubShadow = 2
  private static let styleSubNames = ["Themes", "Gradient", "Shadow"]

  private static let colorModeSwatches = 0
  private static let colorModeHsl = 1
  private static let hslLabels = ["H", "S", "L"]

  private static let fontScriptMl = 0
  private static let fontScriptEn = 1
  private static let fontScriptNames = ["മലയാളം", "English"]

  private static let sliderKeyHeight = 0
  private static let sliderRowGap = 1
  private static let sliderBottomGap = 2
  private static let sliderGlideSize = 3
  private static let sliderMlFontSize = 4
  private static let sliderLatinFontSize = 5
  private static let sliderKeyOpacity = 6
  private static let sliderNames = [
    "Key height", "Row gap", "Bottom space", "Glide", "Size", "Size", "Key opacity",
  ]
  private static let glideSizeStep = 5
  private static let fontSizeStep = 5

  private static let capLabels = ["Round", "Square", "Tall", "Bare"]
  private static let priorityLabels = ["Auto", "Mozhi", "Natural Malayalam"]

  private static let themeRow0: [ThemeId] = [.ivory, .slate, .laterite, .sand]
  private static let themeRow1: [ThemeId] = [.sky, .aqua, .sage, .citrus]
  private static let themeRow2: [ThemeId] = [.lavender, .cloud, .rose, .peach]

  private static let colorRow0: [ColorSlot] = [.keys, .special, .back, .enter, .accent, .text]
  private static let colorRow1: [ColorSlot] = [.bar, .indicator, .candNear, .candFar, .shadow]

  private static let forgetConfirmSeconds: TimeInterval = 3.0
  private static let flashSeconds: TimeInterval = 2.0

  private enum ControlKind {
    // Header bar
    case tab, undo, redo, resetAll, done
    // Style tab
    case styleSub, shareCode, loadCode
    case theme, customTheme, savedTheme
    case cap, appearance, boldToggle
    case gradPreset, gradLayer, gradAdd, gradDelete, gradType
    case gradStop, gradStopToggle, gradFade, gradDir, gradOpacity
    case shadowDepth, shadowDir, shadowColorJump, shadowReset
    // Layout tab
    case slider, sliderReset
    case suggestBar, numberRow, globeKey, haptic, doubleSpace, longPress
    // Color tab
    case target, targetReset, colorMode, colorContextJump, hexBadge
    case family, tone, hslSlider
    // Font tab
    case fontScript, mlFont, latinFont
    // Typing tab
    case priority, glideAuto, autoAccept, showTips, learnWords
    case wordsToggle, wordsBack, resetCalibration, forgetAll, wordChip
  }

  private enum ScrollTrack {
    case none
    case customThemes
    case gradPresets
    case wordsStrip
    case wordsList
  }

  private final class Control {
    let kind: ControlKind
    let index: Int
    let box: CGRect
    var trackLeft: CGFloat = 0
    var trackRight: CGFloat = 0
    var labelLeft: CGFloat = 12
    var textValue: String?

    init(kind: ControlKind, index: Int, box: CGRect, textValue: String? = nil) {
      self.kind = kind
      self.index = index
      self.box = box
      self.textValue = textValue
    }
  }

  private weak var host: SettingsPanelHost?
  private var controls: [Control] = []

  // Navigation & mode state
  private var tab = SettingsPanel.tabStyle
  private var styleSub = SettingsPanel.styleSubThemes
  private var colorTarget: ColorSlot = .keys
  private var colorMode = SettingsPanel.colorModeSwatches
  private var fontScript = SettingsPanel.fontScriptMl
  private var shownFamily = 1
  private var hsl: (h: Float, s: Float, l: Float) = (0, 0, 0.5)
  private var hslSynced = false

  // Gradient editing state
  private var gradLayer = 0
  private var gradStop = -1

  // Theme & words caches
  private var cachedCustomCode = ""
  private var cachedSavedThemes: [KeyboardSettings.SavedTheme] = []
  private var cachedLearnedWords: [PersonalStore.LearnedWord] = []
  private var cachedLearnedWordCount = -1
  private var wordsCacheDirty = true
  private var wordsExpanded = false

  // Layout cache keys
  private var currentWidth: CGFloat = 0
  private var laidOutWidth: CGFloat = -1
  private var laidOutTab = -1
  private var laidOutStyleSub = -1
  private var laidOutFontScript = -1
  private var laidOutColorMode = -1
  private var laidOutColorTarget = -1
  private var laidOutHasCustom = false
  private var laidOutSavedCount = -1
  private var laidOutGradCount = -1
  private var laidOutGradLayer = -1
  private var laidOutGradType = -1
  private var laidOutGradHasStop2 = false
  private var laidOutGradStop = -2
  private var laidOutGlobeAvailable = false
  private var laidOutWordsExpanded = false
  private var laidOutWordsCount = -1
  private var laidOutDark = false

  // Scrollable viewports
  private var customRowViewport: CGRect = .zero
  private var customRowScrollX: CGFloat = 0
  private var customRowMaxScrollX: CGFloat = 0

  private var gradPresetViewport: CGRect = .zero
  private var gradPresetScrollX: CGFloat = 0
  private var gradPresetMaxScrollX: CGFloat = 0

  private var wordsStripViewport: CGRect = .zero
  private var wordsStripScrollX: CGFloat = 0
  private var wordsStripMaxScrollX: CGFloat = 0

  private var wordsListViewport: CGRect = .zero
  private var wordsListScrollY: CGFloat = 0
  private var wordsListMaxScrollY: CGFloat = 0

  // Touch & drag state
  private var pressed: Control?
  private var dragging = false
  private var activeScroll: ScrollTrack = .none
  private var touchDownPoint: CGPoint = .zero
  private var scrollStartOffset: CGFloat = 0

  // Transient confirmation & flash state
  private var forgetArmed = false
  private var forgetTimer: Timer?
  private var shareFlash: String?
  private var loadFlash: String?
  private var calibFlash: String?
  private var shareTimer: Timer?
  private var loadTimer: Timer?
  private var calibTimer: Timer?

  // MARK: - Public Interface

  var height: CGFloat {
    Self.panelHeight
  }

  var isDraggingSize: Bool {
    guard tab == Self.tabLayout, dragging, let c = pressed, c.kind == .slider else {
      return false
    }
    return c.index == Self.sliderKeyHeight
      || c.index == Self.sliderRowGap
      || c.index == Self.sliderBottomGap
  }

  var previewMode: SettingsPreviewMode {
    if tab == Self.tabTyping {
      return .glideSign
    }
    if tab == Self.tabColor {
      if colorTarget == .candNear || colorTarget == .candFar {
        return .candidateGrid
      }
      if colorTarget == .bar || colorTarget == .indicator {
        return .suggestBar
      }
    }
    return .normal
  }

  var isShowingBarPreview: Bool {
    previewMode == .suggestBar
  }

  var isShowingCandidatePreview: Bool {
    previewMode == .candidateGrid
  }

  init(host: SettingsPanelHost) {
    self.host = host
  }

  deinit {
    invalidateTimers()
  }

  func open(width: CGFloat) {
    cancelTouch()
    disarmForget()
    wordsExpanded = false
    wordsCacheDirty = true
    hslSynced = false
    gradStop = -1
    invalidateLayout()
    layout(width: width)
    syncHostPreview(previousMode: nil, previousGlide: false)
  }

  func close() {
    cancelTouch()
    invalidateTimers()
    forgetArmed = false
    shareFlash = nil
    loadFlash = nil
    calibFlash = nil
    wordsExpanded = false
    gradStop = -1
    host?.settingsPanelShowGlideSample(false)
    host?.settingsPanelDidChangePreviewMode(.normal)
  }

  func layout(width: CGFloat) {
    guard width > 1 else { return }
    currentWidth = width
    relayoutIfNeeded()
  }

  func draw(in ctx: CGContext) {
    guard let host, currentWidth > 1 else { return }
    relayoutIfNeeded()

    let s = host.currentSettings
    let p = host.currentPalette
    let dark = host.isDarkMode
    let latin = s.latinUIFont(size: 13, strong: false)
    let latinStrong = s.latinUIFont(size: 13, strong: true)

    if tab == Self.tabColor && !hslSynced {
      syncHslFromSettings()
    }

    ctx.saveGState()
    UIGraphicsPushContext(ctx)
    defer {
      UIGraphicsPopContext()
      ctx.restoreGState()
    }

    let panelRect = CGRect(x: 0, y: 0, width: currentWidth, height: height)
    ctx.clip(to: panelRect)
    ctx.setFillColor(p.tray.cgColor)
    ctx.fill(panelRect)
    ctx.setFillColor(p.topBorder.cgColor)
    ctx.fill(CGRect(x: 0, y: height - 0.5, width: currentWidth, height: 0.5))

    let matchedSaved = tab == Self.tabStyle ? s.findMatchingSavedThemeIndex(in: cachedSavedThemes) : -1
    let customActive = tab == Self.tabStyle && s.hasCustomThemeOverrides && matchedSaved < 0
    var shadowPadBgDrawn = false

    for c in controls {
      guard isControlVisible(c, settings: s) else { continue }
      if isScrolledControl(c.kind) { continue }
      let down = (c === pressed)
      drawControl(
        c,
        in: ctx,
        settings: s,
        palette: p,
        dark: dark,
        down: down,
        latin: latin,
        latinStrong: latinStrong,
        shadowPadBgDrawn: &shadowPadBgDrawn
      )
    }

    // Scrolled Theme Custom/Saved Row
    if tab == Self.tabStyle && styleSub == Self.styleSubThemes && !customRowViewport.isEmpty {
      ctx.saveGState()
      ctx.clip(to: customRowViewport.insetBy(dx: -1, dy: -2))
      ctx.translateBy(x: -customRowScrollX, y: 0)
      for c in controls {
        if c.kind == .customTheme {
          drawEncodedThemeChip(
            c,
            in: ctx,
            palette: p,
            dark: dark,
            name: "Custom",
            code: cachedCustomCode,
            chosen: customActive,
            down: c === pressed,
            settings: s
          )
        } else if c.kind == .savedTheme && c.index < cachedSavedThemes.count {
          let st = cachedSavedThemes[c.index]
          drawEncodedThemeChip(
            c,
            in: ctx,
            palette: p,
            dark: dark,
            name: st.name,
            code: st.code,
            chosen: matchedSaved == c.index,
            down: c === pressed,
            settings: s
          )
        }
      }
      ctx.restoreGState()
      drawHorizontalScrollThumb(
        in: ctx,
        viewport: customRowViewport,
        scrollX: customRowScrollX,
        maxScrollX: customRowMaxScrollX,
        palette: p
      )
    }

    // Scrolled Gradient Presets Row
    if tab == Self.tabStyle && styleSub == Self.styleSubGradient && !gradPresetViewport.isEmpty {
      let matchedPreset = s.findMatchingGradientPreset(dark: dark)
      let noGrad = !s.hasGradient(dark: dark)
      ctx.saveGState()
      ctx.clip(to: gradPresetViewport.insetBy(dx: -1, dy: -2))
      ctx.translateBy(x: -gradPresetScrollX, y: 0)
      for c in controls where c.kind == .gradPreset {
        if c.index < 0 {
          drawChip(c.box, palette: p, chosen: noGrad, down: c === pressed)
          drawFittedText(
            "Off",
            cx: c.box.midX,
            cy: c.box.midY,
            size: 11,
            maxWidth: max(10, c.box.width - 6),
            color: p.ink,
            font: { s.latinUIFont(size: $0, strong: noGrad) }
          )
        } else {
          drawGradPresetChip(
            c,
            in: ctx,
            palette: p,
            dark: dark,
            chosen: matchedPreset == c.index,
            down: c === pressed,
            settings: s
          )
        }
      }
      ctx.restoreGState()
      drawHorizontalScrollThumb(
        in: ctx,
        viewport: gradPresetViewport,
        scrollX: gradPresetScrollX,
        maxScrollX: gradPresetMaxScrollX,
        palette: p
      )
    }

    // Inline Scrolled Learned Words Strip (Typing main view)
    if tab == Self.tabTyping && !wordsExpanded && !wordsStripViewport.isEmpty {
      drawWordsContainer(in: ctx, rect: wordsStripViewport, palette: p)
      if cachedLearnedWords.isEmpty {
        let emptyMsg = s.learnWords
          ? "Learned words appear here. Tap any word to forget."
          : "Turn on Learn my words to save frequent words on-device."
        drawFittedText(
          emptyMsg,
          cx: wordsStripViewport.midX,
          cy: wordsStripViewport.midY,
          size: 11,
          maxWidth: max(20, wordsStripViewport.width - 16),
          color: p.trayMutedInk,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      } else {
        ctx.saveGState()
        ctx.clip(to: wordsStripViewport.insetBy(dx: 2, dy: 1))
        ctx.translateBy(x: -wordsStripScrollX, y: 0)
        for c in controls where c.kind == .wordChip {
          drawWordChip(c, in: ctx, settings: s, palette: p, down: c === pressed)
        }
        ctx.restoreGState()
        drawHorizontalScrollThumb(
          in: ctx,
          viewport: wordsStripViewport.insetBy(dx: 4, dy: 1),
          scrollX: wordsStripScrollX,
          maxScrollX: wordsStripMaxScrollX,
          palette: p
        )
      }
    }

    // Expanded Vertically Scrolled My Words View (Typing sub-view)
    if tab == Self.tabTyping && wordsExpanded && !wordsListViewport.isEmpty {
      drawWordsContainer(in: ctx, rect: wordsListViewport, palette: p)
      let count = cachedLearnedWords.count
      let hdr = count > 0 ? "My words (\(count)) · Tap to forget" : "My words"
      let titleLeft: CGFloat = 8 + 62 + 6
      let titleRight = currentWidth - 8 - 86 - 6
      drawFittedText(
        hdr,
        cx: (titleLeft + titleRight) * 0.5,
        cy: 59,
        size: 12,
        maxWidth: max(40, titleRight - titleLeft),
        color: p.trayInk,
        font: { s.latinUIFont(size: $0, strong: true) }
      )
      if cachedLearnedWords.isEmpty {
        drawFittedText(
          "No learned words yet.",
          cx: wordsListViewport.midX,
          cy: wordsListViewport.midY,
          size: 12.5,
          maxWidth: max(20, wordsListViewport.width - 20),
          color: p.trayMutedInk,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      } else {
        ctx.saveGState()
        ctx.clip(to: wordsListViewport.insetBy(dx: 2, dy: 2))
        ctx.translateBy(x: 0, y: -wordsListScrollY)
        for c in controls where c.kind == .wordChip {
          let visibleY = c.box.maxY - wordsListScrollY >= wordsListViewport.minY - 4
            && c.box.minY - wordsListScrollY <= wordsListViewport.maxY + 4
          if visibleY {
            drawWordChip(c, in: ctx, settings: s, palette: p, down: c === pressed)
          }
        }
        ctx.restoreGState()
        drawVerticalScrollThumb(
          in: ctx,
          viewport: wordsListViewport,
          scrollY: wordsListScrollY,
          maxScrollY: wordsListMaxScrollY,
          palette: p
        )
      }
    }

    // Inline Contextual Notes
    drawSectionFootnotes(in: ctx, settings: s, palette: p, dark: dark)
  }

  @discardableResult
  func onTouch(phase: TouchPhase, point: CGPoint) -> Bool {
    guard let host else { return false }
    relayoutIfNeeded()

    switch phase {
    case .began:
      guard point.y >= 0 && point.y <= height && point.x >= 0 && point.x <= max(1, currentWidth) else {
        return false
      }
      activeScroll = .none
      touchDownPoint = point
      scrollStartOffset = initialScrollOffset(at: point)
      pressed = findControl(at: point)
      dragging = pressed.map { isDraggable($0.kind) } ?? false
      if dragging, let c = pressed {
        drag(c, to: point)
      }
      host.settingsPanelNeedsRedraw()
      return true

    case .moved:
      let active = pressed != nil || dragging || activeScroll != .none
      guard active || (point.y >= 0 && point.y <= height) else { return false }

      if dragging, let c = pressed {
        drag(c, to: point)
        host.settingsPanelNeedsRedraw()
        return true
      }

      if handleScrollMove(to: point) {
        host.settingsPanelNeedsRedraw()
        return true
      }

      if let c = pressed, !hitControl(c, at: point) {
        pressed = nil
        host.settingsPanelNeedsRedraw()
      }
      return true

    case .ended:
      let hit = pressed
      let wasDrag = dragging
      let wasScroll = activeScroll != .none
      let hadInteraction = hit != nil || wasDrag || wasScroll
      pressed = nil
      dragging = false
      activeScroll = .none

      if wasDrag {
        if let hit,
           hit.kind == .hslSlider || hit.kind == .gradOpacity
             || (hit.kind == .slider && hit.index == Self.sliderKeyOpacity)
        {
          host.currentSettings.persistCustomThemeIfNeeded()
          invalidateLayout()
        }
        host.settingsPanelNeedsRedraw()
        return true
      }
      if !wasScroll, let hit, hitControl(hit, at: point), isControlVisible(hit, settings: host.currentSettings) {
        activate(hit)
      }
      host.settingsPanelNeedsRedraw()
      return hadInteraction || (point.y >= 0 && point.y <= height)

    case .cancelled:
      let wasDrag = dragging
      let hit = pressed
      let hadInteraction = hit != nil || wasDrag || activeScroll != .none
      cancelTouch()
      if wasDrag, let hit,
         hit.kind == .hslSlider || hit.kind == .gradOpacity
           || (hit.kind == .slider && hit.index == Self.sliderKeyOpacity)
      {
        host.currentSettings.persistCustomThemeIfNeeded()
        invalidateLayout()
      }
      host.settingsPanelNeedsRedraw()
      return hadInteraction
    }
  }

  // MARK: - Lifecycle Helpers

  private func cancelTouch() {
    pressed = nil
    dragging = false
    activeScroll = .none
  }

  private func invalidateTimers() {
    forgetTimer?.invalidate()
    forgetTimer = nil
    shareTimer?.invalidate()
    shareTimer = nil
    loadTimer?.invalidate()
    loadTimer = nil
    calibTimer?.invalidate()
    calibTimer = nil
  }

  private func invalidateLayout() {
    laidOutWidth = -1
  }

  private func showTab(_ nextIndex: Int) {
    let clamped = max(0, min(Self.tabNames.count - 1, nextIndex))
    if clamped == tab { return }
    let prevMode = previewMode
    let prevGlide = (tab == Self.tabTyping)
    if tab == Self.tabTyping {
      wordsExpanded = false
    }
    tab = clamped
    if tab == Self.tabColor {
      hslSynced = false
    }
    if tab == Self.tabTyping {
      wordsCacheDirty = true
    }
    invalidateLayout()
    syncHostPreview(previousMode: prevMode, previousGlide: prevGlide)
  }

  private func syncHostPreview(previousMode: SettingsPreviewMode?, previousGlide: Bool) {
    guard let host else { return }
    let nowGlide = (tab == Self.tabTyping)
    if previousMode == nil || previousGlide != nowGlide {
      host.settingsPanelShowGlideSample(nowGlide)
    }
    let nextMode = previewMode
    if previousMode == nil || previousMode != nextMode {
      host.settingsPanelDidChangePreviewMode(nextMode)
    }
  }

  private func syncHslFromSettings() {
    guard let host else { return }
    let argb = editedColorForDisplay(host.currentSettings, palette: host.currentPalette)
    let res = KeyboardColors.rgbToHsl(argb)
    hsl = (res.hueDeg, res.sat, res.light)
    hslSynced = true
  }

  // MARK: - Dynamic Layout

  private func refreshThemeCache(_ s: KeyboardSettings) {
    cachedSavedThemes = KeyboardSettings.loadSavedThemes()
    let savedCustom = KeyboardSettings.loadCustomThemeCode()
    if s.hasCustomThemeOverrides && s.findMatchingSavedThemeIndex(in: cachedSavedThemes) < 0 {
      cachedCustomCode = s.encodeThemeCode()
    } else {
      cachedCustomCode = savedCustom
    }
  }

  private func refreshWordsCacheIfNeeded() {
    guard let host else { return }
    let liveCount = host.learnedWordCount
    if wordsCacheDirty || liveCount != cachedLearnedWordCount {
      cachedLearnedWords = host.settingsPanelLearnedWords()
      cachedLearnedWordCount = liveCount
      wordsCacheDirty = false
    }
  }

  private func relayoutIfNeeded() {
    guard let host, currentWidth > 1 else { return }
    let cur = host.currentSettings
    let dark = host.isDarkMode
    let width = currentWidth

    var hasCustom = false
    var savedCount = 0
    if tab == Self.tabStyle && styleSub == Self.styleSubThemes {
      refreshThemeCache(cur)
      hasCustom = !cachedCustomCode.isEmpty
      savedCount = cachedSavedThemes.count
    }

    var gradCount = 0
    var gradType = GradientLayerType.none.rawValue
    var gradHasStop2 = false
    if (tab == Self.tabStyle && styleSub == Self.styleSubGradient) || tab == Self.tabColor {
      let layers = cur.gradientLayers(dark: dark)
      gradCount = BackgroundSpec.activeCount(layers)
      if gradCount > 0 {
        let compacted = BackgroundSpec.compactLayers(layers)
        gradLayer = max(0, min(gradCount - 1, gradLayer))
        let ag = compacted[gradLayer]
        if ag.isActive {
          gradType = ag.type.rawValue
          gradHasStop2 = ag.color2 != 0
        }
      } else {
        gradLayer = 0
        if gradStop >= 0 { gradStop = -1 }
      }
      if gradStop == 2 && !gradHasStop2 {
        gradStop = -1
      }
    }

    var wordsCount = cachedLearnedWords.count
    if tab == Self.tabTyping {
      refreshWordsCacheIfNeeded()
      wordsCount = cachedLearnedWords.count
    }

    let globeAvail = host.showGlobeSwitchAvailable

    let styleChanged = tab == Self.tabStyle && (
      styleSub != laidOutStyleSub
        || hasCustom != laidOutHasCustom
        || savedCount != laidOutSavedCount
        || gradCount != laidOutGradCount
        || gradLayer != laidOutGradLayer
        || gradType != laidOutGradType
        || gradHasStop2 != laidOutGradHasStop2
        || dark != laidOutDark
    )
    let layoutChanged = tab == Self.tabLayout && globeAvail != laidOutGlobeAvailable
    let colorChanged = tab == Self.tabColor && (
      colorMode != laidOutColorMode
        || colorTarget.rawValue != laidOutColorTarget
        || gradStop != laidOutGradStop
        || gradLayer != laidOutGradLayer
        || dark != laidOutDark
    )
    let typingChanged = tab == Self.tabTyping && (
      wordsExpanded != laidOutWordsExpanded || wordsCount != laidOutWordsCount
    )

    if width == laidOutWidth
      && tab == laidOutTab
      && fontScript == laidOutFontScript
      && !styleChanged
      && !layoutChanged
      && !colorChanged
      && !typingChanged
    {
      return
    }

    laidOutWidth = width
    laidOutTab = tab
    laidOutStyleSub = styleSub
    laidOutFontScript = fontScript
    laidOutColorMode = colorMode
    laidOutColorTarget = colorTarget.rawValue
    laidOutHasCustom = hasCustom
    laidOutSavedCount = savedCount
    laidOutGradCount = gradCount
    laidOutGradLayer = gradLayer
    laidOutGradType = gradType
    laidOutGradHasStop2 = gradHasStop2
    laidOutGradStop = gradStop
    laidOutGlobeAvailable = globeAvail
    laidOutWordsExpanded = wordsExpanded
    laidOutWordsCount = wordsCount
    laidOutDark = dark

    controls.removeAll(keepingCapacity: true)
    customRowViewport = .zero
    customRowMaxScrollX = 0
    gradPresetViewport = .zero
    gradPresetMaxScrollX = 0
    wordsStripViewport = .zero
    wordsStripMaxScrollX = 0
    wordsListViewport = .zero
    wordsListMaxScrollY = 0

    let pad: CGFloat = 8
    let topPadX: CGFloat = 6
    let gap: CGFloat = 5
    let topGap: CGFloat = 2.5
    let tabH: CGFloat = 34
    let top: CGFloat = 6
    let inner = max(120, width - 2 * pad)

    // Header bar: 5 tabs + reserved-slot Undo, Redo, circular Reset + Done.
    let doneW = max(40, min(48, width * 0.125))
    let iconW = max(21, min(26, width * 0.066))
    var rightEdge = width - topPadX
    controls.append(Control(kind: .done, index: 0, box: CGRect(x: rightEdge - doneW, y: top, width: doneW, height: tabH)))
    rightEdge -= doneW + topGap
    controls.append(Control(kind: .resetAll, index: 0, box: CGRect(x: rightEdge - iconW, y: top, width: iconW, height: tabH)))
    rightEdge -= iconW + topGap
    controls.append(Control(kind: .redo, index: 0, box: CGRect(x: rightEdge - iconW, y: top, width: iconW, height: tabH)))
    rightEdge -= iconW + topGap
    controls.append(Control(kind: .undo, index: 0, box: CGRect(x: rightEdge - iconW, y: top, width: iconW, height: tabH)))

    let tabsRight = rightEdge - iconW - 4
    let tabsCount = Self.tabNames.count
    let tabsAvail = max(60, tabsRight - topPadX - CGFloat(tabsCount - 1) * topGap)
    var tabX = topPadX
    for i in 0..<tabsCount {
      let w = tabsAvail * Self.tabWeights[i]
      controls.append(Control(kind: .tab, index: i, box: CGRect(x: tabX, y: top, width: w, height: tabH)))
      tabX += w + topGap
    }

    let bodyTop = top + tabH + 4 // 44pt

    switch tab {
    case Self.tabStyle:
      layoutStyleTab(
        pad: pad,
        inner: inner,
        bodyTop: bodyTop,
        gap: gap,
        hasCustom: hasCustom,
        savedCount: savedCount,
        gradCount: gradCount,
        gradType: gradType,
        gradHasStop2: gradHasStop2
      )
    case Self.tabLayout:
      layoutLayoutTab(pad: pad, inner: inner, bodyTop: bodyTop, gap: gap, globeAvailable: globeAvail)
    case Self.tabColor:
      layoutColorTab(pad: pad, inner: inner, bodyTop: bodyTop, settings: cur)
    case Self.tabFont:
      layoutFontTab(pad: pad, inner: inner, bodyTop: bodyTop, gap: gap)
    default:
      layoutTypingTab(pad: pad, inner: inner, bodyTop: bodyTop, gap: gap, settings: cur)
    }
  }

  private func layoutStyleTab(
    pad: CGFloat,
    inner: CGFloat,
    bodyTop: CGFloat,
    gap: CGFloat,
    hasCustom: Bool,
    savedCount: Int,
    gradCount: Int,
    gradType: Int,
    gradHasStop2: Bool
  ) {
    // Top sub-strip: [ Themes ] [ Gradient ] [ Shadow ]  ...  [ Share code ] [ Load code ]
    let subH: CGFloat = 22
    let subGap: CGFloat = 3
    let subWeights: [CGFloat] = [0.185, 0.20, 0.18, 0.225, 0.21]
    let subAvail = inner - 4 * subGap - 4
    var sx = pad
    for i in 0..<Self.styleSubNames.count {
      let w = subAvail * subWeights[i]
      controls.append(Control(kind: .styleSub, index: i, box: CGRect(x: sx, y: bodyTop, width: w, height: subH)))
      sx += w + subGap
    }
    sx += 4
    let shareW = subAvail * subWeights[3]
    controls.append(Control(kind: .shareCode, index: 0, box: CGRect(x: sx, y: bodyTop, width: shareW, height: subH)))
    sx += shareW + subGap
    controls.append(Control(kind: .loadCode, index: 0, box: CGRect(x: sx, y: bodyTop, width: pad + inner - sx, height: subH)))

    let contentTop = bodyTop + subH + 4 // 70pt

    switch styleSub {
    case Self.styleSubThemes:
      let hasCustomRow = hasCustom || savedCount > 0
      let tH: CGFloat = hasCustomRow ? 21 : 25
      let tGap: CGFloat = hasCustomRow ? 2.5 : 3
      let sGap: CGFloat = hasCustomRow ? 3 : 4
      let capH: CGFloat = hasCustomRow ? 23 : 26
      let botH: CGFloat = hasCustomRow ? 23 : 26
      let opH: CGFloat = hasCustomRow ? 20 : 22

      addIndexedRow(
        kind: .theme,
        indices: Self.themeRow0.map { $0.rawValue },
        left: pad,
        top: contentTop,
        width: inner,
        h: tH,
        gap: sGap
      )
      let y1 = contentTop + tH + tGap
      addIndexedRow(
        kind: .theme,
        indices: Self.themeRow1.map { $0.rawValue },
        left: pad,
        top: y1,
        width: inner,
        h: tH,
        gap: sGap
      )
      let y2 = y1 + tH + tGap
      addIndexedRow(
        kind: .theme,
        indices: Self.themeRow2.map { $0.rawValue },
        left: pad,
        top: y2,
        width: inner,
        h: tH,
        gap: sGap
      )

      var nextY = y2 + tH + sGap
      if hasCustomRow {
        let cH: CGFloat = 21
        customRowViewport = CGRect(x: pad, y: nextY, width: inner, height: cH)
        let totalChips = (hasCustom ? 1 : 0) + savedCount
        if totalChips > 0 {
          let chipW: CGFloat = totalChips <= 4
            ? min(112, (inner - CGFloat(totalChips - 1) * sGap) / CGFloat(totalChips))
            : max(76, (inner - 3 * sGap) / 4)
          var cx = pad
          if hasCustom {
            controls.append(Control(kind: .customTheme, index: 0, box: CGRect(x: cx, y: nextY, width: chipW, height: cH)))
            cx += chipW + sGap
          }
          for i in 0..<savedCount {
            controls.append(Control(kind: .savedTheme, index: i, box: CGRect(x: cx, y: nextY, width: chipW, height: cH)))
            cx += chipW + sGap
          }
          let contentW = cx - sGap - pad
          customRowMaxScrollX = max(0, contentW - inner)
          customRowScrollX = max(0, min(customRowMaxScrollX, customRowScrollX))
        }
        nextY += cH + sGap
      }

      // Labeled keycap shapes: Round, Square, Tall, Bare
      addRow(kind: .cap, count: KeyboardSettings.Keycap.allCases.count, left: pad, top: nextY, width: inner, h: capH, gap: gap)
      nextY += capH + sGap

      // Appearance (System / Light / Dark) + Bold toggle
      let appWeights: [CGFloat] = [0.28, 0.24, 0.24, 0.24]
      let appAvail = inner - 3 * gap
      var ax = pad
      for i in 0..<KeyboardSettings.Appearance.allCases.count {
        let w = appAvail * appWeights[i]
        controls.append(Control(kind: .appearance, index: i, box: CGRect(x: ax, y: nextY, width: w, height: botH)))
        ax += w + gap
      }
      controls.append(Control(kind: .boldToggle, index: 0, box: CGRect(x: ax, y: nextY, width: pad + inner - ax, height: botH)))
      nextY += botH + (hasCustomRow ? 2.5 : 3)

      // Key opacity slider (20%..100%) with reserved-slot circular reset
      addSliderRow(
        sliderIndex: Self.sliderKeyOpacity,
        pad: pad,
        inner: inner,
        y: nextY,
        h: opH,
        labelW: min(80, inner * 0.24),
        valueW: 36,
        resetW: 28
      )

    case Self.styleSubGradient:
      let gRowH: CGFloat = 26
      let gGap: CGFloat = 6
      // Row 0: Horizontal preset strip (Off + 10 curated light/dark presets)
      gradPresetViewport = CGRect(x: pad, y: contentTop, width: inner, height: gRowH)
      var px = pad
      let offW: CGFloat = 40
      controls.append(Control(kind: .gradPreset, index: -1, box: CGRect(x: px, y: contentTop, width: offW, height: gRowH)))
      px += offW + 4
      let chipW: CGFloat = 60
      for i in 0..<BackgroundSpec.presetCount {
        controls.append(Control(kind: .gradPreset, index: i, box: CGRect(x: px, y: contentTop, width: chipW, height: gRowH)))
        px += chipW + 4
      }
      let contentW = px - 4 - pad
      gradPresetMaxScrollX = max(0, contentW - inner)
      gradPresetScrollX = max(0, min(gradPresetMaxScrollX, gradPresetScrollX))

      let r1y = contentTop + gRowH + gGap
      if gradCount == 0 {
        controls.append(Control(kind: .gradAdd, index: 0, box: CGRect(x: pad, y: r1y, width: min(160, inner), height: gRowH)))
      } else {
        // Row 1: Layers (1..3, +, x), Linear/Radial, Stops (1, 2, [3], +/-), Fade
        let smGap: CGFloat = 3
        let grpGap: CGFloat = 6
        let btnW: CGFloat = min(25, max(20, inner * 0.068))
        var gx = pad
        for i in 0..<gradCount {
          controls.append(Control(kind: .gradLayer, index: i, box: CGRect(x: gx, y: r1y, width: btnW, height: gRowH)))
          gx += btnW + smGap
        }
        if gradCount < BackgroundSpec.maxGradientLayers {
          controls.append(Control(kind: .gradAdd, index: 0, box: CGRect(x: gx, y: r1y, width: btnW, height: gRowH)))
          gx += btnW + smGap
        }
        controls.append(Control(kind: .gradDelete, index: 0, box: CGRect(x: gx, y: r1y, width: btnW, height: gRowH)))
        gx += btnW + grpGap

        let typeW: CGFloat = min(54, max(44, inner * 0.145))
        controls.append(Control(kind: .gradType, index: 0, box: CGRect(x: gx, y: r1y, width: typeW, height: gRowH)))
        gx += typeW + grpGap

        let stopCount = gradHasStop2 ? 3 : 2
        let stopW: CGFloat = min(24, max(19, inner * 0.065))
        for i in 0..<stopCount {
          controls.append(Control(kind: .gradStop, index: i, box: CGRect(x: gx, y: r1y, width: stopW, height: gRowH)))
          gx += stopW + smGap
        }
        let togW: CGFloat = min(22, max(18, inner * 0.06))
        controls.append(Control(kind: .gradStopToggle, index: 0, box: CGRect(x: gx, y: r1y, width: togW, height: gRowH)))
        gx += togW + grpGap

        let fadeW = max(24, pad + inner - gx)
        controls.append(Control(kind: .gradFade, index: 0, box: CGRect(x: gx, y: r1y, width: fadeW, height: gRowH)))

        // Row 2: Direction arrows / Radial anchors + Layer opacity slider
        let r2y = r1y + gRowH + gGap
        let dirCount = gradType == GradientLayerType.radial.rawValue
          ? GradientLayer.dirCount
          : ShadowDirection.count
        let dirW = min(20, (inner * 0.50) / CGFloat(dirCount))
        for i in 0..<dirCount {
          let dl = pad + CGFloat(i) * dirW
          controls.append(Control(kind: .gradDir, index: i, box: CGRect(x: dl, y: r2y, width: dirW, height: gRowH)))
        }
        let opLeft = pad + CGFloat(dirCount) * dirW + 8
        let opSlider = Control(
          kind: .gradOpacity,
          index: 0,
          box: CGRect(x: opLeft, y: r2y, width: max(40, pad + inner - opLeft), height: gRowH)
        )
        opSlider.labelLeft = opLeft
        opSlider.trackLeft = opLeft + 6
        opSlider.trackRight = max(opSlider.trackLeft + 16, pad + inner - 36)
        controls.append(opSlider)
      }

      // Row 3: Key opacity slider so user can immediately see gradients shine through keys
      let r3y = r1y + 2 * (gRowH + gGap)
      addSliderRow(
        sliderIndex: Self.sliderKeyOpacity,
        pad: pad,
        inner: inner,
        y: r3y,
        h: 26,
        labelW: min(82, inner * 0.24),
        valueW: 36,
        resetW: 28
      )

    default: // styleSubShadow
      let topY = contentTop + 4
      let padSize: CGFloat = 84
      let padRight = pad + inner - 4
      let padLeft = padRight - padSize
      let leftW = max(130, padLeft - pad - 12)
      let dGap: CGFloat = 6
      let dW = (leftW - dGap) / 2
      let dH: CGFloat = 39

      for (i, depth) in ShadowDepth.displayOrder.enumerated() {
        let col = i % 2
        let row = i / 2
        let dl = pad + CGFloat(col) * (dW + dGap)
        let dt = topY + CGFloat(row) * (dH + dGap)
        controls.append(Control(kind: .shadowDepth, index: depth.rawValue, box: CGRect(x: dl, y: dt, width: dW, height: dH)))
      }

      let cell = padSize / 3
      for i in 0..<9 {
        let dl = padLeft + CGFloat(i % 3) * cell
        let dt = topY + CGFloat(i / 3) * cell
        controls.append(Control(kind: .shadowDir, index: i, box: CGRect(x: dl, y: dt, width: cell, height: cell)))
      }

      let row2Y = topY + padSize + 10
      let row2H: CGFloat = 30
      let resetW: CGFloat = 104
      controls.append(
        Control(
          kind: .shadowColorJump,
          index: 0,
          box: CGRect(x: pad, y: row2Y, width: max(80, inner - resetW - gap), height: row2H)
        )
      )
      controls.append(
        Control(
          kind: .shadowReset,
          index: 0,
          box: CGRect(x: pad + inner - resetW, y: row2Y, width: resetW, height: row2H)
        )
      )
    }
  }

  private func layoutLayoutTab(
    pad: CGFloat,
    inner: CGFloat,
    bodyTop: CGFloat,
    gap: CGFloat,
    globeAvailable: Bool
  ) {
    let sRowH: CGFloat = 34
    let sGap: CGFloat = 4
    let ids = [Self.sliderKeyHeight, Self.sliderRowGap, Self.sliderBottomGap]
    let labelW = min(104, inner * 0.30)
    let valueW: CGFloat = 36
    let resetW: CGFloat = 32

    for (i, id) in ids.enumerated() {
      let sy = bodyTop + 2 + CGFloat(i) * (sRowH + sGap)
      addSliderRow(
        sliderIndex: id,
        pad: pad,
        inner: inner,
        y: sy,
        h: sRowH,
        labelW: labelW,
        valueW: valueW,
        resetW: resetW
      )
    }

    // Grouped switches Row 0: Suggest bar, Number row, Globe (when available)
    let sw0Y = bodyTop + 2 + 3 * (sRowH + sGap) + 2
    let swH: CGFloat = 32
    if globeAvailable {
      let avail = inner - 2 * gap
      let wSug = avail * 0.37
      let wNum = avail * 0.35
      var x = pad
      controls.append(Control(kind: .suggestBar, index: 0, box: CGRect(x: x, y: sw0Y, width: wSug, height: swH)))
      x += wSug + gap
      controls.append(Control(kind: .numberRow, index: 0, box: CGRect(x: x, y: sw0Y, width: wNum, height: swH)))
      x += wNum + gap
      controls.append(Control(kind: .globeKey, index: 0, box: CGRect(x: x, y: sw0Y, width: pad + inner - x, height: swH)))
    } else {
      let w2 = (inner - gap) / 2
      controls.append(Control(kind: .suggestBar, index: 0, box: CGRect(x: pad, y: sw0Y, width: w2, height: swH)))
      controls.append(Control(kind: .numberRow, index: 0, box: CGRect(x: pad + w2 + gap, y: sw0Y, width: inner - w2 - gap, height: swH)))
    }

    // Grouped switches Row 1: Haptics, Double-space ., Hold speed (Short/Med/Long)
    let sw1Y = sw0Y + swH + 5
    let avail1 = inner - 2 * gap
    let wHap = avail1 * 0.30
    let wDbl = avail1 * 0.39
    var x1 = pad
    controls.append(Control(kind: .haptic, index: 0, box: CGRect(x: x1, y: sw1Y, width: wHap, height: swH)))
    x1 += wHap + gap
    controls.append(Control(kind: .doubleSpace, index: 0, box: CGRect(x: x1, y: sw1Y, width: wDbl, height: swH)))
    x1 += wDbl + gap
    controls.append(Control(kind: .longPress, index: 0, box: CGRect(x: x1, y: sw1Y, width: pad + inner - x1, height: swH)))
  }

  private func layoutColorTab(
    pad: CGFloat,
    inner: CGFloat,
    bodyTop: CGFloat,
    settings s: KeyboardSettings
  ) {
    let cGap: CGFloat = 3
    let tRowH: CGFloat = 27
    let cy0 = bodyTop + 2
    addIndexedRow(
      kind: .target,
      indices: Self.colorRow0.map { $0.rawValue },
      left: pad,
      top: cy0,
      width: inner,
      h: tRowH,
      gap: cGap
    )

    let cy1 = cy0 + tRowH + cGap
    let resetW: CGFloat = 28
    addIndexedRow(
      kind: .target,
      indices: Self.colorRow1.map { $0.rawValue },
      left: pad,
      top: cy1,
      width: inner - resetW - cGap,
      h: tRowH,
      gap: cGap
    )
    controls.append(
      Control(kind: .targetReset, index: 0, box: CGRect(x: pad + inner - resetW, y: cy1, width: resetW, height: tRowH))
    )

    // Mode toggle strip: Swatches | HSL | [contextual link] ... [#RRGGBB]
    let my = cy1 + tRowH + 5
    let mH: CGFloat = 23
    let hexW: CGFloat = 68
    let swW: CGFloat = min(68, inner * 0.21)
    let hslW: CGFloat = min(50, inner * 0.15)
    var mx = pad
    controls.append(Control(kind: .colorMode, index: Self.colorModeSwatches, box: CGRect(x: mx, y: my, width: swW, height: mH)))
    mx += swW + cGap
    controls.append(Control(kind: .colorMode, index: Self.colorModeHsl, box: CGRect(x: mx, y: my, width: hslW, height: mH)))
    mx += hslW + cGap

    if hasColorContextJump(settings: s) {
      let jumpW: CGFloat = min(74, max(54, pad + inner - hexW - cGap - mx))
      if jumpW >= 46 {
        controls.append(Control(kind: .colorContextJump, index: 0, box: CGRect(x: mx, y: my, width: jumpW, height: mH)))
      }
    }
    controls.append(Control(kind: .hexBadge, index: 0, box: CGRect(x: pad + inner - hexW, y: my, width: hexW, height: mH)))

    let py = my + mH + 6
    if colorMode == Self.colorModeHsl {
      let sH: CGFloat = 27
      let sGap: CGFloat = 5
      for i in 0..<3 {
        let sy = py + CGFloat(i) * (sH + sGap)
        let sl = Control(kind: .hslSlider, index: i, box: CGRect(x: pad, y: sy, width: inner, height: sH))
        sl.labelLeft = pad + 2
        sl.trackLeft = pad + 24
        sl.trackRight = max(sl.trackLeft + 24, pad + inner - 42)
        controls.append(sl)
      }
    } else {
      addRow(kind: .family, count: KeyboardColors.families, left: pad, top: py + 2, width: inner, h: 38, gap: 2)
      addRow(kind: .tone, count: KeyboardColors.tones, left: pad, top: py + 45, width: inner, h: 43, gap: 2)
    }
  }

  private func layoutFontTab(pad: CGFloat, inner: CGFloat, bodyTop: CGFloat, gap: CGFloat) {
    let segH: CGFloat = 28
    let segW = (inner - gap) / 2
    let y0 = bodyTop + 2
    controls.append(Control(kind: .fontScript, index: Self.fontScriptMl, box: CGRect(x: pad, y: y0, width: segW, height: segH)))
    controls.append(Control(kind: .fontScript, index: Self.fontScriptEn, box: CGRect(x: pad + segW + gap, y: y0, width: inner - segW - gap, height: segH)))

    let labelW: CGFloat = 38
    let valueW: CGFloat = 42
    let resetW: CGFloat = 32

    if fontScript == Self.fontScriptMl {
      let fRowH: CGFloat = 33
      let fGap: CGFloat = 4
      let fy0 = y0 + segH + 5
      let fy1 = fy0 + fRowH + fGap
      let fy2 = fy1 + fRowH + fGap
      let sy = fy2 + fRowH + 5

      // Row 0: 3 Sulekha historical & current variants
      let row0: [KeyboardSettings.MlFont] = [.sulekha, .sulekha2022, .sulekha1971]
      addIndexedRow(kind: .mlFont, indices: row0.map { $0.rawValue }, left: pad, top: fy0, width: inner, h: fRowH, gap: gap)

      // Row 1: 4 compact-name Malayalam fonts
      let row1: [KeyboardSettings.MlFont] = [.bailey, .ritEzhuthu, .nupuram, .anek]
      addIndexedRow(kind: .mlFont, indices: row1.map { $0.rawValue }, left: pad, top: fy1, width: inner, h: fRowH, gap: gap)

      // Row 2: 3 wider-name Malayalam fonts with proportional widths
      let row2: [KeyboardSettings.MlFont] = [.gayathri, .notoSansMalayalam, .notoSerifMalayalam]
      let w2: [CGFloat] = [0.26, 0.37, 0.37]
      let avail2 = inner - 2 * gap
      var x2 = pad
      for i in 0..<row2.count {
        let r = i == row2.count - 1 ? pad + inner : x2 + avail2 * w2[i]
        controls.append(Control(kind: .mlFont, index: row2[i].rawValue, box: CGRect(x: x2, y: fy2, width: r - x2, height: fRowH)))
        x2 = r + gap
      }

      addSliderRow(
        sliderIndex: Self.sliderMlFontSize,
        pad: pad,
        inner: inner,
        y: sy,
        h: 33,
        labelW: labelW,
        valueW: valueW,
        resetW: resetW
      )
    } else {
      // 4 Latin fonts in a crisp 2x2 grid + English Size slider (80%..250%)
      let fy0 = y0 + segH + 10
      let fRowH: CGFloat = 44
      let fGap: CGFloat = 6
      let w2 = (inner - gap) / 2
      let latinFonts: [KeyboardSettings.LatinFont] = [.inconsolata, .georgia, .notoSans, .gelasio]
      for (i, f) in latinFonts.enumerated() {
        let col = i % 2
        let row = i / 2
        let x = pad + CGFloat(col) * (w2 + gap)
        let w = col == 1 ? (pad + inner - x) : w2
        let y = fy0 + CGFloat(row) * (fRowH + fGap)
        controls.append(Control(kind: .latinFont, index: f.rawValue, box: CGRect(x: x, y: y, width: w, height: fRowH)))
      }

      let sy = fy0 + 2 * fRowH + fGap + 12
      addSliderRow(
        sliderIndex: Self.sliderLatinFontSize,
        pad: pad,
        inner: inner,
        y: sy,
        h: 36,
        labelW: labelW,
        valueW: valueW,
        resetW: resetW
      )
    }
  }

  private func layoutTypingTab(
    pad: CGFloat,
    inner: CGFloat,
    bodyTop: CGFloat,
    gap: CGFloat,
    settings s: KeyboardSettings
  ) {
    if wordsExpanded {
      let hdrY = bodyTop + 2
      let hdrH: CGFloat = 26
      let backW: CGFloat = 62
      let forgetW: CGFloat = 86
      controls.append(Control(kind: .wordsBack, index: 0, box: CGRect(x: pad, y: hdrY, width: backW, height: hdrH)))
      controls.append(Control(kind: .forgetAll, index: 0, box: CGRect(x: pad + inner - forgetW, y: hdrY, width: forgetW, height: hdrH)))

      let listTop = hdrY + hdrH + 6
      let listH = max(40, height - 6 - listTop)
      wordsListViewport = CGRect(x: pad, y: listTop, width: inner, height: listH)

      let chipPad: CGFloat = 6
      let chipH: CGFloat = 28
      let hGap: CGFloat = 6
      let vGap: CGFloat = 6
      let maxRowW = max(60, inner - 2 * chipPad - 8)
      var cx = pad + chipPad
      var cy = listTop + chipPad

      for (i, w) in cachedLearnedWords.enumerated() {
        let chipW = min(maxRowW, measureWordChipWidth(w, settings: s))
        if cx > pad + chipPad && (cx + chipW > pad + chipPad + maxRowW) {
          cx = pad + chipPad
          cy += chipH + vGap
        }
        controls.append(
          Control(
            kind: .wordChip,
            index: i,
            box: CGRect(x: cx, y: cy, width: chipW, height: chipH),
            textValue: w.text
          )
        )
        cx += chipW + hGap
      }
      let contentBottom = cachedLearnedWords.isEmpty ? listTop : (cy + chipH + chipPad)
      wordsListMaxScrollY = max(0, contentBottom - wordsListViewport.maxY)
      wordsListScrollY = max(0, min(wordsListMaxScrollY, wordsListScrollY))
      return
    }

    // Row 0: Spelling priority (Auto, Mozhi, Natural Malayalam)
    let y0 = bodyTop + 1
    let r0H: CGFloat = 26
    let labelW: CGFloat = min(62, inner * 0.18)
    let choices = inner - labelW - 2 * gap
    let shares: [CGFloat] = [0.22, 0.25, 0.53]
    var px = pad + labelW
    for i in 0..<shares.count {
      let end = i == shares.count - 1 ? pad + inner : px + choices * shares[i]
      controls.append(Control(kind: .priority, index: i, box: CGRect(x: px, y: y0, width: end - px, height: r0H)))
      px = end + gap
    }

    // Inline gating note sits between y = 73 .. 88 (drawn in drawSectionFootnotes)

    // Row 1: Glide size slider + reserved-slot reset + right-aligned Auto place (reserved slot)
    let r1Y = y0 + r0H + 19 // 90pt
    let r1H: CGFloat = 28
    let autoW: CGFloat = min(84, inner * 0.24)
    let sliderAreaW = inner - autoW - gap
    let gLabelW: CGFloat = 38
    let gValW: CGFloat = 36
    let gResetW: CGFloat = 26
    let gSlider = Control(
      kind: .slider,
      index: Self.sliderGlideSize,
      box: CGRect(x: pad + gLabelW, y: r1Y, width: max(40, sliderAreaW - gLabelW - gResetW), height: r1H)
    )
    gSlider.labelLeft = pad + 2
    gSlider.trackLeft = pad + gLabelW + 8
    gSlider.trackRight = max(gSlider.trackLeft + 18, pad + sliderAreaW - gResetW - gValW - 8)
    controls.append(gSlider)
    controls.append(
      Control(
        kind: .sliderReset,
        index: Self.sliderGlideSize,
        box: CGRect(x: pad + sliderAreaW - gResetW, y: r1Y, width: gResetW, height: r1H)
      )
    )
    controls.append(
      Control(
        kind: .glideAuto,
        index: 0,
        box: CGRect(x: pad + inner - autoW, y: r1Y, width: autoW, height: r1H)
      )
    )

    // Row 2: Auto-accept glide | Show tips | Learn my words
    let r2Y = r1Y + r1H + 4
    let r2H: CGFloat = 28
    let avail2 = inner - 2 * gap
    let wAuto = avail2 * 0.37
    let wTips = avail2 * 0.28
    var x2 = pad
    controls.append(Control(kind: .autoAccept, index: 0, box: CGRect(x: x2, y: r2Y, width: wAuto, height: r2H)))
    x2 += wAuto + gap
    controls.append(Control(kind: .showTips, index: 0, box: CGRect(x: x2, y: r2Y, width: wTips, height: r2H)))
    x2 += wTips + gap
    controls.append(Control(kind: .learnWords, index: 0, box: CGRect(x: x2, y: r2Y, width: pad + inner - x2, height: r2H)))

    // Row 3: My words (N) | Reset calibration | Forget all (2-tap confirm, reserved slot)
    let r3Y = r2Y + r2H + 4
    let r3H: CGFloat = 27
    let avail3 = inner - 2 * gap
    let wWords = avail3 * 0.34
    let wCalib = avail3 * 0.37
    var x3 = pad
    controls.append(Control(kind: .wordsToggle, index: 0, box: CGRect(x: x3, y: r3Y, width: wWords, height: r3H)))
    x3 += wWords + gap
    controls.append(Control(kind: .resetCalibration, index: 0, box: CGRect(x: x3, y: r3Y, width: wCalib, height: r3H)))
    x3 += wCalib + gap
    controls.append(Control(kind: .forgetAll, index: 0, box: CGRect(x: x3, y: r3Y, width: pad + inner - x3, height: r3H)))

    // Row 4: Inline horizontally scrollable My words chip strip
    let r4Y = r3Y + r3H + 5
    let r4H = max(34, height - 6 - r4Y)
    wordsStripViewport = CGRect(x: pad, y: r4Y, width: inner, height: r4H)
    let chipH: CGFloat = min(28, r4H - 10)
    let chipY = r4Y + (r4H - chipH) * 0.5
    var cx = pad + 6
    let chipGap: CGFloat = 5
    for (i, w) in cachedLearnedWords.enumerated() {
      let chipW = min(inner - 24, measureWordChipWidth(w, settings: s))
      controls.append(
        Control(
          kind: .wordChip,
          index: i,
          box: CGRect(x: cx, y: chipY, width: chipW, height: chipH),
          textValue: w.text
        )
      )
      cx += chipW + chipGap
    }
    let stripContentW = cachedLearnedWords.isEmpty ? 0 : (cx - chipGap + 6 - pad)
    wordsStripMaxScrollX = max(0, stripContentW - inner)
    wordsStripScrollX = max(0, min(wordsStripMaxScrollX, wordsStripScrollX))
  }

  private func addSliderRow(
    sliderIndex: Int,
    pad: CGFloat,
    inner: CGFloat,
    y: CGFloat,
    h: CGFloat,
    labelW: CGFloat,
    valueW: CGFloat,
    resetW: CGFloat
  ) {
    let slider = Control(
      kind: .slider,
      index: sliderIndex,
      box: CGRect(x: pad + labelW, y: y, width: max(40, inner - labelW - resetW), height: h)
    )
    slider.labelLeft = pad + 4
    slider.trackLeft = pad + labelW + 10
    slider.trackRight = max(slider.trackLeft + 20, pad + inner - resetW - valueW - 8)
    controls.append(slider)
    controls.append(
      Control(
        kind: .sliderReset,
        index: sliderIndex,
        box: CGRect(x: pad + inner - resetW, y: y, width: resetW, height: h)
      )
    )
  }

  private func addRow(
    kind: ControlKind,
    count: Int,
    left: CGFloat,
    top: CGFloat,
    width: CGFloat,
    h: CGFloat,
    gap: CGFloat
  ) {
    guard count > 0 else { return }
    let w = (width - CGFloat(count - 1) * gap) / CGFloat(count)
    for i in 0..<count {
      let l = left + CGFloat(i) * (w + gap)
      let r = i == count - 1 ? left + width : l + w
      controls.append(Control(kind: kind, index: i, box: CGRect(x: l, y: top, width: r - l, height: h)))
    }
  }

  private func addIndexedRow(
    kind: ControlKind,
    indices: [Int],
    left: CGFloat,
    top: CGFloat,
    width: CGFloat,
    h: CGFloat,
    gap: CGFloat
  ) {
    guard !indices.isEmpty else { return }
    let w = (width - CGFloat(indices.count - 1) * gap) / CGFloat(indices.count)
    for i in 0..<indices.count {
      let l = left + CGFloat(i) * (w + gap)
      let r = i == indices.count - 1 ? left + width : l + w
      controls.append(Control(kind: kind, index: indices[i], box: CGRect(x: l, y: top, width: r - l, height: h)))
    }
  }

  private func measureWordChipWidth(_ word: PersonalStore.LearnedWord, settings s: KeyboardSettings) -> CGFloat {
    let font = word.isEnglish ? s.latinUIFont(size: 12, strong: false) : s.mlUIFont(size: 12.5, strong: false)
    let w = (word.text as NSString).size(withAttributes: [.font: font]).width
    return max(52, ceil(w) + 28)
  }

  // MARK: - Visibility & Reserved-Slot Rules

  private func isControlVisible(_ c: Control, settings s: KeyboardSettings) -> Bool {
    guard let host else { return false }
    switch c.kind {
    case .undo:
      return host.canUndoSettings
    case .redo:
      return host.canRedoSettings
    case .resetAll:
      return !s.isDefault
    case .sliderReset:
      return !isSliderDefault(s, slider: c.index)
    case .targetReset:
      return isTargetCustomized(s, dark: host.isDarkMode)
    case .shadowReset:
      return s.shadowDepth != .subtle
        || s.shadowDir != ShadowDirection.south
        || s.colorSlot(.shadow, dark: host.isDarkMode) != 0
    case .glideAuto:
      return s.glidePlaced
    case .forgetAll:
      return host.learnedWordCount > 0
    default:
      return true
    }
  }

  private func isScrolledControl(_ kind: ControlKind) -> Bool {
    kind == .customTheme || kind == .savedTheme || kind == .gradPreset || kind == .wordChip
  }

  private func isDraggable(_ kind: ControlKind) -> Bool {
    kind == .slider || kind == .hslSlider || kind == .gradOpacity
  }

  private func hasColorContextJump(settings s: KeyboardSettings) -> Bool {
    if isEditingGradientStop(s) { return true }
    return colorTarget == .back || colorTarget == .shadow
  }

  // MARK: - Drawing Controls

  private func drawControl(
    _ c: Control,
    in ctx: CGContext,
    settings s: KeyboardSettings,
    palette p: KeyboardSettings.UIPalette,
    dark: Bool,
    down: Bool,
    latin: UIFont,
    latinStrong: UIFont,
    shadowPadBgDrawn: inout Bool
  ) {
    switch c.kind {
    case .tab:
      let chosen = (c.index == tab)
      if chosen {
        drawPill(c.box, color: p.accentBg, radius: 17)
      } else if down {
        drawPill(c.box, color: p.keyPressed, radius: 17)
      }
      drawFittedText(
        Self.tabNames[c.index],
        cx: c.box.midX,
        cy: c.box.midY,
        size: 13,
        maxWidth: max(12, c.box.width - 4),
        color: chosen ? p.accentInk : p.trayInk,
        font: { s.latinUIFont(size: $0, strong: chosen) }
      )

    case .undo:
      drawHistoryButton(in: ctx, box: c.box, isUndo: true, down: down, palette: p)

    case .redo:
      drawHistoryButton(in: ctx, box: c.box, isUndo: false, down: down, palette: p)

    case .resetAll:
      KeyIconPainter.drawResetArrow(
        in: ctx,
        center: CGPoint(x: c.box.midX, y: c.box.midY),
        radius: 6.8,
        color: p.trayInk,
        pressedFill: down ? p.keyPressed : nil
      )

    case .done:
      drawPill(c.box, color: down ? p.keyPressed : p.actionBg, radius: 17)
      drawFittedText(
        "Done",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12.5,
        maxWidth: max(12, c.box.width - 6),
        color: down ? p.ink : p.actionInk,
        font: { s.latinUIFont(size: $0, strong: true) }
      )

    case .styleSub:
      let chosen = (c.index == styleSub)
      let bg = chosen
        ? p.accentBg
        : (down ? p.keyPressed : KeyboardSettings.blend(p.tray, p.trayInk, t: 0.08))
      drawPill(c.box, color: bg, radius: c.box.height * 0.5)
      drawFittedText(
        Self.styleSubNames[c.index],
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11,
        maxWidth: max(12, c.box.width - 6),
        color: chosen ? p.accentInk : p.trayInk,
        font: { s.latinUIFont(size: $0, strong: chosen) }
      )

    case .shareCode:
      let active = shareFlash != nil
      let bg = active
        ? p.accentBg
        : (down ? p.keyPressed : KeyboardSettings.blend(p.tray, p.trayInk, t: 0.10))
      drawPill(c.box, color: bg, radius: c.box.height * 0.5)
      drawFittedText(
        shareFlash ?? "Share code",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 10.5,
        maxWidth: max(12, c.box.width - 6),
        color: active ? p.accentInk : p.trayInk,
        font: { s.latinUIFont(size: $0, strong: active) }
      )

    case .loadCode:
      let applied = loadFlash == "Applied!"
      let bg = applied
        ? p.accentBg
        : (down ? p.keyPressed : KeyboardSettings.blend(p.tray, p.trayInk, t: 0.10))
      drawPill(c.box, color: bg, radius: c.box.height * 0.5)
      drawFittedText(
        loadFlash ?? "Load code",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 10.5,
        maxWidth: max(12, c.box.width - 6),
        color: applied ? p.accentInk : p.trayInk,
        font: { s.latinUIFont(size: $0, strong: applied) }
      )

    case .theme:
      let theme = ThemeId(rawValue: c.index) ?? .ivory
      let chosen = !s.hasCustomThemeOverrides && s.theme == theme
      let sw = KeyboardSettings.palette(theme: theme, dark: dark)
      drawSwatchThemeChip(
        c.box,
        in: ctx,
        palette: p,
        name: theme.title,
        swatch: sw,
        chosen: chosen,
        down: down,
        settings: s
      )

    case .cap:
      drawCapChip(c, palette: p, settings: s, down: down)

    case .appearance:
      let mode = KeyboardSettings.Appearance(rawValue: c.index) ?? .system
      drawChip(c.box, palette: p, chosen: s.appearance == mode, down: down)
      drawFittedText(
        mode.title,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12,
        maxWidth: max(12, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .boldToggle:
      drawToggleChip(
        c.box,
        in: ctx,
        palette: p,
        on: s.bold,
        down: down,
        label: "Bold",
        font: { KeyboardSettings.latinUIFont(font: s.latinFont, size: $0, heavy: true) }
      )

    case .gradLayer:
      let chosen = (c.index == gradLayer)
      drawChip(c.box, palette: p, chosen: chosen, down: down)
      drawFittedText(
        "\(c.index + 1)",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(8, c.box.width - 4),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: chosen) }
      )

    case .gradAdd:
      drawChip(c.box, palette: p, chosen: false, down: down)
      let lbl = s.hasGradient(dark: dark) ? "+" : "+ Custom gradient"
      drawFittedText(
        lbl,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(10, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: true) }
      )

    case .gradDelete:
      drawChip(c.box, palette: p, chosen: false, down: down)
      drawFittedText(
        "×",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 13,
        maxWidth: max(8, c.box.width - 4),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .gradType:
      drawChip(c.box, palette: p, chosen: false, down: down)
      let ag = activeGradLayer(s, dark: dark)
      let lbl = ag?.type == .radial ? "Radial" : "Linear"
      drawFittedText(
        lbl,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11,
        maxWidth: max(10, c.box.width - 6),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .gradStop:
      let ag = activeGradLayer(s, dark: dark)
      let rawCol = ag?.stopColor(c.index) ?? 0
      let sc = rawCol != 0 ? rawCol : p.raw.tray
      let on = KeyboardColors.contrastInk(sc)
      let bg = down ? KeyboardColors.mix(sc, on, 0.16) : sc
      let r: CGFloat = 6
      KeyboardSettings.uiColor(bg).setFill()
      UIBezierPath(roundedRect: c.box, cornerRadius: r).fill()
      let border = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.6, dy: 0.6), cornerRadius: r)
      border.lineWidth = 1.1
      KeyboardSettings.uiColor(KeyboardColors.mix(sc, on, 0.45)).setStroke()
      border.stroke()
      drawFittedText(
        "\(c.index + 1)",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 10.5,
        maxWidth: max(8, c.box.width - 4),
        color: KeyboardSettings.uiColor(on),
        font: { s.latinUIFont(size: $0, strong: true) }
      )

    case .gradStopToggle:
      drawChip(c.box, palette: p, chosen: false, down: down)
      let ag = activeGradLayer(s, dark: dark)
      let lbl = (ag?.color2 ?? 0) != 0 ? "−" : "+"
      drawFittedText(
        lbl,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12,
        maxWidth: max(8, c.box.width - 4),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: true) }
      )

    case .gradFade:
      let ag = activeGradLayer(s, dark: dark)
      let on = ag?.fadeEdge ?? false
      drawChip(c.box, palette: p, chosen: on, down: down)
      drawFittedText(
        "Fade",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11,
        maxWidth: max(10, c.box.width - 6),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: on) }
      )

    case .gradDir:
      drawGradDirCell(c, in: ctx, palette: p, settings: s, dark: dark, down: down)

    case .gradOpacity:
      let ag = activeGradLayer(s, dark: dark)
      drawPercentSlider(
        c,
        in: ctx,
        palette: p,
        label: nil,
        percent: ag?.opacity ?? 100,
        down: down,
        settings: s
      )

    case .shadowDepth:
      let depth = ShadowDepth(rawValue: c.index) ?? .subtle
      let chosen = (s.shadowDepth == depth)
      drawChip(c.box, palette: p, chosen: chosen, down: down)
      drawFittedText(
        depth.title,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12.5,
        maxWidth: max(12, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: chosen) }
      )

    case .shadowDir:
      if !shadowPadBgDrawn {
        shadowPadBgDrawn = true
        let cell = c.box.width
        let padBox = CGRect(x: c.box.minX, y: c.box.minY, width: cell * 3, height: cell * 3)
        KeyboardSettings.blend(p.tray, p.trayInk, t: 0.08).setFill()
        UIBezierPath(roundedRect: padBox, cornerRadius: 11).fill()
        let border = UIBezierPath(roundedRect: padBox.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 11)
        border.lineWidth = 0.9
        KeyboardSettings.blend(p.tray, p.trayInk, t: 0.22).setStroke()
        border.stroke()
      }
      drawShadowDirDot(c, in: ctx, palette: p, settings: s, down: down)

    case .shadowColorJump:
      let sc = p.raw.keyShadow
      let on = KeyboardColors.contrastInk(sc)
      let bg = down ? KeyboardColors.mix(sc, on, 0.16) : sc
      drawChipColors(c.box, bg: KeyboardSettings.uiColor(bg), shadow: p.keyShadow, ring: nil)
      let border = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8)
      border.lineWidth = 0.9
      KeyboardSettings.uiColor(KeyboardColors.mix(bg, on, 0.30)).setStroke()
      border.stroke()
      drawFittedText(
        "Shadow color ›",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12,
        maxWidth: max(16, c.box.width - 12),
        color: KeyboardSettings.uiColor(on),
        font: { s.latinUIFont(size: $0, strong: true) }
      )

    case .shadowReset:
      drawChip(c.box, palette: p, chosen: false, down: down)
      drawFittedText(
        "Reset shadow",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(12, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .slider:
      drawSlider(c, in: ctx, palette: p, settings: s, latin: latin)

    case .sliderReset:
      KeyIconPainter.drawResetArrow(
        in: ctx,
        center: CGPoint(x: c.box.midX, y: c.box.midY),
        radius: 7.0,
        color: p.trayInk,
        pressedFill: down ? p.keyPressed : nil
      )

    case .suggestBar:
      drawToggleChip(c.box, in: ctx, palette: p, on: s.suggestionBar, down: down, label: "Suggest bar", font: { s.latinUIFont(size: $0, strong: false) })

    case .numberRow:
      drawToggleChip(c.box, in: ctx, palette: p, on: s.numberRow, down: down, label: "Number row", font: { s.latinUIFont(size: $0, strong: false) })

    case .globeKey:
      drawGlobeToggleChip(c.box, in: ctx, palette: p, on: s.showGlobe, down: down, settings: s)

    case .haptic:
      drawToggleChip(c.box, in: ctx, palette: p, on: s.hapticFeedback, down: down, label: "Haptics", font: { s.latinUIFont(size: $0, strong: false) })

    case .doubleSpace:
      drawToggleChip(c.box, in: ctx, palette: p, on: s.doubleSpacePeriod, down: down, label: "Double-space .", font: { s.latinUIFont(size: $0, strong: false) })

    case .longPress:
      drawChip(c.box, palette: p, chosen: false, down: down)
      let speed = s.longPressSpeed == .medium ? "Med" : s.longPressSpeed.title
      drawFittedText(
        "Hold: \(speed)",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12,
        maxWidth: max(12, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .target:
      let slot = ColorSlot(rawValue: c.index) ?? .keys
      drawColorTargetChip(
        c,
        in: ctx,
        slot: slot,
        palette: p,
        settings: s,
        dark: dark,
        chosen: slot == colorTarget,
        down: down,
        latin: latin,
        latinStrong: latinStrong
      )

    case .targetReset:
      KeyIconPainter.drawResetArrow(
        in: ctx,
        center: CGPoint(x: c.box.midX, y: c.box.midY),
        radius: 7.0,
        color: p.trayInk,
        pressedFill: down ? p.keyPressed : nil
      )

    case .colorMode:
      let chosen = (c.index == colorMode)
      let bg = chosen
        ? p.accentBg
        : (down ? p.keyPressed : KeyboardSettings.blend(p.tray, p.trayInk, t: 0.08))
      drawPill(c.box, color: bg, radius: c.box.height * 0.5)
      let label = c.index == Self.colorModeSwatches ? "Swatches" : "HSL"
      drawFittedText(
        label,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11,
        maxWidth: max(12, c.box.width - 8),
        color: chosen ? p.accentInk : p.trayInk,
        font: { s.latinUIFont(size: $0, strong: chosen) }
      )

    case .colorContextJump:
      let editingStop = isEditingGradientStop(s)
      let bg = down
        ? p.keyPressed
        : KeyboardSettings.blend(p.tray, p.trayInk, t: editingStop ? 0.16 : 0.09)
      let r = c.box.height * 0.5
      drawPill(c.box, color: bg, radius: r)
      if editingStop {
        let outline = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.6, dy: 0.6), cornerRadius: r)
        outline.lineWidth = 1.1
        p.accentBg.setStroke()
        outline.stroke()
      }
      let label: String
      if editingStop {
        label = "← G\(gradLayer + 1)"
      } else if colorTarget == .back {
        label = "Gradient ›"
      } else {
        label = "Shadow ›"
      }
      drawFittedText(
        label,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 10.5,
        maxWidth: max(12, c.box.width - 8),
        color: p.trayInk,
        font: { s.latinUIFont(size: $0, strong: editingStop) }
      )

    case .hexBadge:
      let curCol = editedColorForDisplay(s, palette: p)
      drawPill(c.box, color: KeyboardSettings.blend(p.tray, p.trayInk, t: 0.07), radius: c.box.height * 0.5)
      drawFittedText(
        KeyboardColors.formatHex(curCol),
        cx: c.box.midX,
        cy: c.box.midY,
        size: 10.5,
        maxWidth: max(12, c.box.width - 8),
        color: p.trayInk,
        font: { KeyboardSettings.latinUIFont(font: .inconsolata, size: $0, heavy: false) }
      )

    case .family:
      drawFamily(c, in: ctx, palette: p, settings: s, dark: dark)

    case .tone:
      drawTone(c, in: ctx, settings: s, dark: dark)

    case .hslSlider:
      drawHslSlider(c, in: ctx, palette: p, settings: s)

    case .fontScript:
      let chosen = (c.index == fontScript)
      drawChip(c.box, palette: p, chosen: chosen, down: down)
      if c.index == Self.fontScriptMl {
        drawFittedText(
          Self.fontScriptNames[c.index],
          cx: c.box.midX,
          cy: c.box.midY,
          size: 13.5 * s.mlFontScale(strong: false),
          maxWidth: max(12, c.box.width - 10),
          color: p.ink,
          font: { s.mlUIFont(size: $0, strong: false) },
          fakeBold: s.mlNeedsFakeBold(strong: false)
        )
      } else {
        drawFittedText(
          Self.fontScriptNames[c.index],
          cx: c.box.midX,
          cy: c.box.midY,
          size: 13.5 * s.latinFontScale(strong: false),
          maxWidth: max(12, c.box.width - 10),
          color: p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      }

    case .mlFont:
      if let f = KeyboardSettings.MlFont(rawValue: c.index) {
        drawChip(c.box, palette: p, chosen: s.mlFont == f, down: down)
        drawFittedText(
          f.title,
          cx: c.box.midX,
          cy: c.box.midY,
          size: 13.5 * f.opticalScale(heavy: s.bold),
          maxWidth: max(10, c.box.width - 8),
          color: p.ink,
          font: { KeyboardSettings.mlUIFont(font: f, size: $0, heavy: s.bold) },
          fakeBold: f.needsFakeBold(heavy: s.bold)
        )
      }

    case .latinFont:
      if let f = KeyboardSettings.LatinFont(rawValue: c.index) {
        drawChip(c.box, palette: p, chosen: s.latinFont == f, down: down)
        drawFittedText(
          f.title,
          cx: c.box.midX,
          cy: c.box.midY,
          size: 14 * f.opticalScale(heavy: s.bold),
          maxWidth: max(10, c.box.width - 10),
          color: p.ink,
          font: { KeyboardSettings.latinUIFont(font: f, size: $0, heavy: s.bold) }
        )
      }

    case .priority:
      if c.index == 0 {
        drawLeftAlignedText(
          "Spelling",
          left: 10,
          cy: c.box.midY,
          size: 12.5,
          maxWidth: max(16, c.box.minX - 14),
          color: p.trayInk,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      }
      let selected = (s.typingPriority.code == c.index)
      drawChip(c.box, palette: p, chosen: selected, down: down)
      drawFittedText(
        Self.priorityLabels[c.index],
        cx: c.box.midX,
        cy: c.box.midY,
        size: 12,
        maxWidth: max(10, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: selected) }
      )
      if selected {
        p.ink.setFill()
        UIBezierPath(
          roundedRect: CGRect(x: c.box.midX - 7, y: c.box.maxY - 4.5, width: 14, height: 2),
          cornerRadius: 1
        ).fill()
      }

    case .glideAuto:
      drawChip(c.box, palette: p, chosen: false, down: down)
      drawFittedText(
        "Auto place",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(10, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .autoAccept:
      drawToggleChip(
        c.box,
        in: ctx,
        palette: p,
        on: s.autoAcceptGlide,
        down: down,
        label: "Auto-accept glide",
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .showTips:
      drawToggleChip(
        c.box,
        in: ctx,
        palette: p,
        on: s.showTips,
        down: down,
        label: "Show tips",
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .learnWords:
      drawToggleChip(
        c.box,
        in: ctx,
        palette: p,
        on: s.learnWords,
        down: down,
        label: "Learn my words",
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .wordsToggle:
      let n = host?.learnedWordCount ?? 0
      drawChip(c.box, palette: p, chosen: false, down: down)
      let lbl = n > 0 ? "My words (\(n)) ›" : "My words (0)"
      drawFittedText(
        lbl,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(10, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )

    case .wordsBack:
      drawChip(c.box, palette: p, chosen: false, down: down)
      let arrowBox = CGRect(x: c.box.minX + 4, y: c.box.minY + 3, width: 18, height: c.box.height - 6)
      KeyIconPainter.drawBackArrow(in: ctx, box: arrowBox, color: p.ink)
      drawFittedText(
        "Back",
        cx: c.box.midX + 7,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(10, c.box.width - 24),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: true) }
      )

    case .resetCalibration:
      let flashed = calibFlash != nil
      drawChip(c.box, palette: p, chosen: flashed, down: down)
      drawFittedText(
        calibFlash ?? "Reset calibration",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(10, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: flashed) }
      )

    case .forgetAll:
      drawChip(c.box, palette: p, chosen: forgetArmed, down: down)
      drawFittedText(
        forgetArmed ? "Confirm forget?" : "Forget all",
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11.5,
        maxWidth: max(10, c.box.width - 8),
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: forgetArmed) }
      )

    case .customTheme, .savedTheme, .gradPreset, .wordChip:
      break
    }
  }

  private func drawSectionFootnotes(
    in ctx: CGContext,
    settings s: KeyboardSettings,
    palette p: KeyboardSettings.UIPalette,
    dark: Bool
  ) {
    _ = ctx
    if tab == Self.tabStyle && styleSub == Self.styleSubGradient {
      let note = s.hasGradient(dark: dark)
        ? "Tap a stop (1, 2, 3) to pick its color. Lower key opacity to show gradients."
        : "Pick a preset or add up to 3 stacked linear/radial layers."
      drawFittedText(
        note,
        cx: currentWidth * 0.5,
        cy: height - 16,
        size: 10.5,
        maxWidth: max(40, currentWidth - 20),
        color: p.trayMutedInk,
        font: { s.latinUIFont(size: $0, strong: false) }
      )
    } else if tab == Self.tabStyle && styleSub == Self.styleSubShadow {
      let note = "Tap a compass dot for shadow direction, or center for Off."
      drawFittedText(
        note,
        cx: currentWidth * 0.5,
        cy: height - 16,
        size: 10.5,
        maxWidth: max(40, currentWidth - 20),
        color: p.trayMutedInk,
        font: { s.latinUIFont(size: $0, strong: false) }
      )
    } else if tab == Self.tabTyping && !wordsExpanded {
      let note: String
      switch s.typingPriority {
      case .auto:
        if !s.suggestionBar && !s.autoAcceptGlide {
          note = "Auto: needs Suggest bar & Auto-accept to switch scripts automatically."
        } else if !s.suggestionBar {
          note = "Auto: adapts as you type (Suggest bar needed for Undo & auto-switch)."
        } else if !s.autoAcceptGlide {
          note = "Auto: balances Mozhi & Malayalam (Auto-accept needed for auto-switch)."
        } else {
          note = "Auto: adapts between Mozhi and natural Malayalam as you type."
        }
      case .mozhi:
        note = "Mozhi: prioritizes exact Mozhi transliteration rules on every word."
      case .natural:
        note = "Natural Malayalam: prioritizes everyday Malayalam spelling predictions."
      }
      drawFittedText(
        note,
        cx: currentWidth * 0.5,
        cy: 80.5,
        size: 10.5,
        maxWidth: max(40, currentWidth - 18),
        color: p.trayMutedInk,
        font: { s.latinUIFont(size: $0, strong: false) }
      )
    }
  }

  // MARK: - Primitive Drawing Helpers

  private func drawPill(_ box: CGRect, color: UIColor, radius: CGFloat) {
    color.setFill()
    UIBezierPath(roundedRect: box, cornerRadius: radius).fill()
  }

  private func drawChip(_ box: CGRect, palette p: KeyboardSettings.UIPalette, chosen: Bool, down: Bool) {
    let rawBg = down ? p.raw.keyPressed : p.raw.keyBg
    var ring: UIColor?
    if chosen {
      let c = KeyboardColors.contrast(
        KeyboardColors.luminance(rawBg),
        KeyboardColors.luminance(p.raw.accentBg)
      )
      ring = c < 2.2 ? KeyboardSettings.uiColor(KeyboardColors.contrastInk(rawBg)) : p.accentBg
    }
    drawChipColors(box, bg: down ? p.keyPressed : p.keyBg, shadow: p.keyShadow, ring: ring)
  }

  private func drawChipColors(_ box: CGRect, bg: UIColor, shadow: UIColor, ring: UIColor?) {
    let r: CGFloat = 8
    shadow.setFill()
    UIBezierPath(roundedRect: box.offsetBy(dx: 0, dy: 1), cornerRadius: r).fill()
    bg.setFill()
    UIBezierPath(roundedRect: box, cornerRadius: r).fill()
    if let ring {
      let h: CGFloat = 1.2
      let outline = UIBezierPath(roundedRect: box.insetBy(dx: h, dy: h), cornerRadius: max(1, r - h))
      outline.lineWidth = 2.4
      ring.setStroke()
      outline.stroke()
    }
  }

  private func drawHistoryButton(
    in ctx: CGContext,
    box: CGRect,
    isUndo: Bool,
    down: Bool,
    palette p: KeyboardSettings.UIPalette
  ) {
    let cx = box.midX
    let cy = box.midY
    ctx.saveGState()
    if down {
      let r: CGFloat = 13
      ctx.setFillColor(p.keyPressed.cgColor)
      ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }
    let dir: CGFloat = isUndo ? -1 : 1
    let w: CGFloat = 6.0
    let h: CGFloat = 3.5
    let tipX = cx + dir * w
    let tipY = cy - 1.6
    ctx.setStrokeColor(p.trayInk.cgColor)
    ctx.setLineWidth(1.75)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    ctx.beginPath()
    ctx.move(to: CGPoint(x: tipX, y: tipY))
    ctx.addLine(to: CGPoint(x: cx - dir * (w * 0.25), y: tipY))
    ctx.addQuadCurve(
      to: CGPoint(x: cx - dir * (w * 1.12), y: tipY + h),
      control: CGPoint(x: cx - dir * (w * 1.12), y: tipY)
    )
    ctx.addQuadCurve(
      to: CGPoint(x: cx - dir * (w * 0.1), y: tipY + 2 * h),
      control: CGPoint(x: cx - dir * (w * 1.12), y: tipY + 2 * h)
    )
    ctx.addLine(to: CGPoint(x: cx + dir * (w * 0.35), y: tipY + 2 * h))
    ctx.strokePath()

    let head: CGFloat = 3.1
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tipX - dir * head, y: tipY - head))
    ctx.addLine(to: CGPoint(x: tipX, y: tipY))
    ctx.addLine(to: CGPoint(x: tipX - dir * head, y: tipY + head))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawToggleChip(
    _ box: CGRect,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    on: Bool,
    down: Bool,
    label: String,
    font: (CGFloat) -> UIFont
  ) {
    let inkColor: UIColor
    if on {
      drawChipColors(box, bg: down ? p.keyPressed : p.keyBg, shadow: p.keyShadow, ring: p.accentBg)
      inkColor = p.ink
    } else {
      let mutedBgRaw = KeyboardColors.mix(p.raw.tray, p.raw.trayInk, 0.08)
      let mutedBg = down ? p.keyPressed : KeyboardSettings.uiColor(mutedBgRaw)
      let r: CGFloat = 8
      mutedBg.setFill()
      UIBezierPath(roundedRect: box, cornerRadius: r).fill()
      let border = UIBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r)
      border.lineWidth = 1
      KeyboardSettings.blend(p.tray, p.trayInk, t: 0.28).setStroke()
      border.stroke()
      inkColor = KeyboardSettings.uiColor(
        KeyboardColors.mutedContrastInk(fg: p.raw.trayInk, bg: mutedBgRaw, mixFrac: 0.18)
      )
    }

    if box.width >= 82 {
      let dotR: CGFloat = 3.2
      let dotX = box.minX + 11.5
      let dotRect = CGRect(x: dotX - dotR, y: box.midY - dotR, width: dotR * 2, height: dotR * 2)
      if on {
        ctx.setFillColor(p.accentBg.cgColor)
        ctx.fillEllipse(in: dotRect)
      } else {
        ctx.setStrokeColor(inkColor.cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokeEllipse(in: dotRect)
      }
      drawFittedText(
        label,
        cx: box.midX + 6,
        cy: box.midY,
        size: 12,
        maxWidth: max(10, box.width - 24),
        color: inkColor,
        font: font
      )
    } else {
      drawFittedText(
        label,
        cx: box.midX,
        cy: box.midY,
        size: 11.5,
        maxWidth: max(10, box.width - 8),
        color: inkColor,
        font: font
      )
    }
  }

  private func drawGlobeToggleChip(
    _ box: CGRect,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    on: Bool,
    down: Bool,
    settings s: KeyboardSettings
  ) {
    let inkColor: UIColor
    if on {
      drawChipColors(box, bg: down ? p.keyPressed : p.keyBg, shadow: p.keyShadow, ring: p.accentBg)
      inkColor = p.ink
    } else {
      let mutedBgRaw = KeyboardColors.mix(p.raw.tray, p.raw.trayInk, 0.08)
      let mutedBg = down ? p.keyPressed : KeyboardSettings.uiColor(mutedBgRaw)
      let r: CGFloat = 8
      mutedBg.setFill()
      UIBezierPath(roundedRect: box, cornerRadius: r).fill()
      let border = UIBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r)
      border.lineWidth = 1
      KeyboardSettings.blend(p.tray, p.trayInk, t: 0.28).setStroke()
      border.stroke()
      inkColor = KeyboardSettings.uiColor(
        KeyboardColors.mutedContrastInk(fg: p.raw.trayInk, bg: mutedBgRaw, mixFrac: 0.18)
      )
    }

    if box.width >= 66 {
      let iconBox = CGRect(x: box.minX + 8, y: box.midY - 9, width: 18, height: 18)
      KeyIconPainter.drawGlobe(in: ctx, box: iconBox, glyphBasis: 28, iconScale: 1.0, color: inkColor)
      drawFittedText(
        "Globe",
        cx: box.midX + 8,
        cy: box.midY,
        size: 12,
        maxWidth: max(12, box.width - 30),
        color: inkColor,
        font: { s.latinUIFont(size: $0, strong: false) }
      )
    } else {
      KeyIconPainter.drawGlobe(in: ctx, box: box, glyphBasis: 32, iconScale: 1.0, color: inkColor)
    }
  }

  private func drawSwatchThemeChip(
    _ box: CGRect,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    name: String,
    swatch sw: KeyboardSettings.UIPalette,
    chosen: Bool,
    down: Bool,
    settings s: KeyboardSettings
  ) {
    let chipBgRaw = down ? sw.raw.keyPressed : KeyboardColors.mix(sw.raw.keyBg, sw.raw.tray, 0.52)
    var ring: UIColor?
    if chosen {
      let c = KeyboardColors.contrast(
        KeyboardColors.luminance(chipBgRaw),
        KeyboardColors.luminance(p.raw.accentBg)
      )
      ring = c < 2.2 ? KeyboardSettings.uiColor(KeyboardColors.contrastInk(chipBgRaw)) : p.accentBg
    }
    drawChipColors(box, bg: KeyboardSettings.uiColor(chipBgRaw), shadow: sw.keyShadow, ring: ring)
    let dotR: CGFloat = 3.3
    ctx.setFillColor(sw.accentBg.cgColor)
    ctx.fillEllipse(in: CGRect(x: box.maxX - 9 - dotR, y: box.midY - dotR, width: dotR * 2, height: dotR * 2))
    drawFittedText(
      name,
      cx: box.midX - 5,
      cy: box.midY,
      size: 11.2,
      maxWidth: max(12, box.width - 22),
      color: KeyboardSettings.uiColor(KeyboardColors.contrastInk(chipBgRaw)),
      font: { s.latinUIFont(size: $0, strong: chosen) }
    )
  }

  private func drawEncodedThemeChip(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    dark: Bool,
    name: String,
    code: String,
    chosen: Bool,
    down: Bool,
    settings s: KeyboardSettings
  ) {
    if let decoded = KeyboardSettings.decodeConfigCode(code) {
      let sw = decoded.uiPalette(dark: dark)
      if decoded.hasGradient(dark: dark) {
        let r: CGFloat = 8
        sw.keyShadow.setFill()
        UIBezierPath(roundedRect: c.box.offsetBy(dx: 0, dy: 1), cornerRadius: r).fill()
        BackgroundRenderer.drawGradientRoundRect(
          in: ctx,
          rect: c.box,
          cornerRadius: r,
          baseColor: sw.tray,
          layers: decoded.gradientLayers(dark: dark)
        )
        let avg = decoded.estimateBackgroundColor(dark: dark, baseTray: sw.raw.tray)
        let on = KeyboardColors.contrastInk(avg)
        if down {
          KeyboardSettings.uiColor(on, alpha: 0.16).setFill()
          UIBezierPath(roundedRect: c.box, cornerRadius: r).fill()
        }
        if chosen {
          let contrast = KeyboardColors.contrast(
            KeyboardColors.luminance(avg),
            KeyboardColors.luminance(p.raw.accentBg)
          )
          let ring = contrast < 2.2 ? KeyboardSettings.uiColor(on) : p.accentBg
          let h: CGFloat = 1.2
          let outline = UIBezierPath(roundedRect: c.box.insetBy(dx: h, dy: h), cornerRadius: r - h)
          outline.lineWidth = 2.4
          ring.setStroke()
          outline.stroke()
        }
        let dotR: CGFloat = 3.3
        ctx.setFillColor(sw.accentBg.cgColor)
        ctx.fillEllipse(in: CGRect(x: c.box.maxX - 9 - dotR, y: c.box.midY - dotR, width: dotR * 2, height: dotR * 2))
        drawFittedText(
          name,
          cx: c.box.midX - 5,
          cy: c.box.midY,
          size: 11.2,
          maxWidth: max(12, c.box.width - 22),
          color: KeyboardSettings.uiColor(on),
          font: { s.latinUIFont(size: $0, strong: chosen) }
        )
        return
      }
      drawSwatchThemeChip(
        c.box,
        in: ctx,
        palette: p,
        name: name,
        swatch: sw,
        chosen: chosen,
        down: down,
        settings: s
      )
    } else {
      let fallback = KeyboardSettings.palette(theme: .laterite, dark: dark)
      drawSwatchThemeChip(
        c.box,
        in: ctx,
        palette: p,
        name: name,
        swatch: fallback,
        chosen: chosen,
        down: down,
        settings: s
      )
    }
  }

  private func drawCapChip(
    _ c: Control,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings,
    down: Bool
  ) {
    let cap = KeyboardSettings.Keycap(rawValue: c.index) ?? .rect
    drawChip(c.box, palette: p, chosen: s.keycap == cap, down: down)
    let cy = c.box.midY
    let d = min(c.box.height * 0.66, 18)
    let w = cap == .rect ? d * 0.64 : d
    let rad: CGFloat = cap == .circle ? d * 0.5 : 3.5
    let iconCx = c.box.minX + 7 + d * 0.5
    let mini = CGRect(x: iconCx - w * 0.5, y: cy - d * 0.5, width: w, height: d)
    if cap != .bare {
      p.keyShadow.setFill()
      UIBezierPath(roundedRect: mini.offsetBy(dx: 0, dy: 1), cornerRadius: rad).fill()
      p.specialBg.setFill()
      UIBezierPath(roundedRect: mini, cornerRadius: rad).fill()
    }
    drawFittedText(
      "a",
      cx: iconCx,
      cy: cy,
      size: min(12, d * 0.66),
      maxWidth: max(6, w),
      color: p.ink,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
    let lbl = c.index >= 0 && c.index < Self.capLabels.count ? Self.capLabels[c.index] : ""
    let textL = iconCx + d * 0.5 + 3
    let textW = max(16, c.box.maxX - 5 - textL)
    drawFittedText(
      lbl,
      cx: textL + textW * 0.5,
      cy: cy,
      size: 11.5,
      maxWidth: textW,
      color: p.ink,
      font: { s.latinUIFont(size: $0, strong: s.keycap == cap) }
    )
  }

  private func drawColorTargetChip(
    _ c: Control,
    in ctx: CGContext,
    slot: ColorSlot,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings,
    dark: Bool,
    chosen: Bool,
    down: Bool,
    latin: UIFont,
    latinStrong: UIFont
  ) {
    _ = latin
    _ = latinStrong
    if slot == .back && s.hasGradient(dark: dark) {
      let r: CGFloat = 8
      p.keyShadow.setFill()
      UIBezierPath(roundedRect: c.box.offsetBy(dx: 0, dy: 1), cornerRadius: r).fill()
      BackgroundRenderer.drawGradientRoundRect(
        in: ctx,
        rect: c.box,
        cornerRadius: r,
        baseColor: p.tray,
        layers: s.gradientLayers(dark: dark)
      )
      let avg = s.estimateBackgroundColor(dark: dark, baseTray: p.raw.tray)
      let on = KeyboardColors.contrastInk(avg)
      if down {
        KeyboardSettings.uiColor(on, alpha: 0.16).setFill()
        UIBezierPath(roundedRect: c.box, cornerRadius: r).fill()
      }
      if chosen {
        let contrast = KeyboardColors.contrast(
          KeyboardColors.luminance(avg),
          KeyboardColors.luminance(p.raw.accentBg)
        )
        let ring = contrast < 2.2 ? KeyboardSettings.uiColor(on) : p.accentBg
        let h: CGFloat = 1.2
        let outline = UIBezierPath(roundedRect: c.box.insetBy(dx: h, dy: h), cornerRadius: r - h)
        outline.lineWidth = 2.4
        ring.setStroke()
        outline.stroke()
      } else {
        let border = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r)
        border.lineWidth = 0.9
        KeyboardSettings.uiColor(KeyboardColors.mix(avg, on, 0.30)).setStroke()
        border.stroke()
      }
      drawFittedText(
        slot.title,
        cx: c.box.midX,
        cy: c.box.midY,
        size: 11,
        maxWidth: max(10, c.box.width - 6),
        color: KeyboardSettings.uiColor(on),
        font: { s.latinUIFont(size: $0, strong: chosen) }
      )
      return
    }

    let rawColor = p.raw.color(for: slot)
    let on = KeyboardColors.contrastInk(rawColor)
    let bgRaw = down ? KeyboardColors.mix(rawColor, on, 0.16) : rawColor
    var ring: UIColor?
    if chosen {
      let contrast = KeyboardColors.contrast(
        KeyboardColors.luminance(bgRaw),
        KeyboardColors.luminance(p.raw.accentBg)
      )
      ring = contrast < 2.2 ? KeyboardSettings.uiColor(on) : p.accentBg
    }
    drawChipColors(c.box, bg: KeyboardSettings.uiColor(bgRaw), shadow: p.keyShadow, ring: ring)
    if !chosen {
      let border = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8)
      border.lineWidth = 0.9
      KeyboardSettings.uiColor(KeyboardColors.mix(bgRaw, on, 0.30)).setStroke()
      border.stroke()
    }
    drawFittedText(
      slot.title,
      cx: c.box.midX,
      cy: c.box.midY,
      size: 11,
      maxWidth: max(10, c.box.width - 6),
      color: KeyboardSettings.uiColor(on),
      font: { s.latinUIFont(size: $0, strong: chosen) }
    )
  }

  private func drawGradPresetChip(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    dark: Bool,
    chosen: Bool,
    down: Bool,
    settings s: KeyboardSettings
  ) {
    let layers = BackgroundSpec.gradientPreset(index: c.index, dark: dark)
    let r: CGFloat = 7
    p.keyShadow.setFill()
    UIBezierPath(roundedRect: c.box.offsetBy(dx: 0, dy: 0.8), cornerRadius: r).fill()
    BackgroundRenderer.drawGradientRoundRect(
      in: ctx,
      rect: c.box,
      cornerRadius: r,
      baseColor: p.tray,
      layers: layers
    )
    let avg = BackgroundSpec.estimateBackgroundColor(baseTray: p.raw.tray, layers: layers)
    let on = KeyboardColors.contrastInk(avg)
    if down {
      KeyboardSettings.uiColor(on, alpha: 0.16).setFill()
      UIBezierPath(roundedRect: c.box, cornerRadius: r).fill()
    }
    if chosen {
      let contrast = KeyboardColors.contrast(
        KeyboardColors.luminance(avg),
        KeyboardColors.luminance(p.raw.accentBg)
      )
      let ring = contrast < 2.2 ? KeyboardSettings.uiColor(on) : p.accentBg
      let h: CGFloat = 1.15
      let outline = UIBezierPath(roundedRect: c.box.insetBy(dx: h, dy: h), cornerRadius: r - h)
      outline.lineWidth = 2.2
      ring.setStroke()
      outline.stroke()
    } else {
      let border = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.4, dy: 0.4), cornerRadius: r)
      border.lineWidth = 0.8
      KeyboardSettings.uiColor(KeyboardColors.mix(avg, on, 0.28)).setStroke()
      border.stroke()
    }
    let name = c.index >= 0 && c.index < BackgroundSpec.presetNames.count
      ? BackgroundSpec.presetNames[c.index]
      : ""
    drawFittedText(
      name,
      cx: c.box.midX,
      cy: c.box.midY,
      size: 10.5,
      maxWidth: max(10, c.box.width - 7),
      color: KeyboardSettings.uiColor(on),
      font: { s.latinUIFont(size: $0, strong: chosen) }
    )
  }

  private func drawGradDirCell(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings,
    dark: Bool,
    down: Bool
  ) {
    let ag = activeGradLayer(s, dark: dark)
    let active = ag?.dir == c.index
    let radial = ag?.type == .radial
    let cx = c.box.midX
    let cy = c.box.midY
    let pillBox = c.box.insetBy(dx: 0.8, dy: 1.5)
    let bg = active
      ? p.accentBg
      : (down ? p.keyPressed : KeyboardSettings.blend(p.tray, p.trayInk, t: 0.08))
    drawPill(pillBox, color: bg, radius: 5)

    let fg = active ? p.accentInk : p.trayInk
    ctx.saveGState()
    if radial {
      let rad: CGFloat = 4.6
      ctx.setStrokeColor(KeyboardSettings.blend(fg, active ? p.accentBg : p.tray, t: 0.45).cgColor)
      ctx.setLineWidth(1.0)
      ctx.strokeEllipse(in: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2))
      let idx = max(0, min(GradientLayer.dirCount - 1, c.index))
      let ox = (CGFloat(GradientLayer.anchorX[idx]) - 0.5) * rad * 1.15
      let oy = (CGFloat(GradientLayer.anchorY[idx]) - 0.5) * rad * 1.15
      ctx.setFillColor(fg.cgColor)
      ctx.fillEllipse(in: CGRect(x: cx + ox - 2, y: cy + oy - 2, width: 4, height: 4))
      ctx.restoreGState()
      return
    }

    let d = max(0, min(ShadowDirection.count - 1, c.index))
    var dx = CGFloat(ShadowDirection.dx[d])
    var dy = CGFloat(ShadowDirection.dy[d])
    let len = hypot(dx, dy)
    guard len > 0.01 else {
      ctx.restoreGState()
      return
    }
    dx /= len
    dy /= len
    let arm: CGFloat = 4.4
    let x1 = cx - dx * arm
    let y1 = cy - dy * arm
    let x2 = cx + dx * arm
    let y2 = cy + dy * arm
    let head: CGFloat = 2.7
    let px = -dy
    let py = dx
    ctx.setStrokeColor(fg.cgColor)
    ctx.setLineWidth(1.4)
    ctx.setLineCap(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: x1, y: y1))
    ctx.addLine(to: CGPoint(x: x2, y: y2))
    ctx.move(to: CGPoint(x: x2, y: y2))
    ctx.addLine(to: CGPoint(x: x2 - dx * head + px * head * 0.7, y: y2 - dy * head + py * head * 0.7))
    ctx.move(to: CGPoint(x: x2, y: y2))
    ctx.addLine(to: CGPoint(x: x2 - dx * head - px * head * 0.7, y: y2 - dy * head - py * head * 0.7))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawShadowDirDot(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings,
    down: Bool
  ) {
    let idx = max(0, min(ShadowDirection.padToDir.count - 1, c.index))
    let dir = ShadowDirection.padToDir[idx]
    let cx = c.box.midX
    let cy = c.box.midY
    ctx.saveGState()
    if dir < 0 {
      let isOff = (s.shadowDepth == .off)
      let r: CGFloat = isOff ? 5.6 : 4.5
      if isOff || down {
        ctx.setFillColor(p.accentBg.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
      } else {
        ctx.setStrokeColor(KeyboardSettings.blend(p.trayInk, p.tray, t: 0.35).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
      }
      ctx.restoreGState()
      return
    }
    let active = s.shadowDepth != .off && s.shadowDir == dir
    let r: CGFloat = (active || down) ? 5.6 : 3.2
    let col = (active || down) ? p.accentBg : KeyboardSettings.blend(p.trayInk, p.tray, t: 0.55)
    ctx.setFillColor(col.cgColor)
    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    ctx.restoreGState()
  }

  private func drawSlider(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings,
    latin: UIFont
  ) {
    _ = latin
    let cy = c.box.midY
    let label = c.index >= 0 && c.index < Self.sliderNames.count ? Self.sliderNames[c.index] : ""
    drawLeftAlignedText(
      label,
      left: c.labelLeft,
      cy: cy,
      size: 12.5,
      maxWidth: max(20, c.trackLeft - c.labelLeft - 10),
      color: p.trayInk,
      font: { s.latinUIFont(size: $0, strong: false) }
    )

    let value = sliderValue(s, slider: c.index)
    let minV = sliderMin(c.index)
    let maxV = sliderMax(s, slider: c.index)
    let clamped = max(minV, min(maxV, value))
    let t: CGFloat = maxV > minV ? CGFloat(clamped - minV) / CGFloat(maxV - minV) : 0
    let x = c.trackLeft + t * max(1, c.trackRight - c.trackLeft)

    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(3.8)
    ctx.setStrokeColor(KeyboardSettings.blend(p.tray, p.trayInk, t: 0.20).cgColor)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: c.trackLeft, y: cy))
    ctx.addLine(to: CGPoint(x: c.trackRight, y: cy))
    ctx.strokePath()

    ctx.setStrokeColor(p.accentBg.cgColor)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: c.trackLeft, y: cy))
    ctx.addLine(to: CGPoint(x: x, y: cy))
    ctx.strokePath()

    let thumbR: CGFloat = min(9.0, c.box.height * 0.38)
    ctx.setFillColor(p.keyShadow.cgColor)
    ctx.fillEllipse(in: CGRect(x: x - thumbR, y: cy - thumbR + 1, width: thumbR * 2, height: thumbR * 2))
    ctx.setFillColor((c === pressed ? p.keyPressed : p.keyBg).cgColor)
    ctx.fillEllipse(in: CGRect(x: x - thumbR, y: cy - thumbR, width: thumbR * 2, height: thumbR * 2))
    ctx.setStrokeColor(p.accentBg.cgColor)
    ctx.setLineWidth(1.9)
    let ringR = max(2, thumbR - 1)
    ctx.strokeEllipse(in: CGRect(x: x - ringR, y: cy - ringR, width: ringR * 2, height: ringR * 2))
    ctx.restoreGState()

    let isPct = c.index == Self.sliderGlideSize
      || c.index == Self.sliderMlFontSize
      || c.index == Self.sliderLatinFontSize
      || c.index == Self.sliderKeyOpacity
    let shown = isPct ? "\(value)%" : "\(value)"
    let valueLeft = c.trackRight + 8
    drawFittedText(
      shown,
      cx: (valueLeft + c.box.maxX) * 0.5,
      cy: cy,
      size: 12,
      maxWidth: max(14, c.box.maxX - valueLeft),
      color: isSliderDefault(s, slider: c.index) ? p.trayMutedInk : p.trayInk,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
  }

  private func drawPercentSlider(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    label: String?,
    percent: Int,
    down: Bool,
    settings s: KeyboardSettings
  ) {
    let cy = c.box.midY
    if let label {
      drawLeftAlignedText(
        label,
        left: c.labelLeft,
        cy: cy,
        size: 11.5,
        maxWidth: max(24, c.trackLeft - c.labelLeft - 8),
        color: p.trayInk,
        font: { s.latinUIFont(size: $0, strong: false) }
      )
    }
    let t = max(0, min(1, CGFloat(percent) / 100.0))
    let x = c.trackLeft + t * max(1, c.trackRight - c.trackLeft)
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(3.4)
    ctx.setStrokeColor(KeyboardSettings.blend(p.tray, p.trayInk, t: 0.22).cgColor)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: c.trackLeft, y: cy))
    ctx.addLine(to: CGPoint(x: c.trackRight, y: cy))
    ctx.strokePath()

    ctx.setStrokeColor(p.accentBg.cgColor)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: c.trackLeft, y: cy))
    ctx.addLine(to: CGPoint(x: x, y: cy))
    ctx.strokePath()

    let r: CGFloat = 7.2
    ctx.setFillColor((down ? p.keyPressed : p.keyBg).cgColor)
    ctx.fillEllipse(in: CGRect(x: x - r, y: cy - r, width: r * 2, height: r * 2))
    ctx.setStrokeColor(p.accentBg.cgColor)
    ctx.setLineWidth(1.8)
    ctx.strokeEllipse(in: CGRect(x: x - r + 0.8, y: cy - r + 0.8, width: (r - 0.8) * 2, height: (r - 0.8) * 2))
    ctx.restoreGState()

    drawFittedText(
      "\(percent)%",
      cx: (c.trackRight + c.box.maxX) * 0.5 + 2,
      cy: cy,
      size: 11,
      maxWidth: max(18, c.box.maxX - c.trackRight - 4),
      color: p.trayInk,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
  }

  private func drawFamily(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings,
    dark: Bool
  ) {
    let r = max(4, min(c.box.width, c.box.height) * 0.5 - 4)
    let cx = c.box.midX
    let cy = c.box.midY
    ctx.saveGState()
    ctx.setFillColor(KeyboardSettings.uiColor(KeyboardColors.colorOf(family: c.index, tone: 4)).cgColor)
    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    if c.index == currentFamily(s, dark: dark) {
      let rr = r + 2.5
      ctx.setStrokeColor(p.trayInk.cgColor)
      ctx.setLineWidth(2.0)
      ctx.strokeEllipse(in: CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2))
    }
    ctx.restoreGState()
  }

  private func drawTone(
    _ c: Control,
    in ctx: CGContext,
    settings s: KeyboardSettings,
    dark: Bool
  ) {
    let family = currentFamily(s, dark: dark)
    let color = KeyboardColors.colorOf(family: family, tone: c.index)
    let box = c.box.insetBy(dx: 2.5, dy: 3)
    let path = UIBezierPath(roundedRect: box, cornerRadius: 7)
    KeyboardSettings.uiColor(color).setFill()
    path.fill()
    KeyboardSettings.uiColor(KeyboardColors.mix(color, KeyboardColors.contrastInk(color), 0.25)).setStroke()
    path.lineWidth = 1
    path.stroke()
    if targetColor(s, dark: dark) == color {
      KeyIconPainter.drawCheck(
        in: ctx,
        box: box,
        color: KeyboardSettings.uiColor(KeyboardColors.contrastInk(color))
      )
    }
  }

  private func drawHslSlider(
    _ c: Control,
    in ctx: CGContext,
    palette p: KeyboardSettings.UIPalette,
    settings s: KeyboardSettings
  ) {
    let cy = c.box.midY
    let label = c.index >= 0 && c.index < Self.hslLabels.count ? Self.hslLabels[c.index] : ""
    drawFittedText(
      label,
      cx: c.labelLeft + 8,
      cy: cy,
      size: 12,
      maxWidth: 16,
      color: p.trayInk,
      font: { s.latinUIFont(size: $0, strong: true) }
    )

    let barH: CGFloat = 11
    let half = barH * 0.5
    let trackW = max(20, c.trackRight - c.trackLeft)
    let steps = 48
    let stepW = trackW / CGFloat(steps)

    ctx.saveGState()
    let capsule = CGRect(x: c.trackLeft - half, y: cy - half, width: trackW + barH, height: barH)
    let clipPath = UIBezierPath(roundedRect: capsule, cornerRadius: half).cgPath
    ctx.saveGState()
    ctx.addPath(clipPath)
    ctx.clip()
    // Fill left/right rounded end-caps and stepped spectrum
    ctx.setFillColor(KeyboardSettings.uiColor(hslSampleAt(channel: c.index, t: 0)).cgColor)
    ctx.fill(CGRect(x: c.trackLeft - half, y: cy - half, width: half + 1, height: barH))
    ctx.setFillColor(KeyboardSettings.uiColor(hslSampleAt(channel: c.index, t: 1)).cgColor)
    ctx.fill(CGRect(x: c.trackRight - 0.5, y: cy - half, width: half + 1, height: barH))
    for i in 0..<steps {
      let t = Float(i) / Float(steps - 1)
      let col = hslSampleAt(channel: c.index, t: t)
      ctx.setFillColor(KeyboardSettings.uiColor(col).cgColor)
      let l = c.trackLeft + CGFloat(i) * stepW
      ctx.fill(CGRect(x: l, y: cy - half, width: stepW + 0.7, height: barH))
    }
    ctx.restoreGState()

    ctx.setStrokeColor(KeyboardSettings.blend(p.tray, p.trayInk, t: 0.26).cgColor)
    ctx.setLineWidth(0.9)
    ctx.addPath(clipPath)
    ctx.strokePath()

    let rawFrac: Float
    if c.index == 0 {
      rawFrac = hsl.h / 360.0
    } else if c.index == 1 {
      rawFrac = hsl.s
    } else {
      rawFrac = hsl.l
    }
    let frac = max(0, min(1, CGFloat(rawFrac)))
    let tx = c.trackLeft + frac * trackW
    let curCol = KeyboardColors.hsl(hueDeg: hsl.h, s: hsl.s, l: hsl.l)
    let tr: CGFloat = 8.0
    ctx.setFillColor(UIColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: tx - tr - 1.3, y: cy - tr - 1.3, width: (tr + 1.3) * 2, height: (tr + 1.3) * 2))
    ctx.setFillColor(KeyboardSettings.uiColor(curCol).cgColor)
    ctx.fillEllipse(in: CGRect(x: tx - tr, y: cy - tr, width: tr * 2, height: tr * 2))
    ctx.setStrokeColor(UIColor(white: 0, alpha: 0.45).cgColor)
    ctx.setLineWidth(0.9)
    ctx.strokeEllipse(in: CGRect(x: tx - tr - 1, y: cy - tr - 1, width: (tr + 1) * 2, height: (tr + 1) * 2))
    ctx.restoreGState()

    let valText: String
    if c.index == 0 {
      valText = "\(Int(floorf(hsl.h + 0.5)))°"
    } else if c.index == 1 {
      valText = "\(Int(floorf(hsl.s * 100 + 0.5)))%"
    } else {
      valText = "\(Int(floorf(hsl.l * 100 + 0.5)))%"
    }
    drawFittedText(
      valText,
      cx: c.trackRight + 22,
      cy: cy,
      size: 11,
      maxWidth: 34,
      color: p.trayInk,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
  }

  private func hslSampleAt(channel: Int, t: Float) -> UInt32 {
    if channel == 0 {
      return KeyboardColors.hsl(hueDeg: t * 360.0, s: 0.85, l: 0.52)
    }
    if channel == 1 {
      return KeyboardColors.hsl(hueDeg: hsl.h, s: t, l: hsl.l)
    }
    return KeyboardColors.hsl(hueDeg: hsl.h, s: hsl.s, l: t)
  }

  private func drawWordsContainer(in ctx: CGContext, rect: CGRect, palette p: KeyboardSettings.UIPalette) {
    let r: CGFloat = 9
    KeyboardSettings.blend(p.tray, p.trayInk, t: 0.06).setFill()
    UIBezierPath(roundedRect: rect, cornerRadius: r).fill()
    let border = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r)
    border.lineWidth = 0.8
    KeyboardSettings.blend(p.tray, p.trayInk, t: 0.16).setStroke()
    border.stroke()
    _ = ctx
  }

  private func drawWordChip(
    _ c: Control,
    in ctx: CGContext,
    settings s: KeyboardSettings,
    palette p: KeyboardSettings.UIPalette,
    down: Bool
  ) {
    guard c.index >= 0 && c.index < cachedLearnedWords.count else { return }
    let w = cachedLearnedWords[c.index]
    let r: CGFloat = 13
    let bg = down ? p.keyPressed : p.keyBg
    p.keyShadow.setFill()
    UIBezierPath(roundedRect: c.box.offsetBy(dx: 0, dy: 0.8), cornerRadius: r).fill()
    bg.setFill()
    UIBezierPath(roundedRect: c.box, cornerRadius: r).fill()

    let closeBox = CGRect(x: c.box.maxX - 20, y: c.box.midY - 8, width: 16, height: 16)
    KeyIconPainter.drawClose(in: ctx, box: closeBox, glyphBasis: 20, iconScale: 0.85, color: p.mutedInk)

    let textMaxW = max(12, c.box.width - 26)
    let textCx = c.box.minX + 8 + textMaxW * 0.5
    if w.isEnglish {
      drawFittedText(
        w.text,
        cx: textCx,
        cy: c.box.midY,
        size: 12,
        maxWidth: textMaxW,
        color: p.ink,
        font: { s.latinUIFont(size: $0, strong: false) }
      )
    } else {
      drawFittedText(
        w.text,
        cx: textCx,
        cy: c.box.midY,
        size: 12.5 * s.mlFontScale(strong: false),
        maxWidth: textMaxW,
        color: p.ink,
        font: { s.mlUIFont(size: $0, strong: false) },
        fakeBold: s.mlNeedsFakeBold(strong: false)
      )
    }
  }

  private func drawHorizontalScrollThumb(
    in ctx: CGContext,
    viewport: CGRect,
    scrollX: CGFloat,
    maxScrollX: CGFloat,
    palette p: KeyboardSettings.UIPalette
  ) {
    guard maxScrollX > 1, viewport.width > 20 else { return }
    let totalW = viewport.width + maxScrollX
    let thumbW = max(24, viewport.width * (viewport.width / totalW))
    let frac = max(0, min(1, scrollX / maxScrollX))
    let x = viewport.minX + frac * (viewport.width - thumbW)
    let bar = CGRect(x: x, y: viewport.maxY - 2.2, width: thumbW, height: 2.0)
    ctx.setFillColor(p.indicator.withAlphaComponent(0.65).cgColor)
    ctx.addPath(UIBezierPath(roundedRect: bar, cornerRadius: 1).cgPath)
    ctx.fillPath()
  }

  private func drawVerticalScrollThumb(
    in ctx: CGContext,
    viewport: CGRect,
    scrollY: CGFloat,
    maxScrollY: CGFloat,
    palette p: KeyboardSettings.UIPalette
  ) {
    guard maxScrollY > 1, viewport.height > 20 else { return }
    let trackH = viewport.height - 8
    let totalH = viewport.height + maxScrollY
    let thumbH = max(20, trackH * (viewport.height / totalH))
    let frac = max(0, min(1, scrollY / maxScrollY))
    let y = viewport.minY + 4 + frac * (trackH - thumbH)
    let bar = CGRect(x: viewport.maxX - 4.2, y: y, width: 2.4, height: thumbH)
    ctx.setFillColor(p.indicator.withAlphaComponent(0.65).cgColor)
    ctx.addPath(UIBezierPath(roundedRect: bar, cornerRadius: 1.2).cgPath)
    ctx.fillPath()
  }

  private func drawFittedText(
    _ text: String,
    cx: CGFloat,
    cy: CGFloat,
    size: CGFloat,
    maxWidth: CGFloat,
    color: UIColor,
    font: (CGFloat) -> UIFont,
    fakeBold: Bool = false
  ) {
    guard !text.isEmpty else { return }
    func attrs(_ sz: CGFloat) -> [NSAttributedString.Key: Any] {
      var a: [NSAttributedString.Key: Any] = [.font: font(max(7, sz)), .foregroundColor: color]
      if fakeBold {
        a[.strokeColor] = color
        a[.strokeWidth] = -3.0
      }
      return a
    }
    var a = attrs(size)
    let ns = text as NSString
    var measured = ns.size(withAttributes: a)
    if measured.width > maxWidth && measured.width > 0 && maxWidth > 1 {
      a = attrs(size * maxWidth / measured.width)
      measured = ns.size(withAttributes: a)
    }
    ns.draw(
      in: CGRect(
        x: cx - measured.width * 0.5,
        y: cy - measured.height * 0.5,
        width: measured.width,
        height: measured.height
      ),
      withAttributes: a
    )
  }

  private func drawLeftAlignedText(
    _ text: String,
    left: CGFloat,
    cy: CGFloat,
    size: CGFloat,
    maxWidth: CGFloat,
    color: UIColor,
    font: (CGFloat) -> UIFont
  ) {
    guard !text.isEmpty else { return }
    func attrs(_ sz: CGFloat) -> [NSAttributedString.Key: Any] {
      [.font: font(max(7, sz)), .foregroundColor: color]
    }
    var a = attrs(size)
    let ns = text as NSString
    var measured = ns.size(withAttributes: a)
    if measured.width > maxWidth && measured.width > 0 && maxWidth > 1 {
      a = attrs(size * maxWidth / measured.width)
      measured = ns.size(withAttributes: a)
    }
    ns.draw(
      in: CGRect(
        x: left,
        y: cy - measured.height * 0.5,
        width: measured.width,
        height: measured.height
      ),
      withAttributes: a
    )
  }

  // MARK: - Slider, Color & Gradient State Accessors

  private func isSliderDefault(_ s: KeyboardSettings, slider: Int) -> Bool {
    switch slider {
    case Self.sliderKeyHeight:
      return s.keyHeight == LookConfigCodec.defaultKeyHeightDp
    case Self.sliderRowGap:
      return s.rowGap == LookConfigCodec.defaultRowGapDp
    case Self.sliderBottomGap:
      return s.bottomGap == LookConfigCodec.defaultBottomGapDp
    case Self.sliderGlideSize:
      return s.glideScale == KeyboardSettings.glideScaleDefault
    case Self.sliderMlFontSize:
      return s.mlFontScalePercent == LookConfigCodec.defaultMlFontScale
    case Self.sliderLatinFontSize:
      return s.latinFontScalePercent == LookConfigCodec.defaultLatinFontScale
    case Self.sliderKeyOpacity:
      return s.keyOpacity == KeyboardSettings.keyOpacityDefault
    default:
      return true
    }
  }

  private func sliderValue(_ s: KeyboardSettings, slider: Int) -> Int {
    switch slider {
    case Self.sliderGlideSize:
      return s.glideScale
    case Self.sliderMlFontSize:
      return s.mlFontScalePercent
    case Self.sliderLatinFontSize:
      return s.latinFontScalePercent
    case Self.sliderKeyOpacity:
      return s.keyOpacity
    case Self.sliderKeyHeight:
      if s.keyHeight != KeyGeometry.keyHeightAuto {
        return min(s.keyHeight, sliderMax(s, slider: slider))
      }
      return Int(floorf((host?.currentGeometry.capH ?? 46) + 0.5))
    case Self.sliderRowGap:
      if s.rowGap != KeyGeometry.gapAuto {
        return min(s.rowGap, sliderMax(s, slider: slider))
      }
      return Int(floorf((host?.currentGeometry.rowGap ?? 15) + 0.5))
    default:
      if s.bottomGap != KeyGeometry.gapAuto {
        return min(s.bottomGap, sliderMax(s, slider: slider))
      }
      return Int(floorf((host?.currentGeometry.bottomGap ?? 24) + 0.5))
    }
  }

  private func sliderMin(_ slider: Int) -> Int {
    switch slider {
    case Self.sliderKeyHeight: return KeyGeometry.keyHeightMin
    case Self.sliderGlideSize: return KeyboardSettings.glideScaleMin
    case Self.sliderMlFontSize, Self.sliderLatinFontSize: return KeyboardSettings.fontScaleSliderMin
    case Self.sliderKeyOpacity: return KeyboardSettings.keyOpacityMin
    default: return 0
    }
  }

  private func sliderMax(_ s: KeyboardSettings, slider: Int) -> Int {
    switch slider {
    case Self.sliderKeyHeight:
      return host?.currentGeometry.maxKeyHeightDp(keycap: s.keycap.rawValue, density: 1) ?? KeyGeometry.keyHeightMax
    case Self.sliderRowGap:
      return host?.currentGeometry.maxRowGapDp(density: 1) ?? KeyGeometry.rowGapMax
    case Self.sliderBottomGap:
      return host?.currentGeometry.maxBottomGapDp(density: 1) ?? KeyGeometry.bottomGapMax
    case Self.sliderGlideSize:
      return KeyboardSettings.glideScaleMax
    case Self.sliderMlFontSize, Self.sliderLatinFontSize:
      return KeyboardSettings.fontScaleMax
    case Self.sliderKeyOpacity:
      return KeyboardSettings.keyOpacityMax
    default:
      return 100
    }
  }

  private func activeGradLayer(_ s: KeyboardSettings, dark: Bool) -> GradientLayer? {
    let layers = BackgroundSpec.compactLayers(s.gradientLayers(dark: dark))
    let count = BackgroundSpec.activeCount(layers)
    guard count > 0 else { return nil }
    let idx = max(0, min(count - 1, gradLayer))
    return layers[idx].isActive ? layers[idx] : nil
  }

  private func isEditingGradientStop(_ s: KeyboardSettings) -> Bool {
    guard let host else { return false }
    return colorTarget == .back
      && gradStop >= 0 && gradStop <= 2
      && activeGradLayer(s, dark: host.isDarkMode) != nil
  }

  private func targetColor(_ s: KeyboardSettings, dark: Bool) -> UInt32 {
    if isEditingGradientStop(s), let ag = activeGradLayer(s, dark: dark) {
      return ag.stopColor(gradStop)
    }
    return s.colorSlot(colorTarget, dark: dark)
  }

  private func setTargetColor(_ s: inout KeyboardSettings, color: UInt32, dark: Bool) {
    if isEditingGradientStop(s) {
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0, color != 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var ag = s.gradientLayers(dark: dark)[idx]
      ag.setStopColor(gradStop, color: color)
      s.setGradientLayer(at: idx, ag, dark: dark)
      return
    }
    s.setColorSlot(colorTarget, dark: dark, color: color)
  }

  private func editedColorForDisplay(_ s: KeyboardSettings, palette p: KeyboardSettings.UIPalette) -> UInt32 {
    if let host, isEditingGradientStop(s), let ag = activeGradLayer(s, dark: host.isDarkMode) {
      let c = ag.stopColor(gradStop)
      if c != 0 { return c }
    }
    return p.raw.color(for: colorTarget)
  }

  private func isTargetCustomized(_ s: KeyboardSettings, dark: Bool) -> Bool {
    if isEditingGradientStop(s) { return false }
    if s.colorSlot(colorTarget, dark: dark) != 0 { return true }
    if colorTarget == .keys && s.keyOpacity != KeyboardSettings.keyOpacityDefault { return true }
    if colorTarget == .back && s.hasGradient(dark: dark) { return true }
    if colorTarget == .shadow && (s.shadowDepth != .subtle || s.shadowDir != ShadowDirection.south) {
      return true
    }
    return false
  }

  private func currentFamily(_ s: KeyboardSettings, dark: Bool) -> Int {
    let color = targetColor(s, dark: dark)
    if color != 0 {
      let f = KeyboardColors.familyOf(color)
      if f >= 0 { return f }
    }
    return shownFamily
  }

  private func defaultTone(dark: Bool) -> Int {
    switch colorTarget {
    case .keys:
      return dark ? 6 : 0
    case .special, .bar:
      return dark ? 7 : 1
    case .enter, .accent, .indicator:
      return dark ? 4 : 6
    case .text:
      return dark ? 0 : 8
    case .candNear:
      return dark ? 5 : 2
    case .candFar:
      return dark ? 7 : 3
    case .shadow:
      return dark ? 8 : 5
    case .back:
      return dark ? 8 : 2
    }
  }

  // MARK: - Dragging & Scrolling

  private func drag(_ c: Control, to pt: CGPoint) {
    guard let host else { return }
    var s = host.currentSettings
    let dark = host.isDarkMode

    if c.kind == .hslSlider {
      let t = max(0, min(1, Float((pt.x - c.trackLeft) / max(1, c.trackRight - c.trackLeft))))
      if c.index == 0 {
        hsl.h = min(359, t * 360)
      } else if c.index == 1 {
        hsl.s = t
      } else {
        hsl.l = t
      }
      hslSynced = true
      let nextColor = KeyboardColors.hsl(hueDeg: hsl.h, s: hsl.s, l: hsl.l)
      if targetColor(s, dark: dark) != nextColor {
        setTargetColor(&s, color: nextColor, dark: dark)
        host.settingsPanelDidChange(s)
      }
      return
    }

    if c.kind == .gradOpacity {
      let t = max(0, min(1, Float((pt.x - c.trackLeft) / max(1, c.trackRight - c.trackLeft))))
      let pct = max(0, min(100, Int(floorf(t * 100 + 0.5))))
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var ag = s.gradientLayers(dark: dark)[idx]
      if ag.opacity != pct {
        ag.opacity = pct
        s.setGradientLayer(at: idx, ag, dark: dark)
        host.settingsPanelDidChange(s)
      }
      return
    }

    // Standard slider
    let minV = sliderMin(c.index)
    let maxV = sliderMax(s, slider: c.index)
    let t = max(0, min(1, Float((pt.x - c.trackLeft) / max(1, c.trackRight - c.trackLeft))))
    let rawValue = minV + Int(floorf(t * Float(maxV - minV) + 0.5))

    switch c.index {
    case Self.sliderGlideSize:
      let stepped = max(
        minV,
        min(maxV, Int(floorf(Float(rawValue) / Float(Self.glideSizeStep) + 0.5)) * Self.glideSizeStep)
      )
      if stepped != s.glideScale {
        s.glideScale = stepped
        host.settingsPanelDidChange(s)
      }
    case Self.sliderMlFontSize:
      let stepped = max(
        minV,
        min(maxV, Int(floorf(Float(rawValue) / Float(Self.fontSizeStep) + 0.5)) * Self.fontSizeStep)
      )
      if stepped != s.mlFontScalePercent {
        s.mlFontScalePercent = stepped
        host.settingsPanelDidChange(s)
      }
    case Self.sliderLatinFontSize:
      let stepped = max(
        minV,
        min(maxV, Int(floorf(Float(rawValue) / Float(Self.fontSizeStep) + 0.5)) * Self.fontSizeStep)
      )
      if stepped != s.latinFontScalePercent {
        s.latinFontScalePercent = stepped
        host.settingsPanelDidChange(s)
      }
    case Self.sliderKeyOpacity:
      let clamped = max(KeyboardSettings.keyOpacityMin, min(KeyboardSettings.keyOpacityMax, rawValue))
      if clamped != s.keyOpacity {
        s.keyOpacity = clamped
        host.settingsPanelDidChange(s)
      }
    case Self.sliderKeyHeight:
      if rawValue != s.keyHeight {
        s.keyHeight = rawValue
        host.settingsPanelDidChange(s)
      }
    case Self.sliderRowGap:
      if rawValue != s.rowGap {
        s.rowGap = rawValue
        host.settingsPanelDidChange(s)
      }
    default:
      if rawValue != s.bottomGap {
        s.bottomGap = rawValue
        host.settingsPanelDidChange(s)
      }
    }
  }

  private func initialScrollOffset(at pt: CGPoint) -> CGFloat {
    if tab == Self.tabStyle && styleSub == Self.styleSubThemes && customRowViewport.contains(pt) {
      return customRowScrollX
    }
    if tab == Self.tabStyle && styleSub == Self.styleSubGradient && gradPresetViewport.contains(pt) {
      return gradPresetScrollX
    }
    if tab == Self.tabTyping && !wordsExpanded && wordsStripViewport.contains(pt) {
      return wordsStripScrollX
    }
    if tab == Self.tabTyping && wordsExpanded && wordsListViewport.contains(pt) {
      return wordsListScrollY
    }
    return 0
  }

  private func handleScrollMove(to pt: CGPoint) -> Bool {
    let slop: CGFloat = 7
    let dx = pt.x - touchDownPoint.x
    let dy = pt.y - touchDownPoint.y

    if activeScroll == .customThemes
      || (activeScroll == .none && tab == Self.tabStyle && styleSub == Self.styleSubThemes
        && customRowMaxScrollX > 0.5 && customRowViewport.contains(touchDownPoint) && abs(dx) > slop)
    {
      activeScroll = .customThemes
      pressed = nil
      customRowScrollX = max(0, min(customRowMaxScrollX, scrollStartOffset - dx))
      return true
    }

    if activeScroll == .gradPresets
      || (activeScroll == .none && tab == Self.tabStyle && styleSub == Self.styleSubGradient
        && gradPresetMaxScrollX > 0.5 && gradPresetViewport.contains(touchDownPoint) && abs(dx) > slop)
    {
      activeScroll = .gradPresets
      pressed = nil
      gradPresetScrollX = max(0, min(gradPresetMaxScrollX, scrollStartOffset - dx))
      return true
    }

    if activeScroll == .wordsStrip
      || (activeScroll == .none && tab == Self.tabTyping && !wordsExpanded
        && wordsStripMaxScrollX > 0.5 && wordsStripViewport.contains(touchDownPoint) && abs(dx) > slop)
    {
      activeScroll = .wordsStrip
      pressed = nil
      wordsStripScrollX = max(0, min(wordsStripMaxScrollX, scrollStartOffset - dx))
      return true
    }

    if activeScroll == .wordsList
      || (activeScroll == .none && tab == Self.tabTyping && wordsExpanded
        && wordsListMaxScrollY > 0.5 && wordsListViewport.contains(touchDownPoint) && abs(dy) > slop)
    {
      activeScroll = .wordsList
      pressed = nil
      wordsListScrollY = max(0, min(wordsListMaxScrollY, scrollStartOffset - dy))
      return true
    }

    return false
  }

  private func hitControl(_ c: Control, at pt: CGPoint) -> Bool {
    switch c.kind {
    case .customTheme, .savedTheme:
      return customRowViewport.contains(pt)
        && c.box.contains(CGPoint(x: pt.x + customRowScrollX, y: pt.y))
    case .gradPreset:
      return gradPresetViewport.contains(pt)
        && c.box.contains(CGPoint(x: pt.x + gradPresetScrollX, y: pt.y))
    case .wordChip:
      if wordsExpanded {
        return wordsListViewport.contains(pt)
          && c.box.contains(CGPoint(x: pt.x, y: pt.y + wordsListScrollY))
      }
      return wordsStripViewport.contains(pt)
        && c.box.contains(CGPoint(x: pt.x + wordsStripScrollX, y: pt.y))
    default:
      return c.box.contains(pt)
    }
  }

  private func findControl(at pt: CGPoint) -> Control? {
    guard let host else { return nil }
    let s = host.currentSettings
    for c in controls where isControlVisible(c, settings: s) && hitControl(c, at: pt) {
      return c
    }
    return nil
  }

  // MARK: - Control Activation

  private func activate(_ c: Control) {
    guard let host else { return }
    var s = host.currentSettings
    let dark = host.isDarkMode
    host.settingsPanelTapFeedback()

    if c.kind != .forgetAll && forgetArmed {
      disarmForget()
    }

    switch c.kind {
    case .tab:
      showTab(c.index)
      return

    case .done:
      host.settingsPanelDidTapDone()
      return

    case .undo:
      guard host.canUndoSettings else { return }
      hslSynced = false
      gradStop = -1
      invalidateLayout()
      host.settingsPanelDidTapUndo()
      return

    case .redo:
      guard host.canRedoSettings else { return }
      hslSynced = false
      gradStop = -1
      invalidateLayout()
      host.settingsPanelDidTapRedo()
      return

    case .resetAll:
      hslSynced = false
      gradLayer = 0
      gradStop = -1
      invalidateLayout()
      host.settingsPanelDidTapReset()
      return

    case .styleSub:
      if styleSub != c.index {
        styleSub = c.index
        invalidateLayout()
      }
      return

    case .shareCode:
      let ok = host.settingsPanelSendConfigCode(s.encodeConfigCode())
      shareFlash = ok ? "Sent!" : "Failed"
      shareTimer?.invalidate()
      shareTimer = Timer.scheduledTimer(withTimeInterval: Self.flashSeconds, repeats: false) { [weak self] _ in
        self?.shareFlash = nil
        self?.host?.settingsPanelNeedsRedraw()
      }
      return

    case .loadCode:
      if let raw = host.settingsPanelLoadConfigCode(),
         s.applyConfigCode(raw, persistCustomTo: .standard) != nil
      {
        loadFlash = "Applied!"
        hslSynced = false
        gradLayer = 0
        gradStop = -1
        invalidateLayout()
        loadTimer?.invalidate()
        loadTimer = Timer.scheduledTimer(withTimeInterval: Self.flashSeconds, repeats: false) { [weak self] _ in
          self?.loadFlash = nil
          self?.host?.settingsPanelNeedsRedraw()
        }
        host.settingsPanelDidChange(s)
      } else {
        loadFlash = "Paste 1st"
        loadTimer?.invalidate()
        loadTimer = Timer.scheduledTimer(withTimeInterval: Self.flashSeconds, repeats: false) { [weak self] _ in
          self?.loadFlash = nil
          self?.host?.settingsPanelNeedsRedraw()
        }
      }
      return

    case .theme:
      s.persistCustomThemeIfNeeded()
      s.theme = ThemeId(rawValue: c.index) ?? .ivory
      s.clearThemeOverrides()
      hslSynced = false
      gradLayer = 0
      gradStop = -1
      invalidateLayout()

    case .customTheme:
      guard !cachedCustomCode.isEmpty, s.applyTheme(fromCode: cachedCustomCode) else { return }
      hslSynced = false
      gradLayer = 0
      gradStop = -1
      invalidateLayout()

    case .savedTheme:
      guard c.index >= 0 && c.index < cachedSavedThemes.count else { return }
      s.persistCustomThemeIfNeeded()
      guard s.applyTheme(fromCode: cachedSavedThemes[c.index].code) else { return }
      hslSynced = false
      gradLayer = 0
      gradStop = -1
      invalidateLayout()

    case .cap:
      s.keycap = KeyboardSettings.Keycap(rawValue: c.index) ?? .rect

    case .appearance:
      s.appearance = KeyboardSettings.Appearance(rawValue: c.index) ?? .system
      hslSynced = false
      invalidateLayout()

    case .boldToggle:
      s.bold.toggle()

    case .gradPreset:
      if c.index < 0 {
        s.clearGradients(dark: dark)
      } else {
        s.applyGradientPreset(c.index, dark: dark)
      }
      gradLayer = 0
      gradStop = -1
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .gradLayer:
      gradLayer = c.index
      invalidateLayout()
      return

    case .gradAdd:
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count < BackgroundSpec.maxGradientLayers else { return }
      let p = host.currentPalette.raw
      var layer = GradientLayer()
      if count == 0 {
        layer.set(
          type: .linear,
          dir: 1,
          fadeEdge: false,
          opacity: 100,
          color0: p.tray,
          color1: KeyboardColors.mix(p.tray, p.accentBg, dark ? 0.35 : 0.42),
          color2: 0
        )
      } else {
        let accentHsl = KeyboardColors.rgbToHsl(p.accentBg)
        let glow: UInt32 = count == 1
          ? p.accentBg
          : KeyboardColors.hsl(
            hueDeg: (accentHsl.hueDeg + 120).truncatingRemainder(dividingBy: 360),
            s: max(0.45, accentHsl.sat),
            l: dark ? 0.48 : 0.78
          )
        layer.set(
          type: .radial,
          dir: count == 1 ? 3 : 7,
          fadeEdge: true,
          opacity: dark ? 44 : 64,
          color0: glow,
          color1: glow,
          color2: 0
        )
      }
      s.setGradientLayer(at: count, layer, dark: dark)
      gradLayer = count
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .gradDelete:
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var cleared = GradientLayer()
      cleared.clear()
      s.setGradientLayer(at: idx, cleared, dark: dark)
      s.compactGradients(dark: dark)
      let nextCount = s.activeGradientCount(dark: dark)
      gradLayer = max(0, min(max(0, nextCount - 1), gradLayer))
      gradStop = -1
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .gradType:
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var ag = s.gradientLayers(dark: dark)[idx]
      if ag.type == .linear {
        ag.type = .radial
        ag.dir = GradientLayer.dirCenter
      } else {
        ag.type = .linear
        ag.dir = ag.dir >= ShadowDirection.count ? 1 : ag.dir
      }
      s.setGradientLayer(at: idx, ag, dark: dark)
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .gradStop:
      gradStop = c.index
      let prevMode = previewMode
      let prevGlide = (tab == Self.tabTyping)
      tab = Self.tabColor
      colorTarget = .back
      colorMode = Self.colorModeSwatches
      syncHslFromSettings()
      invalidateLayout()
      syncHostPreview(previousMode: prevMode, previousGlide: prevGlide)
      return

    case .gradStopToggle:
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var ag = s.gradientLayers(dark: dark)[idx]
      if ag.color2 != 0 {
        ag.color2 = 0
        if gradStop == 2 { gradStop = -1 }
      } else {
        ag.color2 = ag.color1
        ag.color1 = KeyboardColors.mix(ag.color0, ag.color2, 0.5)
      }
      s.setGradientLayer(at: idx, ag, dark: dark)
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .gradFade:
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var ag = s.gradientLayers(dark: dark)[idx]
      ag.fadeEdge.toggle()
      s.setGradientLayer(at: idx, ag, dark: dark)
      s.persistCustomThemeIfNeeded()

    case .gradDir:
      s.compactGradients(dark: dark)
      let count = s.activeGradientCount(dark: dark)
      guard count > 0 else { return }
      let idx = max(0, min(count - 1, gradLayer))
      var ag = s.gradientLayers(dark: dark)[idx]
      ag.dir = c.index
      ag.sanitize()
      s.setGradientLayer(at: idx, ag, dark: dark)
      s.persistCustomThemeIfNeeded()

    case .shadowDepth:
      s.shadowDepth = ShadowDepth(rawValue: c.index) ?? .subtle
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .shadowDir:
      let idx = max(0, min(ShadowDirection.padToDir.count - 1, c.index))
      let dir = ShadowDirection.padToDir[idx]
      if dir < 0 {
        s.shadowDepth = .off
      } else {
        s.shadowDir = dir
        if s.shadowDepth == .off {
          s.shadowDepth = .subtle
        }
      }
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .shadowColorJump:
      let prevMode = previewMode
      let prevGlide = (tab == Self.tabTyping)
      tab = Self.tabColor
      colorTarget = .shadow
      gradStop = -1
      syncHslFromSettings()
      invalidateLayout()
      syncHostPreview(previousMode: prevMode, previousGlide: prevGlide)
      return

    case .shadowReset:
      s.shadowDepth = .subtle
      s.shadowDir = ShadowDirection.south
      s.setColorSlot(.shadow, dark: dark, color: 0)
      s.persistCustomThemeIfNeeded()
      hslSynced = false
      invalidateLayout()

    case .sliderReset:
      switch c.index {
      case Self.sliderKeyHeight:
        s.keyHeight = LookConfigCodec.defaultKeyHeightDp
      case Self.sliderRowGap:
        s.rowGap = LookConfigCodec.defaultRowGapDp
      case Self.sliderBottomGap:
        s.bottomGap = LookConfigCodec.defaultBottomGapDp
      case Self.sliderGlideSize:
        s.glideScale = KeyboardSettings.glideScaleDefault
      case Self.sliderMlFontSize:
        s.mlFontScalePercent = LookConfigCodec.defaultMlFontScale
      case Self.sliderLatinFontSize:
        s.latinFontScalePercent = LookConfigCodec.defaultLatinFontScale
      case Self.sliderKeyOpacity:
        s.keyOpacity = KeyboardSettings.keyOpacityDefault
        s.persistCustomThemeIfNeeded()
      default:
        break
      }

    case .suggestBar:
      s.suggestionBar.toggle()

    case .numberRow:
      s.numberRow.toggle()

    case .globeKey:
      s.showGlobe.toggle()

    case .haptic:
      s.hapticFeedback.toggle()

    case .doubleSpace:
      s.doubleSpacePeriod.toggle()

    case .longPress:
      let nextRaw = (s.longPressSpeed.rawValue + 1) % LongPressSpeed.count
      s.longPressSpeed = LongPressSpeed(rawValue: nextRaw) ?? .medium

    case .target:
      let prevMode = previewMode
      colorTarget = ColorSlot(rawValue: c.index) ?? .keys
      gradStop = -1
      syncHslFromSettings()
      invalidateLayout()
      syncHostPreview(previousMode: prevMode, previousGlide: false)
      return

    case .targetReset:
      s.setColorSlot(colorTarget, dark: dark, color: 0)
      if colorTarget == .shadow {
        s.shadowDepth = .subtle
        s.shadowDir = ShadowDirection.south
      } else if colorTarget == .keys {
        s.keyOpacity = KeyboardSettings.keyOpacityDefault
      } else if colorTarget == .back {
        s.clearGradients(dark: dark)
        gradLayer = 0
        gradStop = -1
      }
      hslSynced = false
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .colorMode:
      if colorMode != c.index {
        colorMode = c.index
        syncHslFromSettings()
        invalidateLayout()
      }
      return

    case .colorContextJump:
      let prevMode = previewMode
      if isEditingGradientStop(s) || colorTarget == .back {
        gradStop = -1
        tab = Self.tabStyle
        styleSub = Self.styleSubGradient
      } else if colorTarget == .shadow {
        tab = Self.tabStyle
        styleSub = Self.styleSubShadow
      }
      invalidateLayout()
      syncHostPreview(previousMode: prevMode, previousGlide: false)
      return

    case .family:
      let curTone = KeyboardColors.toneOf(
        family: currentFamily(s, dark: dark),
        color: targetColor(s, dark: dark)
      )
      shownFamily = c.index
      let chosenColor = KeyboardColors.colorOf(
        family: c.index,
        tone: curTone >= 0 ? curTone : defaultTone(dark: dark)
      )
      setTargetColor(&s, color: chosenColor, dark: dark)
      hslSynced = false
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .tone:
      let fam = currentFamily(s, dark: dark)
      shownFamily = fam
      let chosenColor = KeyboardColors.colorOf(family: fam, tone: c.index)
      setTargetColor(&s, color: chosenColor, dark: dark)
      hslSynced = false
      s.persistCustomThemeIfNeeded()
      invalidateLayout()

    case .fontScript:
      if fontScript != c.index {
        fontScript = c.index
        invalidateLayout()
      }
      return

    case .mlFont:
      s.mlFont = KeyboardSettings.MlFont(rawValue: c.index) ?? .sulekha

    case .latinFont:
      s.latinFont = KeyboardSettings.LatinFont(rawValue: c.index) ?? .notoSans

    case .priority:
      let next = TypingPriority.fromCode(c.index)
      if s.typingPriority == next { return }
      s.typingPriority = next

    case .glideAuto:
      s.glideX = KeyboardSettings.glideAuto
      s.glideY = KeyboardSettings.glideAuto

    case .autoAccept:
      s.autoAcceptGlide.toggle()

    case .showTips:
      s.showTips.toggle()
      host.settingsPanelDidChange(s)
      host.settingsPanelDidToggleShowTips(s.showTips)
      return

    case .learnWords:
      s.learnWords.toggle()

    case .wordsToggle:
      wordsCacheDirty = true
      wordsExpanded = true
      wordsListScrollY = 0
      invalidateLayout()
      return

    case .wordsBack:
      wordsExpanded = false
      invalidateLayout()
      return

    case .resetCalibration:
      host.settingsPanelResetCalibration()
      calibFlash = "Reset!"
      calibTimer?.invalidate()
      calibTimer = Timer.scheduledTimer(withTimeInterval: Self.flashSeconds, repeats: false) { [weak self] _ in
        self?.calibFlash = nil
        self?.host?.settingsPanelNeedsRedraw()
      }
      return

    case .forgetAll:
      guard host.learnedWordCount > 0 else {
        disarmForget()
        return
      }
      if !forgetArmed {
        forgetArmed = true
        forgetTimer?.invalidate()
        forgetTimer = Timer.scheduledTimer(
          withTimeInterval: Self.forgetConfirmSeconds,
          repeats: false
        ) { [weak self] _ in
          guard let self, self.forgetArmed else { return }
          self.disarmForget()
          self.host?.settingsPanelNeedsRedraw()
        }
        return
      }
      disarmForget()
      host.settingsPanelForgetLearnedWords()
      wordsCacheDirty = true
      invalidateLayout()
      return

    case .wordChip:
      if let word = c.textValue, !word.isEmpty {
        host.settingsPanelForgetWord(word)
        wordsCacheDirty = true
        invalidateLayout()
      }
      return

    case .slider, .hslSlider, .gradOpacity, .hexBadge:
      return
    }

    host.settingsPanelDidChange(s)
  }

  private func disarmForget() {
    forgetArmed = false
    forgetTimer?.invalidate()
    forgetTimer = nil
  }
}
