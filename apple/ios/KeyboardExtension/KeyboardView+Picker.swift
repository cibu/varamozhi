import CoreGraphics
import UIKit

// MARK: - Candidate Pickers, Akshara Equalizer, ML Grid & Visual Emoji Picker (v1.65.6..v1.65.11)

extension KeyboardView {
  /// Punctuations not already on the primary alpha pane (`. ? , : -` are omitted).
  static let pickerPunctChars = "!\u{2026};\""

  static let pickerPunctItems: [SpacePrediction] = {
    pickerPunctChars.enumerated().map { idx, ch in
      let s = String(ch)
      return SpacePrediction(text: s, deleteLeft: 0, attach: true, display: s, score: 360 + idx)
    }
  }()

  static func isPickerPunctuation(_ p: SpacePrediction?) -> Bool {
    guard let p, !p.isEmoji, p.attach, !p.replaceWord, !p.isPrefixGroup, p.deleteLeft == 0,
      p.text.count == 1, let ch = p.text.first
    else { return false }
    return pickerPunctChars.contains(ch)
  }

  static func truncateHeaderWord(_ word: String, maxChars: Int) -> String {
    guard word.count > maxChars else { return word }
    return String(word.prefix(max(1, maxChars - 1))) + "\u{2026}"
  }

  func isCandidatePickerPage() -> Bool {
    page == .glidePicker || page == .spacePredPicker || page == .emoji
  }

  func isAnyPickerPage() -> Bool {
    page == .mlPicker || isCandidatePickerPage()
  }

  /// True when candidate list/tree action buttons dock at the top-right of Row 0.
  func pickerControlsTopRight() -> Bool {
    (page == .spacePredPicker || page == .glidePicker) && !(glideTuneMode && glideSlotTuner != nil)
  }

  func hasPickerTopStrip() -> Bool {
    page == .spacePredPicker && !(glideTuneMode && glideSlotTuner != nil) && !pickerTopStripItems.isEmpty
  }

  static func isPickerControlCode(_ code: KeyCode) -> Bool {
    switch code {
    case .pickerClose, .glideJoinToggle, .glideTune, .glideBack, .pickerUndo, .glideSlotAccept:
      return true
    default:
      return false
    }
  }

  static func isSectionHeaderRow(_ row: [Key]) -> Bool {
    (row.count == 1 && row[0].code == .sectionHeader)
      || (row.count == 2 && row[0].code == .sectionHeader && row[1].code == .spacer)
  }

  static func isInlineSectionStartRow(_ row: [Key]) -> Bool {
    guard let first = row.first else { return false }
    return first.code == .sectionHeader && first.inlineSectionHeader
  }

  static func isTunerOptionRow(_ row: [Key]) -> Bool {
    row.contains { $0.code == .glideSlotOpt }
  }

  func resetPickerScroll() {
    scrollRows.removeAll(keepingCapacity: true)
    pickerControls.removeAll(keepingCapacity: true)
    pickerTopStripItems.removeAll(keepingCapacity: true)
    pickerTopStripRects.removeAll(keepingCapacity: true)
    pickerTopStripPunctCount = 0
    pickerTopStripScrollX = 0
    pickerTopStripMaxScrollX = 0
    pickerTopStripPressed = -1
    pickerTopStripTouching = false
    pickerTopStripDragging = false
    pickerScrollable = false
    pickerScrollY = 0
    pickerMaxScrollY = 0
    if isPickerScrolling() {
      touchMode = .idle
    }
    pickerTouchInViewport = false
    tunerScrollX = 0
    tunerMaxScrollX = 0
  }

  func clearGlideAltHw() {
    glideAltHwResult = .empty
    glideAltHwStroke0 = nil
    writing.glideHwChipRects.removeAll(keepingCapacity: true)
    writing.glideHwPencilRect = .zero
    writing.glideHwStripRect = .zero
    writing.glideHwTouching = false
    writing.glideHwPressed = -2
    glideAltHwReplacesAutoCommit = false
  }

  // MARK: - Opening & Closing Pickers

  func openGlidePicker(
    _ result: GlideDecoder.Result,
    attachMode: Bool,
    stroke0: HandwritingRecognizer.Stroke? = nil,
    altHw: HandwritingRecognizer.Result? = nil,
    snapshot: GlideStrokeSnapshot? = nil
  ) {
    let hadBarSpace = reservesBarHeight()
    clearGlidePickerAssist(clearStroke: true)
    glideStrokeSnapshot = snapshot
    glideResult = result
    glideCanAttach = !result.join.isEmpty && !result.space.isEmpty
    glideAttachMode = attachMode
    glideCandidates = glideAttachMode ? result.join : result.space
    refreshGlideSlotTuner()
    glideAltHwResult = altHw ?? .empty
    glideAltHwStroke0 = stroke0
    writing.glideHwTouching = false
    writing.glideHwPressed = -2
    glideAltHwReplacesAutoCommit = false
    activeSpacePickerItems = []
    activeSpacePickerReplaceTarget = ""
    spacePickerIncludesBarHeight = hadBarSpace
    page = .glidePicker
    pickerScrollY = 0
    finishPageChange(hadBarSpace: hadBarSpace)
  }

  func openSpacePredPicker(
    items: [SpacePrediction], replaceTarget: String, attachAutoHw: Bool
  ) {
    let hadBarSpace = reservesBarHeight()
    dismissPendingForget()
    if attachAutoHw {
      delegate?.keyboardDidUseHintFeature(PhantomHint.pullSuggest)
    }
    let hasReplace = !items.isEmpty && Self.isReplaceAlternate(items[0])
    if attachAutoHw
      && hasReplace
      && lastAutoGlideHwPlausible
      && !(lastAutoGlideAltHw?.isEmpty ?? true)
    {
      glideAltHwResult = lastAutoGlideAltHw ?? .empty
      glideAltHwStroke0 = lastAutoGlideStroke0
      glideAltHwReplacesAutoCommit = true
      writing.glideHwTouching = false
      writing.glideHwPressed = -2
    } else {
      clearGlideAltHw()
    }
    activeSpacePickerItems = PrefixGroupClusterer.clusterSpacePredictions(items)
    activeSpacePickerReplaceTarget = replaceTarget
    glideResult = .empty
    glideCandidates = []
    glideCanAttach = false
    glideAttachMode = false
    spacePickerIncludesBarHeight = hadBarSpace
    page = .spacePredPicker
    pickerScrollY = 0
    pickerTopStripScrollX = 0
    finishPageChange(hadBarSpace: hadBarSpace)
  }

  func closeSpacePredPicker() {
    clearGlidePickerAssist(clearStroke: false)
    clearGlideAltHw()
    if page == .spacePredPicker || !activeSpacePickerItems.isEmpty {
      let hadBarSpace = reservesBarHeight()
      page = .alpha
      pickerJustOpened = false
      activeSpacePickerItems = []
      activeSpacePickerReplaceTarget = ""
      resetPickerScroll()
      finishPageChange(hadBarSpace: hadBarSpace)
    }
  }

  func openEmojiPicker() {
    let hadBarSpace = reservesBarHeight()
    dismissPendingForget()
    clearGlidePickerAssist(clearStroke: false)
    clearGlideAltHw()
    writing.closeHandwriting()
    delegate?.keyboardDidUseHintFeature(PhantomHint.emojiPicker)
    spacePickerIncludesBarHeight = hadBarSpace
    page = .emoji
    pickerScrollY = 0
    finishPageChange(hadBarSpace: hadBarSpace)
  }

  // MARK: - Equalizer (GlideSlotTuner) State, Anchor Set-Cover & Live Preview

  func clearGlidePickerAssist(clearStroke: Bool) {
    glidePrefixStack.removeAll(keepingCapacity: true)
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
    if clearStroke {
      glideStrokeSnapshot = nil
    }
    dismissPendingForget()
  }

  func currentGlideFrameCandidates() -> [GlideDecoder.Candidate] {
    glidePrefixStack.last?.candidates ?? glideCandidates
  }

  func currentGlidePrefix() -> String {
    glidePrefixStack.last?.prefix ?? ""
  }

  func refreshGlideSlotTuner() {
    let pool = currentGlideFrameCandidates()
    let pageRows = computeTunerPageRows(includesBarHeight: false, headerRows: 1)
    var t = GlideSlotTuner.build(pool, explicitAnchor: nil, targetOptions: pageRows, prefixAligned: false)
    if t == nil && !glidePrefixStack.isEmpty {
      t = GlideSlotTuner.build(
        glideCandidates, explicitAnchor: nil, targetOptions: pageRows, prefixAligned: false)
    }
    glideSlotTuner = t
    activeTunerScorer = nil
    glideTunerPool = []
    tunerAnchors = []
    tunerHeaderRows = 1
    tunerHeaderDividerY = -1
    tunerPrefixMode = false
    if t == nil {
      glideTuneMode = false
      clearGlideTunerPreview()
    }
  }

  func syncGlideTunerPreview() {
    guard glideTuneMode, let tuner = glideSlotTuner, tuner.supportsLivePreview, !previewOnly else {
      clearGlideTunerPreview()
      return
    }
    let assembled = tuner.assembledCandidate()
    let delL =
      spaceTunerSource != nil
      ? max(0, spaceTunerSource!.deleteLeft)
      : max(0, assembled.deleteLeft)
    let delR = spaceTunerSource != nil ? max(0, spaceTunerSource!.deleteRight) : 0
    let att = spaceTunerSource != nil ? spaceTunerSource!.attach : assembled.attach
    let rep = spaceTunerSource?.replaceWord ?? false
    glideTunerPreviewActive = true
    delegate?.keyboardDidPreviewEqualizer(
      text: assembled.text, deleteLeft: delL, deleteRight: delR, attach: att, replaceWord: rep)
  }

  func clearGlideTunerPreview() {
    if glideTunerPreviewActive {
      glideTunerPreviewActive = false
      delegate?.keyboardDidCancelEqualizer()
    }
  }

  private func tunerUnitWidth() -> CGFloat {
    let width = bounds.width > 0 ? bounds.width : 390
    return max(28, (width - 2 * sidePad) / 10.0)
  }

  private func pickerControlsSpan(unitW: CGFloat) -> CGFloat {
    guard !pickerControls.isEmpty else { return 0 }
    let sum = pickerControls.reduce(CGFloat(0)) { $0 + $1.weight }
    let gaps = max(0, pickerControls.count - 1)
    return sum + (CGFloat(gaps) * 4 + 5) / max(1, unitW)
  }

  private func tunerTopControlsSpan(showBack: Bool, unitW: CGFloat) -> CGFloat {
    let sum = (showBack ? Self.tunerCtrlBackW : 0) + Self.tunerCtrlAcceptW + Self.tunerCtrlCloseW
    let gaps: CGFloat = showBack ? 2 : 1
    return sum + (gaps * 4 + 5) / max(1, unitW)
  }

  static func findSpacePredForTunerCand(
    _ cand: GlideDecoder.Candidate, rawPool: [SpacePrediction]
  ) -> SpacePrediction? {
    var attachMatch: SpacePrediction?
    var textMatch: SpacePrediction?
    for sp in rawPool where cand.text == sp.text {
      let del = max(0, sp.deleteLeft) + max(0, sp.deleteRight)
      if sp.attach == cand.attach && del == cand.deleteLeft {
        return sp
      }
      if sp.attach == cand.attach && attachMatch == nil { attachMatch = sp }
      if textMatch == nil { textMatch = sp }
    }
    return attachMatch ?? textMatch
  }

  func tunerRoleFor(
    _ cand: GlideDecoder.Candidate?,
    sourceOverride: SpacePrediction?,
    rawPoolOverride: [SpacePrediction],
    isSelected: Bool
  ) -> TunerRole {
    if let src = sourceOverride {
      if isSelected {
        if src.replaceWord { return .swap }
        return src.attach ? .sandhi : .next
      }
      if let cand, let sp = Self.findSpacePredForTunerCand(cand, rawPool: rawPoolOverride) {
        return sp.replaceWord ? .swap : (sp.attach ? .sandhi : .next)
      }
      if cand?.attach == true { return .sandhi }
      return src.replaceWord ? .swap : .next
    }
    if glideAttachMode || cand?.attach == true { return .sandhi }
    return .next
  }

  func tunerHeaderLabel(_ text: String, role: TunerRole) -> String {
    role == .sandhi ? ("+" + text) : text
  }

  func tunerHeaderExtraCuePx(role: TunerRole) -> CGFloat {
    (role == .swap || role == .next) ? 12.5 : 0
  }

  private func computeTunerHeaderRowCount(
    selectedCand: GlideDecoder.Candidate,
    anchors: [GlideDecoder.Candidate],
    sourceOverride: SpacePrediction?,
    rawPoolOverride: [SpacePrediction],
    showBack: Bool,
    unitW: CGFloat
  ) -> Int {
    guard !anchors.isEmpty else { return 1 }
    let row0Budget = max(2.5, 10.0 - tunerTopControlsSpan(showBack: showBack, unitW: unitW))
    let selRole = tunerRoleFor(
      selectedCand, sourceOverride: sourceOverride, rawPoolOverride: rawPoolOverride, isSelected: true)
    let selLabel = tunerHeaderLabel(selectedCand.text, role: selRole)
    let selTextW = measureVisualWidth(selLabel, size: Self.candidateTextPt + 0.5, strong: true)
    var used0 = max(1.45, min(row0Budget, (selTextW + tunerHeaderExtraCuePx(role: selRole) + 16) / unitW))
    for a in anchors {
      let aRole = tunerRoleFor(
        a, sourceOverride: sourceOverride, rawPoolOverride: rawPoolOverride, isSelected: false)
      let lbl = tunerHeaderLabel(a.text, role: aRole)
      let w = max(
        1.30,
        min(4.6, (measureVisualWidth(lbl, size: Self.candidateTextPt, strong: false) + tunerHeaderExtraCuePx(role: aRole) + 14) / unitW))
      if used0 + w > row0Budget + 0.25 {
        return 2
      }
      used0 += w
    }
    return 1
  }

  func computeTunerPageRows(includesBarHeight: Bool, headerRows: Int) -> Int {
    let baseRowH = Self.candidateRowHeightPt
    let minOptRowH: CGFloat = 33.5
    let extraH: CGFloat =
      includesBarHeight ? max(0, Self.suggestionBarHeightPt - max(0, topPad - 1.5)) : 0
    let availH = max(100, CGFloat(geo.height) - topPadTrim() + extraH - 2 - bottomPad)
    let hdr = max(1, min(2, headerRows))
    let divider: CGFloat = 5
    let optAvailH = max(60, availH - CGFloat(hdr) * baseRowH - divider)
    return max(4, min(GlideSlotTuner.maxPageOptions, Int(floor((optAvailH + 0.5) / minOptRowH))))
  }

  private func createTunerScorer(
    anchor: GlideDecoder.Candidate,
    deleteLeft: Int,
    attach: Bool,
    stroke: GlideStrokeSnapshot?
  ) -> GlideSlotWordScorer? {
    delegate?.keyboardDidCreateEqualizerScorer(
      anchor: anchor, deleteLeft: deleteLeft, attach: attach, strokeSnapshot: stroke)
  }

  func buildTunerAndAnchors(
    pool: [GlideDecoder.Candidate],
    cand: GlideDecoder.Candidate,
    includesBarHeight: Bool,
    prefixMode: Bool,
    sourceOverride: SpacePrediction?,
    rawPoolOverride: [SpacePrediction],
    showBack: Bool,
    scorer: GlideSlotWordScorer?
  ) -> (tuner: GlideSlotTuner, anchors: [GlideDecoder.Candidate], headerRows: Int)? {
    let rows1 = computeTunerPageRows(includesBarHeight: includesBarHeight, headerRows: 1)
    guard var t = GlideSlotTuner.build(
      pool, explicitAnchor: cand, targetOptions: rows1, prefixAligned: prefixMode, scorer: scorer)
    else { return nil }
    let maxAnchorSlots = prefixMode ? GlideSlotTuner.maxPrefixSlots : GlideSlotTuner.maxExplicitSlots
    var alts = GlideSlotTuner.uncoveredAnchors(
      pool, currentTuner: t, maxAnchors: Self.maxTunerAnchors, maxSlots: maxAnchorSlots,
      targetOptions: rows1, prefixAligned: prefixMode, scorer: scorer)
    let hdrRows = computeTunerHeaderRowCount(
      selectedCand: cand, anchors: alts, sourceOverride: sourceOverride,
      rawPoolOverride: rawPoolOverride, showBack: showBack, unitW: tunerUnitWidth())
    if hdrRows >= 2 {
      let rows2 = computeTunerPageRows(includesBarHeight: includesBarHeight, headerRows: 2)
      if rows2 < rows1,
        let shorter = GlideSlotTuner.build(
          pool, explicitAnchor: cand, targetOptions: rows2, prefixAligned: prefixMode, scorer: scorer)
      {
        t = shorter
        alts = GlideSlotTuner.uncoveredAnchors(
          pool, currentTuner: t, maxAnchors: Self.maxTunerAnchors, maxSlots: maxAnchorSlots,
          targetOptions: rows2, prefixAligned: prefixMode, scorer: scorer)
      }
    }
    return (t, alts, hdrRows)
  }

  private func buildExplicitTuner(
    cand: GlideDecoder.Candidate,
    poolOverride: [GlideDecoder.Candidate]? = nil,
    prefixMode: Bool = false,
    scorer: GlideSlotWordScorer? = nil
  ) -> (tuner: GlideSlotTuner, anchors: [GlideDecoder.Candidate], headerRows: Int)? {
    let pool =
      (poolOverride != nil && !poolOverride!.isEmpty)
      ? poolOverride!
      : (!glideCandidates.isEmpty ? glideCandidates : currentGlideFrameCandidates())
    if let built = buildTunerAndAnchors(
      pool: pool, cand: cand, includesBarHeight: false, prefixMode: prefixMode,
      sourceOverride: nil, rawPoolOverride: [], showBack: true, scorer: scorer)
    {
      return built
    }
    if !prefixMode && !glidePrefixStack.isEmpty {
      return buildTunerAndAnchors(
        pool: currentGlideFrameCandidates(), cand: cand, includesBarHeight: false,
        prefixMode: false, sourceOverride: nil, rawPoolOverride: [], showBack: true, scorer: scorer)
    }
    return nil
  }

  /// Expands overlap-copied suffixes whose raw text starts with a combining sign (e.g. `ിൽ` with
  /// display `+ൻ്റിൽ`) into their clean akshara body (`ൻ്റിൽ`) with matching delete span.
  static func normalizeSpacePredForTuner(_ p: SpacePrediction?) -> SpacePrediction? {
    guard let p, !p.isEmoji, !isPickerPunctuation(p), !p.text.isEmpty else { return nil }
    if p.attach && !p.replaceWord,
      let firstU = p.text.utf16.first,
      PrefixGroupClusterer.isMalayalamCombining(firstU),
      p.display.hasPrefix("+")
    {
      let body = String(p.display.dropFirst())
      if body.hasSuffix(p.text) && body.utf16.count > p.text.utf16.count {
        let effDel = max(0, p.deleteLeft) + (body.utf16.count - p.text.utf16.count)
        return p.withTextAndDelete(body, deleteLeft: effDel)
      }
    }
    return p
  }

  static func toTunerCandidate(_ p: SpacePrediction?) -> GlideDecoder.Candidate? {
    guard let norm = normalizeSpacePredForTuner(p), !norm.isPrefixGroup else { return nil }
    return GlideDecoder.Candidate(
      text: norm.text,
      deleteLeft: max(0, norm.deleteLeft) + max(0, norm.deleteRight),
      attach: norm.attach,
      keys: ""
    )
  }

  static func resolveSpaceTuner(
    pred: SpacePrediction?, pool: [SpacePrediction], inheritPrefixMode: Bool
  ) -> SpaceTunerResolved? {
    guard let pred, !pred.isEmoji, !isPickerPunctuation(pred) else { return nil }
    if pred.isPrefixGroup {
      let members = (pred.groupMembers ?? []).compactMap { p -> SpacePrediction? in
        guard let n = normalizeSpacePredForTuner(p), !n.isPrefixGroup else { return nil }
        return n
      }
      var memberCands = members.compactMap { toTunerCandidate($0) }
      guard let anchor = GlideSlotTuner.pickPrefixAnchor(
        pred.text, members: memberCands,
        defaultDeleteLeft: max(0, pred.deleteLeft), defaultAttach: pred.attach)
      else { return nil }
      let matched =
        members.first { $0.text == anchor.text && $0.deleteLeft == anchor.deleteLeft }
        ?? pred.withTextAndDelete(anchor.text, deleteLeft: anchor.deleteLeft)
      var finalMembers = members
      if memberCands.isEmpty {
        memberCands = [anchor]
        finalMembers = [matched]
      }
      return SpaceTunerResolved(
        anchorPred: matched, anchorCand: anchor, rawPool: finalMembers,
        candPool: memberCands, prefixMode: true)
    }
    guard let norm = normalizeSpacePredForTuner(pred), let anchor = toTunerCandidate(norm) else {
      return nil
    }
    let normPool = pool.compactMap { p -> SpacePrediction? in
      guard let n = normalizeSpacePredForTuner(p), !n.isPrefixGroup else { return nil }
      return n
    }
    let candPool = normPool.compactMap { toTunerCandidate($0) }
    return SpaceTunerResolved(
      anchorPred: norm, anchorCand: anchor, rawPool: normPool,
      candPool: candPool, prefixMode: inheritPrefixMode)
  }

  private func buildExplicitSpaceTuner(
    pred: SpacePrediction?, pool: [SpacePrediction]
  ) -> GlideSlotTuner? {
    guard let res = Self.resolveSpaceTuner(pred: pred, pool: pool, inheritPrefixMode: false) else {
      return nil
    }
    let includesBar = page == .spacePredPicker ? spacePickerIncludesBarHeight : reservesBarHeight()
    return buildTunerAndAnchors(
      pool: res.candPool, cand: res.anchorCand, includesBarHeight: includesBar,
      prefixMode: res.prefixMode, sourceOverride: res.anchorPred, rawPoolOverride: res.rawPool,
      showBack: true, scorer: nil)?.tuner
  }

  func openGlideTunerOn(
    _ cand: GlideDecoder.Candidate,
    poolOverride: [GlideDecoder.Candidate]? = nil,
    prefixMode: Bool = false
  ) {
    let scorer = createTunerScorer(
      anchor: cand, deleteLeft: cand.deleteLeft, attach: cand.attach, stroke: glideStrokeSnapshot)
    guard let built = buildExplicitTuner(
      cand: cand, poolOverride: poolOverride, prefixMode: prefixMode, scorer: scorer)
    else { return }
    spaceTunerSource = nil
    spaceTunerPool = []
    spaceTunerRawPool = []
    glideTunerPool = poolOverride ?? []
    tunerAnchors = built.anchors
    tunerHeaderRows = built.headerRows
    tunerReturnToAlpha = false
    tunerPrefixMode = prefixMode
    glideSlotTuner = built.tuner
    activeTunerScorer = scorer
    glideTuneMode = true
    writing.glideHwTouching = false
    writing.glideHwPressed = -2
    pickerScrollY = 0
    tunerScrollX = 0
    if touchMode == .tunerScrollX { touchMode = .idle }
    dismissPendingForget()
    syncGlideTunerPreview()
    performKeyHaptic()
    delegate?.keyboardDidUseHintFeature(PhantomHint.equalizer)
    rebuildKeys()
    layoutKeys(width: bounds.width)
    setNeedsDisplay()
    rebuildAccessibilityElements()
  }

  func openGlidePrefixTuner(prefix: String) {
    let frame = currentGlideFrameCandidates().isEmpty ? glideCandidates : currentGlideFrameCandidates()
    var groupMembers = frame.filter { $0.text.hasPrefix(prefix) }
    if groupMembers.isEmpty && frame != glideCandidates {
      groupMembers = glideCandidates.filter { $0.text.hasPrefix(prefix) }
    }
    let defDel = groupMembers.first?.deleteLeft ?? 0
    let defAttach = groupMembers.first?.attach ?? glideAttachMode
    guard let anchor = GlideSlotTuner.pickPrefixAnchor(
      prefix, members: groupMembers, defaultDeleteLeft: defDel, defaultAttach: defAttach)
    else {
      dismissKeyPopup()
      setNeedsDisplay()
      return
    }
    if groupMembers.isEmpty { groupMembers = [anchor] }
    openGlideTunerOn(anchor, poolOverride: groupMembers, prefixMode: true)
  }

  func openSpaceTunerOn(
    pred: SpacePrediction,
    rawPool: [SpacePrediction],
    returnToAlpha: Bool,
    inheritPrefixMode: Bool = false
  ) {
    guard let res = Self.resolveSpaceTuner(
      pred: pred, pool: rawPool, inheritPrefixMode: inheritPrefixMode)
    else { return }
    let wasAlpha = page != .spacePredPicker
    let hadBarSpace = reservesBarHeight()
    let includesBar = wasAlpha ? hadBarSpace : spacePickerIncludesBarHeight
    let stroke = res.anchorPred.replaceWord ? lastAutoGlideStrokeSnapshot : nil
    let scorer = createTunerScorer(
      anchor: res.anchorCand,
      deleteLeft: max(0, res.anchorPred.deleteLeft),
      attach: res.anchorPred.attach,
      stroke: stroke)
    guard let built = buildTunerAndAnchors(
      pool: res.candPool, cand: res.anchorCand, includesBarHeight: includesBar,
      prefixMode: res.prefixMode, sourceOverride: res.anchorPred, rawPoolOverride: res.rawPool,
      showBack: !returnToAlpha, scorer: scorer)
    else { return }

    spaceTunerSource = res.anchorPred
    spaceTunerPool = res.candPool
    spaceTunerRawPool = res.rawPool
    glideTunerPool = []
    tunerAnchors = built.anchors
    tunerHeaderRows = built.headerRows
    tunerReturnToAlpha = returnToAlpha
    tunerPrefixMode = res.prefixMode
    glideSlotTuner = built.tuner
    activeTunerScorer = scorer
    glideTuneMode = true
    writing.glideHwTouching = false
    writing.glideHwPressed = -2
    pickerScrollY = 0
    tunerScrollX = 0
    if touchMode == .tunerScrollX { touchMode = .idle }
    dismissPendingForget()
    syncGlideTunerPreview()
    performKeyHaptic()
    delegate?.keyboardDidUseHintFeature(PhantomHint.equalizer)
    if wasAlpha {
      spacePickerIncludesBarHeight = hadBarSpace
      page = .spacePredPicker
      finishPageChange(hadBarSpace: hadBarSpace)
    } else {
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
      rebuildAccessibilityElements()
    }
  }

  /// Long-press handler for Suggest bar chips, Suggest list tiles, and glide picker tiles.
  /// Any tunable Suggest list or bar item opens the akshara equalizer directly (`v1.65.9`, zero
  /// `Tune | Forget` detour).
  func handleCandidateLongPress(
    target: String?,
    tuneCand: GlideDecoder.Candidate?,
    spacePred: SpacePrediction?,
    spacePool: [SpacePrediction],
    fromBar: Bool
  ) {
    let canForget: Bool = {
      guard let target, !target.isEmpty else { return false }
      return delegate?.keyboardLearnedWords().contains { $0.text == target } ?? false
    }()
    let explicit: GlideSlotTuner? =
      tuneCand != nil
      ? buildExplicitTuner(cand: tuneCand!)?.tuner
      : buildExplicitSpaceTuner(pred: spacePred, pool: spacePool)

    if fromBar {
      if isBarTouch() { touchMode = .idle }
      activeBarSlot = -1
    } else {
      activeKey = nil
      tapDownKey = nil
    }
    activeTouch = nil

    if !canForget && explicit == nil {
      if !fromBar { dismissKeyPopup() }
      setNeedsDisplay()
      return
    }
    if let spacePred, explicit != nil {
      // Direct equalizer launch on every tunable Suggest list/bar entry (including learned words).
      openSpaceTunerOn(pred: spacePred, rawPool: spacePool, returnToAlpha: fromBar)
    } else if canForget, let target {
      pendingTuneCandidate = (explicit != nil && tuneCand != nil) ? tuneCand : nil
      pendingSpaceTunePred = (explicit != nil && spacePred != nil) ? spacePred : nil
      pendingSpaceTunePool = (explicit != nil && spacePred != nil) ? spacePool : []
      pendingSpaceTuneFromBar = fromBar
      showPendingForget(target)
    } else if let tuneCand {
      openGlideTunerOn(tuneCand)
    } else if let spacePred {
      openSpaceTunerOn(pred: spacePred, rawPool: spacePool, returnToAlpha: fromBar)
    }
  }

  func showPendingForget(_ word: String) {
    pendingForgetWord = word
    barLayoutDirty = true
    forgetDismissTimer?.invalidate()
    forgetDismissTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: false) { [weak self] _ in
      self?.dismissPendingForget()
    }
    performKeyHaptic()
    setNeedsDisplay()
  }

  func dismissPendingForget() {
    forgetDismissTimer?.invalidate()
    forgetDismissTimer = nil
    if pendingForgetWord != nil || pendingTuneCandidate != nil || pendingSpaceTunePred != nil {
      pendingForgetWord = nil
      barLayoutDirty = true
      pendingTuneCandidate = nil
      pendingSpaceTunePred = nil
      pendingSpaceTunePool = []
      pendingSpaceTuneFromBar = false
      forgetTuneRect = .zero
      forgetConfirmRect = .zero
      forgetCancelRect = .zero
      setNeedsDisplay()
    }
  }

  func removeForgottenFromVisibleLists(_ word: String) {
    guard !word.isEmpty else { return }
    var changed = false
    if !glideCandidates.isEmpty {
      let next = glideCandidates.filter { $0.text != word }
      if next.count != glideCandidates.count {
        glideCandidates = next
        glidePrefixStack.removeAll(keepingCapacity: true)
        refreshGlideSlotTuner()
        changed = true
      }
    }
    var spChanged = false
    if !activeSpacePickerItems.isEmpty {
      let next = activeSpacePickerItems.filter { $0.text != word }
      if next.count != activeSpacePickerItems.count {
        activeSpacePickerItems = next
        spChanged = true
      }
    }
    if changed || spChanged {
      rebuildKeys()
      layoutKeys(width: bounds.width)
      setNeedsDisplay()
    }
  }

  // MARK: - Candidate Packing Algorithms

  static func packCandidateFlowRows(
    desiredW: [CGFloat],
    count: Int,
    fitRows: Int,
    rightControls: CGFloat,
    outRows: inout [[Int]]
  ) -> Bool {
    outRows.removeAll(keepingCapacity: true)
    var fitBuckets = [[Int]](repeating: [], count: fitRows)
    var cursor = 0
    for r in 0..<fitRows where cursor < count {
      let budget = r == fitRows - 1 ? (10.0 - rightControls) : 10.0
      let minItems = r == fitRows - 1 ? 1 : 2
      var used: CGFloat = 0
      while cursor < count {
        let w = desiredW[cursor]
        if !fitBuckets[r].isEmpty && fitBuckets[r].count >= minItems && used + w > budget + 0.35 {
          break
        }
        fitBuckets[r].append(cursor)
        used += w
        cursor += 1
        if used >= budget - 0.15 { break }
      }
    }
    if cursor < count {
      var p = 0
      while p < count {
        var rIdx: [Int] = []
        var used: CGFloat = 0
        while p < count {
          let w = desiredW[p]
          if !rIdx.isEmpty && rIdx.count >= 2 && used + w > 10.35 { break }
          rIdx.append(p)
          used += w
          p += 1
          if used >= 9.85 { break }
        }
        outRows.append(rIdx)
      }
      return true
    }
    for r in 0..<fitRows where !fitBuckets[r].isEmpty {
      outRows.append(fitBuckets[r])
    }
    return false
  }

  func computeScrollableCandidateRowHeight(_ availH: CGFloat) -> CGFloat {
    var rowH = Self.candidateRowHeightPt
    let visRows = availH / rowH
    let frac = visRows - floor(visRows)
    if frac < 0.25 || frac > 0.75 {
      let whole = max(2, Int(round(visRows)))
      let targetVis = CGFloat(whole) - 0.42
      rowH = max(33, min(42, availH / targetVis))
    }
    return rowH
  }

  static func packPinnedRow0FlowRows(
    desiredW: [CGFloat], count: Int, row0Budget: CGFloat
  ) -> [[Int]] {
    var out: [[Int]] = []
    var p = 0
    while p < count {
      let firstRow = out.isEmpty
      let budget = firstRow ? row0Budget : 10.0
      let minItems = firstRow ? 1 : 2
      var rIdx: [Int] = []
      var used: CGFloat = 0
      while p < count {
        let w = desiredW[p]
        if !rIdx.isEmpty && rIdx.count >= minItems && used + w > budget + 0.35 { break }
        rIdx.append(p)
        used += w
        p += 1
        if used >= budget - 0.15 { break }
      }
      out.append(rIdx)
    }
    return out
  }

  static func packRangeIntoFlowRows(
    desiredW: [CGFloat], start: Int, end: Int
  ) -> [[Int]] {
    var out: [[Int]] = []
    var p = start
    while p < end {
      var rIdx: [Int] = []
      var used: CGFloat = 0
      while p < end {
        let w = desiredW[p]
        if !rIdx.isEmpty && rIdx.count >= 2 && used + w > 10.35 { break }
        rIdx.append(p)
        used += w
        p += 1
        if used >= 9.85 { break }
      }
      out.append(rIdx)
    }
    return out
  }

  // MARK: - Building Candidate Picker, Tree, Equalizer & Emoji Rows

  func buildCandidatePickerRows(forGlide: Bool) {
    pickerControls.removeAll(keepingCapacity: true)
    scrollRows.removeAll(keepingCapacity: true)
    pickerTopStripItems.removeAll(keepingCapacity: true)
    pickerTopStripRects.removeAll(keepingCapacity: true)
    pickerTopStripPunctCount = 0

    let inTuner = glideTuneMode && glideSlotTuner != nil
    let drilledTree = forGlide && !inTuner && !currentGlidePrefix().isEmpty
    let showPickerUndo = !forGlide && !inTuner && undoAvailable
    let showTunerBack = inTuner && !tunerReturnToAlpha
    let width = bounds.width > 0 ? bounds.width : 390
    let usableW = width - 2 * sidePad
    let unitW = max(28, usableW / 10.0)
    let hwReserve = writing.glideHwStripReserve
    let availH = max(
      100,
      CGFloat(geo.height) - topPadTrim() + spacePickerExtraHeight() - 2 - bottomPad - hwReserve)
    let baseRowH = Self.candidateRowHeightPt
    let fitRows = max(1, Int(floor(availH / baseRowH)))

    if inTuner, let tuner = glideSlotTuner {
      // Equalizer top-right action buttons: [←] [✓] [×]
      if showTunerBack {
        pickerControls.append(Key(code: .glideBack, weight: Self.tunerCtrlBackW, special: true))
      }
      let assembled = tuner.assembledCandidate()
      pickerControls.append(
        Key(
          code: .glideSlotAccept,
          value: assembled.text,
          label: "",
          glideCand: assembled,
          weight: Self.tunerCtrlAcceptW,
          special: true
        ))
      pickerControls.append(Key(code: .pickerClose, weight: Self.tunerCtrlCloseW, special: true))
      buildGlideSlotTunerRows(unitW: unitW, availH: availH, baseRowH: baseRowH, showBack: showTunerBack)
      return
    }

    // Unified top-right controls across Suggest list and glide tree/list.
    if !forGlide {
      if showPickerUndo {
        pickerControls.append(Key(code: .pickerUndo, weight: Self.pickerTopCtrlW, special: true))
      }
      pickerControls.append(Key(code: .pickerClose, weight: Self.pickerTopCtrlW, special: true))
    } else {
      if drilledTree {
        pickerControls.append(Key(code: .glideBack, weight: Self.pickerTopCtrlW, special: true))
      }
      if glideSlotTuner != nil {
        pickerControls.append(Key(code: .glideTune, weight: Self.pickerTopCtrlW, special: true))
      }
      if glideCanAttach {
        pickerControls.append(Key(code: .glideJoinToggle, weight: Self.pickerTopCtrlW, special: true))
      }
      pickerControls.append(Key(code: .pickerClose, weight: Self.pickerTopCtrlW, special: true))
    }
    let rightCtrlSpan = pickerControlsSpan(unitW: unitW)

    if forGlide {
      let vm = GlideCandidateTree.build(
        currentGlideFrameCandidates(),
        activePrefix: currentGlidePrefix(),
        attachMode: glideAttachMode)
      if vm.folded || !vm.activePrefix.isEmpty {
        buildGlideTreePickerRows(
          vm: vm, unitW: unitW, availH: availH, rightCtrlSpan: rightCtrlSpan)
        return
      }
    } else {
      if buildSpacePickerSectionRows(unitW: unitW, availH: availH, rightCtrlSpan: rightCtrlSpan) {
        return
      }
    }

    let count = forGlide ? glideCandidates.count : activeSpacePickerItems.count
    if count == 0 {
      pickerScrollable = false
      pickerScrollY = 0
      pickerMaxScrollY = 0
      if isPickerScrolling() { touchMode = .idle }
      pickerTouchInViewport = false
      rows.append([Key(code: .spacer, weight: 10.0, special: true)])
      return
    }

    var labels = [String](repeating: "", count: count)
    var desiredW = [CGFloat](repeating: 0, count: count)
    let minTileW = max(1.25, 48.0 / unitW)
    for i in 0..<count {
      if forGlide {
        let raw = glideCandidates[i].text
        labels[i] = glideAttachMode ? ("+" + raw) : raw
      } else {
        labels[i] = activeSpacePickerItems[i].display
      }
      let textPx = measureVisualWidth(labels[i], size: Self.candidateTextPt, strong: false)
      desiredW[i] = max(minTileW, min(4.6, (textPx + 16) / unitW))
    }

    let row0Span = max(2.2, 10.0 - rightCtrlSpan)
    let packedRows = Self.packPinnedRow0FlowRows(desiredW: desiredW, count: count, row0Budget: row0Span)
    let numRows = packedRows.count
    let needsScroll = numRows > fitRows
    pickerScrollable = needsScroll
    if !needsScroll {
      pickerScrollY = 0
      pickerMaxScrollY = 0
      if isPickerScrolling() { touchMode = .idle }
      pickerTouchInViewport = false
    }

    let shadeDenom = max(1, numRows - 1)
    let maxLastScale: CGFloat = needsScroll ? 1.65 : 2.2
    for r in 0..<numRows {
      let idxs = packedRows[r]
      var row: [Key] = []
      let rowWeightSum = idxs.reduce(CGFloat(0)) { $0 + desiredW[$1] }
      let isRow0 = r == 0
      let lastRow = r == numRows - 1
      let targetSpan = isRow0 ? row0Span : 10.0
      let scale: CGFloat =
        rowWeightSum > 0
        ? (lastRow ? min(maxLastScale, targetSpan / rowWeightSum) : (targetSpan / rowWeightSum))
        : 1
      var acc: CGFloat = 0
      let rowFrac: Float = numRows <= 1 ? 0 : Float(r) / Float(shadeDenom)
      for (pos, i) in idxs.enumerated() {
        let w = desiredW[i] * scale
        let midXFrac = Float((acc + w * 0.5) / 10.0)
        let shade: Float =
          (isRow0 && pos == 0)
          ? 0
          : max(
            0,
            min(
              1,
              needsScroll
                ? (rowFrac * 0.72 + midXFrac * 0.28)
                : (rowFrac * 0.62 + midXFrac * 0.48)))
        if forGlide {
          let cand = glideCandidates[i]
          row.append(
            Key(
              code: .glideWord, value: cand.text, label: labels[i],
              pickerShade: shade, glideCand: cand, weight: w))
        } else {
          let pred = activeSpacePickerItems[i]
          row.append(
            Key(
              code: .spacePredItem, value: pred.text, label: labels[i],
              pickerShade: shade, spacePred: pred, weight: w))
        }
        acc += w
      }
      if acc < 9.95 {
        row.append(Key(code: .spacer, weight: 10.0 - acc, special: true))
      }
      if isRow0 || !needsScroll {
        rows.append(row)
      } else {
        scrollRows.append(row)
      }
    }
  }

  private func measureTreeItemWidths(_ items: [GlideCandidateTree.Item], unitW: CGFloat) -> [CGFloat] {
    let minTileW = max(1.25, 48.0 / unitW)
    return items.map { it in
      let textPx = measureVisualWidth(it.label, size: Self.candidateTextPt, strong: false)
      return max(minTileW, min(4.6, (textPx + 18) / unitW))
    }
  }

  /// v1.65.11: `▸` prefix tiles inherit the exact same `Cand 1..Cand 2` mosaic shade (`tileAccent = false`).
  private func makeTreeItemKey(_ it: GlideCandidateTree.Item, shade: Float, weight: CGFloat) -> Key {
    if it.isGroup {
      return Key(
        code: .glideGroup,
        value: it.groupPrefix ?? "",
        label: it.label,
        pickerShade: shade,
        weight: weight
      )
    }
    return Key(
      code: .glideWord,
      value: it.leaf?.text ?? "",
      label: it.label,
      pickerShade: shade,
      glideCand: it.leaf,
      weight: weight
    )
  }

  private func appendTreeItemRows(
    pinnedTarget: inout [[Key]],
    bodyTarget: inout [[Key]],
    items: [GlideCandidateTree.Item],
    packed: [[Int]],
    desiredW: [CGFloat],
    shadeBase: Float,
    row0RightCtrlSpan: CGFloat,
    scrollable: Bool
  ) {
    let nRows = packed.count
    let denom = max(1, nRows - 1)
    let maxScale: CGFloat = scrollable ? 1.65 : 2.2
    for r in 0..<nRows {
      let idxs = packed[r]
      var row: [Key] = []
      let sum = idxs.reduce(CGFloat(0)) { $0 + desiredW[$1] }
      let pinRow0 = r == 0 && row0RightCtrlSpan > 0
      let lastRow = r == nRows - 1
      let targetSpan = pinRow0 ? max(2.2, 10.0 - row0RightCtrlSpan) : 10.0
      let scale: CGFloat =
        sum > 0 ? (lastRow ? min(maxScale, targetSpan / sum) : (targetSpan / sum)) : 1
      var acc: CGFloat = 0
      let rowFrac: Float = nRows <= 1 ? 0 : Float(r) / Float(denom)
      for (pos, i) in idxs.enumerated() {
        let w = desiredW[i] * scale
        let midXFrac = Float((acc + w * 0.5) / 10.0)
        let rawShade: Float = (r == 0 && pos == 0) ? 0 : (rowFrac * 0.68 + midXFrac * 0.32)
        let shade = max(0, min(1, shadeBase + rawShade * (1 - shadeBase)))
        row.append(makeTreeItemKey(items[i], shade: shade, weight: w))
        acc += w
      }
      if acc < 9.95 {
        row.append(Key(code: .spacer, weight: 10.0 - acc, special: true))
      }
      if pinRow0 {
        pinnedTarget.append(row)
      } else {
        bodyTarget.append(row)
      }
    }
  }

  private func buildGlideTreePickerRows(
    vm: GlideCandidateTree.ViewModel,
    unitW: CGFloat,
    availH: CGFloat,
    rightCtrlSpan: CGFloat
  ) {
    let drilled = !vm.activePrefix.isEmpty
    let pinW = measureTreeItemWidths(vm.pinned, unitW: unitW)
    let itemW = measureTreeItemWidths(vm.items, unitW: unitW)
    let row0Span = max(2.2, 10.0 - rightCtrlSpan)
    let pinRow0FromPinned = !drilled && !vm.pinned.isEmpty
    let pinRow0FromItems = !drilled && vm.pinned.isEmpty && !vm.items.isEmpty
    let pinRows: [[Int]] =
      vm.pinned.isEmpty
      ? []
      : (pinRow0FromPinned
        ? Self.packPinnedRow0FlowRows(desiredW: pinW, count: vm.pinned.count, row0Budget: row0Span)
        : Self.packRangeIntoFlowRows(desiredW: pinW, start: 0, end: vm.pinned.count))
    let itemRows: [[Int]] =
      vm.items.isEmpty
      ? []
      : (pinRow0FromItems
        ? Self.packPinnedRow0FlowRows(desiredW: itemW, count: vm.items.count, row0Budget: row0Span)
        : Self.packRangeIntoFlowRows(desiredW: itemW, start: 0, end: vm.items.count))

    let topHeaderH = Self.pickerTopHeaderPt
    let topHeaderGap: CGFloat = 2
    let headerH = Self.pickerSectionHeaderPt
    let sectionGap = Self.pickerSectionGapPt
    let minRowH: CGFloat = 33
    let hasMoreHeader = !drilled && !pinRows.isEmpty && !itemRows.isEmpty

    let bodyAvailH: CGFloat
    let minBodyH: CGFloat
    if drilled {
      bodyAvailH = max(60, availH - topHeaderH - topHeaderGap)
      minBodyH = CGFloat(pinRows.count + itemRows.count) * minRowH
    } else if pinRow0FromPinned || pinRow0FromItems {
      bodyAvailH = availH
      minBodyH = CGFloat(pinRows.count + itemRows.count) * minRowH + (hasMoreHeader ? (headerH + sectionGap) : 0)
    } else {
      bodyAvailH = availH
      minBodyH = 0
    }
    let needsScroll = minBodyH > bodyAvailH + 0.5
    pickerScrollable = needsScroll
    if !needsScroll {
      pickerScrollY = 0
      pickerMaxScrollY = 0
      if isPickerScrolling() { touchMode = .idle }
      pickerTouchInViewport = false
    }

    if drilled {
      let crumb = (glideAttachMode ? "+" : "") + vm.activePrefix + GlideCandidateTree.Item.groupSuffix
      rows.append([
        Key(code: .sectionHeader, label: crumb, weight: max(1, 10.0 - rightCtrlSpan), special: true),
        Key(code: .spacer, weight: rightCtrlSpan, special: true),
      ])
    } else if !pinRow0FromPinned && !pinRow0FromItems {
      rows.append([Key(code: .spacer, weight: 10.0, special: true)])
    }

    var bodyRows: [[Key]] = []
    if !pinRows.isEmpty {
      appendTreeItemRows(
        pinnedTarget: &rows,
        bodyTarget: &bodyRows,
        items: vm.pinned,
        packed: pinRows,
        desiredW: pinW,
        shadeBase: 0,
        row0RightCtrlSpan: pinRow0FromPinned ? rightCtrlSpan : 0,
        scrollable: needsScroll
      )
    }
    if hasMoreHeader {
      bodyRows.append([Key(code: .sectionHeader, label: "More", weight: 10.0, special: true)])
    }
    if !itemRows.isEmpty {
      appendTreeItemRows(
        pinnedTarget: &rows,
        bodyTarget: &bodyRows,
        items: vm.items,
        packed: itemRows,
        desiredW: itemW,
        shadeBase: pinRows.isEmpty ? 0 : 0.16,
        row0RightCtrlSpan: pinRow0FromItems ? rightCtrlSpan : 0,
        scrollable: needsScroll
      )
    }
    if needsScroll {
      scrollRows.append(contentsOf: bodyRows)
    } else {
      rows.append(contentsOf: bodyRows)
    }
  }

  private func buildGlideSlotTunerRows(
    unitW: CGFloat, availH: CGFloat, baseRowH: CGFloat, showBack: Bool
  ) {
    guard let tuner = glideSlotTuner else { return }
    let sCount = tuner.slotCount
    let maxOpts = tuner.maxOptions
    var colW = [CGFloat](repeating: 0, count: sCount)
    var sumW: CGFloat = 0
    for k in 0..<sCount {
      if tuner.options[k].count <= 1 {
        colW[k] = 0.85
      } else {
        var maxPx: CGFloat = 0
        for opt in tuner.options[k] {
          let lbl = GlideSlotTuner.displayOption(opt)
          maxPx = max(maxPx, measureVisualWidth(lbl, size: Self.candidateTextPt, strong: false))
        }
        colW[k] = max(1.2, min(2.6, (maxPx + 14) / unitW))
      }
      sumW += colW[k]
    }
    var needsXScroll = false
    if sCount > GlideSlotTuner.maxSlots {
      let minColW = 36.0 / unitW
      sumW = 0
      for k in 0..<sCount {
        colW[k] = max(minColW, colW[k])
        sumW += colW[k]
      }
      needsXScroll = sumW > 10.0
    }
    if !needsXScroll {
      for k in 0..<sCount {
        colW[k] = colW[k] * 10.0 / max(0.01, sumW)
      }
    }

    let anchors = tunerAnchors
    let maxHeaderRows = max(1, min(2, tunerHeaderRows))
    let topCtrlSpan = tunerTopControlsSpan(showBack: showBack, unitW: unitW)
    let row0Budget = max(2.5, 10.0 - topCtrlSpan)

    let assembled = tuner.assembledCandidate()
    let selRole = tunerRoleFor(
      assembled, sourceOverride: spaceTunerSource, rawPoolOverride: spaceTunerRawPool, isSelected: true)
    let selectedLabel = tunerHeaderLabel(assembled.text, role: selRole)
    let selW = max(
      1.45,
      min(
        row0Budget,
        (measureVisualWidth(selectedLabel, size: Self.candidateTextPt + 0.5, strong: true)
          + tunerHeaderExtraCuePx(role: selRole) + 16) / unitW))

    let aCount = anchors.count
    var altLabels = [String](repeating: "", count: aCount)
    var altRoles = [TunerRole](repeating: .next, count: aCount)
    var altW = [CGFloat](repeating: 0, count: aCount)
    for i in 0..<aCount {
      let a = anchors[i]
      let role = tunerRoleFor(
        a, sourceOverride: spaceTunerSource, rawPoolOverride: spaceTunerRawPool, isSelected: false)
      altRoles[i] = role
      altLabels[i] = tunerHeaderLabel(a.text, role: role)
      altW[i] = max(
        1.30,
        min(
          4.6,
          (measureVisualWidth(altLabels[i], size: Self.candidateTextPt, strong: false)
            + tunerHeaderExtraCuePx(role: role) + 14) / unitW))
    }

    var row0Alts: [Int] = []
    var row0Sum = selW
    var idx = 0
    while idx < aCount {
      let fits = row0Sum + altW[idx] <= row0Budget + 0.25
      let keepSingleRow = maxHeaderRows == 1 && row0Alts.isEmpty && row0Sum + altW[idx] <= row0Budget + 0.9
      if !fits && !keepSingleRow { break }
      row0Sum += altW[idx]
      row0Alts.append(idx)
      idx += 1
    }
    var row1Alts: [Int] = []
    var row1Sum: CGFloat = 0
    if maxHeaderRows >= 2 && idx < aCount {
      while idx < aCount && (row1Alts.isEmpty || row1Sum + altW[idx] <= 10.25) {
        row1Sum += altW[idx]
        row1Alts.append(idx)
        idx += 1
      }
    }

    let headerRows = row1Alts.isEmpty ? 1 : 2
    let anchorDivider: CGFloat = 5
    let minContentH = CGFloat(headerRows) * baseRowH + anchorDivider + CGFloat(maxOpts) * 33
    let needsScroll = needsXScroll || (minContentH > availH + 0.5)
    pickerScrollable = needsScroll
    if !needsScroll {
      pickerScrollY = 0
      pickerMaxScrollY = 0
      if isPickerScrolling() { touchMode = .idle }
      pickerTouchInViewport = false
      tunerScrollX = 0
      tunerMaxScrollX = 0
    }

    // Pinned Row 0: bold accented selected word first + uncovered anchors + right controls.
    let scale0 = row0Sum > row0Budget ? (row0Budget / row0Sum) : min(1.65, row0Budget / max(0.01, row0Sum))
    var hdrRow0: [Key] = []
    var acc0 = selW * scale0
    let acceptKey = Key(
      code: .glideSlotAccept,
      value: assembled.text,
      label: selectedLabel,
      pickerShade: 0,
      glideCand: assembled,
      weight: acc0
    )
    acceptKey.tileAccent = true
    acceptKey.leadingSwapCue = selRole == .swap
    acceptKey.leadingSpaceCue = selRole == .next
    hdrRow0.append(acceptKey)

    for ai in row0Alts {
      let a = anchors[ai]
      let w = altW[ai] * scale0
      let altKey = Key(
        code: .glideSlotAnchor, value: a.text, label: altLabels[ai],
        pickerShade: 0.40, glideCand: a, weight: w)
      altKey.leadingSwapCue = altRoles[ai] == .swap
      altKey.leadingSpaceCue = altRoles[ai] == .next
      hdrRow0.append(altKey)
      acc0 += w
    }
    if acc0 < 9.95 {
      hdrRow0.append(Key(code: .spacer, weight: 10.0 - acc0, special: true))
    }
    rows.append(hdrRow0)

    if !row1Alts.isEmpty {
      let scale1 = row1Sum > 10.0 ? (10.0 / row1Sum) : min(1.65, 10.0 / max(0.01, row1Sum))
      var hdrRow1: [Key] = []
      var acc1: CGFloat = 0
      for ai in row1Alts {
        let a = anchors[ai]
        let w = altW[ai] * scale1
        let altKey = Key(
          code: .glideSlotAnchor, value: a.text, label: altLabels[ai],
          pickerShade: 0.40, glideCand: a, weight: w)
        altKey.leadingSwapCue = altRoles[ai] == .swap
        altKey.leadingSpaceCue = altRoles[ai] == .next
        hdrRow1.append(altKey)
        acc1 += w
      }
      if acc1 < 9.95 {
        hdrRow1.append(Key(code: .spacer, weight: 10.0 - acc1, special: true))
      }
      rows.append(hdrRow1)
    }

    var optRows: [[Key]] = []
    for o in 0..<maxOpts {
      var row: [Key] = []
      for k in 0..<sCount {
        if o < tuner.options[k].count {
          let isSelected = o == tuner.selected[k]
          let shade: Float = isSelected ? 0 : (tuner.options[k].count == 1 ? 0.85 : 0.40)
          let rawOpt = tuner.options[k][o]
          let lblOpt = GlideSlotTuner.displayOption(rawOpt)
          let optKey = Key(
            code: .glideSlotOpt, value: rawOpt, label: lblOpt,
            pickerShade: shade, weight: colW[k])
          optKey.extraIndex = (k << 8) | o
          optKey.tileAccent = isSelected && tuner.options[k].count > 1
          row.append(optKey)
        } else {
          row.append(Key(code: .spacer, weight: colW[k], special: true))
        }
      }
      optRows.append(row)
    }
    if needsScroll {
      scrollRows.append(contentsOf: optRows)
    } else {
      rows.append(contentsOf: optRows)
    }
  }

  // MARK: - 3-Category Expanded Suggest List (v1.65.9 Inline Labels + Top Strip + v1.65.11 Shades)

  private func measureSpacePickerWidths(
    items: [SpacePrediction], leadingSpaceCue: Bool, compactSymbols: Bool, unitW: CGFloat
  ) -> [CGFloat] {
    if compactSymbols {
      let colW = 10.0 / CGFloat(min(8, max(1, items.count)))
      return Array(repeating: colW, count: items.count)
    }
    let minTileW = max(1.25, 48.0 / unitW)
    let iconExtraPx: CGFloat = leadingSpaceCue ? 13 : 0
    return items.map { p in
      let textPx = measureVisualWidth(p.display, size: Self.candidateTextPt, strong: false)
      return max(minTileW, min(4.8, (textPx + iconExtraPx + 16) / unitW))
    }
  }

  private func measureInlineSectionHeaderWidth(_ headerLabel: String, unitW: CGFloat) -> CGFloat {
    guard !headerLabel.isEmpty else { return 0 }
    let oneLineW = (measureVisualWidth(headerLabel, size: 10.5, strong: false) + 12) / max(1, unitW)
    if headerLabel.hasPrefix("Replace ") && oneLineW > 2.25 {
      let target = String(headerLabel.dropFirst("Replace ".count))
      let topW = measureVisualWidth("Replace", size: 9.0, strong: false)
      let botW = measureVisualWidth(target, size: 10.5, strong: false)
      let stackedW = (max(topW, botW) + 12) / max(1, unitW)
      return max(1.35, min(2.55, stackedW))
    }
    return max(1.05, min(2.55, oneLineW))
  }

  private func buildFoldedSpaceSection(
    headerLabel: String,
    items: [SpacePrediction],
    catKind: Int,
    activePrefix: String,
    leadingSpaceCue: Bool,
    unitW: CGFloat,
    extraRow0RightReserve: CGFloat
  ) -> SpacePickerSection {
    let inlineW = measureInlineSectionHeaderWidth(headerLabel, unitW: unitW)
    let row0Budget = max(3.5, 10.0 - inlineW - max(0, extraRow0RightReserve))
    var shown = items
    var desiredW = measureSpacePickerWidths(
      items: shown, leadingSpaceCue: leadingSpaceCue, compactSymbols: false, unitW: unitW)
    var packed = Self.packPinnedRow0FlowRows(desiredW: desiredW, count: shown.count, row0Budget: row0Budget)
    if packed.count > 2 {
      let folded = PrefixGroupClusterer.foldPickerCategory(
        shown, catKind: catKind, activePrefix: activePrefix)
      if folded.count < shown.count {
        shown = folded
        desiredW = measureSpacePickerWidths(
          items: shown, leadingSpaceCue: leadingSpaceCue, compactSymbols: false, unitW: unitW)
        packed = Self.packPinnedRow0FlowRows(desiredW: desiredW, count: shown.count, row0Budget: row0Budget)
      }
    }
    return SpacePickerSection(
      headerLabel: headerLabel,
      inlineHeaderW: inlineW,
      items: shown,
      desiredW: desiredW,
      packed: packed,
      leadingSpaceCue: leadingSpaceCue,
      compactSymbols: false
    )
  }

  private func appendSpaceSectionRows(
    pinRow0: Bool,
    restTarget: inout [[Key]],
    sec: SpacePickerSection,
    shadeBase: Float,
    row0RightCtrlSpan: CGFloat,
    scrollable: Bool
  ) {
    let nRows = sec.packed.count
    let denom = max(1, nRows - 1)
    let maxScale: CGFloat = scrollable ? 1.65 : 2.2
    for r in 0..<nRows {
      let idxs = sec.packed[r]
      var row: [Key] = []
      var acc: CGFloat = 0
      if r == 0 && sec.inlineHeaderW > 0 {
        let hdrKey = Key(code: .sectionHeader, label: sec.headerLabel, weight: sec.inlineHeaderW, special: true)
        hdrKey.inlineSectionHeader = true
        row.append(hdrKey)
        acc += sec.inlineHeaderW
      }
      let sum = idxs.reduce(CGFloat(0)) { $0 + sec.desiredW[$1] }
      let lastRow = r == nRows - 1
      let rowTargetSpan = r == 0 ? max(3.0, 10.0 - acc - max(0, row0RightCtrlSpan)) : 10.0
      let scale: CGFloat =
        sec.compactSymbols
        ? (sum > 0 ? (rowTargetSpan / sum) : 1)
        : (sum > 0 ? (lastRow ? min(maxScale, rowTargetSpan / sum) : (rowTargetSpan / sum)) : 1)
      let rowFrac: Float = nRows <= 1 ? 0 : Float(r) / Float(denom)
      for (pos, i) in idxs.enumerated() {
        let w = sec.desiredW[i] * scale
        let midXFrac = Float((acc + w * 0.5) / 10.0)
        let rawShade: Float = (r == 0 && pos == 0) ? 0 : (rowFrac * 0.68 + midXFrac * 0.32)
        let shade: Float =
          sec.compactSymbols
          ? min(0.32, shadeBase + 0.08)
          : max(0, min(1, shadeBase + rawShade * (1 - shadeBase)))
        let pred = sec.items[i]
        // v1.65.11: `▸` prefix tiles inherit exact `Cand 1..Cand 2` shade (`tileAccent = false`).
        let k = Key(
          code: .spacePredItem,
          value: pred.text,
          label: pred.display,
          pickerShade: shade,
          spacePred: pred,
          weight: w
        )
        k.leadingSpaceCue = sec.leadingSpaceCue
        row.append(k)
        acc += w
      }
      if acc < 9.95 {
        row.append(Key(code: .spacer, weight: 10.0 - acc, special: true))
      }
      if r == 0 && pinRow0 {
        rows.append(row)
      } else {
        restTarget.append(row)
      }
    }
  }

  private func buildSpacePickerSectionRows(
    unitW: CGFloat, availH: CGFloat, rightCtrlSpan: CGFloat
  ) -> Bool {
    var sections: [SpacePickerSection] = []
    var cat1: [SpacePrediction] = []
    var cat2: [SpacePrediction] = []
    var cat3: [SpacePrediction] = []
    var ctxEmojis: [SpacePrediction] = []
    var hasRecovery = false

    for p in activeSpacePickerItems {
      if p.isEmoji {
        ctxEmojis.append(p)
      } else if p.replaceWord {
        cat1.append(p)
      } else if p.isAlternate && p.insertWithoutSpace {
        hasRecovery = true
      } else if p.attach {
        cat2.append(p)
      } else {
        cat3.append(p)
      }
    }
    let completelyEmpty = cat1.isEmpty && cat2.isEmpty && cat3.isEmpty
    if completelyEmpty && hasRecovery {
      return false
    }

    // Combined titleless horizontally scrollable top strip (non-alpha punctuations + emojis).
    pickerTopStripItems.removeAll(keepingCapacity: true)
    pickerTopStripPunctCount = 0
    if pickerCanAttachPunct {
      pickerTopStripItems.append(contentsOf: Self.pickerPunctItems)
      pickerTopStripPunctCount = Self.pickerPunctItems.count
    }
    var emojiAdded = 0
    for em in ctxEmojis {
      if emojiAdded >= 16 { break }
      pickerTopStripItems.append(em)
      emojiAdded += 1
    }
    for em in pickerFallbackEmojis {
      if emojiAdded >= 16 { break }
      let isDup = pickerTopStripItems[pickerTopStripPunctCount...].contains { $0.text == em.text }
      if !isDup {
        pickerTopStripItems.append(em)
        emojiAdded += 1
      }
    }
    let hasTopStrip = !pickerTopStripItems.isEmpty
    let sec0RightReserve = hasTopStrip ? 0 : rightCtrlSpan

    let rawWordTotal = cat1.count + cat2.count + cat3.count
    var sparseStage = completelyEmpty || rawWordTotal < 12
    if completelyEmpty {
      let starters =
        pickerFallbackStarters.isEmpty
        ? GlideDecoder.commonMalayalamStartersStatic()
        : pickerFallbackStarters
      sections.append(
        buildFoldedSpaceSection(
          headerLabel: "Start",
          items: starters,
          catKind: PrefixGroupClusterer.pickerCatNext,
          activePrefix: "",
          leadingSpaceCue: false,
          unitW: unitW,
          extraRow0RightReserve: sec0RightReserve
        ))
    } else {
      var foldedWordRows = 0
      if !cat1.isEmpty {
        let replaceHeader =
          activeSpacePickerReplaceTarget.isEmpty
          ? "Replace with"
          : ("Replace " + Self.truncateHeaderWord(activeSpacePickerReplaceTarget, maxChars: 14))
        let s1 = buildFoldedSpaceSection(
          headerLabel: replaceHeader,
          items: cat1,
          catKind: PrefixGroupClusterer.pickerCatReplace,
          activePrefix: "",
          leadingSpaceCue: false,
          unitW: unitW,
          extraRow0RightReserve: sec0RightReserve
        )
        foldedWordRows += s1.packed.count
        sections.append(s1)
      }
      if !cat2.isEmpty {
        let s2 = buildFoldedSpaceSection(
          headerLabel: "Continue",
          items: cat2,
          catKind: PrefixGroupClusterer.pickerCatContinue,
          activePrefix: "",
          leadingSpaceCue: false,
          unitW: unitW,
          extraRow0RightReserve: sections.isEmpty ? sec0RightReserve : 0
        )
        foldedWordRows += s2.packed.count
        sections.append(s2)
      }
      var s3: SpacePickerSection? =
        cat3.isEmpty
        ? nil
        : buildFoldedSpaceSection(
          headerLabel: "Next",
          items: cat3,
          catKind: PrefixGroupClusterer.pickerCatNext,
          activePrefix: "",
          leadingSpaceCue: false,
          unitW: unitW,
          extraRow0RightReserve: sections.isEmpty ? sec0RightReserve : 0
        )
      if let s3 { foldedWordRows += s3.packed.count }
      if foldedWordRows <= 3 { sparseStage = true }
      if sparseStage && cat3.count < 6 && !pickerFallbackStarters.isEmpty {
        for st in pickerFallbackStarters {
          if cat3.count >= 36 { break }
          if st.text == activeSpacePickerReplaceTarget { continue }
          if !cat3.contains(where: { $0.text == st.text }) {
            cat3.append(st)
          }
        }
        s3 =
          cat3.isEmpty
          ? nil
          : buildFoldedSpaceSection(
            headerLabel: "Next",
            items: cat3,
            catKind: PrefixGroupClusterer.pickerCatNext,
            activePrefix: "",
            leadingSpaceCue: false,
            unitW: unitW,
            extraRow0RightReserve: sections.isEmpty ? sec0RightReserve : 0
          )
      }
      if let s3 { sections.append(s3) }
    }

    guard !sections.isEmpty else { return false }

    let topBarH: CGFloat = hasTopStrip ? Self.suggestionBarHeightPt : 0
    let topHeaderGap: CGFloat = hasTopStrip ? 2 : 0
    let inlineSectionGap = Self.pickerInlineSectionGapPt
    let minRowH: CGFloat = 33

    if hasTopStrip {
      rows.append([Key(code: .spacer, weight: 10.0, special: true)])
    }
    let totalTileRows = sections.reduce(0) { $0 + $1.packed.count }
    let bodyAvailH = max(60, availH - topBarH - topHeaderGap)
    let inlineGaps = max(0, sections.count - 1)
    let minBodyH = CGFloat(inlineGaps) * inlineSectionGap + CGFloat(totalTileRows) * minRowH
    let needsScroll = minBodyH > bodyAvailH + 0.5
    pickerScrollable = needsScroll
    if !needsScroll {
      pickerScrollY = 0
      pickerMaxScrollY = 0
      if isPickerScrolling() { touchMode = .idle }
      pickerTouchInViewport = false
    }

    var bodyRows: [[Key]] = []
    for (s, sec) in sections.enumerated() {
      let shadeBase: Float = s == 0 ? 0 : (s == 1 ? 0.10 : 0.18)
      let pinSec0Row0 = !hasTopStrip && s == 0
      appendSpaceSectionRows(
        pinRow0: pinSec0Row0,
        restTarget: &bodyRows,
        sec: sec,
        shadeBase: shadeBase,
        row0RightCtrlSpan: pinSec0Row0 ? rightCtrlSpan : 0,
        scrollable: needsScroll
      )
    }
    if needsScroll {
      scrollRows.append(contentsOf: bodyRows)
    } else {
      rows.append(contentsOf: bodyRows)
    }
    return true
  }

  func buildEmojiPickerRows() {
    rows.removeAll(keepingCapacity: true)
    scrollRows.removeAll(keepingCapacity: true)
    pickerControls.removeAll(keepingCapacity: true)
    pickerScrollable = true

    // Fixed top 8-icon category tab bar.
    var tabs: [Key] = []
    let tabW = 10.0 / CGFloat(EmojiPickerData.categoryCount)
    for i in 0..<EmojiPickerData.categoryCount {
      let tab = Key(code: .emojiCat, label: EmojiPickerData.categoryIcons[i], weight: tabW, special: true)
      tab.extraIndex = i
      tab.tileAccent = (i == emojiCategory)
      tabs.append(tab)
    }
    rows.append(tabs)

    // Scrollable 8-column visual emoji grid backed by `EmojiPickerData`.
    let recents = PersonalStore.shared.emojiRecents()
    let items = EmojiPickerData.emojisForCategory(emojiCategory, recents: recents)
    let cols = 8
    let colW = 10.0 / CGFloat(cols)
    var i = 0
    while i < items.count {
      var row: [Key] = []
      let end = min(items.count, i + cols)
      for j in i..<end {
        row.append(Key(code: .emojiItem, value: items[j], label: items[j], weight: colW))
      }
      for _ in (end - i)..<cols {
        row.append(Key(code: .spacer, weight: colW, special: true))
      }
      scrollRows.append(row)
      i += cols
    }

    // Bottom-right docked controls: [abc] [⌫] [×].
    pickerControls.append(Key(code: .pageAlpha, label: "abc", weight: 1.7, special: true))
    pickerControls.append(Key(code: .backspace, weight: 1.5, special: true))
    pickerControls.append(Key(code: .pickerClose, weight: 1.5, special: true))
  }

  // MARK: - Candidate Picker Layout

  func layoutCandidatePickerKeys(width: CGFloat) {
    let usableW = width - 2 * sidePad
    writing.layoutGlideHwStrip(width: width)
    let availTop = keysTop + 2 + writing.glideHwStripReserve
    let availBottom = keysTop + CGFloat(geo.height) - topPadTrim() + spacePickerExtraHeight() - bottomPad
    let availH = max(100, availBottom - availTop)
    let baseRowH = Self.candidateRowHeightPt
    let ctrlH = max(32, min(38, baseRowH))
    let scrollBarReserve: CGFloat = pickerScrollable ? 6 : 0
    let tileUsableW = max(40, usableW - scrollBarReserve)

    let inTuner = glideTuneMode && glideSlotTuner != nil
    let topRightCtrls = pickerControlsTopRight()
    let topRowIsStrip = topRightCtrls && hasPickerTopStrip()
    let wideTuner = inTuner && (glideSlotTuner?.slotCount ?? 0) > GlideSlotTuner.maxSlots
    tunerMaxScrollX = 0
    tunerHeaderDividerY = -1
    let topStripH = Self.suggestionBarHeightPt
    let topHeaderH = Self.pickerTopHeaderPt
    let topHeaderGap: CGFloat = 2
    let headerH = Self.pickerSectionHeaderPt
    let sectionGap = Self.pickerSectionGapPt
    let anchorDivider: CGFloat = 5
    var topRightRow0H = baseRowH

    if page == .emoji {
      let tabH: CGFloat = 32
      if let tabRow = rows.first {
        let tabUnit = usableW / CGFloat(max(1, tabRow.count))
        var tx = sidePad
        for (i, k) in tabRow.enumerated() {
          k.bounds = CGRect(x: tx + 1.5, y: availTop, width: max(1, tabUnit - 3), height: tabH)
          let hl = i == 0 ? -24 : tx
          let hr = i == tabRow.count - 1 ? width + 24 : tx + tabUnit
          k.cellBounds = CGRect(x: hl, y: availTop - 8, width: hr - hl, height: tabH + 10)
          k.hitBounds = k.cellBounds
          tx += tabUnit
        }
      }
      let ctrlReserve: CGFloat = pickerControls.isEmpty ? 0 : (ctrlH + 4)
      pickerViewportTop = availTop + tabH + 3
      pickerViewportBottom = max(pickerViewportTop + 40, availBottom - ctrlReserve)
      let rowH: CGFloat = 38
      var sy = pickerViewportTop
      for row in scrollRows {
        let colW = tileUsableW / CGFloat(max(1, row.count))
        var x = sidePad
        for (i, k) in row.enumerated() {
          k.bounds = CGRect(x: x + 1, y: sy + 1, width: max(1, colW - 2), height: max(1, rowH - 2))
          let hl = i == 0 ? -24 : x
          let hr = i == row.count - 1 ? width + 24 : x + colW
          k.cellBounds = CGRect(x: hl, y: sy, width: hr - hl, height: rowH)
          k.hitBounds = k.cellBounds
          x += colW
        }
        sy += rowH
      }
      let contentBottom = scrollRows.isEmpty ? pickerViewportBottom : (sy + 4)
      pickerMaxScrollY = max(0, contentBottom - pickerViewportBottom)
      pickerScrollY = max(0, min(pickerMaxScrollY, pickerScrollY))
      tunerMaxScrollX = 0
      tunerScrollX = 0
    } else if inTuner && pickerScrollable {
      var hy = availTop
      for (r, row) in rows.enumerated() {
        let totalWeight = max(0.01, row.reduce(CGFloat(0)) { $0 + $1.weight })
        let unitW = usableW / totalWeight
        var x = sidePad
        let hitTop = r == 0 ? (hasSuggestionBarSpace() ? keysTop : -24) : hy
        for (i, k) in row.enumerated() {
          let w = unitW * k.weight
          k.bounds = CGRect(x: x, y: hy, width: w, height: baseRowH)
          let hl = i == 0 ? -24 : x
          let hr = i == row.count - 1 ? width + 24 : x + w
          k.cellBounds = CGRect(x: hl, y: hitTop, width: hr - hl, height: (hy + baseRowH) - hitTop)
          k.hitBounds = k.cellBounds
          x += w
        }
        hy += baseRowH
      }
      tunerHeaderDividerY = hy + 1.5
      pickerViewportTop = hy + anchorDivider
      pickerViewportBottom = max(pickerViewportTop + 40, availBottom)
      let optAvailH = pickerViewportBottom - pickerViewportTop
      let needsVScroll = CGFloat(scrollRows.count) * baseRowH > optAvailH + 0.5
      let optRowH = needsVScroll ? computeScrollableCandidateRowHeight(max(60, optAvailH)) : baseRowH
      let optUsableW = needsVScroll ? max(40, usableW - 6) : usableW
      var sy = pickerViewportTop
      for (r, row) in scrollRows.enumerated() {
        let totalWeight = max(0.01, row.reduce(CGFloat(0)) { $0 + $1.weight })
        let xScrollRow = wideTuner && Self.isTunerOptionRow(row) && totalWeight > 10.001
        let unitW = optUsableW / (xScrollRow ? 10.0 : totalWeight)
        if xScrollRow {
          tunerMaxScrollX = max(tunerMaxScrollX, max(0, unitW * totalWeight - optUsableW))
        }
        var x = sidePad
        let hitTop = r == 0 ? (pickerViewportTop - 4) : sy
        for (i, k) in row.enumerated() {
          let w = unitW * k.weight
          k.bounds = CGRect(x: x, y: sy, width: w, height: optRowH)
          let hl = (i == 0 && !xScrollRow) ? -24 : x
          let hr = (i == row.count - 1 && !xScrollRow) ? width + 24 : x + w
          k.cellBounds = CGRect(x: hl, y: hitTop, width: hr - hl, height: (sy + optRowH) - hitTop)
          k.hitBounds = k.cellBounds
          x += w
        }
        sy += optRowH
      }
      pickerMaxScrollY = scrollRows.isEmpty ? 0 : max(0, sy - pickerViewportBottom)
      pickerScrollY = max(0, min(pickerMaxScrollY, pickerScrollY))
      tunerScrollX = max(0, min(tunerMaxScrollX, tunerScrollX))
    } else if pickerScrollable {
      let topRowIsHdr = !topRowIsStrip && !rows.isEmpty && Self.isSectionHeaderRow(rows[0])
      var hy = availTop
      for (r, row) in rows.enumerated() {
        let rh: CGFloat =
          (r == 0 && topRowIsStrip)
          ? topStripH
          : ((r == 0 && topRightCtrls && topRowIsHdr) ? topHeaderH : baseRowH)
        let totalWeight = max(0.01, row.reduce(CGFloat(0)) { $0 + $1.weight })
        let unitW = usableW / totalWeight
        var x = sidePad
        let hitTop = r == 0 ? (hasSuggestionBarSpace() ? keysTop : -24) : hy
        for (i, k) in row.enumerated() {
          let w = unitW * k.weight
          k.bounds = CGRect(x: x, y: hy, width: w, height: rh)
          let hl = i == 0 ? -24 : x
          let hr = i == row.count - 1 ? width + 24 : x + w
          k.cellBounds = CGRect(x: hl, y: hitTop, width: hr - hl, height: (hy + rh) - hitTop)
          k.hitBounds = k.cellBounds
          x += w
        }
        hy += rh
      }
      pickerViewportTop = hy + ((topRightCtrls && (topRowIsHdr || topRowIsStrip)) ? topHeaderGap : 0)
      pickerViewportBottom = max(pickerViewportTop + 40, availBottom)
      let vpAvailH = pickerViewportBottom - pickerViewportTop
      let rowH = computeScrollableCandidateRowHeight(max(60, vpAvailH))
      var sy = pickerViewportTop
      let inlineGap = Self.pickerInlineSectionGapPt
      for (r, row) in scrollRows.enumerated() {
        let isHdr = Self.isSectionHeaderRow(row)
        let isInlineStart = Self.isInlineSectionStartRow(row)
        if isHdr && (r > 0 || (!topRowIsHdr && !topRowIsStrip)) {
          sy += sectionGap
        } else if isInlineStart && (r > 0 || !topRowIsStrip) {
          sy += inlineGap
        }
        let rh = isHdr ? headerH : rowH
        let totalWeight = max(0.01, row.reduce(CGFloat(0)) { $0 + $1.weight })
        let unitW = tileUsableW / totalWeight
        var x = sidePad
        for (i, k) in row.enumerated() {
          let w = unitW * k.weight
          k.bounds = CGRect(x: x, y: sy, width: w, height: rh)
          let hl = i == 0 ? -24 : x
          let hr = i == row.count - 1 ? width + 24 : x + w
          k.cellBounds = CGRect(x: hl, y: sy, width: hr - hl, height: rh)
          k.hitBounds = k.cellBounds
          x += w
        }
        sy += rh
      }
      let contentBottom = scrollRows.isEmpty ? pickerViewportBottom : sy
      pickerMaxScrollY = max(0, contentBottom - pickerViewportBottom)
      pickerScrollY = max(0, min(pickerMaxScrollY, pickerScrollY))
      tunerScrollX = 0
    } else {
      tunerScrollX = 0
      var tunerOptRows = 0
      var tunerHdrRows = 0
      if inTuner {
        for row in rows {
          if Self.isTunerOptionRow(row) { tunerOptRows += 1 } else { tunerHdrRows += 1 }
        }
      }
      var tunerOptRowH = baseRowH
      if inTuner && tunerOptRows > 0 {
        let optTopEst = availTop + CGFloat(tunerHdrRows) * baseRowH + (tunerHdrRows > 0 ? anchorDivider : 0)
        let optAvailH = max(60, availBottom - optTopEst)
        tunerOptRowH = max(33, min(baseRowH, optAvailH / CGFloat(tunerOptRows)))
      }
      var pickerTileRowH = baseRowH
      let inlineGap = Self.pickerInlineSectionGapPt
      if topRightCtrls {
        var tileRows = 0
        var fixedH: CGFloat = 0
        for (r, row) in rows.enumerated() {
          let isHdr = Self.isSectionHeaderRow(row)
          let isInlineStart = Self.isInlineSectionStartRow(row)
          if r == 0 && topRowIsStrip {
            fixedH += topStripH + topHeaderGap
          } else if r == 0 && isHdr {
            fixedH += topHeaderH + topHeaderGap
          } else if isHdr {
            let hasGap = r > 0 && !(r == 1 && topRowIsStrip)
            fixedH += (hasGap ? sectionGap : 0) + headerH
          } else {
            if isInlineStart && r > 0 && !(r == 1 && topRowIsStrip) {
              fixedH += inlineGap
            }
            tileRows += 1
          }
        }
        if tileRows > 0 && fixedH + CGFloat(tileRows) * baseRowH > availH + 0.5 {
          let tileAvailH = max(33 * CGFloat(tileRows), availH - fixedH)
          pickerTileRowH = max(33, min(baseRowH, tileAvailH / CGFloat(tileRows)))
        }
        topRightRow0H = pickerTileRowH
      }
      var sy = availTop
      for (r, row) in rows.enumerated() {
        let isHdr = Self.isSectionHeaderRow(row)
        let isInlineStart = Self.isInlineSectionStartRow(row)
        let isStripRow = r == 0 && topRowIsStrip
        let isTopHdr = r == 0 && !isStripRow && topRightCtrls && isHdr
        let isOpt = inTuner && Self.isTunerOptionRow(row)
        if r > 0 && isHdr && !(r == 1 && topRowIsStrip) {
          sy += sectionGap
        } else if r > 0 && isInlineStart && !(r == 1 && topRowIsStrip) {
          sy += inlineGap
        } else if isOpt && r > 0 && !Self.isTunerOptionRow(rows[r - 1]) {
          tunerHeaderDividerY = sy + 1.5
          sy += anchorDivider
        }
        let rh: CGFloat =
          isStripRow
          ? topStripH
          : (isTopHdr ? topHeaderH : (isHdr ? headerH : (isOpt ? tunerOptRowH : (topRightCtrls ? pickerTileRowH : baseRowH))))
        let totalWeight = max(0.01, row.reduce(CGFloat(0)) { $0 + $1.weight })
        let unitW = usableW / totalWeight
        var x = sidePad
        let hitTop = r == 0 ? (hasSuggestionBarSpace() ? keysTop : -24) : sy
        for (i, k) in row.enumerated() {
          let w = unitW * k.weight
          k.bounds = CGRect(x: x, y: sy, width: w, height: rh)
          let hl = i == 0 ? -24 : x
          let hr = i == row.count - 1 ? width + 24 : x + w
          k.cellBounds = CGRect(x: hl, y: hitTop, width: hr - hl, height: (sy + rh) - hitTop)
          k.hitBounds = k.cellBounds
          x += w
        }
        sy += rh + ((isTopHdr || isStripRow) ? topHeaderGap : 0)
      }
    }

    // Position compact pinned controls: top-right of Row 0 across all candidate list, tree, and
    // equalizer modes, or bottom-right corner on the visual Emoji picker.
    if !pickerControls.isEmpty {
      let unitW = usableW / 10.0
      let ctrlGap: CGFloat = 4
      let topRightPinned = inTuner || topRightCtrls
      let topRowIsHdr = topRightCtrls && !topRowIsStrip && !rows.isEmpty && Self.isSectionHeaderRow(rows[0])
      let topRowH: CGFloat =
        inTuner ? baseRowH : (topRowIsStrip ? topStripH : (topRowIsHdr ? topHeaderH : topRightRow0H))
      let padV: CGFloat = topRowIsHdr ? 2 : 3
      let ctrlRight =
        topRightPinned ? (width - sidePad) : (width - sidePad - (pickerScrollable ? (scrollBarReserve + 2) : 0))
      let ctrlTop = topRightPinned ? (availTop + padV) : (availBottom - ctrlH)
      let ctrlBottom = topRightPinned ? (availTop + topRowH - padV) : availBottom
      var rightCursor = ctrlRight
      for i in stride(from: pickerControls.count - 1, through: 0, by: -1) {
        let k = pickerControls[i]
        let cw = unitW * k.weight
        let cl = rightCursor - cw
        k.bounds = CGRect(x: cl, y: ctrlTop, width: cw, height: max(1, ctrlBottom - ctrlTop))
        let hl = i == 0 ? (cl - 2) : (cl - ctrlGap * 0.5)
        let hr = i == pickerControls.count - 1 ? (width + 24) : (rightCursor + ctrlGap * 0.5)
        let ht = topRightPinned ? (hasSuggestionBarSpace() ? keysTop : -24) : (ctrlTop - 2)
        let hb =
          topRightPinned
          ? (availTop + topRowH + ((inTuner || topRowIsHdr || topRowIsStrip) ? 1 : 0))
          : (max(bounds.height, ctrlBottom + bottomPad) + 48)
        k.cellBounds = CGRect(x: hl, y: ht, width: hr - hl, height: hb - ht)
        k.hitBounds = k.cellBounds
        rightCursor = cl - ctrlGap
      }
    }

    if topRowIsStrip {
      layoutPickerTopStrip(topY: availTop, stripH: topStripH, width: width)
    } else {
      pickerTopStripRects.removeAll(keepingCapacity: true)
      pickerTopStripMaxScrollX = 0
      pickerTopStripScrollX = 0
    }
  }

  // MARK: - Suggest List Top Punctuation & Emoji Strip

  func layoutPickerTopStrip(topY: CGFloat, stripH: CGFloat, width: CGFloat) {
    pickerTopStripRects.removeAll(keepingCapacity: true)
    pickerTopStripTop = topY
    pickerTopStripBottom = topY + stripH
    pickerTopStripViewportLeft = sidePad
    let rightEdge =
      !pickerControls.isEmpty ? (pickerControls[0].bounds.minX - 5) : (width - sidePad)
    pickerTopStripViewportRight = max(pickerTopStripViewportLeft + 24, rightEdge)
    let padY: CGFloat = 3
    let punctW: CGFloat = 24
    let emojiW: CGFloat = 30
    let punctGap: CGFloat = 1.5
    let emojiGap: CGFloat = 1
    let zoneGap: CGFloat = 7
    var x = pickerTopStripViewportLeft
    for i in 0..<pickerTopStripItems.count {
      if i > 0 {
        if i == pickerTopStripPunctCount && pickerTopStripPunctCount > 0 {
          x += zoneGap
        } else {
          x += (i < pickerTopStripPunctCount) ? punctGap : emojiGap
        }
      }
      let w = (i < pickerTopStripPunctCount) ? punctW : emojiW
      pickerTopStripRects.append(CGRect(x: x, y: topY + padY, width: w, height: max(1, stripH - 2 * padY)))
      x += w
    }
    pickerTopStripMaxScrollX = max(0, x - pickerTopStripViewportRight)
    pickerTopStripScrollX = max(0, min(pickerTopStripMaxScrollX, pickerTopStripScrollX))
  }

  func hitPickerTopStripSlot(at pt: CGPoint) -> Int {
    guard hasPickerTopStrip(),
      pt.x >= pickerTopStripViewportLeft - 2 && pt.x <= pickerTopStripViewportRight + 2,
      pt.y >= pickerTopStripTop - 4 && pt.y <= pickerTopStripBottom + 2
    else { return -1 }
    let sx = pt.x + pickerTopStripScrollX
    for i in 0..<min(pickerTopStripRects.count, pickerTopStripItems.count) {
      let r = pickerTopStripRects[i]
      if sx >= r.minX - 2 && sx <= r.maxX + 2 {
        return i
      }
    }
    return -1
  }

  func drawPickerTopStrip(in ctx: CGContext) {
    let barTop = max(0, pickerTopStripTop - 2)
    let barBottom = pickerTopStripBottom
    let stripBg = palette.barBg
    ctx.setFillColor(stripBg.cgColor)
    ctx.fill(CGRect(x: 0, y: barTop, width: bounds.width, height: max(0, barBottom - barTop)))
    let hair: CGFloat = 0.75
    ctx.setFillColor(palette.topBorder.cgColor)
    if barTop > 0.5 {
      ctx.fill(CGRect(x: 0, y: barTop, width: bounds.width, height: hair))
    }
    ctx.fill(CGRect(x: 0, y: barBottom - hair, width: bounds.width, height: hair))

    let pillR: CGFloat = 7
    let divColor = KeyboardSettings.blend(stripBg, palette.barInk, t: isDarkMode ? 0.24 : 0.20)
    ctx.saveGState()
    ctx.clip(
      to: CGRect(
        x: pickerTopStripViewportLeft, y: pickerTopStripTop,
        width: max(0, pickerTopStripViewportRight - pickerTopStripViewportLeft),
        height: max(0, barBottom - pickerTopStripTop)))
    ctx.translateBy(x: -pickerTopStripScrollX, y: 0)

    let n = min(pickerTopStripItems.count, pickerTopStripRects.count)
    for i in 0..<n {
      let box = pickerTopStripRects[i]
      let visL = box.minX - pickerTopStripScrollX
      let visR = box.maxX - pickerTopStripScrollX
      if visR < pickerTopStripViewportLeft - 2 || visL > pickerTopStripViewportRight + 2 { continue }
      if i == pickerTopStripPunctCount && pickerTopStripPunctCount > 0 {
        let prevBox = pickerTopStripRects[i - 1]
        let divX = (prevBox.maxX + box.minX) * 0.5
        ctx.setFillColor(divColor.cgColor)
        ctx.fill(CGRect(x: divX - 0.5, y: box.minY + 4, width: 1.0, height: max(1, box.height - 8)))
      }
      let pressed = i == pickerTopStripPressed
      if pressed {
        ctx.setFillColor(palette.keyPressed.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: pillR).cgPath)
        ctx.fillPath()
      }
      let item = pickerTopStripItems[i]
      let isEmoji = item.isEmoji
      drawFittedCenteredLabel(
        item.display,
        in: box,
        baseSize: isEmoji ? 19 : 16,
        maxWidth: box.width - 3,
        maxHeight: box.height - 4,
        color: pressed ? palette.ink : palette.barInk,
        strong: !isEmoji,
        in: ctx
      )
    }
    ctx.restoreGState()

    drawHorizontalStripFadesAndThumb(
      in: ctx,
      viewL: pickerTopStripViewportLeft,
      viewR: pickerTopStripViewportRight,
      fadeTop: pickerTopStripTop,
      bottom: barBottom,
      scrollX: pickerTopStripScrollX,
      maxScrollX: pickerTopStripMaxScrollX,
      baseStripColor: stripBg,
      showThumb: pickerTopStripScrollX > 1 || pickerTopStripDragging
    )
  }

  // MARK: - Picker Scrollbars & Shading

  func pickerShadeColor(_ t: Float) -> UIColor {
    let clamped = CGFloat(max(0, min(1, t)))
    if clamped <= 0.45 {
      return KeyboardSettings.blend(palette.pickerNear, palette.pickerMid, t: clamped / 0.45)
    }
    return KeyboardSettings.blend(palette.pickerMid, palette.pickerFar, t: (clamped - 0.45) / 0.55)
  }

  func drawPickerScrollbarAndFade(in ctx: CGContext) {
    let trackW: CGFloat = 2.5
    let rightEdge = bounds.width - sidePad - 6
    let trackLeft = bounds.width - sidePad - 1.5 - trackW
    drawVerticalScrollbarAndFade(
      in: ctx,
      left: sidePad,
      fadeRight: rightEdge,
      trackLeft: trackLeft,
      viewTop: pickerViewportTop,
      viewBottom: pickerViewportBottom,
      scrollY: pickerScrollY,
      maxScrollY: pickerMaxScrollY
    )
  }

  func drawVerticalScrollbarAndFade(
    in ctx: CGContext,
    left: CGFloat,
    fadeRight: CGFloat,
    trackLeft: CGFloat,
    viewTop: CGFloat,
    viewBottom: CGFloat,
    scrollY: CGFloat,
    maxScrollY: CGFloat
  ) {
    if scrollY < maxScrollY - 2 {
      let fadeH: CGFloat = 14
      let steps = 4
      let stepH = fadeH / CGFloat(steps)
      for i in 0..<steps {
        let a = (32.0 + 150.0 * (CGFloat(i + 1) / CGFloat(steps))) / 255.0
        ctx.setFillColor(palette.tray.withAlphaComponent(a).cgColor)
        let top = viewBottom - fadeH + CGFloat(i) * stepH
        ctx.fill(CGRect(x: left, y: top, width: max(0, fadeRight - left), height: stepH + 0.5))
      }
    }
    let trackW: CGFloat = 2.5
    let trackTop = viewTop + 3
    let trackBottom = viewBottom - 4
    let trackH = max(12, trackBottom - trackTop)
    let trackR = trackW * 0.5
    let trackRect = CGRect(x: trackLeft, y: trackTop, width: trackW, height: trackH)
    ctx.setFillColor(palette.indicatorTrack.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: trackRect, cornerRadius: trackR).cgPath)
    ctx.fillPath()

    let viewH = max(1, viewBottom - viewTop)
    let contentH = viewH + maxScrollY
    let visibleFrac = min(1.0, viewH / max(1, contentH))
    let thumbH = max(18, trackH * visibleFrac)
    let scrollFrac = maxScrollY > 0.5 ? (scrollY / maxScrollY) : 0
    let thumbTop = trackTop + scrollFrac * (trackH - thumbH)
    let thumbRect = CGRect(x: trackLeft, y: thumbTop, width: trackW, height: thumbH)
    ctx.setFillColor(palette.indicator.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: thumbRect, cornerRadius: trackR).cgPath)
    ctx.fillPath()
  }
}
