import CoreGraphics
import UIKit

/// CoreGraphics renderer for keyboard tray backgrounds: solid tray color, up to
/// `BackgroundSpec.maxGradientLayers` (3) stacked linear or radial gradients (2-stop, 3-stop, or
/// edge-faded with configurable direction/anchor and opacity), and an optional background image.
/// Mirrors Android `v1.65.13` `BackgroundRenderer.java`.
enum BackgroundRenderer {
  private static let colorSpace = CGColorSpaceCreateDeviceRGB()

  /// Reusable per-view `CGGradient` cache so steady-state frames avoid rebuilding gradients.
  final class Cache {
    private var savedLayers: [GradientLayer] = BackgroundSpec.emptyLayers()
    private var gradients: [CGGradient?] = [nil, nil, nil]
    private var valid = false

    func invalidate() {
      valid = false
      gradients = [nil, nil, nil]
      savedLayers = BackgroundSpec.emptyLayers()
    }

    fileprivate func gradients(for layers: [GradientLayer]) -> [CGGradient?] {
      let norm = BackgroundSpec.normalizedLayers(layers)
      if valid && BackgroundSpec.sameLayers(savedLayers, norm) {
        return gradients
      }
      savedLayers = norm
      valid = true
      var built: [CGGradient?] = []
      built.reserveCapacity(BackgroundSpec.maxGradientLayers)
      for layer in norm {
        built.append(BackgroundRenderer.makeGradient(for: layer))
      }
      gradients = built
      return built
    }
  }

  /// Estimates the effective visual background `UIColor` after blending the base tray color with
  /// any active gradient layers (and optional background image) for label contrast checks.
  static func effectiveBackgroundColor(
    settings: KeyboardSettings,
    dark: Bool,
    palette: KeyboardSettings.UIPalette
  ) -> UIColor {
    let avg = settings.estimateBackgroundColor(dark: dark, baseTray: palette.raw.tray)
    return KeyboardSettings.uiColor(avg)
  }

  /// Estimates the effective visual background `UIColor` from a raw `KeyboardPalette`.
  static func effectiveBackgroundColor(
    settings: KeyboardSettings,
    dark: Bool,
    palette: KeyboardPalette
  ) -> UIColor {
    let avg = settings.estimateBackgroundColor(dark: dark, baseTray: palette.tray)
    return KeyboardSettings.uiColor(avg)
  }

  /// Draws base tray fill, up to 3 stacked gradient layers, and an optional background image
  /// inside `rect`.
  static func drawBackground(
    in ctx: CGContext,
    rect: CGRect,
    baseColor: UIColor,
    layers: [GradientLayer],
    image: UIImage? = nil,
    imageOpacity: Int = BackgroundSpec.defaultBgImageOpacity,
    imageScale: BackgroundImageScale = .crop,
    cache: Cache? = nil
  ) {
    guard rect.width > 0.5 && rect.height > 0.5 else { return }

    ctx.saveGState()
    ctx.clip(to: rect)
    ctx.setFillColor(baseColor.cgColor)
    ctx.fill(rect)

    let norm = BackgroundSpec.normalizedLayers(layers)
    let grads = cache?.gradients(for: norm) ?? norm.map { makeGradient(for: $0) }
    for i in 0..<min(norm.count, grads.count) {
      guard let grad = grads[i] else { continue }
      drawLayer(norm[i], gradient: grad, in: ctx, rect: rect)
    }

    if let image, imageOpacity > 0 {
      drawImage(image, opacity: imageOpacity, scaleMode: imageScale, in: ctx, rect: rect)
    }
    ctx.restoreGState()
  }

  /// Convenience overload reading gradient layers directly from `settings` and `palette`.
  static func drawBackground(
    in ctx: CGContext,
    rect: CGRect,
    settings: KeyboardSettings,
    dark: Bool,
    palette: KeyboardSettings.UIPalette,
    image: UIImage? = nil,
    cache: Cache? = nil
  ) {
    let scale = BackgroundImageScale(rawValue: settings.fields.bgImageScale) ?? .crop
    drawBackground(
      in: ctx,
      rect: rect,
      baseColor: palette.tray,
      layers: settings.gradientLayers(dark: dark),
      image: image,
      imageOpacity: settings.fields.bgImageOpacity,
      imageScale: scale,
      cache: cache
    )
  }

  /// Draws a rounded preview chip showing `baseColor` plus stacked `layers` (used by Settings
  /// theme swatches and gradient preset chips).
  static func drawGradientRoundRect(
    in ctx: CGContext,
    rect: CGRect,
    cornerRadius: CGFloat,
    baseColor: UIColor,
    layers: [GradientLayer]
  ) {
    guard rect.width > 0.5 && rect.height > 0.5 else { return }

    ctx.saveGState()
    let clipPath = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius).cgPath
    ctx.addPath(clipPath)
    ctx.clip()

    ctx.setFillColor(baseColor.cgColor)
    ctx.fill(rect)

    for layer in BackgroundSpec.normalizedLayers(layers) {
      if let grad = makeGradient(for: layer) {
        drawLayer(layer, gradient: grad, in: ctx, rect: rect)
      }
    }
    ctx.restoreGState()
  }

  // MARK: - Gradient & Image Primitives

  private static func makeGradient(for layer: GradientLayer) -> CGGradient? {
    let stops = layer.resolvedStops()
    guard stops.count >= 2 else { return nil }
    var colors: [CGColor] = []
    var locations: [CGFloat] = []
    colors.reserveCapacity(stops.count)
    locations.reserveCapacity(stops.count)
    for stop in stops {
      let a = CGFloat((stop.argb >> 24) & 0xFF) / 255.0
      let r = CGFloat((stop.argb >> 16) & 0xFF) / 255.0
      let g = CGFloat((stop.argb >> 8) & 0xFF) / 255.0
      let b = CGFloat(stop.argb & 0xFF) / 255.0
      let comps: [CGFloat] = [r, g, b, a]
      if let cg = CGColor(colorSpace: colorSpace, components: comps) {
        colors.append(cg)
        locations.append(CGFloat(stop.location))
      }
    }
    guard colors.count >= 2 else { return nil }
    return CGGradient(
      colorsSpace: colorSpace,
      colors: colors as CFArray,
      locations: locations
    )
  }

  private static func drawLayer(
    _ layer: GradientLayer,
    gradient: CGGradient,
    in ctx: CGContext,
    rect: CGRect
  ) {
    if layer.type == .linear {
      let d = max(0, min(ShadowDirection.count - 1, layer.dir))
      let cx = rect.midX
      let cy = rect.midY
      let dx = CGFloat(ShadowDirection.dx[d]) * rect.width * 0.5
      let dy = CGFloat(ShadowDirection.dy[d]) * rect.height * 0.5
      ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: cx - dx, y: cy - dy),
        end: CGPoint(x: cx + dx, y: cy + dy),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
      )
      return
    }
    if layer.type == .radial {
      let d = max(0, min(GradientLayer.dirCount - 1, layer.dir))
      let px = rect.minX + rect.width * CGFloat(GradientLayer.anchorX[d])
      let py = rect.minY + rect.height * CGFloat(GradientLayer.anchorY[d])
      let diag = hypot(rect.width, rect.height)
      let rad = max(1, d == GradientLayer.dirCenter ? diag * 0.55 : diag * 0.88)
      let center = CGPoint(x: px, y: py)
      ctx.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: rad,
        options: [.drawsAfterEndLocation]
      )
    }
  }

  private static func drawImage(
    _ image: UIImage,
    opacity: Int,
    scaleMode: BackgroundImageScale,
    in ctx: CGContext,
    rect: CGRect
  ) {
    let iw = image.size.width
    let ih = image.size.height
    guard iw > 0 && ih > 0 else { return }
    let alpha = max(0, min(1, CGFloat(opacity) / 100.0))
    guard alpha > 0 else { return }

    UIGraphicsPushContext(ctx)
    defer { UIGraphicsPopContext() }

    switch scaleMode {
    case .stretch:
      image.draw(in: rect, blendMode: .normal, alpha: alpha)
    case .tile:
      let targetMax = max(48, min(rect.width, rect.height) * 0.62)
      let maxSide = max(iw, ih)
      let scale = maxSide > targetMax ? (targetMax / maxSide) : 1
      let tw = max(1, iw * scale)
      let th = max(1, ih * scale)
      var y = rect.minY
      while y < rect.maxY {
        var x = rect.minX
        while x < rect.maxX {
          image.draw(
            in: CGRect(x: x, y: y, width: tw, height: th),
            blendMode: .normal,
            alpha: alpha
          )
          x += tw
        }
        y += th
      }
    case .crop:
      let viewAspect = rect.width / rect.height
      let imgAspect = iw / ih
      let drawRect: CGRect
      if imgAspect > viewAspect {
        let drawW = rect.height * imgAspect
        drawRect = CGRect(
          x: rect.minX - (drawW - rect.width) * 0.5,
          y: rect.minY,
          width: drawW,
          height: rect.height
        )
      } else {
        let drawH = rect.width / imgAspect
        drawRect = CGRect(
          x: rect.minX,
          y: rect.minY - (drawH - rect.height) * 0.5,
          width: rect.width,
          height: drawH
        )
      }
      image.draw(in: drawRect, blendMode: .normal, alpha: alpha)
    }
  }
}
