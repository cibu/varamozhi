import CoreGraphics
import CoreText
import UIKit

/// Complete v2.0.0 (Android v1.65.13 parity) keyboard settings wrapper backed by
/// `LookConfigCodec.Fields` and `UserDefaults.standard` (no App Group, `RequestsOpenAccess = false`).
///
/// Covers all 12 built-in themes (`ThemeId`), auto-created `Custom` theme slot and up to 8 named
/// saved themes (`SavedTheme`), all 11 independent light/dark custom color slots (`ColorSlot`),
/// keycap shadow depth (`ShadowDepth`) and 3x3 direction (`ShadowDirection`), 10 gradient presets
/// plus up to 3 stacked custom linear/radial gradient layers (`BackgroundSpec`), keycap opacity
/// (`20...100`, default `100`), all 10 Malayalam and 4 Latin fonts with `80...250%` font sliders,
/// `TypingPriority`, dedicated number row, Suggest bar, idle tips, learning, auto-accept glide,
/// haptics, double-space period, long-press speed, glide sign placement/scale, globe visibility,
/// `VM1-...` config code import/export, and `SettingsHistory` undo/redo persistence.
struct KeyboardSettings: Equatable {
  /// Sentinel class used to locate the owning app or extension bundle via `Bundle(for:)`.
  private final class BundleToken {}

  typealias SavedTheme = KeyboardColors.SavedTheme
  typealias Palette = UIPalette

  // MARK: - UserDefaults Keys & Bounds

  static let customThemeCodeKey = "custom_theme_code"
  static let savedThemesKey = "saved_themes"
  static let doubleSpacePeriodKey = "double_space_period"

  static let maxSavedThemes = KeyboardColors.maxSavedThemes
  static let maxThemeNameLen = KeyboardColors.maxThemeNameLen

  static let keyOpacityMin = 20
  static let keyOpacityMax = 100
  static let keyOpacityDefault = BackgroundSpec.defaultKeyOpacity

  static let fontScaleMin = LookConfigCodec.fontScaleMin
  static let fontScaleSliderMin = 80
  static let fontScaleMax = LookConfigCodec.fontScaleMax
  static let fontScaleDefault = LookConfigCodec.fontScaleDefault

  static let glideAuto = LookConfigCodec.glideAuto
  static let glidePosMax = LookConfigCodec.glidePosMax
  static let glideScaleMin = LookConfigCodec.glideScaleMin
  static let glideScaleMax = LookConfigCodec.glideScaleMax
  static let glideScaleDefault = LookConfigCodec.glideScaleDefault

  // MARK: - Enums

  enum Appearance: Int, CaseIterable, Equatable, Hashable, Codable {
    case system = 0
    case light = 1
    case dark = 2

    var title: String {
      switch self {
      case .system: return "System"
      case .light: return "Light"
      case .dark: return "Dark"
      }
    }
  }

  /// Shape drawn behind each key label; `bare` draws the letter alone directly on the tray.
  enum Keycap: Int, CaseIterable, Equatable, Hashable, Codable {
    case circle = 0
    case square = 1
    case rect = 2
    case bare = 3

    var title: String {
      switch self {
      case .circle: return "Circle"
      case .square: return "Square"
      case .rect: return "Tall"
      case .bare: return "None"
      }
    }
  }

  /// All 10 bundled Malayalam keycap fonts. Raw values match `MlFontSpec.all` (`0...7` match
  /// Android `v1.65.13` `VM1` wire indices byte-for-byte; `8...9` hold historical Sulekha faces).
  enum MlFont: Int, CaseIterable, Equatable, Hashable, Codable {
    case sulekha = 0
    case gayathri = 1
    case anek = 2
    case notoSansMalayalam = 3
    case notoSerifMalayalam = 4
    case bailey = 5
    case ritEzhuthu = 6
    case nupuram = 7
    case sulekha2022 = 8
    case sulekha1971 = 9

    static let notoSans: MlFont = .notoSansMalayalam
    static let notoSerif: MlFont = .notoSerifMalayalam

    var spec: MlFontSpec {
      MlFontSpec.spec(at: rawValue)
    }

    var title: String { spec.title }
    var regularPostScriptName: String { spec.regularPostScriptName }
    var boldPostScriptName: String? { spec.boldPostScriptName }
    var regularFileName: String { spec.regularFileName }
    var boldFileName: String? { spec.boldFileName }

    func opticalScale(heavy: Bool) -> CGFloat {
      CGFloat(MlFontSpec.opticalScale(font: rawValue, heavy: heavy))
    }

    func needsFakeBold(heavy: Bool) -> Bool {
      MlFontSpec.needsFakeBold(font: rawValue, heavy: heavy)
    }
  }

  /// All 4 Latin keycap fonts. Raw values match `LatinFontSpec.all` (`0...2` match Android `VM1`).
  enum LatinFont: Int, CaseIterable, Equatable, Hashable, Codable {
    case inconsolata = 0
    case georgia = 1
    case notoSans = 2
    case gelasio = 3

    var spec: LatinFontSpec {
      LatinFontSpec.spec(at: rawValue)
    }

    var title: String { spec.title }
    var regularPostScriptName: String { spec.regularPostScriptName }
    var boldPostScriptName: String { spec.boldPostScriptName }
    var regularFileName: String? { spec.regularFileName }
    var boldFileName: String? { spec.boldFileName }

    func opticalScale(heavy: Bool) -> CGFloat {
      CGFloat(LatinFontSpec.opticalScale(font: rawValue, heavy: heavy))
    }
  }

  // MARK: - Stored Backing State

  /// Canonical pure-Foundation settings backing `VM1-...` serialization and palette resolution.
  var fields: LookConfigCodec.Fields
  /// iOS-specific device-local setting: double-tap Space inserts `. ` (omitted from `VM1`).
  var doubleSpacePeriod: Bool

  init(
    fields: LookConfigCodec.Fields = .installDefault(),
    doubleSpacePeriod: Bool = true
  ) {
    self.fields = fields
    self.doubleSpacePeriod = doubleSpacePeriod
    self.sanitize()
  }

  /// Canonical zero-bit `VM1` wire baseline (`VM1-4HO`).
  static func wireBase() -> KeyboardSettings {
    KeyboardSettings(fields: .wireBase(), doubleSpacePeriod: true)
  }

  // MARK: - Typed Setting Accessors

  var theme: ThemeId {
    get { ThemeId(rawValue: fields.theme) ?? .ivory }
    set { fields.theme = newValue.rawValue }
  }

  var appearance: Appearance {
    get { Appearance(rawValue: fields.appearance) ?? .system }
    set { fields.appearance = newValue.rawValue }
  }

  var keycap: Keycap {
    get { Keycap(rawValue: fields.keycap) ?? .rect }
    set { fields.keycap = newValue.rawValue }
  }

  var mlFont: MlFont {
    get { MlFont(rawValue: fields.mlFont) ?? .sulekha }
    set { fields.mlFont = newValue.rawValue }
  }

  var latinFont: LatinFont {
    get { LatinFont(rawValue: fields.latinFont) ?? .notoSans }
    set { fields.latinFont = newValue.rawValue }
  }

  var bold: Bool {
    get { fields.bold }
    set { fields.bold = newValue }
  }

  /// Height of a keycap in points, or `KeyGeometry.keyHeightAuto` (`0`) to follow key width.
  var keyHeight: Int {
    get { fields.keyHeightDp }
    set { fields.keyHeightDp = newValue }
  }

  /// Clear space between rows in points, or `KeyGeometry.gapAuto` (`-1`).
  var rowGap: Int {
    get { fields.rowGapDp }
    set { fields.rowGapDp = newValue }
  }

  /// Clear space under the space bar in points, or `KeyGeometry.gapAuto` (`-1`).
  var bottomGap: Int {
    get { fields.bottomGapDp }
    set { fields.bottomGapDp = newValue }
  }

  /// Malayalam font size slider percentage (`80...250` in UI; `70...250` on the wire).
  var mlFontScalePercent: Int {
    get { fields.mlFontScale }
    set { fields.mlFontScale = max(Self.fontScaleMin, min(Self.fontScaleMax, newValue)) }
  }

  /// Latin font size slider percentage (`80...250` in UI; `70...250` on the wire).
  var latinFontScalePercent: Int {
    get { fields.latinFontScale }
    set { fields.latinFontScale = max(Self.fontScaleMin, min(Self.fontScaleMax, newValue)) }
  }

  var shadowDepth: ShadowDepth {
    get { ShadowDepth(rawValue: fields.shadowDepth) ?? .subtle }
    set { fields.shadowDepth = newValue.rawValue }
  }

  /// Shadow compass direction (`0...7`, clockwise from South = `0`).
  var shadowDir: Int {
    get { fields.shadowDir }
    set { fields.shadowDir = (newValue >= 0 && newValue < ShadowDirection.count) ? newValue : 0 }
  }

  var bgGradLight: [GradientLayer] {
    get { fields.bgGradLight }
    set { fields.bgGradLight = BackgroundSpec.normalizedLayers(newValue) }
  }

  var bgGradDark: [GradientLayer] {
    get { fields.bgGradDark }
    set { fields.bgGradDark = BackgroundSpec.normalizedLayers(newValue) }
  }

  /// Keycap fill opacity in percent (`20...100`, default `100`).
  var keyOpacity: Int {
    get { fields.keyOpacity }
    set { fields.keyOpacity = max(Self.keyOpacityMin, min(Self.keyOpacityMax, newValue)) }
  }

  var typingPriority: TypingPriority {
    get { fields.typingPriority }
    set { fields.typingPriority = newValue }
  }

  var numberRow: Bool {
    get { fields.numberRow }
    set { fields.numberRow = newValue }
  }

  var suggestionBar: Bool {
    get { fields.suggestionBar }
    set { fields.suggestionBar = newValue }
  }

  var showTips: Bool {
    get { fields.showTips }
    set { fields.showTips = newValue }
  }

  var learnWords: Bool {
    get { fields.learnWords }
    set { fields.learnWords = newValue }
  }

  var autoAcceptGlide: Bool {
    get { fields.autoAcceptGlide }
    set { fields.autoAcceptGlide = newValue }
  }

  /// Whether keys trigger haptic feedback (default `true`).
  var hapticFeedback: Bool {
    get { fields.hapticEnabled }
    set { fields.hapticEnabled = newValue }
  }

  var keySoundEnabled: Bool {
    get { fields.keySoundEnabled }
    set { fields.keySoundEnabled = newValue }
  }

  var longPressSpeed: LongPressSpeed {
    get { LongPressSpeed(rawValue: fields.longPressSpeed) ?? .medium }
    set { fields.longPressSpeed = newValue.rawValue }
  }

  var glideScale: Int {
    get { fields.glideScale }
    set { fields.glideScale = max(Self.glideScaleMin, min(Self.glideScaleMax, newValue)) }
  }

  var glideX: Int {
    get { fields.glideX }
    set { fields.glideX = newValue }
  }

  var glideY: Int {
    get { fields.glideY }
    set { fields.glideY = newValue }
  }

  /// True when the glide sign has an explicit user-dragged position (`glideX >= 0 && glideY >= 0`).
  var glidePlaced: Bool {
    get { fields.glideX >= 0 && fields.glideY >= 0 }
    set {
      if !newValue {
        fields.glideX = Self.glideAuto
        fields.glideY = Self.glideAuto
      } else if fields.glideX < 0 || fields.glideY < 0 {
        fields.glideX = LookConfigCodec.defaultGlideX
        fields.glideY = LookConfigCodec.defaultGlideY
      }
    }
  }

  /// Explicit user override to show the globe key; on iOS, always combine with
  /// `UIInputViewController.needsInputModeSwitchKey` via `effectiveShowGlobe(needsInputModeSwitchKey:)`.
  var showGlobe: Bool {
    get { fields.forceGlobeKey }
    set { fields.forceGlobeKey = newValue }
  }

  /// On iOS, Apple requires showing the globe key whenever `needsInputModeSwitchKey` is true.
  func effectiveShowGlobe(needsInputModeSwitchKey: Bool) -> Bool {
    needsInputModeSwitchKey || fields.forceGlobeKey
  }

  // MARK: - Persistence (`UserDefaults.standard`)

  static func load(from defaults: UserDefaults = .standard) -> KeyboardSettings {
    var f = LookConfigCodec.Fields.installDefault()
    if let v = defaults.object(forKey: "theme") as? Int { f.theme = v }
    if let v = defaults.object(forKey: "appearance") as? Int { f.appearance = v }
    if let v = defaults.object(forKey: "keycap") as? Int { f.keycap = v }
    if let v = defaults.object(forKey: "ml_font") as? Int { f.mlFont = v }
    if let v = defaults.object(forKey: "latin_font") as? Int { f.latinFont = v }
    if let v = defaults.object(forKey: "bold") as? Bool { f.bold = v }
    if let v = defaults.object(forKey: "key_height_dp") as? Int { f.keyHeightDp = v }
    if let v = defaults.object(forKey: "row_gap_dp") as? Int { f.rowGapDp = v }
    if let v = defaults.object(forKey: "bottom_gap_dp") as? Int { f.bottomGapDp = v }

    let legacyScale = defaults.object(forKey: "font_scale") as? Int
    if let v = defaults.object(forKey: "ml_font_scale") as? Int {
      f.mlFontScale = v
    } else if let legacyScale, legacyScale > 0 {
      f.mlFontScale = legacyScale
    }
    if let v = defaults.object(forKey: "latin_font_scale") as? Int {
      f.latinFontScale = v
    } else if let legacyScale, legacyScale > 0 {
      f.latinFontScale = legacyScale
    }

    f.keyColorLight = readColor(defaults, key: "key_color_light")
    f.keyColorDark = readColor(defaults, key: "key_color_dark")
    f.bgColorLight = readColor(defaults, key: "bg_color_light")
    f.bgColorDark = readColor(defaults, key: "bg_color_dark")
    f.candNearLight = readColor(defaults, key: "cand_near_light")
    f.candNearDark = readColor(defaults, key: "cand_near_dark")
    f.candFarLight = readColor(defaults, key: "cand_far_light")
    f.candFarDark = readColor(defaults, key: "cand_far_dark")
    for i in 0..<LookConfigCodec.extraColorCount {
      f.extraColors[i] = readColor(defaults, key: LookConfigCodec.extraColorKeys[i])
    }

    if let v = defaults.object(forKey: "shadow_depth") as? Int { f.shadowDepth = v }
    if let v = defaults.object(forKey: "shadow_dir") as? Int { f.shadowDir = v }
    f.bgGradLight = BackgroundSpec.parseGradientLayers(defaults.string(forKey: "bg_grad_light"))
    f.bgGradDark = BackgroundSpec.parseGradientLayers(defaults.string(forKey: "bg_grad_dark"))
    if let v = defaults.object(forKey: "key_opacity") as? Int { f.keyOpacity = v }

    if let v = defaults.object(forKey: "bg_image_set") as? Bool { f.hasBgImage = v }
    if let v = defaults.object(forKey: "bg_image_version") as? NSNumber {
      f.bgImageVersion = v.int64Value
    }
    if let v = defaults.object(forKey: "bg_image_opacity") as? Int { f.bgImageOpacity = v }
    if let v = defaults.object(forKey: "bg_image_scale") as? Int { f.bgImageScale = v }
    f.bgImageAvgColor = readColor(defaults, key: "bg_image_avg_color")

    if let v = defaults.object(forKey: "glide_x") as? Int { f.glideX = v }
    if let v = defaults.object(forKey: "glide_y") as? Int { f.glideY = v }
    if let v = defaults.object(forKey: "glide_scale") as? Int { f.glideScale = v }
    if let v = defaults.object(forKey: "learn_words") as? Bool { f.learnWords = v }
    if let v = defaults.object(forKey: "auto_accept_glide") as? Bool { f.autoAcceptGlide = v }
    if let v = defaults.object(forKey: "typing_priority") as? Int {
      f.typingPriority = TypingPriority.fromCode(v)
    }
    if let v = defaults.object(forKey: "force_globe_key") as? Bool { f.forceGlobeKey = v }
    if let v = defaults.object(forKey: "suggestion_bar") as? Bool { f.suggestionBar = v }
    if let v = defaults.object(forKey: "number_row") as? Bool { f.numberRow = v }
    if let v = defaults.object(forKey: "show_tips") as? Bool { f.showTips = v }
    if let v = defaults.object(forKey: "long_press_speed") as? Int { f.longPressSpeed = v }
    if let v = defaults.object(forKey: "haptic_enabled") as? Bool { f.hapticEnabled = v }
    if let v = defaults.object(forKey: "key_sound_enabled") as? Bool { f.keySoundEnabled = v }

    let dblSpace = defaults.object(forKey: doubleSpacePeriodKey) as? Bool ?? true
    return KeyboardSettings(fields: f, doubleSpacePeriod: dblSpace)
  }

  func save(to defaults: UserDefaults = .standard) {
    var clean = self
    clean.sanitize()
    let f = clean.fields
    defaults.set(f.theme, forKey: "theme")
    defaults.set(f.appearance, forKey: "appearance")
    defaults.set(f.keycap, forKey: "keycap")
    defaults.set(f.mlFont, forKey: "ml_font")
    defaults.set(f.latinFont, forKey: "latin_font")
    defaults.set(f.bold, forKey: "bold")
    defaults.set(f.keyHeightDp, forKey: "key_height_dp")
    defaults.set(f.rowGapDp, forKey: "row_gap_dp")
    defaults.set(f.bottomGapDp, forKey: "bottom_gap_dp")
    defaults.set(f.latinFontScale, forKey: "font_scale")
    defaults.set(f.mlFontScale, forKey: "ml_font_scale")
    defaults.set(f.latinFontScale, forKey: "latin_font_scale")

    Self.writeColor(f.keyColorLight, to: defaults, key: "key_color_light")
    Self.writeColor(f.keyColorDark, to: defaults, key: "key_color_dark")
    Self.writeColor(f.bgColorLight, to: defaults, key: "bg_color_light")
    Self.writeColor(f.bgColorDark, to: defaults, key: "bg_color_dark")
    Self.writeColor(f.candNearLight, to: defaults, key: "cand_near_light")
    Self.writeColor(f.candNearDark, to: defaults, key: "cand_near_dark")
    Self.writeColor(f.candFarLight, to: defaults, key: "cand_far_light")
    Self.writeColor(f.candFarDark, to: defaults, key: "cand_far_dark")
    for i in 0..<LookConfigCodec.extraColorCount {
      Self.writeColor(f.extraColors[i], to: defaults, key: LookConfigCodec.extraColorKeys[i])
    }

    defaults.set(f.shadowDepth, forKey: "shadow_depth")
    defaults.set(f.shadowDir, forKey: "shadow_dir")
    defaults.set(BackgroundSpec.serializeGradientLayers(f.bgGradLight), forKey: "bg_grad_light")
    defaults.set(BackgroundSpec.serializeGradientLayers(f.bgGradDark), forKey: "bg_grad_dark")
    defaults.set(f.keyOpacity, forKey: "key_opacity")
    defaults.set(f.hasBgImage, forKey: "bg_image_set")
    defaults.set(NSNumber(value: f.bgImageVersion), forKey: "bg_image_version")
    defaults.set(f.bgImageOpacity, forKey: "bg_image_opacity")
    defaults.set(f.bgImageScale, forKey: "bg_image_scale")
    Self.writeColor(f.bgImageAvgColor, to: defaults, key: "bg_image_avg_color")

    defaults.set(f.glideX, forKey: "glide_x")
    defaults.set(f.glideY, forKey: "glide_y")
    defaults.set(f.glideScale, forKey: "glide_scale")
    defaults.set(f.learnWords, forKey: "learn_words")
    defaults.set(f.autoAcceptGlide, forKey: "auto_accept_glide")
    defaults.set(f.typingPriority.code, forKey: "typing_priority")
    defaults.set(f.forceGlobeKey, forKey: "force_globe_key")
    defaults.set(f.suggestionBar, forKey: "suggestion_bar")
    defaults.set(f.numberRow, forKey: "number_row")
    defaults.set(f.showTips, forKey: "show_tips")
    defaults.set(f.longPressSpeed, forKey: "long_press_speed")
    defaults.set(f.hapticEnabled, forKey: "haptic_enabled")
    defaults.set(f.keySoundEnabled, forKey: "key_sound_enabled")
    defaults.set(clean.doubleSpacePeriod, forKey: Self.doubleSpacePeriodKey)
  }

  private static func readColor(_ defaults: UserDefaults, key: String) -> UInt32 {
    guard defaults.object(forKey: key) != nil else { return 0 }
    return UInt32(truncatingIfNeeded: defaults.integer(forKey: key))
  }

  private static func writeColor(_ value: UInt32, to defaults: UserDefaults, key: String) {
    defaults.set(Int(bitPattern: UInt(value)), forKey: key)
  }

  /// Brings every setting back into its valid range (including iOS keycap opacity `20...100`).
  mutating func sanitize() {
    fields.sanitize()
    fields.keyOpacity = max(Self.keyOpacityMin, min(Self.keyOpacityMax, fields.keyOpacity))
  }

  /// Resets look, layout, and typing priority to fresh-install defaults while preserving
  /// learning, auto-accept, and device-local behavior toggles.
  mutating func reset() {
    fields.resetToInstallDefault()
    sanitize()
  }

  /// True when look, layout, and priority match fresh-install defaults (`VM1-39YKkqIUjqnjSJQLLu`).
  var isDefault: Bool {
    fields.isInstallDefault
  }

  func resolveDark(systemDark: Bool) -> Bool {
    fields.resolveDark(systemDark: systemDark)
  }

  // MARK: - 11 Custom Color Slots & Gradients

  func colorSlot(_ slot: ColorSlot, dark: Bool) -> UInt32 {
    fields.colorSlot(slot, dark: dark)
  }

  mutating func setColorSlot(_ slot: ColorSlot, dark: Bool, color: UInt32) {
    fields.setColorSlot(slot, dark: dark, color: color)
  }

  func keyColor(dark: Bool) -> UInt32 { colorSlot(.keys, dark: dark) }
  func bgColor(dark: Bool) -> UInt32 { colorSlot(.back, dark: dark) }
  func candNearColor(dark: Bool) -> UInt32 { colorSlot(.candNear, dark: dark) }
  func candFarColor(dark: Bool) -> UInt32 { colorSlot(.candFar, dark: dark) }

  mutating func setKeyColor(_ color: UInt32, dark: Bool) {
    setColorSlot(.keys, dark: dark, color: color)
  }

  mutating func setBgColor(_ color: UInt32, dark: Bool) {
    setColorSlot(.back, dark: dark, color: color)
  }

  mutating func setCandNearColor(_ color: UInt32, dark: Bool) {
    setColorSlot(.candNear, dark: dark, color: color)
  }

  mutating func setCandFarColor(_ color: UInt32, dark: Bool) {
    setColorSlot(.candFar, dark: dark, color: color)
  }

  func hasCustomCandidateColors(dark: Bool) -> Bool {
    candNearColor(dark: dark) != 0 || candFarColor(dark: dark) != 0
  }

  func gradientLayers(dark: Bool) -> [GradientLayer] {
    fields.gradientLayers(dark: dark)
  }

  mutating func setGradientLayers(_ layers: [GradientLayer], dark: Bool) {
    let norm = BackgroundSpec.normalizedLayers(layers)
    if dark {
      fields.bgGradDark = norm
    } else {
      fields.bgGradLight = norm
    }
  }

  mutating func setGradientLayer(at index: Int, _ layer: GradientLayer, dark: Bool) {
    guard index >= 0 && index < BackgroundSpec.maxGradientLayers else { return }
    var layers = gradientLayers(dark: dark)
    var clean = layer
    clean.sanitize()
    layers[index] = clean
    setGradientLayers(layers, dark: dark)
  }

  mutating func applyGradientPreset(_ presetIndex: Int, dark: Bool) {
    setGradientLayers(BackgroundSpec.gradientPreset(index: presetIndex, dark: dark), dark: dark)
  }

  mutating func clearGradients(dark: Bool) {
    fields.clearGradients(dark: dark)
  }

  mutating func compactGradients(dark: Bool) {
    fields.compactGradients(dark: dark)
  }

  func activeGradientCount(dark: Bool) -> Int {
    fields.activeGradientCount(dark: dark)
  }

  func hasGradient(dark: Bool) -> Bool {
    fields.hasGradient(dark: dark)
  }

  var hasAnyGradient: Bool {
    fields.hasAnyGradient
  }

  func hasBackgroundVisual(dark: Bool) -> Bool {
    fields.hasBackgroundVisual(dark: dark)
  }

  func findMatchingGradientPreset(dark: Bool) -> Int {
    fields.findMatchingGradientPreset(dark: dark)
  }

  func estimateBackgroundColor(dark: Bool, baseTray: UInt32) -> UInt32 {
    fields.estimateBackgroundColor(dark: dark, baseTray: baseTray)
  }

  // MARK: - Auto-Created Custom Theme & Named Saved Themes (up to 8)

  var hasCustomThemeOverrides: Bool {
    fields.hasCustomThemeOverrides
  }

  mutating func clearThemeOverrides() {
    fields.clearThemeOverrides()
  }

  mutating func applyTheme(from other: KeyboardSettings) {
    fields.applyThemeFrom(other.fields)
    sanitize()
  }

  @discardableResult
  mutating func applyTheme(fromCode code: String) -> Bool {
    guard let decoded = LookConfigCodec.decode(code) else { return false }
    fields.applyThemeFrom(decoded)
    sanitize()
    return true
  }

  func sameTheme(as other: KeyboardSettings) -> Bool {
    fields.sameThemeAs(other.fields)
  }

  func encodeThemeCode() -> String {
    var clean = self
    clean.sanitize()
    return clean.fields.encodeThemeCode()
  }

  func findMatchingSavedThemeIndex(in list: [SavedTheme]) -> Int {
    fields.findMatchingSavedThemeIndex(in: list)
  }

  static func loadCustomThemeCode(from defaults: UserDefaults = .standard) -> String {
    (defaults.string(forKey: customThemeCodeKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func saveCustomThemeCode(_ code: String, to defaults: UserDefaults = .standard) {
    defaults.set(code.trimmingCharacters(in: .whitespacesAndNewlines), forKey: customThemeCodeKey)
  }

  static func loadSavedThemes(from defaults: UserDefaults = .standard) -> [SavedTheme] {
    KeyboardColors.parseSavedThemes(defaults.string(forKey: savedThemesKey))
  }

  static func saveSavedThemes(_ list: [SavedTheme], to defaults: UserDefaults = .standard) {
    defaults.set(KeyboardColors.serializeSavedThemes(list), forKey: savedThemesKey)
  }

  /// Auto-saves the current custom theme snapshot into the anonymous `Custom` theme slot
  /// whenever color, shadow, gradient, or keycap opacity overrides diverge from all named themes.
  func persistCustomThemeIfNeeded(in defaults: UserDefaults = .standard) {
    guard hasCustomThemeOverrides else { return }
    let saved = Self.loadSavedThemes(from: defaults)
    if findMatchingSavedThemeIndex(in: saved) < 0 {
      Self.saveCustomThemeCode(encodeThemeCode(), to: defaults)
    }
  }

  /// Saves the current theme snapshot under `name` (updating an existing case-insensitive match
  /// or appending up to `maxSavedThemes` = 8 entries) and returns the updated saved list.
  @discardableResult
  func saveCurrentAsNamedTheme(
    name: String,
    to defaults: UserDefaults = .standard
  ) -> [SavedTheme] {
    let cleanName = KeyboardColors.sanitizeThemeName(name)
    var list = Self.loadSavedThemes(from: defaults)
    guard !cleanName.isEmpty else { return list }
    let code = encodeThemeCode()
    let entry = SavedTheme(name: cleanName, code: code)
    if let existingIdx = list.firstIndex(where: { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
      list[existingIdx] = entry
    } else if list.count < Self.maxSavedThemes {
      list.append(entry)
    } else {
      return list
    }
    Self.saveSavedThemes(list, to: defaults)
    return list
  }

  @discardableResult
  static func deleteSavedTheme(at index: Int, in defaults: UserDefaults = .standard) -> [SavedTheme] {
    var list = loadSavedThemes(from: defaults)
    guard index >= 0 && index < list.count else { return list }
    list.remove(at: index)
    saveSavedThemes(list, to: defaults)
    return list
  }

  @discardableResult
  static func renameSavedTheme(
    at index: Int,
    to newName: String,
    in defaults: UserDefaults = .standard
  ) -> [SavedTheme] {
    var list = loadSavedThemes(from: defaults)
    let cleanName = KeyboardColors.sanitizeThemeName(newName)
    guard index >= 0 && index < list.count, !cleanName.isEmpty else { return list }
    list[index] = SavedTheme(name: cleanName, code: list[index].code)
    saveSavedThemes(list, to: defaults)
    return list
  }

  // MARK: - Shareable `VM1-...` Config Codes & `SettingsHistory`

  func encodeConfigCode() -> String {
    var clean = self
    clean.sanitize()
    return LookConfigCodec.encode(clean.fields)
  }

  static func decodeConfigCode(_ raw: String) -> KeyboardSettings? {
    guard let decoded = LookConfigCodec.decode(raw) else { return nil }
    return KeyboardSettings(fields: decoded)
  }

  /// Applies a pasted or shared `VM1-...` (or forward-compatible `VM2+...`) code onto `self`,
  /// preserving device-local preferences (`learnWords`, `autoAcceptGlide`, `showTips`,
  /// `longPressSpeed`, `hapticFeedback`, `keySoundEnabled`, `doubleSpacePeriod`).
  @discardableResult
  mutating func applyConfigCode(
    _ raw: String,
    persistCustomTo defaults: UserDefaults? = nil
  ) -> LookConfigCodec.DecodeResult? {
    guard let result = LookConfigCodec.decodeConfig(raw) else { return nil }
    fields.copyLookFrom(result.fields)
    sanitize()
    if let defaults {
      persistCustomThemeIfNeeded(in: defaults)
    }
    return result
  }

  /// Loads the persistent infinite look undo/redo stack anchored at `self`.
  func loadHistory(from defaults: UserDefaults = .standard) -> SettingsHistory {
    SettingsHistory.load(from: defaults, current: fields)
  }

  /// Records `self` into `history` and persists to `defaults` if changed.
  @discardableResult
  func recordHistory(
    _ history: SettingsHistory,
    savingTo defaults: UserDefaults = .standard
  ) -> Bool {
    history.record(fields, savingTo: defaults)
  }

  /// Steps backward in `history`, updating `self` while preserving device-local switches.
  @discardableResult
  mutating func undo(
    using history: SettingsHistory,
    savingTo defaults: UserDefaults = .standard
  ) -> Bool {
    guard history.undo(&fields, savingTo: defaults) else { return false }
    sanitize()
    return true
  }

  /// Steps forward in `history`, updating `self` while preserving device-local switches.
  @discardableResult
  mutating func redo(
    using history: SettingsHistory,
    savingTo defaults: UserDefaults = .standard
  ) -> Bool {
    guard history.redo(&fields, savingTo: defaults) else { return false }
    sanitize()
    return true
  }

  // MARK: - Glide Sign Stage & Placement

  /// Where the glide sign can be placed and how big it is at 100%. On iOS a keyboard extension
  /// draws only inside its own bounds, so the stage is the keyboard's own area.
  struct GlideStage {
    var width: CGFloat = 0
    var height: CGFloat = 0
    var keyboardTop: CGFloat = 0
    var keysTop: CGFloat = 0
    var baseW: CGFloat = 0
    var baseH: CGFloat = 0
    var autoX: CGFloat = 0
    var autoY: CGFloat = 0
    var edge: CGFloat = 0
    var topMin: CGFloat = 0
    var bottomMin: CGFloat = 0
  }

  func glideSignHeight(in stage: GlideStage) -> CGFloat {
    let scale = CGFloat(glideScale) / 100
    return max(1, min(stage.height - stage.topMin - stage.bottomMin, stage.baseH * scale))
  }

  /// Places the glide sign on `stage` at `desiredWidth` (or `stage.baseW` scaled when nil),
  /// clamped wholly inside the stage edges.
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

  static func snapGlideCenterY(
    _ centerY: CGFloat,
    signHeight: CGFloat,
    keysTop: CGFloat,
    snapPt: CGFloat = 16
  ) -> CGFloat {
    CGFloat(
      KeyboardColors.snapGlideCenterY(
        centerY: Float(centerY),
        signHeight: Float(signHeight),
        keysTop: Float(keysTop),
        snapPx: Float(snapPt)
      )
    )
  }

  // MARK: - Bundled Fonts & CoreText Registration

  private static let fontLock = NSLock()
  private static var bundledFontsRegistered = false
  private static var directCGFonts: [String: CGFont] = [:]

  /// All 21 SIL OFL `.ttf` font files shipped inside `Shared/Resources/Fonts/`.
  /// `Gelasio-Regular` is listed before `Gelasio-Bold` because `Gelasio-Bold.ttf` carries
  /// PostScript name `Gelasio-Regular` with weight class 700; `directCGFont(named:)` loads
  /// `Gelasio-Bold.ttf` directly so genuine bold outlines render cleanly.
  static let bundledFontFiles: [String] = [
    "Sulekha-Regular",
    "Sulekha2022-Regular",
    "Sulekha1971-Regular",
    "Gayathri-Regular",
    "Gayathri-Bold",
    "AnekMalayalam-Regular",
    "AnekMalayalam-Bold",
    "NotoSansMalayalam-Regular",
    "NotoSansMalayalam-Bold",
    "NotoSerifMalayalam-Regular",
    "NotoSerifMalayalam-Bold",
    "Bailey-Regular",
    "RITEzhuthu-Regular",
    "Nupuram-Regular",
    "Nupuram-Bold",
    "Inconsolata-Regular",
    "Inconsolata-Bold",
    "NotoSans-Regular",
    "NotoSans-Bold",
    "Gelasio-Regular",
    "Gelasio-Bold",
  ]

  private static func locateFontURL(named fileName: String) -> URL? {
    let bundles: [Bundle] = {
      let own = Bundle(for: BundleToken.self)
      return own === Bundle.main ? [own] : [own, Bundle.main]
    }()
    let subdirs: [String?] = [nil, "Fonts", "Resources/Fonts", "Resources"]
    for bundle in bundles {
      for subdir in subdirs {
        if let url = bundle.url(forResource: fileName, withExtension: "ttf", subdirectory: subdir) {
          return url
        }
      }
    }
    return nil
  }

  /// Registers every bundled `.ttf` file once per process using `Bundle(for:)` so both the
  /// container app and keyboard extension see all 10 Malayalam and 4 Latin fonts.
  static func registerBundledFonts() {
    fontLock.lock()
    if bundledFontsRegistered {
      fontLock.unlock()
      return
    }
    bundledFontsRegistered = true
    fontLock.unlock()

    for name in bundledFontFiles {
      if let url = locateFontURL(named: name) {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }

  private static func directCGFont(named fileName: String) -> CGFont? {
    fontLock.lock()
    if let cached = directCGFonts[fileName] {
      fontLock.unlock()
      return cached
    }
    fontLock.unlock()

    guard let url = locateFontURL(named: fileName),
          let provider = CGDataProvider(url: url as CFURL),
          let cgFont = CGFont(provider)
    else {
      return nil
    }
    fontLock.lock()
    directCGFonts[fileName] = cgFont
    fontLock.unlock()
    return cgFont
  }

  private static func loadUIFont(
    postScriptName: String,
    fileName: String?,
    size: CGFloat,
    heavy: Bool
  ) -> UIFont {
    // Gelasio-Bold.ttf carries PostScript name "Gelasio-Regular" (weight class 700 vs 400),
    // so load both Gelasio weights directly from their bundled CGFont files to prevent collisions.
    if let fileName,
       fileName == "Gelasio-Regular" || fileName == "Gelasio-Bold",
       let cgFont = directCGFont(named: fileName)
    {
      return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil) as UIFont
    }
    if let font = UIFont(name: postScriptName, size: size) {
      return font
    }
    if let fileName, let cgFont = directCGFont(named: fileName) {
      return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil) as UIFont
    }
    return UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .regular)
  }

  static func mlUIFont(font: MlFont, size: CGFloat, heavy: Bool) -> UIFont {
    registerBundledFonts()
    let spec = font.spec
    let psName = (heavy ? spec.boldPostScriptName : nil) ?? spec.regularPostScriptName
    let fileName = (heavy ? spec.boldFileName : nil) ?? spec.regularFileName
    return loadUIFont(postScriptName: psName, fileName: fileName, size: size, heavy: heavy)
  }

  static func latinUIFont(font: LatinFont, size: CGFloat, heavy: Bool) -> UIFont {
    if font != .georgia {
      registerBundledFonts()
    }
    let spec = font.spec
    let psName = heavy ? spec.boldPostScriptName : spec.regularPostScriptName
    let fileName = heavy ? spec.boldFileName : spec.regularFileName
    return loadUIFont(postScriptName: psName, fileName: fileName, size: size, heavy: heavy)
  }

  func mlUIFont(size: CGFloat, strong: Bool = false) -> UIFont {
    Self.mlUIFont(font: mlFont, size: size, heavy: bold || strong)
  }

  func latinUIFont(size: CGFloat, strong: Bool = false) -> UIFont {
    Self.latinUIFont(font: latinFont, size: size, heavy: bold || strong)
  }

  func mlNeedsFakeBold(strong: Bool = false) -> Bool {
    fields.mlNeedsFakeBold(strong: strong)
  }

  /// User Malayalam font-size multiplier (`0.70...2.50`, `1.40` install default).
  var mlUserFontScale: CGFloat {
    CGFloat(fields.mlUserFontScale)
  }

  /// User Latin font-size multiplier (`0.70...2.50`, `1.55` install default).
  var latinUserFontScale: CGFloat {
    CGFloat(fields.latinUserFontScale)
  }

  /// Normalized optical text-size multiplier across the 10 Malayalam fonts.
  func mlFontScale(strong: Bool = false) -> CGFloat {
    CGFloat(fields.mlOpticalFontScale(strong: strong))
  }

  /// Normalized optical text-size multiplier across the 4 Latin fonts.
  func latinFontScale(strong: Bool = false) -> CGFloat {
    CGFloat(fields.latinOpticalFontScale(strong: strong))
  }

  /// Combined optical normalization and user Malayalam slider multiplier for keycap labels.
  func mlKeyFontScale(strong: Bool = false) -> CGFloat {
    CGFloat(fields.mlKeyFontScale(strong: strong))
  }

  /// Combined optical normalization and user Latin slider multiplier for keycap labels.
  func latinKeyFontScale(strong: Bool = false) -> CGFloat {
    CGFloat(fields.latinKeyFontScale(strong: strong))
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

  /// Builds an attributed string splitting Latin and Malayalam runs into their chosen fonts
  /// with optional optical and user font-size scaling. Fake bold stroke thickening applies only
  /// to single-weight Malayalam fonts (Sulekha variants, Bailey, RIT Ezhuthu).
  func attributedLabel(
    _ text: String,
    size: CGFloat,
    color: UIColor,
    strong: Bool = false,
    forCoreText: Bool = false,
    applyOpticalScale: Bool = true,
    applyUserScale: Bool = false
  ) -> NSAttributedString {
    let latMul =
      (applyOpticalScale ? latinFontScale(strong: strong) : 1.0)
      * (applyUserScale ? latinUserFontScale : 1.0)
    let mlMul =
      (applyOpticalScale ? mlFontScale(strong: strong) : 1.0)
      * (applyUserScale ? mlUserFontScale : 1.0)

    var latinAttrs: [NSAttributedString.Key: Any] = [
      .font: latinUIFont(size: max(1, size * latMul), strong: strong),
      .foregroundColor: color,
    ]
    var mlAttrs: [NSAttributedString.Key: Any] = [
      .font: mlUIFont(size: max(1, size * mlMul), strong: strong),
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
        out.setAttributes(
          mlAttrs,
          range: NSRange(location: runStartUtf16, length: utf16Pos - runStartUtf16)
        )
      }
    }
    return out
  }

  // MARK: - Colors & `UIPalette`

  /// Converts a 32-bit `0xAARRGGBB` color to `UIColor`.
  static func uiColor(_ argb: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255.0,
      green: CGFloat((argb >> 8) & 0xFF) / 255.0,
      blue: CGFloat(argb & 0xFF) / 255.0,
      alpha: CGFloat((argb >> 24) & 0xFF) / 255.0
    )
  }

  /// Converts a 24-bit or 32-bit RGB color to `UIColor` with an explicit alpha in `0...1`.
  static func uiColor(_ rgb: UInt32, alpha: CGFloat) -> UIColor {
    UIColor(
      red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
      green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
      blue: CGFloat(rgb & 0xFF) / 255.0,
      alpha: max(0, min(1, alpha))
    )
  }

  /// Extracts a 32-bit `0xAARRGGBB` integer from a `UIColor`.
  static func argb(from color: UIColor) -> UInt32 {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    _ = color.getRed(&r, green: &g, blue: &b, alpha: &a)
    let ai = UInt32(max(0, min(255, Int(round(a * 255)))))
    let ri = UInt32(max(0, min(255, Int(round(r * 255)))))
    let gi = UInt32(max(0, min(255, Int(round(g * 255)))))
    let bi = UInt32(max(0, min(255, Int(round(b * 255)))))
    return (ai << 24) | (ri << 16) | (gi << 8) | bi
  }

  static func blend(_ a: UIColor, _ b: UIColor, t: CGFloat) -> UIColor {
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    _ = a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    _ = b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    let c = max(0, min(1, t))
    return UIColor(
      red: r1 + (r2 - r1) * c,
      green: g1 + (g2 - g1) * c,
      blue: b1 + (b2 - b1) * c,
      alpha: a1 + (a2 - a1) * c
    )
  }

  static func contrastInk(for color: UIColor) -> UIColor {
    let opaque = 0xFF000000 | (argb(from: color) & 0x00FFFFFF)
    return uiColor(KeyboardColors.contrastInk(opaque))
  }

  /// Complete 30-color `UIColor` projection of `KeyboardPalette` for UIKit / CoreGraphics drawing.
  struct UIPalette: Equatable {
    let raw: KeyboardPalette
    var tray: UIColor
    var topBorder: UIColor
    var keyBg: UIColor
    var keyPressed: UIColor
    var keyShadow: UIColor
    var specialBg: UIColor
    var specialInk: UIColor
    var actionBg: UIColor
    var actionInk: UIColor
    var accentBg: UIColor
    var accentInk: UIColor
    var ink: UIColor
    var mutedInk: UIColor
    var trayInk: UIColor
    var trayMutedInk: UIColor
    var barBg: UIColor
    var barInk: UIColor
    var barMutedInk: UIColor
    var indicator: UIColor
    var indicatorTrack: UIColor
    var popupBg: UIColor
    var popupBorder: UIColor
    var popupSelect: UIColor
    var pickerNear: UIColor
    var pickerMid: UIColor
    var pickerFar: UIColor
    var pickerInkNear: UIColor
    var pickerInkFar: UIColor
    var pickerCloseBg: UIColor
    var pickerCloseInk: UIColor

    init(from p: KeyboardPalette) {
      self.raw = p
      tray = KeyboardSettings.uiColor(p.tray)
      topBorder = KeyboardSettings.uiColor(p.topBorder)
      keyBg = KeyboardSettings.uiColor(p.keyBg)
      keyPressed = KeyboardSettings.uiColor(p.keyPressed)
      keyShadow = KeyboardSettings.uiColor(p.keyShadow)
      specialBg = KeyboardSettings.uiColor(p.specialBg)
      specialInk = KeyboardSettings.uiColor(p.specialInk)
      actionBg = KeyboardSettings.uiColor(p.actionBg)
      actionInk = KeyboardSettings.uiColor(p.actionInk)
      accentBg = KeyboardSettings.uiColor(p.accentBg)
      accentInk = KeyboardSettings.uiColor(p.accentInk)
      ink = KeyboardSettings.uiColor(p.ink)
      mutedInk = KeyboardSettings.uiColor(p.mutedInk)
      trayInk = KeyboardSettings.uiColor(p.trayInk)
      trayMutedInk = KeyboardSettings.uiColor(p.trayMutedInk)
      barBg = KeyboardSettings.uiColor(p.barBg)
      barInk = KeyboardSettings.uiColor(p.barInk)
      barMutedInk = KeyboardSettings.uiColor(p.barMutedInk)
      indicator = KeyboardSettings.uiColor(p.indicator)
      indicatorTrack = KeyboardSettings.uiColor(p.indicatorTrack)
      popupBg = KeyboardSettings.uiColor(p.popupBg)
      popupBorder = KeyboardSettings.uiColor(p.popupBorder)
      popupSelect = KeyboardSettings.uiColor(p.popupSelect)
      pickerNear = KeyboardSettings.uiColor(p.pickerNear)
      pickerMid = KeyboardSettings.uiColor(p.pickerMid)
      pickerFar = KeyboardSettings.uiColor(p.pickerFar)
      pickerInkNear = KeyboardSettings.uiColor(p.pickerInkNear)
      pickerInkFar = KeyboardSettings.uiColor(p.pickerInkFar)
      pickerCloseBg = KeyboardSettings.uiColor(p.pickerCloseBg)
      pickerCloseInk = KeyboardSettings.uiColor(p.pickerCloseInk)
    }

    func color(for slot: ColorSlot) -> UIColor {
      KeyboardSettings.uiColor(raw.color(for: slot))
    }

    static func == (lhs: UIPalette, rhs: UIPalette) -> Bool {
      lhs.raw == rhs.raw
    }
  }

  /// Resolved ARGB `KeyboardPalette` for the current theme and all 11 custom color slots.
  func rawPalette(dark: Bool) -> KeyboardPalette {
    fields.palette(dark: dark)
  }

  /// Resolved `UIPalette` for the current theme and all 11 custom color slots.
  func uiPalette(dark: Bool) -> UIPalette {
    UIPalette(from: fields.palette(dark: dark))
  }

  /// Alias for `uiPalette(dark:)`.
  func palette(dark: Bool) -> UIPalette {
    uiPalette(dark: dark)
  }

  /// Base `UIPalette` for one of the 12 built-in themes without custom overrides.
  static func palette(theme: ThemeId, dark: Bool) -> UIPalette {
    UIPalette(from: KeyboardPalette.base(theme: theme, dark: dark))
  }
}
