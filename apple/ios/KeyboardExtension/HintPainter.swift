import CoreGraphics
import QuartzCore
import UIKit

/// Resolved `UIColor` theme palette consumed by `HintPainter` so `HintPainter` has zero
/// coupling to `KeyboardView` or `KeyboardSettings`.
struct HintPalette {
  var tray: UIColor
  var topBorder: UIColor
  var keyBg: UIColor
  var accentBg: UIColor
  var accentInk: UIColor
  var ink: UIColor
  var mutedInk: UIColor
  var barBg: UIColor
  var barInk: UIColor
  var barMutedInk: UIColor
  var pickerCloseBg: UIColor

  init(
    tray: UIColor,
    topBorder: UIColor,
    keyBg: UIColor,
    accentBg: UIColor,
    accentInk: UIColor,
    ink: UIColor,
    mutedInk: UIColor,
    barBg: UIColor,
    barInk: UIColor,
    barMutedInk: UIColor,
    pickerCloseBg: UIColor
  ) {
    self.tray = tray
    self.topBorder = topBorder
    self.keyBg = keyBg
    self.accentBg = accentBg
    self.accentInk = accentInk
    self.ink = ink
    self.mutedInk = mutedInk
    self.barBg = barBg
    self.barInk = barInk
    self.barMutedInk = barMutedInk
    self.pickerCloseBg = pickerCloseBg
  }

  /// Builds a `HintPalette` directly from `Shared/KeyboardColors.swift`'s `KeyboardPalette`.
  init(keyboardPalette p: KeyboardPalette) {
    self.tray = Self.color(p.tray)
    self.topBorder = Self.color(p.topBorder)
    self.keyBg = Self.color(p.keyBg)
    self.accentBg = Self.color(p.accentBg)
    self.accentInk = Self.color(p.accentInk)
    self.ink = Self.color(p.ink)
    self.mutedInk = Self.color(p.mutedInk)
    self.barBg = Self.color(p.barBg)
    self.barInk = Self.color(p.barInk)
    self.barMutedInk = Self.color(p.barMutedInk)
    self.pickerCloseBg = Self.color(p.pickerCloseBg)
  }

  static func color(_ argb: UInt32, alpha: CGFloat = 1.0) -> UIColor {
    let baseAlpha = CGFloat((argb >> 24) & 0xFF) / 255.0
    let a = max(0, min(1, (baseAlpha > 0 ? baseAlpha : 1.0) * alpha))
    return UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255.0,
      green: CGFloat((argb >> 8) & 0xFF) / 255.0,
      blue: CGFloat(argb & 0xFF) / 255.0,
      alpha: a
    )
  }

  static func argb(of color: UIColor) -> UInt32 {
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
      let ri = UInt32(max(0, min(255, Int(round(r * 255)))))
      let gi = UInt32(max(0, min(255, Int(round(g * 255)))))
      let bi = UInt32(max(0, min(255, Int(round(b * 255)))))
      let ai = UInt32(max(0, min(255, Int(round(a * 255)))))
      return (ai << 24) | (ri << 16) | (gi << 8) | bi
    }
    var w: CGFloat = 0
    if color.getWhite(&w, alpha: &a) {
      let wi = UInt32(max(0, min(255, Int(round(w * 255)))))
      let ai = UInt32(max(0, min(255, Int(round(a * 255)))))
      return (ai << 24) | (wi << 16) | (wi << 8) | wi
    }
    return 0xFF000000
  }
}

/// Geometry, key-frame, font, and palette lookup passed from `KeyboardView` into `HintPainter`
/// on each draw call so `HintPainter` stays decoupled from `KeyboardView`.
struct HintLayoutLookup {
  var bounds: CGRect
  var keysTop: CGFloat
  var sidePad: CGFloat
  var bottomPad: CGFloat
  var keyRadius: CGFloat
  var keycap: Int
  var keyOpacity: Int
  /// Non-empty when the Suggest bar is visible and free to host the zero-layout-shift hint strip.
  var suggestBarRect: CGRect
  var spaceRect: CGRect
  var backspaceRect: CGRect
  var enterRect: CGRect
  var symRect: CGRect
  var commaRect: CGRect
  var isDarkMode: Bool
  var palette: HintPalette
  var bgEffectiveColor: UIColor
  var bgEffectiveInk: UIColor
  /// Returns the cap `CGRect` for any lowercase Latin letter (e.g. `"a"`, `"k"`) or symbol key.
  var keyFrameForName: (String) -> CGRect?
  var labelFont: (_ size: CGFloat, _ strong: Bool) -> UIFont
  var mlFont: (_ size: CGFloat, _ strong: Bool) -> UIFont
  var mlNeedsFakeBold: (_ strong: Bool) -> Bool
  /// Always `false` on iOS (kept for `PhantomHint.bufferFrame` parity).
  var externalHandwritingAvailable: Bool = false

  func keyFrame(named name: String) -> CGRect? {
    switch name {
    case "<space>", " ":
      return spaceRect.isEmpty ? keyFrameForName(" ") : spaceRect
    case "<bksp>", "backspace":
      return backspaceRect.isEmpty ? keyFrameForName("<bksp>") : backspaceRect
    case "<enter>", "enter":
      return enterRect.isEmpty ? keyFrameForName("<enter>") : enterRect
    case "<sym>", "1#൧":
      return symRect.isEmpty ? keyFrameForName("1#൧") : symRect
    case ",":
      return commaRect.isEmpty ? keyFrameForName(",") : commaRect
    case ":":
      if let colon = keyFrameForName(":") {
        return colon
      }
      return commaRect.isEmpty ? (symRect.isEmpty ? nil : symRect) : commaRect
    default:
      return keyFrameForName(name)
    }
  }
}

/// CoreGraphics renderer for all 17 applicable iOS contextual phantom hints (`PhantomHint`,
/// omitting Android-only `PhantomHint.voice`).
///
/// Draws animated ghost fingers, tap ripples, curved multi-letter glide comet trails (including
/// bowed `a -> l -> a` loops on `keralam`), softly dimmed offline handwriting strokes (`വര`),
/// mini akshara equalizer preview, simulated `PhantomHint.BufferFrame` previews, and a
/// zero-layout-shift inline Suggest-bar strip or floating pill with tappable `closeRect` (`×`)
/// and `captionRect`.
///
/// Driven at 30fps via `CADisplayLink` (with `progressOverride` / `freeze` support for static
/// snapshots and tests). Built strictly on `UIKit` + `CoreGraphics` + `QuartzCore` using
/// extension-safe APIs only (`APPLICATION_EXTENSION_API_ONLY = YES`).
final class HintPainter {
  /// Verified normalized strokes `(x, y in 0...1)` inside the handwriting pad for `വര` (`വ` + `ര`).
  static let hwStrokeVa: [CGFloat] = [
    0.17, 0.78, 0.16, 0.64, 0.16, 0.50, 0.17, 0.37, 0.20, 0.28, 0.23, 0.23,
    0.27, 0.21, 0.31, 0.23, 0.34, 0.29, 0.36, 0.39, 0.36, 0.52, 0.36, 0.66,
    0.35, 0.78, 0.42, 0.78, 0.49, 0.78, 0.50, 0.60, 0.50, 0.42, 0.50, 0.23,
  ]
  static let hwStrokeRa: [CGFloat] = [
    0.64, 0.76, 0.61, 0.66, 0.60, 0.54, 0.60, 0.42, 0.63, 0.31, 0.67, 0.24,
    0.72, 0.21, 0.77, 0.24, 0.80, 0.32, 0.82, 0.44, 0.82, 0.58, 0.81, 0.78,
  ]

  /// Currently displayed hint ID, or `PhantomHint.none`.
  private(set) var shown: Int = PhantomHint.none
  var isShown: Bool { shown != PhantomHint.none }
  /// True when the hint plays over a settings/look preview rather than the live keyboard.
  private(set) var isOnPreview: Bool = false
  /// True only when displaying a calm static snapshot (never true during live animated playback).
  private(set) var isStill: Bool = false

  /// Tappable dismiss (`×`) and caption strip rects as last drawn.
  private(set) var closeRect: CGRect = .zero
  private(set) var captionRect: CGRect = .zero

  /// Invoked whenever the host view should redraw the hint overlay.
  var onNeedsDisplay: (() -> Void)?
  /// Invoked when a live non-preview tip finishes playing so the host can schedule the next one.
  var onFinished: (() -> Void)?

  private var turn: Int = 0
  private var startTime: CFTimeInterval = 0
  private var frozenAt: Float = -1
  private var finishingScheduled: Bool = false
  private var displayLink: CADisplayLink?

  private final class DisplayLinkProxy: NSObject {
    weak var owner: HintPainter?
    init(owner: HintPainter) {
      self.owner = owner
    }
    @objc func tick(_ link: CADisplayLink) {
      owner?.onDisplayLinkTick(link)
    }
  }

  deinit {
    stopDisplayLink()
  }

  /// Starts playing `tip` (one of the 17 iOS `PhantomHint` IDs; Android-only `voice` is ignored).
  /// Live tips animate at 30fps via `CADisplayLink` by default so demos always show clear motion;
  /// pass `respectReduceMotion: true` to use a calm static snapshot when Reduce Motion is enabled.
  func play(
    tip: Int,
    turn: Int = 0,
    onPreview: Bool = false,
    respectReduceMotion: Bool = false
  ) {
    guard PhantomHint.isValidId(tip), tip != PhantomHint.voice else {
      clear()
      return
    }
    stopDisplayLink()
    self.turn = turn
    self.shown = tip
    self.startTime = CACurrentMediaTime()
    self.isOnPreview = onPreview
    self.finishingScheduled = false
    if respectReduceMotion && UIAccessibility.isReduceMotionEnabled {
      self.isStill = true
      self.frozenAt = PhantomHint.staticProgress
    } else {
      self.isStill = false
      self.frozenAt = -1
    }
    closeRect = .zero
    captionRect = .zero
    startDisplayLink()
    onNeedsDisplay?()
  }

  /// Holds `tip` at an explicit normalized `progress` in `0.01...0.99` (for tests or snapshots).
  func freeze(tip: Int, progress: Float, still: Bool = false) {
    clear()
    guard PhantomHint.isValidId(tip), tip != PhantomHint.voice else { return }
    shown = tip
    startTime = CACurrentMediaTime()
    frozenAt = max(0.01, min(0.99, progress))
    isStill = still
    onNeedsDisplay?()
  }

  /// Stops playback and removes the hint immediately.
  func clear() {
    stopDisplayLink()
    frozenAt = -1
    isStill = false
    isOnPreview = false
    finishingScheduled = false
    closeRect = .zero
    captionRect = .zero
    if isShown {
      shown = PhantomHint.none
      onNeedsDisplay?()
    }
  }

  func isCloseTap(at point: CGPoint, slop: CGFloat = 6) -> Bool {
    guard !closeRect.isEmpty else { return false }
    return closeRect.insetBy(dx: -slop, dy: -slop).contains(point)
  }

  func isCaptionTap(at point: CGPoint) -> Bool {
    guard !captionRect.isEmpty else { return false }
    return captionRect.contains(point)
  }

  /// Normalized `[0, 1]` progress for the active tip at `now`.
  func currentProgress(now: CFTimeInterval = CACurrentMediaTime()) -> Float {
    guard isShown else { return 0 }
    if frozenAt >= 0 {
      return frozenAt
    }
    let durationSec = max(0.1, Double(PhantomHint.durationMs(for: shown)) / 1000.0)
    return Float(max(0, (now - startTime) / durationSec))
  }

  private func startDisplayLink() {
    let proxy = DisplayLinkProxy(owner: self)
    let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
    link.add(to: .main, forMode: .common)
    displayLink = link
  }

  private func stopDisplayLink() {
    displayLink?.invalidate()
    displayLink = nil
  }

  private func onDisplayLinkTick(_ link: CADisplayLink) {
    guard isShown else {
      stopDisplayLink()
      return
    }
    let durationSec = max(0.1, Double(PhantomHint.durationMs(for: shown)) / 1000.0)
    let elapsed = CACurrentMediaTime() - startTime
    if (isStill && elapsed >= durationSec) || (frozenAt < 0 && elapsed >= durationSec) {
      finish()
      return
    }
    onNeedsDisplay?()
  }

  private func finish() {
    let shouldNotify = !isOnPreview
    clear()
    if shouldNotify {
      onFinished?()
    }
  }

  // MARK: - Main Draw Entrypoint

  /// Draws the active phantom gesture and zero-layout-shift inline caption/pill into `ctx`.
  func draw(in ctx: CGContext, lookup: HintLayoutLookup, progressOverride: Float? = nil) {
    let id = shown
    guard PhantomHint.isValidId(id), id != PhantomHint.voice else {
      closeRect = .zero
      captionRect = .zero
      return
    }

    let now = CACurrentMediaTime()
    let durationSec = max(0.1, Double(PhantomHint.durationMs(for: id)) / 1000.0)
    let elapsed = now - startTime
    let progress = progressOverride ?? (frozenAt >= 0 ? frozenAt : Float(elapsed / durationSec))

    if progressOverride == nil && ((frozenAt < 0 && progress >= 1) || (isStill && elapsed >= durationSec)) {
      if !finishingScheduled {
        finishingScheduled = true
        DispatchQueue.main.async { [weak self] in
          self?.finish()
        }
      }
      return
    }

    let env = CGFloat(PhantomHint.envelope(progress))
    if env <= 0.01 {
      closeRect = .zero
      captionRect = .zero
      return
    }

    let rawT = Self.clamp01((progress - 0.05) / 0.83)
    let easedT = rawT * rawT * (3 - 2 * rawT)
    let still = isStill

    ctx.saveGState()
    UIGraphicsPushContext(ctx)
    defer {
      UIGraphicsPopContext()
      ctx.restoreGState()
    }

    var glideVisited = -1
    var fingerAnchor: CGPoint?

    // 1. Live animated ghost gesture over the keys.
    switch id {
    case PhantomHint.spaceAccept:
      if let rect = lookup.keyFrame(named: "<space>") {
        let pulse: Float =
          still ? 0.55 : Float(0.5 + 0.5 * sin(Double(rawT) * Double.pi * 2.0 - Double.pi * 0.5))
        drawHalo(in: ctx, rect: rect, alpha: CGFloat(0.12 + 0.16 * pulse) * env, lookup: lookup)
        let dotX = rect.maxX - min(15.5, rect.width * 0.12)
        let dotY = rect.midY
        if !still && rawT >= 0.44 && rawT < 0.72 {
          drawTapRipple(
            in: ctx, center: CGPoint(x: dotX, y: dotY), phase: (rawT - 0.44) / 0.28,
            env: env, lookup: lookup)
        } else {
          let ringR = 6.0 + 8.0 * CGFloat(pulse)
          let ringColor = accentUIColor(lookup: lookup, alpha: CGFloat(1 - pulse * 0.5) * 0.76 * env)
          drawCircle(
            in: ctx, center: CGPoint(x: dotX, y: dotY), radius: ringR, fill: nil,
            stroke: ringColor, lineWidth: 1.7)
        }
        drawFinger(
          in: ctx, at: CGPoint(x: dotX, y: dotY),
          env: env * CGFloat(still ? 0.92 : (0.60 + 0.40 * pulse)), lookup: lookup)
      }

    case PhantomHint.flickUp:
      if let rect = lookup.keyFrame(named: "a") {
        let cx = rect.midX
        let cy = rect.midY
        drawHalo(in: ctx, rect: rect, alpha: 0.24 * env, lookup: lookup)
        let flickT: Float = still ? 1 : Self.clamp01((rawT - 0.10) / 0.44)
        let flickEase = flickT * flickT * (3 - 2 * flickT)
        let endY = max(lookup.keysTop + 14, cy - rect.height * 0.95)
        if !still && rawT < 0.24 {
          drawTapRipple(
            in: ctx, center: CGPoint(x: cx, y: cy), phase: rawT / 0.24, env: env, lookup: lookup)
        }
        drawTrail(
          in: ctx, points: [CGPoint(x: cx, y: cy), CGPoint(x: cx, y: endY)],
          headT: CGFloat(flickEase), env: env, lookup: lookup)
        if flickEase > 0.35 {
          let glyphEnv = env * CGFloat(min(1, (flickEase - 0.35) / 0.35))
          let gy = max(lookup.keysTop + 12, endY - 12)
          drawCircle(
            in: ctx, center: CGPoint(x: cx, y: gy), radius: 12,
            fill: lookup.palette.tray.withAlphaComponent(0.94 * glyphEnv),
            stroke: accentUIColor(lookup: lookup, alpha: 0.72 * glyphEnv),
            lineWidth: 1.0)
          drawCenteredText(
            "ആ", at: CGPoint(x: cx, y: gy), maxSize: 15, maxWidth: 19, maxHeight: 19,
            color: accentUIColor(lookup: lookup, alpha: 0.98 * glyphEnv), strong: true,
            lookup: lookup)
        }
      }

    case PhantomHint.longPress:
      if let rect = lookup.keyFrame(named: "k") {
        drawHalo(in: ctx, rect: rect, alpha: 0.24 * env, lookup: lookup)
        if still || rawT < 0.34 {
          let holdP: Float = still ? 0.65 : Self.clamp01(rawT / 0.32)
          drawHoldRing(in: ctx, rect: rect, phase: holdP, env: env, lookup: lookup)
        }
        if still || rawT >= 0.24 {
          let popEnv = env * CGFloat(still ? 1 : Self.clamp01((rawT - 0.24) / 0.14))
          let alts = ["ക", "ക്ക", "ഖ", "ക്ഷ"]
          let cellW: CGFloat = 32
          let popW = cellW * CGFloat(alts.count) + 6
          let popH: CGFloat = 28
          let popL = max(
            lookup.sidePad + 4,
            min(lookup.bounds.width - lookup.sidePad - 4 - popW, rect.midX - popW * 0.75))
          let popT = max(lookup.keysTop + 4, rect.minY - popH - 6)
          let popRect = CGRect(x: popL, y: popT, width: popW, height: popH)
          drawRoundedRect(
            in: ctx, rect: popRect, radius: 7,
            fill: lookup.palette.keyBg.withAlphaComponent(0.97 * popEnv),
            stroke: accentUIColor(lookup: lookup, alpha: 0.65 * popEnv),
            lineWidth: 1.0)
          let slideP: Float = still ? 1 : Self.clamp01((rawT - 0.34) / 0.28)
          let activeIdx = still ? 3 : min(3, Int(slideP * 3.99))
          for (i, alt) in alts.enumerated() {
            let cl = popL + 3 + CGFloat(i) * cellW
            let sel = (still || rawT >= 0.34) && i == activeIdx
            if sel {
              let selRect = CGRect(x: cl, y: popT + 3, width: cellW, height: popH - 6)
              drawRoundedRect(
                in: ctx, rect: selRect, radius: 5,
                fill: lookup.palette.accentBg.withAlphaComponent(0.95 * popEnv),
                stroke: nil, lineWidth: 0)
            }
            let textColor = (sel ? lookup.palette.accentInk : lookup.palette.ink)
              .withAlphaComponent(0.96 * popEnv)
            drawCenteredText(
              alt, at: CGPoint(x: cl + cellW * 0.5, y: popT + popH * 0.5),
              maxSize: 13, maxWidth: cellW - 4, maxHeight: popH - 8,
              color: textColor, strong: sel, lookup: lookup)
          }
          if !still && rawT >= 0.32 && rawT < 0.80 {
            let startX = popL + 3 + cellW * 0.5
            let endX = popL + 3 + 3.5 * cellW
            let ease = CGFloat(slideP * slideP * (3 - 2 * slideP))
            let fx = startX + (endX - startX) * ease
            let fy = popT + popH - 1
            if rawT >= 0.60 && rawT < 0.78 {
              drawTapRipple(
                in: ctx, center: CGPoint(x: endX, y: fy), phase: (rawT - 0.60) / 0.18,
                env: env, lookup: lookup)
            }
            let fEnv = env * CGFloat(rawT < 0.72 ? 1 : Self.clamp01((0.80 - rawT) / 0.08))
            drawFinger(in: ctx, at: CGPoint(x: fx, y: fy), env: fEnv, lookup: lookup)
          }
        }
      }

    case PhantomHint.backspaceSwipe:
      if let rect = lookup.keyFrame(named: "<bksp>") {
        let cx = rect.midX
        let cy = rect.midY
        drawHalo(in: ctx, rect: rect, alpha: 0.24 * env, lookup: lookup)
        drawCircle(
          in: ctx, center: CGPoint(x: cx, y: cy), radius: 3,
          fill: accentUIColor(lookup: lookup, alpha: 0.78 * env), stroke: nil, lineWidth: 0)
        let swipeT: Float = still ? 1 : Self.clamp01((rawT - 0.14) / 0.46)
        let swipeEase = swipeT * swipeT * (3 - 2 * swipeT)
        let endX = max(lookup.sidePad + 12, cx - max(rect.width * 2.1, 96))
        if !still && rawT < 0.24 {
          drawTapRipple(
            in: ctx, center: CGPoint(x: cx, y: cy), phase: rawT / 0.24, env: env, lookup: lookup)
        }
        drawTrail(
          in: ctx, points: [CGPoint(x: cx, y: cy), CGPoint(x: endX, y: cy)],
          headT: CGFloat(swipeEase), env: env, lookup: lookup)
      }

    case PhantomHint.spaceCursor:
      if let rect = lookup.keyFrame(named: "<space>") {
        let cx = rect.midX
        let cy = rect.midY
        let amp = min(44, rect.width * 0.26)
        drawHalo(in: ctx, rect: rect, alpha: 0.18 * env, lookup: lookup)
        drawTrail(
          in: ctx,
          points: [
            CGPoint(x: cx, y: cy),
            CGPoint(x: cx - amp, y: cy),
            CGPoint(x: cx + amp * 0.85, y: cy),
          ],
          headT: CGFloat(easedT),
          env: env,
          lookup: lookup
        )
      }

    case PhantomHint.handwrite:
      if let rect = lookup.keyFrame(named: "<space>") {
        let sx = rect.midX
        let sy = rect.midY
        let inBar = !lookup.suggestBarRect.isEmpty
        let padT = lookup.keysTop + (inBar ? 4 : 38)
        let padB = max(padT + 40, rect.minY - 6)
        let padL = lookup.sidePad + 6
        let padR = lookup.bounds.width - lookup.sidePad - 6
        drawHalo(in: ctx, rect: rect, alpha: 0.24 * env, lookup: lookup)
        let padEnv = env * CGFloat(Self.clamp01((rawT - 0.14) / 0.14))
        if padEnv > 0.01 {
          let padRect = CGRect(x: padL, y: padT, width: max(1, padR - padL), height: max(1, padB - padT))
          drawRoundedRect(
            in: ctx, rect: padRect, radius: 10,
            fill: lookup.palette.tray.withAlphaComponent(0.66 * padEnv),
            stroke: accentUIColor(lookup: lookup, alpha: 0.40 * padEnv),
            lineWidth: 1.0)
        }
        let dragT = CGFloat(Self.clamp01(rawT / 0.26))
        let arrowFade: CGFloat = rawT < 0.28 ? 1.0 : 0.36
        drawTrail(
          in: ctx,
          points: [CGPoint(x: sx, y: sy), CGPoint(x: sx, y: padB - 6)],
          headT: dragT,
          env: env * arrowFade,
          lookup: lookup
        )
        let boxW = min(156, (padR - padL) * 0.56)
        let boxH = min(92, (padB - padT) * 0.84)
        let boxRect = CGRect(
          x: (padL + padR - boxW) * 0.5,
          y: (padT + padB - boxH) * 0.5,
          width: boxW,
          height: boxH
        )
        let vaT: Float = still ? 1 : Self.clamp01((rawT - 0.26) / 0.30)
        let raT: Float = still ? 1 : Self.clamp01((rawT - 0.56) / 0.24)
        drawInk(
          in: ctx, xyPairs: Self.hwStrokeVa, box: boxRect, headT: CGFloat(vaT),
          env: env, showTipDot: vaT < 1 && raT == 0, lookup: lookup)
        drawInk(
          in: ctx, xyPairs: Self.hwStrokeRa, box: boxRect, headT: CGFloat(raT),
          env: env, showTipDot: raT > 0 && (still || rawT < 0.84), lookup: lookup)
      }

    case PhantomHint.emoji, PhantomHint.mix:
      drawTaps(in: ctx, id: id, rawT: rawT, env: env, lookup: lookup)

    case PhantomHint.settings:
      if let rect = lookup.keyFrame(named: "<sym>") {
        drawHalo(in: ctx, rect: rect, alpha: 0.24 * env, lookup: lookup)
        if still || rawT < 0.42 {
          drawHoldRing(
            in: ctx, rect: rect, phase: still ? 0.65 : Self.clamp01(rawT / 0.38),
            env: env, lookup: lookup)
        }
        drawSettingsCard(in: ctx, symRect: rect, rawT: rawT, env: env, still: still, lookup: lookup)
      }

    case PhantomHint.equalizer:
      drawLetterTuner(
        in: ctx, rawT: rawT, env: env, still: still,
        inBar: !lookup.suggestBarRect.isEmpty, lookup: lookup)

    case PhantomHint.otherLetters:
      fingerAnchor = drawOtherLetters(
        in: ctx, rawT: rawT, env: env, still: still,
        inBar: !lookup.suggestBarRect.isEmpty, lookup: lookup)

    case PhantomHint.undoEdit:
      fingerAnchor = drawUndoEdit(in: ctx, rawT: rawT, env: env, still: still, lookup: lookup)

    case PhantomHint.pullSuggest:
      drawPullSuggest(
        in: ctx, rawT: rawT, env: env, still: still,
        inBar: !lookup.suggestBarRect.isEmpty, lookup: lookup)

    case PhantomHint.emojiPicker:
      drawEmojiPicker(in: ctx, rawT: rawT, env: env, still: still, lookup: lookup)

    case PhantomHint.glide:
      let res = drawGlide(
        in: ctx,
        word: PhantomHint.glideLetters(turn: turn),
        rawT: rawT,
        moveStart: 0,
        moveEnd: PhantomHint.glideMoveEnd,
        snapAt: PhantomHint.glideSnapAt,
        env: env,
        still: still,
        lookup: lookup
      )
      glideVisited = res.visited

    case PhantomHint.glideJoin:
      let res = drawGlide(
        in: ctx,
        word: "il",
        rawT: rawT,
        moveStart: PhantomHint.joinGlideStart,
        moveEnd: PhantomHint.joinGlideEnd,
        snapAt: PhantomHint.joinSnapAt,
        env: env,
        still: still,
        lookup: lookup
      )
      if res.visited >= 2, let iRect = lookup.keyFrame(named: "i") {
        let bEnv = env * CGFloat(still ? 1 : Self.clamp01((rawT - 0.36) / 0.12))
        let badge = "+ത്തിൽ"
        let bw = measureTextWidth(badge, size: 12.2, strong: true, lookup: lookup) + 16
        let bh: CGFloat = 24
        let bx = max(lookup.sidePad + 6, iRect.minX - bw - 6)
        let by = iRect.midY - bh * 0.5
        let bRect = CGRect(x: bx, y: by, width: bw, height: bh)
        drawRoundedRect(
          in: ctx, rect: bRect, radius: 7,
          fill: lookup.palette.accentBg.withAlphaComponent(0.94 * bEnv),
          stroke: nil, lineWidth: 0)
        drawCenteredText(
          badge, at: CGPoint(x: bRect.midX, y: bRect.midY),
          maxSize: 12.2, maxWidth: bw - 6, maxHeight: bh - 4,
          color: lookup.palette.accentInk.withAlphaComponent(0.98 * bEnv),
          strong: true, lookup: lookup)
      }

    case PhantomHint.swapScript:
      let res = drawGlide(
        in: ctx,
        word: "cpm",
        rawT: rawT,
        moveStart: 0,
        moveEnd: PhantomHint.swapGlideEnd,
        snapAt: PhantomHint.swapGlideEnd + 0.04,
        env: env,
        still: still,
        lookup: lookup
      )
      fingerAnchor = res.lastKey

    default:
      break
    }

    // 2. Zero-layout-shift inline caption in the Suggest bar (or floating pill opposite gesture).
    drawCaption(
      in: ctx, id: id, rawT: rawT, env: env, glideVisited: glideVisited,
      fingerFrom: fingerAnchor, lookup: lookup)
  }

  // MARK: - Lesson Renderers

  private func drawGlide(
    in ctx: CGContext,
    word: String,
    rawT: Float,
    moveStart: Float,
    moveEnd: Float,
    snapAt: Float,
    env: CGFloat,
    still: Bool,
    lookup: HintLayoutLookup
  ) -> (visited: Int, lastKey: CGPoint?) {
    let chars = Array(word)
    let n = chars.count
    guard n >= 2 else { return (n, nil) }

    var kx = [CGFloat](repeating: 0, count: n)
    var ky = [CGFloat](repeating: 0, count: n)
    for i in 0..<n {
      guard let r = lookup.keyFrame(named: String(chars[i])) else {
        return (n, nil)
      }
      kx[i] = r.midX
      ky[i] = r.midY
    }
    let lastPt = CGPoint(x: kx[n - 1], y: ky[n - 1])
    if !still && rawT < moveStart {
      return (0, lastPt)
    }

    let curveSteps = 12
    var pts: [CGPoint] = [CGPoint(x: kx[0], y: ky[0])]
    var cum: [CGFloat] = [0]
    var vertexDist = [CGFloat](repeating: 0, count: n)
    let reverseTol: CGFloat = 4
    let bowCtrl: CGFloat = 18

    for s in 0..<(n - 1) {
      let ax = kx[s]
      let ay = ky[s]
      let bx = kx[s + 1]
      let by = ky[s + 1]
      let revNext = s + 2 < n && hypot(kx[s + 2] - ax, ky[s + 2] - ay) < reverseTol
      let revPrev = s - 1 >= 0 && hypot(bx - kx[s - 1], by - ky[s - 1]) < reverseTol
      let dx = bx - ax
      let dy = by - ay
      let segLen = hypot(dx, dy)
      if (revNext || revPrev) && segLen > 12 {
        // Right-hand normal (dy, -dx) bows left-to-right upward and right-to-left downward so
        // retraced spans like `a -> l -> a` in `keralam` open into a clean readable loop.
        let nx = dy / segLen
        let ny = -dx / segLen
        let cx = (ax + bx) * 0.5 + nx * bowCtrl
        let cy = (ay + by) * 0.5 + ny * bowCtrl
        for k in 1...curveSteps {
          let u = CGFloat(k) / CGFloat(curveSteps)
          let inv = 1 - u
          let x = inv * inv * ax + 2 * inv * u * cx + u * u * bx
          let y = inv * inv * ay + 2 * inv * u * cy + u * u * by
          let prev = pts[pts.count - 1]
          cum.append(cum[cum.count - 1] + hypot(x - prev.x, y - prev.y))
          pts.append(CGPoint(x: x, y: y))
        }
      } else {
        cum.append(cum[cum.count - 1] + segLen)
        pts.append(CGPoint(x: bx, y: by))
      }
      vertexDist[s + 1] = cum[cum.count - 1]
    }

    let total = cum[cum.count - 1]
    guard total > 1 else { return (n, lastPt) }

    let moveT: CGFloat
    if still {
      moveT = 1
    } else {
      let span = max(0.05, moveEnd - moveStart)
      let u = Self.clamp01((rawT - moveStart) / span)
      moveT = CGFloat(u * u * (3 - 2 * u))
    }
    let lifted = !still && rawT >= snapAt
    let trailEnv = lifted ? env * 0.45 : env
    let headDist = total * moveT

    var visited = 1
    for i in 1..<n where vertexDist[i] <= headDist + 0.5 {
      visited = i + 1
    }

    // 1. Key halos and top-right step-number badges on every distinct visited key.
    let accentArgb = accentARGB(lookup: lookup)
    let useBg = lookup.keycap == KeyGeometry.capNone || lookup.keyOpacity < 50
    let surfaceArgb = HintPalette.argb(of: useBg ? lookup.bgEffectiveColor : lookup.palette.keyBg)
    let fallbackInkArgb = HintPalette.argb(of: useBg ? lookup.bgEffectiveInk : lookup.palette.ink)
    let badgeArgb: UInt32 =
      KeyboardColors.contrast(
        KeyboardColors.luminance(accentArgb), KeyboardColors.luminance(surfaceArgb)) < 2.8
      ? KeyboardColors.mix(accentArgb, fallbackInkArgb, 0.35)
      : accentArgb
    let activeCh = chars[visited - 1]

    for i in 0..<visited {
      let ch = chars[i]
      if chars[0..<i].contains(ch) { continue }
      guard let kRect = lookup.keyFrame(named: String(ch)) else { continue }
      let isCurrent = !still && !lifted && ch == activeCh
      drawHalo(in: ctx, rect: kRect, alpha: (isCurrent ? 0.30 : 0.13) * trailEnv, lookup: lookup)
      var stepNums: [String] = []
      for j in i..<visited where chars[j] == ch {
        stepNums.append(String(j + 1))
      }
      let badge = stepNums.joined(separator: ",")
      let bx = kRect.maxX - (badge.count > 1 ? 8.5 : 5.5)
      let by = kRect.minY + 6.5
      drawCenteredText(
        badge, at: CGPoint(x: bx, y: by), maxSize: 7.6, maxWidth: kRect.width * 0.65,
        maxHeight: 11, color: HintPalette.color(badgeArgb, alpha: 0.96 * trailEnv),
        strong: true, lookup: lookup)
    }

    // 2. Soft continuous trail from first key to tip + vivid comet head tracking the moving finger.
    var tip = CGPoint(x: kx[0], y: ky[0])
    if headDist > 0.5 {
      let full = buildCutPath(points: pts, cum: cum, startD: 0, endD: headDist)
      tip = full.end
      strokeTrailPath(
        in: ctx, path: full.path,
        color: HintPalette.color(accentArgb, alpha: (82.0 / 255.0) * trailEnv), lineWidth: 3.8)
      let frontStart = max(0, headDist - total * 0.36)
      let front = buildCutPath(points: pts, cum: cum, startD: frontStart, endD: headDist)
      tip = front.end
      strokeTrailPath(
        in: ctx, path: front.path,
        color: HintPalette.color(accentArgb, alpha: (188.0 / 255.0) * trailEnv), lineWidth: 5.4)
    }

    // 3. Start ring, visited vertex dots, touch-down/lift-off ripples, and moving touch pointer.
    drawCircle(
      in: ctx, center: CGPoint(x: kx[0], y: ky[0]), radius: 6.4, fill: nil,
      stroke: HintPalette.color(accentArgb, alpha: 0.88 * trailEnv), lineWidth: 1.8)
    drawCircle(
      in: ctx, center: CGPoint(x: kx[0], y: ky[0]), radius: 2.4,
      fill: HintPalette.color(accentArgb, alpha: 0.86 * trailEnv), stroke: nil, lineWidth: 0)
    for i in 1..<visited {
      drawCircle(
        in: ctx, center: CGPoint(x: kx[i], y: ky[i]), radius: 3.0,
        fill: HintPalette.color(accentArgb, alpha: 0.72 * trailEnv), stroke: nil, lineWidth: 0)
    }
    if !still && moveT < 0.22 {
      drawTapRipple(
        in: ctx, center: CGPoint(x: kx[0], y: ky[0]), phase: Float(moveT / 0.22),
        env: env, lookup: lookup)
    }
    if !still && rawT >= moveEnd && rawT < snapAt + 0.14 {
      let liftPhase = Self.clamp01((rawT - moveEnd) / max(0.06, (snapAt + 0.14) - moveEnd))
      drawTapRipple(in: ctx, center: tip, phase: liftPhase, env: env, lookup: lookup)
    }
    if still || !lifted {
      drawFinger(in: ctx, at: tip, env: env, lookup: lookup)
    }
    return (visited, lastPt)
  }

  private func drawTaps(
    in ctx: CGContext, id: Int, rawT: Float, env: CGFloat, lookup: HintLayoutLookup
  ) {
    let keys = Array(PhantomHint.tappedKeys(id))
    let len = keys.count
    guard len > 0 else { return }
    let end: Float = id == PhantomHint.mix ? PhantomHint.mixTypedAt : 0.70
    let slotF = Self.clamp01(rawT / end) * Float(len)
    var last = max(0, min(len - 1, Int(slotF)))
    var sub = slotF - Float(last)
    if rawT >= end {
      last = len - 1
      sub = 1
    }

    var prevPt: CGPoint?
    if last > 0, let prevRect = lookup.keyFrame(named: String(keys[last - 1])) {
      prevPt = CGPoint(x: prevRect.midX, y: prevRect.midY)
    }

    var wordStart = 0
    if last > 0 {
      for idx in stride(from: last - 1, through: 0, by: -1) where keys[idx] == " " {
        wordStart = idx
        break
      }
    }

    for i in wordStart...last {
      guard let kRect = lookup.keyFrame(named: String(keys[i])) else { continue }
      let active = (i == last) && (isStill || rawT < end + 0.06)
      drawHalo(in: ctx, rect: kRect, alpha: (active ? 0.30 : 0.11) * env, lookup: lookup)
      let showFinger = isStill || (id != PhantomHint.emoji ? rawT < end + 0.06 : rawT < 0.80)
      if i == last && showFinger {
        let cx = kRect.midX
        let cy = kRect.midY
        if !isStill, let prev = prevPt, sub < 0.32 {
          let u = sub / 0.32
          let ease = CGFloat(u * u * (3 - 2 * u))
          drawFinger(
            in: ctx,
            at: CGPoint(x: prev.x + (cx - prev.x) * ease, y: prev.y + (cy - prev.y) * ease),
            env: env, lookup: lookup)
        } else {
          if !isStill && sub >= 0.32 && sub < 0.92 {
            drawTapRipple(
              in: ctx, center: CGPoint(x: cx, y: cy), phase: (sub - 0.32) / 0.60,
              env: env, lookup: lookup)
          }
          drawFinger(in: ctx, at: CGPoint(x: cx, y: cy), env: env, lookup: lookup)
        }
      }
    }
  }

  private func drawLetterTuner(
    in ctx: CGContext, rawT: Float, env: CGFloat, still: Bool, inBar: Bool,
    lookup: HintLayoutLookup
  ) {
    let cx = lookup.bounds.width * 0.5
    let topY = lookup.keysTop + (inBar ? 8 : 42)
    let accentArgb = accentARGB(lookup: lookup)
    let dark = lookup.isDarkMode

    let wordW = measureTextWidth("അമ്രുതം", size: 12.2, strong: true, lookup: lookup)
    let pillW = max(92, wordW + 40)
    let pillH: CGFloat = 24
    let pillCy = topY + pillH * 0.5
    let heldRect = CGRect(x: cx - pillW * 0.5, y: topY, width: pillW, height: pillH)
    let heldBg = KeyboardColors.mix(
      HintPalette.argb(of: lookup.palette.keyBg), accentArgb, dark ? 0.20 : 0.10)
    drawRoundedRect(
      in: ctx, rect: heldRect, radius: 6,
      fill: HintPalette.color(heldBg, alpha: 0.96 * env),
      stroke: HintPalette.color(accentArgb, alpha: 0.72 * env),
      lineWidth: 1.0)
    drawCenteredText(
      "അമ്രുതം", at: CGPoint(x: cx - 7, y: pillCy), maxSize: 12.2, maxWidth: pillW - 22,
      maxHeight: pillH - 4, color: lookup.palette.ink.withAlphaComponent(0.96 * env),
      strong: true, lookup: lookup)

    let ringX = heldRect.maxX - 12
    let holdPhase: Float = still ? 0.55 : Self.clamp01(rawT / 0.34)
    if still || rawT < 0.40 {
      let holdEnv = env * (still ? 0.85 : 1.0)
      let ringR = 4.5 + 7.5 * CGFloat(holdPhase)
      drawCircle(
        in: ctx, center: CGPoint(x: ringX, y: pillCy), radius: ringR, fill: nil,
        stroke: HintPalette.color(accentArgb, alpha: CGFloat(1 - holdPhase * 0.5) * 0.80 * holdEnv),
        lineWidth: 1.8)
      drawFinger(in: ctx, at: CGPoint(x: ringX, y: pillCy), env: holdEnv, lookup: lookup)
    }

    if !still && rawT < 0.26 { return }
    let popEnv = env * CGFloat(still ? 1 : Self.clamp01((rawT - 0.26) / 0.16))
    let picked = still || rawT >= 0.62
    let arrowTop = topY + pillH + 2.5
    let cardTop = topY + pillH + 11
    let arrowBot = cardTop - 2.5

    ctx.saveGState()
    ctx.setStrokeColor(HintPalette.color(accentArgb, alpha: 0.72 * popEnv).cgColor)
    ctx.setLineWidth(1.4)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: cx, y: arrowTop))
    ctx.addLine(to: CGPoint(x: cx, y: arrowBot))
    ctx.move(to: CGPoint(x: cx - 3, y: arrowBot - 3))
    ctx.addLine(to: CGPoint(x: cx, y: arrowBot))
    ctx.addLine(to: CGPoint(x: cx + 3, y: arrowBot - 3))
    ctx.strokePath()
    ctx.restoreGState()

    let colW: CGFloat = 38
    let colGap: CGFloat = 4
    let rowH: CGFloat = 23
    let rowGap: CGFloat = 2
    let pad: CGFloat = 5
    let cardW = colW * 3 + colGap * 2 + pad * 2
    let cardH = rowH * 2 + rowGap + pad * 2
    let cardL = cx - cardW * 0.5
    let cardRect = CGRect(x: cardL, y: cardTop, width: cardW, height: cardH)
    drawRoundedRect(
      in: ctx, rect: cardRect, radius: 8,
      fill: lookup.palette.keyBg.withAlphaComponent(0.97 * popEnv),
      stroke: HintPalette.color(accentArgb, alpha: 0.65 * popEnv),
      lineWidth: 1.0)

    let midL = cardL + pad + colW + colGap
    let midColRect = CGRect(x: midL, y: cardTop + pad, width: colW, height: cardH - pad * 2)
    drawRoundedRect(
      in: ctx, rect: midColRect, radius: 5,
      fill: HintPalette.color(accentArgb, alpha: (dark ? 0.18 : 0.10) * popEnv),
      stroke: nil, lineWidth: 0)

    let topRow = ["അ", "മ്രു", "തം"]
    for i in 0..<3 {
      let cl = cardL + pad + CGFloat(i) * (colW + colGap)
      let rt = cardTop + pad
      let sel = i == 1 && !picked
      if sel {
        drawRoundedRect(
          in: ctx, rect: CGRect(x: cl + 1, y: rt + 1, width: colW - 2, height: rowH - 2),
          radius: 4.5, fill: lookup.palette.accentBg.withAlphaComponent(0.95 * popEnv),
          stroke: nil, lineWidth: 0)
      }
      let ink: UIColor =
        sel ? lookup.palette.accentInk : (i == 1 ? lookup.palette.mutedInk : lookup.palette.ink)
      drawCenteredText(
        topRow[i], at: CGPoint(x: cl + colW * 0.5, y: rt + rowH * 0.5),
        maxSize: 12.2, maxWidth: colW - 4, maxHeight: rowH - 4,
        color: ink.withAlphaComponent(0.96 * popEnv), strong: sel, lookup: lookup)
    }

    let botT = cardTop + pad + rowH + rowGap
    if picked {
      drawRoundedRect(
        in: ctx, rect: CGRect(x: midL + 1, y: botT + 1, width: colW - 2, height: rowH - 2),
        radius: 4.5, fill: lookup.palette.accentBg.withAlphaComponent(0.96 * popEnv),
        stroke: nil, lineWidth: 0)
    }
    let botInk = picked ? lookup.palette.accentInk : lookup.palette.ink
    drawCenteredText(
      "മൃ", at: CGPoint(x: midL + colW * 0.5, y: botT + rowH * 0.5),
      maxSize: 12.2, maxWidth: colW - 4, maxHeight: rowH - 4,
      color: botInk.withAlphaComponent(0.96 * popEnv), strong: picked, lookup: lookup)

    if !still && rawT >= 0.40 && rawT < 0.84 {
      let targetX = midL + colW - 6
      let targetY = botT + rowH - 4
      let travel = Self.clamp01((rawT - 0.40) / 0.18)
      let ease = CGFloat(travel * travel * (3 - 2 * travel))
      let fx = ringX + (targetX - ringX) * ease
      let fy = pillCy + (targetY - pillCy) * ease
      if rawT >= 0.58 && rawT < 0.78 {
        drawTapRipple(
          in: ctx, center: CGPoint(x: targetX, y: targetY), phase: (rawT - 0.58) / 0.20,
          env: env, lookup: lookup)
      }
      let fEnv = env * CGFloat(rawT < 0.74 ? 1 : Self.clamp01((0.84 - rawT) / 0.10))
      drawFinger(in: ctx, at: CGPoint(x: fx, y: fy), env: fEnv, lookup: lookup)
    }
  }

  private func drawPullSuggest(
    in ctx: CGContext, rawT: Float, env: CGFloat, still: Bool, inBar: Bool,
    lookup: HintLayoutLookup
  ) {
    let cx = lookup.bounds.width * 0.5
    let accentArgb = accentARGB(lookup: lookup)
    let dark = lookup.isDarkMode
    let barTop = lookup.keysTop + (inBar ? 6 : 38)
    let stripW = min(lookup.bounds.width - lookup.sidePad * 2 - 16, 248)
    let stripH: CGFloat = 24
    let stripL = cx - stripW * 0.5

    // 1. Mini Suggest bar preview ("പടം | പടത്തിൽ | +ത്തിൻ്റെ | ▾").
    let stripRect = CGRect(x: stripL, y: barTop, width: stripW, height: stripH)
    drawRoundedRect(
      in: ctx, rect: stripRect, radius: 7,
      fill: lookup.palette.keyBg.withAlphaComponent(0.96 * env),
      stroke: HintPalette.color(accentArgb, alpha: 0.65 * env),
      lineWidth: 1.0)
    let barItems = ["പടം", "പടത്തിൽ", "+ത്തിൻ്റെ", "\u{25BE}"]
    let arrowW: CGFloat = 24
    let chipW = (stripW - arrowW - 8) / 3
    for i in 0..<3 {
      let cl = stripL + 4 + CGFloat(i) * chipW
      drawCenteredText(
        barItems[i], at: CGPoint(x: cl + chipW * 0.5, y: barTop + stripH * 0.5),
        maxSize: 11, maxWidth: chipW - 6, maxHeight: stripH - 4,
        color: lookup.palette.ink.withAlphaComponent(0.92 * env), strong: i == 0, lookup: lookup)
    }
    let arrowCx = stripL + stripW - arrowW * 0.5 - 2
    drawCenteredText(
      barItems[3], at: CGPoint(x: arrowCx, y: barTop + stripH * 0.5),
      maxSize: 13, maxWidth: arrowW, maxHeight: stripH,
      color: HintPalette.color(accentArgb, alpha: 0.96 * env), strong: true, lookup: lookup)

    // 2. Unfolding 2x2 candidate drawer below the strip.
    let drawerTop = barTop + stripH + 4
    let openP: Float = still ? 1 : Self.clamp01((rawT - 0.18) / 0.24)
    let easeOpen = CGFloat(openP * openP * (3 - 2 * openP))
    let rowH: CGFloat = 26
    let pad: CGFloat = 5
    let fullDrawerH = rowH * 2 + 3 + pad * 2
    let curDrawerH = fullDrawerH * easeOpen
    let cellW = (stripW - pad * 2 - 4) * 0.5
    let pickCellCx = stripL + pad + cellW - 10
    let pickCellCy = drawerTop + pad + rowH + 3 + rowH - 5

    if easeOpen > 0.04 {
      let dEnv = env * easeOpen
      let drawerRect = CGRect(x: stripL, y: drawerTop, width: stripW, height: curDrawerH)
      drawRoundedRect(
        in: ctx, rect: drawerRect, radius: 8,
        fill: lookup.palette.keyBg.withAlphaComponent(0.97 * dEnv),
        stroke: HintPalette.color(accentArgb, alpha: 0.65 * dEnv),
        lineWidth: 1.0)
      if easeOpen >= 0.45 {
        let tEnv = env * CGFloat(Self.clamp01(Float((easeOpen - 0.45) / 0.55)))
        let cells = ["പടം", "പടത്തിൽ", "+ത്തിൻ്റെ", "+ത്തോട്"]
        let picked = still || rawT >= 0.66
        let keyBgArgb = HintPalette.argb(of: lookup.palette.keyBg)
        let unpickedArgb = KeyboardColors.mix(keyBgArgb, accentArgb, dark ? 0.14 : 0.06)
        for i in 0..<4 {
          let col = i % 2
          let row = i / 2
          let cl = stripL + pad + CGFloat(col) * (cellW + 4)
          let ct = drawerTop + pad + CGFloat(row) * (rowH + 3)
          let sel = picked && i == 2
          let cellRect = CGRect(x: cl, y: ct, width: cellW, height: rowH)
          let fillCol =
            sel
            ? lookup.palette.accentBg.withAlphaComponent(0.95 * tEnv)
            : HintPalette.color(unpickedArgb, alpha: 0.95 * tEnv)
          drawRoundedRect(in: ctx, rect: cellRect, radius: 5, fill: fillCol, stroke: nil, lineWidth: 0)
          let inkCol = (sel ? lookup.palette.accentInk : lookup.palette.ink)
            .withAlphaComponent(0.96 * tEnv)
          drawCenteredText(
            cells[i], at: CGPoint(x: cl + cellW * 0.5, y: ct + rowH * 0.5),
            maxSize: 11.8, maxWidth: cellW - 8, maxHeight: rowH - 4,
            color: inkCol, strong: sel, lookup: lookup)
        }
      }
    }

    // 3. Ghost finger pulls straight down from the bar, then slides over to tap "+ത്തിൻ്റെ".
    let dragStartY = barTop + stripH * 0.5
    let dragEndY = drawerTop + fullDrawerH * 0.55
    if still {
      drawTrail(
        in: ctx, points: [CGPoint(x: cx, y: dragStartY), CGPoint(x: cx, y: dragEndY)],
        headT: 1, env: env, lookup: lookup)
    } else if rawT < 0.42 {
      let pullT = Self.clamp01((rawT - 0.04) / 0.32)
      let pullEase = CGFloat(pullT * pullT * (3 - 2 * pullT))
      drawTrail(
        in: ctx, points: [CGPoint(x: cx, y: dragStartY), CGPoint(x: cx, y: dragEndY)],
        headT: pullEase, env: env, lookup: lookup)
    } else if rawT < 0.84 {
      let moveT = Self.clamp01((rawT - 0.42) / 0.20)
      let ease = CGFloat(moveT * moveT * (3 - 2 * moveT))
      let fx = cx + (pickCellCx - cx) * ease
      let fy = dragEndY + (pickCellCy - dragEndY) * ease
      if rawT >= 0.62 && rawT < 0.80 {
        drawTapRipple(
          in: ctx, center: CGPoint(x: pickCellCx, y: pickCellCy), phase: (rawT - 0.62) / 0.18,
          env: env, lookup: lookup)
      }
      let fEnv = env * CGFloat(rawT < 0.76 ? 1 : Self.clamp01((0.84 - rawT) / 0.08))
      drawFinger(in: ctx, at: CGPoint(x: fx, y: fy), env: fEnv, lookup: lookup)
    }
  }

  private func drawEmojiPicker(
    in ctx: CGContext, rawT: Float, env: CGFloat, still: Bool, lookup: HintLayoutLookup
  ) {
    guard let rect = lookup.keyFrame(named: ",") else { return }
    let accentArgb = accentARGB(lookup: lookup)
    drawHalo(in: ctx, rect: rect, alpha: 0.24 * env, lookup: lookup)
    if still || rawT < 0.40 {
      let holdP: Float = still ? 0.6 : Self.clamp01(rawT / 0.34)
      drawHoldRing(in: ctx, rect: rect, phase: holdP, env: env, lookup: lookup)
    }
    if !still && rawT < 0.24 { return }
    let popEnv = env * CGFloat(still ? 1 : Self.clamp01((rawT - 0.24) / 0.16))
    let emojis = ["\u{1F600}", "\u{2764}\u{FE0F}", "\u{1F64F}", "\u{1F525}", "\u{1F389}", "\u{1F44D}"]
    let cellW: CGFloat = 33
    let popW = cellW * CGFloat(emojis.count) + 8
    let popH: CGFloat = 34
    let popL = max(
      lookup.sidePad + 4,
      min(lookup.bounds.width - lookup.sidePad - 4 - popW, rect.minX))
    let popT = max(lookup.keysTop + 38, rect.minY - popH - 8)
    let popRect = CGRect(x: popL, y: popT, width: popW, height: popH)
    drawRoundedRect(
      in: ctx, rect: popRect, radius: 9,
      fill: lookup.palette.keyBg.withAlphaComponent(0.97 * popEnv),
      stroke: HintPalette.color(accentArgb, alpha: 0.68 * popEnv),
      lineWidth: 1.0)

    let targetIdx = 2 // 🙏
    let activeIdx = still ? targetIdx : (rawT >= 0.56 ? targetIdx : (rawT >= 0.46 ? 1 : 0))
    for (i, em) in emojis.enumerated() {
      let cl = popL + 4 + CGFloat(i) * cellW
      let sel = (still || rawT >= 0.42) && i == activeIdx
      if sel {
        drawRoundedRect(
          in: ctx, rect: CGRect(x: cl + 1, y: popT + 3, width: cellW - 2, height: popH - 6),
          radius: 6, fill: lookup.palette.accentBg.withAlphaComponent(0.92 * popEnv),
          stroke: nil, lineWidth: 0)
      }
      drawCenteredText(
        em, at: CGPoint(x: cl + cellW * 0.5, y: popT + popH * 0.5),
        maxSize: 17, maxWidth: cellW - 4, maxHeight: popH - 6,
        color: lookup.palette.ink.withAlphaComponent(0.98 * popEnv), strong: false, lookup: lookup)
    }

    if !still && rawT >= 0.40 && rawT < 0.82 {
      let sx = rect.midX
      let sy = rect.midY
      let tx = popL + 4 + (CGFloat(targetIdx) + 0.82) * cellW
      let ty = popT + popH - 5
      let moveT = Self.clamp01((rawT - 0.40) / 0.20)
      let ease = CGFloat(moveT * moveT * (3 - 2 * moveT))
      let fx = sx + (tx - sx) * ease
      let fy = sy + (ty - sy) * ease
      if rawT >= 0.60 && rawT < 0.78 {
        drawTapRipple(
          in: ctx, center: CGPoint(x: tx, y: ty), phase: (rawT - 0.60) / 0.18,
          env: env, lookup: lookup)
      }
      let fEnv = env * CGFloat(rawT < 0.74 ? 1 : Self.clamp01((0.82 - rawT) / 0.08))
      drawFinger(in: ctx, at: CGPoint(x: fx, y: fy), env: fEnv, lookup: lookup)
    }
  }

  private func drawOtherLetters(
    in ctx: CGContext, rawT: Float, env: CGFloat, still: Bool, inBar: Bool,
    lookup: HintLayoutLookup
  ) -> CGPoint {
    let cx = lookup.bounds.width * 0.5
    let accentArgb = accentARGB(lookup: lookup)
    let dark = lookup.isDarkMode
    let cardTop = lookup.keysTop + (inBar ? 8 : 38)
    let cardW = min(lookup.bounds.width - lookup.sidePad * 2 - 24, 224)
    let cardH: CGFloat = 66
    let cardL = cx - cardW * 0.5
    let cardCy = cardTop + 21

    let cardBgArgb =
      dark
      ? KeyboardColors.mix(
        HintPalette.argb(of: lookup.palette.tray), HintPalette.argb(of: lookup.palette.keyBg), 0.72)
      : HintPalette.argb(of: lookup.palette.keyBg)
    let cardRect = CGRect(x: cardL, y: cardTop, width: cardW, height: cardH)
    drawRoundedRect(
      in: ctx, rect: cardRect, radius: 10,
      fill: HintPalette.color(cardBgArgb, alpha: 0.97 * env),
      stroke: HintPalette.color(accentArgb, alpha: 0.65 * env),
      lineWidth: 1.1)

    let converted = !still && rawT >= PhantomHint.chipTappedAt
    let src = "njan varam"
    let dst = "ഞാൻ വരാം"
    let shownText = converted ? dst : src

    let srcFitSize = fitTextSize(
      for: src, maxSize: 16.5, maxWidth: cardW - 32, maxHeight: 24, strong: false, lookup: lookup)
    let srcW = measureTextWidth(src, size: srcFitSize, strong: false, lookup: lookup)
    let word1W = measureTextWidth("njan", size: srcFitSize, strong: false, lookup: lookup)
    let srcL = cx - srcW * 0.5
    let selTop = cardCy - 11.5
    let selBot = cardCy + 11.5
    let handleR: CGFloat = 4.4
    let handleY = selBot + handleR + 1.5

    let hasSelection = !converted && (still || rawT >= 0.12)
    let dragT: Float =
      still ? 1 : Self.clamp01((rawT - 0.22) / (PhantomHint.selectDragEnd - 0.22))
    let dragEase = CGFloat(dragT * dragT * (3 - 2 * dragT))
    if hasSelection {
      let selEndX = srcL + word1W + (srcW - word1W) * dragEase
      let selRect = CGRect(
        x: srcL - 2, y: selTop, width: max(4, (selEndX - srcL) + 4), height: selBot - selTop)
      drawRoundedRect(
        in: ctx, rect: selRect, radius: 4,
        fill: HintPalette.color(accentArgb, alpha: (dark ? 0.42 : 0.25) * env),
        stroke: nil, lineWidth: 0)
      drawSelectionHandle(
        in: ctx, x: srcL, topY: selBot, radius: handleR, leftSide: true, env: env, lookup: lookup)
      drawSelectionHandle(
        in: ctx, x: selEndX, topY: selBot, radius: handleR, leftSide: false, env: env,
        lookup: lookup)
    } else if converted {
      let flash = Self.clamp01(1 - (rawT - PhantomHint.chipTappedAt) / 0.24)
      if flash > 0.01 {
        let flashRect = CGRect(
          x: cardL + 12, y: selTop, width: max(4, cardW - 24), height: selBot - selTop)
        drawRoundedRect(
          in: ctx, rect: flashRect, radius: 5,
          fill: HintPalette.color(accentArgb, alpha: (dark ? 0.34 : 0.20) * CGFloat(flash) * env),
          stroke: nil, lineWidth: 0)
      }
    }

    var textInkArgb = HintPalette.argb(of: lookup.palette.ink)
    if KeyboardColors.contrast(
      KeyboardColors.luminance(textInkArgb), KeyboardColors.luminance(cardBgArgb)) < 3.5
    {
      textInkArgb = KeyboardColors.contrastInk(cardBgArgb)
    }
    drawCenteredText(
      shownText, at: CGPoint(x: cx, y: cardCy), maxSize: 16.5, maxWidth: cardW - 28,
      maxHeight: 24, color: HintPalette.color(textInkArgb, alpha: 0.96 * env),
      strong: converted, lookup: lookup)

    let cue =
      converted
      ? "Converted to Malayalam"
      : (hasSelection && dragEase > 0.08 ? "Drag handle to select" : "Hold word to select")
    drawCenteredText(
      cue, at: CGPoint(x: cx, y: cardTop + cardH - 8.5), maxSize: 9.5, maxWidth: cardW - 16,
      maxHeight: 12, color: lookup.palette.mutedInk.withAlphaComponent(0.88 * env),
      strong: false, lookup: lookup)

    let pressX = srcL + word1W * 0.55
    let dragStartX = srcL + word1W
    let dragEndX = srcL + srcW
    let anchor = CGPoint(x: dragEndX, y: handleY)

    if still {
      drawTrail(
        in: ctx, points: [CGPoint(x: dragStartX, y: handleY), CGPoint(x: dragEndX, y: handleY)],
        headT: 1, env: env, lookup: lookup)
    } else if rawT < 0.22 {
      let holdP = Self.clamp01(rawT / 0.18)
      drawCircle(
        in: ctx, center: CGPoint(x: pressX, y: cardCy), radius: 5.5 + 9.5 * CGFloat(holdP),
        fill: nil,
        stroke: HintPalette.color(accentArgb, alpha: CGFloat(1 - holdP * 0.45) * 0.80 * env),
        lineWidth: 1.8)
      if rawT >= 0.10 {
        drawTapRipple(
          in: ctx, center: CGPoint(x: pressX, y: cardCy),
          phase: Self.clamp01((rawT - 0.10) / 0.12), env: env, lookup: lookup)
      }
      drawFinger(in: ctx, at: CGPoint(x: pressX, y: cardCy), env: env, lookup: lookup)
    } else if rawT <= PhantomHint.selectDragEnd {
      drawTrail(
        in: ctx, points: [CGPoint(x: dragStartX, y: handleY), CGPoint(x: dragEndX, y: handleY)],
        headT: dragEase, env: env, lookup: lookup)
    }
    return anchor
  }

  private func drawSelectionHandle(
    in ctx: CGContext, x: CGFloat, topY: CGFloat, radius r: CGFloat, leftSide: Bool,
    env: CGFloat, lookup: HintLayoutLookup
  ) {
    let accent = accentUIColor(lookup: lookup, alpha: 0.94 * env)
    let cx = x + (leftSide ? -r * 0.45 : r * 0.45)
    let cy = topY + r * 1.15
    drawCircle(in: ctx, center: CGPoint(x: cx, y: cy), radius: r, fill: accent, stroke: nil, lineWidth: 0)
    let cornerL = leftSide ? cx : (cx - r)
    ctx.saveGState()
    ctx.setFillColor(accent.cgColor)
    ctx.fill(CGRect(x: cornerL, y: cy - r, width: r, height: r))
    ctx.restoreGState()
  }

  private func drawUndoEdit(
    in ctx: CGContext, rawT: Float, env: CGFloat, still: Bool, lookup: HintLayoutLookup
  ) -> CGPoint? {
    guard let rect = lookup.keyFrame(named: "<bksp>") else { return nil }
    let cx = rect.midX
    let cy = rect.midY
    let endX = max(lookup.sidePad + 16, cx - max(rect.width * 1.9, 88))
    let anchor = CGPoint(x: endX, y: cy)

    let erasing = still || rawT < PhantomHint.undoEraseEnd + 0.04
    let swipeEnv = erasing ? env : env * 0.28
    drawHalo(in: ctx, rect: rect, alpha: (erasing ? 0.24 : 0.08) * env, lookup: lookup)
    let swipeT: Float =
      still ? 1 : Self.clamp01((rawT - 0.06) / (PhantomHint.undoEraseEnd - 0.06))
    let swipeEase = CGFloat(swipeT * swipeT * (3 - 2 * swipeT))
    if !still && rawT < 0.16 {
      drawTapRipple(
        in: ctx, center: CGPoint(x: cx, y: cy), phase: rawT / 0.16, env: env, lookup: lookup)
    }
    if erasing {
      drawTrail(
        in: ctx, points: [CGPoint(x: cx, y: cy), CGPoint(x: endX, y: cy)],
        headT: swipeEase, env: swipeEnv, lookup: lookup)
    } else {
      let path = CGMutablePath()
      path.move(to: CGPoint(x: cx, y: cy))
      path.addLine(to: CGPoint(x: endX, y: cy))
      strokeTrailPath(
        in: ctx, path: path,
        color: accentUIColor(lookup: lookup, alpha: (72.0 / 255.0) * swipeEnv), lineWidth: 3.4)
    }
    return anchor
  }

  private func drawSettingsCard(
    in ctx: CGContext, symRect: CGRect, rawT: Float, env: CGFloat, still: Bool,
    lookup: HintLayoutLookup
  ) {
    let popEnv = env * CGFloat(still ? 1 : Self.clamp01((rawT - 0.30) / 0.16))
    if popEnv <= 0.01 { return }
    let accentArgb = accentARGB(lookup: lookup)
    let swatches: [UInt32] = [0xFFF6EFE2, 0xFFDCEAD8, 0xFFDCE8F6, 0xFF242B3D]
    let dotR: CGFloat = 7.5
    let gap: CGFloat = 8
    let cardW = CGFloat(swatches.count) * dotR * 2 + CGFloat(swatches.count - 1) * gap + 20
    let cardH: CGFloat = 30
    let cardL = max(lookup.sidePad + 4, symRect.minX)
    let cardT = max(lookup.keysTop + 38, symRect.minY - cardH - 8)
    let cardRect = CGRect(x: cardL, y: cardT, width: cardW, height: cardH)
    drawRoundedRect(
      in: ctx, rect: cardRect, radius: 9,
      fill: lookup.palette.keyBg.withAlphaComponent(0.97 * popEnv),
      stroke: HintPalette.color(accentArgb, alpha: 0.68 * popEnv),
      lineWidth: 1.0)

    let activeSwatch =
      still
      ? 1
      : min(swatches.count - 1, Int(Self.clamp01((rawT - 0.42) / 0.44) * Float(swatches.count)))
    let cy = cardT + cardH * 0.5
    var activeCx = cardL + 10 + dotR
    for (i, swatch) in swatches.enumerated() {
      let cx = cardL + 10 + dotR + CGFloat(i) * (dotR * 2 + gap)
      if i == activeSwatch { activeCx = cx }
      drawCircle(
        in: ctx, center: CGPoint(x: cx, y: cy), radius: dotR,
        fill: HintPalette.color(swatch, alpha: 0.98 * popEnv), stroke: nil, lineWidth: 0)
      let ringColor =
        i == activeSwatch
        ? HintPalette.color(accentArgb, alpha: 0.98 * popEnv)
        : lookup.palette.mutedInk.withAlphaComponent(0.35 * popEnv)
      drawCircle(
        in: ctx, center: CGPoint(x: cx, y: cy), radius: dotR + (i == activeSwatch ? 1.8 : 0),
        fill: nil, stroke: ringColor, lineWidth: i == activeSwatch ? 2.0 : 0.9)
    }

    if !still && rawT >= 0.38 && rawT < 0.88 {
      let u = Self.clamp01((rawT - 0.38) / 0.14)
      let ease = CGFloat(u * u * (3 - 2 * u))
      let fx = symRect.midX + (activeCx - symRect.midX) * ease
      let fy = symRect.midY + ((cardT + cardH - 2) - symRect.midY) * ease
      drawFinger(in: ctx, at: CGPoint(x: fx, y: fy), env: env, lookup: lookup)
    }
  }

  // MARK: - Inline Caption Strip & Simulated Input Buffer

  private func drawCaption(
    in ctx: CGContext,
    id: Int,
    rawT: Float,
    env: CGFloat,
    glideVisited: Int,
    fingerFrom: CGPoint?,
    lookup: HintLayoutLookup
  ) {
    let width = lookup.bounds.width
    let dark = lookup.isDarkMode
    let inBar = !lookup.suggestBarRect.isEmpty
    let closeW: CGFloat = 30
    let pillH: CGFloat = inBar ? max(28, lookup.suggestBarRect.height - 1) : 30

    let left: CGFloat
    let top: CGFloat
    let right: CGFloat
    let bottom: CGFloat
    let bgArgb: UInt32

    if inBar {
      left = lookup.suggestBarRect.minX
      right = lookup.suggestBarRect.maxX
      top = lookup.suggestBarRect.minY + 1
      bottom = top + pillH
      bgArgb = KeyboardColors.mix(
        HintPalette.argb(of: lookup.palette.barBg),
        HintPalette.argb(of: lookup.palette.accentBg),
        dark ? 0.18 : 0.11
      )
      ctx.saveGState()
      ctx.setFillColor(HintPalette.color(bgArgb, alpha: env).cgColor)
      ctx.fill(CGRect(x: left, y: top, width: right - left, height: pillH))
      ctx.setFillColor(lookup.palette.topBorder.withAlphaComponent(env).cgColor)
      ctx.fill(CGRect(x: left, y: bottom - 1, width: right - left, height: 1))
      ctx.restoreGState()
    } else {
      let maxPillW = max(160, width - 24)
      let contentW = captionWidth(id: id, lookup: lookup)
      let pillW = min(maxPillW, contentW + closeW + 24)
      left = (width - pillW) * 0.5
      right = left + pillW
      if PhantomHint.captionAtTop(id) {
        top = lookup.keysTop + 4
      } else if (id == PhantomHint.glide || id == PhantomHint.glideJoin || id == PhantomHint.swapScript),
        let sp = lookup.keyFrame(named: "<space>")
      {
        let maxTop = max(lookup.keysTop + 4, lookup.bounds.height - lookup.bottomPad - pillH - 4)
        top = max(lookup.keysTop + 4, min(maxTop, sp.midY - pillH * 0.5))
      } else if let sp = lookup.keyFrame(named: "<space>") {
        top = max(lookup.keysTop + 4, sp.minY - pillH - 4)
      } else {
        top = max(4, lookup.bounds.height - lookup.bottomPad - pillH - 8)
      }
      bottom = top + pillH
      let rad = pillH * 0.5
      let keyBgArgb = HintPalette.argb(of: lookup.palette.keyBg)
      let accArgb = HintPalette.argb(of: lookup.palette.accentBg)
      bgArgb = KeyboardColors.mix(keyBgArgb, accArgb, dark ? 0.22 : 0.10)
      let borderArgb = KeyboardColors.mix(keyBgArgb, accArgb, dark ? 0.50 : 0.34)
      let haloRect = CGRect(
        x: left - 2, y: top - 2, width: pillW + 4, height: pillH + 4.5)
      drawRoundedRect(
        in: ctx, rect: haloRect, radius: rad + 2,
        fill: lookup.palette.tray.withAlphaComponent(0.86 * env), stroke: nil, lineWidth: 0)
      let pillRect = CGRect(x: left, y: top, width: pillW, height: pillH)
      drawRoundedRect(
        in: ctx, rect: pillRect, radius: rad,
        fill: HintPalette.color(bgArgb, alpha: 0.96 * env),
        stroke: HintPalette.color(borderArgb, alpha: 0.85 * env),
        lineWidth: 0.85)
    }

    captionRect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
    let cy = (top + bottom) * 0.5
    let closeR = inBar ? (right - lookup.sidePad) : (right - 4)
    closeRect = CGRect(x: closeR - closeW, y: top + 1, width: closeW, height: max(1, pillH - 2))

    var rawInkArgb = HintPalette.argb(of: inBar ? lookup.palette.barInk : lookup.palette.ink)
    if KeyboardColors.contrast(KeyboardColors.luminance(rawInkArgb), KeyboardColors.luminance(bgArgb)) < 4.5 {
      rawInkArgb = KeyboardColors.contrastInk(bgArgb)
    }
    var rawMutedArgb = HintPalette.argb(of: inBar ? lookup.palette.barMutedInk : lookup.palette.mutedInk)
    if KeyboardColors.contrast(KeyboardColors.luminance(rawMutedArgb), KeyboardColors.luminance(bgArgb)) < 4.5 {
      rawMutedArgb = KeyboardColors.mutedContrastInk(fg: rawInkArgb, bg: bgArgb, mixFrac: 0.16)
    }
    drawClose(in: ctx, rect: closeRect, color: HintPalette.color(rawMutedArgb, alpha: 0.88 * env))

    let textAreaL = inBar ? (left + lookup.sidePad + 10) : (left + 14)
    let textAreaR = closeRect.minX - 4
    let availW = max(40, textAreaR - textAreaL)
    let areaCx = (textAreaL + textAreaR) * 0.5

    let frame =
      (id == PhantomHint.glide && glideVisited >= 1)
      ? PhantomHint.glideBufferFrame(turn: turn, visited: glideVisited, rawT: rawT, isStatic: isStill)
      : PhantomHint.bufferFrame(
        id, turn: turn, rawT: rawT, isStatic: isStill,
        externalHandwriting: lookup.externalHandwritingAvailable)
    let tag = PhantomHint.shortLabelOf(id)
    let chip = PhantomHint.chipOf(id)
    let hasSpaceCue = id == PhantomHint.spaceAccept
    let isPlain = frame.plainText
    let boxH = pillH - 6
    var gap: CGFloat = 6
    let accentArgb = accentARGB(lookup: lookup)

    var tagSize: CGFloat = 10.8
    var chipSize: CGFloat = 11.0
    var boxSize: CGFloat = isPlain ? (tag.isEmpty ? 11.4 : 10.6) : (frame.isBuffer ? 11.8 : 11.0)
    var spaceIconW: CGFloat = hasSpaceCue ? 8.5 : 0
    var spaceIconGap: CGFloat = hasSpaceCue ? 3 : 0
    var boxPadX: CGFloat = isPlain ? 0 : 8.5
    let maxText = PhantomHint.maxBufferText(
      id, turn: turn, externalHandwriting: lookup.externalHandwritingAvailable, isStatic: isStill)

    var tagW: CGFloat =
      tag.isEmpty ? 0 : measureTextWidth(tag, size: tagSize, strong: false, lookup: lookup)
    var spaceWordW: CGFloat = 0
    var spaceChipW: CGFloat = 0
    if !chip.isEmpty {
      spaceWordW = measureTextWidth(chip, size: chipSize, strong: true, lookup: lookup)
      spaceChipW = spaceWordW + spaceIconW + spaceIconGap + 11
    }
    let boxStrong = !(frame.isBuffer || isPlain)
    let idealTextW = max(
      measureTextWidth(maxText, size: boxSize, strong: boxStrong, lookup: lookup),
      measureTextWidth(frame.text, size: boxSize, strong: boxStrong, lookup: lookup)
    )
    var desiredBoxW: CGFloat = isPlain ? idealTextW : max(46, idealTextW + boxPadX * 2)
    let totalDesired =
      (tagW > 0 ? tagW + gap : 0) + (spaceChipW > 0 ? spaceChipW + gap : 0) + desiredBoxW

    if totalDesired > availW && totalDesired > 1 {
      let s = max(0.74, availW / totalDesired)
      tagSize *= s
      chipSize *= s
      boxSize *= s
      gap *= s
      spaceIconW *= s
      spaceIconGap *= s
      boxPadX *= s
      tagW *= s
      spaceWordW *= s
      spaceChipW *= s
      desiredBoxW = isPlain ? (idealTextW * s) : max(40, idealTextW * s + boxPadX * 2)
    }

    let leadW = (tagW > 0 ? tagW + gap : 0) + (spaceChipW > 0 ? spaceChipW + gap : 0)
    let maxBoxW = max(36, availW - leadW)
    let boxW = min(maxBoxW, desiredBoxW)
    var x = areaCx - (leadW + boxW) * 0.5

    if !tag.isEmpty {
      drawCenteredText(
        tag, at: CGPoint(x: x + tagW * 0.5, y: cy), maxSize: tagSize, maxWidth: tagW + 1,
        maxHeight: pillH - 4, color: HintPalette.color(rawMutedArgb, alpha: 0.96 * env),
        strong: false, lookup: lookup)
      x += tagW + gap
    }

    var chipFingerPt: CGPoint?
    var chipFingerTapAt: Float = -1
    var chipFingerStartAt: Float = -1
    if !chip.isEmpty {
      let chipX = hasSpaceCue ? x : (x + boxW + gap)
      let tapAt: Float =
        hasSpaceCue
        ? 0.48
        : (id == PhantomHint.swapScript
          ? PhantomHint.swapTapAt
          : (id == PhantomHint.undoEdit ? PhantomHint.undoTapAt : PhantomHint.chipTappedAt))
      let appearAt: Float =
        id == PhantomHint.swapScript
        ? PhantomHint.swapGlideEnd
        : (id == PhantomHint.undoEdit
          ? PhantomHint.undoEraseEnd - 0.04
          : (id == PhantomHint.otherLetters ? PhantomHint.selectDragEnd - 0.06 : 0.22))
      let moveStartAt: Float =
        id == PhantomHint.swapScript
        ? PhantomHint.swapGlideEnd + 0.04
        : (id == PhantomHint.undoEdit
          ? PhantomHint.undoEraseEnd + 0.02
          : (id == PhantomHint.otherLetters ? PhantomHint.selectDragEnd : appearAt + 0.08))
      let pressed = !isStill && rawT >= tapAt && rawT < tapAt + 0.16
      let chipEnv = env * CGFloat((hasSpaceCue || isStill) ? 1 : Self.clamp01((rawT - appearAt) / 0.12))
      if chipEnv > 0.01 {
        let chipRect = CGRect(x: chipX, y: cy - boxH * 0.5, width: spaceChipW, height: boxH)
        let chipBgArgb =
          pressed
          ? KeyboardColors.mix(
            HintPalette.argb(of: lookup.palette.accentBg),
            HintPalette.argb(of: lookup.palette.ink), 0.18)
          : HintPalette.argb(of: lookup.palette.accentBg)
        drawRoundedRect(
          in: ctx, rect: chipRect, radius: 5.5,
          fill: HintPalette.color(chipBgArgb, alpha: 0.94 * chipEnv),
          stroke: nil, lineWidth: 0)
        let innerL = chipRect.midX - (spaceWordW + spaceIconGap + spaceIconW) * 0.5
        drawCenteredText(
          chip, at: CGPoint(x: innerL + spaceWordW * 0.5, y: cy),
          maxSize: chipSize, maxWidth: spaceWordW + 2, maxHeight: boxH - 2,
          color: lookup.palette.accentInk.withAlphaComponent(0.96 * chipEnv),
          strong: true, lookup: lookup)
        if hasSpaceCue {
          drawSpaceCueIcon(
            in: ctx,
            center: CGPoint(x: innerL + spaceWordW + spaceIconGap + spaceIconW * 0.5, y: cy),
            width: spaceIconW,
            color: lookup.palette.accentInk.withAlphaComponent(0.88 * env))
        } else if !isStill {
          chipFingerPt = CGPoint(x: chipRect.maxX - 6, y: chipRect.maxY - 3)
          chipFingerTapAt = tapAt
          chipFingerStartAt = moveStartAt
        }
      }
      if hasSpaceCue {
        x += spaceChipW + gap
      }
    }

    if isPlain {
      let plainInk = tag.isEmpty ? rawInkArgb : rawMutedArgb
      drawCenteredText(
        frame.text, at: CGPoint(x: x + boxW * 0.5, y: cy), maxSize: boxSize,
        maxWidth: max(24, boxW), maxHeight: pillH - 4,
        color: HintPalette.color(plainInk, alpha: 0.96 * env),
        strong: false, lookup: lookup)
      return
    }

    // Mini simulated input buffer (or rounded action chip).
    let boxRect = CGRect(x: x, y: cy - boxH * 0.5, width: boxW, height: boxH)
    let cr: CGFloat = frame.isBuffer ? 6 : 11
    let trayArgb = HintPalette.argb(of: lookup.palette.tray)
    let keyBgArgb = HintPalette.argb(of: lookup.palette.keyBg)
    let boxBgArgb: UInt32 =
      frame.isBuffer
      ? (dark ? KeyboardColors.mix(trayArgb, keyBgArgb, 0.65) : keyBgArgb)
      : KeyboardColors.mix(keyBgArgb, accentArgb, dark ? 0.24 : 0.12)
    drawRoundedRect(
      in: ctx, rect: boxRect, radius: cr,
      fill: HintPalette.color(boxBgArgb, alpha: 0.96 * env),
      stroke: HintPalette.color(accentArgb, alpha: (frame.isBuffer ? 0.52 : 0.42) * env),
      lineWidth: 0.95)

    var boxInkArgb = HintPalette.argb(of: lookup.palette.ink)
    if KeyboardColors.contrast(KeyboardColors.luminance(boxInkArgb), KeyboardColors.luminance(boxBgArgb)) < 3.5 {
      boxInkArgb = KeyboardColors.contrastInk(boxBgArgb)
    }
    let strongBox = !frame.isBuffer
    let innerMaxW = max(20, boxW - boxPadX * 2)
    let fitSz = fitTextSize(
      for: frame.text, maxSize: boxSize, maxWidth: innerMaxW, maxHeight: boxH - 4,
      strong: strongBox, lookup: lookup)
    let fullW: CGFloat =
      frame.text == " " ? 0 : measureTextWidth(frame.text, size: fitSz, strong: strongBox, lookup: lookup)
    let textL = boxRect.midX - fullW * 0.5
    let utf16Len = frame.text.utf16.count

    if frame.selStart >= 0 && frame.selEnd > frame.selStart && frame.selEnd <= utf16Len {
      let sL = textL + measureTextWidth(
        Self.utf16Prefix(frame.text, count: frame.selStart), size: fitSz, strong: strongBox, lookup: lookup)
      let sR = textL + measureTextWidth(
        Self.utf16Prefix(frame.text, count: frame.selEnd), size: fitSz, strong: strongBox, lookup: lookup)
      let closeBgArgb = HintPalette.argb(of: lookup.palette.pickerCloseBg)
      let selBase: UInt32 =
        frame.selDelete
        ? (dark ? KeyboardColors.mix(closeBgArgb, accentArgb, 0.45) : closeBgArgb)
        : accentArgb
      let selAlpha: CGFloat = (dark ? (frame.selDelete ? 0.58 : 0.44) : 0.28) * env
      let selRect = CGRect(
        x: sL - 1.5, y: boxRect.minY + 3.5, width: max(3, (sR - sL) + 3), height: max(1, boxH - 7))
      drawRoundedRect(
        in: ctx, rect: selRect, radius: 3,
        fill: HintPalette.color(selBase, alpha: selAlpha), stroke: nil, lineWidth: 0)
    }

    if frame.composeFrom >= 0 && fullW > 1 {
      let uy = boxRect.maxY - 4.2
      let fromX =
        textL
        + (frame.composeFrom == 0
          ? 0
          : measureTextWidth(
            Self.utf16Prefix(frame.text, count: frame.composeFrom), size: fitSz, strong: strongBox,
            lookup: lookup))
      ctx.saveGState()
      ctx.setFillColor(HintPalette.color(accentArgb, alpha: 0.55 * env).cgColor)
      ctx.fill(CGRect(x: fromX, y: uy, width: max(1, textL + fullW - fromX), height: 1.0))
      ctx.restoreGState()
    }

    if fullW > 0 {
      drawCenteredText(
        frame.text, at: CGPoint(x: boxRect.midX, y: cy), maxSize: fitSz,
        maxWidth: innerMaxW, maxHeight: boxH - 4,
        color: HintPalette.color(boxInkArgb, alpha: 0.96 * env),
        strong: strongBox, lookup: lookup)
    }

    if frame.caret >= 0 && frame.caret <= utf16Len {
      let blinkOn = isStill || rawT < 0.72 || (Int(rawT * 10) % 2 == 0)
      if blinkOn {
        let preW: CGFloat =
          (frame.text == " " || frame.caret == 0)
          ? 0
          : measureTextWidth(
            Self.utf16Prefix(frame.text, count: frame.caret), size: fitSz, strong: strongBox,
            lookup: lookup)
        let cxCaret = textL + preW
        let ch = boxH * 0.58
        ctx.saveGState()
        ctx.setFillColor(HintPalette.color(accentArgb, alpha: 0.95 * env).cgColor)
        ctx.fill(CGRect(x: cxCaret - 0.8, y: cy - ch * 0.5, width: 1.6, height: ch))
        ctx.restoreGState()
      }
    }

    if let target = chipFingerPt, rawT >= chipFingerStartAt && rawT < chipFingerTapAt + 0.22 {
      let origin = fingerFrom ?? CGPoint(x: target.x, y: target.y + 28)
      let moveSpan = max(0.08, chipFingerTapAt - chipFingerStartAt)
      let u = Self.clamp01((rawT - chipFingerStartAt) / moveSpan)
      let ease = CGFloat(u * u * (3 - 2 * u))
      let fx = origin.x + (target.x - origin.x) * ease
      let fy = origin.y + (target.y - origin.y) * ease
      if rawT >= chipFingerTapAt && rawT < chipFingerTapAt + 0.20 {
        drawTapRipple(
          in: ctx, center: target, phase: (rawT - chipFingerTapAt) / 0.20,
          env: env, lookup: lookup)
      }
      let fade: Float =
        rawT < chipFingerTapAt + 0.14
        ? 1 : Self.clamp01(((chipFingerTapAt + 0.22) - rawT) / 0.08)
      let fEnv = env * CGFloat(fade)
      drawFinger(in: ctx, at: CGPoint(x: fx, y: fy), env: fEnv, lookup: lookup)
    }
  }

  private func captionWidth(id: Int, lookup: HintLayoutLookup) -> CGFloat {
    let gap: CGFloat = 6
    var total: CGFloat = 0
    let tag = PhantomHint.shortLabelOf(id)
    if !tag.isEmpty {
      total += measureTextWidth(tag, size: 10.8, strong: false, lookup: lookup) + gap
    }
    let chip = PhantomHint.chipOf(id)
    if !chip.isEmpty {
      total +=
        measureTextWidth(chip, size: 11.0, strong: true, lookup: lookup)
        + (id == PhantomHint.spaceAccept ? 11.5 : 0) + 11 + gap
    }
    let isPlain = isStill && (id == PhantomHint.backspaceSwipe || id == PhantomHint.spaceAccept)
    let isChip =
      id == PhantomHint.settings
      || (id == PhantomHint.handwrite && lookup.externalHandwritingAvailable)
    let sz: CGFloat = isPlain ? (tag.isEmpty ? 11.4 : 10.6) : (isChip ? 11.0 : 11.8)
    let maxW = measureTextWidth(
      PhantomHint.maxBufferText(
        id, turn: turn, externalHandwriting: lookup.externalHandwritingAvailable, isStatic: isStill),
      size: sz, strong: isChip, lookup: lookup)
    return total + (isPlain ? maxW : max(46, maxW + 17))
  }

  // MARK: - Primitives

  private func accentARGB(lookup: HintLayoutLookup) -> UInt32 {
    let accent = HintPalette.argb(of: lookup.palette.accentBg)
    let useBg = lookup.keycap == KeyGeometry.capNone || lookup.keyOpacity < 50
    let surface = HintPalette.argb(of: useBg ? lookup.bgEffectiveColor : lookup.palette.keyBg)
    let c = KeyboardColors.contrast(
      KeyboardColors.luminance(accent), KeyboardColors.luminance(surface))
    if c >= 1.8 { return accent }
    let fallback = HintPalette.argb(of: useBg ? lookup.bgEffectiveInk : lookup.palette.ink)
    let cf = KeyboardColors.contrast(
      KeyboardColors.luminance(fallback), KeyboardColors.luminance(surface))
    return cf > c ? fallback : accent
  }

  private func accentUIColor(lookup: HintLayoutLookup, alpha: CGFloat) -> UIColor {
    HintPalette.color(accentARGB(lookup: lookup), alpha: alpha)
  }

  private func drawHalo(
    in ctx: CGContext, rect: CGRect, alpha: CGFloat, lookup: HintLayoutLookup
  ) {
    guard alpha > 0.01 else { return }
    let pad: CGFloat = 2
    let expanded = rect.insetBy(dx: -pad, dy: -pad)
    let rad = lookup.keycap == KeyGeometry.capCircle ? rect.height * 0.5 : (lookup.keyRadius + pad)
    drawRoundedRect(
      in: ctx, rect: expanded, radius: rad,
      fill: accentUIColor(lookup: lookup, alpha: min(0.36, alpha * 1.45)),
      stroke: nil, lineWidth: 0)
  }

  private func drawFinger(
    in ctx: CGContext, at pt: CGPoint, env: CGFloat, lookup: HintLayoutLookup
  ) {
    guard env > 0.01 else { return }
    let accentArgb = accentARGB(lookup: lookup)
    drawCircle(
      in: ctx, center: pt, radius: 11.5,
      fill: HintPalette.color(accentArgb, alpha: 0.30 * env), stroke: nil, lineWidth: 0)
    let ringArgb: UInt32 = lookup.isDarkMode ? 0xFFF8FAFC : 0xFFFFFFFF
    drawCircle(
      in: ctx, center: pt, radius: 7.2,
      fill: HintPalette.color(ringArgb, alpha: 0.94 * env), stroke: nil, lineWidth: 0)
    drawCircle(
      in: ctx, center: pt, radius: 4.8,
      fill: HintPalette.color(accentArgb, alpha: 0.96 * env), stroke: nil, lineWidth: 0)
  }

  private func drawTapRipple(
    in ctx: CGContext, center: CGPoint, phase: Float, env: CGFloat, lookup: HintLayoutLookup
  ) {
    guard env > 0.01, phase > 0, phase < 1 else { return }
    let p = Self.clamp01(phase)
    let r = 6.5 + 13.5 * CGFloat(p)
    let a = CGFloat((1 - p) * (1 - p) * 0.80) * env
    drawCircle(
      in: ctx, center: center, radius: r, fill: nil,
      stroke: accentUIColor(lookup: lookup, alpha: a), lineWidth: 2.0)
  }

  private func drawHoldRing(
    in ctx: CGContext, rect: CGRect, phase: Float, env: CGFloat, lookup: HintLayoutLookup
  ) {
    let p = Self.clamp01(phase)
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let r = 7 + 13 * CGFloat(p)
    let a = CGFloat((1 - p * 0.55) * 0.72) * env
    drawCircle(
      in: ctx, center: center, radius: r, fill: nil,
      stroke: accentUIColor(lookup: lookup, alpha: a), lineWidth: 2.0)
    drawFinger(in: ctx, at: center, env: env, lookup: lookup)
  }

  private func drawClose(in ctx: CGContext, rect: CGRect, color: UIColor) {
    let cx = rect.midX
    let cy = rect.midY
    let r = min(4.0, min(rect.width, rect.height) * 0.20)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.45)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: cx - r, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx + r, y: cy + r))
    ctx.move(to: CGPoint(x: cx + r, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx - r, y: cy + r))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawSpaceCueIcon(
    in ctx: CGContext, center: CGPoint, width w: CGFloat, color: UIColor
  ) {
    let hw = w * 0.5
    let h = max(2.4, w * 0.34)
    let yTop = center.y - h * 0.15
    let yBot = center.y + h * 0.85
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.25)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: center.x - hw, y: yTop))
    ctx.addLine(to: CGPoint(x: center.x - hw, y: yBot))
    ctx.addLine(to: CGPoint(x: center.x + hw, y: yBot))
    ctx.addLine(to: CGPoint(x: center.x + hw, y: yTop))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawTrail(
    in ctx: CGContext, points: [CGPoint], headT: CGFloat, env: CGFloat, lookup: HintLayoutLookup
  ) {
    guard points.count >= 2, env > 0.01, headT > 0.01 else { return }
    var cum = [CGFloat](repeating: 0, count: points.count)
    for i in 1..<points.count {
      cum[i] = cum[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
    }
    let total = cum[points.count - 1]
    guard total > 1 else { return }
    let headDist = total * min(1, headT)
    let tailDist: CGFloat = isStill ? 0 : max(0, headDist - max(total * 0.58, 95))
    guard headDist > tailDist + 0.5 else { return }

    let midDist = tailDist + (headDist - tailDist) * 0.55
    let accentArgb = accentARGB(lookup: lookup)
    let tail = buildCutPath(points: points, cum: cum, startD: tailDist, endD: headDist)
    strokeTrailPath(
      in: ctx, path: tail.path,
      color: HintPalette.color(accentArgb, alpha: (96.0 / 255.0) * env), lineWidth: 4.4)
    let front = buildCutPath(points: points, cum: cum, startD: midDist, endD: headDist)
    strokeTrailPath(
      in: ctx, path: front.path,
      color: HintPalette.color(accentArgb, alpha: (108.0 / 255.0) * env), lineWidth: 5.6)
    drawFinger(in: ctx, at: front.end, env: env, lookup: lookup)
  }

  private func drawInk(
    in ctx: CGContext,
    xyPairs: [CGFloat],
    box: CGRect,
    headT: CGFloat,
    env: CGFloat,
    showTipDot: Bool,
    lookup: HintLayoutLookup
  ) {
    let count = xyPairs.count / 2
    guard count >= 2, env > 0.01, headT > 0.01 else { return }
    var pts: [CGPoint] = []
    pts.reserveCapacity(count)
    var cum = [CGFloat](repeating: 0, count: count)
    for i in 0..<count {
      let pt = CGPoint(x: box.minX + xyPairs[i * 2] * box.width, y: box.minY + xyPairs[i * 2 + 1] * box.height)
      pts.append(pt)
      if i > 0 {
        cum[i] = cum[i - 1] + hypot(pt.x - pts[i - 1].x, pt.y - pts[i - 1].y)
      }
    }
    let total = cum[count - 1]
    guard total > 1 else { return }
    let headDist = total * min(1, headT)
    let cut = buildCutPath(points: pts, cum: cum, startD: 0, endD: headDist)
    strokeTrailPath(
      in: ctx, path: cut.path,
      color: accentUIColor(lookup: lookup, alpha: (215.0 / 255.0) * env), lineWidth: 4.0)
    if showTipDot {
      drawFinger(in: ctx, at: cut.end, env: env, lookup: lookup)
    }
  }

  private func buildCutPath(
    points: [CGPoint], cum: [CGFloat], startD: CGFloat, endD: CGFloat
  ) -> (path: CGPath, end: CGPoint) {
    let path = CGMutablePath()
    let startPt = Self.pointAt(points: points, cum: cum, dist: startD)
    path.move(to: startPt)
    if points.count > 2 {
      for i in 1..<(points.count - 1) where cum[i] > startD && cum[i] < endD {
        path.addLine(to: points[i])
      }
    }
    let endPt = Self.pointAt(points: points, cum: cum, dist: endD)
    path.addLine(to: endPt)
    return (path, endPt)
  }

  private static func pointAt(points: [CGPoint], cum: [CGFloat], dist: CGFloat) -> CGPoint {
    var seg = 1
    while seg < points.count - 1 && cum[seg] < dist {
      seg += 1
    }
    let segLen = max(0.001, cum[seg] - cum[seg - 1])
    let f = max(0, min(1, (dist - cum[seg - 1]) / segLen))
    return CGPoint(
      x: points[seg - 1].x + (points[seg].x - points[seg - 1].x) * f,
      y: points[seg - 1].y + (points[seg].y - points[seg - 1].y) * f
    )
  }

  private func strokeTrailPath(
    in ctx: CGContext, path: CGPath, color: UIColor, lineWidth: CGFloat
  ) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
  }

  private func drawRoundedRect(
    in ctx: CGContext,
    rect: CGRect,
    radius: CGFloat,
    fill: UIColor?,
    stroke: UIColor?,
    lineWidth: CGFloat
  ) {
    guard rect.width > 0, rect.height > 0 else { return }
    let r = max(0, min(radius, min(rect.width, rect.height) * 0.5))
    let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    ctx.saveGState()
    if let fill {
      ctx.addPath(path)
      ctx.setFillColor(fill.cgColor)
      ctx.fillPath()
    }
    if let stroke, lineWidth > 0 {
      ctx.addPath(path)
      ctx.setStrokeColor(stroke.cgColor)
      ctx.setLineWidth(lineWidth)
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  private func drawCircle(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    fill: UIColor?,
    stroke: UIColor?,
    lineWidth: CGFloat
  ) {
    guard radius > 0 else { return }
    let rect = CGRect(
      x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    ctx.saveGState()
    if let fill {
      ctx.setFillColor(fill.cgColor)
      ctx.fillEllipse(in: rect)
    }
    if let stroke, lineWidth > 0 {
      ctx.setStrokeColor(stroke.cgColor)
      ctx.setLineWidth(lineWidth)
      ctx.strokeEllipse(in: rect)
    }
    ctx.restoreGState()
  }

  // MARK: - Mixed-Script Text Helpers

  private enum RunKind {
    case latin, malayalam, symbol
  }

  private static func kindOfScalar(_ sc: Unicode.Scalar) -> RunKind {
    let v = sc.value
    if (v >= 0x0D00 && v <= 0x0D7F) || v == 0x200C || v == 0x200D {
      return .malayalam
    }
    if v >= 0x1F000
      || (v >= 0x2190 && v <= 0x27BF)
      || (v >= 0x25A0 && v <= 0x25FF)
      || v == 0xFE0F
    {
      return .symbol
    }
    return .latin
  }

  private func attributedString(
    _ text: String, size: CGFloat, color: UIColor, strong: Bool, lookup: HintLayoutLookup
  ) -> NSAttributedString {
    let latinAttrs: [NSAttributedString.Key: Any] = [
      .font: lookup.labelFont(size, strong),
      .foregroundColor: color,
    ]
    var mlAttrs: [NSAttributedString.Key: Any] = [
      .font: lookup.mlFont(size * 1.08, strong),
      .foregroundColor: color,
    ]
    if lookup.mlNeedsFakeBold(strong) {
      mlAttrs[.strokeColor] = color
      mlAttrs[.strokeWidth] = -3.0
    }
    let symAttrs: [NSAttributedString.Key: Any] = [
      .font: UIFont.systemFont(ofSize: size, weight: strong ? .semibold : .regular),
      .foregroundColor: color,
    ]

    let out = NSMutableAttributedString(string: text, attributes: latinAttrs)
    let scalars = Array(text.unicodeScalars)
    var i = 0
    var utf16Pos = 0
    while i < scalars.count {
      let startUtf16 = utf16Pos
      let runKind = Self.kindOfScalar(scalars[i])
      while i < scalars.count {
        let sc = scalars[i]
        let k = Self.kindOfScalar(sc)
        if sc.value != 0x0020 && k != runKind {
          break
        }
        utf16Pos += sc.utf16.count
        i += 1
      }
      if runKind != .latin {
        let range = NSRange(location: startUtf16, length: utf16Pos - startUtf16)
        out.setAttributes(runKind == .malayalam ? mlAttrs : symAttrs, range: range)
      }
    }
    return out
  }

  private func measureTextWidth(
    _ text: String, size: CGFloat, strong: Bool, lookup: HintLayoutLookup
  ) -> CGFloat {
    if text.isEmpty { return 0 }
    let attr = attributedString(text, size: size, color: .black, strong: strong, lookup: lookup)
    return ceil(attr.size().width)
  }

  private func fitTextSize(
    for text: String,
    maxSize: CGFloat,
    maxWidth: CGFloat,
    maxHeight: CGFloat,
    strong: Bool,
    lookup: HintLayoutLookup
  ) -> CGFloat {
    if text.isEmpty { return maxSize }
    var sz = maxSize
    let minSz: CGFloat = 7.0
    for _ in 0..<4 {
      let measured = attributedString(text, size: sz, color: .black, strong: strong, lookup: lookup)
        .size()
      let okW = measured.width <= maxWidth + 0.5
      let okH = measured.height <= maxHeight + 0.5
      if okW && okH { break }
      let rw = measured.width > 0 ? (maxWidth / measured.width) : 1
      let rh = measured.height > 0 ? (maxHeight / measured.height) : 1
      let next = max(minSz, sz * min(rw, rh) * 0.96)
      if abs(next - sz) < 0.2 { break }
      sz = next
    }
    return sz
  }

  private func drawCenteredText(
    _ text: String,
    at center: CGPoint,
    maxSize: CGFloat,
    maxWidth: CGFloat,
    maxHeight: CGFloat,
    color: UIColor,
    strong: Bool,
    lookup: HintLayoutLookup
  ) {
    guard !text.isEmpty else { return }
    let sz = fitTextSize(
      for: text, maxSize: maxSize, maxWidth: maxWidth, maxHeight: maxHeight,
      strong: strong, lookup: lookup)
    let attr = attributedString(text, size: sz, color: color, strong: strong, lookup: lookup)
    let measured = attr.size()
    let rect = CGRect(
      x: center.x - measured.width * 0.5,
      y: center.y - measured.height * 0.5,
      width: measured.width,
      height: measured.height
    )
    attr.draw(in: rect)
  }

  private static func utf16Prefix(_ s: String, count: Int) -> String {
    guard count > 0 else { return "" }
    let u16 = s.utf16
    if count >= u16.count { return s }
    let idx = u16.index(u16.startIndex, offsetBy: count)
    if let valid = idx.samePosition(in: s) {
      return String(s[..<valid])
    }
    // Snap backward if an index falls inside a surrogate pair.
    let prev = u16.index(before: idx)
    if let valid = prev.samePosition(in: s) {
      return String(s[..<valid])
    }
    return ""
  }

  private static func clamp01(_ v: Float) -> Float {
    max(0, min(1, v))
  }
}
