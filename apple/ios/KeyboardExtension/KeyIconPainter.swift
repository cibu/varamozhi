import CoreGraphics
import UIKit

/// Stateless CoreGraphics vector icon painter for keyboard keys, Suggest-bar cues, picker
/// controls, and inline settings icons. Mirrors Android `v1.65.13` `KeyIconPainter.java` (plus
/// Suggest-bar expand chevron and settings reset arrow) with point-accurate UIKit top-left-origin
/// geometry and zero persistent state.
enum KeyIconPainter {
  /// Visual shift state for `drawShift`.
  enum ShiftVisualState: Int {
    case off = 0
    case on = 1
    case capsLock = 2
  }

  /// Draws a compact space-bar (`␣`) cue centered at `center` inside the chip that Space accepts.
  static func drawSpaceCue(
    in ctx: CGContext,
    center: CGPoint,
    width: CGFloat,
    color: UIColor
  ) {
    let half = width * 0.46
    let base = center.y + width * 0.30
    let tick = width * 0.34
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(max(1.2, 1.45))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: center.x - half, y: base - tick))
    ctx.addLine(to: CGPoint(x: center.x - half, y: base))
    ctx.addLine(to: CGPoint(x: center.x + half, y: base))
    ctx.addLine(to: CGPoint(x: center.x + half, y: base - tick))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws opposing arrows (`⇄`) centered at `center` inside inline Replace / script-swap pills.
  static func drawSwapCue(
    in ctx: CGContext,
    center: CGPoint,
    width: CGFloat,
    color: UIColor
  ) {
    let half = width * 0.46
    let dy = width * 0.20
    let head = width * 0.20
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.15)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    // Top right-pointing arrow
    ctx.move(to: CGPoint(x: center.x - half, y: center.y - dy))
    ctx.addLine(to: CGPoint(x: center.x + half, y: center.y - dy))
    ctx.move(to: CGPoint(x: center.x + half - head, y: center.y - dy - head))
    ctx.addLine(to: CGPoint(x: center.x + half, y: center.y - dy))
    ctx.addLine(to: CGPoint(x: center.x + half - head, y: center.y - dy + head))
    // Bottom left-pointing arrow
    ctx.move(to: CGPoint(x: center.x + half, y: center.y + dy))
    ctx.addLine(to: CGPoint(x: center.x - half, y: center.y + dy))
    ctx.move(to: CGPoint(x: center.x - half + head, y: center.y + dy - head))
    ctx.addLine(to: CGPoint(x: center.x - half, y: center.y + dy))
    ctx.addLine(to: CGPoint(x: center.x - half + head, y: center.y + dy + head))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws a curved-left (`↶`) Undo arrow centered at `center`.
  static func drawUndoCue(
    in ctx: CGContext,
    center: CGPoint,
    size: CGFloat,
    color: UIColor
  ) {
    let r = size * 0.42
    let arcR = r * 0.52
    let h = r * 0.50
    let topY = center.y - arcR + r * 0.14
    let botY = center.y + arcR + r * 0.14
    let arcCx = center.x + r * 0.22
    let tipX = center.x - r
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.45)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tipX, y: topY))
    ctx.addLine(to: CGPoint(x: arcCx, y: topY))
    ctx.move(to: CGPoint(x: tipX + h, y: topY - h))
    ctx.addLine(to: CGPoint(x: tipX, y: topY))
    ctx.addLine(to: CGPoint(x: tipX + h, y: topY + h))
    ctx.move(to: CGPoint(x: arcCx, y: botY))
    ctx.addLine(to: CGPoint(x: center.x - r * 0.30, y: botY))
    ctx.strokePath()

    ctx.beginPath()
    // In UIKit's flipped top-left coordinate system, `clockwise: false` sweeps increasing angles
    // from -90 deg (top) through 0 deg (right) to +90 deg (bottom), matching Android drawArc.
    ctx.addArc(
      center: CGPoint(x: arcCx, y: (topY + botY) * 0.5),
      radius: arcR,
      startAngle: -.pi / 2,
      endAngle: .pi / 2,
      clockwise: false
    )
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws the Suggest-bar expand/collapse chevron (`▾`, or `▴` when `pointingUp == true`).
  static func drawExpandChevron(
    in ctx: CGContext,
    center: CGPoint,
    size: CGFloat = 4.5,
    color: UIColor,
    pointingUp: Bool = false
  ) {
    let sign: CGFloat = pointingUp ? -1 : 1
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.65)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: center.x - size, y: center.y - sign * size * 0.42))
    ctx.addLine(to: CGPoint(x: center.x, y: center.y + sign * size * 0.58))
    ctx.addLine(to: CGPoint(x: center.x + size, y: center.y - sign * size * 0.42))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws a left back arrow (`←`) centered inside `box`.
  static func drawBackArrow(
    in ctx: CGContext,
    box: CGRect,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let s = min(min(box.width * 0.30, box.height * 0.32), 7.5)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx + s * 0.85, y: cy))
    ctx.addLine(to: CGPoint(x: cx - s * 0.75, y: cy))
    ctx.move(to: CGPoint(x: cx - s * 0.10, y: cy - s * 0.65))
    ctx.addLine(to: CGPoint(x: cx - s * 0.80, y: cy))
    ctx.addLine(to: CGPoint(x: cx - s * 0.10, y: cy + s * 0.65))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws a crisp checkmark (`✓`) centered inside `box`.
  static func drawCheck(
    in ctx: CGContext,
    box: CGRect,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let s = min(min(box.width * 0.30, box.height * 0.32), 8.0)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(2.2)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - s * 0.80, y: cy + s * 0.05))
    ctx.addLine(to: CGPoint(x: cx - s * 0.18, y: cy + s * 0.65))
    ctx.addLine(to: CGPoint(x: cx + s * 0.85, y: cy - s * 0.60))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws a crisp close (`×`) centered inside `box`.
  static func drawClose(
    in ctx: CGContext,
    box: CGRect,
    glyphBasis: CGFloat,
    iconScale: CGFloat = 1.0,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let maxR = min(box.width, box.height) * 0.30
    let r = min(maxR, min(6.2, glyphBasis * 0.18) * iconScale)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.9)
    ctx.setLineCap(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - r, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx + r, y: cy + r))
    ctx.move(to: CGPoint(x: cx + r, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx - r, y: cy + r))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws the 3-column letter-tuner (Equalizer) icon centered inside `box`.
  static func drawTuneColumns(
    in ctx: CGContext,
    box: CGRect,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let s = min(min(box.width * 0.36, box.height * 0.38), 9.0)
    let colW = max(3.2, s * 0.44)
    let gap = max(1.8, s * 0.24)
    let totalW = colW * 3 + gap * 2
    let colH = s * 1.45
    let left0 = cx - totalW * 0.5
    let top0 = cy - colH * 0.5
    let radius: CGFloat = 1.2
    let soft = color.withAlphaComponent(0.27)
    let activeCell = [0, 1, 2]
    let cellH = colH / 3

    ctx.saveGState()
    for i in 0..<3 {
      let l = left0 + CGFloat(i) * (colW + gap)
      let track = CGRect(x: l, y: top0, width: colW, height: colH)
      ctx.setFillColor(soft.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: track, cornerRadius: radius).cgPath)
      ctx.fillPath()

      let activeRect = CGRect(
        x: l,
        y: top0 + CGFloat(activeCell[i]) * cellH,
        width: colW,
        height: cellH
      )
      ctx.setFillColor(color.cgColor)
      ctx.addPath(UIBezierPath(roundedRect: activeRect, cornerRadius: radius).cgPath)
      ctx.fillPath()
    }
    ctx.restoreGState()
  }

  /// Draws the `+` (join mode) or `␣` (new-word mode) toggle icon centered inside `box`.
  static func drawJoinToggle(
    in ctx: CGContext,
    box: CGRect,
    glyphBasis: CGFloat,
    iconScale: CGFloat = 1.0,
    color: UIColor,
    toJoin: Bool
  ) {
    let cx = box.midX
    let cy = box.midY
    let maxS = min(box.width * 0.34, box.height * 0.38)
    let s = min(maxS, min(8.5, glyphBasis * 0.24) * iconScale)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(toJoin ? 2.1 : 2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    if toJoin {
      let arm = s * 0.72
      ctx.move(to: CGPoint(x: cx - arm, y: cy))
      ctx.addLine(to: CGPoint(x: cx + arm, y: cy))
      ctx.move(to: CGPoint(x: cx, y: cy - arm))
      ctx.addLine(to: CGPoint(x: cx, y: cy + arm))
    } else {
      ctx.move(to: CGPoint(x: cx - s, y: cy - s * 0.25))
      ctx.addLine(to: CGPoint(x: cx - s, y: cy + s * 0.35))
      ctx.addLine(to: CGPoint(x: cx + s, y: cy + s * 0.35))
      ctx.addLine(to: CGPoint(x: cx + s, y: cy - s * 0.25))
    }
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws the Shift key arrow (stroked when off, filled when shifted, plus underline for Caps Lock).
  static func drawShift(
    in ctx: CGContext,
    box: CGRect,
    glyphBasis: CGFloat,
    iconScale: CGFloat = 1.0,
    state: ShiftVisualState,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let maxS = min(box.width, box.height) * 0.34
    let s = min(maxS, min(7.8, glyphBasis * 0.22) * iconScale)

    ctx.saveGState()
    ctx.setLineWidth(1.7)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx, y: cy - s))
    ctx.addLine(to: CGPoint(x: cx + s, y: cy + 0.5))
    ctx.addLine(to: CGPoint(x: cx + s * 0.44, y: cy + 0.5))
    ctx.addLine(to: CGPoint(x: cx + s * 0.44, y: cy + s * 0.72))
    ctx.addLine(to: CGPoint(x: cx - s * 0.44, y: cy + s * 0.72))
    ctx.addLine(to: CGPoint(x: cx - s * 0.44, y: cy + 0.5))
    ctx.addLine(to: CGPoint(x: cx - s, y: cy + 0.5))
    ctx.closePath()

    if state == .off {
      ctx.setStrokeColor(color.cgColor)
      ctx.strokePath()
    } else {
      ctx.setFillColor(color.cgColor)
      ctx.fillPath()
    }

    if state == .capsLock {
      ctx.setStrokeColor(color.cgColor)
      ctx.beginPath()
      ctx.move(to: CGPoint(x: cx - s * 0.6, y: cy + s * 1.08))
      ctx.addLine(to: CGPoint(x: cx + s * 0.6, y: cy + s * 1.08))
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  /// Draws the Backspace pentagon + inner `×` centered inside `box`.
  static func drawBackspace(
    in ctx: CGContext,
    box: CGRect,
    glyphBasis: CGFloat,
    iconScale: CGFloat = 1.0,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let maxW = min(box.width * 0.36, box.height * 0.48)
    let w = min(maxW, min(9.8, glyphBasis * 0.27) * iconScale)
    let h = w * 0.65

    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.7)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - w, y: cy))
    ctx.addLine(to: CGPoint(x: cx - w * 0.42, y: cy - h))
    ctx.addLine(to: CGPoint(x: cx + w, y: cy - h))
    ctx.addLine(to: CGPoint(x: cx + w, y: cy + h))
    ctx.addLine(to: CGPoint(x: cx - w * 0.42, y: cy + h))
    ctx.closePath()
    ctx.strokePath()

    let xOff = cx + w * 0.2
    let xr = h * 0.44
    ctx.beginPath()
    ctx.move(to: CGPoint(x: xOff - xr, y: cy - xr))
    ctx.addLine(to: CGPoint(x: xOff + xr, y: cy + xr))
    ctx.move(to: CGPoint(x: xOff + xr, y: cy - xr))
    ctx.addLine(to: CGPoint(x: xOff - xr, y: cy + xr))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws the Globe (next keyboard) icon centered inside `box`.
  static func drawGlobe(
    in ctx: CGContext,
    box: CGRect,
    glyphBasis: CGFloat,
    iconScale: CGFloat = 1.0,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let maxR = min(box.width, box.height) * 0.36
    let r = min(maxR, min(8.0, glyphBasis * 0.22) * iconScale)

    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.5)
    ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    ctx.strokeEllipse(in: CGRect(x: cx - r * 0.46, y: cy - r, width: r * 0.92, height: r * 2))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - r, y: cy))
    ctx.addLine(to: CGPoint(x: cx + r, y: cy))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws the Return (`↵`) icon centered inside `box`.
  static func drawReturn(
    in ctx: CGContext,
    box: CGRect,
    glyphBasis: CGFloat,
    iconScale: CGFloat = 1.0,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let maxS = min(box.width, box.height) * 0.32
    let s = min(maxS, min(7.0, glyphBasis * 0.20) * iconScale)

    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.9)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx + s, y: cy - s * 0.6))
    ctx.addLine(to: CGPoint(x: cx + s, y: cy + s * 0.2))
    ctx.addLine(to: CGPoint(x: cx - s * 0.9, y: cy + s * 0.2))
    ctx.move(to: CGPoint(x: cx - s * 0.35, y: cy - s * 0.35))
    ctx.addLine(to: CGPoint(x: cx - s * 0.92, y: cy + s * 0.2))
    ctx.addLine(to: CGPoint(x: cx - s * 0.35, y: cy + s * 0.75))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws a compact upward arrow (`↑`) centered at `center`.
  static func drawUpArrow(
    in ctx: CGContext,
    center: CGPoint,
    size s: CGFloat,
    color: UIColor
  ) {
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.45)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: center.x, y: center.y + s))
    ctx.addLine(to: CGPoint(x: center.x, y: center.y - s))
    ctx.move(to: CGPoint(x: center.x - s * 0.72, y: center.y - s * 0.22))
    ctx.addLine(to: CGPoint(x: center.x, y: center.y - s))
    ctx.addLine(to: CGPoint(x: center.x + s * 0.72, y: center.y - s * 0.22))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws the clockwise circular reset arrow (matching Android `SettingsPanel.drawResetIcon`)
  /// centered at `center`, optionally drawing a pressed circular highlight behind it.
  static func drawResetArrow(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat = 7.5,
    color: UIColor,
    pressedFill: UIColor? = nil
  ) {
    ctx.saveGState()
    if let pressedFill {
      let bgR = radius * 2.0
      ctx.setFillColor(pressedFill.cgColor)
      ctx.fillEllipse(
        in: CGRect(x: center.x - bgR, y: center.y - bgR, width: bgR * 2, height: bgR * 2)
      )
    }

    // Arc runs clockwise visually (increasing angle in UIKit top-left coordinates) from 28 deg
    // around through 180 deg to 308 deg (-52 deg), ending with a filled arrowhead.
    let startRad = 28.0 * CGFloat.pi / 180.0
    let endDeg: CGFloat = -52.0
    let endRad = (360.0 + endDeg) * CGFloat.pi / 180.0
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.9)
    ctx.setLineCap(.round)
    ctx.beginPath()
    ctx.addArc(
      center: center,
      radius: radius,
      startAngle: startRad,
      endAngle: endRad,
      clockwise: false
    )
    ctx.strokePath()

    let a = endDeg * CGFloat.pi / 180.0
    let cosA = cos(a)
    let sinA = sin(a)
    let tx = center.x + radius * cosA
    let ty = center.y + radius * sinA
    // Tangent in the direction of increasing angle (clockwise on screen).
    let alongX = -sinA
    let alongY = cosA
    let scale = radius / 7.5
    let h = 4.8 * scale
    let w = 3.6 * scale
    ctx.setFillColor(color.cgColor)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tx + alongX * h, y: ty + alongY * h))
    ctx.addLine(to: CGPoint(x: tx + cosA * w, y: ty + sinA * w))
    ctx.addLine(to: CGPoint(x: tx - cosA * w, y: ty - sinA * w))
    ctx.closePath()
    ctx.fillPath()
    ctx.restoreGState()
  }

  /// Draws a crisp pencil outline centered inside `box` (handwriting button / cue).
  static func drawPencil(
    in ctx: CGContext,
    box: CGRect,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let s = min(6.5, min(box.width, box.height) * 0.24)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx + s * 0.35, y: cy - s))
    ctx.addLine(to: CGPoint(x: cx + s, y: cy - s * 0.35))
    ctx.addLine(to: CGPoint(x: cx - s * 0.35, y: cy + s))
    ctx.addLine(to: CGPoint(x: cx - s, y: cy + s))
    ctx.addLine(to: CGPoint(x: cx - s, y: cy + s * 0.35))
    ctx.closePath()
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// Draws a 2x2 rounded-dot grid centered inside `box` (glide mode icon).
  static func drawGlideGrid(
    in ctx: CGContext,
    box: CGRect,
    color: UIColor
  ) {
    let cx = box.midX
    let cy = box.midY
    let d: CGFloat = 2.3
    let gap: CGFloat = 3.4
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    for ry in [-1, 1] {
      for rx in [-1, 1] {
        let x = cx + CGFloat(rx) * gap * 0.72
        let y = cy + CGFloat(ry) * gap * 0.72
        let dot = CGRect(x: x - d, y: y - d, width: d * 2, height: d * 2)
        ctx.addPath(UIBezierPath(roundedRect: dot, cornerRadius: 1.0).cgPath)
        ctx.fillPath()
      }
    }
    ctx.restoreGState()
  }
}
