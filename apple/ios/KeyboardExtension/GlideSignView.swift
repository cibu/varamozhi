import UIKit

/// Floating pill showing the letters of a glide as it is drawn, or the capital of a flicked key.
///
/// The pill sizes its width to its letters (from a compact square badge for a single flicked
/// capital up to the keyboard width for long glides), scales cleanly with the active Latin font's
/// optical and user size multipliers (`latinUserFontScale`), fades smoothly after finger lift, and
/// supports direct on-screen dragging with top-edge magnetic snap while positioning on the Glide
/// settings tab.
///
/// Built strictly on `UIKit` + `Shared/KeyboardColors.swift` using extension-safe APIs only
/// (`APPLICATION_EXTENSION_API_ONLY = YES`). Port of Android `v1.65.13` `GlideSignView.java`.
final class GlideSignView: UIView {
  /// How long the pill stays whole after the finger lifts, and how long it takes to fade away.
  static let holdSeconds: TimeInterval = 0.22
  static let fadeSeconds: TimeInterval = 0.36
  static let padFraction: CGFloat = 0.28
  static let textFraction: CGFloat = 0.54
  static let cornerRadiusFraction: CGFloat = 0.30
  /// Vertical distance (in points) within which a dragged pill snaps flush to the top of the keys.
  static let snapDistancePt: CGFloat = 16.0

  /// Stage bounds in the superview coordinate space used while dragging the pill into place.
  struct DragStage: Equatable {
    var containerBounds: CGRect
    /// Y coordinate in the superview where the key rows begin; the pill's top edge snaps flush here.
    var keysTop: CGFloat
    var edgeInset: CGFloat
    var topMin: CGFloat
    var bottomMin: CGFloat
    var snapDistance: CGFloat = GlideSignView.snapDistancePt
  }

  private(set) var letters: String = ""
  /// True from the moment the pill is told to fade until it is hidden or shown again.
  private(set) var isFading: Bool = false
  /// True while the pill can be seen, whole or fading.
  var isShowing: Bool { !isHidden }

  /// Diagnostic state matching Android `GlideSignView` tests.
  private(set) var lastDrawnText: String = ""
  private(set) var lastDrawnFit: Bool = true

  /// Enables direct dragging on the pill itself (used only on the Glide settings tab; normal
  /// typing keeps `isDraggable = false` so touches pass straight through to keys underneath).
  var isDraggable: Bool = false {
    didSet {
      isUserInteractionEnabled = isDraggable
      if !isDraggable {
        isDragging = false
        wasSnapped = false
      }
    }
  }

  /// Provides the current superview stage bounds for direct touch dragging.
  var dragStageProvider: (() -> DragStage)?
  /// Fired continuously while dragging (`isFinal == false`) and once on lift/cancel (`isFinal == true`)
  /// with normalized coordinates in `0...LookConfigCodec.glidePosMax` (`0...1000`).
  var onPlaced: ((_ normX: Int, _ normY: Int, _ isFinal: Bool) -> Void)?
  /// Fired once each time the dragged pill locks flush onto `keysTop`.
  var onSnapHaptic: (() -> Void)?
  /// Called once the pill finishes fading away completely.
  var onGone: (() -> Void)?

  private var barColor: UIColor = .darkGray
  private var inkColor: UIColor = .white
  private var borderColor: UIColor?
  private var shadowColor: UIColor?
  private var baseFont: UIFont = .systemFont(ofSize: 18, weight: .bold)
  private var opticalFontScale: CGFloat = 1.0
  private var latinUserFontScale: CGFloat = 1.0
  private var roundEnds: Bool = false
  /// How solid the pill is before any fading: 1, or less so underlying settings controls stay legible.
  private var strength: CGFloat = 1.0
  private var fadeRun: Int = 0

  // Direct drag tracking state.
  private var isDragging: Bool = false
  private var grabOffset: CGPoint = .zero
  private var wasSnapped: Bool = false
  private var lastNormX: Int = 500
  private var lastNormY: Int = 500

  override init(frame: CGRect) {
    super.init(frame: frame)
    setUp()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setUp()
  }

  private func setUp() {
    isUserInteractionEnabled = false
    isOpaque = false
    backgroundColor = .clear
    contentMode = .redraw
    isHidden = true
  }

  /// Applies explicit theme colors, strong Latin font, optical/user scales, and pill geometry.
  func setLook(
    background: UIColor,
    ink: UIColor,
    font: UIFont,
    fontScale: CGFloat = 1.0,
    latinUserFontScale: CGFloat = 1.0,
    roundEnds: Bool = false,
    borderColor: UIColor? = nil,
    shadowColor: UIColor? = nil
  ) {
    barColor = background
    inkColor = ink
    baseFont = font
    opticalFontScale = fontScale > 0 ? fontScale : 1.0
    self.latinUserFontScale = latinUserFontScale > 0 ? latinUserFontScale : 1.0
    self.roundEnds = roundEnds
    self.borderColor = borderColor
    self.shadowColor = shadowColor
    setNeedsDisplay()
  }

  /// Convenience styling helper reading theme colors, pill shape, and `latinUserFontScale`
  /// directly from `Shared/KeyboardColors.swift` (`KeyboardPalette` + `LookConfigCodec.Fields`).
  func setLook(
    palette: KeyboardPalette,
    font: UIFont,
    fields: LookConfigCodec.Fields,
    strong: Bool = true
  ) {
    let bg = Self.uiColor(palette.actionBg)
    let fg = Self.uiColor(palette.actionInk)
    let needsOutline = fields.keyOpacity < 100 || fields.keycap == KeyGeometry.capNone
    let border = needsOutline ? Self.uiColor(palette.actionInk, alpha: 0.24) : nil
    let shadow =
      fields.shadowDepth != ShadowDepth.off.rawValue
      ? Self.uiColor(palette.keyShadow, alpha: 0.34)
      : nil
    setLook(
      background: bg,
      ink: fg,
      font: font,
      fontScale: CGFloat(fields.latinOpticalFontScale(strong: strong)),
      latinUserFontScale: CGFloat(fields.latinUserFontScale),
      roundEnds: fields.keycap == KeyGeometry.capCircle,
      borderColor: border,
      shadowColor: shadow
    )
  }

  /// Width that holds `text` comfortably at pill height `h`: at least a square badge (`h`) for a
  /// single character, widening smoothly with the text up to `maxWidth`.
  static func measureWidth(
    for text: String,
    height h: CGFloat,
    maxWidth: CGFloat,
    font: UIFont,
    fontScale: CGFloat = 1.0,
    latinUserFontScale: CGFloat = 1.0
  ) -> CGFloat {
    let hh = max(1, round(h))
    let pad = hh * padFraction
    let textW: CGFloat
    if text.isEmpty {
      textW = 0
    } else {
      let sz = targetFontSize(
        height: hh, fontScale: fontScale, latinUserFontScale: latinUserFontScale)
      let f = font.withSize(sz)
      textW = (text as NSString).size(withAttributes: [.font: f]).width
    }
    // Extra 4 pt breathing room absorbs rounding between frame width and glyph advances.
    let want = ceil(max(hh, textW + 2 * pad + 4))
    return max(1, min(maxWidth, want))
  }

  /// Width that fits this pill's current letters at height `h`, capped at `maxWidth`.
  func preferredWidth(forHeight h: CGFloat, maxWidth: CGFloat) -> CGFloat {
    Self.measureWidth(
      for: letters,
      height: h,
      maxWidth: maxWidth,
      font: baseFont,
      fontScale: opticalFontScale,
      latinUserFontScale: latinUserFontScale
    )
  }

  /// Makes the pill translucent (`value` below 1) or solid (1). A pill that is already fading
  /// keeps the strength it had when the fade began.
  func setStrength(_ value: CGFloat) {
    if isFading { return }
    strength = max(0.1, min(1.0, value))
    alpha = strength
  }

  /// Shows `value` immediately at full configured strength, cancelling any in-flight fade.
  func show(_ value: String) {
    letters = value
    stopFade()
    alpha = strength
    isHidden = false
    setNeedsDisplay()
  }

  /// Keeps the pill visible for `holdSeconds` and then fades it smoothly to transparent.
  func fadeAway(holdSeconds: TimeInterval = GlideSignView.holdSeconds) {
    if isHidden || isFading { return }
    isFading = true
    fadeRun += 1
    let run = fadeRun
    UIView.animate(
      withDuration: GlideSignView.fadeSeconds,
      delay: max(0, holdSeconds),
      options: [.curveLinear, .allowUserInteraction],
      animations: { [weak self] in
        self?.alpha = 0
      },
      completion: { [weak self] _ in
        // A pill shown again while fading started a new run and stays on screen.
        guard let self, self.isFading, self.fadeRun == run else { return }
        self.isFading = false
        self.isHidden = true
        self.onGone?()
      }
    )
  }

  /// Cancels any active fade animation without hiding the view.
  func cancel() {
    stopFade()
  }

  /// Hides the pill immediately without a fade animation.
  func removeNow() {
    stopFade()
    isHidden = true
  }

  private func stopFade() {
    fadeRun += 1
    isFading = false
    layer.removeAllAnimations()
  }

  // MARK: - Smooth Drag Placement & Top-Edge Snap

  /// Moves the pill toward `rawCenter` (in superview coordinates), snapping its top edge flush
  /// to `stage.keysTop` whenever within `stage.snapDistance`, and notifies `onPlaced`.
  func dragTo(centerInSuperview rawCenter: CGPoint, stage: DragStage, isFinal: Bool) {
    let stageW = stage.containerBounds.width
    let stageH = stage.containerBounds.height
    guard stageW > 0, stageH > 0 else { return }

    let w = max(1, bounds.width)
    let h = max(1, bounds.height)
    let targetSnapCy = stage.keysTop + h * 0.5
    let nowSnapped = abs(rawCenter.y - targetSnapCy) <= stage.snapDistance
    let snappedCy = CGFloat(
      KeyboardColors.snapGlideCenterY(
        centerY: Float(rawCenter.y),
        signHeight: Float(h),
        keysTop: Float(stage.keysTop),
        snapPx: Float(stage.snapDistance)
      )
    )
    if nowSnapped && !wasSnapped {
      onSnapHaptic?()
    }
    wasSnapped = nowSnapped

    let minX = stage.containerBounds.minX + stage.edgeInset
    let maxX = max(minX, stage.containerBounds.maxX - stage.edgeInset - w)
    let minY = stage.containerBounds.minY + stage.topMin
    let maxY = max(minY, stage.containerBounds.maxY - stage.bottomMin - h)
    let clampedLeft = max(minX, min(maxX, rawCenter.x - w * 0.5))
    let clampedTop = max(minY, min(maxY, snappedCy - h * 0.5))
    frame.origin = CGPoint(x: clampedLeft, y: clampedTop)

    let tx = max(0, min(1, (rawCenter.x - stage.containerBounds.minX) / stageW))
    let ty = max(0, min(1, (snappedCy - stage.containerBounds.minY) / stageH))
    let gx = Int(round(tx * CGFloat(LookConfigCodec.glidePosMax)))
    let gy = Int(round(ty * CGFloat(LookConfigCodec.glidePosMax)))
    let changed = gx != lastNormX || gy != lastNormY
    lastNormX = gx
    lastNormY = gy
    if changed || isFinal {
      onPlaced?(gx, gy, isFinal)
    }
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isDraggable, let touch = touches.first, let parent = superview else {
      super.touchesBegan(touches, with: event)
      return
    }
    let pt = touch.location(in: parent)
    isDragging = true
    wasSnapped = false
    grabOffset = CGPoint(x: frame.midX - pt.x, y: frame.midY - pt.y)
    if let stage = dragStageProvider?(), stage.containerBounds.width > 0,
      stage.containerBounds.height > 0
    {
      let tx = max(0, min(1, (frame.midX - stage.containerBounds.minX) / stage.containerBounds.width))
      let ty = max(
        0, min(1, (frame.midY - stage.containerBounds.minY) / stage.containerBounds.height))
      lastNormX = Int(round(tx * CGFloat(LookConfigCodec.glidePosMax)))
      lastNormY = Int(round(ty * CGFloat(LookConfigCodec.glidePosMax)))
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isDragging, let touch = touches.first, let parent = superview,
      let stage = dragStageProvider?()
    else {
      super.touchesMoved(touches, with: event)
      return
    }
    let pt = touch.location(in: parent)
    let rawCenter = CGPoint(x: pt.x + grabOffset.x, y: pt.y + grabOffset.y)
    dragTo(centerInSuperview: rawCenter, stage: stage, isFinal: false)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isDragging else {
      super.touchesEnded(touches, with: event)
      return
    }
    isDragging = false
    wasSnapped = false
    onPlaced?(lastNormX, lastNormY, true)
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isDragging else {
      super.touchesCancelled(touches, with: event)
      return
    }
    isDragging = false
    wasSnapped = false
    onPlaced?(lastNormX, lastNormY, true)
  }

  // MARK: - Drawing

  override func draw(_ rect: CGRect) {
    let w = bounds.width
    let h = bounds.height
    guard w > 0, h > 0 else { return }

    let shadowH: CGFloat = (shadowColor != nil && strength > 0.7) ? 1.5 : 0
    let pillRect = CGRect(x: 0, y: 0, width: w, height: max(1, h - shadowH))
    let ph = pillRect.height
    let radius = min(ph * 0.5, roundEnds ? ph * 0.5 : ph * Self.cornerRadiusFraction)

    if let shadowColor, shadowH > 0 {
      shadowColor.setFill()
      UIBezierPath(
        roundedRect: CGRect(x: 0, y: shadowH, width: w, height: ph),
        cornerRadius: radius
      ).fill()
    }

    barColor.setFill()
    let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: radius)
    pillPath.fill()

    if let borderColor {
      borderColor.setStroke()
      let strokeRect = pillRect.insetBy(dx: 0.5, dy: 0.5)
      let strokePath = UIBezierPath(
        roundedRect: strokeRect, cornerRadius: max(0, radius - 0.5))
      strokePath.lineWidth = 1.0
      strokePath.stroke()
    }

    guard !letters.isEmpty else {
      lastDrawnText = ""
      lastDrawnFit = true
      return
    }

    // Shrink smoothly whenever glided letters exceed the pill's horizontal or vertical box;
    // never clip with an ellipsis.
    let pad = min(ph * Self.padFraction, w * 0.28)
    let maxW = max(1, w - 2 * pad)
    let maxH = max(8, ph * 0.90)
    var size = Self.targetFontSize(
      height: ph, fontScale: opticalFontScale, latinUserFontScale: latinUserFontScale)
    let minSize = max(6, ph * 0.16)

    func attrs(_ sz: CGFloat) -> [NSAttributedString.Key: Any] {
      [.font: baseFont.withSize(sz), .foregroundColor: inkColor]
    }

    var a = attrs(size)
    var sz = (letters as NSString).size(withAttributes: a)
    var step = 0
    while step < 6 && size > minSize && ((sz.width > maxW && sz.width > 0) || (sz.height > maxH && sz.height > 0)) {
      let sx = sz.width > maxW ? (maxW / sz.width) : 1.0
      let sy = sz.height > maxH ? (maxH / sz.height) : 1.0
      size = max(minSize, size * min(sx, sy) * 0.98)
      a = attrs(size)
      sz = (letters as NSString).size(withAttributes: a)
      step += 1
    }

    lastDrawnText = letters
    lastDrawnFit = sz.width <= maxW + 0.5
    let drawRect = CGRect(
      x: (w - sz.width) * 0.5,
      y: pillRect.minY + (ph - sz.height) * 0.5,
      width: sz.width,
      height: sz.height
    )
    (letters as NSString).draw(in: drawRect, withAttributes: a)
  }

  private static func targetFontSize(
    height h: CGFloat, fontScale: CGFloat, latinUserFontScale: CGFloat
  ) -> CGFloat {
    let opt = fontScale > 0 ? fontScale : 1.0
    let usr = latinUserFontScale > 0 ? latinUserFontScale : 1.0
    // Cap initial size to 78% of pill height so high latinUserFontScale (up to 250%) scales
    // smoothly without overflowing vertically, while horizontal shrink-to-fit protects long glides.
    return min(h * 0.78, h * textFraction * opt * usr)
  }

  private static func uiColor(_ argb: UInt32, alpha: CGFloat = 1.0) -> UIColor {
    UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255.0,
      green: CGFloat((argb >> 8) & 0xFF) / 255.0,
      blue: CGFloat(argb & 0xFF) / 255.0,
      alpha: alpha
    )
  }
}
