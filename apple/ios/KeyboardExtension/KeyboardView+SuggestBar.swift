import CoreGraphics
import CoreText
import UIKit

// MARK: - Suggest Bar (v1.65.10 Uniform Baseline & Size, Two-Zone Layout, Direct Equalizer Long-Press)

extension KeyboardView {
  /// Predictions rendered on the 1-line Suggest bar (live predictions, or preview sample rows
  /// while Customize / Look preview is showing the Suggest bar).
  func barPredictions() -> [SpacePrediction] {
    if !visibleBarPredictions.isEmpty {
      return visibleBarPredictions
    }
    if (lookPreview || settingsOpen)
      && (settings.suggestionBar || showingBarPreview())
      && malayalamMode
    {
      return Self.previewSuggestions
    }
    return []
  }

  var isSuggestionBarEnabled: Bool {
    settings.suggestionBar
  }

  /// True when the auto-hiding `36pt` Suggest bar currently occupies vertical space above Row 0.
  /// Collapses completely to `0pt` when empty while `36pt` stays reserved inside the 50% ceiling.
  func hasSuggestionBarSpace() -> Bool {
    guard page == .alpha else { return false }
    guard settings.suggestionBar || showingBarPreview() else { return false }
    return !barPredictions().isEmpty || (undoAvailable && undoProminent)
  }

  func showsSuggestionBar() -> Bool {
    hasSuggestionBarSpace()
  }

  func reservesBarHeight() -> Bool {
    hasSuggestionBarSpace() || (isCandidatePickerPage() && spacePickerIncludesBarHeight)
  }

  func suggestionBarHeight() -> CGFloat {
    hasSuggestionBarSpace() ? Self.suggestionBarHeightPt : 0
  }

  /// Extra height carried over from the Suggest bar while a candidate picker is open after
  /// expanding from a visible bar, so height matches keyboard + bar with zero layout jump.
  func spacePickerExtraHeight() -> CGFloat {
    guard isCandidatePickerPage() && spacePickerIncludesBarHeight else { return 0 }
    return max(0, Self.suggestionBarHeightPt - max(0, topPad - 1.5))
  }

  /// Top padding above Row 0: flush below the suggestion strip so `rowGap` never opens a blank gap.
  func effectiveTopPad() -> CGFloat {
    hasSuggestionBarSpace() ? 1.5 : topPad
  }

  /// Top padding above the QWERTY letter row so glide `normY` stays anchored at `0...2` even when
  /// the dedicated `123` number row is turned on.
  func alphaTopPadPx() -> CGFloat {
    effectiveTopPad() + (settings.numberRow ? (keyHeight + keyGapY) : 0)
  }

  /// Excess `topPad` trimmed when the Suggest bar sits directly above Row 0.
  func topPadTrim() -> CGFloat {
    max(0, topPad - effectiveTopPad())
  }

  static func isReplaceAlternate(_ p: SpacePrediction?) -> Bool {
    guard let p else { return false }
    return p.isAlternate && p.replaceWord
  }

  /// True for the chip that Space will enter in place of the Mozhi reading as typed.
  func isSpaceChoiceChip(_ p: SpacePrediction, altCount: Int) -> Bool {
    altCount == 0
      && !spaceChoice.isEmpty
      && p.replaceWord
      && !p.isAlternate
      && !p.isPrefixGroup
      && p.text == spaceChoice
  }

  /// True for the chip that gets the solid accented pill: pending Space auto-accept or `wordOnLift`.
  func isNextWordChip(_ p: SpacePrediction, altCount: Int) -> Bool {
    isSpaceChoiceChip(p, altCount: altCount) || (wordsOnTheWay && p.text == wordOnLift)
  }

  func rebuildVisibleBarPredictions() {
    if spacePredictions.isEmpty {
      visibleBarPredictions = []
      visibleBarAltCount = 0
      return
    }
    var totalAlts = 0
    for p in spacePredictions {
      if Self.isReplaceAlternate(p) {
        totalAlts += 1
      } else {
        break
      }
    }
    let keepAlts = min(totalAlts, barInlineAltLimit)
    let tail: [SpacePrediction] =
      totalAlts < spacePredictions.count
      ? PrefixGroupClusterer.collapseBarPrefixGroups(Array(spacePredictions[totalAlts...]))
      : []
    if keepAlts == totalAlts && totalAlts == 0 && tail.count == spacePredictions.count {
      visibleBarPredictions = tail
      visibleBarAltCount = 0
      return
    }
    var vis: [SpacePrediction] = []
    vis.reserveCapacity(keepAlts + tail.count)
    for i in 0..<keepAlts {
      vis.append(spacePredictions[i])
    }
    vis.append(contentsOf: tail)
    visibleBarPredictions = vis
    visibleBarAltCount = keepAlts
  }

  static func barChipLabel(_ pred: SpacePrediction) -> String {
    let d = pred.display
    if pred.isPrefixGroup {
      if d.hasSuffix("..") {
        return String(d.dropLast(2)) + " \u{25B8}"
      }
      if !d.hasSuffix("\u{25B8}") {
        return d + " \u{25B8}"
      }
    }
    return d
  }

  static func areAllEmoji(_ preds: [SpacePrediction]) -> Bool {
    guard !preds.isEmpty else { return false }
    return preds.allSatisfy(\.isEmoji)
  }

  // MARK: - v1.65.10 Uniform Bar Typography (One Size, One Shared Baseline)

  /// Base unscaled point size for Suggest bar text candidates.
  func barTextSizePt() -> CGFloat {
    Self.candidateTextPt
  }

  /// Shared optical user-scale multiplier for all text candidates in the Suggest bar (both
  /// Malayalam and English), keeping mixed-script bars at one uniform visual size regardless of
  /// independent keycap font-size sliders.
  func barSharedUserScale() -> CGFloat {
    min(1.40, max(0.95, settings.mlUserFontScale))
  }

  private static var barXHeightScaleCache: [Int: CGFloat] = [:]
  private static let stripFadeColorSpace = CGColorSpaceCreateDeviceRGB()

  /// Computes the Latin candidate scale that matches lowercase `x`-height above the baseline to
  /// the active Malayalam font's mean body height (`പ`, `ട`, `വ`), matching Android v1.65.15.
  private func barLatinXHeightScale(strong: Bool) -> CGFloat {
    let heavy = settings.bold || strong
    let key = (settings.mlFont.rawValue << 4) | (settings.latinFont.rawValue << 1) | (heavy ? 1 : 0)
    if let cached = Self.barXHeightScaleCache[key] {
      return cached
    }
    let fallback = settings.latinFontScale(strong: strong)
    let refSize: CGFloat = 100
    let mlFont = settings.mlUIFont(
      size: max(1, refSize * settings.mlFontScale(strong: strong)), strong: strong)
    let samples = ["\u{0D2A}", "\u{0D1F}", "\u{0D35}"]
    var mlSum: CGFloat = 0
    var mlCount = 0
    for s in samples {
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: mlFont]))
      let img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
      if !img.isEmpty && img.maxY > 0 {
        mlSum += img.maxY
        mlCount += 1
      }
    }
    guard mlCount > 0 else { return fallback }
    let mlXHeight = mlSum / CGFloat(mlCount)

    let latFont = settings.latinUIFont(size: refSize, strong: strong)
    let xLine = CTLineCreateWithAttributedString(NSAttributedString(string: "x", attributes: [.font: latFont]))
    let xImg = CTLineGetBoundsWithOptions(xLine, .useGlyphPathBounds)
    guard !xImg.isEmpty && xImg.maxY > 0 else { return fallback }
    let ratio = max(0.75, min(1.50, mlXHeight / xImg.maxY))
    Self.barXHeightScaleCache[key] = ratio
    return ratio
  }

  /// CoreText-ready attributes for a single script run inside the Suggest bar using `barSharedUserScale`.
  func barRunAttributes(
    script: RunScript,
    baseSize: CGFloat,
    color: UIColor,
    strong: Bool
  ) -> [NSAttributedString.Key: Any] {
    let barScale = barSharedUserScale()
    let ctColorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
    switch script {
    case .danda:
      let scale = CGFloat(MlFontSpec.opticalScale(font: KeyboardSettings.MlFont.notoSans.rawValue, heavy: settings.bold || strong))
      let font = KeyboardSettings.mlUIFont(
        font: .notoSans, size: max(1, baseSize * scale * barScale), heavy: settings.bold || strong)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]
    case .malayalam:
      let font = settings.mlUIFont(
        size: max(1, baseSize * settings.mlFontScale(strong: strong) * barScale), strong: strong)
      var attrs: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: color, ctColorKey: color.cgColor,
      ]
      if settings.mlNeedsFakeBold(strong: strong) {
        attrs[.strokeColor] = color.cgColor
        attrs[.strokeWidth] = -3.0
      }
      return attrs
    case .greek:
      let font = UIFont.systemFont(
        ofSize: max(1, baseSize * barScale * 0.85), weight: (settings.bold || strong) ? .bold : .regular)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]
    case .latinExt where settings.latinFont == .notoSans:
      let font = UIFont.systemFont(
        ofSize: max(1, baseSize * barLatinXHeightScale(strong: strong) * barScale),
        weight: (settings.bold || strong) ? .bold : .regular)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]
    case .latin, .latinExt, .neutral:
      let font = settings.latinUIFont(
        size: max(1, baseSize * barLatinXHeightScale(strong: strong) * barScale), strong: strong)
      return [.font: font, .foregroundColor: color, ctColorKey: color.cgColor]
    }
  }

  /// Measures the rendered horizontal advance/ink width of `text` using the Suggest bar's uniform scale.
  func measureBarTextWidth(_ text: String, size: CGFloat, strong: Bool) -> CGFloat {
    guard !text.isEmpty else { return 0 }
    let script = Self.scriptOfText(text)
    if script == nil {
      var total: CGFloat = 0
      let units = Array(text.utf16)
      var start = 0
      while start < units.count {
        let end = Self.runEnd(units, start: start)
        let sub = String(decoding: units[start..<end], as: UTF16.self)
        let rScript = Self.runScript(units, start: start, end: end)
        let attrs = barRunAttributes(script: rScript, baseSize: size, color: .black, strong: strong)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: sub, attributes: attrs))
        total += CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        start = end
      }
      return total
    }
    let resolved = script ?? .latin
    let attrs = barRunAttributes(script: resolved, baseSize: size, color: .black, strong: strong)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    if (text.utf16.count > 1 && text.utf16.first == 0x00A0)
      || resolved == .malayalam
      || resolved == .danda
    {
      let img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
      if !img.isEmpty {
        if text.utf16.count > 1 && text.utf16.first == 0x00A0 {
          return img.width
        }
        return max(advance, img.width)
      }
    }
    return advance
  }

  /// Computes uniform Suggest-bar text metrics once for the whole strip (`v1.65.10` + `◌ൂ` clearance):
  /// - `uniformSize`: single text size fitting tall/deep Malayalam (`വിട്ടു ചെയ്യൂ`) and Latin (`Ag`)
  ///   without per-word shrinking or pill-border collision on `◌ൂ [U+0D42]` vowel signs.
  /// - `baselineOffset`: shared baseline offset below `box.midY` derived from flat Malayalam (`പടവ`).
  /// - `bodyMidOffset`: shared body optical midline relative to `box.midY` (for centering `⇄` and `▸`).
  func computeBarUniformMetrics(
    boxHeight: CGFloat
  ) -> (uniformSize: CGFloat, baselineOffset: CGFloat, bodyMidOffset: CGFloat) {
    let base = barTextSizePt()
    let maxAllowedH = max(12, boxHeight - 3.5)
    let mlTallRef = "\u{0D35}\u{0D3F}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D41} \u{0D1A}\u{0D46}\u{0D2F}\u{0D4D}\u{0D2F}\u{0D42}" // വിട്ടു ചെയ്യൂ

    let mlAttrsBase = barRunAttributes(script: .malayalam, baseSize: base, color: .black, strong: false)
    let mlLineBase = CTLineCreateWithAttributedString(NSAttributedString(string: mlTallRef, attributes: mlAttrsBase))
    let mlBoundsBase = CTLineGetBoundsWithOptions(mlLineBase, .useGlyphPathBounds)
    var mlAsc: CGFloat = 0, mlDesc: CGFloat = 0
    _ = CTLineGetTypographicBounds(mlLineBase, &mlAsc, &mlDesc, nil)
    let mlTallH = mlBoundsBase.isEmpty ? max(1, mlAsc + mlDesc) : mlBoundsBase.height

    let latAttrsBase = barRunAttributes(script: .latin, baseSize: base, color: .black, strong: false)
    let latLineBase = CTLineCreateWithAttributedString(NSAttributedString(string: "Ag", attributes: latAttrsBase))
    let latBoundsBase = CTLineGetBoundsWithOptions(latLineBase, .useGlyphPathBounds)
    var latAsc: CGFloat = 0, latDesc: CGFloat = 0
    _ = CTLineGetTypographicBounds(latLineBase, &latAsc, &latDesc, nil)
    let latH = latBoundsBase.isEmpty ? max(1, latAsc + latDesc) : latBoundsBase.height

    let fit = min(1.0, min(maxAllowedH / max(1, mlTallH), maxAllowedH / max(1, latH)))
    let uniformSize = base * fit

    // Measure flat Malayalam body ("പടവ") and tall/deep references at the final uniform size.
    let mlAttrs = barRunAttributes(script: .malayalam, baseSize: uniformSize, color: .black, strong: false)
    let bodyLine = CTLineCreateWithAttributedString(
      NSAttributedString(string: "\u{0D2A}\u{0D1F}\u{0D35}", attributes: mlAttrs))
    let bodyImg = CTLineGetBoundsWithOptions(bodyLine, .useGlyphPathBounds)
    var bAsc: CGFloat = 0, bDesc: CGFloat = 0
    _ = CTLineGetTypographicBounds(bodyLine, &bAsc, &bDesc, nil)
    // Convert CoreText bottom-up glyph coordinates into UIKit flipped baseline-relative offsets.
    let bodyMidY: CGFloat = bodyImg.isEmpty ? ((bDesc - bAsc) * 0.5) : -bodyImg.midY

    let tallLine = CTLineCreateWithAttributedString(NSAttributedString(string: mlTallRef, attributes: mlAttrs))
    let tallImg = CTLineGetBoundsWithOptions(tallLine, .useGlyphPathBounds)
    var tAsc: CGFloat = 0, tDesc: CGFloat = 0
    _ = CTLineGetTypographicBounds(tallLine, &tAsc, &tDesc, nil)
    var tallTop: CGFloat = tallImg.isEmpty ? -tAsc : -tallImg.maxY
    var tallBot: CGFloat = tallImg.isEmpty ? tDesc : -tallImg.minY

    let latAttrs = barRunAttributes(script: .latin, baseSize: uniformSize, color: .black, strong: false)
    let latFinalLine = CTLineCreateWithAttributedString(NSAttributedString(string: "Ag", attributes: latAttrs))
    let latFinalImg = CTLineGetBoundsWithOptions(latFinalLine, .useGlyphPathBounds)
    if !latFinalImg.isEmpty {
      tallTop = min(tallTop, -latFinalImg.maxY)
      tallBot = max(tallBot, -latFinalImg.minY)
    }

    var baseOffset = -bodyMidY
    let halfH = max(6, boxHeight * 0.5 - 1.5)
    let maxOffset = halfH - tallBot
    let minOffset = -halfH - tallTop
    if minOffset <= maxOffset {
      baseOffset = max(minOffset, min(maxOffset, baseOffset))
    } else {
      baseOffset = (minOffset + maxOffset) * 0.5
    }
    return (uniformSize, baseOffset, baseOffset + bodyMidY)
  }

  /// Draws a Suggest-bar text candidate centered horizontally at `cx` on the strip's shared
  /// typographic `baselineY`, centering `▸` indicators vertically on `bodyMidY`.
  func drawBarLabel(
    _ text: String,
    cx: CGFloat,
    baselineY: CGFloat,
    bodyMidY: CGFloat,
    size: CGFloat,
    color: UIColor,
    strong: Bool,
    in ctx: CGContext
  ) {
    guard !text.isEmpty else { return }
    let script = Self.scriptOfText(text)
    if script == nil {
      var x = cx - measureBarTextWidth(text, size: size, strong: strong) * 0.5
      let units = Array(text.utf16)
      var start = 0
      while start < units.count {
        let end = Self.runEnd(units, start: start)
        let sub = String(decoding: units[start..<end], as: UTF16.self)
        let rScript = Self.runScript(units, start: start, end: end)
        let attrs = barRunAttributes(script: rScript, baseSize: size, color: color, strong: strong)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: sub, attributes: attrs))
        let adv = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var drawY = baselineY
        if rScript == .greek && sub.contains("\u{25B8}") {
          let img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
          if !img.isEmpty {
            drawY = bodyMidY + img.midY
          }
        }
        ctx.saveGState()
        ctx.translateBy(x: x, y: drawY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        x += adv
        start = end
      }
      return
    }
    let resolved = script ?? .latin
    let attrs = barRunAttributes(script: resolved, baseSize: size, color: color, strong: strong)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    let adv = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    let drawX: CGFloat
    if resolved == .malayalam || resolved == .danda {
      let img = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
      drawX = !img.isEmpty ? (cx - img.midX) : (cx - adv * 0.5)
    } else {
      drawX = cx - adv * 0.5
    }
    ctx.saveGState()
    ctx.translateBy(x: drawX, y: baselineY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textMatrix = .identity
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
  }

  // MARK: - Suggest Bar Layout

  func updateSuggestionBarRects(width: CGFloat) {
    barLayoutWidth = width
    barLayoutDirty = false
    let barH = suggestionBarHeight()
    barChipRects.removeAll(keepingCapacity: true)
    barExpandRect = .zero
    barUndoRect = .zero
    guard width > 0 && barH > 0 else {
      barViewportLeft = 0
      barViewportRight = 0
      barScrollX = 0
      barMaxScrollX = 0
      return
    }

    let padX = sidePad + 2
    let padY: CGFloat = 3.5
    let innerL = padX
    let innerR = width - padX
    let preds = barPredictions()
    let liveBar = !lookPreview && !settingsOpen && preds != Self.previewSuggestions
    let showUndo = undoAvailable && liveBar
    let slotW: CGFloat = width >= 412 ? 38 : 30
    let slotGap: CGFloat = 4

    if preds.isEmpty {
      barViewportLeft = 0
      barViewportRight = 0
      barScrollX = 0
      barMaxScrollX = 0
      if showUndo && undoProminent {
        let pillW: CGFloat = 74
        barUndoRect = CGRect(
          x: max(innerL, innerR - pillW), y: padY,
          width: min(pillW, max(1, innerR - innerL)), height: max(1, barH - 2 * padY))
      }
      return
    }

    let count = preds.count
    let allEmoji = Self.areAllEmoji(preds)
    let altCount = (preds == visibleBarPredictions) ? visibleBarAltCount : 0
    let hasZoneDivider = altCount > 0 && altCount < count
    let hasHidden = (preds == visibleBarPredictions) && spacePredictions.count > count
    let chipGap: CGFloat = 4
    let emojiGap: CGFloat = 1
    let zoneGap: CGFloat = 10
    let ctrlDividerGap: CGFloat = 8
    let swapCueW: CGFloat = 15
    let minChipW: CGFloat = 52
    let emojiChipW: CGFloat = 32
    let boxH = max(16, barH - 2 * padY)
    let metrics = computeBarUniformMetrics(boxHeight: boxH)
    let uniformSize = metrics.uniformSize

    let showExpand =
      !allEmoji
      && (hasHidden || (preds == visibleBarPredictions ? spacePredictions.count > 1 : count > 1))
    let rightReserve: CGFloat
    if showExpand {
      rightReserve =
        liveBar
        ? (slotW * 2 + slotGap + ctrlDividerGap)
        : (slotW + (showUndo ? (slotW + slotGap) : 0) + ctrlDividerGap)
    } else {
      rightReserve = showUndo ? (slotW + ctrlDividerGap) : 0
    }
    let viewR = innerR - rightReserve
    let viewW = max(30, viewR - innerL)
    barViewportLeft = innerL
    barViewportRight = viewR
    let maxChipW = max(116, viewW * 0.92)

    var widths = [CGFloat](repeating: 0, count: count)
    var totalNaturalW: CGFloat = 0
    for i in 0..<count {
      let p = preds[i]
      let w: CGFloat
      if p.isEmoji {
        w = emojiChipW
      } else {
        let shown = Self.barChipLabel(p)
        let strong = isNextWordChip(p, altCount: altCount)
        let tw = measureBarTextWidth(shown, size: uniformSize, strong: strong)
        let extra: CGFloat = (i < altCount) || isSpaceChoiceChip(p, altCount: altCount) ? swapCueW : 0
        w = max(minChipW, min(maxChipW, tw + extra + 20))
      }
      widths[i] = w
      totalNaturalW += w
      if i > 0 {
        let pairEmoji = p.isEmoji && preds[i - 1].isEmoji
        totalNaturalW += (hasZoneDivider && i == altCount) ? zoneGap : (pairEmoji ? emojiGap : chipGap)
      }
    }

    if allEmoji && count > 0 {
      let evenW = max(32, min(38, (viewW - CGFloat(count - 1) * emojiGap) / CGFloat(count)))
      var x = innerL
      for _ in 0..<count {
        barChipRects.append(CGRect(x: x, y: padY, width: evenW, height: boxH))
        x += evenW + emojiGap
      }
      let contentRight = x - emojiGap
      barMaxScrollX = max(0, contentRight - viewR)
      barScrollX = max(0, min(barMaxScrollX, barScrollX))
    } else if count <= 3 && totalNaturalW <= viewW {
      // Surplus-only width sharing on 1 to 3 item bars so longer words are never squeezed.
      let nonEmojiCount = preds.reduce(0) { $0 + ($1.isEmoji ? 0 : 1) }
      let extraPer: CGFloat =
        (count > 1 && nonEmojiCount > 0)
        ? max(0, (viewW - totalNaturalW) / CGFloat(nonEmojiCount))
        : 0
      var x = innerL
      for i in 0..<count {
        let w: CGFloat =
          preds[i].isEmoji
          ? emojiChipW
          : (count == 1 ? min(viewW * 0.56, max(widths[0], 96)) : (widths[i] + extraPer))
        barChipRects.append(CGRect(x: x, y: padY, width: w, height: boxH))
        let nextPairEmoji = i + 1 < count && preds[i].isEmoji && preds[i + 1].isEmoji
        x += w + ((hasZoneDivider && i == altCount - 1) ? zoneGap : (nextPairEmoji ? emojiGap : chipGap))
      }
      barMaxScrollX = 0
      barScrollX = 0
    } else {
      var x = innerL
      for i in 0..<count {
        if i > 0 {
          let pairEmoji = preds[i].isEmoji && preds[i - 1].isEmoji
          x += (hasZoneDivider && i == altCount) ? zoneGap : (pairEmoji ? emojiGap : chipGap)
        }
        let w = widths[i]
        barChipRects.append(CGRect(x: x, y: padY, width: w, height: boxH))
        x += w
      }
      barMaxScrollX = max(0, x - viewR)
      barScrollX = max(0, min(barMaxScrollX, barScrollX))
    }

    if showExpand {
      barExpandRect = CGRect(x: innerR - slotW, y: padY, width: slotW, height: boxH)
    }
    if showUndo {
      let undoR = showExpand ? (innerR - slotW - slotGap) : innerR
      barUndoRect = CGRect(x: undoR - slotW, y: padY, width: slotW, height: boxH)
    }
  }

  func hitSuggestionBarSlot(at pt: CGPoint) -> Int {
    guard !visibleBarPredictions.isEmpty,
      pt.x >= barViewportLeft - 2 && pt.x <= barViewportRight + 2
    else { return -1 }
    let sx = pt.x + barScrollX
    for (i, r) in barChipRects.enumerated() where !r.isEmpty {
      if sx >= r.minX - 2 && sx <= r.maxX + 2 {
        return i
      }
    }
    return -1
  }

  // MARK: - Suggest Bar Touch Handling

  func beginBarTouch(at pt: CGPoint) {
    touchRawYAnchored = false
    updateSuggestionBarRects(width: bounds.width)
    touchMode = .barTouch
    barDownPt = pt
    barScrollStartX = barScrollX
    barExpandActive = false
    barUndoActive = false
    activeBarSlot = -1

    if !barExpandRect.isEmpty && pt.x >= barExpandRect.minX - 2 && pt.x <= bounds.width {
      barExpandActive = true
      performKeyHaptic()
    } else if !barUndoRect.isEmpty
      && (barUndoRect.insetBy(dx: -3, dy: -3).contains(pt)
        || (barExpandRect.isEmpty && pt.x >= barUndoRect.minX - 2 && pt.x <= bounds.width))
    {
      barUndoActive = true
      performKeyHaptic()
    } else {
      activeBarSlot = hitSuggestionBarSlot(at: pt)
      if activeBarSlot >= 0 {
        performKeyHaptic()
        barLongPressTimer?.invalidate()
        let delay = TimeInterval(settings.longPressSpeed.pickerDelayMs) / 1000.0
        barLongPressTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) {
          [weak self] _ in
          self?.handleBarLongPressFired()
        }
      }
    }
    setNeedsDisplay()
  }

  func moveBarTouch(to pt: CGPoint) {
    let slop: CGFloat = 8
    let barH = suggestionBarHeight()
    let dx = pt.x - barDownPt.x
    let dy = pt.y - barDownPt.y
    if barUndoActive {
      let hitRightEdgeUndo =
        barExpandRect.isEmpty && pt.x >= barUndoRect.minX - slop && pt.x <= bounds.width
        && pt.y >= -slop && pt.y <= barH + slop
      if !barUndoRect.insetBy(dx: -slop, dy: -slop).contains(pt) && !hitRightEdgeUndo {
        barUndoActive = false
        setNeedsDisplay()
      }
      return
    }
    // Pull down anywhere on the Suggest bar when 2+ suggestions exist to expand `spacePredPicker`.
    if touchMode != .barDrag
      && !barChipRects.isEmpty
      && !barExpandRect.isEmpty
      && spacePredictions.count > 1
      && dy >= 12
      && dy >= 1.35 * abs(dx)
    {
      if touchMode != .barPull {
        touchMode = .barPull
        barLongPressTimer?.invalidate()
        barLongPressTimer = nil
        activeBarSlot = -1
        barExpandActive = false
        setNeedsDisplay()
      }
      if dy >= 24 {
        let items = spacePredictions
        let target = barReplaceTarget
        touchMode = .idle
        barExpandActive = false
        activeBarSlot = -1
        pickerJustOpened = true
        performKeyHaptic()
        openSpacePredPicker(items: items, replaceTarget: target, attachAutoHw: true)
      }
      return
    }
    if touchMode == .barPull && dy < 12 {
      touchMode = .barTouch
      setNeedsDisplay()
    }
    if barExpandActive {
      if pt.x < barExpandRect.minX - slop || pt.x > barExpandRect.maxX + slop
        || pt.y < -slop || pt.y > barH + slop
      {
        barExpandActive = false
        setNeedsDisplay()
      }
      return
    }
    if barMaxScrollX > 0.5 {
      if touchMode != .barDrag && abs(dx) >= 8 && abs(dx) >= abs(dy) {
        touchMode = .barDrag
        barLongPressTimer?.invalidate()
        barLongPressTimer = nil
        activeBarSlot = -1
        setNeedsDisplay()
      }
      if touchMode == .barDrag {
        let nextX = max(0, min(barMaxScrollX, barScrollStartX - dx))
        if nextX != barScrollX {
          barScrollX = nextX
          setNeedsDisplay()
        }
        return
      }
    }
    if activeBarSlot >= 0 && activeBarSlot < barChipRects.count {
      let box = barChipRects[activeBarSlot]
      let visL = box.minX - barScrollX
      let visR = box.maxX - barScrollX
      if pt.x < visL - slop || pt.x > visR + slop || pt.y < -slop || pt.y > barH + slop {
        barLongPressTimer?.invalidate()
        barLongPressTimer = nil
        activeBarSlot = -1
        setNeedsDisplay()
      }
    }
  }

  func endBarTouch() {
    let dragged = touchMode == .barDrag
    let expand = barExpandActive || touchMode == .barPull
    let undo = barUndoActive
    let slot = activeBarSlot
    cancelTouchState()
    if dragged { return }
    if undo {
      clearAutoGlideUndo()
      performKeyHaptic()
      delegate?.keyboardDidUseHintFeature(PhantomHint.undoEdit)
      delegate?.keyboardDidTapUndo()
    } else if expand && spacePredictions.count > 1 {
      if writing.hwActive { writing.closeHandwriting() }
      performKeyHaptic()
      openSpacePredPicker(items: spacePredictions, replaceTarget: barReplaceTarget, attachAutoHw: true)
    } else if slot >= 0 && slot < visibleBarPredictions.count {
      let picked = visibleBarPredictions[slot]
      clearAutoGlideUndo()
      if picked.isEmoji {
        delegate?.keyboardDidCommitEmoji(picked.text)
      } else {
        delegate?.keyboardDidCommitSpacePrediction(picked)
      }
    }
  }

  private func handleBarLongPressFired() {
    guard touchMode == .barTouch, !previewOnly,
      activeBarSlot >= 0 && activeBarSlot < visibleBarPredictions.count
    else { return }
    let pred = visibleBarPredictions[activeBarSlot]
    if pred.isEmoji || Self.isPickerPunctuation(pred) || pred.text.isEmpty {
      handleCandidateLongPress(
        target: nil, tuneCand: nil, spacePred: nil, spacePool: [], fromBar: true)
      return
    }
    let target: String? = (!pred.isPrefixGroup && (!pred.attach || pred.replaceWord)) ? pred.text : nil
    handleCandidateLongPress(
      target: target, tuneCand: nil, spacePred: pred, spacePool: visibleBarPredictions, fromBar: true)
  }

  // MARK: - Suggest Bar Drawing

  func drawSuggestionBar(in ctx: CGContext, barTop: CGFloat) {
    let width = bounds.width
    let barH = suggestionBarHeight()
    guard width > 0 && barH > 0 else { return }
    if barLayoutDirty || abs(barLayoutWidth - width) > 0.5 {
      updateSuggestionBarRects(width: width)
    }

    let preds = barPredictions()
    let count = min(barChipRects.count, preds.count)
    let dark = isDarkMode
    let stripBg = palette.barBg
    let pillR: CGFloat = 7
    let divColor = KeyboardSettings.blend(stripBg, palette.barInk, t: dark ? 0.16 : 0.12)

    ctx.saveGState()
    ctx.translateBy(x: 0, y: barTop)

    let barAlpha: CGFloat =
      (settings.hasBackgroundVisual(dark: dark) && settings.colorSlot(.bar, dark: dark) == 0)
      ? max(0.76, CGFloat(settings.keyOpacity) / 100.0)
      : 1.0
    ctx.setFillColor((barAlpha < 0.999 ? stripBg.withAlphaComponent(barAlpha) : stripBg).cgColor)
    ctx.fill(CGRect(x: 0, y: 1, width: width, height: max(0, barH - 1)))
    ctx.setFillColor(palette.topBorder.cgColor)
    ctx.fill(CGRect(x: 0, y: barH - 0.75, width: width, height: 0.75))

    // Clipped horizontally scrollable chips viewport.
    ctx.saveGState()
    ctx.clip(
      to: CGRect(
        x: barViewportLeft, y: 1,
        width: max(0, barViewportRight - barViewportLeft), height: max(0, barH - 2)))
    ctx.translateBy(x: -barScrollX, y: 0)

    let altCount = (preds == visibleBarPredictions) ? visibleBarAltCount : 0
    let hasZoneDivider = altCount > 0 && altCount < count
    let zoneDivColor = KeyboardSettings.blend(palette.tray, palette.trayInk, t: dark ? 0.28 : 0.22)
    let chipBoxH = count > 0 ? barChipRects[0].height : max(16, barH - 7)
    let metrics = computeBarUniformMetrics(boxHeight: chipBoxH)
    let uniformBarSize = metrics.uniformSize
    let barBaselineOffset = metrics.baselineOffset
    let barBodyMidOffset = metrics.bodyMidOffset

    for i in 0..<count {
      let box = barChipRects[i]
      if box.isEmpty { continue }
      let visL = box.minX - barScrollX
      let visR = box.maxX - barScrollX
      if visR < barViewportLeft - 2 || visL > barViewportRight + 2 { continue }

      let pred = preds[i]
      let pressed = touchMode != .barDrag && activeBarSlot == i
      let isReplaceChip = i < altCount
      let isLeadPill = altCount == 0 && i == 0 && !pred.isEmoji

      if hasZoneDivider && i == altCount {
        let prevBox = barChipRects[i - 1]
        let divX = (prevBox.maxX + box.minX) * 0.5
        ctx.setFillColor(zoneDivColor.cgColor)
        ctx.fill(CGRect(x: divX - 0.55, y: box.minY + 3.5, width: 1.1, height: max(1, box.height - 7)))
      }

      let labelColor: UIColor
      if isReplaceChip {
        let bgMix: CGFloat = dark ? (i == 0 ? 0.22 : 0.13) : (i == 0 ? 0.12 : 0.06)
        let borderMix: CGFloat = dark ? (i == 0 ? 0.38 : 0.22) : (i == 0 ? 0.28 : 0.16)
        let bg = pressed ? palette.keyPressed : KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: bgMix)
        ctx.setFillColor(bg.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
        ctx.fillPath()
        if !pressed {
          ctx.setStrokeColor(KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: borderMix).cgColor)
          ctx.setLineWidth(0.75)
          ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
          ctx.strokePath()
        }
        labelColor = palette.ink
      } else if isNextWordChip(pred, altCount: altCount) {
        let bg = pressed ? palette.keyPressed : palette.accentBg
        ctx.setFillColor(bg.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
        ctx.fillPath()
        if !pressed {
          ctx.setStrokeColor(KeyboardSettings.blend(palette.accentBg, palette.accentInk, t: 0.14).cgColor)
          ctx.setLineWidth(0.75)
          ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
          ctx.strokePath()
        }
        labelColor = pressed ? palette.ink : palette.accentInk
      } else if pred.isPrefixGroup {
        let bg =
          pressed
          ? palette.keyPressed
          : KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: dark ? 0.16 : 0.09)
        ctx.setFillColor(bg.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
        ctx.fillPath()
        if !pressed {
          ctx.setStrokeColor(
            KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: dark ? 0.34 : 0.24).cgColor)
          ctx.setLineWidth(0.75)
          ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
          ctx.strokePath()
        }
        labelColor = palette.ink
      } else if isLeadPill {
        // Subtle pill border for the leading suggestion (never an underline that could collide
        // with sub-base Malayalam vowel signs like ◌ൂ [U+0D42]), subordinate to solid Space-accept.
        let bg =
          pressed
          ? palette.keyPressed
          : KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: dark ? 0.14 : 0.08)
        ctx.setFillColor(bg.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
        ctx.fillPath()
        if !pressed {
          ctx.setStrokeColor(
            KeyboardSettings.blend(palette.keyBg, palette.accentBg, t: dark ? 0.36 : 0.28).cgColor)
          ctx.setLineWidth(0.75)
          ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
          ctx.strokePath()
        }
        labelColor = palette.ink
      } else {
        if pressed {
          ctx.setFillColor(palette.keyPressed.cgColor)
          ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
          ctx.fillPath()
        } else if i > 0
          && (altCount == 0 || i > altCount)
          && !(altCount == 0 && i == 1 && !preds[0].isEmoji)
          && !(pred.isEmoji && preds[i - 1].isEmoji)
          && !isNextWordChip(preds[i - 1], altCount: altCount)
          && !preds[i - 1].isPrefixGroup
        {
          let prevBox = barChipRects[i - 1]
          let divX = (prevBox.maxX + box.minX) * 0.5
          ctx.setFillColor(divColor.cgColor)
          ctx.fill(CGRect(x: divX - 0.4, y: box.minY + 5, width: 0.8, height: max(1, box.height - 10)))
        }
        labelColor =
          pressed
          ? palette.ink
          : ((altCount == 0 && i == 0) ? palette.barInk : palette.barMutedInk)
      }

      let spaceCue = isSpaceChoiceChip(pred, altCount: altCount)
      let chipText = Self.barChipLabel(pred)
      let isStrong = isNextWordChip(pred, altCount: altCount)

      if pred.isEmoji {
        drawFittedCenteredLabel(
          chipText,
          in: box,
          baseSize: 17.5,
          maxWidth: box.width - 4,
          maxHeight: box.height - 4,
          color: labelColor,
          strong: false,
          in: ctx
        )
      } else {
        let baselineY = box.midY + barBaselineOffset
        let bodyMidY = box.midY + barBodyMidOffset
        if isReplaceChip || spaceCue {
          let iconW: CGFloat = 9.5
          let iconGap: CGFloat = 3.5
          let maxTextW = max(12, box.width - 10 - iconW - iconGap)
          var drawSize = uniformBarSize
          var tw = measureBarTextWidth(chipText, size: drawSize, strong: isStrong)
          if tw > maxTextW && tw > 0 {
            drawSize = uniformBarSize * (maxTextW / tw)
            tw = measureBarTextWidth(chipText, size: drawSize, strong: isStrong)
          }
          let groupL = box.midX - (iconW + iconGap + tw) * 0.5
          let cueColor: UIColor
          if spaceCue {
            cueColor = (pressed ? palette.ink : palette.accentInk).withAlphaComponent(0.85)
          } else {
            cueColor = KeyboardSettings.blend(
              palette.mutedInk, palette.accentBg, t: dark ? 0.32 : 0.25)
          }
          let spaceCueCy = baselineY - iconW * 0.30
          if spaceCue {
            // Trailing `␣` ("സ്കൂൾ ␣") for pending Space auto-accept.
            drawBarLabel(
              chipText, cx: groupL + tw * 0.5, baselineY: baselineY, bodyMidY: bodyMidY,
              size: drawSize, color: labelColor, strong: isStrong, in: ctx)
            KeyIconPainter.drawSpaceCue(
              in: ctx, center: CGPoint(x: groupL + tw + iconGap + iconW * 0.5, y: spaceCueCy),
              width: iconW, color: cueColor)
          } else {
            KeyIconPainter.drawSwapCue(
              in: ctx, center: CGPoint(x: groupL + iconW * 0.5, y: bodyMidY),
              width: iconW, color: cueColor)
            drawBarLabel(
              chipText, cx: groupL + iconW + iconGap + tw * 0.5, baselineY: baselineY,
              bodyMidY: bodyMidY, size: drawSize, color: labelColor, strong: isStrong, in: ctx)
          }
        } else {
          let maxTextW = max(12, box.width - 10)
          var drawSize = uniformBarSize
          let tw = measureBarTextWidth(chipText, size: drawSize, strong: isStrong)
          if tw > maxTextW && tw > 0 {
            drawSize = uniformBarSize * (maxTextW / tw)
          }
          drawBarLabel(
            chipText, cx: box.midX, baselineY: baselineY, bodyMidY: bodyMidY,
            size: drawSize, color: labelColor, strong: isStrong, in: ctx)
        }
      }
    }
    ctx.restoreGState()

    drawHorizontalStripFadesAndThumb(
      in: ctx,
      viewL: barViewportLeft,
      viewR: barViewportRight,
      fadeTop: 1,
      bottom: barH,
      scrollX: barScrollX,
      maxScrollX: barMaxScrollX,
      baseStripColor: stripBg,
      showThumb: barScrollX > 1 || touchMode == .barDrag
    )

    if count > 0 && (!barUndoRect.isEmpty || !barExpandRect.isEmpty) {
      let ctrlLeft = !barUndoRect.isEmpty ? barUndoRect.minX : barExpandRect.minX
      let sepX = ctrlLeft - 4.4
      if sepX > barViewportLeft + 8 {
        ctx.setFillColor(zoneDivColor.cgColor)
        ctx.fill(CGRect(x: sepX, y: 6, width: 0.8, height: max(1, barH - 12)))
      }
    }

    let barBtnBorder = KeyboardSettings.blend(stripBg, palette.barInk, t: dark ? 0.30 : 0.28)
    if !barUndoRect.isEmpty {
      let undoOnlyPill = count == 0
      let undoAccentIcon = !undoOnlyPill && undoProminent && Self.areAllEmoji(preds)
      let uBg =
        barUndoActive
        ? palette.keyPressed
        : ((undoOnlyPill || undoAccentIcon)
          ? palette.accentBg
          : KeyboardSettings.blend(stripBg, palette.barInk, t: dark ? 0.12 : 0.07))
      ctx.setFillColor(uBg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: barUndoRect, cornerRadius: pillR).cgPath)
      ctx.fillPath()
      if !undoOnlyPill && !undoAccentIcon && !barUndoActive {
        ctx.setStrokeColor(barBtnBorder.cgColor)
        ctx.setLineWidth(0.85)
        ctx.addPath(UIBezierPath(roundedRect: barUndoRect, cornerRadius: pillR).cgPath)
        ctx.strokePath()
      }
      let uFg =
        barUndoActive
        ? palette.ink
        : ((undoOnlyPill || undoAccentIcon) ? palette.accentInk : palette.barMutedInk)
      if undoOnlyPill && barUndoRect.width >= 56 {
        let iconW: CGFloat = 12
        let iconGap: CGFloat = 4
        let tw = measureVisualWidth("Undo", size: 12.5, strong: true)
        let groupL = barUndoRect.midX - (iconW + iconGap + tw) * 0.5
        KeyIconPainter.drawUndoCue(
          in: ctx, center: CGPoint(x: groupL + iconW * 0.5, y: barUndoRect.midY),
          size: iconW, color: uFg)
        drawFittedCenteredLabel(
          "Undo",
          in: CGRect(x: groupL + iconW + iconGap, y: barUndoRect.minY, width: max(20, tw + 2), height: barUndoRect.height),
          baseSize: 12.5,
          maxWidth: barUndoRect.width - iconW - iconGap - 12,
          maxHeight: barUndoRect.height - 6,
          color: uFg,
          strong: true,
          in: ctx
        )
      } else {
        KeyIconPainter.drawUndoCue(
          in: ctx, center: CGPoint(x: barUndoRect.midX, y: barUndoRect.midY),
          size: 12.5, color: uFg)
      }
    }

    if !barExpandRect.isEmpty {
      let pullArmed = touchMode == .barPull
      let expPressed = barExpandActive || pullArmed
      let expBg =
        pullArmed
        ? palette.accentBg
        : (expPressed
          ? palette.keyPressed
          : KeyboardSettings.blend(stripBg, palette.barInk, t: dark ? 0.12 : 0.07))
      ctx.setFillColor(expBg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: barExpandRect, cornerRadius: pillR).cgPath)
      ctx.fillPath()
      if !pullArmed && !expPressed {
        ctx.setStrokeColor(barBtnBorder.cgColor)
        ctx.setLineWidth(0.85)
        ctx.addPath(UIBezierPath(roundedRect: barExpandRect, cornerRadius: pillR).cgPath)
        ctx.strokePath()
      }
      KeyIconPainter.drawExpandChevron(
        in: ctx,
        center: CGPoint(x: barExpandRect.midX, y: barExpandRect.midY),
        size: 4.5,
        color: pullArmed ? palette.accentInk : (expPressed ? palette.ink : palette.barMutedInk)
      )
    }

    ctx.restoreGState()
  }

  private func drawLinearStripFade(
    in ctx: CGContext,
    rect: CGRect,
    color: UIColor,
    leftToRightOpaque: Bool
  ) {
    guard rect.width > 0.5 && rect.height > 0.5 else { return }
    let clear = color.withAlphaComponent(0.0).cgColor
    let mid = color.withAlphaComponent(0.78).cgColor
    let solid = color.withAlphaComponent(1.0).cgColor
    let colors: [CGColor] = leftToRightOpaque ? [clear, mid, solid] : [solid, mid, clear]
    let locs: [CGFloat] = leftToRightOpaque ? [0.0, 0.68, 1.0] : [0.0, 0.32, 1.0]
    guard let grad = CGGradient(
      colorsSpace: Self.stripFadeColorSpace,
      colors: colors as CFArray,
      locations: locs
    ) else { return }
    ctx.saveGState()
    ctx.clip(to: rect)
    ctx.drawLinearGradient(
      grad,
      start: CGPoint(x: rect.minX, y: rect.midY),
      end: CGPoint(x: rect.maxX, y: rect.midY),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
  }

  /// Smooth horizontal edge fades (tapering to full strip opacity so clipped chips never collide
  /// visibly with right-side buttons) and an optional thin bottom scroll thumb shown while scrolling.
  func drawHorizontalStripFadesAndThumb(
    in ctx: CGContext,
    viewL: CGFloat,
    viewR: CGFloat,
    fadeTop: CGFloat,
    bottom: CGFloat,
    scrollX: CGFloat,
    maxScrollX: CGFloat,
    baseStripColor: UIColor,
    showThumb: Bool = true
  ) {
    let h = max(0, bottom - 1.5 - fadeTop)
    let viewW = max(0, viewR - viewL)
    if scrollX > 0.5 && h > 0 && viewW > 8 {
      let fadeW = min(16, viewW * 0.30)
      drawLinearStripFade(
        in: ctx,
        rect: CGRect(x: viewL, y: fadeTop, width: fadeW, height: h),
        color: baseStripColor,
        leftToRightOpaque: false
      )
    }
    if scrollX < maxScrollX - 0.5 && h > 0 && viewW > 8 {
      let fadeW = min(24, viewW * 0.35)
      drawLinearStripFade(
        in: ctx,
        rect: CGRect(x: viewR - fadeW, y: fadeTop, width: fadeW, height: h),
        color: baseStripColor,
        leftToRightOpaque: true
      )
    }
    if showThumb && maxScrollX > 1 {
      let trackH: CGFloat = 1.25
      let trackTop = bottom - 1.6
      let trackW = max(16, viewR - viewL)
      let trackR = trackH * 0.5
      let trackRect = CGRect(x: viewL, y: trackTop, width: trackW, height: trackH)
      ctx.setFillColor(palette.indicatorTrack.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: trackRect, cornerRadius: trackR).cgPath)
      ctx.fillPath()

      let contentW = trackW + maxScrollX
      let thumbW = max(22, trackW * (trackW / max(1, contentW)))
      let frac = scrollX / maxScrollX
      let thumbRect = CGRect(x: viewL + frac * (trackW - thumbW), y: trackTop, width: thumbW, height: trackH)
      ctx.setFillColor(palette.indicator.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: thumbRect, cornerRadius: trackR).cgPath)
      ctx.fillPath()
    }
  }
}
