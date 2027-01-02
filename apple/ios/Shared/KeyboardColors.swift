import Foundation

/// Shared typing priority (used by word-end form selection and glide ranking; wire codes are
/// persisted inside `VM1-...` look codes, matching Android `FormChooser.Priority`).
enum TypingPriority: Int, CaseIterable, Equatable, Hashable, Codable {
  case auto = 0
  case mozhi = 1
  case natural = 2

  var code: Int { rawValue }

  var title: String {
    switch self {
    case .auto: return "Auto"
    case .mozhi: return "Mozhi"
    case .natural: return "Natural"
    }
  }

  static func fromCode(_ code: Int) -> TypingPriority {
    if code == mozhi.code { return .mozhi }
    if code == natural.code { return .natural }
    return .auto
  }
}

/// The 12 built-in themes matching Android `v1.65.13` `KeyboardSettings.THEME_*` wire indices.
enum ThemeId: Int, CaseIterable, Equatable, Hashable, Codable {
  case ivory = 0
  case slate = 1
  case laterite = 2
  case sky = 3
  case sage = 4
  case lavender = 5
  case rose = 6
  case sand = 7
  case aqua = 8
  case citrus = 9
  case cloud = 10
  case peach = 11

  static let count = 12
  static let names = [
    "Ivory", "Slate", "Laterite", "Sky", "Sage", "Lavender",
    "Rose", "Sand", "Aqua", "Citrus", "Cloud", "Peach",
  ]

  var title: String {
    Self.names[rawValue]
  }
}

/// The 11 independent custom color target slots (each stores separate light & dark overrides;
/// `0` keeps the active theme's color), matching Android `v1.65.13` `KeyboardSettings.COLOR_*`.
enum ColorSlot: Int, CaseIterable, Equatable, Hashable, Codable {
  case keys = 0
  case special = 1
  case back = 2
  case enter = 3
  case accent = 4
  case text = 5
  case bar = 6
  case indicator = 7
  case candNear = 8
  case candFar = 9
  case shadow = 10

  static let count = 11
  static let names = [
    "Keys", "Special", "Back", "Enter", "Accent", "Text",
    "Bar", "Indicator", "Cand 1", "Cand 2", "Shadow",
  ]

  var title: String {
    Self.names[rawValue]
  }
}

/// Long-press speed options (device-local; omitted from `VM1-...` look codes).
enum LongPressSpeed: Int, CaseIterable, Equatable, Hashable, Codable {
  case short = 0
  case medium = 1
  case long = 2

  static let count = 3
  static let names = ["Short", "Medium", "Long"]

  var title: String { Self.names[rawValue] }

  var pickerDelayMs: Int {
    switch self {
    case .short: return 300
    case .medium: return 420
    case .long: return 540
    }
  }

  var popupDelayMs: Int {
    switch self {
    case .short: return 240
    case .medium: return 320
    case .long: return 400
    }
  }

  var switcherDelayMs: Int {
    switch self {
    case .short: return 440
    case .medium: return 600
    case .long: return 720
    }
  }
}

/// Pure-Foundation Malayalam font metadata and optical size multipliers across all 10 iOS fonts.
/// Wire indices `0...7` match Android `v1.65.13` `KeyboardSettings.ML_*` byte-for-byte; iOS-extra
/// historical Sulekha variants occupy `8` and `9` inside the 4-bit `VM1` font slot (`0...15`).
struct MlFontSpec: Equatable {
  let index: Int
  let title: String
  let regularPostScriptName: String
  let boldPostScriptName: String?
  let regularFileName: String
  let boldFileName: String?
  let regularOpticalScale: Float
  let boldOpticalScale: Float

  var needsFakeBoldWhenHeavy: Bool { boldPostScriptName == nil }

  static let all: [MlFontSpec] = [
    MlFontSpec(
      index: 0, title: "സുലേഖ", regularPostScriptName: "Sulekha", boldPostScriptName: nil,
      regularFileName: "Sulekha-Regular", boldFileName: nil,
      regularOpticalScale: 1.000, boldOpticalScale: 1.000),
    MlFontSpec(
      index: 1, title: "ഗായത്രി", regularPostScriptName: "Gayathri-Regular",
      boldPostScriptName: "Gayathri-Bold", regularFileName: "Gayathri-Regular",
      boldFileName: "Gayathri-Bold", regularOpticalScale: 1.070, boldOpticalScale: 1.070),
    MlFontSpec(
      index: 2, title: "അനേക്", regularPostScriptName: "AnekMalayalam-Regular",
      boldPostScriptName: "AnekMalayalam-Bold", regularFileName: "AnekMalayalam-Regular",
      boldFileName: "AnekMalayalam-Bold", regularOpticalScale: 0.994, boldOpticalScale: 0.981),
    MlFontSpec(
      index: 3, title: "നോട്ടോ സാൻസ്", regularPostScriptName: "NotoSansMalayalam-Regular",
      boldPostScriptName: "NotoSansMalayalam-Bold", regularFileName: "NotoSansMalayalam-Regular",
      boldFileName: "NotoSansMalayalam-Bold", regularOpticalScale: 0.944, boldOpticalScale: 0.929),
    MlFontSpec(
      index: 4, title: "നോട്ടോ സെരിഫ്", regularPostScriptName: "NotoSerifMalayalam-Regular",
      boldPostScriptName: "NotoSerifMalayalam-Bold", regularFileName: "NotoSerifMalayalam-Regular",
      boldFileName: "NotoSerifMalayalam-Bold", regularOpticalScale: 0.965, boldOpticalScale: 0.957),
    MlFontSpec(
      index: 5, title: "ബെയ്\u{200C}ലി", regularPostScriptName: "Bailey-Regular",
      boldPostScriptName: nil, regularFileName: "Bailey-Regular", boldFileName: nil,
      regularOpticalScale: 1.115, boldOpticalScale: 1.115),
    MlFontSpec(
      index: 6, title: "എഴുത്ത്", regularPostScriptName: "RITEzhuthu-Regular",
      boldPostScriptName: nil, regularFileName: "RITEzhuthu-Regular", boldFileName: nil,
      regularOpticalScale: 1.195, boldOpticalScale: 1.195),
    MlFontSpec(
      index: 7, title: "നൂപുരം", regularPostScriptName: "Nupuram-Regular",
      boldPostScriptName: "Nupuram-Bold", regularFileName: "Nupuram-Regular",
      boldFileName: "Nupuram-Bold", regularOpticalScale: 0.855, boldOpticalScale: 0.815),
    MlFontSpec(
      index: 8, title: "സുലേഖ 2022", regularPostScriptName: "Sulekha2022",
      boldPostScriptName: nil, regularFileName: "Sulekha2022-Regular", boldFileName: nil,
      regularOpticalScale: 1.000, boldOpticalScale: 1.000),
    MlFontSpec(
      index: 9, title: "സുലേഖ 1971", regularPostScriptName: "Sulekha1971",
      boldPostScriptName: nil, regularFileName: "Sulekha1971-Regular", boldFileName: nil,
      regularOpticalScale: 1.000, boldOpticalScale: 1.000),
  ]

  static let count = all.count
  static let androidCount = 8

  static func spec(at index: Int) -> MlFontSpec {
    (index >= 0 && index < all.count) ? all[index] : all[0]
  }

  static func opticalScale(font index: Int, heavy: Bool) -> Float {
    let s = spec(at: index)
    return heavy ? s.boldOpticalScale : s.regularOpticalScale
  }

  static func needsFakeBold(font index: Int, heavy: Bool) -> Bool {
    heavy && spec(at: index).needsFakeBoldWhenHeavy
  }
}

/// Pure-Foundation Latin font metadata and optical size multipliers across all 4 Latin fonts.
/// Wire indices `0...2` match Android `v1.65.13` (`0 = Inconsolata`, `1 = Georgia` [Gelasio on
/// Android], `2 = Noto Sans`); bundled `Gelasio` occupies `3` inside the 2-bit `VM1` field.
struct LatinFontSpec: Equatable {
  let index: Int
  let title: String
  let regularPostScriptName: String
  let boldPostScriptName: String
  let regularFileName: String?
  let boldFileName: String?
  let regularOpticalScale: Float
  let boldOpticalScale: Float

  static let all: [LatinFontSpec] = [
    LatinFontSpec(
      index: 0, title: "Inconsolata", regularPostScriptName: "Inconsolata-Regular",
      boldPostScriptName: "Inconsolata-Bold", regularFileName: "Inconsolata-Regular",
      boldFileName: "Inconsolata-Bold", regularOpticalScale: 1.000, boldOpticalScale: 0.999),
    LatinFontSpec(
      index: 1, title: "Georgia", regularPostScriptName: "Georgia",
      boldPostScriptName: "Georgia-Bold", regularFileName: nil, boldFileName: nil,
      regularOpticalScale: 0.910, boldOpticalScale: 0.909),
    LatinFontSpec(
      index: 2, title: "Noto Sans", regularPostScriptName: "NotoSans-Regular",
      boldPostScriptName: "NotoSans-Bold", regularFileName: "NotoSans-Regular",
      boldFileName: "NotoSans-Bold", regularOpticalScale: 0.869, boldOpticalScale: 0.861),
    LatinFontSpec(
      index: 3, title: "Gelasio", regularPostScriptName: "Gelasio-Regular",
      boldPostScriptName: "Gelasio-Bold", regularFileName: "Gelasio-Regular",
      boldFileName: "Gelasio-Bold", regularOpticalScale: 0.910, boldOpticalScale: 0.909),
  ]

  static let count = all.count
  static let androidCount = 3

  static func spec(at index: Int) -> LatinFontSpec {
    (index >= 0 && index < all.count) ? all[index] : all[0]
  }

  static func opticalScale(font index: Int, heavy: Bool) -> Float {
    let s = spec(at: index)
    return heavy ? s.boldOpticalScale : s.regularOpticalScale
  }
}

/// Complete 30-color resolved ARGB keyboard palette matching Android `v1.65.13`
/// `KeyboardSettings.Palette` across all 12 built-in themes (24 light/dark palettes, WCAG AA)
/// plus all 11 independent custom color slots.
struct KeyboardPalette: Equatable {
  var tray: UInt32
  var topBorder: UInt32
  var keyBg: UInt32
  var keyPressed: UInt32
  var keyShadow: UInt32
  var specialBg: UInt32
  var specialInk: UInt32
  var actionBg: UInt32
  var actionInk: UInt32
  var accentBg: UInt32
  var accentInk: UInt32
  var ink: UInt32
  var mutedInk: UInt32
  /// Ink for labels that sit straight on the background (bare/no-keycap mode).
  var trayInk: UInt32
  /// Muted ink guaranteed >= 4.5:1 against `tray` (slider values, footnotes, headers).
  var trayMutedInk: UInt32
  /// Suggest bar strip background, label ink, and scroll/candidate-count indicator colors.
  var barBg: UInt32
  var barInk: UInt32
  var barMutedInk: UInt32
  var indicator: UInt32
  var indicatorTrack: UInt32
  var popupBg: UInt32
  var popupBorder: UInt32
  var popupSelect: UInt32
  var pickerNear: UInt32
  var pickerMid: UInt32
  var pickerFar: UInt32
  var pickerInkNear: UInt32
  var pickerInkFar: UInt32
  var pickerCloseBg: UInt32
  var pickerCloseInk: UInt32

  /// Returns the resolved on-screen ARGB color for `slot`.
  func color(for slot: ColorSlot) -> UInt32 {
    switch slot {
    case .keys: return keyBg
    case .special: return specialBg
    case .back: return tray
    case .enter: return actionBg
    case .accent: return accentBg
    case .text: return ink
    case .bar: return barBg
    case .indicator: return indicator
    case .candNear: return pickerNear
    case .candFar: return pickerFar
    case .shadow: return keyShadow
    }
  }

  private static func make(
    dark: Bool,
    _ tray: UInt32, _ topBorder: UInt32, _ keyBg: UInt32, _ keyPressed: UInt32,
    _ keyShadow: UInt32, _ specialBg: UInt32, _ actionBg: UInt32, _ actionInk: UInt32,
    _ accentBg: UInt32, _ accentInk: UInt32, _ ink: UInt32, _ mutedInk: UInt32,
    _ popupBg: UInt32, _ popupBorder: UInt32, _ popupSelect: UInt32,
    _ pickerNear: UInt32, _ pickerMid: UInt32, _ pickerFar: UInt32,
    _ pickerInkNear: UInt32, _ pickerInkFar: UInt32,
    _ pickerCloseBg: UInt32, _ pickerCloseInk: UInt32
  ) -> KeyboardPalette {
    let trayInk = ink
    let trayMutedInk = KeyboardColors.mutedContrastInk(fg: trayInk, bg: tray, mixFrac: 0.24)
    let specialInk = ink
    let barBg = KeyboardColors.mix(tray, trayInk, dark ? 0.05 : 0.03)
    let barInk = trayInk
    let barMutedInk = KeyboardColors.mutedContrastInk(fg: trayInk, bg: barBg, mixFrac: 0.24)
    let indicatorTrack = KeyboardColors.mix(tray, trayInk, dark ? 0.14 : 0.08)
    let indicator = KeyboardColors.mix(trayInk, accentBg, 0.45)
    return KeyboardPalette(
      tray: tray, topBorder: topBorder, keyBg: keyBg, keyPressed: keyPressed,
      keyShadow: keyShadow, specialBg: specialBg, specialInk: specialInk,
      actionBg: actionBg, actionInk: actionInk, accentBg: accentBg, accentInk: accentInk,
      ink: ink, mutedInk: mutedInk, trayInk: trayInk, trayMutedInk: trayMutedInk,
      barBg: barBg, barInk: barInk, barMutedInk: barMutedInk,
      indicator: indicator, indicatorTrack: indicatorTrack,
      popupBg: popupBg, popupBorder: popupBorder, popupSelect: popupSelect,
      pickerNear: pickerNear, pickerMid: pickerMid, pickerFar: pickerFar,
      pickerInkNear: pickerInkNear, pickerInkFar: pickerInkFar,
      pickerCloseBg: pickerCloseBg, pickerCloseInk: pickerCloseInk
    )
  }

  /// Base palette for one of the 12 built-in themes in light or dark mode (24 WCAG AA palettes).
  static func base(theme: ThemeId, dark: Bool) -> KeyboardPalette {
    base(themeIndex: theme.rawValue, dark: dark)
  }

  static func base(themeIndex: Int, dark: Bool) -> KeyboardPalette {
    switch themeIndex {
    case ThemeId.slate.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF101418, 0xFF232B33, 0xFF222A32, 0xFF34404B, 0xFF090C0F, 0xFF191F26,
          0xFF4FB8AC, 0xFF0B1F1D, 0xFF4FB8AC, 0xFF0B1F1D, 0xFFE8EDF1, 0xFF8B98A5,
          0xFF2A333C, 0xFF3E4A56, 0xFF4FB8AC, 0xFF2F5F60, 0xFF26323B, 0xFF171D23,
          0xFFD9F5F0, 0xFF9FB0BD, 0xFF26303A, 0xFF8FE0D5)
      }
      return make(
        dark: false,
        0xFFDDE3E8, 0xFFCBD3DA, 0xFFFBFCFD, 0xFFCFD8DF, 0xFFB4BEC7, 0xFFC9D2D9,
        0xFF1F3A44, 0xFFF4FAFA, 0xFF1F7A70, 0xFFFFFFFF, 0xFF18242C, 0xFF5E6C78,
        0xFFFFFFFF, 0xFFB4BEC7, 0xFF1F7A70, 0xFFBFE6E0, 0xFFE4EBEF, 0xFFBCC7D0,
        0xFF18242C, 0xFF18242C, 0xFF1F3A44, 0xFFF4FAFA)
    case ThemeId.laterite.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF1C1210, 0xFF3A2520, 0xFF33211D, 0xFF4A302A, 0xFF120B09, 0xFF271916,
          0xFFD9A441, 0xFF2A1408, 0xFFD9A441, 0xFF2A1408, 0xFFF6EBE2, 0xFFB39C90,
          0xFF3D2823, 0xFF5A3D35, 0xFFD9A441, 0xFF7A3F2C, 0xFF45291F, 0xFF251714,
          0xFFFFE9C2, 0xFFCBB3A6, 0xFF3A2520, 0xFFF0C777)
      }
      return make(
        dark: false,
        0xFFEBDCCF, 0xFFDCC8B8, 0xFFFFF9F3, 0xFFE6D2C2, 0xFFCDB5A3, 0xFFE0CBBA,
        0xFF8C2F1B, 0xFFFFF6EC, 0xFFC9962C, 0xFF2A1408, 0xFF3A1A10, 0xFF7A5F52,
        0xFFFFFFFF, 0xFFCDB5A3, 0xFFC9962C, 0xFFF3D089, 0xFFF0DFCF, 0xFFD3BBA8,
        0xFF3A1A10, 0xFF3A1A10, 0xFF8C2F1B, 0xFFFFF6EC)
    case ThemeId.sky.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF0F1824, 0xFF223349, 0xFF1C2B3E, 0xFF2C415C, 0xFF090F17, 0xFF152233,
          0xFF6FB1F0, 0xFF0B1929, 0xFF6FB1F0, 0xFF0B1929, 0xFFEAF3FC, 0xFF8FAAC6,
          0xFF24364E, 0xFF395273, 0xFF6FB1F0, 0xFF274A70, 0xFF1E3249, 0xFF15202E,
          0xFFE0F0FF, 0xFFA1BAD3, 0xFF23364D, 0xFF9ACBF7)
      }
      return make(
        dark: false,
        0xFFD7E6F5, 0xFFC0D6EC, 0xFFF5FAFF, 0xFFC5DCF2, 0xFFA9C4DF, 0xFFC2D8EE,
        0xFF1F4E7A, 0xFFF5FAFF, 0xFF2B6CB0, 0xFFFFFFFF, 0xFF13293D, 0xFF4B6680,
        0xFFFFFFFF, 0xFFA9C4DF, 0xFF2B6CB0, 0xFFB8DAF8, 0xFFDDECF9, 0xFFB8CFE5,
        0xFF13293D, 0xFF13293D, 0xFF1F4E7A, 0xFFF5FAFF)
    case ThemeId.sage.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF0F1B13, 0xFF22392A, 0xFF1B2F22, 0xFF2B4735, 0xFF09110C, 0xFF15251B,
          0xFF73C991, 0xFF0B2113, 0xFF73C991, 0xFF0B2113, 0xFFEBF7EE, 0xFF8FB09A,
          0xFF233B2C, 0xFF385B45, 0xFF73C991, 0xFF265338, 0xFF1D3627, 0xFF142219,
          0xFFDFF7E6, 0xFFA1BEA9, 0xFF223A2B, 0xFF9BE0B3)
      }
      return make(
        dark: false,
        0xFFD8EBD9, 0xFFC0DCC2, 0xFFF5FBF5, 0xFFC5E1C7, 0xFFA8C9AB, 0xFFC3DFC6,
        0xFF215233, 0xFFF5FBF5, 0xFF2F7D4C, 0xFFFFFFFF, 0xFF152E1E, 0xFF4C6B57,
        0xFFFFFFFF, 0xFFA8C9AB, 0xFF2F7D4C, 0xFFB9E3BE, 0xFFDDF0DF, 0xFFB9D4BC,
        0xFF152E1E, 0xFF152E1E, 0xFF215233, 0xFFF5FBF5)
    case ThemeId.lavender.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF161221, 0xFF2E2542, 0xFF261E38, 0xFF392E52, 0xFF0E0B15, 0xFF1E172C,
          0xFFB394F0, 0xFF190E2E, 0xFFB394F0, 0xFF190E2E, 0xFFF3EFFC, 0xFFA79BC2,
          0xFF302646, 0xFF4A3B69, 0xFFB394F0, 0xFF453170, 0xFF2C2242, 0xFF1B1529,
          0xFFECE3FF, 0xFFB5AACB, 0xFF2F2544, 0xFFCBB5F7)
      }
      return make(
        dark: false,
        0xFFE4DCF2, 0xFFD1C5E8, 0xFFFAF8FF, 0xFFD6CBEB, 0xFFBCB0D6, 0xFFD3C7E9,
        0xFF473173, 0xFFFAF8FF, 0xFF6B4FA3, 0xFFFFFFFF, 0xFF261A3D, 0xFF5F5178,
        0xFFFFFFFF, 0xFFBCB0D6, 0xFF6B4FA3, 0xFFD3C1F5, 0xFFE8E0F7, 0xFFC9BDD9,
        0xFF261A3D, 0xFF261A3D, 0xFF473173, 0xFFFAF8FF)
    case ThemeId.rose.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF201216, 0xFF40252C, 0xFF351E24, 0xFF4F2E37, 0xFF140B0E, 0xFF2A171C,
          0xFFF094AC, 0xFF2E0D16, 0xFFF094AC, 0xFF2E0D16, 0xFFFCF0F3, 0xFFC29BA5,
          0xFF42262E, 0xFF633B46, 0xFFF094AC, 0xFF6B2E40, 0xFF3F222B, 0xFF26151A,
          0xFFFFE3EA, 0xFFCBAAB2, 0xFF40252D, 0xFFF7B5C6)
      }
      return make(
        dark: false,
        0xFFF4DCE2, 0xFFE8C5CE, 0xFFFFF8FA, 0xFFECCBD4, 0xFFD6B0BA, 0xFFEAC8D1,
        0xFF7A2840, 0xFFFFF8FA, 0xFFA83E5C, 0xFFFFFFFF, 0xFF3B1520, 0xFF784E5A,
        0xFFFFFFFF, 0xFFD6B0BA, 0xFFA83E5C, 0xFFF7C1D0, 0xFFF9E1E8, 0xFFDBBCC5,
        0xFF3B1520, 0xFF3B1520, 0xFF7A2840, 0xFFFFF8FA)
    case ThemeId.sand.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF161918, 0xFF2C3230, 0xFF242A28, 0xFF363F3C, 0xFF0E100F, 0xFF1D2220,
          0xFF7EB4C0, 0xFF102226, 0xFF7EB4C0, 0xFF102226, 0xFFF2EDE6, 0xFFA3ADA9,
          0xFF2D3432, 0xFF454F4C, 0xFF7EB4C0, 0xFF2D4F57, 0xFF263433, 0xFF1B1F1E,
          0xFFE3F4F7, 0xFFB8C0BC, 0xFF2B3332, 0xFFA4D1DB)
      }
      return make(
        dark: false,
        0xFFEAE0D2, 0xFFD9CCBC, 0xFFFBF8F3, 0xFFE2D1C2, 0xFFC8B9A6, 0xFFE1D2C3,
        0xFF27444C, 0xFFF5FBFB, 0xFF3E636C, 0xFFFFFFFF, 0xFF1F2E32, 0xFF54676C,
        0xFFFFFFFF, 0xFFC8B9A6, 0xFF3E636C, 0xFFC6DFE2, 0xFFEDE5DA, 0xFFD4C5B4,
        0xFF1F2E32, 0xFF1F2E32, 0xFF27444C, 0xFFF5FBFB)
    case ThemeId.aqua.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF0D1A1C, 0xFF1E383C, 0xFF172D31, 0xFF24454B, 0xFF081112, 0xFF122326,
          0xFF6FD0DC, 0xFF092125, 0xFF6FD0DC, 0xFF092125, 0xFFE8F8FA, 0xFF8CB3B8,
          0xFF1F3B40, 0xFF315960, 0xFF6FD0DC, 0xFF1E5159, 0xFF18373C, 0xFF122124,
          0xFFDCF8FB, 0xFF9EC2C7, 0xFF1E3A3F, 0xFF98E3EC)
      }
      return make(
        dark: false,
        0xFFCBE8EC, 0xFFB1D8DE, 0xFFF3FCFC, 0xFFB8E0E6, 0xFF9BC5CC, 0xFFB5DCE2,
        0xFF144B54, 0xFFF3FCFC, 0xFF1E6D79, 0xFFFFFFFF, 0xFF0E2B30, 0xFF41686F,
        0xFFFFFFFF, 0xFF9BC5CC, 0xFF1E6D79, 0xFFAEE4EA, 0xFFD9F0F3, 0xFFB2D4DA,
        0xFF0E2B30, 0xFF0E2B30, 0xFF144B54, 0xFFF3FCFC)
    case ThemeId.citrus.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF171A12, 0xFF303624, 0xFF242B1D, 0xFF35402A, 0xFF0E100B, 0xFF1B261E,
          0xFFF0D278, 0xFF261E07, 0xFFF0D278, 0xFF261E07, 0xFFF5F4E8, 0xFFAAB39A,
          0xFF2C3524, 0xFF445137, 0xFFF0D278, 0xFF3B5943, 0xFF2C3A28, 0xFF1C2117,
          0xFFFFF4CE, 0xFFB8C2A8, 0xFF2A3628, 0xFFF8E29E)
      }
      return make(
        dark: false,
        0xFFF7E9C0, 0xFFE5D49F, 0xFFF6FCF8, 0xFFD2EADC, 0xFFC8BC92, 0xFFCCE8D8,
        0xFF1D4D38, 0xFFF6FCF8, 0xFF2B6B4F, 0xFFFFFFFF, 0xFF1B2B1E, 0xFF4E6352,
        0xFFFFFFFF, 0xFFC8BC92, 0xFF2B6B4F, 0xFFFFE69E, 0xFFE3F2E9, 0xFFC4DFCE,
        0xFF1B2B1E, 0xFF1B2B1E, 0xFF1D4D38, 0xFFF6FCF8)
    case ThemeId.cloud.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF141622, 0xFF2B2F45, 0xFF232436, 0xFF34354F, 0xFF0C0D15, 0xFF292134,
          0xFFA9B7F2, 0xFF121833, 0xFFA9B7F2, 0xFF121833, 0xFFF5F1F8, 0xFFA3A2BD,
          0xFF2C2D42, 0xFF444563, 0xFFA9B7F2, 0xFF4A3A5E, 0xFF2C2E47, 0xFF191B29,
          0xFFF9E6F0, 0xFFB3B2CC, 0xFF2B2D45, 0xFFC7D1F8)
      }
      return make(
        dark: false,
        0xFFDAE2F0, 0xFFC3CEE2, 0xFFFCF5F8, 0xFFE6CEDA, 0xFFB3BED1, 0xFFE7CEDF,
        0xFF323D70, 0xFFFCF5F8, 0xFF4A5899, 0xFFFFFFFF, 0xFF1E233C, 0xFF555D7A,
        0xFFFFFFFF, 0xFFB3BED1, 0xFF4A5899, 0xFFF2D3E1, 0xFFE0E9F5, 0xFFC4D0E3,
        0xFF1E233C, 0xFF1E233C, 0xFF323D70, 0xFFFCF5F8)
    case ThemeId.peach.rawValue:
      if dark {
        return make(
          dark: true,
          0xFF201410, 0xFF402921, 0xFF34211B, 0xFF4C3128, 0xFF140C09, 0xFF2A1A15,
          0xFFF6A984, 0xFF2E1108, 0xFFF6A984, 0xFF2E1108, 0xFFFCF1EB, 0xFFC2A195,
          0xFF412A22, 0xFF624034, 0xFFF6A984, 0xFF6B3B28, 0xFF3E261D, 0xFF251712,
          0xFFFFE8DA, 0xFFCCAFA4, 0xFF402921, 0xFFFBC4A8)
      }
      return make(
        dark: false,
        0xFFF8D3C2, 0xFFE9BCA8, 0xFFFFF7F2, 0xFFF4C0AA, 0xFFD6A692, 0xFFF4C1AC,
        0xFF7C2D22, 0xFFFFF7F2, 0xFFAF4536, 0xFFFFFFFF, 0xFF3A1A13, 0xFF765046,
        0xFFFFFFFF, 0xFFD6A692, 0xFFAF4536, 0xFFFEC79B, 0xFFFCE0D2, 0xFFE4B9A6,
        0xFF3A1A13, 0xFF3A1A13, 0xFF7C2D22, 0xFFFFF7F2)
    default: // ThemeId.ivory (0)
      if dark {
        return make(
          dark: true,
          0xFF141923, 0xFF283245, 0xFF252E3F, 0xFF344056, 0xFF0D1118, 0xFF1D2535,
          0xFFE09F3E, 0xFF16213A, 0xFFE09F3E, 0xFF16213A, 0xFFF4F1EA, 0xFF94A3B8,
          0xFF2E394E, 0xFF475569, 0xFFE09F3E, 0xFF425474, 0xFF2C384E, 0xFF1C2433,
          0xFFFCE6BA, 0xFFA8B6CA, 0xFF2D384D, 0xFFEBC27A)
      }
      return make(
        dark: false,
        0xFFEAE4DA, 0xFFD9D1C5, 0xFFFAF7F2, 0xFFE2DACD, 0xFFC8BFB1, 0xFFDDD5C8,
        0xFF16213A, 0xFFFAF7F2, 0xFFE09F3E, 0xFF16213A, 0xFF16213A, 0xFF647082,
        0xFFFFFFFF, 0xFFC8BFB1, 0xFFE09F3E, 0xFFF8DFAA, 0xFFECE3D3, 0xFFC8BFB0,
        0xFF16213A, 0xFF16213A, 0xFF16213A, 0xFFFAF7F2)
    }
  }

  /// Resolves a theme palette overlaid with all 11 independent custom color slots from `fields`,
  /// matching Android `KeyboardSettings.fillPalette(Palette, boolean)` in exact override order.
  static func resolved(for fields: LookConfigCodec.Fields, dark: Bool) -> KeyboardPalette {
    var p = base(themeIndex: fields.theme, dark: dark)
    let bg = fields.colorSlot(.back, dark: dark)
    if bg != 0 {
      let on = KeyboardColors.contrastInk(bg)
      p.tray = bg
      p.trayInk = on
      p.trayMutedInk = KeyboardColors.mutedContrastInk(fg: on, bg: bg, mixFrac: 0.24)
      p.topBorder = KeyboardColors.mix(bg, on, 0.12)
      p.keyShadow = KeyboardColors.mix(bg, KeyboardColors.black, 0.2)
      p.barBg = KeyboardColors.mix(bg, on, dark ? 0.05 : 0.03)
      p.barInk = on
      p.barMutedInk = KeyboardColors.mutedContrastInk(fg: on, bg: p.barBg, mixFrac: 0.24)
      p.indicatorTrack = KeyboardColors.mix(bg, on, dark ? 0.14 : 0.08)
      p.indicator = KeyboardColors.mix(on, p.accentBg, 0.45)
    }
    let key = fields.colorSlot(.keys, dark: dark)
    if key != 0 {
      let on = KeyboardColors.contrastInk(key)
      p.keyBg = key
      p.ink = on
      p.specialInk = on
      p.mutedInk = KeyboardColors.mix(on, key, 0.42)
      p.specialBg = KeyboardColors.mix(key, on, 0.1)
      p.keyPressed = KeyboardColors.mix(key, on, 0.22)
    }
    let special = fields.colorSlot(.special, dark: dark)
    if special != 0 {
      p.specialBg = special
      p.specialInk = KeyboardColors.contrastInk(special)
    }
    let enter = fields.colorSlot(.enter, dark: dark)
    if enter != 0 {
      p.actionBg = enter
      p.actionInk = KeyboardColors.contrastInk(enter)
    }
    let accent = fields.colorSlot(.accent, dark: dark)
    if accent != 0 {
      p.accentBg = accent
      p.accentInk = KeyboardColors.contrastInk(accent)
      p.popupSelect = accent
      p.indicator = KeyboardColors.mix(p.trayInk, accent, 0.45)
    }
    let bar = fields.colorSlot(.bar, dark: dark)
    if bar != 0 {
      let onBar = KeyboardColors.contrastInk(bar)
      p.barBg = bar
      p.barInk = onBar
      p.barMutedInk = KeyboardColors.mutedContrastInk(fg: onBar, bg: bar, mixFrac: 0.24)
      p.indicatorTrack = KeyboardColors.mix(bar, onBar, dark ? 0.14 : 0.08)
      p.indicator = KeyboardColors.mix(onBar, p.accentBg, 0.45)
    }
    let text = fields.colorSlot(.text, dark: dark)
    if text != 0 {
      p.ink = text
      p.mutedInk = KeyboardColors.mix(text, p.keyBg, 0.42)
      if special == 0
        || KeyboardColors.contrast(KeyboardColors.luminance(text), KeyboardColors.luminance(special))
          >= 3.0
      {
        p.specialInk = text
      }
      if KeyboardColors.contrast(KeyboardColors.luminance(text), KeyboardColors.luminance(p.tray))
        >= 3.0
      {
        p.trayInk = text
        if bar == 0 {
          p.barInk = text
          p.barMutedInk = KeyboardColors.mutedContrastInk(fg: text, bg: p.barBg, mixFrac: 0.24)
        }
      }
    }
    let indicator = fields.colorSlot(.indicator, dark: dark)
    if indicator != 0 {
      p.indicator = indicator
      p.indicatorTrack = KeyboardColors.mix(indicator, p.barBg, dark ? 0.72 : 0.78)
    }
    let near = fields.colorSlot(.candNear, dark: dark)
    let far = fields.colorSlot(.candFar, dark: dark)
    if near != 0 {
      p.pickerNear = near
      p.pickerInkNear = KeyboardColors.contrastInk(near)
    }
    if far != 0 {
      p.pickerFar = far
      p.pickerInkFar = KeyboardColors.contrastInk(far)
    }
    if near != 0 || far != 0 {
      p.pickerMid = KeyboardColors.mix(p.pickerNear, p.pickerFar, 0.5)
    }
    let shadow = fields.colorSlot(.shadow, dark: dark)
    if shadow != 0 {
      p.keyShadow = shadow
    }
    return p
  }
}

/// Color palette grid, HSL/Hex conversions, WCAG contrast ink helpers, saved-theme helpers, and
/// glide-sign snapping. Plain Foundation arithmetic mirroring Android `v1.65.13`
/// `KeyboardSettings.java` so both phones share the exact same 90 colors, ink pairs, and hex logic.
enum KeyboardColors {
  static let inkDark: UInt32 = 0xFF16213A
  static let inkLight: UInt32 = 0xFFF7F4EE
  static let black: UInt32 = 0xFF000000
  static let white: UInt32 = 0xFFFFFFFF

  static let families = 10
  static let tones = 9

  static let maxSavedThemes = 8
  static let maxThemeNameLen = 18

  /// A user-named custom theme stored on-device as a compact `VM1-...` snapshot.
  struct SavedTheme: Equatable, Hashable, Codable {
    let name: String
    let code: String
  }

  private static let familyHue: [Float] = [0, 38, 4, 24, 44, 130, 172, 208, 236, 282]
  private static let familySat: [Float] = [0, 0.3, 0.62, 0.72, 0.74, 0.4, 0.48, 0.6, 0.5, 0.42]
  private static let toneLight: [Float] = [0.97, 0.92, 0.85, 0.74, 0.6, 0.46, 0.34, 0.23, 0.13]

  private static func javaRound(_ x: Float) -> Int {
    Int(floorf(x + 0.5))
  }

  static func opaqueOrZero(_ color: UInt32) -> UInt32 {
    color == 0 ? 0 : (color | 0xFF000000)
  }

  /// Ink that reads on `color`: theme navy or cream when either reaches 4.5 to 1, else black or white.
  static func contrastInk(_ color: UInt32) -> UInt32 {
    let l = luminance(color)
    let dark = contrast(l, luminance(inkDark))
    let light = contrast(l, luminance(inkLight))
    if max(dark, light) >= 4.5 {
      return dark >= light ? inkDark : inkLight
    }
    return contrast(l, 0) >= contrast(l, 1) ? black : white
  }

  /// Muted foreground guaranteed to reach at least 4.5:1 contrast against `bg`.
  static func mutedContrastInk(fg: UInt32, bg: UInt32, mixFrac: Float) -> UInt32 {
    let bgLum = luminance(bg)
    let c = mix(fg, bg, mixFrac)
    if contrast(luminance(c), bgLum) >= 4.5 {
      return c
    }
    if contrast(luminance(fg), bgLum) >= 4.5 {
      return fg
    }
    return contrastInk(bg)
  }

  /// Contrast ratio of two luminances, from 1 to 21.
  static func contrast(_ l1: Float, _ l2: Float) -> Float {
    (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
  }

  /// Relative luminance, 0 for black to 1 for white.
  static func luminance(_ color: UInt32) -> Float {
    let r = linear(Float((color >> 16) & 0xFF) / 255)
    let g = linear(Float((color >> 8) & 0xFF) / 255)
    let b = linear(Float(color & 0xFF) / 255)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }

  private static func linear(_ c: Float) -> Float {
    if c <= 0.04045 {
      return c / 12.92
    }
    let base: Float = (c + 0.055) / 1.055
    return Float(pow(Double(base), 2.4))
  }

  /// Moves `a` the fraction `t` of the way toward `b`.
  static func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
    let ar = Int((a >> 16) & 0xFF)
    let ag = Int((a >> 8) & 0xFF)
    let ab = Int(a & 0xFF)
    let r = max(0, min(255, ar + javaRound(Float(Int((b >> 16) & 0xFF) - ar) * t)))
    let g = max(0, min(255, ag + javaRound(Float(Int((b >> 8) & 0xFF) - ag) * t)))
    let bl = max(0, min(255, ab + javaRound(Float(Int(b & 0xFF) - ab) * t)))
    return 0xFF000000 | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(bl)
  }

  static func colorOf(family: Int, tone: Int) -> UInt32 {
    let l = toneLight[tone]
    let edge: Float = 1 - abs(2 * l - 1)
    let s = familySat[family] * (0.55 + 0.45 * edge)
    return hsl(hueDeg: familyHue[family], s: s, l: l)
  }

  /// The family holding `color`, or -1 when it is not one of the offered colors.
  static func familyOf(_ color: UInt32) -> Int {
    for f in 0..<families {
      if toneOf(family: f, color: color) >= 0 {
        return f
      }
    }
    return -1
  }

  static func toneOf(family: Int, color: UInt32) -> Int {
    let target = color | 0xFF000000
    for t in 0..<tones {
      if colorOf(family: family, tone: t) == target {
        return t
      }
    }
    return -1
  }

  static func hsl(hueDeg: Float, s: Float, l: Float) -> UInt32 {
    let c = (1 - abs(2 * l - 1)) * s
    let hp =
      (hueDeg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let r: Float
    let g: Float
    let b: Float
    if hp < 1 {
      r = c; g = x; b = 0
    } else if hp < 2 {
      r = x; g = c; b = 0
    } else if hp < 3 {
      r = 0; g = c; b = x
    } else if hp < 4 {
      r = 0; g = x; b = c
    } else if hp < 5 {
      r = x; g = 0; b = c
    } else {
      r = c; g = 0; b = x
    }
    let m = l - c / 2
    let ri = max(0, min(255, javaRound((r + m) * 255)))
    let gi = max(0, min(255, javaRound((g + m) * 255)))
    let bi = max(0, min(255, javaRound((b + m) * 255)))
    return 0xFF000000 | (UInt32(ri) << 16) | (UInt32(gi) << 8) | UInt32(bi)
  }

  /// Converts an opaque ARGB color to `(hueDeg [0,360), sat [0,1], light [0,1])`.
  static func rgbToHsl(_ color: UInt32) -> (hueDeg: Float, sat: Float, light: Float) {
    let r = Float((color >> 16) & 0xFF) / 255
    let g = Float((color >> 8) & 0xFF) / 255
    let b = Float(color & 0xFF) / 255
    let maxV = max(r, max(g, b))
    let minV = min(r, min(g, b))
    let d = maxV - minV
    let l = (maxV + minV) * 0.5
    let h: Float
    let s: Float
    if d < 1e-5 {
      h = 0
      s = 0
    } else {
      s = d / (1 - abs(2 * l - 1))
      if maxV == r {
        h = ((g - b) / d + (g < b ? 6 : 0)) * 60
      } else if maxV == g {
        h = ((b - r) / d + 2) * 60
      } else {
        h = ((r - g) / d + 4) * 60
      }
    }
    let normH = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    return (normH, max(0, min(1, s)), max(0, min(1, l)))
  }

  static func formatHex(_ color: UInt32) -> String {
    String(format: "#%06X", color & 0xFFFFFF)
  }

  /// Parses `#RGB`, `RGB`, `#RRGGBB`, or `RRGGBB`; returns `0` if invalid.
  static func parseHex(_ raw: String?) -> UInt32 {
    guard let raw else { return 0 }
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("#") {
      s = String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if s.count == 3 {
      let chars = Array(s)
      s = String([chars[0], chars[0], chars[1], chars[1], chars[2], chars[2]])
    }
    guard s.count == 6, let rgb = UInt32(s, radix: 16) else { return 0 }
    return 0xFF000000 | (rgb & 0xFFFFFF)
  }

  /// Trims control/whitespace runs and clamps saved theme names to `maxThemeNameLen` (18) chars.
  static func sanitizeThemeName(_ raw: String?) -> String {
    guard let raw else { return "" }
    var out: [Character] = []
    out.reserveCapacity(maxThemeNameLen)
    var prevSpace = true
    for ch in raw {
      if ch == "\t" || ch == "\r" || ch == "\n" || ch.isWhitespace {
        if !prevSpace && out.count < maxThemeNameLen {
          out.append(" ")
          prevSpace = true
        }
      } else if out.count < maxThemeNameLen {
        out.append(ch)
        prevSpace = false
      }
    }
    return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func parseSavedThemes(_ raw: String?) -> [SavedTheme] {
    guard let raw, !raw.isEmpty else { return [] }
    var out: [SavedTheme] = []
    for lineSub in raw.split(separator: "\n", omittingEmptySubsequences: true) {
      if out.count >= maxSavedThemes { break }
      let line = String(lineSub)
      guard let tabIdx = line.firstIndex(of: "\t"),
            tabIdx > line.startIndex,
            line.index(after: tabIdx) < line.endIndex
      else { continue }
      let name = sanitizeThemeName(String(line[..<tabIdx]))
      let code = String(line[line.index(after: tabIdx)...]).trimmingCharacters(
        in: .whitespacesAndNewlines)
      if !name.isEmpty && !code.isEmpty {
        out.append(SavedTheme(name: name, code: code))
      }
    }
    return out
  }

  static func serializeSavedThemes(_ list: [SavedTheme]) -> String {
    var lines: [String] = []
    for st in list.prefix(maxSavedThemes) {
      let name = sanitizeThemeName(st.name)
      let code = st.code.trimmingCharacters(in: .whitespacesAndNewlines)
      if !name.isEmpty && !code.isEmpty {
        lines.append("\(name)\t\(code)")
      }
    }
    return lines.joined(separator: "\n")
  }

  /// Snaps a dragged glide-sign centre Y so the sign's top edge locks flush to `keysTop`
  /// whenever within `snapPx`.
  static func snapGlideCenterY(
    centerY: Float, signHeight: Float, keysTop: Float, snapPx: Float
  ) -> Float {
    let targetCenterY = keysTop + signHeight / 2
    return abs(centerY - targetCenterY) <= snapPx ? targetCenterY : centerY
  }

  /// Centers `signY` vertically inside the open gap between `topBottomPx` and `previewTopPx`
  /// when it would otherwise overlap either edge and the gap fits it.
  static func clampGlideSampleToOpenGap(
    signY: inout Float, signHeight: Float, topBottomPx: Float, previewTopPx: Float, density: Float
  ) {
    let gapTop = topBottomPx + 4 * density
    let gapBot = previewTopPx - 4 * density
    if gapBot - gapTop >= signHeight {
      if signY < gapTop || signY + signHeight > gapBot {
        signY = max(gapTop, min(gapBot - signHeight, (gapTop + gapBot - signHeight) * 0.5))
      }
    }
  }
}

/// Bit-packed Base62 + CRC-8 encoder/decoder (`VM1-...`) shared between Android `v1.65.13` and
/// iPhone so keyboard look and config codes copied over WhatsApp round-trip identically across
/// platforms, including all 12 themes, 11 custom color slots, shadows, stacked gradients, key
/// opacity, split Malayalam/Latin font scales, dedicated number row, Suggest bar, and priority.
enum LookConfigCodec {
  /// Fresh-install default look code (`VM1-39YKkqIUjqnjSJQLLu`, Laterite + Sulekha + Noto Sans).
  static let defaultConfigCode = "VM1-39YKkqIUjqnjSJQLLu"

  static let extraColorCount = 14
  static let extraColorKeys = [
    "special_color_light", "special_color_dark",
    "enter_color_light", "enter_color_dark",
    "accent_color_light", "accent_color_dark",
    "text_color_light", "text_color_dark",
    "bar_color_light", "bar_color_dark",
    "indicator_color_light", "indicator_color_dark",
    "shadow_color_light", "shadow_color_dark",
  ]

  static let themeCount = ThemeId.count
  static let appearanceCount = 3
  static let capCount = KeyGeometry.capCount
  static let mlFontCount = MlFontSpec.count
  static let latinFontCount = LatinFontSpec.count
  static let keyHeightMin = KeyGeometry.keyHeightMin
  static let keyHeightMax = KeyGeometry.keyHeightMax
  static let rowGapMax = KeyGeometry.rowGapMax
  static let bottomGapMax = KeyGeometry.bottomGapMax
  static let fontScaleMin = 70
  static let fontScaleMax = 250
  static let fontScaleDefault = 100
  static let glideAuto = -1
  static let glidePosMax = 1000
  static let glideScaleMin = 60
  static let glideScaleMax = 160
  static let glideScaleDefault = 100

  static let defaultTheme = ThemeId.laterite.rawValue
  static let defaultAppearance = 0
  static let defaultKeycap = KeyGeometry.capRect
  static let defaultMlFont = 0
  static let defaultLatinFont = 2 // Noto Sans (sans-serif matching rounded Sulekha Malayalam)
  static let defaultBold = false
  static let defaultKeyHeightDp = 46
  static let defaultRowGapDp = 15
  static let defaultBottomGapDp = 24
  static let defaultMlFontScale = 140
  static let defaultLatinFontScale = 155
  static let defaultGlideX = 165
  static let defaultGlideY = 554
  static let defaultGlideScale = glideScaleDefault
  static let defaultForceGlobeKey = false
  static let defaultSuggestionBar = true
  static let defaultNumberRow = false

  /// Complete pure-Foundation settings model mirroring Android `v1.65.13` `KeyboardSettings`.
  /// Default initializer (`Fields()`) produces the canonical `VM1` zero-bit wire baseline
  /// (`VM1-4HO`); use `Fields.installDefault()` for fresh-install defaults (`VM1-39YKkqIUjqnjSJQLLu`).
  struct Fields: Equatable {
    var theme: Int = 0
    var appearance: Int = 0
    var keycap: Int = 0
    var mlFont: Int = 0
    var latinFont: Int = 0
    var bold: Bool = false
    var keyHeightDp: Int = 0
    var rowGapDp: Int = -1
    var bottomGapDp: Int = -1
    var mlFontScale: Int = LookConfigCodec.fontScaleDefault
    var latinFontScale: Int = LookConfigCodec.fontScaleDefault
    var keyColorLight: UInt32 = 0
    var keyColorDark: UInt32 = 0
    var bgColorLight: UInt32 = 0
    var bgColorDark: UInt32 = 0
    var candNearLight: UInt32 = 0
    var candNearDark: UInt32 = 0
    var candFarLight: UInt32 = 0
    var candFarDark: UInt32 = 0
    /// 14 extra light/dark color overrides indexed by `LookConfigCodec.extraColorKeys`.
    var extraColors: [UInt32] = [UInt32](repeating: 0, count: LookConfigCodec.extraColorCount)
    var shadowDepth: Int = ShadowDepth.subtle.rawValue
    var shadowDir: Int = ShadowDirection.south
    /// Up to 3 stacked background gradient layers for light and dark mode.
    var bgGradLight: [GradientLayer] = BackgroundSpec.emptyLayers()
    var bgGradDark: [GradientLayer] = BackgroundSpec.emptyLayers()
    /// Keycap fill opacity in percent (`0...100`, `100` = solid default).
    var keyOpacity: Int = BackgroundSpec.defaultKeyOpacity
    var glideX: Int = LookConfigCodec.glideAuto
    var glideY: Int = LookConfigCodec.glideAuto
    var glideScale: Int = LookConfigCodec.glideScaleDefault
    var autoAcceptGlide: Bool = true
    var learnWords: Bool = true
    var typingPriority: TypingPriority = .auto
    var forceGlobeKey: Bool = false
    var suggestionBar: Bool = false
    var numberRow: Bool = false

    // Device-local preferences (omitted from VM1 look codes; preserved across look import & undo/redo).
    var voiceOfflineOnly: Bool = false
    var showTips: Bool = true
    var longPressSpeed: Int = LongPressSpeed.medium.rawValue
    var hapticEnabled: Bool = true
    var keySoundEnabled: Bool = false
    var hasBgImage: Bool = false
    var bgImageVersion: Int64 = 0
    var bgImageOpacity: Int = BackgroundSpec.defaultBgImageOpacity
    var bgImageScale: Int = BackgroundImageScale.crop.rawValue
    var bgImageAvgColor: UInt32 = 0

    init(
      theme: Int = 0,
      appearance: Int = 0,
      keycap: Int = 0,
      mlFont: Int = 0,
      latinFont: Int = 0,
      bold: Bool = false,
      keyHeightDp: Int = 0,
      rowGapDp: Int = -1,
      bottomGapDp: Int = -1,
      mlFontScale: Int = LookConfigCodec.fontScaleDefault,
      latinFontScale: Int = LookConfigCodec.fontScaleDefault,
      keyColorLight: UInt32 = 0,
      keyColorDark: UInt32 = 0,
      bgColorLight: UInt32 = 0,
      bgColorDark: UInt32 = 0,
      candNearLight: UInt32 = 0,
      candNearDark: UInt32 = 0,
      candFarLight: UInt32 = 0,
      candFarDark: UInt32 = 0,
      extraColors: [UInt32] = [UInt32](repeating: 0, count: LookConfigCodec.extraColorCount),
      shadowDepth: Int = ShadowDepth.subtle.rawValue,
      shadowDir: Int = ShadowDirection.south,
      bgGradLight: [GradientLayer] = BackgroundSpec.emptyLayers(),
      bgGradDark: [GradientLayer] = BackgroundSpec.emptyLayers(),
      keyOpacity: Int = BackgroundSpec.defaultKeyOpacity,
      glideX: Int = LookConfigCodec.glideAuto,
      glideY: Int = LookConfigCodec.glideAuto,
      glideScale: Int = LookConfigCodec.glideScaleDefault,
      autoAcceptGlide: Bool = true,
      learnWords: Bool = true,
      typingPriority: TypingPriority = .auto,
      forceGlobeKey: Bool = false,
      suggestionBar: Bool = false,
      numberRow: Bool = false,
      voiceOfflineOnly: Bool = false,
      showTips: Bool = true,
      longPressSpeed: Int = LongPressSpeed.medium.rawValue,
      hapticEnabled: Bool = true,
      keySoundEnabled: Bool = false,
      hasBgImage: Bool = false,
      bgImageVersion: Int64 = 0,
      bgImageOpacity: Int = BackgroundSpec.defaultBgImageOpacity,
      bgImageScale: Int = BackgroundImageScale.crop.rawValue,
      bgImageAvgColor: UInt32 = 0
    ) {
      self.theme = theme
      self.appearance = appearance
      self.keycap = keycap
      self.mlFont = mlFont
      self.latinFont = latinFont
      self.bold = bold
      self.keyHeightDp = keyHeightDp
      self.rowGapDp = rowGapDp
      self.bottomGapDp = bottomGapDp
      self.mlFontScale = mlFontScale
      self.latinFontScale = latinFontScale
      self.keyColorLight = keyColorLight
      self.keyColorDark = keyColorDark
      self.bgColorLight = bgColorLight
      self.bgColorDark = bgColorDark
      self.candNearLight = candNearLight
      self.candNearDark = candNearDark
      self.candFarLight = candFarLight
      self.candFarDark = candFarDark
      var normalizedExtra = [UInt32](repeating: 0, count: LookConfigCodec.extraColorCount)
      for i in 0..<min(LookConfigCodec.extraColorCount, extraColors.count) {
        normalizedExtra[i] = extraColors[i]
      }
      self.extraColors = normalizedExtra
      self.shadowDepth = shadowDepth
      self.shadowDir = shadowDir
      self.bgGradLight = BackgroundSpec.normalizedLayers(bgGradLight)
      self.bgGradDark = BackgroundSpec.normalizedLayers(bgGradDark)
      self.keyOpacity = keyOpacity
      self.glideX = glideX
      self.glideY = glideY
      self.glideScale = glideScale
      self.autoAcceptGlide = autoAcceptGlide
      self.learnWords = learnWords
      self.typingPriority = typingPriority
      self.forceGlobeKey = forceGlobeKey
      self.suggestionBar = suggestionBar
      self.numberRow = numberRow
      self.voiceOfflineOnly = voiceOfflineOnly
      self.showTips = showTips
      self.longPressSpeed = longPressSpeed
      self.hapticEnabled = hapticEnabled
      self.keySoundEnabled = keySoundEnabled
      self.hasBgImage = hasBgImage
      self.bgImageVersion = bgImageVersion
      self.bgImageOpacity = bgImageOpacity
      self.bgImageScale = bgImageScale
      self.bgImageAvgColor = bgImageAvgColor
    }

    /// Canonical zero-bit `VM1` wire baseline (`VM1-4HO`).
    static func wireBase() -> Fields {
      Fields()
    }

    /// Fresh-install default look (`VM1-39YKkqIUjqnjSJQLLu`): Laterite theme, tall rectangle
    /// keycaps, Sulekha 140%, Noto Sans 155%, 46pt keys / 15pt row gap / 24pt bottom space,
    /// left-placed glide sign `(165, 554)`, and Suggest bar enabled.
    static func installDefault() -> Fields {
      Fields(
        theme: LookConfigCodec.defaultTheme,
        appearance: LookConfigCodec.defaultAppearance,
        keycap: LookConfigCodec.defaultKeycap,
        mlFont: LookConfigCodec.defaultMlFont,
        latinFont: LookConfigCodec.defaultLatinFont,
        bold: LookConfigCodec.defaultBold,
        keyHeightDp: LookConfigCodec.defaultKeyHeightDp,
        rowGapDp: LookConfigCodec.defaultRowGapDp,
        bottomGapDp: LookConfigCodec.defaultBottomGapDp,
        mlFontScale: LookConfigCodec.defaultMlFontScale,
        latinFontScale: LookConfigCodec.defaultLatinFontScale,
        glideX: LookConfigCodec.defaultGlideX,
        glideY: LookConfigCodec.defaultGlideY,
        glideScale: LookConfigCodec.defaultGlideScale,
        forceGlobeKey: LookConfigCodec.defaultForceGlobeKey,
        suggestionBar: LookConfigCodec.defaultSuggestionBar,
        numberRow: LookConfigCodec.defaultNumberRow
      )
    }

    mutating func sanitize() {
      theme = Self.clamp(theme, LookConfigCodec.themeCount)
      appearance = Self.clamp(appearance, LookConfigCodec.appearanceCount)
      keycap = Self.clamp(keycap, LookConfigCodec.capCount)
      mlFont = Self.clamp(mlFont, LookConfigCodec.mlFontCount)
      latinFont = Self.clamp(latinFont, LookConfigCodec.latinFontCount)
      if keyHeightDp != KeyGeometry.keyHeightAuto {
        keyHeightDp = max(
          LookConfigCodec.keyHeightMin, min(LookConfigCodec.keyHeightMax, keyHeightDp))
      }
      rowGapDp = rowGapDp < 0 ? KeyGeometry.gapAuto : min(LookConfigCodec.rowGapMax, rowGapDp)
      bottomGapDp =
        bottomGapDp < 0 ? KeyGeometry.gapAuto : min(LookConfigCodec.bottomGapMax, bottomGapDp)
      mlFontScale = max(
        LookConfigCodec.fontScaleMin, min(LookConfigCodec.fontScaleMax, mlFontScale))
      latinFontScale = max(
        LookConfigCodec.fontScaleMin, min(LookConfigCodec.fontScaleMax, latinFontScale))
      keyColorLight = KeyboardColors.opaqueOrZero(keyColorLight)
      keyColorDark = KeyboardColors.opaqueOrZero(keyColorDark)
      bgColorLight = KeyboardColors.opaqueOrZero(bgColorLight)
      bgColorDark = KeyboardColors.opaqueOrZero(bgColorDark)
      candNearLight = KeyboardColors.opaqueOrZero(candNearLight)
      candNearDark = KeyboardColors.opaqueOrZero(candNearDark)
      candFarLight = KeyboardColors.opaqueOrZero(candFarLight)
      candFarDark = KeyboardColors.opaqueOrZero(candFarDark)
      if extraColors.count != LookConfigCodec.extraColorCount {
        var resized = [UInt32](repeating: 0, count: LookConfigCodec.extraColorCount)
        for i in 0..<min(LookConfigCodec.extraColorCount, extraColors.count) {
          resized[i] = extraColors[i]
        }
        extraColors = resized
      }
      for i in 0..<LookConfigCodec.extraColorCount {
        extraColors[i] = KeyboardColors.opaqueOrZero(extraColors[i])
      }
      shadowDepth = Self.clamp(shadowDepth, ShadowDepth.count)
      shadowDir = Self.clamp(shadowDir, ShadowDirection.count)
      bgGradLight = BackgroundSpec.normalizedLayers(bgGradLight)
      bgGradDark = BackgroundSpec.normalizedLayers(bgGradDark)
      keyOpacity = max(0, min(100, keyOpacity))
      bgImageOpacity = max(0, min(100, bgImageOpacity))
      bgImageScale = Self.clamp(bgImageScale, BackgroundImageScale.count)
      bgImageAvgColor = hasBgImage ? KeyboardColors.opaqueOrZero(bgImageAvgColor) : 0
      if glideX < 0 || glideY < 0 {
        glideX = LookConfigCodec.glideAuto
        glideY = LookConfigCodec.glideAuto
      } else {
        glideX = min(LookConfigCodec.glidePosMax, glideX)
        glideY = min(LookConfigCodec.glidePosMax, glideY)
      }
      glideScale = max(
        LookConfigCodec.glideScaleMin, min(LookConfigCodec.glideScaleMax, glideScale))
      longPressSpeed = Self.clamp(longPressSpeed, LongPressSpeed.count)
    }

    private static func clamp(_ value: Int, _ count: Int) -> Int {
      (value < 0 || value >= count) ? 0 : value
    }

    var hasExtraColors: Bool {
      extraColors.contains { $0 != 0 }
    }

    func gradientLayers(dark: Bool) -> [GradientLayer] {
      dark ? bgGradDark : bgGradLight
    }

    func activeGradientCount(dark: Bool) -> Int {
      BackgroundSpec.activeCount(gradientLayers(dark: dark))
    }

    func hasGradient(dark: Bool) -> Bool {
      activeGradientCount(dark: dark) > 0
    }

    var hasAnyGradient: Bool {
      hasGradient(dark: false) || hasGradient(dark: true)
    }

    func hasBackgroundVisual(dark: Bool) -> Bool {
      hasGradient(dark: dark) || (hasBgImage && bgImageOpacity > 0)
    }

    mutating func clearGradients(dark: Bool) {
      if dark {
        bgGradDark = BackgroundSpec.emptyLayers()
      } else {
        bgGradLight = BackgroundSpec.emptyLayers()
      }
    }

    mutating func compactGradients(dark: Bool) {
      if dark {
        bgGradDark = BackgroundSpec.compactLayers(bgGradDark)
      } else {
        bgGradLight = BackgroundSpec.compactLayers(bgGradLight)
      }
    }

    func findMatchingGradientPreset(dark: Bool) -> Int {
      BackgroundSpec.findMatchingPreset(layers: gradientLayers(dark: dark), dark: dark)
    }

    mutating func clearBackgroundImage() {
      hasBgImage = false
      bgImageVersion = 0
      bgImageOpacity = BackgroundSpec.defaultBgImageOpacity
      bgImageScale = BackgroundImageScale.crop.rawValue
      bgImageAvgColor = 0
    }

    var hasCustomThemeOverrides: Bool {
      keyColorLight != 0
        || keyColorDark != 0
        || bgColorLight != 0
        || bgColorDark != 0
        || candNearLight != 0
        || candNearDark != 0
        || candFarLight != 0
        || candFarDark != 0
        || hasExtraColors
        || shadowDepth != ShadowDepth.subtle.rawValue
        || shadowDir != ShadowDirection.south
        || hasAnyGradient
        || keyOpacity != BackgroundSpec.defaultKeyOpacity
    }

    mutating func clearThemeOverrides() {
      keyColorLight = 0
      keyColorDark = 0
      bgColorLight = 0
      bgColorDark = 0
      candNearLight = 0
      candNearDark = 0
      candFarLight = 0
      candFarDark = 0
      extraColors = [UInt32](repeating: 0, count: LookConfigCodec.extraColorCount)
      shadowDepth = ShadowDepth.subtle.rawValue
      shadowDir = ShadowDirection.south
      clearGradients(dark: false)
      clearGradients(dark: true)
      keyOpacity = BackgroundSpec.defaultKeyOpacity
    }

    /// Resets look, layout, and priority back to fresh-install defaults while preserving
    /// learning/auto-accept and device-local behavior toggles.
    mutating func resetToInstallDefault() {
      let d = Self.installDefault()
      theme = d.theme
      appearance = d.appearance
      keycap = d.keycap
      mlFont = d.mlFont
      latinFont = d.latinFont
      bold = d.bold
      keyHeightDp = d.keyHeightDp
      rowGapDp = d.rowGapDp
      bottomGapDp = d.bottomGapDp
      mlFontScale = d.mlFontScale
      latinFontScale = d.latinFontScale
      clearThemeOverrides()
      clearBackgroundImage()
      glideX = d.glideX
      glideY = d.glideY
      glideScale = d.glideScale
      forceGlobeKey = d.forceGlobeKey
      suggestionBar = d.suggestionBar
      numberRow = d.numberRow
      typingPriority = d.typingPriority
    }

    /// True when look, layout, and priority match fresh-install defaults (`VM1-39YKkqIUjqnjSJQLLu`).
    var isInstallDefault: Bool {
      theme == LookConfigCodec.defaultTheme
        && appearance == LookConfigCodec.defaultAppearance
        && keycap == LookConfigCodec.defaultKeycap
        && mlFont == LookConfigCodec.defaultMlFont
        && latinFont == LookConfigCodec.defaultLatinFont
        && bold == LookConfigCodec.defaultBold
        && keyHeightDp == LookConfigCodec.defaultKeyHeightDp
        && rowGapDp == LookConfigCodec.defaultRowGapDp
        && bottomGapDp == LookConfigCodec.defaultBottomGapDp
        && mlFontScale == LookConfigCodec.defaultMlFontScale
        && latinFontScale == LookConfigCodec.defaultLatinFontScale
        && !hasCustomThemeOverrides
        && !hasBgImage
        && glideX == LookConfigCodec.defaultGlideX
        && glideY == LookConfigCodec.defaultGlideY
        && glideScale == LookConfigCodec.defaultGlideScale
        && forceGlobeKey == LookConfigCodec.defaultForceGlobeKey
        && suggestionBar == LookConfigCodec.defaultSuggestionBar
        && numberRow == LookConfigCodec.defaultNumberRow
        && typingPriority == .auto
    }

    /// Copies look, layout, and typing priority from `other` while preserving device-local
    /// privacy and behavior toggles (`learnWords`, `autoAcceptGlide`, `voiceOfflineOnly`,
    /// `showTips`, `longPressSpeed`, `hapticEnabled`, `keySoundEnabled`, background image).
    mutating func copyLookFrom(_ other: Fields) {
      let keepLearn = learnWords
      let keepAutoAccept = autoAcceptGlide
      let keepVoiceOffline = voiceOfflineOnly
      let keepShowTips = showTips
      let keepLongPress = longPressSpeed
      let keepHaptic = hapticEnabled
      let keepSound = keySoundEnabled
      let keepBgImg = hasBgImage
      let keepBgVer = bgImageVersion
      let keepBgOp = bgImageOpacity
      let keepBgScale = bgImageScale
      let keepBgAvg = bgImageAvgColor
      self = other
      learnWords = keepLearn
      autoAcceptGlide = keepAutoAccept
      voiceOfflineOnly = keepVoiceOffline
      showTips = keepShowTips
      longPressSpeed = keepLongPress
      hapticEnabled = keepHaptic
      keySoundEnabled = keepSound
      hasBgImage = keepBgImg
      bgImageVersion = keepBgVer
      bgImageOpacity = keepBgOp
      bgImageScale = keepBgScale
      bgImageAvgColor = keepBgAvg
      sanitize()
    }

    /// Applies only base theme, custom color slots, gradients, key opacity, and shadow settings.
    mutating func applyThemeFrom(_ other: Fields) {
      theme = other.theme
      keyColorLight = other.keyColorLight
      keyColorDark = other.keyColorDark
      bgColorLight = other.bgColorLight
      bgColorDark = other.bgColorDark
      candNearLight = other.candNearLight
      candNearDark = other.candNearDark
      candFarLight = other.candFarLight
      candFarDark = other.candFarDark
      extraColors = other.extraColors
      shadowDepth = other.shadowDepth
      shadowDir = other.shadowDir
      bgGradLight = other.bgGradLight
      bgGradDark = other.bgGradDark
      keyOpacity = other.keyOpacity
      sanitize()
    }

    func sameThemeAs(_ other: Fields) -> Bool {
      theme == other.theme
        && keyColorLight == other.keyColorLight
        && keyColorDark == other.keyColorDark
        && bgColorLight == other.bgColorLight
        && bgColorDark == other.bgColorDark
        && candNearLight == other.candNearLight
        && candNearDark == other.candNearDark
        && candFarLight == other.candFarLight
        && candFarDark == other.candFarDark
        && shadowDepth == other.shadowDepth
        && shadowDir == other.shadowDir
        && keyOpacity == other.keyOpacity
        && extraColors == other.extraColors
        && BackgroundSpec.sameLayers(bgGradLight, other.bgGradLight)
        && BackgroundSpec.sameLayers(bgGradDark, other.bgGradDark)
    }

    func colorSlot(_ slot: ColorSlot, dark: Bool) -> UInt32 {
      let d = dark ? 1 : 0
      func extra(_ idx: Int) -> UInt32 {
        idx < extraColors.count ? extraColors[idx] : 0
      }
      switch slot {
      case .keys: return dark ? keyColorDark : keyColorLight
      case .special: return extra(d)
      case .back: return dark ? bgColorDark : bgColorLight
      case .enter: return extra(2 + d)
      case .accent: return extra(4 + d)
      case .text: return extra(6 + d)
      case .bar: return extra(8 + d)
      case .indicator: return extra(10 + d)
      case .candNear: return dark ? candNearDark : candNearLight
      case .candFar: return dark ? candFarDark : candFarLight
      case .shadow: return extra(12 + d)
      }
    }

    mutating func setColorSlot(_ slot: ColorSlot, dark: Bool, color: UInt32) {
      let c = KeyboardColors.opaqueOrZero(color)
      let d = dark ? 1 : 0
      if extraColors.count < LookConfigCodec.extraColorCount {
        extraColors.append(
          contentsOf: repeatElement(UInt32(0), count: LookConfigCodec.extraColorCount - extraColors.count)
        )
      }
      switch slot {
      case .keys:
        if dark { keyColorDark = c } else { keyColorLight = c }
      case .special: extraColors[d] = c
      case .back:
        if dark { bgColorDark = c } else { bgColorLight = c }
      case .enter: extraColors[2 + d] = c
      case .accent: extraColors[4 + d] = c
      case .text: extraColors[6 + d] = c
      case .bar: extraColors[8 + d] = c
      case .indicator: extraColors[10 + d] = c
      case .candNear:
        if dark { candNearDark = c } else { candNearLight = c }
      case .candFar:
        if dark { candFarDark = c } else { candFarLight = c }
      case .shadow: extraColors[12 + d] = c
      }
    }

    func colorSlot(index: Int, dark: Bool) -> UInt32 {
      guard let slot = ColorSlot(rawValue: index) else { return 0 }
      return colorSlot(slot, dark: dark)
    }

    mutating func setColorSlot(index: Int, dark: Bool, color: UInt32) {
      guard let slot = ColorSlot(rawValue: index) else { return }
      setColorSlot(slot, dark: dark, color: color)
    }

    /// Encodes a compact theme-only `VM1-...` snapshot (without layout, size, or font fields).
    func encodeThemeCode() -> String {
      var snap = Fields.wireBase()
      snap.applyThemeFrom(self)
      return LookConfigCodec.encode(snap)
    }

    func resolveDark(systemDark: Bool) -> Bool {
      if appearance == 1 { return false }
      if appearance == 2 { return true }
      return systemDark
    }

    func palette(dark: Bool) -> KeyboardPalette {
      KeyboardPalette.resolved(for: self, dark: dark)
    }

    func estimateBackgroundColor(dark: Bool, baseTray: UInt32) -> UInt32 {
      BackgroundSpec.estimateBackgroundColor(
        baseTray: baseTray,
        layers: gradientLayers(dark: dark),
        hasBgImage: hasBgImage,
        bgImageAvgColor: bgImageAvgColor,
        bgImageOpacity: bgImageOpacity
      )
    }

    func findMatchingSavedThemeIndex(in list: [KeyboardColors.SavedTheme]) -> Int {
      for (i, st) in list.enumerated() {
        if let decoded = LookConfigCodec.decode(st.code), sameThemeAs(decoded) {
          return i
        }
      }
      return -1
    }

    // Font scale helpers mirroring Android `KeyboardSettings`.
    var mlUserFontScale: Float { Float(mlFontScale) / 100 }
    var latinUserFontScale: Float { Float(latinFontScale) / 100 }

    func mlOpticalFontScale(strong: Bool = false) -> Float {
      MlFontSpec.opticalScale(font: mlFont, heavy: bold || strong)
    }

    func mlKeyFontScale(strong: Bool = false) -> Float {
      mlOpticalFontScale(strong: strong) * mlUserFontScale
    }

    func latinOpticalFontScale(strong: Bool = false) -> Float {
      LatinFontSpec.opticalScale(font: latinFont, heavy: bold || strong)
    }

    func latinKeyFontScale(strong: Bool = false) -> Float {
      latinOpticalFontScale(strong: strong) * latinUserFontScale
    }

    func mlNeedsFakeBold(strong: Bool = false) -> Bool {
      MlFontSpec.needsFakeBold(font: mlFont, heavy: bold || strong)
    }
  }

  /// Resilient decode outcome for `VM1-...` and forward-compatible `VM2+...` look codes.
  struct DecodeResult: Equatable {
    let fields: Fields
    let partial: Bool
    let newerVersion: Bool
    let matched: String
  }

  private static let prefix = "VM1-"
  private static let legacyKeyHeightMax = keyHeightMin + 63 // 6-bit field (87 dp)
  private static let legacyRowGapMax = 31 // 5-bit field
  private static let legacyBottomGapMax = 63 // 6-bit field
  private static let legacyFontScaleMax = fontScaleMin + 127 // 7-bit field (197%)
  private static let base62: [UInt8] = Array(
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)

  private final class BitOut {
    private var bytes = [UInt8](repeating: 0, count: 64)
    private var bitPos = 0

    func write(_ value: UInt32, bits: Int) {
      let need = (bitPos + bits + 7) >> 3
      if need > bytes.count {
        let newCap = max(need, bytes.count * 2)
        bytes.append(contentsOf: repeatElement(UInt8(0), count: newCap - bytes.count))
      }
      for i in stride(from: bits - 1, through: 0, by: -1) {
        if ((value >> i) & 1) != 0 {
          bytes[bitPos >> 3] |= UInt8(1 << (7 - (bitPos & 7)))
        }
        bitPos += 1
      }
    }

    func toByteArray() -> [UInt8] {
      let len = (bitPos + 7) >> 3
      return Array(bytes[0..<len])
    }
  }

  private final class BitIn {
    private let bytes: [UInt8]
    private let totalBits: Int
    private var bitPos = 0

    init(_ bytes: [UInt8], payloadLen: Int) {
      self.bytes = bytes
      self.totalBits = payloadLen * 8
    }

    func read(_ bits: Int) -> Int? {
      if bitPos + bits > totalBits { return nil }
      var v = 0
      for _ in 0..<bits {
        let b = Int((bytes[bitPos >> 3] >> (7 - (bitPos & 7))) & 1)
        v = (v << 1) | b
        bitPos += 1
      }
      return v
    }

    var remainingBits: Int {
      totalBits - bitPos
    }

    func trailingZerosOnly() -> Bool {
      while bitPos < totalBits {
        if read(1) != 0 { return false }
      }
      return true
    }
  }

  private static func crc8(_ data: [UInt8], len: Int) -> UInt8 {
    var crc: Int = 0x5A
    for i in 0..<len {
      crc ^= Int(data[i])
      for _ in 0..<8 {
        crc = (crc & 0x80) != 0 ? (((crc << 1) ^ 0x07) & 0xFF) : ((crc << 1) & 0xFF)
      }
    }
    return UInt8(crc)
  }

  private static func encodeBase62(_ data: [UInt8]) -> String {
    var cur = data.map { Int($0) }
    var rev: [UInt8] = []
    var start = 0
    while start < cur.count {
      var rem = 0
      var nextStart = cur.count
      for i in start..<cur.count {
        let acc = (rem << 8) + cur[i]
        let q = acc / 62
        rem = acc % 62
        cur[i] = q
        if q != 0 && nextStart == cur.count {
          nextStart = i
        }
      }
      rev.append(base62[rem])
      start = nextStart
    }
    if rev.isEmpty { return "0" }
    return String(decoding: rev.reversed(), as: UTF8.self)
  }

  private static func base62Value(_ byte: UInt8) -> Int? {
    if byte >= 48 && byte <= 57 { return Int(byte - 48) }
    if byte >= 65 && byte <= 90 { return Int(byte - 65) + 10 }
    if byte >= 97 && byte <= 122 { return Int(byte - 97) + 36 }
    return nil
  }

  private static func decodeBase62(_ token: [UInt8]) -> [UInt8]? {
    guard !token.isEmpty && token.count <= 320 else { return nil }
    var out = [Int](repeating: 0, count: 256)
    var len = 1
    for ch in token {
      guard let d = base62Value(ch) else { return nil }
      var carry = d
      for j in 0..<len {
        let acc = out[j] * 62 + carry
        out[j] = acc & 0xFF
        carry = acc >> 8
      }
      while carry > 0 {
        if len >= out.count { return nil }
        out[len] = carry & 0xFF
        len += 1
        carry >>= 8
      }
    }
    var res = [UInt8](repeating: 0, count: len)
    for i in 0..<len {
      res[i] = UInt8(out[len - 1 - i])
    }
    return res
  }

  private static func writePackedColor(_ out: BitOut, _ c: UInt32) {
    let fam = KeyboardColors.familyOf(c)
    let tone = fam >= 0 ? KeyboardColors.toneOf(family: fam, color: c) : -1
    if fam >= 0 && tone >= 0 {
      out.write(UInt32(fam * KeyboardColors.tones + tone), bits: 7)
    } else {
      out.write(90, bits: 7)
      out.write(c & 0xFFFFFF, bits: 24)
    }
  }

  /// Returns opaque ARGB, `0` on truncated input, or `1` on an unknown future palette index (>90).
  private static func readPackedColor(_ reader: BitIn) -> UInt32 {
    guard let idx = reader.read(7) else { return 0 }
    if idx > 90 { return 1 }
    if idx == 90 {
      guard let rgb = reader.read(24) else { return 0 }
      return 0xFF000000 | UInt32(rgb)
    }
    return KeyboardColors.colorOf(
      family: idx / KeyboardColors.tones, tone: idx % KeyboardColors.tones)
  }

  private static func writeGradientLayersBits(_ out: BitOut, _ layers: [GradientLayer]) {
    let norm = BackgroundSpec.normalizedLayers(layers)
    var mask: UInt32 = 0
    for i in 0..<BackgroundSpec.maxGradientLayers where norm[i].isActive {
      mask |= UInt32(1 << (BackgroundSpec.maxGradientLayers - 1 - i))
    }
    out.write(mask, bits: BackgroundSpec.maxGradientLayers)
    for i in 0..<BackgroundSpec.maxGradientLayers {
      let g = norm[i]
      if !g.isActive { continue }
      out.write(UInt32(g.type.rawValue), bits: 2)
      out.write(UInt32(g.dir), bits: 4)
      out.write(g.fadeEdge ? 1 : 0, bits: 1)
      out.write(UInt32(g.opacity), bits: 7)
      writePackedColor(out, g.color0)
      writePackedColor(out, g.color1)
      out.write(g.color2 != 0 ? 1 : 0, bits: 1)
      if g.color2 != 0 {
        writePackedColor(out, g.color2)
      }
    }
  }

  /// Returns `0` if clean, `1` if partial/newer-version, `-1` if truncated/corrupt.
  private static func readGradientLayersBits(
    _ reader: BitIn, into out: inout [GradientLayer]
  ) -> Int {
    out = BackgroundSpec.emptyLayers()
    guard let mask = reader.read(BackgroundSpec.maxGradientLayers) else { return -1 }
    var status = 0
    for i in 0..<BackgroundSpec.maxGradientLayers {
      if (mask & (1 << (BackgroundSpec.maxGradientLayers - 1 - i))) == 0 { continue }
      guard let rawType = reader.read(2),
            let dir = reader.read(4),
            let fade = reader.read(1),
            let op = reader.read(7)
      else { return -1 }
      let c0 = readPackedColor(reader)
      let c1 = readPackedColor(reader)
      if c0 == 0 || c1 == 0 { return -1 }
      guard let hasC2 = reader.read(1) else { return -1 }
      var c2: UInt32 = 0
      if hasC2 == 1 {
        c2 = readPackedColor(reader)
        if c2 == 0 { return -1 }
      }
      if c0 == 1 || c1 == 1 || c2 == 1
        || (rawType != GradientLayerType.linear.rawValue
          && rawType != GradientLayerType.radial.rawValue)
      {
        status = 1
        continue
      }
      if dir >= GradientLayer.dirCount || op > 100 {
        status = 1
      }
      out[i] = GradientLayer(
        rawType: rawType, dir: dir, fadeEdge: fade == 1, opacity: op,
        color0: c0, color1: c1, color2: c2)
    }
    return status
  }

  /// Encodes all look, color, font, size, gradient, shadow, priority, and glide settings into
  /// the shortest WhatsApp-safe `VM1-...` code matching Android `v1.65.13` bit-for-bit.
  static func encode(_ input: Fields) -> String {
    var f = input
    f.sanitize()

    let maskA =
      (f.theme != 0 ? 32 : 0)
      | (f.appearance != 0 ? 16 : 0)
      | (f.keycap != 0 ? 8 : 0)
      | (f.mlFont != 0 ? 4 : 0)
      | (f.latinFont != 0 ? 2 : 0)
      | (f.bold ? 1 : 0)
    let maskB =
      (f.keyHeightDp != 0 ? 4 : 0)
      | (f.rowGapDp >= 0 ? 2 : 0)
      | (f.bottomGapDp >= 0 ? 1 : 0)
    let customColors: [UInt32] = [
      f.keyColorLight, f.keyColorDark, f.bgColorLight, f.bgColorDark,
      f.candNearLight, f.candNearDark, f.candFarLight, f.candFarDark,
    ]
    var maskC = 0
    for i in 0..<customColors.count where customColors[i] != 0 {
      maskC |= (1 << (7 - i))
    }
    let hasGlidePos = f.glideX >= 0 && f.glideY >= 0
    let maskD =
      (hasGlidePos ? 8 : 0)
      | (f.glideScale != glideScaleDefault ? 4 : 0)
      | (!f.autoAcceptGlide ? 2 : 0)
      | (!f.learnWords ? 1 : 0)

    let anyFontScale = f.mlFontScale != fontScaleDefault || f.latinFontScale != fontScaleDefault
    let header =
      0x40
      | (maskA != 0 ? 0x20 : 0)
      | (maskB != 0 ? 0x10 : 0)
      | (maskC != 0 ? 0x08 : 0)
      | (maskD != 0 ? 0x04 : 0)
      | (f.forceGlobeKey ? 0x02 : 0)
      | (anyFontScale ? 0x01 : 0)

    let out = BitOut()
    out.write(UInt32(header), bits: 8)
    if maskA != 0 {
      out.write(UInt32(maskA), bits: 6)
      if (maskA & 32) != 0 { out.write(UInt32(min(3, f.theme)), bits: 2) }
      if (maskA & 16) != 0 { out.write(UInt32(f.appearance), bits: 2) }
      if (maskA & 8) != 0 { out.write(UInt32(f.keycap), bits: 2) }
      if (maskA & 4) != 0 { out.write(UInt32(f.mlFont), bits: 4) }
      if (maskA & 2) != 0 { out.write(UInt32(f.latinFont), bits: 2) }
    }
    if maskB != 0 {
      out.write(UInt32(maskB), bits: 3)
      if (maskB & 4) != 0 { out.write(UInt32(min(63, f.keyHeightDp - keyHeightMin)), bits: 6) }
      if (maskB & 2) != 0 { out.write(UInt32(min(31, f.rowGapDp)), bits: 5) }
      if (maskB & 1) != 0 { out.write(UInt32(min(63, f.bottomGapDp)), bits: 6) }
    }
    if maskC != 0 {
      out.write(UInt32(maskC), bits: 8)
      for c in customColors where c != 0 {
        writePackedColor(out, c)
      }
    }
    if maskD != 0 {
      out.write(UInt32(maskD), bits: 4)
      if (maskD & 8) != 0 {
        out.write(UInt32(f.glideX), bits: 10)
        out.write(UInt32(f.glideY), bits: 10)
      }
      if (maskD & 4) != 0 {
        out.write(UInt32(f.glideScale - glideScaleMin), bits: 7)
      }
    }
    if (header & 0x01) != 0 {
      let legacyFs =
        f.mlFontScale == f.latinFontScale ? f.mlFontScale : max(f.mlFontScale, f.latinFontScale)
      out.write(UInt32(min(127, legacyFs - fontScaleMin)), bits: 7)
    }

    let extSizeMask =
      (f.keyHeightDp > legacyKeyHeightMax ? 4 : 0)
      | (f.rowGapDp > legacyRowGapMax ? 2 : 0)
      | (f.bottomGapDp > legacyBottomGapMax ? 1 : 0)
    let extFonts =
      f.mlFontScale != f.latinFontScale
      || f.mlFontScale > legacyFontScaleMax
      || f.latinFontScale > legacyFontScaleMax
    let extTheme = f.theme >= 4
    let hasPriority = f.typingPriority != .auto
    let hasExtLook =
      f.hasExtraColors
      || f.shadowDepth != ShadowDepth.subtle.rawValue
      || f.shadowDir != ShadowDirection.south
    let hasBgStyle = f.hasAnyGradient || f.keyOpacity != BackgroundSpec.defaultKeyOpacity
    let hasLayout =
      f.suggestionBar || extTheme || f.numberRow || hasPriority || hasExtLook || hasBgStyle

    if extSizeMask != 0 || extFonts || hasLayout {
      out.write(1, bits: 1)
      out.write(UInt32(extSizeMask), bits: 3)
      if (extSizeMask & 4) != 0 { out.write(UInt32(f.keyHeightDp - keyHeightMin), bits: 8) }
      if (extSizeMask & 2) != 0 { out.write(UInt32(f.rowGapDp), bits: 7) }
      if (extSizeMask & 1) != 0 { out.write(UInt32(f.bottomGapDp), bits: 8) }
      if extFonts {
        out.write(1, bits: 1)
        out.write(UInt32(f.mlFontScale - fontScaleMin), bits: 8)
        out.write(UInt32(f.latinFontScale - fontScaleMin), bits: 8)
      } else if hasLayout {
        out.write(0, bits: 1)
      }
      if hasLayout {
        out.write(f.suggestionBar ? 1 : 0, bits: 1)
      }
      if extTheme {
        out.write(1, bits: 1)
        out.write(UInt32(f.theme), bits: 4)
      } else if f.numberRow || hasPriority || hasExtLook || hasBgStyle {
        out.write(0, bits: 1)
      }
      if f.numberRow || hasPriority || hasExtLook || hasBgStyle {
        out.write(f.numberRow ? 1 : 0, bits: 1)
      }
      if hasPriority || hasExtLook || hasBgStyle {
        out.write(UInt32(f.typingPriority.code), bits: 2)
      }
      if hasExtLook {
        out.write(1, bits: 1)
        var extMask: UInt32 = 0
        for i in 0..<extraColorCount where f.extraColors[i] != 0 {
          extMask |= UInt32(1 << (extraColorCount - 1 - i))
        }
        out.write(extMask, bits: extraColorCount)
        for i in 0..<extraColorCount {
          let c = f.extraColors[i]
          if c != 0 {
            writePackedColor(out, c)
          }
        }
        let hasShadow =
          f.shadowDepth != ShadowDepth.subtle.rawValue || f.shadowDir != ShadowDirection.south
        out.write(hasShadow ? 1 : 0, bits: 1)
        if hasShadow {
          out.write(UInt32(f.shadowDepth), bits: 2)
          out.write(UInt32(f.shadowDir), bits: 3)
        }
      } else if hasBgStyle {
        out.write(0, bits: 1)
      }
      if hasBgStyle {
        out.write(1, bits: 1)
        let hasKeyOp = f.keyOpacity != BackgroundSpec.defaultKeyOpacity
        out.write(hasKeyOp ? 1 : 0, bits: 1)
        if hasKeyOp {
          out.write(UInt32(f.keyOpacity), bits: 7)
        }
        let hasLightG = f.hasGradient(dark: false)
        out.write(hasLightG ? 1 : 0, bits: 1)
        if hasLightG {
          writeGradientLayersBits(out, f.bgGradLight)
        }
        let hasDarkG = f.hasGradient(dark: true)
        out.write(hasDarkG ? 1 : 0, bits: 1)
        if hasDarkG {
          writeGradientLayersBits(out, f.bgGradDark)
        }
      }
    }

    var full = out.toByteArray()
    full.append(crc8(full, len: full.count))
    return prefix + encodeBase62(full)
  }

  /// True when `raw` contains a `VM<digit>-...` token from any keyboard version.
  static func looksLikeConfigCode(_ raw: String) -> Bool {
    let utf8 = Array(raw.utf8)
    let len = utf8.count
    guard len >= 6 else { return false }
    for i in 0...(len - 6) {
      let c0 = utf8[i]
      let c1 = utf8[i + 1]
      let v = utf8[i + 2]
      if (c0 == 86 || c0 == 118) && (c1 == 77 || c1 == 109) && v >= 49 && v <= 57
        && utf8[i + 3] == 45
        && base62Value(utf8[i + 4]) != nil
        && base62Value(utf8[i + 5]) != nil
      {
        return true
      }
    }
    return false
  }

  /// Resilient decoder that extracts maximum known settings from `VM1-...` and future
  /// `VM2+...` codes (applying every understood field instead of failing outright on version
  /// skew), while still rejecting corrupted/typoed codes via CRC-8.
  static func decodeConfig(_ raw: String) -> DecodeResult? {
    let utf8 = Array(raw.utf8)
    let len = utf8.count
    guard len >= 6 else { return nil }
    for i in 0...(len - 6) {
      let c0 = utf8[i]
      let c1 = utf8[i + 1]
      let ver = utf8[i + 2]
      if (c0 == 86 || c0 == 118) && (c1 == 77 || c1 == 109) && ver >= 49 && ver <= 57
        && utf8[i + 3] == 45
      {
        let start = i + 4
        var end = start
        while end < len && base62Value(utf8[end]) != nil {
          end += 1
        }
        if end - start >= 2 {
          let matched = String(decoding: utf8[i..<end], as: UTF8.self)
          if let parsed = decodePayload(
            Array(utf8[start..<end]), prefixVersion: Int(ver - 48), matched: matched)
          {
            return parsed
          }
        }
      }
    }
    return nil
  }

  /// Extracts and decodes the first valid `VM1-...` (or forward-compatible `VM2+...`) code
  /// inside `raw` (including pasted chat text), returning the decoded fields and matched token.
  static func findAndDecode(_ raw: String) -> (fields: Fields, matched: String)? {
    guard let res = decodeConfig(raw) else { return nil }
    return (res.fields, res.matched)
  }

  static func decode(_ raw: String) -> Fields? {
    decodeConfig(raw)?.fields
  }

  private static func decodePayload(
    _ token: [UInt8], prefixVersion: Int, matched: String
  ) -> DecodeResult? {
    guard let full = decodeBase62(token), full.count >= 2 else { return nil }
    let payloadLen = full.count - 1
    guard crc8(full, len: payloadLen) == full[payloadLen] else { return nil }
    let header = Int(full[0])
    let hdrVer = (header >> 6) & 0x03
    guard hdrVer != 0 else { return nil }

    var newerVersion = prefixVersion > 1 || hdrVer > 1
    var partial = newerVersion

    let reader = BitIn(full, payloadLen: payloadLen)
    _ = reader.read(8)
    var s = Fields.wireBase()
    s.forceGlobeKey = (header & 0x02) != 0

    if (header & 0x20) != 0 {
      guard let maskA = reader.read(6) else { return nil }
      if maskA == 0 && !newerVersion { return nil }
      if (maskA & 32) != 0 {
        guard let v = reader.read(2) else { return nil }
        if v >= themeCount {
          partial = true
          newerVersion = true
        } else {
          s.theme = v
        }
      }
      if (maskA & 16) != 0 {
        guard let v = reader.read(2) else { return nil }
        if v >= appearanceCount {
          partial = true
          newerVersion = true
        } else {
          s.appearance = v
        }
      }
      if (maskA & 8) != 0 {
        guard let v = reader.read(2) else { return nil }
        if v >= capCount {
          partial = true
          newerVersion = true
        } else {
          s.keycap = v
        }
      }
      if (maskA & 4) != 0 {
        guard let v = reader.read(4) else { return nil }
        if v >= mlFontCount {
          partial = true
          newerVersion = true
        } else {
          s.mlFont = v
        }
      }
      if (maskA & 2) != 0 {
        guard let v = reader.read(2) else { return nil }
        if v >= latinFontCount {
          partial = true
          newerVersion = true
        } else {
          s.latinFont = v
        }
      }
      s.bold = (maskA & 1) != 0
    }

    if (header & 0x10) != 0 {
      guard let maskB = reader.read(3) else { return nil }
      if maskB == 0 && !newerVersion { return nil }
      if (maskB & 4) != 0 {
        guard let v = reader.read(6) else { return nil }
        if keyHeightMin + v > keyHeightMax {
          s.keyHeightDp = keyHeightMax
          partial = true
          newerVersion = true
        } else {
          s.keyHeightDp = keyHeightMin + v
        }
      }
      if (maskB & 2) != 0 {
        guard let v = reader.read(5) else { return nil }
        if v > rowGapMax {
          s.rowGapDp = rowGapMax
          partial = true
          newerVersion = true
        } else {
          s.rowGapDp = v
        }
      }
      if (maskB & 1) != 0 {
        guard let v = reader.read(6) else { return nil }
        if v > bottomGapMax {
          s.bottomGapDp = bottomGapMax
          partial = true
          newerVersion = true
        } else {
          s.bottomGapDp = v
        }
      }
    }

    if (header & 0x08) != 0 {
      guard let maskC = reader.read(8) else { return nil }
      if maskC == 0 && !newerVersion { return nil }
      var decoded = [UInt32](repeating: 0, count: 8)
      for i in 0..<8 {
        if (maskC & (1 << (7 - i))) == 0 { continue }
        guard let idx = reader.read(7) else { return nil }
        if idx > 90 {
          partial = true
          newerVersion = true
        } else if idx == 90 {
          guard let rgb = reader.read(24) else { return nil }
          decoded[i] = 0xFF000000 | UInt32(rgb)
        } else {
          decoded[i] = KeyboardColors.colorOf(
            family: idx / KeyboardColors.tones, tone: idx % KeyboardColors.tones)
        }
      }
      s.keyColorLight = decoded[0]
      s.keyColorDark = decoded[1]
      s.bgColorLight = decoded[2]
      s.bgColorDark = decoded[3]
      s.candNearLight = decoded[4]
      s.candNearDark = decoded[5]
      s.candFarLight = decoded[6]
      s.candFarDark = decoded[7]
    }

    if (header & 0x04) != 0 {
      guard let maskD = reader.read(4) else { return nil }
      if maskD == 0 && !newerVersion { return nil }
      if (maskD & 8) != 0 {
        guard let gx = reader.read(10), let gy = reader.read(10) else { return nil }
        if gx > glidePosMax || gy > glidePosMax {
          s.glideX = min(glidePosMax, gx)
          s.glideY = min(glidePosMax, gy)
          partial = true
          newerVersion = true
        } else {
          s.glideX = gx
          s.glideY = gy
        }
      }
      if (maskD & 4) != 0 {
        guard let sc = reader.read(7) else { return nil }
        if glideScaleMin + sc > glideScaleMax {
          s.glideScale = glideScaleMax
          partial = true
          newerVersion = true
        } else {
          s.glideScale = glideScaleMin + sc
        }
      }
      if (maskD & 2) != 0 { s.autoAcceptGlide = false }
      if (maskD & 1) != 0 { s.learnWords = false }
    }

    if (header & 0x01) != 0 {
      if let fs = reader.read(7) {
        if fontScaleMin + fs > fontScaleMax {
          s.mlFontScale = fontScaleMax
          s.latinFontScale = fontScaleMax
          partial = true
          newerVersion = true
        } else {
          s.mlFontScale = fontScaleMin + fs
          s.latinFontScale = fontScaleMin + fs
        }
      } else {
        partial = true
        newerVersion = true
      }
    }

    // Optional trailing extension block (leading 1 bit) for large sizes, split font scales,
    // Suggest bar, extended themes (4..11), number row, typing priority, 14 extra color slots,
    // shadow depth/direction, keycap opacity, and stacked light/dark background gradients.
    if reader.remainingBits >= 4 {
      if let hasExt = reader.read(1), hasExt == 1 {
        if let extSizeMask = reader.read(3) {
          if (extSizeMask & 4) != 0 {
            if let rawKh = reader.read(8) {
              if keyHeightMin + rawKh > keyHeightMax {
                s.keyHeightDp = keyHeightMax
                partial = true
                newerVersion = true
              } else {
                s.keyHeightDp = keyHeightMin + rawKh
              }
            } else {
              partial = true
              newerVersion = true
            }
          }
          if (extSizeMask & 2) != 0 {
            if let rawRg = reader.read(7) {
              if rawRg > rowGapMax {
                s.rowGapDp = rowGapMax
                partial = true
                newerVersion = true
              } else {
                s.rowGapDp = rawRg
              }
            } else {
              partial = true
              newerVersion = true
            }
          }
          if (extSizeMask & 1) != 0 {
            if let rawBg = reader.read(8) {
              if rawBg > bottomGapMax {
                s.bottomGapDp = bottomGapMax
                partial = true
                newerVersion = true
              } else {
                s.bottomGapDp = rawBg
              }
            } else {
              partial = true
              newerVersion = true
            }
          }

          var parsedFontExt = false
          if reader.remainingBits >= 1 {
            if let hasFontExt = reader.read(1), hasFontExt == 1 {
              parsedFontExt = true
              if let rawMl = reader.read(8), let rawLat = reader.read(8) {
                if fontScaleMin + rawMl > fontScaleMax {
                  s.mlFontScale = fontScaleMax
                  partial = true
                  newerVersion = true
                } else {
                  s.mlFontScale = fontScaleMin + rawMl
                }
                if fontScaleMin + rawLat > fontScaleMax {
                  s.latinFontScale = fontScaleMax
                  partial = true
                  newerVersion = true
                } else {
                  s.latinFontScale = fontScaleMin + rawLat
                }
              } else {
                partial = true
                newerVersion = true
              }
            }
          }

          if reader.remainingBits >= 1 {
            if let hasSugBar = reader.read(1), hasSugBar == 1 {
              s.suggestionBar = true
            }
          }

          var parsedThemeExt = false
          if reader.remainingBits >= 1 {
            if let hasThemeExt = reader.read(1), hasThemeExt == 1 {
              parsedThemeExt = true
              if let rawTheme = reader.read(4), rawTheme < themeCount {
                s.theme = rawTheme
              } else {
                partial = true
                newerVersion = true
              }
            }
          }

          if reader.remainingBits >= 1 {
            if let hasNumberRow = reader.read(1), hasNumberRow == 1 {
              s.numberRow = true
            }
          }

          if reader.remainingBits >= 2 {
            if let code = reader.read(2) {
              s.typingPriority = TypingPriority.fromCode(code)
              if code != s.typingPriority.code {
                partial = true
                newerVersion = true
              }
            }
          }

          var parsedExtLook = false
          if reader.remainingBits >= 1 {
            if let hasExtLookBit = reader.read(1), hasExtLookBit == 1 {
              parsedExtLook = true
              if let extMask = reader.read(extraColorCount) {
                for i in 0..<extraColorCount {
                  if (extMask & (1 << (extraColorCount - 1 - i))) == 0 { continue }
                  guard let idx = reader.read(7) else { return nil }
                  if idx > 90 {
                    partial = true
                    newerVersion = true
                  } else if idx == 90 {
                    guard let rgb = reader.read(24) else { return nil }
                    s.extraColors[i] = 0xFF000000 | UInt32(rgb)
                  } else {
                    s.extraColors[i] = KeyboardColors.colorOf(
                      family: idx / KeyboardColors.tones, tone: idx % KeyboardColors.tones)
                  }
                }
                if let hasSh = reader.read(1) {
                  if hasSh == 1 {
                    if let sd = reader.read(2), let sdir = reader.read(3) {
                      s.shadowDepth = sd
                      s.shadowDir = sdir
                    } else {
                      partial = true
                      newerVersion = true
                    }
                  }
                } else {
                  partial = true
                  newerVersion = true
                }
              } else {
                partial = true
                newerVersion = true
              }
            }
          }

          var parsedBgStyle = false
          if reader.remainingBits >= 1 {
            if let hasBgStyleBit = reader.read(1), hasBgStyleBit == 1 {
              parsedBgStyle = true
              if let hasKeyOp = reader.read(1) {
                if hasKeyOp == 1 {
                  if let rawOp = reader.read(7) {
                    if rawOp > 100 {
                      s.keyOpacity = 100
                      partial = true
                      newerVersion = true
                    } else {
                      s.keyOpacity = rawOp
                    }
                  } else {
                    partial = true
                    newerVersion = true
                  }
                }
                if let hasLightG = reader.read(1) {
                  if hasLightG == 1 {
                    let st = readGradientLayersBits(reader, into: &s.bgGradLight)
                    if st != 0 {
                      partial = true
                      newerVersion = true
                    }
                  }
                  if let hasDarkG = reader.read(1) {
                    if hasDarkG == 1 {
                      let st = readGradientLayersBits(reader, into: &s.bgGradDark)
                      if st != 0 {
                        partial = true
                        newerVersion = true
                      }
                    }
                  } else {
                    partial = true
                    newerVersion = true
                  }
                } else {
                  partial = true
                  newerVersion = true
                }
              } else {
                partial = true
                newerVersion = true
              }
            }
          }

          if extSizeMask == 0
            && s.typingPriority == .auto
            && !parsedFontExt
            && !s.suggestionBar
            && !parsedThemeExt
            && !s.numberRow
            && !parsedExtLook
            && !parsedBgStyle
          {
            partial = true
            newerVersion = true
          }
        } else {
          partial = true
          newerVersion = true
        }
      }
    }

    if !reader.trailingZerosOnly() {
      partial = true
      newerVersion = true
    }
    s.sanitize()
    return DecodeResult(fields: s, partial: partial, newerVersion: newerVersion, matched: matched)
  }
}
