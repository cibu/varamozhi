import CoreText
import UIKit

/// How the keyboard looks and which hand it favours.
///
/// The choices are stored in the keyboard extension's own defaults. A sideloaded, unsigned build
/// cannot share storage with its container app (that needs an App Group entitlement), so the
/// settings page lives inside the keyboard itself: touch and hold `#1൧`.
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

  /// The shape drawn behind each key label; `bare` draws the letter alone.
  enum Keycap: Int, CaseIterable {
    case circle, square, rect, bare
  }

  enum Font: Int, CaseIterable {
    case system, serif, manjari, chilanka
  }

  var theme: Theme = .varamozhi
  var keycap: Keycap = .circle
  var font: Font = .system
  var bold = false
  var leftHanded = false

  static func load(from defaults: UserDefaults = .standard) -> KeyboardSettings {
    var s = KeyboardSettings()
    s.theme = Theme(rawValue: defaults.integer(forKey: "theme")) ?? .varamozhi
    s.keycap = Keycap(rawValue: defaults.integer(forKey: "keycap")) ?? .circle
    s.font = Font(rawValue: defaults.integer(forKey: "font")) ?? .system
    s.bold = defaults.bool(forKey: "bold")
    s.leftHanded = defaults.bool(forKey: "left_handed")
    return s
  }

  func save(to defaults: UserDefaults = .standard) {
    defaults.set(theme.rawValue, forKey: "theme")
    defaults.set(keycap.rawValue, forKey: "keycap")
    defaults.set(font.rawValue, forKey: "font")
    defaults.set(bold, forKey: "bold")
    defaults.set(leftHanded, forKey: "left_handed")
  }

  // MARK: - Fonts

  private static var bundledFontsRegistered = false

  /// Makes the bundled Manjari and Chilanka fonts (SIL Open Font License) usable by name.
  private static func registerBundledFonts() {
    if bundledFontsRegistered { return }
    bundledFontsRegistered = true
    for name in ["Manjari-Regular", "Manjari-Bold", "Chilanka-Regular"] {
      if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }

  /// The font for key labels. `strong` asks for the heavier cut used on the page-switch keys.
  func uiFont(size: CGFloat, strong: Bool = false) -> UIFont {
    let heavy = bold || strong
    switch font {
    case .system:
      return UIFont.systemFont(ofSize: size, weight: bold ? .bold : (strong ? .semibold : .regular))
    case .serif:
      // New York for Latin letters, Malayalam Sangam MN for Malayalam.
      let base = UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .regular).fontDescriptor
      let malayalam = UIFontDescriptor(
        name: heavy ? "MalayalamSangamMN-Bold" : "MalayalamSangamMN", size: size)
      let serif = (base.withDesign(.serif) ?? base).addingAttributes([.cascadeList: [malayalam]])
      return UIFont(descriptor: serif, size: size)
    case .manjari:
      Self.registerBundledFonts()
      return UIFont(name: heavy ? "Manjari-Bold" : "Manjari-Regular", size: size)
        ?? UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .regular)
    case .chilanka:
      Self.registerBundledFonts()
      return UIFont(name: "Chilanka-Regular", size: size)
        ?? UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .regular)
    }
  }

  /// Chilanka has no bold cut, so bold is drawn by thickening its strokes.
  var needsFakeBold: Bool { bold && font == .chilanka }

  /// Text attributes for drawing a label in this font and color.
  func textAttributes(size: CGFloat, color: UIColor, strong: Bool = false)
    -> [NSAttributedString.Key: Any]
  {
    var attrs: [NSAttributedString.Key: Any] = [
      .font: uiFont(size: size, strong: strong),
      .foregroundColor: color,
    ]
    if needsFakeBold {
      attrs[.strokeColor] = color
      attrs[.strokeWidth] = -3.0
    }
    return attrs
  }

  // MARK: - Colors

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
    var pickerNear: UIColor
    var pickerMid: UIColor
    var pickerFar: UIColor
    var pickerInkNear: UIColor
    var pickerInkFar: UIColor
    var pickerCloseBg: UIColor
    var pickerCloseInk: UIColor

    /// Builds a palette from 19 RGB values in the order of the properties above.
    init(_ c: [UInt32]) {
      func hex(_ rgb: UInt32) -> UIColor {
        UIColor(
          red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
          green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
          blue: CGFloat(rgb & 0xFF) / 255.0,
          alpha: 1.0
        )
      }
      tray = hex(c[0])
      topBorder = hex(c[1])
      keyBg = hex(c[2])
      keyPressed = hex(c[3])
      keyShadow = hex(c[4])
      specialBg = hex(c[5])
      actionBg = hex(c[6])
      actionInk = hex(c[7])
      accentBg = hex(c[8])
      accentInk = hex(c[9])
      ink = hex(c[10])
      mutedInk = hex(c[11])
      pickerNear = hex(c[12])
      pickerMid = hex(c[13])
      pickerFar = hex(c[14])
      pickerInkNear = hex(c[15])
      pickerInkFar = hex(c[16])
      pickerCloseBg = hex(c[17])
      pickerCloseInk = hex(c[18])
    }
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
