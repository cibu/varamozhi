import UIKit

protocol SettingsPanelHost: AnyObject {
  var currentSettings: KeyboardSettings { get }
  var currentPalette: KeyboardSettings.Palette { get }
  var isDarkMode: Bool { get }
  var currentGeometry: KeyGeometry { get }
  /// The place the glide letters can be put: the keyboard's own area.
  var glideStage: KeyboardSettings.GlideStage { get }
  /// How many of the owner's words the keyboard has learned.
  var learnedWordCount: Int { get }
  func settingsPanelDidChange(_ next: KeyboardSettings)
  func settingsPanelDidTapDone()
  func settingsPanelNeedsRedraw()
  func settingsPanelTapFeedback()
  /// Shows sample glide letters where they are set to appear, and keeps them there while the
  /// Glide tab is open (`show`); lets them fade away when it is left.
  func settingsPanelShowGlideSample(_ show: Bool)
  /// Forgets every learned word.
  func settingsPanelForgetLearnedWords()
}

/// The keyboard's settings page: five tabs (Style, Size, Color, Font, Glide) of three rows each,
/// drawn in the keyboard's own colors above a live preview of the keys. Mirrors Android's
/// `SettingsPanel.java`.
///
/// The Glide tab has a small picture of the keyboard on which the glide letters are dragged to
/// where they should appear, a slider for their size, and the switch for learning the owner's
/// words.
final class SettingsPanel {
  enum TouchPhase {
    case began, moved, ended, cancelled
  }

  static let height: CGFloat = 186

  private static let tabStyle = 0
  private static let tabSize = 1
  private static let tabColor = 2
  private static let tabFont = 3
  private static let tabGlide = 4
  private static let tabNames = ["Style", "Size", "Color", "Font", "Glide"]

  private static let sliderKeyHeight = 0
  private static let sliderRowGap = 1
  private static let sliderBottomGap = 2
  private static let sliderGlideSize = 3
  private static let sliderNames = ["Key height", "Row gap", "Bottom space", "Size"]
  /// The size of the glide letters moves in steps of this many percent.
  private static let glideSizeStep = 5
  /// How long Forget waits for the second touch that confirms it.
  private static let forgetConfirmSeconds: TimeInterval = 3

  private enum ControlKind {
    case tab, done, theme, cap, weight, resetAll
    case slider, sliderReset
    case target, themeColor, family, tone
    case mlFont, latinFont
    case map, glideAuto, glideHint, learn, forget
  }

  private final class Control {
    let kind: ControlKind
    let index: Int
    let box: CGRect
    /// For a slider: where its track starts and ends, and where its name starts.
    var trackLeft: CGFloat = 0
    var trackRight: CGFloat = 0
    var labelLeft: CGFloat = 12

    init(kind: ControlKind, index: Int, box: CGRect) {
      self.kind = kind
      self.index = index
      self.box = box
    }
  }

  private weak var host: SettingsPanelHost?
  private var controls: [Control] = []
  private var tab = SettingsPanel.tabStyle
  private var colorTarget = 0  // 0 = keys, 1 = background
  private var shownFamily = 1
  private var laidOutWidth: CGFloat = -1
  private var laidOutTab = -1
  private var laidOutStageHeight: CGFloat = -1
  private var pressed: Control?
  private var dragging = false
  /// True between the first touch of Forget and the second that confirms it.
  private var forgetArmed = false
  private var forgetTimer: Timer?

  init(host: SettingsPanelHost) {
    self.host = host
  }

  deinit {
    forgetTimer?.invalidate()
  }

  func cancelTouch() {
    pressed = nil
    dragging = false
  }

  /// True on the Glide tab, where the glide letters are on show to be placed and sized.
  var showsGlideLetters: Bool {
    tab == Self.tabGlide
  }

  /// True on the Size tab, where the keys below show where a tap counts for each of them.
  var showsTouchAreas: Bool {
    tab == Self.tabSize
  }

  /// Opens the tab with this number (0 Style to 4 Glide).
  private func showTab(_ index: Int) {
    let next = max(0, min(Self.tabNames.count - 1, index))
    if next == tab { return }
    let wasGlide = tab == Self.tabGlide
    tab = next
    if wasGlide != (tab == Self.tabGlide) {
      host?.settingsPanelShowGlideSample(tab == Self.tabGlide)
    }
  }

  // MARK: - Layout

  private func layout(width: CGFloat) {
    let stage = host?.glideStage ?? KeyboardSettings.GlideStage()
    // Only the Glide tab is laid out from the shape of the keyboard.
    let stageHeight = tab == Self.tabGlide ? stage.height : 0
    if width == laidOutWidth && tab == laidOutTab && stageHeight == laidOutStageHeight { return }
    laidOutWidth = width
    laidOutTab = tab
    laidOutStageHeight = stageHeight
    controls.removeAll(keepingCapacity: true)

    let pad: CGFloat = 8
    let gap: CGFloat = 5
    let tabH: CGFloat = 36
    let rowH: CGFloat = 42
    let top: CGFloat = 6

    let doneW: CGFloat = 62
    let tabsRight = width - pad - doneW - gap
    let tabs = Self.tabNames.count
    let tabW = (tabsRight - pad - CGFloat(tabs - 1) * gap) / CGFloat(tabs)
    for i in 0..<tabs {
      let l = pad + CGFloat(i) * (tabW + gap)
      controls.append(Control(kind: .tab, index: i, box: CGRect(x: l, y: top, width: tabW, height: tabH)))
    }
    controls.append(
      Control(kind: .done, index: 0, box: CGRect(x: width - pad - doneW, y: top, width: doneW, height: tabH)))

    let y0 = top + tabH + 6
    let y1 = y0 + rowH + gap
    let y2 = y1 + rowH + gap
    let inner = width - 2 * pad

    switch tab {
    case 0:  // Style
      addRow(kind: .theme, count: KeyboardSettings.Theme.allCases.count, left: pad, top: y0, width: inner, h: rowH, gap: gap)
      addRow(kind: .cap, count: KeyboardSettings.Keycap.allCases.count, left: pad, top: y1, width: inner, h: rowH, gap: gap)
      let w = (inner - 2 * gap) / 3
      controls.append(Control(kind: .weight, index: 0, box: CGRect(x: pad, y: y2, width: w, height: rowH)))
      controls.append(Control(kind: .weight, index: 1, box: CGRect(x: pad + w + gap, y: y2, width: w, height: rowH)))
      controls.append(Control(kind: .resetAll, index: 0, box: CGRect(x: pad + 2 * (w + gap), y: y2, width: w, height: rowH)))
    case 1:  // Size
      let ys = [y0, y1, y2]
      let labelW = min(104, inner * 0.31)
      let valueW: CGFloat = 30
      let resetW: CGFloat = 34
      for i in 0..<3 {
        let slider = Control(
          kind: .slider,
          index: i,
          box: CGRect(x: pad + labelW, y: ys[i], width: inner - labelW - resetW, height: rowH)
        )
        slider.trackLeft = pad + labelW + 12
        slider.trackRight = pad + inner - resetW - valueW - 12
        controls.append(slider)
        controls.append(
          Control(
            kind: .sliderReset,
            index: i,
            box: CGRect(x: pad + inner - resetW, y: ys[i], width: resetW, height: rowH)
          ))
      }
    case 2:  // Color
      let w = (inner - 2 * gap) / 3
      controls.append(Control(kind: .target, index: 0, box: CGRect(x: pad, y: y0, width: w, height: rowH)))
      controls.append(Control(kind: .target, index: 1, box: CGRect(x: pad + w + gap, y: y0, width: w, height: rowH)))
      controls.append(Control(kind: .themeColor, index: 0, box: CGRect(x: pad + 2 * (w + gap), y: y0, width: w, height: rowH)))
      addRow(kind: .family, count: KeyboardColors.families, left: pad, top: y1, width: inner, h: rowH, gap: 2)
      addRow(kind: .tone, count: KeyboardColors.tones, left: pad, top: y2, width: inner, h: rowH, gap: 2)
    case 4:  // Glide
      // A small picture of the keyboard at the left; the letters are dragged about on it.
      let blockH = 3 * rowH + 2 * gap
      let aspect = stage.width > 0 && stage.height > 0 ? stage.width / stage.height : 1.8
      var mapH = blockH
      var mapW = mapH * aspect
      let maxW = min(132, inner * 0.36)
      if mapW > maxW {
        mapW = maxW
        mapH = mapW / aspect
      }
      let mapTop = y0 + (blockH - mapH) / 2
      controls.append(
        Control(kind: .map, index: 0, box: CGRect(x: pad, y: mapTop, width: mapW, height: mapH)))

      let colL = pad + mapW + 10
      let colW = pad + inner - colL
      let labelW: CGFloat = 34
      let valueW: CGFloat = 36
      let resetW: CGFloat = 32
      let slider = Control(
        kind: .slider,
        index: Self.sliderGlideSize,
        box: CGRect(x: colL + labelW, y: y0, width: colW - labelW - resetW, height: rowH)
      )
      slider.labelLeft = colL + 2
      slider.trackLeft = colL + labelW + 12
      slider.trackRight = pad + inner - resetW - valueW - 12
      controls.append(slider)
      controls.append(
        Control(
          kind: .sliderReset,
          index: Self.sliderGlideSize,
          box: CGRect(x: pad + inner - resetW, y: y0, width: resetW, height: rowH)
        ))
      let w2 = (colW - gap) / 2
      controls.append(Control(kind: .glideAuto, index: 0, box: CGRect(x: colL, y: y1, width: w2, height: rowH)))
      controls.append(Control(kind: .glideHint, index: 0, box: CGRect(x: colL + w2 + gap, y: y1, width: w2, height: rowH)))
      controls.append(Control(kind: .learn, index: 0, box: CGRect(x: colL, y: y2, width: w2, height: rowH)))
      controls.append(Control(kind: .forget, index: 0, box: CGRect(x: colL + w2 + gap, y: y2, width: w2, height: rowH)))
    default:  // Font
      let w3 = (inner - 2 * gap) / 3
      for i in 0..<3 {
        let l = pad + CGFloat(i) * (w3 + gap)
        controls.append(Control(kind: .mlFont, index: i, box: CGRect(x: l, y: y0, width: w3, height: rowH)))
        controls.append(Control(kind: .latinFont, index: i, box: CGRect(x: l, y: y2, width: w3, height: rowH)))
      }
      let w2 = (inner - gap) / 2
      controls.append(Control(kind: .mlFont, index: 3, box: CGRect(x: pad, y: y1, width: w2, height: rowH)))
      controls.append(Control(kind: .mlFont, index: 4, box: CGRect(x: pad + w2 + gap, y: y1, width: w2, height: rowH)))
    }
  }

  private func addRow(
    kind: ControlKind, count: Int, left: CGFloat, top: CGFloat, width: CGFloat, h: CGFloat, gap: CGFloat
  ) {
    let w = (width - CGFloat(count - 1) * gap) / CGFloat(count)
    for i in 0..<count {
      let l = left + CGFloat(i) * (w + gap)
      controls.append(Control(kind: kind, index: i, box: CGRect(x: l, y: top, width: w, height: h)))
    }
  }

  // MARK: - Drawing

  func draw(in ctx: CGContext, width: CGFloat) {
    guard let host else { return }
    layout(width: width)
    let s = host.currentSettings
    let p = host.currentPalette
    let dark = host.isDarkMode
    let latin = s.latinUIFont(size: 13.5, strong: false)

    for c in controls {
      let down = (c === pressed)
      switch c.kind {
      case .tab:
        let chosen = (c.index == tab)
        if chosen {
          drawPill(c.box, color: p.accentBg, radius: 18)
        } else if down {
          drawPill(c.box, color: p.keyPressed, radius: 18)
        }
        drawFittedText(
          Self.tabNames[c.index],
          cx: c.box.midX, cy: c.box.midY,
          size: 14, maxWidth: c.box.width - 4,
          color: chosen ? p.accentInk : p.trayInk,
          font: { s.latinUIFont(size: $0, strong: chosen) }
        )
      case .done:
        drawPill(c.box, color: down ? p.keyPressed : p.actionBg, radius: 18)
        drawFittedText(
          "Done",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: c.box.width - 6,
          color: down ? p.ink : p.actionInk,
          font: { s.latinUIFont(size: $0, strong: true) }
        )
      case .theme:
        drawThemeChip(c, palette: p, settings: s, dark: dark, down: down, ctx: ctx)
      case .cap:
        drawCapChip(c, palette: p, settings: s, down: down)
      case .weight:
        let isBoldChoice = (c.index == 1)
        drawChip(c.box, palette: p, chosen: isBoldChoice == s.bold, down: down)
        drawFittedText(
          isBoldChoice ? "Bold" : "Regular",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: c.box.width - 8,
          color: p.ink,
          font: { KeyboardSettings.latinUIFont(font: s.latinFont, size: $0, heavy: isBoldChoice) }
        )
      case .resetAll:
        drawChip(c.box, palette: p, chosen: false, down: down)
        drawFittedText(
          "Reset all",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: c.box.width - 8,
          color: s.isDefault ? KeyboardSettings.blend(p.mutedInk, p.keyBg, t: 0.45) : p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      case .slider:
        drawSlider(c, palette: p, settings: s, latin: latin, ctx: ctx)
      case .sliderReset:
        let color = isAuto(s, slider: c.index)
          ? KeyboardSettings.blend(p.mutedInk, p.tray, t: 0.6)
          : p.trayInk
        drawResetIcon(cx: c.box.midX, cy: c.box.midY, color: color, pressedBg: p.keyPressed, down: down, ctx: ctx)
      case .target:
        drawChip(c.box, palette: p, chosen: c.index == colorTarget, down: down)
        let dot = c.index == 0 ? p.keyBg : p.tray
        let r: CGFloat = 7
        let cx = c.box.minX + 15
        let dotRect = CGRect(x: cx - r, y: c.box.midY - r, width: r * 2, height: r * 2)
        dot.setFill()
        ctx.fillEllipse(in: dotRect)
        p.mutedInk.setStroke()
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: dotRect)
        drawFittedText(
          c.index == 0 ? "Keys" : "Background",
          cx: c.box.midX + 10, cy: c.box.midY,
          size: 13.5, maxWidth: max(10, c.box.width - 30),
          color: p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      case .themeColor:
        drawChip(c.box, palette: p, chosen: targetColor(s, dark: dark) == 0, down: down)
        drawFittedText(
          "Theme color",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: max(10, c.box.width - 10),
          color: p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      case .family:
        drawFamily(c, palette: p, settings: s, dark: dark, ctx: ctx)
      case .tone:
        drawTone(c, settings: s, dark: dark, ctx: ctx)
      case .mlFont:
        if let f = KeyboardSettings.MlFont(rawValue: c.index) {
          drawChip(c.box, palette: p, chosen: s.mlFont == f, down: down)
          drawFittedText(
            f.title,
            cx: c.box.midX, cy: c.box.midY,
            size: 15.5, maxWidth: max(10, c.box.width - 8),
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
            cx: c.box.midX, cy: c.box.midY,
            size: 14.5, maxWidth: max(10, c.box.width - 8),
            color: p.ink,
            font: { KeyboardSettings.latinUIFont(font: f, size: $0, heavy: s.bold) }
          )
        }
      case .map:
        drawMap(c, palette: p, settings: s, stage: host.glideStage, down: down)
      case .glideAuto:
        drawChip(c.box, palette: p, chosen: s.glideX == KeyboardSettings.glideAuto, down: down)
        drawFittedText(
          "Auto place",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: max(10, c.box.width - 10),
          color: p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      case .glideHint:
        // Not a control: says what the picture at the left is for.
        drawFittedText(
          "Drag on the map",
          cx: c.box.midX, cy: c.box.midY,
          size: 12.5, maxWidth: max(10, c.box.width - 6),
          color: KeyboardSettings.blend(p.trayInk, p.tray, t: 0.42),
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      case .learn:
        drawChip(c.box, palette: p, chosen: s.learnWords, down: down)
        drawFittedText(
          "Learn words",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: max(10, c.box.width - 10),
          color: p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      case .forget:
        // Forget shows how many words there are to forget, and asks once more before it does.
        let count = host.learnedWordCount
        drawChip(c.box, palette: p, chosen: forgetArmed, down: down)
        drawFittedText(
          forgetArmed ? "Forget all?" : "Forget \(count)",
          cx: c.box.midX, cy: c.box.midY,
          size: 13.5, maxWidth: max(10, c.box.width - 10),
          color: count == 0 ? KeyboardSettings.blend(p.mutedInk, p.keyBg, t: 0.45) : p.ink,
          font: { s.latinUIFont(size: $0, strong: false) }
        )
      }
    }
  }

  /// The keyboard in small, with faint rules between its rows and the glide letters where they
  /// are set to appear. Dragging anywhere on it moves the letters there.
  private func drawMap(
    _ c: Control, palette p: KeyboardSettings.Palette, settings s: KeyboardSettings,
    stage: KeyboardSettings.GlideStage, down: Bool
  ) {
    if stage.width <= 0 || stage.height <= 0 { return }
    let signH = s.glideSignHeight(in: stage)
    let maxSignW = max(1, stage.width - 2 * stage.edge)
    let sampleW = GlideSignView.preferredWidth(
      for: "varamozhi", height: signH, baseHeight: stage.baseH, settings: s, maxWidth: maxSignW)
    let sign = s.glideSignRect(in: stage, desiredWidth: sampleW)
    let sx = c.box.width / stage.width
    let sy = c.box.height / stage.height
    let outline = UIBezierPath(roundedRect: c.box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 7)
    KeyboardSettings.blend(p.tray, p.trayInk, t: 0.09).setFill()
    outline.fill()

    // The four rows of keys: three faint rules between them.
    let rules = UIBezierPath()
    for i in 1...3 {
      let y = c.box.minY + c.box.height * CGFloat(i) / 4
      rules.move(to: CGPoint(x: c.box.minX + 5, y: y))
      rules.addLine(to: CGPoint(x: c.box.maxX - 5, y: y))
    }
    rules.lineWidth = 1
    KeyboardSettings.blend(p.tray, p.trayInk, t: 0.2).setStroke()
    rules.stroke()

    outline.lineWidth = 1
    KeyboardSettings.blend(p.tray, p.trayInk, t: 0.38).setStroke()
    outline.stroke()

    // The letters, never too small to see.
    let w = min(c.box.width - 2, max(14, sign.width * sx))
    let h = min(c.box.height - 2, max(5, sign.height * sy))
    var cx = c.box.minX + sign.midX * sx
    var cy = c.box.minY + sign.midY * sy
    cx = max(c.box.minX + w / 2 + 1, min(c.box.maxX - w / 2 - 1, cx))
    cy = max(c.box.minY + h / 2 + 1, min(c.box.maxY - h / 2 - 1, cy))
    let marker = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    let rr = min(h / 2, 3)
    if down {
      let ring = UIBezierPath(roundedRect: marker.insetBy(dx: -2, dy: -2), cornerRadius: rr + 2)
      ring.lineWidth = 2
      p.accentBg.setStroke()
      ring.stroke()
    }
    p.actionBg.setFill()
    UIBezierPath(roundedRect: marker, cornerRadius: rr).fill()
  }

  private func drawPill(_ box: CGRect, color: UIColor, radius: CGFloat) {
    color.setFill()
    UIBezierPath(roundedRect: box, cornerRadius: radius).fill()
  }

  private func drawChip(_ box: CGRect, palette p: KeyboardSettings.Palette, chosen: Bool, down: Bool) {
    drawChipColors(box, bg: down ? p.keyPressed : p.keyBg, shadow: p.keyShadow, ring: chosen ? p.accentBg : nil)
  }

  private func drawChipColors(_ box: CGRect, bg: UIColor, shadow: UIColor, ring: UIColor?) {
    let r: CGFloat = 8
    shadow.setFill()
    UIBezierPath(roundedRect: box.offsetBy(dx: 0, dy: 1), cornerRadius: r).fill()
    bg.setFill()
    UIBezierPath(roundedRect: box, cornerRadius: r).fill()
    if let ring {
      let h: CGFloat = 1.25
      let outline = UIBezierPath(roundedRect: box.insetBy(dx: h, dy: h), cornerRadius: r - h)
      outline.lineWidth = 2.5
      ring.setStroke()
      outline.stroke()
    }
  }

  private func drawThemeChip(
    _ c: Control, palette p: KeyboardSettings.Palette, settings s: KeyboardSettings,
    dark: Bool, down: Bool, ctx: CGContext
  ) {
    let theme = KeyboardSettings.Theme(rawValue: c.index) ?? .varamozhi
    let swatch = KeyboardSettings.palette(theme: theme, dark: dark)
    drawChipColors(
      c.box,
      bg: down ? swatch.keyPressed : swatch.keyBg,
      shadow: swatch.keyShadow,
      ring: s.theme == theme ? p.accentBg : nil
    )
    swatch.accentBg.setFill()
    ctx.fillEllipse(in: CGRect(x: c.box.maxX - 19, y: c.box.midY - 5, width: 10, height: 10))
    drawFittedText(
      theme.title,
      cx: c.box.midX - 7, cy: c.box.midY,
      size: 13.5, maxWidth: max(10, c.box.width - 34),
      color: swatch.ink,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
  }

  private func drawCapChip(
    _ c: Control, palette p: KeyboardSettings.Palette, settings s: KeyboardSettings, down: Bool
  ) {
    let cap = KeyboardSettings.Keycap(rawValue: c.index) ?? .circle
    drawChip(c.box, palette: p, chosen: s.keycap == cap, down: down)
    let cx = c.box.midX
    let cy = c.box.midY
    let d = min(c.box.height * 0.68, 28)
    let w = cap == .rect ? d * 0.60 : d
    let rad = cap == .circle ? d / 2 : 4
    let mini = CGRect(x: cx - w / 2, y: cy - d / 2, width: w, height: d)
    if cap != .bare {
      p.keyShadow.setFill()
      UIBezierPath(roundedRect: mini.offsetBy(dx: 0, dy: 1), cornerRadius: rad).fill()
      p.specialBg.setFill()
      UIBezierPath(roundedRect: mini, cornerRadius: rad).fill()
    }
    drawFittedText(
      "a",
      cx: cx, cy: cy,
      size: min(16, d * 0.6), maxWidth: w,
      color: p.ink,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
  }

  private func drawSlider(
    _ c: Control, palette p: KeyboardSettings.Palette, settings s: KeyboardSettings,
    latin: UIFont, ctx: CGContext
  ) {
    let cy = c.box.midY
    // Name at the left of the row, value at the right of the track.
    let labelAttrs: [NSAttributedString.Key: Any] = [.font: latin, .foregroundColor: p.trayInk]
    let label = Self.sliderNames[c.index] as NSString
    let labelSize = label.size(withAttributes: labelAttrs)
    label.draw(at: CGPoint(x: c.labelLeft, y: cy - labelSize.height / 2), withAttributes: labelAttrs)

    let value = sliderValue(s, slider: c.index)
    let minV = sliderMin(c.index)
    let maxV = sliderMax(s, slider: c.index)
    let t: CGFloat = maxV > minV ? CGFloat(max(minV, min(maxV, value)) - minV) / CGFloat(maxV - minV) : 0
    let x = c.trackLeft + t * (c.trackRight - c.trackLeft)

    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(4)
    KeyboardSettings.blend(p.tray, p.trayInk, t: 0.2).setStroke()
    ctx.beginPath()
    ctx.move(to: CGPoint(x: c.trackLeft, y: cy))
    ctx.addLine(to: CGPoint(x: c.trackRight, y: cy))
    ctx.strokePath()

    p.accentBg.setStroke()
    ctx.beginPath()
    ctx.move(to: CGPoint(x: c.trackLeft, y: cy))
    ctx.addLine(to: CGPoint(x: x, y: cy))
    ctx.strokePath()
    ctx.restoreGState()

    p.keyShadow.setFill()
    ctx.fillEllipse(in: CGRect(x: x - 10, y: cy - 9, width: 20, height: 20))
    (c === pressed ? p.keyPressed : p.keyBg).setFill()
    ctx.fillEllipse(in: CGRect(x: x - 10, y: cy - 10, width: 20, height: 20))
    p.accentBg.setStroke()
    ctx.setLineWidth(2)
    ctx.strokeEllipse(in: CGRect(x: x - 9, y: cy - 9, width: 18, height: 18))

    // The value sits in the room between the end of the track and the reset arrow.
    let valueLeft = c.trackRight + 12
    drawFittedText(
      c.index == Self.sliderGlideSize ? "\(value)%" : "\(value)",
      cx: (valueLeft + c.box.maxX) / 2, cy: cy,
      size: 13.5, maxWidth: max(10, c.box.maxX - valueLeft),
      color: isAuto(s, slider: c.index) ? p.mutedInk : p.trayInk,
      font: { s.latinUIFont(size: $0, strong: false) }
    )
  }

  /// A clockwise arc ending in a filled arrowhead to restore a slider to automatic.
  private func drawResetIcon(
    cx: CGFloat, cy: CGFloat, color: UIColor, pressedBg: UIColor, down: Bool, ctx: CGContext
  ) {
    let r: CGFloat = 7.5
    if down {
      pressedBg.setFill()
      ctx.fillEllipse(in: CGRect(x: cx - 15, y: cy - 15, width: 30, height: 30))
    }
    let startRad: CGFloat = 28 * .pi / 180
    let endRad: CGFloat = -52 * .pi / 180
    let arc = UIBezierPath(
      arcCenter: CGPoint(x: cx, y: cy), radius: r, startAngle: startRad, endAngle: endRad, clockwise: true)
    arc.lineWidth = 1.9
    arc.lineCapStyle = .round
    color.setStroke()
    arc.stroke()

    let cosA = cos(endRad)
    let sinA = sin(endRad)
    let tx = cx + r * cosA
    let ty = cy + r * sinA
    let alongX = -sinA
    let alongY = cosA
    let h: CGFloat = 4.8
    let w: CGFloat = 3.6
    let arrow = UIBezierPath()
    arrow.move(to: CGPoint(x: tx + alongX * h, y: ty + alongY * h))
    arrow.addLine(to: CGPoint(x: tx + cosA * w, y: ty + sinA * w))
    arrow.addLine(to: CGPoint(x: tx - cosA * w, y: ty - sinA * w))
    arrow.close()
    color.setFill()
    arrow.fill()
  }

  private func drawFamily(
    _ c: Control, palette p: KeyboardSettings.Palette, settings s: KeyboardSettings,
    dark: Bool, ctx: CGContext
  ) {
    let r = min(c.box.width, c.box.height) / 2 - 4
    let cx = c.box.midX
    let cy = c.box.midY
    KeyboardSettings.uiColor(KeyboardColors.colorOf(family: c.index, tone: 4)).setFill()
    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    if c.index == currentFamily(s, dark: dark) {
      let rr = r + 2.5
      p.trayInk.setStroke()
      ctx.setLineWidth(2)
      ctx.strokeEllipse(in: CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2))
    }
  }

  private func drawTone(_ c: Control, settings s: KeyboardSettings, dark: Bool, ctx: CGContext) {
    let family = currentFamily(s, dark: dark)
    let color = KeyboardColors.colorOf(family: family, tone: c.index)
    let box = c.box.insetBy(dx: 3, dy: 3)
    let path = UIBezierPath(roundedRect: box, cornerRadius: 7)
    KeyboardSettings.uiColor(color).setFill()
    path.fill()
    KeyboardSettings.uiColor(KeyboardColors.mix(color, KeyboardColors.contrastInk(color), 0.25)).setStroke()
    path.lineWidth = 1
    path.stroke()
    if targetColor(s, dark: dark) == color {
      let tick = UIBezierPath()
      tick.move(to: CGPoint(x: box.midX - 5, y: box.midY))
      tick.addLine(to: CGPoint(x: box.midX - 1.5, y: box.midY + 3.8))
      tick.addLine(to: CGPoint(x: box.midX + 5.5, y: box.midY - 4))
      tick.lineWidth = 2.2
      tick.lineCapStyle = .round
      tick.lineJoinStyle = .round
      KeyboardSettings.uiColor(KeyboardColors.contrastInk(color)).setStroke()
      tick.stroke()
    }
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
    func attrs(_ sz: CGFloat) -> [NSAttributedString.Key: Any] {
      var a: [NSAttributedString.Key: Any] = [.font: font(sz), .foregroundColor: color]
      if fakeBold {
        a[.strokeColor] = color
        a[.strokeWidth] = -3.0
      }
      return a
    }
    var a = attrs(size)
    let ns = text as NSString
    var measured = ns.size(withAttributes: a)
    if measured.width > maxWidth && measured.width > 0 {
      a = attrs(size * maxWidth / measured.width)
      measured = ns.size(withAttributes: a)
    }
    ns.draw(
      in: CGRect(x: cx - measured.width / 2, y: cy - measured.height / 2, width: measured.width, height: measured.height),
      withAttributes: a
    )
  }

  // MARK: - Values

  private func isAuto(_ s: KeyboardSettings, slider: Int) -> Bool {
    switch slider {
    case Self.sliderKeyHeight: return s.keyHeight == KeyGeometry.keyHeightAuto
    case Self.sliderRowGap: return s.rowGap == KeyGeometry.gapAuto
    case Self.sliderGlideSize: return s.glideScale == KeyboardSettings.glideScaleDefault
    default: return s.bottomGap == KeyGeometry.gapAuto
    }
  }

  /// The value a slider shows: what the keyboard is using now, set or automatic.
  private func sliderValue(_ s: KeyboardSettings, slider: Int) -> Int {
    if slider == Self.sliderGlideSize { return s.glideScale }
    guard let g = host?.currentGeometry else { return 0 }
    switch slider {
    case Self.sliderKeyHeight: return Int(floorf(g.capH + 0.5))
    case Self.sliderRowGap: return Int(floorf(g.rowGap + 0.5))
    default: return Int(floorf(g.bottomGap + 0.5))
    }
  }

  private func sliderMin(_ slider: Int) -> Int {
    if slider == Self.sliderGlideSize { return KeyboardSettings.glideScaleMin }
    return slider == Self.sliderKeyHeight ? KeyGeometry.keyHeightMin : 0
  }

  private func sliderMax(_ s: KeyboardSettings, slider: Int) -> Int {
    switch slider {
    case Self.sliderKeyHeight: return host?.currentGeometry.maxKeyHeightDp(keycap: s.keycap.rawValue, density: 1) ?? KeyGeometry.keyHeightMax
    case Self.sliderRowGap: return KeyGeometry.rowGapMax
    case Self.sliderGlideSize: return KeyboardSettings.glideScaleMax
    default: return KeyGeometry.bottomGapMax
    }
  }

  private func setSlider(_ c: Control, x: CGFloat) {
    guard let host else { return }
    var s = host.currentSettings
    let minV = sliderMin(c.index)
    let maxV = sliderMax(s, slider: c.index)
    let t = Float((x - c.trackLeft) / max(1, c.trackRight - c.trackLeft))
    let value = minV + Int(floorf(max(0, min(1, t)) * Float(maxV - minV) + 0.5))
    if c.index == Self.sliderGlideSize {
      let step = Self.glideSizeStep
      let stepped = Int(floorf(Float(value) / Float(step) + 0.5)) * step
      if stepped != s.glideScale {
        s.glideScale = stepped
        host.settingsPanelDidChange(s)
      }
      return
    }
    if value == sliderValue(s, slider: c.index) && !isAuto(s, slider: c.index) { return }
    switch c.index {
    case Self.sliderKeyHeight: s.keyHeight = value
    case Self.sliderRowGap: s.rowGap = value
    default: s.bottomGap = value
    }
    host.settingsPanelDidChange(s)
  }

  /// Puts the glide letters where the map was touched: the touch is their centre, in thousandths
  /// of the keyboard. Example: the middle of the map's upper edge gives 500, 0, and the letters
  /// then sit as high as the keyboard allows.
  private func setGlidePlace(_ c: Control, at pt: CGPoint) {
    guard let host else { return }
    var s = host.currentSettings
    let tx = max(0, min(1, (pt.x - c.box.minX) / max(1, c.box.width)))
    let ty = max(0, min(1, (pt.y - c.box.minY) / max(1, c.box.height)))
    let gx = Int((tx * CGFloat(KeyboardSettings.glidePosMax)).rounded())
    let gy = Int((ty * CGFloat(KeyboardSettings.glidePosMax)).rounded())
    if gx != s.glideX || gy != s.glideY {
      s.glideX = gx
      s.glideY = gy
      host.settingsPanelDidChange(s)
    }
  }

  private func drag(_ c: Control, to pt: CGPoint) {
    if c.kind == .map {
      setGlidePlace(c, at: pt)
    } else {
      setSlider(c, x: pt.x)
    }
  }

  private func targetColor(_ s: KeyboardSettings, dark: Bool) -> UInt32 {
    colorTarget == 0 ? s.keyColor(dark: dark) : s.bgColor(dark: dark)
  }

  private func setTargetColor(_ s: inout KeyboardSettings, color: UInt32, dark: Bool) {
    if colorTarget == 0 {
      s.setKeyColor(color, dark: dark)
    } else {
      s.setBgColor(color, dark: dark)
    }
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
    if colorTarget == 0 {
      return dark ? 6 : 0
    }
    return dark ? 8 : 2
  }

  // MARK: - Touch

  func handleTouch(_ phase: TouchPhase, at pt: CGPoint) {
    guard let host else { return }
    switch phase {
    case .began:
      pressed = find(pt)
      dragging = pressed?.kind == .slider || pressed?.kind == .map
      if dragging, let c = pressed {
        drag(c, to: pt)
      }
      host.settingsPanelNeedsRedraw()
    case .moved:
      if dragging, let c = pressed {
        drag(c, to: pt)
        host.settingsPanelNeedsRedraw()
      } else if let c = pressed, !c.box.contains(pt) {
        pressed = nil
        host.settingsPanelNeedsRedraw()
      }
    case .ended:
      let hit = pressed
      let wasDrag = dragging
      pressed = nil
      dragging = false
      if let hit, !wasDrag, hit.box.contains(pt) {
        activate(hit)
      }
      host.settingsPanelNeedsRedraw()
    case .cancelled:
      cancelTouch()
      host.settingsPanelNeedsRedraw()
    }
  }

  private func find(_ pt: CGPoint) -> Control? {
    // The hint beside Auto place is words only, not something to press.
    controls.first { $0.kind != .glideHint && $0.box.contains(pt) }
  }

  private func activate(_ c: Control) {
    guard let host else { return }
    var s = host.currentSettings
    let dark = host.isDarkMode
    host.settingsPanelTapFeedback()
    if c.kind != .forget && forgetArmed {
      disarmForget()
    }
    switch c.kind {
    case .tab:
      showTab(c.index)
      return
    case .done:
      host.settingsPanelDidTapDone()
      return
    case .theme:
      s.theme = KeyboardSettings.Theme(rawValue: c.index) ?? .varamozhi
    case .cap:
      s.keycap = KeyboardSettings.Keycap(rawValue: c.index) ?? .circle
    case .weight:
      s.bold = (c.index == 1)
    case .resetAll:
      s.reset()
    case .sliderReset:
      if c.index == Self.sliderKeyHeight {
        s.keyHeight = KeyGeometry.keyHeightAuto
      } else if c.index == Self.sliderRowGap {
        s.rowGap = KeyGeometry.gapAuto
      } else if c.index == Self.sliderGlideSize {
        s.glideScale = KeyboardSettings.glideScaleDefault
      } else {
        s.bottomGap = KeyGeometry.gapAuto
      }
    case .glideAuto:
      s.glideX = KeyboardSettings.glideAuto
      s.glideY = KeyboardSettings.glideAuto
    case .glideHint, .map:
      return
    case .learn:
      s.learnWords.toggle()
    case .forget:
      if host.learnedWordCount == 0 {
        disarmForget()
        return
      }
      if !forgetArmed {
        // The first touch only asks; a second within a few seconds does it.
        forgetArmed = true
        forgetTimer?.invalidate()
        forgetTimer = Timer.scheduledTimer(
          withTimeInterval: Self.forgetConfirmSeconds, repeats: false
        ) { [weak self] _ in
          guard let self, self.forgetArmed else { return }
          self.disarmForget()
          self.host?.settingsPanelNeedsRedraw()
        }
        return
      }
      disarmForget()
      host.settingsPanelForgetLearnedWords()
      return
    case .target:
      colorTarget = c.index
      return
    case .themeColor:
      setTargetColor(&s, color: 0, dark: dark)
    case .family:
      let tone = KeyboardColors.toneOf(family: currentFamily(s, dark: dark), color: targetColor(s, dark: dark))
      shownFamily = c.index
      setTargetColor(&s, color: KeyboardColors.colorOf(family: c.index, tone: tone >= 0 ? tone : defaultTone(dark: dark)), dark: dark)
    case .tone:
      let family = currentFamily(s, dark: dark)
      shownFamily = family
      setTargetColor(&s, color: KeyboardColors.colorOf(family: family, tone: c.index), dark: dark)
    case .mlFont:
      s.mlFont = KeyboardSettings.MlFont(rawValue: c.index) ?? .sulekha
    case .latinFont:
      s.latinFont = KeyboardSettings.LatinFont(rawValue: c.index) ?? .inconsolata
    case .slider:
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
