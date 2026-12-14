import Foundation

/// Where the keys sit: sizes and gaps of the four key rows, worked out from the settings and the
/// width of the keyboard. Plain Float arithmetic with no UIKit classes, mirroring Android's
/// `KeyGeometry.java` so both phones share the same golden file.
struct KeyGeometry {
  /// How the side of the basic square key follows from the width of the keyboard.
  struct Profile {
    let gapsAcross: Int
    let scale: Float
    let minSquareDp: Float
    let maxSquareDp: Float
    let rectFactor: Float
    let whole: Bool

    static let android = Profile(
      gapsAcross: 10, scale: 1, minSquareDp: 34, maxSquareDp: 46, rectFactor: 1.44, whole: false)
    static let iphone = Profile(
      gapsAcross: 9, scale: 1.12, minSquareDp: 38, maxSquareDp: 54, rectFactor: 1.34, whole: true)
  }

  static let capCircle = 0
  static let capSquare = 1
  static let capRect = 2
  static let capNone = 3

  static let keyHeightAuto = 0
  static let keyHeightMin = 24
  static let keyHeightMax = 60
  static let gapAuto = -1
  static let rowGapMax = 20
  static let bottomGapMax = 48

  static let sidePadDp: Float = 3
  static let gapXDp: Float = 3
  /// Rectangular keys leave more space beside each other, as Gboard's do, so they read slim.
  static let rectGapXDp: Float = 6
  static let minTopPadDp: Float = 3
  static let autoRowGapDp: Float = 6
  static let autoRectRowGapDp: Float = 8
  static let autoBottomGapDp: Float = 3
  /// Maximum automatic height-to-width ratio for a rectangular key on very narrow screens.
  static let rectAutoMaxAspect: Float = 1.72
  static let rows = 4

  var sidePad: Float = 0
  var gapX: Float = 0
  var slotW: Float = 0
  var capMaxW: Float = 0
  var square: Float = 0
  var glyphBasis: Float = 0
  var capH: Float = 0
  var rowGap: Float = 0
  var topPad: Float = 0
  var bottomGap: Float = 0

  /// Fills in every field. `keyHeightDp` is 0 and the two gaps are negative when automatic.
  mutating func compute(
    profile: Profile,
    keycap: Int,
    keyHeightDp: Int,
    rowGapDp: Int,
    bottomGapDp: Int,
    widthPx: Float,
    density: Float
  ) {
    sidePad = Self.sidePadDp * density
    let baseGapX = Self.gapXDp * density
    gapX = (keycap == Self.capRect ? Self.rectGapXDp : Self.gapXDp) * density
    slotW = (widthPx - 2 * sidePad) / 10
    capMaxW = max(1, slotW - gapX)
    var column = (widthPx - 2 * sidePad - Float(profile.gapsAcross) * baseGapX) / 10 * profile.scale
    if profile.whole {
      column = floorf(column / density) * density
    }
    square = max(profile.minSquareDp * density, min(profile.maxSquareDp * density, column))
    let fitted = keycap == Self.capCircle || keycap == Self.capSquare

    let autoCap = Self.autoCapHeight(
      profile: profile, keycap: keycap, capMaxW: capMaxW, square: square, density: density)
    if keyHeightDp > 0 {
      capH = Float(keyHeightDp) * density
      if fitted {
        // A circle or a square cannot be wider than its key.
        capH = min(capH, capMaxW)
      }
    } else {
      capH = autoCap
    }
    let slack: Float = keycap == Self.capCircle ? max(0, square - autoCap) : 0
    let autoRowGap =
      (keycap == Self.capRect ? Self.autoRectRowGapDp : Self.autoRowGapDp) * density
    rowGap = rowGapDp >= 0 ? Float(rowGapDp) * density : autoRowGap + slack
    bottomGap =
      bottomGapDp >= 0 ? Float(bottomGapDp) * density : Self.autoBottomGapDp * density + slack / 2
    topPad = max(Self.minTopPadDp * density, rowGap / 2)
    glyphBasis = min(square, capH * 1.25)
  }

  private static func autoCapHeight(
    profile: Profile, keycap: Int, capMaxW: Float, square: Float, density: Float
  ) -> Float {
    switch keycap {
    case capCircle:
      return 0.88 * min(capMaxW, square)
    case capSquare:
      return min(capMaxW, square)
    case capRect:
      let maxCap = Float(Self.keyHeightMax) * density
      let rect = min(maxCap, min(capMaxW * Self.rectAutoMaxAspect, profile.rectFactor * square))
      return profile.whole ? floorf(rect / density) * density : rect
    default:
      return square
    }
  }

  var rowPitch: Float { capH + rowGap }

  func rowTop(_ r: Int) -> Float { topPad + Float(r) * rowPitch }

  var height: Float { topPad + Float(Self.rows) * capH + Float(Self.rows - 1) * rowGap + bottomGap }

  /// The largest key height, in points/dp, that makes a difference for this keycap shape and width.
  func maxKeyHeightDp(keycap: Int, density: Float) -> Int {
    if keycap == Self.capCircle || keycap == Self.capSquare {
      let fit = Int(floorf(capMaxW / density))
      return max(Self.keyHeightMin, min(Self.keyHeightMax, fit))
    }
    return Self.keyHeightMax
  }
}
