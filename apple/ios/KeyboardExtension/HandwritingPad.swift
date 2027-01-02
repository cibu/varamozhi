import CoreGraphics
import QuartzCore
import UIKit

/// Built-in 100% offline Malayalam handwriting pad (matching Android `v1.65.13`
/// `HandwritingPad.java`, powered locally by `HandwritingRecognizer` with zero network / ML Kit).
///
/// Supports:
/// - Triggering by dragging upward/inward from non-letter meta keys (`Space`, `:`, `Backspace`, etc.)
///   or seamlessly from start-anywhere `a-z` strokes classified as handwriting by `StrokeIntent`.
/// - Up to 24 strokes on a stationary canvas with smooth `350ms` hold + `1450ms` time-based ink
///   fade (`CADisplayLink` at 30fps, stopped as soon as ink reaches floor alpha `38/255`) and
///   overwrite-layer unwrapping via `HandwritingRecognizer.segmentStrokeLayers`.
/// - Horizontally scrollable `36pt` candidate strip at the top of the pad (pull-down or `▾` to
///   expand into a vertically scrollable 32-candidate zero-gap shaded mosaic), bottom-left `⌫`
///   undo-last-stroke button, competing glide alternatives + grid toggle, and bottom-right `×`.
/// - `glideHwStrip`: compact `36pt` dual-candidate handwriting strip shown at the top of
///   `glidePicker` / `spacePredPicker` when a start-anywhere stroke is plausibly handwritten.
final class HandwritingPad {
  private unowned let view: KeyboardView

  static let glideHwStripHeight: CGFloat = KeyboardView.suggestionBarHeightPt
  static let glideHwMaxChips = 5
  static let settleSeconds: TimeInterval = 0.90
  static let settleSecondsMulti: TimeInterval = 1.05
  static let fadeHoldMs: Int64 = 350
  static let fadeDurationMs: Int64 = 1450
  static let fadeFloorAlpha: Int = 38
  static let maxResults = 32
  static let altGlideMaxChips = 3
  static let maxStrokePts = 512

  // Dual-candidate handwriting strip docked inside glide / Suggest pickers.
  var glideHwStripRect: CGRect = .zero
  var glideHwPencilRect: CGRect = .zero
  var glideHwChipRects: [CGRect] = []
  var glideHwTouching = false
  /// `-2` none, `-1` pencil button, `>= 0` handwriting chip index.
  var glideHwPressed = -2

  // Full-pad handwriting state.
  var hwActive = false
  private var hwDrawing = false
  private var hwExpanded = false
  private var hwFromMetaKey = false
  private var hwSuppressAutoAccept = false
  var hwOriginKey: KeyboardView.Key?
  var hwDownPt: CGPoint = .zero
  private var hwEntryPt: CGPoint = .zero
  private var hwStrokes: [HandwritingRecognizer.Stroke] = []
  private var hwStrokeLayers: [Int] = []
  private var hwActiveLayer = 0
  private var hwRawStroke0: HandwritingRecognizer.Stroke?

  private var hwCurX: [Float] = []
  private var hwCurY: [Float] = []
  private var hwCurT: [Int64] = []
  private var hwCurStartMs: Int64 = 0

  // Horizontal candidate strip scroll & pull-down expand.
  private var hwStripViewportLeft: CGFloat = 0
  private var hwStripViewportRight: CGFloat = 0
  private var hwStripScrollX: CGFloat = 0
  private var hwStripMaxScrollX: CGFloat = 0
  private var hwStripTouchActive = false
  private var hwStripDragging = false
  private var hwStripPullArmed = false
  private var hwStripDownPt: CGPoint = .zero
  private var hwStripStartScrollX: CGFloat = 0

  // Expanded 32-candidate zero-gap mosaic scroll state.
  private var hwScrollable = false
  private var hwScrollY: CGFloat = 0
  private var hwMaxScrollY: CGFloat = 0
  private var hwScrollTouchActive = false
  private var hwScrolling = false
  private var hwScrollDownY: CGFloat = 0
  private var hwScrollStartY: CGFloat = 0
  private var hwExpandedViewportTop: CGFloat = 0
  private var hwExpandedViewportBottom: CGFloat = 0
  private var hwChipShades: [Float] = []

  private var hwResult: HandwritingRecognizer.Result = .empty
  private var hwAltGlideResult: GlideDecoder.Result = .empty
  private var hwAltGlideAttachMode = false

  /// `-2` none, `-1` close `×`, `-3` expand `▾`, `-4` switch to glide picker, `-6` undo last stroke,
  /// `>= 0` handwriting chip, `<= -100` competing glide chip.
  private var hwPressedChip = -2
  private var hwPadRect: CGRect = .zero
  private var hwStripRect: CGRect = .zero
  private var hwCloseRect: CGRect = .zero
  private var hwUndoRect: CGRect = .zero
  private var hwExpandRect: CGRect = .zero
  private var hwAltGlideMoreRect: CGRect = .zero
  private var hwChipRects: [CGRect] = []
  private var hwAltGlideChipRects: [CGRect] = []

  private var settleTimer: Timer?
  private var fadeDisplayLink: CADisplayLink?

  private final class DisplayLinkProxy: NSObject {
    weak var owner: HandwritingPad?
    init(owner: HandwritingPad) {
      self.owner = owner
    }
    @objc func tick(_ link: CADisplayLink) {
      owner?.onFadeTick()
    }
  }

  init(view: KeyboardView) {
    self.view = view
    hwCurX.reserveCapacity(Self.maxStrokePts)
    hwCurY.reserveCapacity(Self.maxStrokePts)
    hwCurT.reserveCapacity(Self.maxStrokePts)
  }

  deinit {
    stopTimers()
  }

  // MARK: - Queries

  /// True for non-letter, non-digit meta keys (`Space`, `:`, `-`, `Backspace`, `1#൧`, `,`, etc.)
  /// from which dragging upward/inward opens the offline handwriting pad.
  static func isHandwritingStartKey(_ k: KeyboardView.Key?) -> Bool {
    guard let k, k.code != .spacer else { return false }
    if k.code == .text && k.value.count == 1, let scalar = k.value.lowercased().unicodeScalars.first {
      let v = scalar.value
      if (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39) {
        return false
      }
    }
    return true
  }

  var isExpanded: Bool { hwActive && hwExpanded }
  var strokeCount: Int { hwStrokes.count + (hwCurX.count >= 2 ? 1 : 0) }
  var activeLayer: Int { hwActiveLayer }

  /// True when the compact top handwriting strip should appear inside a candidate picker.
  var hasGlideHwStrip: Bool {
    (view.page == .glidePicker || view.page == .spacePredPicker)
      && !view.glideTuneMode
      && !view.settingsOpen
      && !view.glideAltHwResult.isEmpty
  }

  var glideHwStripReserve: CGFloat {
    hasGlideHwStrip ? (Self.glideHwStripHeight + 3) : 0
  }

  /// Stationary canvas: pan offset is always `0` so multi-stroke clusters stay aligned.
  var handwritingPanX: CGFloat { 0 }

  private static func uptimeMs() -> Int64 {
    Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
  }

  private static func eventTimeMs(_ event: UIEvent?) -> Int64 {
    if let ts = event?.timestamp, ts > 0 {
      return Int64(ts * 1000.0)
    }
    return uptimeMs()
  }

  // MARK: - Dual Glide/Handwriting Top Strip (`glideHwStrip`)

  func layoutGlideHwStrip(width: CGFloat) {
    glideHwChipRects.removeAll(keepingCapacity: true)
    glideHwPencilRect = .zero
    glideHwStripRect = .zero
    guard hasGlideHwStrip, width > 0 else { return }

    let pad = view.sidePad
    let innerW = max(120, width - 2 * pad)
    let top = view.keysTop + 2
    let h = Self.glideHwStripHeight
    let gap: CGFloat = 3
    glideHwStripRect = CGRect(x: pad, y: top, width: innerW, height: h)
    let penW: CGFloat = 38
    glideHwPencilRect = CGRect(x: pad + innerW - penW, y: top, width: penW, height: h)

    let shown = min(view.glideAltHwResult.candidates.count, Self.glideHwMaxChips)
    if shown > 0 {
      let avail = max(40, innerW - penW - gap - CGFloat(shown - 1) * gap)
      let cw = avail / CGFloat(shown)
      for i in 0..<shown {
        let l = pad + CGFloat(i) * (cw + gap)
        glideHwChipRects.append(CGRect(x: l, y: top, width: cw, height: h))
      }
    }
  }

  func hitTestGlideHwStrip(at pt: CGPoint) -> Int {
    guard hasGlideHwStrip else { return -2 }
    let slop: CGFloat = 3
    if !glideHwPencilRect.isEmpty && glideHwPencilRect.insetBy(dx: -slop, dy: -slop).contains(pt) {
      return -1
    }
    for (i, r) in glideHwChipRects.enumerated() {
      if pt.x >= r.minX && pt.x <= r.maxX && pt.y >= r.minY - slop && pt.y <= r.maxY + slop {
        return i
      }
    }
    return -2
  }

  func drawGlideHwStrip(in ctx: CGContext) {
    guard !glideHwStripRect.isEmpty else { return }
    let dark = view.isDarkMode
    let chipR: CGFloat = 6
    let baseBg = KeyboardSettings.blend(view.palette.tray, view.palette.keyBg, t: dark ? 0.56 : 0.64)
    let fg = KeyboardSettings.blend(view.palette.ink, view.palette.mutedInk, t: 0.22)
    let border = view.palette.topBorder.withAlphaComponent(dark ? 0.40 : 0.33)

    let cands = view.glideAltHwResult.candidates
    for i in 0..<min(glideHwChipRects.count, cands.count) {
      let r = glideHwChipRects[i]
      let pressed = glideHwTouching && glideHwPressed == i
      ctx.setFillColor((pressed ? view.palette.keyPressed : baseBg).cgColor)
      ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: chipR).cgPath)
      ctx.fillPath()

      ctx.setStrokeColor(border.cgColor)
      ctx.setLineWidth(max(1, 0.75))
      ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: chipR).cgPath)
      ctx.strokePath()

      view.drawFittedCenteredLabel(
        cands[i].display,
        in: r,
        baseSize: KeyboardView.candidateTextPt,
        maxWidth: r.width - 8,
        maxHeight: r.height - 6,
        color: fg,
        strong: false,
        in: ctx
      )
    }

    if !glideHwPencilRect.isEmpty {
      let pressed = glideHwTouching && glideHwPressed == -1
      let pbg =
        pressed
        ? view.palette.keyPressed
        : KeyboardSettings.blend(view.palette.tray, view.palette.trayInk, t: dark ? 0.14 : 0.08)
      ctx.setFillColor(pbg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: glideHwPencilRect, cornerRadius: chipR).cgPath)
      ctx.fillPath()
      KeyIconPainter.drawPencil(in: ctx, box: glideHwPencilRect, color: view.palette.trayInk)
    }
  }

  // MARK: - Pad Entry / Exit

  private func hwAltGlideList() -> [GlideDecoder.Candidate] {
    guard !hwAltGlideResult.isEmpty else { return [] }
    let primary = hwAltGlideAttachMode ? hwAltGlideResult.join : hwAltGlideResult.space
    if !primary.isEmpty { return primary }
    return hwAltGlideAttachMode ? hwAltGlideResult.space : hwAltGlideResult.join
  }

  /// Shifts and uniformly shrinks a raw `a-z` stroke (only when needed) so it sits cleanly inside `hwPadRect`.
  private func fitStrokeToPad(_ raw: HandwritingRecognizer.Stroke) -> HandwritingRecognizer.Stroke {
    guard raw.count >= 1, !hwPadRect.isEmpty else { return raw }
    let padX: CGFloat = 12
    let padTop: CGFloat = 12
    let padBot: CGFloat = 48
    let boxL = hwPadRect.minX + padX
    let boxR = max(boxL + 24, hwPadRect.maxX - padX)
    let boxT = hwPadRect.minY + padTop
    let boxB = max(boxT + 24, hwPadRect.maxY - padBot)

    var minX = raw.xs[0], maxX = raw.xs[0]
    var minY = raw.ys[0], maxY = raw.ys[0]
    for i in 1..<raw.count {
      if raw.xs[i] < minX { minX = raw.xs[i] }
      if raw.xs[i] > maxX { maxX = raw.xs[i] }
      if raw.ys[i] < minY { minY = raw.ys[i] }
      if raw.ys[i] > maxY { maxY = raw.ys[i] }
    }
    let sw = max(Float(1), maxX - minX)
    let sh = max(Float(1), maxY - minY)
    let sc = min(Float(1), min(Float(boxR - boxL) / sw, Float(boxB - boxT) / sh))
    let cx = 0.5 * (minX + maxX)
    let cy = 0.5 * (minY + maxY)
    let halfW = 0.5 * sw * sc
    let halfH = 0.5 * sh * sc
    let targetCx = max(Float(boxL) + halfW, min(Float(boxR) - halfW, cx))
    let targetCy = max(Float(boxT) + halfH, min(Float(boxB) - halfH, cy))

    var ox = [Float](repeating: 0, count: raw.count)
    var oy = [Float](repeating: 0, count: raw.count)
    for i in 0..<raw.count {
      ox[i] = (raw.xs[i] - cx) * sc + targetCx
      oy[i] = (raw.ys[i] - cy) * sc + targetCy
    }
    let ot = raw.ts.map { Array($0.prefix(raw.count)) }
    return HandwritingRecognizer.Stroke(
      xs: ox, ys: oy, count: raw.count, startMs: raw.startMs, endMs: raw.endMs, ts: ot)
  }

  /// Opens the pad directly while the user is dragging upward/inward from a meta key.
  func enterHandwriting(at pt: CGPoint) {
    view.cancelTimers()
    stopTimers()
    view.dismissKeyPopup()
    view.fadeGlideSign()
    view.activeKey = nil
    view.tapDownKey = nil
    if view.touchMode == .spaceDrag || view.touchMode == .spaceFlick || view.touchMode == .backspaceSwipe {
      view.touchMode = .idle
    }
    view.spaceDragMoved = false
    view.backspaceSwipeWords = 0
    view.gestureStartKey = nil
    view.gestureState = .none
    view.activeFlickAlt = nil
    view.clearAutoGlideUndo()

    hwActive = true
    hwDrawing = true
    hwExpanded = false
    hwFromMetaKey = true
    hwSuppressAutoAccept = false
    hwPressedChip = -2
    hwStrokes.removeAll(keepingCapacity: true)
    hwStrokeLayers.removeAll(keepingCapacity: true)
    hwActiveLayer = 0
    hwRawStroke0 = nil
    clearCurrentStroke()
    hwCurStartMs = Self.uptimeMs()
    resetHandwritingScroll()
    hwResult = .empty
    hwAltGlideResult = .empty
    hwAltGlideAttachMode = false
    hwEntryPt = pt
    appendHwPoint(pt, eventTimeMs: hwCurStartMs)
    layoutHandwritingRects(width: view.bounds.width)
    view.performKeyHaptic()
    view.setNeedsDisplay()
    view.rebuildAccessibilityElements()
  }

  /// Opens the pad from a start-anywhere `a-z` stroke classified as handwriting, preserving `stroke0`
  /// on the canvas so stroke 2 can continue seamlessly while keeping competing glide chips reachable.
  func openHandwritingFromStroke(
    rawStroke0: HandwritingRecognizer.Stroke?,
    result: HandwritingRecognizer.Result,
    altGlide: GlideDecoder.Result?,
    altGlideAttach: Bool,
    suppressAuto: Bool
  ) {
    guard !result.isEmpty else { return }
    stopTimers()
    view.dismissKeyPopup()
    view.fadeGlideSign()
    view.clearAutoGlideUndo()

    hwActive = true
    hwDrawing = false
    hwExpanded = false
    hwFromMetaKey = false
    hwSuppressAutoAccept = suppressAuto
    hwPressedChip = -2
    hwStrokes.removeAll(keepingCapacity: true)
    hwStrokeLayers.removeAll(keepingCapacity: true)
    hwActiveLayer = 0
    hwRawStroke0 = rawStroke0
    clearCurrentStroke()
    hwCurStartMs = 0
    resetHandwritingScroll()
    hwResult = result
    hwAltGlideResult = altGlide ?? .empty
    hwAltGlideAttachMode = altGlideAttach
    layoutHandwritingRects(width: view.bounds.width)

    if let s0 = rawStroke0, s0.count >= 1 {
      hwStrokes.append(fitStrokeToPad(s0))
      refreshHandwritingLayers()
      scheduleFadeDisplayLink()
    }
    if !suppressAuto && result.autoAccept && view.settings.autoAcceptGlide {
      scheduleSettleTimer(delay: Self.settleSeconds)
    }
    view.performKeyHaptic()
    view.setNeedsDisplay()
    view.rebuildAccessibilityElements()
  }

  /// Opens the expanded 32-candidate handwriting mosaic (for post-Backspace recovery when the
  /// Suggest bar is disabled).
  func openHandwritingPicker(
    result: HandwritingRecognizer.Result,
    altGlide: GlideDecoder.Result?,
    altGlideAttach: Bool,
    rawStroke0: HandwritingRecognizer.Stroke?
  ) {
    guard !result.isEmpty else { return }
    stopTimers()
    view.dismissKeyPopup()

    hwActive = true
    hwDrawing = false
    hwExpanded = true
    hwFromMetaKey = false
    hwSuppressAutoAccept = false
    hwPressedChip = -2
    hwStrokes.removeAll(keepingCapacity: true)
    hwStrokeLayers.removeAll(keepingCapacity: true)
    hwActiveLayer = 0
    hwRawStroke0 = rawStroke0
    clearCurrentStroke()
    hwCurStartMs = 0
    resetHandwritingScroll()
    hwResult = result
    hwAltGlideResult = altGlide ?? .empty
    hwAltGlideAttachMode = altGlideAttach
    layoutHandwritingRects(width: view.bounds.width)
    view.performKeyHaptic()
    view.setNeedsDisplay()
    view.rebuildAccessibilityElements()
  }

  func closeHandwriting() {
    stopTimers()
    guard hwActive else { return }
    hwActive = false
    hwDrawing = false
    hwExpanded = false
    hwFromMetaKey = false
    hwSuppressAutoAccept = false
    hwOriginKey = nil
    hwPressedChip = -2
    hwStrokes.removeAll(keepingCapacity: true)
    hwStrokeLayers.removeAll(keepingCapacity: true)
    hwActiveLayer = 0
    hwRawStroke0 = nil
    clearCurrentStroke()
    hwCurStartMs = 0
    resetHandwritingScroll()
    hwResult = .empty
    hwAltGlideResult = .empty
    hwAltGlideAttachMode = false
    hwChipRects.removeAll(keepingCapacity: true)
    hwChipShades.removeAll(keepingCapacity: true)
    hwExpandRect = .zero
    hwUndoRect = .zero
    hwAltGlideChipRects.removeAll(keepingCapacity: true)
    hwAltGlideMoreRect = .zero
    view.setNeedsDisplay()
    view.rebuildAccessibilityElements()
  }

  // MARK: - Stroke Recording & Layering

  private func clearCurrentStroke() {
    hwCurX.removeAll(keepingCapacity: true)
    hwCurY.removeAll(keepingCapacity: true)
    hwCurT.removeAll(keepingCapacity: true)
  }

  private func appendHwPoint(_ pt: CGPoint, eventTimeMs: Int64) {
    if hwCurX.count >= Self.maxStrokePts {
      var nx: [Float] = [hwCurX[0]]
      var ny: [Float] = [hwCurY[0]]
      var nt: [Int64] = [hwCurT[0]]
      nx.reserveCapacity(Self.maxStrokePts)
      ny.reserveCapacity(Self.maxStrokePts)
      nt.reserveCapacity(Self.maxStrokePts)
      var i = 2
      while i < hwCurX.count {
        nx.append(hwCurX[i])
        ny.append(hwCurY[i])
        nt.append(hwCurT[i])
        i += 2
      }
      hwCurX = nx
      hwCurY = ny
      hwCurT = nt
    }
    let fx = Float(pt.x)
    let fy = Float(pt.y)
    if let lx = hwCurX.last, let ly = hwCurY.last {
      let dx = fx - lx
      let dy = fy - ly
      if dx * dx + dy * dy < 4.0 {
        return
      }
    }
    hwCurX.append(fx)
    hwCurY.append(fy)
    hwCurT.append(eventTimeMs > 0 ? eventTimeMs : Self.uptimeMs())
  }

  private func resetHandwritingScroll() {
    hwStripScrollX = 0
    hwStripMaxScrollX = 0
    hwStripTouchActive = false
    hwStripDragging = false
    hwStripPullArmed = false
    hwScrollable = false
    hwScrollY = 0
    hwMaxScrollY = 0
    hwScrollTouchActive = false
    hwScrolling = false
  }

  private func refreshHandwritingLayers() {
    hwStrokeLayers = HandwritingRecognizer.segmentStrokeLayers(hwStrokes)
    hwActiveLayer = hwStrokeLayers.last ?? 0
  }

  // MARK: - Layout

  func layoutHandwritingRects(width: CGFloat) {
    hwChipRects.removeAll(keepingCapacity: true)
    hwChipShades.removeAll(keepingCapacity: true)
    hwExpandRect = .zero
    hwUndoRect = .zero
    hwAltGlideChipRects.removeAll(keepingCapacity: true)
    hwAltGlideMoreRect = .zero
    guard width > 0 else { return }

    let pad = max(4, view.sidePad)
    let top = view.keysTop + 2
    let bottom = max(top + 96, view.bounds.height - 3)
    let innerW = max(120, width - 2 * pad)
    let count = hwResult.candidates.count
    let altGlide = hwAltGlideList()
    let hasAltGlide = !altGlide.isEmpty
    let gap: CGFloat = 4

    if hwExpanded {
      let availTop = top
      let availBottom = max(
        availTop + 96,
        view.keysTop + CGFloat(view.geo.height) - view.topPadTrim() - view.bottomPad
      )
      let availH = max(100, availBottom - availTop)
      let unitW = max(28, innerW / 10.0)
      let closeWeight: CGFloat = 1.6
      let glideWeight: CGFloat = hasAltGlide ? 1.6 : 0
      let rightControls = closeWeight + glideWeight
      let baseRowH = KeyboardView.candidateRowHeightPt
      let fitRows = max(1, Int(floor(availH / baseRowH)))

      var desiredW = [CGFloat](repeating: 0, count: count)
      let minTileW = max(1.25, 48.0 / unitW)
      for i in 0..<count {
        let textW = view.measureVisualWidth(
          hwResult.candidates[i].display,
          size: KeyboardView.candidateTextPt,
          strong: false
        )
        let units = (textW + 16) / unitW
        desiredW[i] = max(minTileW, min(4.6, units))
      }
      var packedRows: [[Int]] = []
      hwScrollable = KeyboardView.packCandidateFlowRows(
        desiredW: desiredW,
        count: count,
        fitRows: fitRows,
        rightControls: rightControls,
        outRows: &packedRows
      )
      let rowH = hwScrollable ? view.computeScrollableCandidateRowHeight(availH) : baseRowH
      let ctrlH = max(32, min(38, rowH))
      let scrollBarReserve: CGFloat = hwScrollable ? 6 : 0
      let tileUsableW = max(40, innerW - scrollBarReserve)
      let tileUnitW = tileUsableW / 10.0
      hwExpandedViewportTop = availTop
      hwExpandedViewportBottom = availBottom

      let usedRows = packedRows.count
      let shadeDenom = max(1, usedRows - 1)
      var sy = availTop
      for r in 0..<usedRows {
        let idxs = packedRows[r]
        let rowWeightSum = idxs.reduce(CGFloat(0)) { $0 + desiredW[$1] }
        let scale: CGFloat
        if hwScrollable {
          let lastRow = r == usedRows - 1
          scale = rowWeightSum > 0 ? (lastRow ? min(1.65, 10.0 / rowWeightSum) : (10.0 / rowWeightSum)) : 1
        } else {
          let sharesControlRow = r == fitRows - 1
          let targetSpan = sharesControlRow ? (10.0 - rightControls) : 10.0
          let lastPopulated = r == usedRows - 1
          scale = rowWeightSum > 0 ? (lastPopulated ? min(2.2, targetSpan / rowWeightSum) : (targetSpan / rowWeightSum)) : 1
        }
        var acc: CGFloat = 0
        let rowFrac = Float(r) / Float(shadeDenom)
        for (pos, i) in idxs.enumerated() {
          let w = desiredW[i] * scale
          let midXFrac = Float((acc + w * 0.5) / 10.0)
          let shade: Float =
            (r == 0 && pos == 0)
            ? 0
            : max(
              0,
              min(
                1,
                hwScrollable
                  ? (rowFrac * 0.72 + midXFrac * 0.28)
                  : (rowFrac * 0.62 + midXFrac * 0.48)
              )
            )
          let x = pad + acc * tileUnitW
          hwChipRects.append(CGRect(x: x, y: sy, width: w * tileUnitW, height: rowH))
          hwChipShades.append(shade)
          acc += w
        }
        sy += rowH
      }
      if hwScrollable {
        let contentBottom = packedRows.isEmpty ? availBottom : (availTop + CGFloat(usedRows) * rowH + ctrlH + 2)
        hwMaxScrollY = max(0, contentBottom - availBottom)
        hwScrollY = max(0, min(hwMaxScrollY, hwScrollY))
      } else {
        hwMaxScrollY = 0
        hwScrollY = 0
        hwScrolling = false
      }
      let ctrlRight = pad + innerW - (hwScrollable ? (scrollBarReserve + 2) : 0)
      let ctrlTop = availBottom - ctrlH
      let closeW = unitW * closeWeight
      hwCloseRect = CGRect(x: ctrlRight - closeW, y: ctrlTop, width: closeW, height: ctrlH)
      if hasAltGlide {
        let gw = unitW * glideWeight
        let gr = hwCloseRect.minX - 3
        hwAltGlideMoreRect = CGRect(x: gr - gw, y: ctrlTop, width: gw, height: ctrlH)
      }
      hwStripRect = .zero
      hwPadRect = CGRect(x: pad, y: top, width: innerW, height: max(1, bottom - top))
      return
    }

    // Inline 36pt candidate strip at the top of the stationary writing pad.
    let stripH = KeyboardView.candidateRowHeightPt
    hwStripRect = CGRect(x: pad, y: top, width: innerW, height: stripH)
    let chipTop = top + 2.5
    let chipBot = top + stripH - 4.5
    let chipH = max(12, chipBot - chipTop)
    let innerL = pad + 2
    let innerR = pad + innerW - 2
    let fullViewW = max(30, innerR - innerL)

    if count > 0 {
      let minChipW: CGFloat = 44
      let maxChipW = max(116, fullViewW * 0.44)
      var widths = [CGFloat](repeating: 0, count: count)
      var totalNaturalW: CGFloat = 0
      for i in 0..<count {
        let tw = view.measureVisualWidth(
          hwResult.candidates[i].display, size: KeyboardView.candidateTextPt, strong: false)
        let cw = max(minChipW, min(maxChipW, tw + 18))
        widths[i] = cw
        totalNaturalW += cw
        if i > 0 { totalNaturalW += gap }
      }
      let showExpand = count > 3 || (count > 1 && totalNaturalW > fullViewW)
      let expW: CGFloat = showExpand ? 30 : 0
      let viewR = innerR - (showExpand ? (expW + gap) : 0)
      let viewW = max(30, viewR - innerL)
      hwStripViewportLeft = innerL
      hwStripViewportRight = viewR
      if showExpand {
        let narrowMaxW = max(116, viewW * 0.44)
        for i in 0..<count {
          widths[i] = min(widths[i], narrowMaxW)
        }
      }
      if count <= 3 && totalNaturalW <= viewW {
        let equalW = (viewW - CGFloat(count - 1) * gap) / CGFloat(max(1, count))
        var x = innerL
        for _ in 0..<count {
          let cw = count == 1 ? min(viewW * 0.56, max(widths[0], 72)) : equalW
          hwChipRects.append(CGRect(x: x, y: chipTop, width: cw, height: chipH))
          x += cw + gap
        }
        hwStripMaxScrollX = 0
        hwStripScrollX = 0
      } else {
        var x = innerL
        for i in 0..<count {
          let cw = widths[i]
          hwChipRects.append(CGRect(x: x, y: chipTop, width: cw, height: chipH))
          x += cw + gap
        }
        hwStripMaxScrollX = max(0, (x - gap) - viewR)
        hwStripScrollX = max(0, min(hwStripMaxScrollX, hwStripScrollX))
      }
      if showExpand {
        hwExpandRect = CGRect(x: innerR - expW, y: chipTop, width: expW, height: chipH)
      }
    } else {
      hwStripViewportLeft = innerL
      hwStripViewportRight = innerR
      hwStripMaxScrollX = 0
      hwStripScrollX = 0
    }

    let padTop = top + stripH + 4
    hwPadRect = CGRect(x: pad, y: padTop, width: innerW, height: max(48, bottom - padTop))
    let closeW: CGFloat = 42
    let closeH: CGFloat = 36
    let closeInset: CGFloat = 6
    hwCloseRect = CGRect(
      x: hwPadRect.maxX - closeInset - closeW,
      y: hwPadRect.maxY - closeInset - closeH,
      width: closeW,
      height: closeH
    )

    var barL = hwPadRect.minX + closeInset
    if !hwStrokes.isEmpty && !hwDrawing {
      let undoW: CGFloat = 40
      hwUndoRect = CGRect(x: barL, y: hwCloseRect.minY, width: undoW, height: closeH)
      barL = hwUndoRect.maxX + 6
    }

    if hasAltGlide && !hwDrawing {
      let barR = hwCloseRect.minX - 6
      let barW = barR - barL
      let hasMore =
        altGlide.count > Self.altGlideMaxChips
        || (!hwAltGlideResult.space.isEmpty && !hwAltGlideResult.join.isEmpty)
      let moreW: CGFloat = (hasMore && barW >= 110) ? 34 : 0
      let chipsR = moreW > 0 ? (barR - moreW - gap) : barR
      var cursor = barL
      let lim = min(altGlide.count, Self.altGlideMaxChips)
      for i in 0..<lim {
        let gc = altGlide[i]
        let lbl = gc.attach ? ("+" + gc.text) : gc.text
        let tw = view.measureVisualWidth(lbl, size: 13, strong: false)
        var cw = max(44, min(118, tw + 16))
        if cursor + cw > chipsR {
          if i == 0 && chipsR - cursor >= 40 {
            cw = chipsR - cursor
          } else {
            break
          }
        }
        hwAltGlideChipRects.append(CGRect(x: cursor, y: hwCloseRect.minY, width: cw, height: closeH))
        cursor += cw + gap
      }
      if moreW > 0 && !hwAltGlideChipRects.isEmpty {
        let ml = min(cursor, barR - moreW)
        hwAltGlideMoreRect = CGRect(x: ml, y: hwCloseRect.minY, width: moreW, height: closeH)
      }
    }
  }

  // MARK: - Hit Testing

  private func hitTestControl(at pt: CGPoint) -> Int {
    let slop: CGFloat = 6
    if !hwCloseRect.isEmpty && hwCloseRect.insetBy(dx: -slop, dy: -slop).contains(pt) {
      return -1
    }
    if !hwUndoRect.isEmpty && hwUndoRect.insetBy(dx: -slop, dy: -slop).contains(pt) {
      return -6
    }
    if !hwAltGlideMoreRect.isEmpty && hwAltGlideMoreRect.insetBy(dx: -3, dy: -3).contains(pt) {
      return -4
    }
    for (i, r) in hwAltGlideChipRects.enumerated() {
      if r.insetBy(dx: -2, dy: -3).contains(pt) {
        return -(100 + i)
      }
    }
    if !hwExpanded
      && !hwExpandRect.isEmpty
      && pt.x >= hwExpandRect.minX - 2 && pt.x <= hwExpandRect.maxX + 2
      && pt.y >= hwStripRect.minY - 2 && pt.y <= hwStripRect.maxY + 2
    {
      return -3
    }
    return hwExpanded ? hitTestExpandedChip(at: pt) : hitTestStripChip(at: pt)
  }

  private func hitTestStripChip(at pt: CGPoint) -> Int {
    guard !hwChipRects.isEmpty,
      pt.x >= hwStripViewportLeft - 2 && pt.x <= hwStripViewportRight + 2,
      pt.y >= hwStripRect.minY - 2 && pt.y <= hwStripRect.maxY + 2
    else { return -2 }
    let sx = pt.x + hwStripScrollX
    for (i, r) in hwChipRects.enumerated() {
      if sx >= r.minX - 2 && sx <= r.maxX + 2 {
        return i
      }
    }
    return -2
  }

  private func hitTestExpandedChip(at pt: CGPoint) -> Int {
    guard !hwChipRects.isEmpty,
      pt.y >= hwExpandedViewportTop - 4 && pt.y <= hwExpandedViewportBottom + 2
    else { return -2 }
    let sy = pt.y + hwScrollY
    let shifted = CGPoint(x: pt.x, y: sy)
    for (i, r) in hwChipRects.enumerated() where r.contains(shifted) {
      return i
    }
    return -2
  }

  // MARK: - Touch Handling

  func handleTouchBegan(_ touch: UITouch, event: UIEvent?) {
    settleTimer?.invalidate()
    settleTimer = nil
    let pt = touch.location(in: view)
    hwStripTouchActive = false
    hwStripDragging = false
    hwStripPullArmed = false
    hwScrollTouchActive = false
    hwScrolling = false
    layoutHandwritingRects(width: view.bounds.width)

    let hit = hitTestControl(at: pt)
    if !hwExpanded
      && !hwChipRects.isEmpty
      && pt.x >= hwStripViewportLeft - 2 && pt.x <= hwStripViewportRight + 2
      && pt.y >= hwStripRect.minY - 2 && pt.y <= hwStripRect.maxY + 2
    {
      hwStripTouchActive = true
      hwStripDownPt = pt
      hwStripStartScrollX = hwStripScrollX
    } else if hwExpanded
      && hit != -1 && hit != -4
      && hwScrollable
      && pt.y >= hwExpandedViewportTop - 4 && pt.y <= hwExpandedViewportBottom + 2
    {
      hwScrollTouchActive = true
      hwScrollDownY = pt.y
      hwScrollStartY = hwScrollY
    }

    if hit != -2 {
      hwPressedChip = hit
      hwDrawing = false
      view.performKeyHaptic()
      view.setNeedsDisplay()
      return
    }
    hwPressedChip = -2
    if !hwExpanded && !hwStripTouchActive && pt.y >= hwPadRect.minY - 4 {
      // Starting another stroke confirms handwriting; dismiss single-stroke glide alternatives.
      hwAltGlideResult = .empty
      hwAltGlideChipRects.removeAll(keepingCapacity: true)
      hwAltGlideMoreRect = .zero
      hwSuppressAutoAccept = false
      hwDrawing = true
      clearCurrentStroke()
      hwCurStartMs = Self.eventTimeMs(event)
      appendHwPoint(pt, eventTimeMs: hwCurStartMs)
      view.setNeedsDisplay()
    }
  }

  func handleTouchMoved(_ touch: UITouch, event: UIEvent?) {
    let pt = touch.location(in: view)
    if hwDrawing {
      if let coalesced = event?.coalescedTouches(for: touch), !coalesced.isEmpty {
        for ct in coalesced {
          appendHwPoint(ct.location(in: view), eventTimeMs: Int64(ct.timestamp * 1000.0))
        }
      } else {
        appendHwPoint(pt, eventTimeMs: Self.eventTimeMs(event))
      }
      view.setNeedsDisplay()
      return
    }
    if hwStripTouchActive {
      let sdx = pt.x - hwStripDownPt.x
      let sdy = pt.y - hwStripDownPt.y
      if !hwStripDragging && !hwExpandRect.isEmpty && sdy >= 12 && sdy >= 1.35 * abs(sdx) {
        if !hwStripPullArmed {
          hwStripPullArmed = true
          hwPressedChip = -2
          view.setNeedsDisplay()
        }
        return
      }
      if hwStripPullArmed && sdy < 12 {
        hwStripPullArmed = false
        view.setNeedsDisplay()
      }
      if hwStripMaxScrollX > 0.5 {
        if !hwStripDragging && abs(sdx) >= 8 && abs(sdx) >= abs(sdy) {
          hwStripDragging = true
          hwStripPullArmed = false
          hwPressedChip = -2
          view.setNeedsDisplay()
        }
        if hwStripDragging {
          let nextX = max(0, min(hwStripMaxScrollX, hwStripStartScrollX - sdx))
          if nextX != hwStripScrollX {
            hwStripScrollX = nextX
            view.setNeedsDisplay()
          }
          return
        }
      }
      if !hwStripDragging && !hwStripPullArmed && hwPressedChip >= 0 {
        let now = hitTestStripChip(at: pt)
        if now != hwPressedChip {
          hwPressedChip = -2
          view.setNeedsDisplay()
        }
      }
      return
    }
    if hwScrollTouchActive && hwScrollable {
      let sdy = pt.y - hwScrollDownY
      if !hwScrolling && abs(sdy) >= 10 {
        hwScrolling = true
        hwPressedChip = -2
        view.setNeedsDisplay()
      }
      if hwScrolling {
        let nextY = max(0, min(hwMaxScrollY, hwScrollStartY - sdy))
        if nextY != hwScrollY {
          hwScrollY = nextY
          view.setNeedsDisplay()
        }
      }
      return
    }
    if hwPressedChip != -2 {
      let now = hitTestControl(at: pt)
      if now != hwPressedChip {
        hwPressedChip = -2
        view.setNeedsDisplay()
      }
    }
  }

  func handleTouchEnded(_ touch: UITouch, event: UIEvent?) {
    let pt = touch.location(in: view)
    let wasStripDrag = hwStripDragging
    let wasStripPull = hwStripPullArmed
    let wasExpandedScroll = hwScrolling
    hwStripTouchActive = false
    hwStripDragging = false
    hwStripPullArmed = false
    hwScrollTouchActive = false
    hwScrolling = false

    if hwDrawing {
      appendHwPoint(pt, eventTimeMs: Self.eventTimeMs(event))
      hwDrawing = false
      finishHandwritingStroke()
      return
    }
    if wasStripPull {
      hwPressedChip = -2
      hwExpanded = true
      hwScrollY = 0
      stopTimers()
      layoutHandwritingRects(width: view.bounds.width)
      view.performKeyHaptic()
      view.setNeedsDisplay()
      view.rebuildAccessibilityElements()
      return
    }
    if wasStripDrag || wasExpandedScroll {
      hwPressedChip = -2
      view.setNeedsDisplay()
      return
    }
    let chosen = hwPressedChip
    hwPressedChip = -2
    if chosen == -1 {
      closeHandwriting()
    } else if chosen == -6 {
      undoLastHandwritingStroke()
    } else if chosen == -3 {
      hwExpanded = true
      hwScrollY = 0
      stopTimers()
      layoutHandwritingRects(width: view.bounds.width)
      view.setNeedsDisplay()
      view.rebuildAccessibilityElements()
    } else if chosen == -4 && !hwAltGlideResult.isEmpty {
      let gSnap = hwAltGlideResult
      let gAtt = hwAltGlideAttachMode
      let hSnap = hwResult
      let sSnap = hwRawStroke0
      closeHandwriting()
      view.openGlidePicker(gSnap, attachMode: gAtt, stroke0: sSnap, altHw: hSnap)
    } else if chosen <= -100 {
      let gi = -(chosen + 100)
      let gList = hwAltGlideList()
      if gi >= 0 && gi < gList.count {
        let gc = gList[gi]
        let otherSnap = hwAltGlideAttachMode ? hwAltGlideResult.space : hwAltGlideResult.join
        let hSnap = hwResult
        closeHandwriting()
        view.clearAutoGlideUndo()
        view.performKeyHaptic()
        view.delegate?.keyboardDidCommitGlideCandidate(
          gc, list: gList, otherList: otherSnap, hwAlts: Self.collectHwTexts(hSnap),
          autoAccepted: false)
        view.releaseOneShotShift()
      } else {
        view.setNeedsDisplay()
      }
    } else if chosen >= 0 && chosen < hwResult.candidates.count {
      commitHandwritingChoice(index: chosen, autoAccepted: false)
    } else {
      view.setNeedsDisplay()
    }
  }

  func handleTouchCancelled() {
    stopTimers()
    hwDrawing = false
    clearCurrentStroke()
    hwPressedChip = -2
    hwStripTouchActive = false
    hwStripDragging = false
    hwStripPullArmed = false
    hwScrollTouchActive = false
    hwScrolling = false
    if hwStrokes.isEmpty && hwResult.isEmpty {
      closeHandwriting()
    } else {
      view.setNeedsDisplay()
    }
  }

  // MARK: - Recognition, Undo & Timers

  private func undoLastHandwritingStroke() {
    settleTimer?.invalidate()
    settleTimer = nil
    guard !hwStrokes.isEmpty else {
      closeHandwriting()
      return
    }
    hwStrokes.removeLast()
    hwAltGlideResult = .empty
    hwAltGlideChipRects.removeAll(keepingCapacity: true)
    hwAltGlideMoreRect = .zero
    hwSuppressAutoAccept = false
    if hwStrokes.isEmpty {
      closeHandwriting()
      return
    }
    refreshHandwritingLayers()
    hwStripScrollX = 0
    hwResult =
      view.delegate?.keyboardDidRecognizeHandwriting(
        strokes: hwStrokes, trimFirstLeadIn: hwFromMetaKey, maxResults: Self.maxResults) ?? .empty
    layoutHandwritingRects(width: view.bounds.width)
    scheduleSettleIfReady()
    scheduleFadeDisplayLink()
    view.setNeedsDisplay()
  }

  private func finishHandwritingStroke() {
    if (hwCurX.count >= 2 || (hwCurX.count == 1 && !hwStrokes.isEmpty))
      && hwStrokes.count < HandwritingRecognizer.maxStrokes
    {
      let endMs = Self.uptimeMs()
      hwStrokes.append(
        HandwritingRecognizer.Stroke(
          xs: hwCurX, ys: hwCurY, count: hwCurX.count,
          startMs: hwCurStartMs, endMs: endMs, ts: hwCurT)
      )
    }
    clearCurrentStroke()
    guard !hwStrokes.isEmpty else {
      closeHandwriting()
      return
    }
    if hwStrokes.count == 1 {
      let s0 = hwStrokes[0]
      var arc: Float = 0
      for i in 1..<s0.count {
        arc += hypot(s0.xs[i] - s0.xs[i - 1], s0.ys[i] - s0.ys[i - 1])
      }
      if arc < 10 {
        closeHandwriting()
        return
      }
    }
    refreshHandwritingLayers()
    hwStripScrollX = 0
    hwResult =
      view.delegate?.keyboardDidRecognizeHandwriting(
        strokes: hwStrokes, trimFirstLeadIn: hwFromMetaKey, maxResults: Self.maxResults) ?? .empty
    if hwResult.isEmpty && hwStrokes.count == 1 {
      closeHandwriting()
      return
    }
    layoutHandwritingRects(width: view.bounds.width)
    scheduleSettleIfReady()
    scheduleFadeDisplayLink()
    view.setNeedsDisplay()
    view.rebuildAccessibilityElements()
  }

  private func commitHandwritingChoice(index: Int, autoAccepted: Bool) {
    guard index >= 0 && index < hwResult.candidates.count else {
      closeHandwriting()
      return
    }
    let cand = hwResult.candidates[index]
    let snapshot = hwResult
    let altSnap = hwAltGlideResult
    let altAttSnap = hwAltGlideAttachMode
    let strokeSnap = hwRawStroke0
    closeHandwriting()
    view.lastAutoGlideResult = nil
    view.lastAutoGlideAltHw = nil
    view.lastAutoGlideStroke0 = nil
    view.lastAutoGlideHwPlausible = false
    let keepRecover = autoAccepted && (snapshot.candidates.count > 1 || !altSnap.isEmpty)
    view.lastAutoHwResult = keepRecover ? snapshot : nil
    view.lastAutoHwAltGlide = keepRecover ? altSnap : nil
    view.lastAutoHwAltGlideAttach = keepRecover && altAttSnap
    view.lastAutoHwStroke0 = keepRecover ? strokeSnap : nil

    view.performKeyHaptic()
    view.delegate?.keyboardDidUseHintFeature(PhantomHint.handwrite)
    view.delegate?.keyboardDidCommitHandwriting(
      cand,
      embedding: cand.composite ? nil : snapshot.embedding,
      replaceAutoGlide: false
    )
    view.releaseOneShotShift()
  }

  private func scheduleSettleIfReady() {
    settleTimer?.invalidate()
    settleTimer = nil
    guard !hwSuppressAutoAccept, !hwResult.isEmpty, hwResult.autoAccept, view.settings.autoAcceptGlide
    else { return }
    let delay = hwStrokes.count >= 2 ? Self.settleSecondsMulti : Self.settleSeconds
    scheduleSettleTimer(delay: delay)
  }

  private func scheduleSettleTimer(delay: TimeInterval) {
    settleTimer?.invalidate()
    settleTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      guard let self, self.hwActive, !self.hwDrawing, !self.hwExpanded, !self.hwResult.isEmpty
      else { return }
      if !self.hwSuppressAutoAccept && self.hwResult.autoAccept && self.view.settings.autoAcceptGlide {
        self.commitHandwritingChoice(index: 0, autoAccepted: true)
      }
    }
  }

  private func scheduleFadeDisplayLink() {
    guard hwActive, !hwExpanded, !hwStrokes.isEmpty else {
      stopFadeDisplayLink()
      return
    }
    let now = Self.uptimeMs()
    let endTotal = Self.fadeHoldMs + Self.fadeDurationMs
    let needsFade = hwStrokes.contains { $0.endMs > 0 && (now - $0.endMs) < endTotal }
    if !needsFade {
      stopFadeDisplayLink()
      return
    }
    if fadeDisplayLink == nil {
      let proxy = DisplayLinkProxy(owner: self)
      let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
      link.add(to: .main, forMode: .common)
      fadeDisplayLink = link
    }
  }

  private func onFadeTick() {
    guard hwActive, !hwExpanded, !hwStrokes.isEmpty else {
      stopFadeDisplayLink()
      return
    }
    view.setNeedsDisplay()
    let now = Self.uptimeMs()
    let endTotal = Self.fadeHoldMs + Self.fadeDurationMs
    if !hwStrokes.contains(where: { $0.endMs > 0 && (now - $0.endMs) < endTotal }) {
      stopFadeDisplayLink()
    }
  }

  private func stopFadeDisplayLink() {
    fadeDisplayLink?.invalidate()
    fadeDisplayLink = nil
  }

  func stopTimers() {
    settleTimer?.invalidate()
    settleTimer = nil
    stopFadeDisplayLink()
  }

  private static func computeStrokeAlpha(
    _ st: HandwritingRecognizer.Stroke, nowMs: Int64, overwritten: Bool
  ) -> Int {
    var alpha = 255
    if st.endMs > 0 {
      let ageMs = max(0, nowMs - st.endMs)
      if ageMs >= fadeHoldMs + fadeDurationMs {
        alpha = fadeFloorAlpha
      } else if ageMs > fadeHoldMs {
        let frac = Int64(255 - fadeFloorAlpha) * (ageMs - fadeHoldMs) / fadeDurationMs
        alpha = 255 - Int(frac)
      }
    }
    if overwritten {
      alpha = min(alpha, fadeFloorAlpha)
    }
    return alpha
  }

  static func collectHwTexts(_ hw: HandwritingRecognizer.Result?) -> [String] {
    guard let hw, !hw.candidates.isEmpty else { return [] }
    let n = min(WordCandidateHistory.maxCandidates, hw.candidates.count)
    var out: [String] = []
    out.reserveCapacity(n)
    for i in 0..<n {
      let t = hw.candidates[i].text
      if !t.isEmpty { out.append(t) }
    }
    return out
  }

  static func collectHwAlts(
    _ hw: HandwritingRecognizer.Result?, _ altGlide: GlideDecoder.Result?
  ) -> [String] {
    var out: [String] = []
    out.reserveCapacity(WordCandidateHistory.maxCandidates)
    var seen = Set<String>()
    if let hw {
      for c in hw.candidates {
        if out.count >= WordCandidateHistory.maxCandidates { break }
        if !c.text.isEmpty && seen.insert(c.text).inserted {
          out.append(c.text)
        }
      }
    }
    if let altGlide {
      for c in altGlide.space {
        if out.count >= WordCandidateHistory.maxCandidates { break }
        if !c.text.isEmpty && seen.insert(c.text).inserted {
          out.append(c.text)
        }
      }
    }
    return out
  }

  // MARK: - Drawing

  func drawHandwritingOverlay(in ctx: CGContext) {
    let w = view.bounds.width
    let h = view.bounds.height
    layoutHandwritingRects(width: w)
    let dark = view.isDarkMode

    let overlayBg =
      hwExpanded
      ? view.palette.tray
      : view.palette.tray.withAlphaComponent(dark ? 0.89 : 0.85)
    ctx.setFillColor(overlayBg.cgColor)
    ctx.fill(CGRect(x: 0, y: view.keysTop, width: w, height: max(0, h - view.keysTop)))

    let count = hwResult.candidates.count
    if hwExpanded {
      drawExpandedMosaic(in: ctx, width: w, dark: dark, count: count)
      return
    }

    // Soft top candidate strip backdrop matching Suggest bar density.
    let stripBg = view.palette.tray.withAlphaComponent(dark ? 0.90 : 0.92)
    ctx.setFillColor(stripBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: hwStripRect, cornerRadius: 8).cgPath)
    ctx.fillPath()

    if hwChipRects.isEmpty {
      let prompt = "Write Malayalam letters or words"
      let sz = 12.5 * min(view.settings.latinUserFontScale, 1.15)
      view.drawFittedCenteredLabel(
        prompt,
        in: hwStripRect,
        baseSize: sz,
        maxWidth: hwStripRect.width - 16,
        maxHeight: hwStripRect.height - 6,
        color: view.palette.mutedInk,
        strong: false,
        in: ctx
      )
    } else {
      let chipR: CGFloat = 6
      ctx.saveGState()
      ctx.clip(
        to: CGRect(
          x: hwStripViewportLeft, y: hwStripRect.minY,
          width: max(1, hwStripViewportRight - hwStripViewportLeft), height: hwStripRect.height))
      ctx.translateBy(x: -hwStripScrollX, y: 0)
      for i in 0..<min(hwChipRects.count, count) {
        let r = hwChipRects[i]
        let visL = r.minX - hwStripScrollX
        let visR = r.maxX - hwStripScrollX
        if visR < hwStripViewportLeft - 2 || visL > hwStripViewportRight + 2 { continue }
        let pressed = !hwStripDragging && hwPressedChip == i
        let lead = i == 0 && !hwDrawing
        let bg =
          pressed
          ? view.palette.keyPressed
          : (lead
            ? view.palette.keyBg
            : KeyboardSettings.blend(view.palette.tray, view.palette.keyBg, t: 0.78))
        ctx.setFillColor(bg.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: chipR).cgPath)
        ctx.fillPath()
        if lead {
          ctx.setStrokeColor(view.palette.accentBg.cgColor)
          ctx.setLineWidth(1.5)
          ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: chipR).cgPath)
          ctx.strokePath()
        }
        view.drawFittedCenteredLabel(
          hwResult.candidates[i].display,
          in: r,
          baseSize: KeyboardView.candidateTextPt,
          maxWidth: r.width - 10,
          maxHeight: r.height - 6,
          color: view.palette.ink,
          strong: false,
          in: ctx
        )
      }
      ctx.restoreGState()

      view.drawHorizontalStripFadesAndThumb(
        in: ctx,
        viewL: hwStripViewportLeft,
        viewR: hwStripViewportRight,
        fadeTop: hwStripRect.minY + 1,
        bottom: hwStripRect.maxY,
        scrollX: hwStripScrollX,
        maxScrollX: hwStripMaxScrollX,
        baseStripColor: view.palette.tray,
        showThumb: hwStripScrollX > 1 || hwStripDragging
      )
      if !hwExpandRect.isEmpty {
        let ebg =
          hwStripPullArmed
          ? view.palette.accentBg
          : (hwPressedChip == -3
            ? view.palette.keyPressed
            : KeyboardSettings.blend(view.palette.tray, view.palette.trayInk, t: dark ? 0.14 : 0.08))
        ctx.setFillColor(ebg.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: hwExpandRect, cornerRadius: chipR).cgPath)
        ctx.fillPath()
        KeyIconPainter.drawExpandChevron(
          in: ctx,
          center: CGPoint(x: hwExpandRect.midX, y: hwExpandRect.midY),
          size: 4.5,
          color: hwStripPullArmed ? view.palette.accentInk : view.palette.trayInk
        )
      }
    }

    // Rounded handwriting pad surface + faint baseline guide.
    let padR: CGFloat = 12
    let padBg = KeyboardSettings.blend(view.palette.tray, view.palette.keyBg, t: 0.58)
      .withAlphaComponent(dark ? 0.85 : 0.86)
    ctx.setFillColor(padBg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: hwPadRect, cornerRadius: padR).cgPath)
    ctx.fillPath()
    ctx.setStrokeColor(view.palette.topBorder.cgColor)
    ctx.setLineWidth(1.0)
    ctx.addPath(UIBezierPath(roundedRect: hwPadRect, cornerRadius: padR).cgPath)
    ctx.strokePath()

    let guideY = hwPadRect.minY + hwPadRect.height * 0.68
    ctx.setStrokeColor(view.palette.mutedInk.withAlphaComponent(0.20).cgColor)
    ctx.setLineWidth(0.9)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: hwPadRect.minX + 16, y: guideY))
    ctx.addLine(to: CGPoint(x: hwPadRect.maxX - 16, y: guideY))
    ctx.strokePath()

    // Clip strokes inside the stationary pad with smooth time-based fade and overwrite dimming.
    ctx.saveGState()
    ctx.clip(to: hwPadRect)
    let nowMs = Self.uptimeMs()
    if hwFromMetaKey && hwActiveLayer == 0 {
      let lx = hwEntryPt.x - hwDownPt.x
      let ly = hwEntryPt.y - hwDownPt.y
      let len = hypot(lx, ly)
      if len >= 6 {
        let leadAlpha: Int =
          hwStrokes.isEmpty
          ? 0x55
          : min(0x55, Self.computeStrokeAlpha(hwStrokes[0], nowMs: nowMs, overwritten: false) / 3)
        ctx.setFillColor(view.palette.mutedInk.withAlphaComponent(CGFloat(leadAlpha) / 255.0).cgColor)
        let dots = max(2, min(10, Int(len / 8)))
        for i in 0..<dots {
          let u = CGFloat(i) / CGFloat(dots)
          let cx = hwDownPt.x + lx * u
          let cy = hwDownPt.y + ly * u
          ctx.fillEllipse(in: CGRect(x: cx - 1.8, y: cy - 1.8, width: 3.6, height: 3.6))
        }
      }
    }

    let overwrittenLayers = computeOverwrittenLayers()
    for (si, st) in hwStrokes.enumerated() {
      let isOverwritten = si < hwStrokeLayers.count && overwrittenLayers.contains(hwStrokeLayers[si])
      let alpha = Self.computeStrokeAlpha(st, nowMs: nowMs, overwritten: isOverwritten)
      let color = view.palette.ink.withAlphaComponent(CGFloat(alpha) / 255.0)
      drawInkStroke(in: ctx, xs: st.xs, ys: st.ys, count: st.count, color: color)
    }
    if !hwCurX.isEmpty {
      drawInkStroke(in: ctx, xs: hwCurX, ys: hwCurY, count: hwCurX.count, color: view.palette.ink)
    }
    ctx.restoreGState()

    if !hwUndoRect.isEmpty {
      let uHot = hwPressedChip == -6
      ctx.setFillColor((uHot ? view.palette.keyPressed : view.palette.specialBg).cgColor)
      ctx.addPath(UIBezierPath(roundedRect: hwUndoRect, cornerRadius: 8).cgPath)
      ctx.fillPath()
      KeyIconPainter.drawBackspace(
        in: ctx, box: hwUndoRect, glyphBasis: CGFloat(view.geo.glyphBasis),
        iconScale: view.iconFontScale(strong: false), color: view.palette.ink)
    }

    drawAltGlideStrip(in: ctx, dark: dark)
    drawCloseButton(in: ctx)
  }

  private func computeOverwrittenLayers() -> Set<Int> {
    let numLayers = hwActiveLayer + 1
    guard numLayers >= 2 && hwStrokeLayers.count == hwStrokes.count else { return [] }
    var lMinX = [Float](repeating: .infinity, count: numLayers)
    var lMaxX = [Float](repeating: -.infinity, count: numLayers)
    var lMinY = [Float](repeating: .infinity, count: numLayers)
    var lMaxY = [Float](repeating: -.infinity, count: numLayers)
    for (si, st) in hwStrokes.enumerated() {
      let li = hwStrokeLayers[si]
      for p in 0..<st.count {
        if st.xs[p] < lMinX[li] { lMinX[li] = st.xs[p] }
        if st.xs[p] > lMaxX[li] { lMaxX[li] = st.xs[p] }
        if st.ys[p] < lMinY[li] { lMinY[li] = st.ys[p] }
        if st.ys[p] > lMaxY[li] { lMaxY[li] = st.ys[p] }
      }
    }
    var overwritten = Set<Int>()
    for li in 0..<hwActiveLayer {
      let hA = max(Float(1), lMaxY[li] - lMinY[li])
      let wA = max(Float(1), lMaxX[li] - lMinX[li])
      for lj in (li + 1)..<numLayers {
        let ovY = min(lMaxY[li], lMaxY[lj]) - max(lMinY[li], lMinY[lj])
        let ovX = min(lMaxX[li], lMaxX[lj]) - max(lMinX[li], lMinX[lj])
        let hB = max(Float(1), lMaxY[lj] - lMinY[lj])
        let wB = max(Float(1), lMaxX[lj] - lMinX[lj])
        if ovY > 0 && ovX > 0 && ovY / min(hA, hB) >= 0.25 && ovX / min(wA, wB) >= 0.15 {
          overwritten.insert(li)
          break
        }
      }
    }
    return overwritten
  }

  private func drawExpandedMosaic(in ctx: CGContext, width w: CGFloat, dark: Bool, count: Int) {
    let maxTiles = min(count, hwChipRects.count)
    let customCand = view.settings.hasCustomCandidateColors(dark: dark)
    let gridColor = KeyboardSettings.blend(view.palette.tray, view.palette.trayInk, t: dark ? 0.16 : 0.12)
    let hair: CGFloat = 0.75

    if hwScrollable {
      ctx.saveGState()
      ctx.clip(
        to: CGRect(
          x: 0, y: hwExpandedViewportTop - 1,
          width: w, height: max(1, hwExpandedViewportBottom - hwExpandedViewportTop + 1)))
      ctx.translateBy(x: 0, y: -hwScrollY)
    }
    for i in 0..<maxTiles {
      let r = hwChipRects[i]
      if hwScrollable {
        let rTop = r.minY - hwScrollY
        let rBot = r.maxY - hwScrollY
        if rBot < hwExpandedViewportTop - 2 || rTop > hwExpandedViewportBottom + 2 { continue }
      }
      let shade: Float = i < hwChipShades.count ? hwChipShades[i] : 0
      let bg = (!hwScrolling && hwPressedChip == i) ? view.palette.keyPressed : view.pickerShadeColor(shade)
      ctx.setFillColor(bg.cgColor)
      ctx.fill(r)
      ctx.setFillColor(gridColor.cgColor)
      ctx.fill(CGRect(x: r.maxX - hair, y: r.minY, width: hair, height: r.height))
      ctx.fill(CGRect(x: r.minX, y: r.maxY - hair, width: r.width, height: hair))
      let fg =
        customCand
        ? KeyboardSettings.contrastInk(for: bg)
        : KeyboardSettings.blend(view.palette.pickerInkNear, view.palette.pickerInkFar, t: CGFloat(shade))
      view.drawFittedCenteredLabel(
        hwResult.candidates[i].display,
        in: r,
        baseSize: KeyboardView.candidateTextPt,
        maxWidth: r.width - 6,
        maxHeight: r.height - 5,
        color: fg,
        strong: false,
        in: ctx
      )
    }
    if hwScrollable {
      ctx.restoreGState()
      let pad = max(4, view.sidePad)
      let trackW: CGFloat = 2.5
      let fadeRight = w - pad - 6
      let trackLeft = w - pad - 1.5 - trackW
      view.drawVerticalScrollbarAndFade(
        in: ctx,
        left: pad,
        fadeRight: fadeRight,
        trackLeft: trackLeft,
        viewTop: hwExpandedViewportTop,
        viewBottom: hwExpandedViewportBottom,
        scrollY: hwScrollY,
        maxScrollY: hwMaxScrollY
      )
      let bLeft = hwAltGlideMoreRect.isEmpty ? hwCloseRect.minX : hwAltGlideMoreRect.minX
      let bPad: CGFloat = 3
      let backdrop = CGRect(
        x: bLeft - bPad,
        y: hwCloseRect.minY - bPad,
        width: hwCloseRect.maxX - bLeft + 2 * bPad,
        height: hwCloseRect.height + 2 * bPad
      )
      ctx.setFillColor(view.palette.tray.withAlphaComponent(0.85).cgColor)
      ctx.addPath(UIBezierPath(roundedRect: backdrop, cornerRadius: view.keyRadius + 2).cgPath)
      ctx.fillPath()
    }
    if !hwAltGlideMoreRect.isEmpty {
      let mbg = hwPressedChip == -4 ? view.palette.keyPressed : view.palette.specialBg
      ctx.setFillColor(mbg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: hwAltGlideMoreRect, cornerRadius: view.keyRadius).cgPath)
      ctx.fillPath()
      KeyIconPainter.drawGlideGrid(in: ctx, box: hwAltGlideMoreRect, color: view.palette.ink)
    }
    drawCloseButton(in: ctx)
  }

  private func drawAltGlideStrip(in ctx: CGContext, dark: Bool) {
    guard !hwAltGlideChipRects.isEmpty || !hwAltGlideMoreRect.isEmpty else { return }
    let altGlide = hwAltGlideList()
    let chipR: CGFloat = 8
    let bg = KeyboardSettings.blend(view.palette.tray, view.palette.keyBg, t: dark ? 0.62 : 0.72)
    let fg = KeyboardSettings.blend(view.palette.ink, view.palette.mutedInk, t: 0.22)
    let border = view.palette.topBorder.withAlphaComponent(dark ? 0.40 : 0.33)

    for i in 0..<min(hwAltGlideChipRects.count, altGlide.count) {
      let r = hwAltGlideChipRects[i]
      let pressed = hwPressedChip == -(100 + i)
      ctx.setFillColor((pressed ? view.palette.keyPressed : bg).cgColor)
      ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: chipR).cgPath)
      ctx.fillPath()
      ctx.setStrokeColor(border.cgColor)
      ctx.setLineWidth(0.75)
      ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: chipR).cgPath)
      ctx.strokePath()
      let gc = altGlide[i]
      let lbl = gc.attach ? ("+" + gc.text) : gc.text
      view.drawFittedCenteredLabel(
        lbl,
        in: r,
        baseSize: 13,
        maxWidth: r.width - 10,
        maxHeight: r.height - 6,
        color: fg,
        strong: false,
        in: ctx
      )
    }
    if !hwAltGlideMoreRect.isEmpty {
      let pressed = hwPressedChip == -4
      let mbg =
        pressed
        ? view.palette.keyPressed
        : KeyboardSettings.blend(view.palette.tray, view.palette.trayInk, t: dark ? 0.14 : 0.08)
      ctx.setFillColor(mbg.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: hwAltGlideMoreRect, cornerRadius: chipR).cgPath)
      ctx.fillPath()
      KeyIconPainter.drawGlideGrid(in: ctx, box: hwAltGlideMoreRect, color: view.palette.trayInk)
    }
  }

  private func drawInkStroke(
    in ctx: CGContext, xs: [Float], ys: [Float], count: Int, color: UIColor
  ) {
    guard count > 0 else { return }
    if count == 1 {
      ctx.setFillColor(color.cgColor)
      let x = CGFloat(xs[0]), y = CGFloat(ys[0])
      ctx.fillEllipse(in: CGRect(x: x - 2.4, y: y - 2.4, width: 4.8, height: 4.8))
      return
    }
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(4.2)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: CGFloat(xs[0]), y: CGFloat(ys[0])))
    for i in 1..<(count - 1) {
      let mx = CGFloat(0.5 * (xs[i] + xs[i + 1]))
      let my = CGFloat(0.5 * (ys[i] + ys[i + 1]))
      ctx.addQuadCurve(
        to: CGPoint(x: mx, y: my),
        control: CGPoint(x: CGFloat(xs[i]), y: CGFloat(ys[i]))
      )
    }
    ctx.addLine(to: CGPoint(x: CGFloat(xs[count - 1]), y: CGFloat(ys[count - 1])))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawCloseButton(in ctx: CGContext) {
    let pressed = hwPressedChip == -1
    let bg =
      pressed
      ? view.palette.keyPressed
      : (hwExpanded ? view.palette.pickerCloseBg : view.palette.specialBg)
    let fg =
      pressed
      ? view.palette.ink
      : (hwExpanded ? view.palette.pickerCloseInk : view.palette.ink)
    let r = hwExpanded ? view.keyRadius : 8
    ctx.setFillColor(bg.cgColor)
    ctx.addPath(UIBezierPath(roundedRect: hwCloseRect, cornerRadius: r).cgPath)
    ctx.fillPath()
    KeyIconPainter.drawClose(
      in: ctx,
      box: hwCloseRect,
      glyphBasis: CGFloat(view.geo.glyphBasis),
      iconScale: view.iconFontScale(strong: true),
      color: fg
    )
  }

  // MARK: - Accessibility

  func accessibilityElements(in container: UIView) -> [UIAccessibilityElement] {
    guard hwActive else { return [] }
    layoutHandwritingRects(width: container.bounds.width)
    var elems: [UIAccessibilityElement] = []
    for i in 0..<min(hwChipRects.count, hwResult.candidates.count) {
      let r = hwChipRects[i]
      let shifted =
        hwExpanded
        ? r.offsetBy(dx: 0, dy: -hwScrollY)
        : r.offsetBy(dx: -hwStripScrollX, dy: 0)
      if hwExpanded && (shifted.maxY < hwExpandedViewportTop || shifted.minY > hwExpandedViewportBottom) {
        continue
      }
      if !hwExpanded && (shifted.maxX < hwStripViewportLeft || shifted.minX > hwStripViewportRight) {
        continue
      }
      let el = UIAccessibilityElement(accessibilityContainer: container)
      el.accessibilityFrameInContainerSpace = shifted
      el.accessibilityLabel = hwResult.candidates[i].display
      el.accessibilityTraits = .button
      elems.append(el)
    }
    if !hwExpandRect.isEmpty && !hwExpanded {
      let el = UIAccessibilityElement(accessibilityContainer: container)
      el.accessibilityFrameInContainerSpace = hwExpandRect
      el.accessibilityLabel = "More handwriting suggestions"
      el.accessibilityTraits = .button
      elems.append(el)
    }
    if !hwUndoRect.isEmpty && !hwExpanded {
      let el = UIAccessibilityElement(accessibilityContainer: container)
      el.accessibilityFrameInContainerSpace = hwUndoRect
      el.accessibilityLabel = "Undo last stroke"
      el.accessibilityTraits = .button
      elems.append(el)
    }
    if !hwCloseRect.isEmpty {
      let el = UIAccessibilityElement(accessibilityContainer: container)
      el.accessibilityFrameInContainerSpace = hwCloseRect
      el.accessibilityLabel = "Close handwriting"
      el.accessibilityTraits = .button
      elems.append(el)
    }
    return elems
  }
}
