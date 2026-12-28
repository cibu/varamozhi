import Foundation

/// Tracks a single active composing word in raw Manglish so Backspace steps cleanly across prior
/// transliteration rules (chillus, joiners, shortcodes, related emoji cycles, and repositioned-
/// caret context), mirroring Android `v1.65.13` `MozhiSession.java` over `VaramozhiCoreEngine`.
final class MozhiSession {
  let engine: VaramozhiCoreEngine
  private(set) var raw: String = ""
  private(set) var contextPrefix: String = ""
  private(set) var output: String = ""
  var malayalamMode: Bool = true

  init(engine: VaramozhiCoreEngine = .shared) {
    self.engine = engine
  }

  var isComposing: Bool {
    !raw.isEmpty
  }

  @discardableResult
  func append(_ text: String) -> String {
    raw.append(text)
    output = contextPrefix.isEmpty
      ? engine.transliterateWord(raw)
      : engine.transliterateFromContext(contextPrefix, raw: raw)
    return output
  }

  /// Starts a composing session anchored on `prefix` (already-committed Malayalam text immediately
  /// before a repositioned caret) and appends `text`.
  @discardableResult
  func startWithContext(_ prefix: String?, text: String) -> String {
    raw = text
    contextPrefix = prefix ?? ""
    output = engine.transliterateFromContext(contextPrefix, raw: raw)
    return output
  }

  /// Removes the trailing Unicode scalar from the raw buffer, returning true if consumed.
  @discardableResult
  func backspace() -> Bool {
    guard !raw.unicodeScalars.isEmpty else {
      return false
    }
    raw.unicodeScalars.removeLast()
    if raw.isEmpty {
      output = contextPrefix
    } else {
      output = contextPrefix.isEmpty
        ? engine.transliterateWord(raw)
        : engine.transliterateFromContext(contextPrefix, raw: raw)
    }
    return true
  }

  /// Returns the transliterated text and resets the composing buffer.
  @discardableResult
  func commit() -> String {
    let result = output
    reset()
    return result
  }

  /// Returns the raw unmodified Latin buffer (prefixed by any context) and resets composing state.
  @discardableResult
  func commitRaw() -> String {
    let result = contextPrefix + raw
    reset()
    return result
  }

  func reset() {
    raw = ""
    contextPrefix = ""
    output = ""
  }

  /// Returns related emoji suggestions for the active composing output, anchoring on the emoji
  /// before any trailing related-cycle trigger characters (such as `?`) so tapping another
  /// variant swaps cleanly instead of chaining off the replacement.
  func getRelatedEmojis() -> [String] {
    guard !raw.isEmpty else { return [] }
    let baseRaw = findRelatedBaseRaw()
    let baseOut = baseRaw.utf8.count == raw.utf8.count ? output : engine.transliterateWord(baseRaw)
    return engine.relatedEmojis(forOutput: baseOut)
  }

  /// Selects a 1-based related emoji variant relative to the base emoji in the raw buffer.
  @discardableResult
  func selectRelated(_ oneBasedIndex: Int) -> String {
    let relKey = engine.relatedKey
    guard !raw.isEmpty, relKey.count == 1, oneBasedIndex >= 1 else {
      return output
    }
    raw = findRelatedBaseRaw() + String(repeating: relKey, count: oneBasedIndex)
    output = contextPrefix.isEmpty
      ? engine.transliterateWord(raw)
      : engine.transliterateFromContext(contextPrefix, raw: raw)
    return output
  }

  private func findRelatedBaseRaw() -> String {
    let relKey = engine.relatedKey
    guard relKey.count == 1, let keyScalar = relKey.unicodeScalars.first else {
      return raw
    }
    let scalars = Array(raw.unicodeScalars)
    var end = scalars.count
    while end > 0 && scalars[end - 1] == keyScalar {
      end -= 1
    }
    let trailingCount = scalars.count - end
    if trailingCount > 0 && end > 0 {
      let baseRaw = String(String.UnicodeScalarView(scalars[0..<end]))
      let baseOut = engine.transliterateWord(baseRaw)
      if engine.relatedEmojis(forOutput: baseOut).count >= trailingCount {
        return baseRaw
      }
    }
    return raw
  }

  /// Extracts up to 8 trailing Malayalam code points (plus ZWJ/ZWNJ) immediately before the caret.
  static func extractTrailingMalayalamContext(_ before: String?) -> String {
    guard let before, !before.isEmpty else { return "" }
    let scalars = Array(before.unicodeScalars)
    let end = scalars.count
    var start = end
    while start > 0 && (end - start) < 8 {
      let v = scalars[start - 1].value
      let isMl = (v >= 0x0D00 && v <= 0x0D7F) || v == 0x200C || v == 0x200D
      if !isMl { break }
      start -= 1
    }
    if start == end { return "" }
    return String(String.UnicodeScalarView(scalars[start..<end]))
  }

  /// Exact Unicode 17.0 Malayalam combining signs (excluding non-combining ൎ, ൏, ൔ, ൕ, ൖ).
  static func isMalayalamCombiningSign(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    return (v >= 0x0D00 && v <= 0x0D03)
      || v == 0x0D3B
      || v == 0x0D3C
      || (v >= 0x0D3E && v <= 0x0D4D)
      || v == 0x0D57
      || v == 0x0D62
      || v == 0x0D63
  }

  /// Checks whether typing `text` immediately after `ctx` modifies or attaches a combining mark to `ctx`.
  static func interactsWithContext(engine: VaramozhiCoreEngine, ctx: String, text: String) -> Bool {
    guard !ctx.isEmpty, !text.isEmpty else { return false }
    let candidate = engine.transliterateFromContext(ctx, raw: text)
    if !candidate.hasPrefix(ctx) {
      return true
    }
    let ctxScalars = ctx.unicodeScalars.count
    let candScalars = Array(candidate.unicodeScalars)
    if candScalars.count > ctxScalars && isMalayalamCombiningSign(candScalars[ctxScalars]) {
      return true
    }
    return false
  }
}
