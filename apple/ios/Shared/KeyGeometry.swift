import Foundation

/// Where the keys sit: sizes and gaps of the key rows (4 by default, or 5 with a dedicated
/// number row), worked out from the settings and the width of the keyboard. Plain `Float`
/// arithmetic with no UIKit classes, mirroring Android `v1.65.13` `KeyGeometry.java` so both
/// phones share the exact same `geometry_golden.tsv` numbers.
struct KeyGeometry: Equatable {
  /// How the side of the basic square key follows from the width of the keyboard.
  struct Profile: Equatable {
    /// Gaps taken off the usable width before dividing it into ten columns.
    let gapsAcross: Int
    /// The column width is multiplied by this, then kept between the two bounds.
    let scale: Float
    let minSquareDp: Float
    let maxSquareDp: Float
    /// How much taller than the square a rectangular key is.
    let rectFactor: Float
    /// Whether the square and the rectangle are rounded down to whole units.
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
  static let capCount = 4

  static let keyHeightAuto = 0
  static let keyHeightMin = 24
  static let keyHeightMax = 120
  static let gapAuto = -1
  static let rowGapMax = 40
  static let bottomGapMax = 96
  /// Maximum fraction of screen height the keyboard may occupy when sized up.
  static let maxScreenHeightFraction: Float = 0.50

  static let sidePadDp: Float = 3
  static let gapXDp: Float = 3
  /// Rectangular keys leave more space beside each other, as Gboard's do, so they read slim.
  static let rectGapXDp: Float = 6
  static let minTopPadDp: Float = 3
  static let autoRowGapDp: Float = 6
  static let autoRectRowGapDp: Float = 8
  static let autoBottomGapDp: Float = 3
  /// Cap on automatic rectangular key height (landscape/tablets) so defaults stay proportional.
  static let autoRectMaxDp: Float = 60
  /// Maximum automatic height-to-width ratio for a rectangular key on very narrow screens.
  static let rectAutoMaxAspect: Float = 1.72
  static let rows = 4

  /// Number of key rows (4 by default, or 5 when the dedicated number row is enabled).
  var rows: Int = KeyGeometry.rows
  /// Padding at the left and right edges.
  var sidePad: Float = 0
  /// Clear space between two neighbouring caps of a row.
  var gapX: Float = 0
  /// Width of one letter key's slot, a tenth of the usable width.
  var slotW: Float = 0
  /// Widest a letter keycap can be: the slot less the gap.
  var capMaxW: Float = 0
  /// Side of the basic square key for this width, before any setting.
  var square: Float = 0
  /// Side of the square that text and icon sizes follow: `square`, less for small caps.
  var glyphBasis: Float = 0
  /// Height of a keycap and of a key row.
  var capH: Float = 0
  /// Clear space between the caps of two rows.
  var rowGap: Float = 0
  /// Clear space above the first row.
  var topPad: Float = 0
  /// Clear space under the last row, not counting the system navigation / home indicator inset.
  var bottomGap: Float = 0
  /// Optional ceiling on `height` (e.g. 50% of screen height minus bottom inset), or 0.
  var maxHeightPx: Float = 0

  /// Fills in every field for `rowCount` rows (4 by default, 5 with a number row). Circular and
  /// square keycaps keep their horizontal width bounded by `capMaxW`, while `capH` can grow
  /// taller (rendering circular keys as vertical ellipses) up to `maxHeightPx` when positive.
  ///
  /// `keyHeightDp` is `0` and the two gaps are negative when automatic.
  mutating func compute(
    profile: Profile,
    keycap: Int,
    keyHeightDp: Int,
    rowGapDp: Int,
    bottomGapDp: Int,
    rowCount: Int = KeyGeometry.rows,
    widthPx: Float,
    density: Float,
    maxHeightPx: Float = 0
  ) {
    self.rows = max(1, rowCount)
    self.maxHeightPx = max(0, maxHeightPx)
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

    let autoCap = Self.autoCapHeight(
      profile: profile, keycap: keycap, capMaxW: capMaxW, square: square, density: density)
    capH = keyHeightDp > 0 ? Float(keyHeightDp) * density : autoCap
    // Round caps are drawn smaller than their row was in earlier versions; the automatic gaps
    // give that room back so the keyboard keeps its height.
    let slack: Float = keycap == Self.capCircle ? max(0, square - autoCap) : 0
    let autoRowGap =
      (keycap == Self.capRect ? Self.autoRectRowGapDp : Self.autoRowGapDp) * density
    rowGap = rowGapDp >= 0 ? Float(rowGapDp) * density : autoRowGap + slack
    bottomGap =
      bottomGapDp >= 0 ? Float(bottomGapDp) * density : Self.autoBottomGapDp * density + slack / 2

    // On short landscape viewports, collapse automatic gaps before compressing key height so rows
    // stay comfortable (~37dp instead of ~30dp) without exceeding the 50% height ceiling.
    if self.maxHeightPx > 0
      && widthPx > self.maxHeightPx * 2.2
      && self.maxHeightPx < 220 * density
    {
      if rowGapDp < 0 {
        rowGap = min(rowGap, 4 * density)
      }
      if bottomGapDp < 0 {
        bottomGap = min(bottomGap, 2 * density)
      }
    }

    let minTop = Self.minTopPadDp * density
    topPad = max(minTop, rowGap / 2)

    if self.maxHeightPx > 0 && height > self.maxHeightPx {
      // Scale excess height above minimum key rows proportionally so every slider stays monotonic
      // while the full keyboard never exceeds the screen-height ceiling (~50% of the screen).
      let minCap = Float(Self.keyHeightMin) * density
      let fRows = Float(self.rows)
      let baseH = minTop + fRows * minCap
      if self.maxHeightPx <= baseH {
        rowGap = 0
        bottomGap = 0
        topPad = min(minTop, self.maxHeightPx * 0.1)
        capH = max(1, (self.maxHeightPx - topPad) / fRows)
      } else {
        let exCap = max(0, capH - minCap)
        let exRow = max(0, rowGap)
        let exBot = max(0, bottomGap)
        let denom1 = fRows * exCap + Float(self.rows - 1) * exRow + exBot
        let s1: Float = denom1 > 0 ? (self.maxHeightPx - baseH) / denom1 : 0
        let s: Float
        if s1 * exRow * 0.5 <= minTop {
          s = max(0, min(1, s1))
        } else {
          let denom2 = fRows * exCap + (fRows - 0.5) * exRow + exBot
          s = denom2 > 0 ? max(0, min(1, (self.maxHeightPx - fRows * minCap) / denom2)) : 0
        }
        capH = minCap + s * exCap
        rowGap = s * exRow
        bottomGap = s * exBot
        topPad = max(minTop, rowGap / 2)
      }
    }
    glyphBasis = min(square, capH * 1.25)
  }

  /// Convenience overload taking a `numberRow` flag instead of an explicit row count.
  mutating func compute(
    profile: Profile,
    keycap: Int,
    keyHeightDp: Int,
    rowGapDp: Int,
    bottomGapDp: Int,
    numberRow: Bool,
    widthPx: Float,
    density: Float,
    maxHeightPx: Float = 0
  ) {
    compute(
      profile: profile,
      keycap: keycap,
      keyHeightDp: keyHeightDp,
      rowGapDp: rowGapDp,
      bottomGapDp: bottomGapDp,
      rowCount: numberRow ? Self.rows + 1 : Self.rows,
      widthPx: widthPx,
      density: density,
      maxHeightPx: maxHeightPx
    )
  }

  /// Convenience overload computing geometry directly from `LookConfigCodec.Fields`.
  mutating func compute(
    profile: Profile = .iphone,
    fields: LookConfigCodec.Fields,
    widthPx: Float,
    maxHeightPx: Float = 0,
    density: Float = 1
  ) {
    compute(
      profile: profile,
      keycap: fields.keycap,
      keyHeightDp: fields.keyHeightDp,
      rowGapDp: fields.rowGapDp,
      bottomGapDp: fields.bottomGapDp,
      rowCount: fields.numberRow ? Self.rows + 1 : Self.rows,
      widthPx: widthPx,
      density: density,
      maxHeightPx: maxHeightPx
    )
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
      let maxCap = Self.autoRectMaxDp * density
      let rect = min(maxCap, min(capMaxW * Self.rectAutoMaxAspect, profile.rectFactor * square))
      return profile.whole ? floorf(rect / density) * density : rect
    default:
      return square
    }
  }

  var rowPitch: Float { capH + rowGap }

  /// Top of row `r` (`0` to `rows - 1`), measured from the top of the keyboard.
  func rowTop(_ r: Int) -> Float { topPad + Float(r) * rowPitch }

  /// Height of the keyboard without the system navigation bar / bottom inset.
  var height: Float {
    topPad + Float(rows) * capH + Float(rows - 1) * rowGap + bottomGap
  }

  /// The largest key height, in dp/pt, that fits within the screen's height ceiling (~50% screen).
  func maxKeyHeightDp(keycap: Int = KeyGeometry.capRect, density: Float) -> Int {
    _ = keycap
    if maxHeightPx > 0 {
      let screenMax = Int(
        floorf((maxHeightPx - Self.minTopPadDp * density) / (Float(rows) * density)))
      return max(Self.keyHeightMin, min(Self.keyHeightMax, screenMax))
    }
    return Self.keyHeightMax
  }

  /// The largest row gap, in dp/pt, that fits within the screen's height ceiling.
  func maxRowGapDp(density: Float) -> Int {
    if maxHeightPx > 0 {
      let screenMax = Int(
        floorf(
          (maxHeightPx - Float(rows) * Float(Self.keyHeightMin) * density)
            / ((Float(rows) - 0.5) * density)))
      return max(0, min(Self.rowGapMax, screenMax))
    }
    return Self.rowGapMax
  }

  /// The largest bottom space, in dp/pt, that fits within the screen's height ceiling.
  func maxBottomGapDp(density: Float) -> Int {
    if maxHeightPx > 0 {
      let screenMax = Int(
        floorf(
          (maxHeightPx - Self.minTopPadDp * density
            - Float(rows) * Float(Self.keyHeightMin) * density) / density))
      return max(0, min(Self.bottomGapMax, screenMax))
    }
    return Self.bottomGapMax
  }
}
