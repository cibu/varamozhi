import Foundation

/// Color palette grid, mixing and contrast ink calculation. Plain Foundation arithmetic mirroring
/// Android's `KeyboardSettings.java` so both phones offer the exact same 90 colors and ink pairs.
enum KeyboardColors {
  static let inkDark: UInt32 = 0xFF16213A
  static let inkLight: UInt32 = 0xFFF7F4EE
  static let black: UInt32 = 0xFF000000
  static let white: UInt32 = 0xFFFFFFFF

  static let families = 10
  static let tones = 9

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
}
