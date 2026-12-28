import Foundation

/// Keycap shadow depth (wire value `0 = Subtle` matches the legacy 1pt look so existing `VM1-...`
/// look codes stay bit-identical).
enum ShadowDepth: Int, CaseIterable, Equatable, Hashable, Codable {
  case subtle = 0
  case off = 1
  case medium = 2
  case deep = 3

  static let count = 4
  /// Visual slider/chip order presented in the UI: Off, Subtle, Medium, Deep.
  static let displayOrder: [ShadowDepth] = [.off, .subtle, .medium, .deep]
  static let names = ["Subtle", "Off", "Medium", "Deep"]

  var title: String {
    Self.names[rawValue]
  }
}

/// Keycap shadow direction (`0 = Down / South` matches the default look; clockwise around the key)
/// and the 3x3 compass pad mapping (`-1` for the center Off dot).
enum ShadowDirection {
  static let south = 0
  static let count = 8
  static let dx: [Float] = [0, 1, 1, 1, 0, -1, -1, -1]
  static let dy: [Float] = [1, 1, 0, -1, -1, -1, 0, 1]
  /// Row-major 3x3 compass pad mapping to `0..7`, or `-1` for the center Off dot.
  static let padToDir: [Int] = [5, 4, 3, 6, -1, 2, 7, 0, 1]
}

/// Background image scaling modes (device-local; never embedded in `VM1-...` look codes).
enum BackgroundImageScale: Int, CaseIterable, Equatable, Hashable, Codable {
  case crop = 0
  case stretch = 1
  case tile = 2

  static let count = 3
  static let names = ["Crop", "Stretch", "Tile"]
  static let defaultOpacity = 100
  static let defaultKeyOpacity = 100
  static let fileName = "keyboard_bg.img"

  var title: String {
    Self.names[rawValue]
  }
}

/// Background gradient layer kind (`0 = none` so defaults emit zero extra `VM1` bits).
enum GradientLayerType: Int, CaseIterable, Equatable, Hashable, Codable {
  case none = 0
  case linear = 1
  case radial = 2

  static let count = 3
}

/// One stackable linear or radial gradient layer drawn over the keyboard background tray,
/// mirroring Android `v1.65.13` `KeyboardSettings.GradientLayer` and `BackgroundRenderer`.
struct GradientLayer: Equatable, Hashable, Codable {
  static let maxLayers = 3
  /// Anchor index `8` is the center anchor for radial gradients (`0..7` match `ShadowDirection`).
  static let dirCenter = 8
  static let dirCount = 9
  static let anchorX: [Float] = [0.5, 1, 1, 1, 0.5, 0, 0, 0, 0.5]
  static let anchorY: [Float] = [1, 1, 0.5, 0, 0, 0, 0.5, 1, 0.5]

  var type: GradientLayerType = .none
  /// `0..7` for linear direction (clockwise from South), or `0..8` for radial anchor (`8` = center).
  var dir: Int = 1
  /// When true, the outer stop fades smoothly to transparent alpha 0.
  var fadeEdge: Bool = false
  /// Layer opacity in percent (`0...100`).
  var opacity: Int = 100
  var color0: UInt32 = 0
  var color1: UInt32 = 0
  /// Optional 3rd stop (`0` for a 2-stop gradient).
  var color2: UInt32 = 0

  init(
    type: GradientLayerType = .none,
    dir: Int = 1,
    fadeEdge: Bool = false,
    opacity: Int = 100,
    color0: UInt32 = 0,
    color1: UInt32 = 0,
    color2: UInt32 = 0
  ) {
    self.type = type
    self.dir = dir
    self.fadeEdge = fadeEdge
    self.opacity = opacity
    self.color0 = color0
    self.color1 = color1
    self.color2 = color2
    if type != .none {
      sanitize()
    }
  }

  init(
    rawType: Int,
    dir: Int,
    fadeEdge: Bool,
    opacity: Int,
    color0: UInt32,
    color1: UInt32,
    color2: UInt32 = 0
  ) {
    self.type = GradientLayerType(rawValue: rawType) ?? .none
    self.dir = dir
    self.fadeEdge = fadeEdge
    self.opacity = opacity
    self.color0 = color0
    self.color1 = color1
    self.color2 = color2
    sanitize()
  }

  var isActive: Bool {
    type == .linear || type == .radial
  }

  mutating func clear() {
    type = .none
    dir = 1
    fadeEdge = false
    opacity = 100
    color0 = 0
    color1 = 0
    color2 = 0
  }

  mutating func set(
    type: GradientLayerType,
    dir: Int,
    fadeEdge: Bool,
    opacity: Int,
    color0: UInt32,
    color1: UInt32,
    color2: UInt32 = 0
  ) {
    self.type = type
    self.dir = dir
    self.fadeEdge = fadeEdge
    self.opacity = opacity
    self.color0 = color0
    self.color1 = color1
    self.color2 = color2
    sanitize()
  }

  mutating func sanitize() {
    guard type == .linear || type == .radial else {
      clear()
      return
    }
    if type == .linear {
      dir = (dir < 0 || dir >= ShadowDirection.count) ? 1 : dir
    } else {
      dir = (dir < 0 || dir >= Self.dirCount) ? Self.dirCenter : dir
    }
    opacity = max(0, min(100, opacity))
    color0 = color0 == 0 ? 0xFFFFFFFF : (color0 | 0xFF000000)
    color1 = color1 == 0 ? color0 : (color1 | 0xFF000000)
    color2 = KeyboardColors.opaqueOrZero(color2)
  }

  func sameAs(_ other: GradientLayer?) -> Bool {
    guard let o = other else { return !isActive }
    if !isActive && !o.isActive { return true }
    return type == o.type
      && dir == o.dir
      && fadeEdge == o.fadeEdge
      && opacity == o.opacity
      && color0 == o.color0
      && color1 == o.color1
      && color2 == o.color2
  }

  static func == (lhs: GradientLayer, rhs: GradientLayer) -> Bool {
    lhs.sameAs(rhs)
  }

  func hash(into hasher: inout Hasher) {
    if !isActive {
      hasher.combine(0)
      return
    }
    hasher.combine(type)
    hasher.combine(dir)
    hasher.combine(fadeEdge)
    hasher.combine(opacity)
    hasher.combine(color0)
    hasher.combine(color1)
    hasher.combine(color2)
  }

  func stopColor(_ idx: Int) -> UInt32 {
    if idx == 0 { return color0 }
    if idx == 1 { return color1 }
    return color2
  }

  mutating func setStopColor(_ idx: Int, color: UInt32) {
    let c = KeyboardColors.opaqueOrZero(color)
    if idx == 0 {
      if c != 0 { color0 = c }
    } else if idx == 1 {
      if c != 0 { color1 = c }
    } else if idx == 2 {
      color2 = c
    }
  }

  /// Resolved ARGB stops and normalized locations matching Android `BackgroundRenderer.buildShader`.
  struct ResolvedStop: Equatable {
    let argb: UInt32
    let location: Float
  }

  func resolvedStops() -> [ResolvedStop] {
    guard isActive && opacity > 0 else { return [] }
    let a = max(0, min(255, Int(floorf(Float(opacity) * 2.55 + 0.5))))
    func withAlpha(_ rgb: UInt32, _ alpha: Int) -> UInt32 {
      (UInt32(alpha & 0xFF) << 24) | (rgb & 0x00FFFFFF)
    }
    let c0 = withAlpha(color0, a)
    if color2 != 0 {
      return [
        ResolvedStop(argb: c0, location: 0),
        ResolvedStop(argb: withAlpha(color1, a), location: 0.5),
        ResolvedStop(argb: withAlpha(color2, fadeEdge ? 0 : a), location: 1),
      ]
    }
    if fadeEdge {
      let mid = KeyboardColors.mix(color0, color1, 0.5)
      let midAlpha = Int(floorf(Float(a) * 0.45 + 0.5))
      return [
        ResolvedStop(argb: c0, location: 0),
        ResolvedStop(argb: withAlpha(mid, midAlpha), location: 0.55),
        ResolvedStop(argb: withAlpha(color1, 0), location: 1),
      ]
    }
    return [
      ResolvedStop(argb: c0, location: 0),
      ResolvedStop(argb: withAlpha(color1, a), location: 1),
    ]
  }
}

/// Curated 10-preset gradient catalog, stack normalization, persistence serialization, and
/// blended background color estimation matching Android `v1.65.13` `KeyboardSettings.java`.
enum BackgroundSpec {
  static let maxGradientLayers = GradientLayer.maxLayers
  static let defaultKeyOpacity = BackgroundImageScale.defaultKeyOpacity
  static let defaultBgImageOpacity = BackgroundImageScale.defaultOpacity

  static let presetNames = [
    "Dawn", "Ocean", "Meadow", "Sunset", "Sand",
    "Aurora", "Bloom", "Lagoon", "Dusk", "Ember",
  ]
  static let presetCount = presetNames.count

  /// Returns `maxGradientLayers` (3) cleared inactive gradient layers.
  static func emptyLayers() -> [GradientLayer] {
    [GradientLayer(), GradientLayer(), GradientLayer()]
  }

  /// Normalizes any layer slice into an exact `maxGradientLayers` (3) array with each layer sanitized.
  static func normalizedLayers(_ layers: [GradientLayer]) -> [GradientLayer] {
    var out = emptyLayers()
    let n = min(maxGradientLayers, layers.count)
    for i in 0..<n {
      var g = layers[i]
      g.sanitize()
      out[i] = g
    }
    return out
  }

  /// Returns the curated gradient preset at `index` (`0..<presetCount`) for light or dark mode.
  static func gradientPreset(index: Int, dark: Bool) -> [GradientLayer] {
    var out = emptyLayers()
    switch index {
    case 0: // Dawn
      out[0].set(
        type: .linear, dir: 1, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF2E1E28 : 0xFFFCE3D8,
        color1: dark ? 0xFF1A1E36 : 0xFFE5D9F2)
    case 1: // Ocean
      out[0].set(
        type: .linear, dir: 1, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF0E2430 : 0xFFCBEBF2,
        color1: dark ? 0xFF15223D : 0xFFD7E5FA,
        color2: dark ? 0xFF211B38 : 0xFFE8E0F7)
    case 2: // Meadow
      out[0].set(
        type: .linear, dir: 0, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF14261B : 0xFFDDF0D8,
        color1: dark ? 0xFF222316 : 0xFFF4EED1)
    case 3: // Sunset
      out[0].set(
        type: .linear, dir: 2, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF361C1B : 0xFFFBD3C1,
        color1: dark ? 0xFF311A2B : 0xFFF7C8D8,
        color2: dark ? 0xFF1D1B36 : 0xFFD9D2F2)
    case 4: // Sand
      out[0].set(
        type: .linear, dir: 1, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF26201A : 0xFFF2E5D5,
        color1: dark ? 0xFF182324 : 0xFFDCE7E5)
    case 5: // Aurora (2-layer: linear sky + radial mint glow at top-right)
      out[0].set(
        type: .linear, dir: 1, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF11182B : 0xFFD8E4F8,
        color1: dark ? 0xFF1E1633 : 0xFFE9DCF5)
      out[1].set(
        type: .radial, dir: 3, fadeEdge: true, opacity: dark ? 42 : 68,
        color0: dark ? 0xFF2DD4A8 : 0xFF9CE8D4,
        color1: dark ? 0xFF2DD4A8 : 0xFF9CE8D4)
    case 6: // Bloom (3-layer mesh: linear base + rose top-left + gold bottom-right)
      out[0].set(
        type: .linear, dir: 1, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF1A1522 : 0xFFF4EBF2,
        color1: dark ? 0xFF141B29 : 0xFFEAEFF9)
      out[1].set(
        type: .radial, dir: 5, fadeEdge: true, opacity: dark ? 42 : 65,
        color0: dark ? 0xFFC94B78 : 0xFFF7B2C8,
        color1: dark ? 0xFFC94B78 : 0xFFF7B2C8)
      out[2].set(
        type: .radial, dir: 1, fadeEdge: true, opacity: dark ? 38 : 62,
        color0: dark ? 0xFFD99B38 : 0xFFFAD99E,
        color1: dark ? 0xFFD99B38 : 0xFFFAD99E)
    case 7: // Lagoon (2-layer: linear teal + soft radial center highlight)
      out[0].set(
        type: .linear, dir: 0, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF0D1C24 : 0xFFCBE4EC,
        color1: dark ? 0xFF132A30 : 0xFFDCEEF2)
      out[1].set(
        type: .radial, dir: GradientLayer.dirCenter, fadeEdge: true, opacity: dark ? 38 : 58,
        color0: dark ? 0xFF38A3A5 : 0xFFFFF6E5,
        color1: dark ? 0xFF38A3A5 : 0xFFFFF6E5)
    case 8: // Dusk (3-layer mesh: indigo base + coral bottom-left + violet top-right)
      out[0].set(
        type: .linear, dir: 2, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF141929 : 0xFFD9DFEE,
        color1: dark ? 0xFF1E182B : 0xFFE8DDF0)
      out[1].set(
        type: .radial, dir: 7, fadeEdge: true, opacity: dark ? 40 : 58,
        color0: dark ? 0xFFC45D47 : 0xFFF2B6A0,
        color1: dark ? 0xFFC45D47 : 0xFFF2B6A0)
      out[2].set(
        type: .radial, dir: 3, fadeEdge: true, opacity: dark ? 42 : 55,
        color0: dark ? 0xFF6E56B8 : 0xFFBFAEE8,
        color1: dark ? 0xFF6E56B8 : 0xFFBFAEE8)
    case 9: // Ember (2-layer: terracotta-cream linear + amber top-left glow)
      out[0].set(
        type: .linear, dir: 1, fadeEdge: false, opacity: 100,
        color0: dark ? 0xFF211310 : 0xFFF5DDD0,
        color1: dark ? 0xFF171014 : 0xFFECD4C4)
      out[1].set(
        type: .radial, dir: 5, fadeEdge: true, opacity: dark ? 46 : 62,
        color0: dark ? 0xFFB85A2A : 0xFFF8C98E,
        color1: dark ? 0xFFB85A2A : 0xFFF8C98E)
    default:
      break
    }
    return out
  }

  static func activeCount(_ layers: [GradientLayer]) -> Int {
    var n = 0
    for i in 0..<min(maxGradientLayers, layers.count) where layers[i].isActive {
      n += 1
    }
    return n
  }

  static func hasActiveGradient(_ layers: [GradientLayer]) -> Bool {
    activeCount(layers) > 0
  }

  /// Shifts active gradient layers into contiguous leading slots `0..<count`.
  static func compactLayers(_ layers: [GradientLayer]) -> [GradientLayer] {
    let norm = normalizedLayers(layers)
    var out = emptyLayers()
    var write = 0
    for i in 0..<maxGradientLayers where norm[i].isActive {
      out[write] = norm[i]
      write += 1
    }
    return out
  }

  /// Returns the matching preset index (`0..<presetCount`), or `-1` if `layers` match no preset.
  static func findMatchingPreset(layers: [GradientLayer], dark: Bool) -> Int {
    let cur = normalizedLayers(layers)
    guard hasActiveGradient(cur) else { return -1 }
    for p in 0..<presetCount {
      let preset = gradientPreset(index: p, dark: dark)
      var match = true
      for i in 0..<maxGradientLayers {
        if !cur[i].sameAs(preset[i]) {
          match = false
          break
        }
      }
      if match { return p }
    }
    return -1
  }

  static func sameLayers(_ a: [GradientLayer], _ b: [GradientLayer]) -> Bool {
    let na = normalizedLayers(a)
    let nb = normalizedLayers(b)
    for i in 0..<maxGradientLayers {
      if !na[i].sameAs(nb[i]) { return false }
    }
    return true
  }

  /// Serializes active gradient layers into Android's compact `UserDefaults`/`SharedPreferences`
  /// format (`type,dir,fade,opacity,RRGGBB,RRGGBB,RRGGBB|0;...`).
  static func serializeGradientLayers(_ layers: [GradientLayer]) -> String {
    let norm = normalizedLayers(layers)
    var parts: [String] = []
    for g in norm where g.isActive {
      let c0 = String(format: "%06X", g.color0 & 0xFFFFFF)
      let c1 = String(format: "%06X", g.color1 & 0xFFFFFF)
      let c2 = g.color2 != 0 ? String(format: "%06X", g.color2 & 0xFFFFFF) : "0"
      parts.append("\(g.type.rawValue),\(g.dir),\(g.fadeEdge ? 1 : 0),\(g.opacity),\(c0),\(c1),\(c2)")
    }
    return parts.joined(separator: ";")
  }

  /// Parses serialized gradient layers back into a normalized 3-layer array.
  static func parseGradientLayers(_ raw: String?) -> [GradientLayer] {
    var out = emptyLayers()
    guard let raw, !raw.isEmpty else { return out }
    var idx = 0
    for segment in raw.split(separator: ";", omittingEmptySubsequences: true) {
      if idx >= maxGradientLayers { break }
      let parts = segment.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
      guard parts.count >= 6,
            let rawType = Int(parts[0]),
            let dir = Int(parts[1]),
            let op = Int(parts[3])
      else { continue }
      let fade = parts[2] == "1"
      let c0 = KeyboardColors.parseHex(parts[4])
      let c1 = KeyboardColors.parseHex(parts[5])
      let c2 = (parts.count >= 7 && parts[6] != "0") ? KeyboardColors.parseHex(parts[6]) : 0
      let layer = GradientLayer(
        rawType: rawType, dir: dir, fadeEdge: fade, opacity: op, color0: c0, color1: c1, color2: c2)
      if layer.isActive {
        out[idx] = layer
        idx += 1
      }
    }
    return out
  }

  /// Estimates the blended average color of tray + stacked gradients + background image for label
  /// contrast checks (exact match to `KeyboardSettings.estimateBackgroundColor`).
  static func estimateBackgroundColor(
    baseTray: UInt32,
    layers: [GradientLayer],
    hasBgImage: Bool = false,
    bgImageAvgColor: UInt32 = 0,
    bgImageOpacity: Int = defaultBgImageOpacity
  ) -> UInt32 {
    var c = baseTray | 0xFF000000
    for g in normalizedLayers(layers) where g.isActive && g.opacity > 0 {
      let avg: UInt32
      if g.color2 != 0 {
        avg = KeyboardColors.mix(KeyboardColors.mix(g.color0, g.color1, 0.5), g.color2, 0.33)
      } else {
        avg = KeyboardColors.mix(g.color0, g.color1, 0.5)
      }
      let fadeFactor: Float = g.fadeEdge ? (g.type == .radial ? 0.35 : 0.50) : 1.0
      let w = (Float(g.opacity) / 100.0) * fadeFactor
      c = KeyboardColors.mix(c, avg, w)
    }
    if hasBgImage && bgImageAvgColor != 0 && bgImageOpacity > 0 {
      c = KeyboardColors.mix(c, bgImageAvgColor, Float(bgImageOpacity) / 100.0)
    }
    return c
  }
}
