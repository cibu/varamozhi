import UIKit

/// The letters of a glide as it is drawn, or the capital of a flicked key: light text on a dark
/// rounded bar. The bar sizes its width to its letters, from a compact badge for a single flicked
/// capital up to the keyboard width for long glides. When the finger lifts the bar fades away
/// rather than vanishing.
///
/// An iPhone keyboard may draw only on itself, so the bar is a view inside the keyboard, placed
/// where the owner put it. It never takes a touch: the keys under it stay in reach.
final class GlideSignView: UIView {
  /// How long the bar stays whole after the finger lifts, and how long it then takes to go.
  static let holdSeconds: TimeInterval = 0.22
  static let fadeSeconds: TimeInterval = 0.36

  private var letters = ""
  private var barColor = UIColor.darkGray
  private var inkColor = UIColor.white
  private var look = KeyboardSettings()
  /// Text size and side padding for a bar of the usual height, and that height.
  private var baseTextSize: CGFloat = 26
  private var basePad: CGFloat = 12.6
  private var baseHeight: CGFloat = 42
  private var roundEnds = false
  /// How solid the bar is before any fading: 1, or less to let what is under it show.
  private var strength: CGFloat = 1
  private var fadeRun = 0

  /// True from the moment the bar is told to go until it is gone or shown again.
  private(set) var isFading = false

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

  /// True while the bar can be seen, whole or fading.
  var isShowing: Bool {
    !isHidden
  }

  /// Colors, font and shape: the keyboard's action colors, its strong Latin font, and ends as
  /// round as its keycaps. `baseHeight` is the height of the bar at 100 percent; the text and
  /// the padding grow and shrink with the bar from the sizes they have at that height.
  func setLook(
    background: UIColor, ink: UIColor, settings: KeyboardSettings, baseHeight: CGFloat
  ) {
    barColor = background
    inkColor = ink
    look = settings
    roundEnds = settings.keycap == .circle
    self.baseHeight = max(1, baseHeight)
    baseTextSize = min(26, self.baseHeight * 0.62)
    basePad = min(14, self.baseHeight * 0.30)
    setNeedsDisplay()
  }

  /// Width that holds `text` comfortably at bar height `h`: at least a square badge (`h`) for a
  /// single character, widening with the text up to `maxWidth`.
  static func preferredWidth(
    for text: String, height h: CGFloat, baseHeight: CGFloat,
    settings: KeyboardSettings, maxWidth: CGFloat
  ) -> CGFloat {
    let safeBase = max(1, baseHeight)
    let scale = h / safeBase
    let textSize = min(26, safeBase * 0.62) * scale
    let pad = min(14, safeBase * 0.30) * scale
    let textW: CGFloat
    if text.isEmpty {
      textW = 0
    } else {
      let font = settings.latinUIFont(size: textSize, strong: true)
      textW = (text as NSString).size(withAttributes: [.font: font]).width
    }
    let want = ceil(max(h, textW + 2 * pad))
    return max(1, min(maxWidth, want))
  }

  /// Width that fits this bar's current letters at height `h`, capped at `maxWidth`.
  func preferredWidth(forHeight h: CGFloat, maxWidth: CGFloat) -> CGFloat {
    Self.preferredWidth(
      for: letters, height: h, baseHeight: baseHeight, settings: look, maxWidth: maxWidth)
  }

  /// Makes the bar see-through (`value` below 1) or solid (1). The settings page uses a
  /// see-through bar when the letters would otherwise cover its own controls. A bar that is
  /// already fading away keeps the strength it had.
  func setStrength(_ value: CGFloat) {
    if isFading { return }
    strength = max(0.1, min(1, value))
    alpha = strength
  }

  /// Shows these letters at full strength at once, stopping any fade.
  func show(_ value: String) {
    letters = value
    stopFade()
    alpha = strength
    isHidden = false
    setNeedsDisplay()
  }

  /// Lets the bar stay a moment and then fade away.
  func fadeAway() {
    if isHidden || isFading { return }
    isFading = true
    fadeRun += 1
    let run = fadeRun
    UIView.animate(
      withDuration: GlideSignView.fadeSeconds,
      delay: GlideSignView.holdSeconds,
      options: [.curveLinear, .allowUserInteraction],
      animations: { [weak self] in
        self?.alpha = 0
      },
      completion: { [weak self] _ in
        // A bar shown again in the meantime has started a new run and stays.
        guard let self, self.isFading, self.fadeRun == run else { return }
        self.isFading = false
        self.isHidden = true
      }
    )
  }

  /// Takes the bar away at once, without a fade.
  func removeNow() {
    stopFade()
    isHidden = true
  }

  private func stopFade() {
    fadeRun += 1
    isFading = false
    layer.removeAllAnimations()
  }

  override func draw(_ rect: CGRect) {
    let w = bounds.width
    let h = bounds.height
    if w <= 0 || h <= 0 { return }
    let scale = h / baseHeight
    let radius = min(h / 2, roundEnds ? h / 2 : 5 * scale)
    barColor.setFill()
    UIBezierPath(roundedRect: bounds, cornerRadius: radius).fill()
    if letters.isEmpty { return }

    // Letters shrink when they no longer fit; past that the oldest give way to an ellipsis.
    let pad = min(basePad * scale, w * 0.28)
    let maxW = max(1, w - 2 * pad)
    let baseSize = baseTextSize * scale
    func attrs(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
      [.font: look.latinUIFont(size: size, strong: true), .foregroundColor: inkColor]
    }
    var a = attrs(baseSize)
    var shown = letters
    let initialW = (shown as NSString).size(withAttributes: a).width
    if initialW > maxW && initialW > 0 {
      a = attrs(baseSize * max(0.58, maxW / initialW))
      if (shown as NSString).size(withAttributes: a).width > maxW {
        while shown.count > 2
          && (("\u{2026}" + shown) as NSString).size(withAttributes: a).width > maxW
        {
          shown.removeFirst()
        }
        if shown.count < letters.count {
          shown = "\u{2026}" + shown
        }
      }
    }
    let sz = (shown as NSString).size(withAttributes: a)
    (shown as NSString).draw(
      in: CGRect(x: (w - sz.width) / 2, y: (h - sz.height) / 2, width: sz.width, height: sz.height),
      withAttributes: a
    )
  }
}
