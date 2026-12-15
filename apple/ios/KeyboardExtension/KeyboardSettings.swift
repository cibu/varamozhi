import CoreText
import UIKit

/// How the keyboard looks: theme, keycap shape, sizes, colors and fonts, and where the glide
/// letters appear. It also carries the switch for learning the owner's words, which is not part
/// of the look.
///
/// The choices are stored in the keyboard extension's own defaults. A sideloaded, unsigned build
/// cannot share storage with its container app (that needs an App Group entitlement), so the
/// settings page lives inside the keyboard itself: touch and hold `1#൧`.
struct KeyboardSettings: Equatable {
  enum Theme: Int, CaseIterable {
    case varamozhi  // cream, navy and amber, as in the Varamozhi notebook
    case slate  // cool grey with a teal accent
    case laterite  // warm laterite red with kasavu gold

    var title: String {
      switch self {
      case .varamozhi: return "Varamozhi"
      case .slate: return "Slate"
      case .laterite: return "Laterite"
      }
    }
  }

  enum Appearance: Int, CaseIterable {
    case system, light, dark

    var title: String {
      switch self {
      case .system: return "System"
      case .light: return "Light"
      case .dark: return "Dark"
      }
    }
  }

  /// The shape drawn behind each key label; `bare` draws the letter alone.
  enum Keycap: Int, CaseIterable {
    case circle, square, rect, bare
  }

  /// Malayalam keycap fonts, written in Malayalam so each label previews itself.
  enum MlFont: Int, CaseIterable {
    case sulekha, gayathri, manjari, notoSans, notoSerif, sulekha2022, sulekha1971

    var title: String {
      switch self {
      case .sulekha: return "സുലേഖ"
      case .gayathri: return "ഗായത്രി"
      case .manjari: return "മഞ്ജരി"
      case .notoSans: return "നോട്ടോ സാൻസ്"
      case .notoSerif: return "നോട്ടോ സെരിഫ്"
      case .sulekha2022: return "സുലേഖ 2022"
      case .sulekha1971: return "സുലേഖ 1971"
      }
    }

    var regularPostScriptName: String {
      switch self {
      case .sulekha: return "Sulekha"
      case .gayathri: return "Gayathri-Regular"
      case .manjari: return "Manjari-Regular"
      case .notoSans: return "NotoSansMalayalam-Regular"
      case .notoSerif: return "NotoSerifMalayalam-Regular"
      case .sulekha2022: return "Sulekha2022"
      case .sulekha1971: return "Sulekha1971"
      }
    }

    /// Sulekha editions carry a single weight; bold thickens their strokes instead.
    var boldPostScriptName: String? {
      switch self {
      case .sulekha, .sulekha2022, .sulekha1971: return nil
      case .gayathri: return "Gayathri-Bold"
      case .manjari: return "Manjari-Bold"
      case .notoSans: return "NotoSansMalayalam-Bold"
      case .notoSerif: return "NotoSerifMalayalam-Bold"
      }
    }

    func needsFakeBold(heavy: Bool) -> Bool {
      heavy && boldPostScriptName == nil
    }
  }

  /// Latin keycap fonts. Georgia uses the built-in iOS face; the other two are bundled.
  enum LatinFont: Int, CaseIterable {
    case inconsolata, georgia, notoSans

    var title: String {
      switch self {
      case .inconsolata: return "Inconsolata"
      case .georgia: return "Georgia"
      case .notoSans: return "Noto Sans"
      }
    }

    var regularPostScriptName: String {
      switch self {
      case .inconsolata: return "Inconsolata-Regular"
      case .georgia: return "Georgia"
      case .notoSans: return "NotoSans-Regular"
      }
    }

    var boldPostScriptName: String {
      switch self {
      case .inconsolata: return "Inconsolata-Bold"
      case .georgia: return "Georgia-Bold"
      case .notoSans: return "NotoSans-Bold"
      }
    }
  }

  var theme: Theme = .varamozhi
  var appearance: Appearance = .system
  var keycap: Keycap = .circle
  var mlFont: MlFont = .sulekha
  var latinFont: LatinFont = .inconsolata
  var bold = false
  /// Height of a keycap in points, or `KeyGeometry.keyHeightAuto` (0) to follow the key width.
  var keyHeight: Int = KeyGeometry.keyHeightAuto
  /// Clear space between rows in points, or `KeyGeometry.gapAuto` (-1).
  var rowGap: Int = KeyGeometry.gapAuto
  /// Clear space under the space bar in points, or `KeyGeometry.gapAuto` (-1).
  var bottomGap: Int = KeyGeometry.gapAuto
  /// Custom keycap and background ARGB colors; 0 keeps the theme's color. One pair per mode.
  var keyColorLight: UInt32 = 0
  var keyColorDark: UInt32 = 0
  var bgColorLight: UInt32 = 0
  var bgColorDark: UInt32 = 0

  /// The glide letters sit where they always did until they are dragged somewhere.
  static let glideAuto = -1
  static let glidePosMax = 1000
  static let glideScaleMin = 60
  static let glideScaleMax = 160
  static let glideScaleDefault = 100

  /// Centre of the glide letters in thousandths of the keyboard's width and height, or
  /// `glideAuto` for both. Example: 500, 250 is the middle of the upper half of the keys.
  var glideX: Int = KeyboardSettings.glideAuto
  var glideY: Int = KeyboardSettings.glideAuto
  /// Size of the glide letters in percent of their usual size.
  var glideScale: Int = KeyboardSettings.glideScaleDefault
  /// Whether glide suggestions lean towards the owner's writing. Not part of the look.
  var learnWords = true
  /// Whether a confident glide commits straight away without opening suggestions.
  var autoAcceptGlide = true

  static func load(from defaults: UserDefaults = .standard) -> KeyboardSettings {
    var s = KeyboardSettings()
    s.theme = Theme(rawValue: defaults.integer(forKey: "theme")) ?? .varamozhi
    s.appearance = Appearance(rawValue: defaults.integer(forKey: "appearance")) ?? .system
    s.keycap = Keycap(rawValue: defaults.integer(forKey: "keycap")) ?? .circle
    s.mlFont = MlFont(rawValue: defaults.integer(forKey: "ml_font")) ?? .sulekha
    s.latinFont = LatinFont(rawValue: defaults.integer(forKey: "latin_font")) ?? .inconsolata
    s.bold = defaults.bool(forKey: "bold")
    s.keyHeight = defaults.integer(forKey: "key_height_dp")
    // 0 is a valid gap while -1 means automatic, so check presence instead of integer(forKey:).
    s.rowGap = defaults.object(forKey: "row_gap_dp") as? Int ?? KeyGeometry.gapAuto
    s.bottomGap = defaults.object(forKey: "bottom_gap_dp") as? Int ?? KeyGeometry.gapAuto
    s.keyColorLight = UInt32(truncatingIfNeeded: defaults.integer(forKey: "key_color_light"))
    s.keyColorDark = UInt32(truncatingIfNeeded: defaults.integer(forKey: "key_color_dark"))
    s.bgColorLight = UInt32(truncatingIfNeeded: defaults.integer(forKey: "bg_color_light"))
    s.bgColorDark = UInt32(truncatingIfNeeded: defaults.integer(forKey: "bg_color_dark"))
    // -1 means automatic and a missing key means the default, so check presence here too.
    s.glideX = defaults.object(forKey: "glide_x") as? Int ?? KeyboardSettings.glideAuto
    s.glideY = defaults.object(forKey: "glide_y") as? Int ?? KeyboardSettings.glideAuto
    s.glideScale =
      defaults.object(forKey: "glide_scale") as? Int ?? KeyboardSettings.glideScaleDefault
    s.learnWords = defaults.object(forKey: "learn_words") as? Bool ?? true
    s.autoAcceptGlide = defaults.object(forKey: "auto_accept_glide") as? Bool ?? true
    s.sanitize()
    return s
  }

  func save(to defaults: UserDefaults = .standard) {
    var clean = self
    clean.sanitize()
    defaults.set(clean.theme.rawValue, forKey: "theme")
    defaults.set(clean.appearance.rawValue, forKey: "appearance")
    defaults.set(clean.keycap.rawValue, forKey: "keycap")
    defaults.set(clean.mlFont.rawValue, forKey: "ml_font")
    defaults.set(clean.latinFont.rawValue, forKey: "latin_font")
    defaults.set(clean.bold, forKey: "bold")
    defaults.set(clean.keyHeight, forKey: "key_height_dp")
    defaults.set(clean.rowGap, forKey: "row_gap_dp")
    defaults.set(clean.bottomGap, forKey: "bottom_gap_dp")
    defaults.set(Int(bitPattern: UInt(clean.keyColorLight)), forKey: "key_color_light")
    defaults.set(Int(bitPattern: UInt(clean.keyColorDark)), forKey: "key_color_dark")
    defaults.set(Int(bitPattern: UInt(clean.bgColorLight)), forKey: "bg_color_light")
    defaults.set(Int(bitPattern: UInt(clean.bgColorDark)), forKey: "bg_color_dark")
    defaults.set(clean.glideX, forKey: "glide_x")
    defaults.set(clean.glideY, forKey: "glide_y")
    defaults.set(clean.glideScale, forKey: "glide_scale")
    defaults.set(clean.learnWords, forKey: "learn_words")
    defaults.set(clean.autoAcceptGlide, forKey: "auto_accept_glide")
  }

  /// Brings every number back into its allowed range.
  mutating func sanitize() {
    if keyHeight != KeyGeometry.keyHeightAuto {
      keyHeight = max(KeyGeometry.keyHeightMin, min(KeyGeometry.keyHeightMax, keyHeight))
    }
    rowGap = rowGap < 0 ? KeyGeometry.gapAuto : min(KeyGeometry.rowGapMax, rowGap)
    bottomGap = bottomGap < 0 ? KeyGeometry.gapAuto : min(KeyGeometry.bottomGapMax, bottomGap)
    keyColorLight = KeyboardColors.opaqueOrZero(keyColorLight)
    keyColorDark = KeyboardColors.opaqueOrZero(keyColorDark)
    bgColorLight = KeyboardColors.opaqueOrZero(bgColorLight)
    bgColorDark = KeyboardColors.opaqueOrZero(bgColorDark)
    if glideX < 0 || glideY < 0 {
      glideX = KeyboardSettings.glideAuto
      glideY = KeyboardSettings.glideAuto
    } else {
      glideX = min(KeyboardSettings.glidePosMax, glideX)
      glideY = min(KeyboardSettings.glidePosMax, glideY)
    }
    glideScale = max(
      KeyboardSettings.glideScaleMin, min(KeyboardSettings.glideScaleMax, glideScale))
  }

  /// Back to the look the keyboard has when first installed. Learning and auto-accept stay as set.
  mutating func reset() {
    let keepLearning = learnWords
    let keepAutoAccept = autoAcceptGlide
    self = KeyboardSettings()
    learnWords = keepLearning
    autoAcceptGlide = keepAutoAccept
  }

  /// True when the look is the one the keyboard has when first installed.
  var isDefault: Bool {
    var plain = KeyboardSettings()
    plain.learnWords = learnWords
    plain.autoAcceptGlide = autoAcceptGlide
    return self == plain
  }

  func resolveDark(systemDark: Bool) -> Bool {
    switch appearance {
    case .light: return false
    case .dark: return true
    case .system: return systemDark
    }
  }

  func keyColor(dark: Bool) -> UInt32 {
    dark ? keyColorDark : keyColorLight
  }

  func bgColor(dark: Bool) -> UInt32 {
    dark ? bgColorDark : bgColorLight
  }

  mutating func setKeyColor(_ color: UInt32, dark: Bool) {
    if dark {
      keyColorDark = color
    } else {
      keyColorLight = color
    }
  }

  mutating func setBgColor(_ color: UInt32, dark: Bool) {
    if dark {
      bgColorDark = color
    } else {
      bgColorLight = color
    }
  }

  // MARK: - Glide letters

  /// Where the glide letters can be put and how big they are at 100 percent. On Android the
  /// stage is the whole screen; an iPhone keyboard may draw only on itself, so here the stage is
  /// the keyboard's own area, measured from its top-left corner.
  struct GlideStage {
    /// Size of the stage in points.
    var width: CGFloat = 0
    var height: CGFloat = 0
    /// Size of the bar at 100 percent: as wide as the keys and as tall as one row of them.
    var baseW: CGFloat = 0
    var baseH: CGFloat = 0
    /// Centre of the bar until the owner places it: the middle of the space-bar row.
    var autoX: CGFloat = 0
    var autoY: CGFloat = 0
    /// Space kept free at the sides, at the top and at the bottom.
    var edge: CGFloat = 0
    var topMin: CGFloat = 0
    var bottomMin: CGFloat = 0
  }

  /// Scaled height of the glide letters bar on `stage`.
  func glideSignHeight(in stage: GlideStage) -> CGFloat {
    let scale = CGFloat(glideScale) / 100
    return max(1, min(stage.height - stage.topMin - stage.bottomMin, stage.baseH * scale))
  }

  /// Places the glide letters on `stage` at `desiredWidth` (or `stage.baseW` scaled when nil).
  /// The bar keeps wholly inside the stage wherever its centre was dragged.
  ///
  /// Example: on a stage 390 by 216 whose bar is 42 tall and needs 140 wide at 100 percent,
  /// centred on (500, 250) thousandths, it is placed at left 125, top 33.
  func glideSignRect(in stage: GlideStage, desiredWidth: CGFloat? = nil) -> CGRect {
    let scale = CGFloat(glideScale) / 100
    let maxW = max(1, stage.width - 2 * stage.edge)
    let rawW = desiredWidth ?? (stage.baseW * scale)
    let w = max(1, min(maxW, rawW))
    let h = glideSignHeight(in: stage)
    let cx = glideX < 0 ? stage.autoX : CGFloat(glideX) / 1000 * stage.width
    let cy = glideY < 0 ? stage.autoY : CGFloat(glideY) / 1000 * stage.height
    let left = max(stage.edge, min(stage.width - stage.edge - w, cx - w / 2))
    let top = max(stage.topMin, min(stage.height - stage.bottomMin - h, cy - h / 2))
    return CGRect(x: left, y: top, width: w, height: h)
  }

  // MARK: - Fonts

  private static var bundledFontsRegistered = false
  private static let bundledFontFiles = [
    "Sulekha-Regular", "Sulekha2022-Regular", "Sulekha1971-Regular",
    "Gayathri-Regular", "Gayathri-Bold",
    "Manjari-Regular", "Manjari-Bold",
    "NotoSansMalayalam-Regular", "NotoSansMalayalam-Bold",
    "NotoSerifMalayalam-Regular", "NotoSerifMalayalam-Bold",
    "Inconsolata-Regular", "Inconsolata-Bold",
    "NotoSans-Regular", "NotoSans-Bold",
  ]

  /// Registers all bundled SIL Open Font License TTF files once per process.
  private static func registerBundledFonts() {
    if bundledFontsRegistered { return }
    bundledFontsRegistered = true
    for name in bundledFontFiles {
      if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }

  static func mlUIFont(font: MlFont, size: CGFloat, heavy: Bool) -> UIFont {
    registerBundledFonts()
    let name = (heavy ? font.boldPostScriptName : nil) ?? font.regularPostScriptName
    return UIFont(name: name, size: size)
      ?? UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .regular)
  }

  static func latinUIFont(font: LatinFont, size: CGFloat, heavy: Bool) -> UIFont {
    if font != .georgia {
      registerBundledFonts()
    }
    let name = heavy ? font.boldPostScriptName : font.regularPostScriptName
    return UIFont(name: name, size: size)
      ?? UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .regular)
  }

  func mlUIFont(size: CGFloat, strong: Bool = false) -> UIFont {
    Self.mlUIFont(font: mlFont, size: size, heavy: bold || strong)
  }

  func latinUIFont(size: CGFloat, strong: Bool = false) -> UIFont {
    Self.latinUIFont(font: latinFont, size: size, heavy: bold || strong)
  }

  func mlNeedsFakeBold(strong: Bool = false) -> Bool {
    mlFont.needsFakeBold(heavy: bold || strong)
  }

  private enum RunScript {
    case neutral, latin, malayalam
  }

  private static func scriptOf(_ scalar: Unicode.Scalar) -> RunScript {
    let v = scalar.value
    if (v >= 0x0D00 && v <= 0x0D7F) || v == 0x200C || v == 0x200D {
      return .malayalam
    }
    if v == 0x0020 || v == 0x00A0 || v == 0x25CC || v == 0x2026 {
      return .neutral
    }
    return .latin
  }

  /// Builds an attributed string splitting Latin and Malayalam runs into their chosen fonts.
  /// Fake bold stroke thickening applies only to Sulekha Malayalam runs.
  func attributedLabel(
    _ text: String,
    size: CGFloat,
    color: UIColor,
    strong: Bool = false,
    forCoreText: Bool = false
  ) -> NSAttributedString {
    var latinAttrs: [NSAttributedString.Key: Any] = [
      .font: latinUIFont(size: size, strong: strong),
      .foregroundColor: color,
    ]
    var mlAttrs: [NSAttributedString.Key: Any] = [
      .font: mlUIFont(size: size, strong: strong),
      .foregroundColor: color,
    ]
    if forCoreText {
      let ctKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
      latinAttrs[ctKey] = color.cgColor
      mlAttrs[ctKey] = color.cgColor
    }
    if mlNeedsFakeBold(strong: strong) {
      mlAttrs[.strokeColor] = forCoreText ? color.cgColor : color
      mlAttrs[.strokeWidth] = -3.0
    }

    let out = NSMutableAttributedString(string: text, attributes: latinAttrs)
    let scalars = Array(text.unicodeScalars)
    var i = 0
    var utf16Pos = 0
    while i < scalars.count {
      var runScript: RunScript = .neutral
      let runStartUtf16 = utf16Pos
      while i < scalars.count {
        let sc = Self.scriptOf(scalars[i])
        if sc != .neutral {
          if runScript == .neutral {
            runScript = sc
          } else if sc != runScript {
            break
          }
        }
        utf16Pos += scalars[i].utf16.count
        i += 1
      }
      if runScript == .malayalam {
        out.setAttributes(mlAttrs, range: NSRange(location: runStartUtf16, length: utf16Pos - runStartUtf16))
      }
    }
    return out
  }

  // MARK: - Colors

  static func uiColor(_ argb: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255.0,
      green: CGFloat((argb >> 8) & 0xFF) / 255.0,
      blue: CGFloat(argb & 0xFF) / 255.0,
      alpha: 1.0
    )
  }

  static func blend(_ a: UIColor, _ b: UIColor, t: CGFloat) -> UIColor {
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

  struct Palette {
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
    /// Ink for labels sitting directly on the tray background (bare keycap mode).
    var trayInk: UIColor
    var pickerNear: UIColor
    var pickerMid: UIColor
    var pickerFar: UIColor
    var pickerInkNear: UIColor
    var pickerInkFar: UIColor
    var pickerCloseBg: UIColor
    var pickerCloseInk: UIColor

    /// Builds a palette from 19 RGB values in the order of the properties above (excluding `trayInk`).
    init(_ c: [UInt32]) {
      tray = KeyboardSettings.uiColor(c[0])
      topBorder = KeyboardSettings.uiColor(c[1])
      keyBg = KeyboardSettings.uiColor(c[2])
      keyPressed = KeyboardSettings.uiColor(c[3])
      keyShadow = KeyboardSettings.uiColor(c[4])
      specialBg = KeyboardSettings.uiColor(c[5])
      actionBg = KeyboardSettings.uiColor(c[6])
      actionInk = KeyboardSettings.uiColor(c[7])
      accentBg = KeyboardSettings.uiColor(c[8])
      accentInk = KeyboardSettings.uiColor(c[9])
      ink = KeyboardSettings.uiColor(c[10])
      mutedInk = KeyboardSettings.uiColor(c[11])
      trayInk = ink
      pickerNear = KeyboardSettings.uiColor(c[12])
      pickerMid = KeyboardSettings.uiColor(c[13])
      pickerFar = KeyboardSettings.uiColor(c[14])
      pickerInkNear = KeyboardSettings.uiColor(c[15])
      pickerInkFar = KeyboardSettings.uiColor(c[16])
      pickerCloseBg = KeyboardSettings.uiColor(c[17])
      pickerCloseInk = KeyboardSettings.uiColor(c[18])
    }
  }

  /// Theme palette overlaid with any custom background and keycap colors for the current mode.
  func palette(dark: Bool) -> Palette {
    var p = Self.palette(theme: theme, dark: dark)
    let bg = bgColor(dark: dark)
    if bg != 0 {
      let on = KeyboardColors.contrastInk(bg)
      p.tray = Self.uiColor(bg)
      p.trayInk = Self.uiColor(on)
      p.topBorder = Self.uiColor(KeyboardColors.mix(bg, on, 0.12))
      p.keyShadow = Self.uiColor(KeyboardColors.mix(bg, KeyboardColors.black, 0.2))
    }
    let key = keyColor(dark: dark)
    if key != 0 {
      let on = KeyboardColors.contrastInk(key)
      p.keyBg = Self.uiColor(key)
      p.ink = Self.uiColor(on)
      p.mutedInk = Self.uiColor(KeyboardColors.mix(on, key, 0.42))
      p.specialBg = Self.uiColor(KeyboardColors.mix(key, on, 0.1))
      p.keyPressed = Self.uiColor(KeyboardColors.mix(key, on, 0.22))
    }
    return p
  }

  /// The colors of a theme; the same values as the Android keyboard.
  static func palette(theme: Theme, dark: Bool) -> Palette {
    switch (theme, dark) {
    case (.slate, true):
      return Palette([
        0x101418, 0x232B33, 0x222A32, 0x34404B, 0x090C0F, 0x191F26, 0x4FB8AC, 0x0B1F1D,
        0x4FB8AC, 0x0B1F1D, 0xE8EDF1, 0x8B98A5, 0x2F5F60, 0x26323B, 0x171D23, 0xD9F5F0,
        0x9FB0BD, 0x26303A, 0x8FE0D5,
      ])
    case (.slate, false):
      return Palette([
        0xDDE3E8, 0xCBD3DA, 0xFBFCFD, 0xCFD8DF, 0xB4BEC7, 0xC9D2D9, 0x1F3A44, 0xF4FAFA,
        0x2A9D8F, 0xFFFFFF, 0x18242C, 0x5E6C78, 0xBFE6E0, 0xE4EBEF, 0xBCC7D0, 0x18242C,
        0x18242C, 0x1F3A44, 0xF4FAFA,
      ])
    case (.laterite, true):
      return Palette([
        0x1C1210, 0x3A2520, 0x33211D, 0x4A302A, 0x120B09, 0x271916, 0xD9A441, 0x2A1408,
        0xD9A441, 0x2A1408, 0xF6EBE2, 0xB39C90, 0x7A3F2C, 0x45291F, 0x251714, 0xFFE9C2,
        0xCBB3A6, 0x3A2520, 0xF0C777,
      ])
    case (.laterite, false):
      return Palette([
        0xEBDCCF, 0xDCC8B8, 0xFFF9F3, 0xE6D2C2, 0xCDB5A3, 0xE0CBBA, 0x8C2F1B, 0xFFF6EC,
        0xC9962C, 0x2A1408, 0x3A1A10, 0x7A5F52, 0xF3D089, 0xF0DFCF, 0xD3BBA8, 0x3A1A10,
        0x3A1A10, 0x8C2F1B, 0xFFF6EC,
      ])
    case (.varamozhi, true):
      return Palette([
        0x141923, 0x283245, 0x252E3F, 0x344056, 0x0D1118, 0x1D2535, 0xE09F3E, 0x16213A,
        0xE09F3E, 0x16213A, 0xF4F1EA, 0x94A3B8, 0x425474, 0x2C384E, 0x1C2433, 0xFCE6BA,
        0xA8B6CA, 0x2D384D, 0xEBC27A,
      ])
    case (.varamozhi, false):
      return Palette([
        0xEAE4DA, 0xD9D1C5, 0xFAF7F2, 0xE2DACD, 0xC8BFB1, 0xDDD5C8, 0x16213A, 0xFAF7F2,
        0xE09F3E, 0x16213A, 0x16213A, 0x647082, 0xF8DFAA, 0xECE3D3, 0xC8BFB0, 0x16213A,
        0x16213A, 0x16213A, 0xFAF7F2,
      ])
    }
  }
}
