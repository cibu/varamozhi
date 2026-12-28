import Foundation

/// High-level semantic category of the currently focused iOS input field, derived purely from
/// `UITextInputTraits` raw values without importing UIKit.
enum FieldKind: String, Equatable, CaseIterable {
  case password
  case email
  case url
  case numeric
  case ascii
  case search
  case chat
  case prose
}

/// Pure-Swift mirror of Apple `UIReturnKeyType` raw integer values (verified against iOS SDK
/// `UITextInputTraits.h`), avoiding any UIKit import in `Shared/`.
enum ReturnAction: Int, Equatable, CaseIterable {
  case `default` = 0
  case go = 1
  case google = 2
  case join = 3
  case next = 4
  case route = 5
  case search = 6
  case send = 7
  case yahoo = 8
  case done = 9
  case emergencyCall = 10
  case `continue` = 11

  init(rawReturnKeyType: Int) {
    self = ReturnAction(rawValue: rawReturnKeyType) ?? .default
  }
}

/// Classification result for an iOS text field, unifying Android `FieldClassifier` bypass checks
/// and `AppContextPolicy.FieldPrior` bilingual/emoji priors.
struct FieldProfile: Equatable {
  static let neutral = FieldProfile(
    kind: .prose,
    bypassKind: FieldClassifier.bypassNone,
    shouldBypassTransliteration: false,
    isNumeric: false,
    allowLearning: true,
    priorLatin16: 0,
    strictSearch: false,
    isSearch: false,
    emojiMode: FieldClassifier.emojiContextual,
    returnAction: .default
  )

  let kind: FieldKind
  /// Matches `FieldClassifier.bypass{None, Generic, Email, URI}`.
  let bypassKind: Int
  /// True when the field must stay in raw Latin / numeric entry (passwords, URLs, emails, numbers).
  let shouldBypassTransliteration: Bool
  let isNumeric: Bool
  /// False in password, email, URL, numeric, and ASCII-only fields so sensitive inputs are never learned.
  let allowLearning: Bool
  /// Starting language prior in sixteenths of a nat (negative leans toward English/Latin).
  let priorLatin16: Int
  /// True for address/location/filter-like fields where unfamiliar proper names should not flip mid-word.
  let strictSearch: Bool
  let isSearch: Bool
  /// Emoji surface policy (`FieldClassifier.emoji{None, Contextual, Chat}`).
  let emojiMode: Int
  let returnAction: ReturnAction
}

/// Stateless iOS `UITextInputTraits` field classifier, bilingual field prior policy, and Malayalam
/// text boundary helpers.
///
/// Pure Foundation (zero UIKit imports) so it runs identically in keyboard extensions, host apps,
/// and unit tests. Mirrors Android `FieldClassifier.java` and the field-policy subset of
/// `AppContextPolicy.java`.
enum FieldClassifier {
  // Bypass field kinds (exact parity with Android FieldClassifier).
  static let bypassNone = 0
  static let bypassGeneric = 1
  static let bypassEmail = 2
  static let bypassURI = 3

  // Emoji Suggest-bar surface policy (exact parity with Android AppContextPolicy).
  /// No emoji chips in the Suggest bar (search, filters, browsers, utility/bypass fields).
  static let emojiNone = 0
  /// Contextual word/phrase emojis only; empty box hides the Suggest bar (notes, email, prose).
  static let emojiContextual = 1
  /// Empty-box quick-reaction emojis plus contextual emojis (chat and social composers).
  static let emojiChat = 2

  // Lean bounds and thresholds (exact parity with Android AppContextPolicy).
  static let minLean16 = -64
  static let maxLean16 = 48
  static let startLatinThreshold16 = -24
  static let commitStep16 = 12
  static let switchStep16 = 16

  // Official Apple UIKit UIKeyboardType raw values (UITextInputTraits.h).
  static let keyboardTypeDefault = 0
  static let keyboardTypeASCIICapable = 1
  static let keyboardTypeNumbersAndPunctuation = 2
  static let keyboardTypeURL = 3
  static let keyboardTypeNumberPad = 4
  static let keyboardTypePhonePad = 5
  static let keyboardTypeNamePhonePad = 6
  static let keyboardTypeEmailAddress = 7
  static let keyboardTypeDecimalPad = 8
  static let keyboardTypeTwitter = 9
  static let keyboardTypeWebSearch = 10
  static let keyboardTypeASCIICapableNumberPad = 11

  // Official Apple UIKit UITextAutocorrectionType raw values.
  static let autocorrectionDefault = 0
  static let autocorrectionNo = 1
  static let autocorrectionYes = 2

  private static let passwordContentTypes: Set<String> = [
    "password", "new-password", "current-password", "one-time-code", "username",
  ]
  private static let emailContentTypes: Set<String> = [
    "email", "email-address",
  ]
  private static let urlContentTypes: Set<String> = [
    "url",
  ]
  private static let numericContentTypes: Set<String> = [
    "tel", "telephone-number",
    "cc-number", "credit-card-number",
    "cc-csc", "cc-exp", "cc-exp-month", "cc-exp-year",
    "cellular-eid", "cellular-imei",
  ]
  private static let postalContentTypes: Set<String> = [
    "street-address", "address-line1", "address-line2",
    "address-level1", "address-level2", "postal-code",
    "country-name", "sublocality", "location",
  ]

  /// Classifies an iOS text input field from raw `UITextInputTraits` values (zero UIKit import).
  ///
  /// Callers in the keyboard extension pass:
  /// ```swift
  /// FieldClassifier.classify(
  ///   keyboardTypeRaw: (proxy.keyboardType ?? .default).rawValue,
  ///   returnKeyTypeRaw: (proxy.returnKeyType ?? .default).rawValue,
  ///   isSecureTextEntry: proxy.isSecureTextEntry ?? false,
  ///   textContentTypeRaw: proxy.textContentType?.rawValue,
  ///   autocorrectionTypeRaw: (proxy.autocorrectionType ?? .default).rawValue
  /// )
  /// ```
  static func classify(
    keyboardTypeRaw: Int = keyboardTypeDefault,
    returnKeyTypeRaw: Int = ReturnAction.default.rawValue,
    isSecureTextEntry: Bool = false,
    textContentTypeRaw: String? = nil,
    autocorrectionTypeRaw: Int = autocorrectionDefault
  ) -> FieldProfile {
    let returnAction = ReturnAction(rawReturnKeyType: returnKeyTypeRaw)
    let ct = normalizedContentType(textContentTypeRaw)

    // 1. Passwords, OTP codes, and login usernames: strictly bypass & never learn.
    if isSecureTextEntry || (ct != nil && passwordContentTypes.contains(ct!)) {
      return FieldProfile(
        kind: .password,
        bypassKind: bypassGeneric,
        shouldBypassTransliteration: true,
        isNumeric: false,
        allowLearning: false,
        priorLatin16: minLean16,
        strictSearch: false,
        isSearch: false,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    // 2. Email addresses.
    if keyboardTypeRaw == keyboardTypeEmailAddress
      || (ct != nil && emailContentTypes.contains(ct!))
    {
      return FieldProfile(
        kind: .email,
        bypassKind: bypassEmail,
        shouldBypassTransliteration: true,
        isNumeric: false,
        allowLearning: false,
        priorLatin16: minLean16,
        strictSearch: false,
        isSearch: false,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    // 3. URL / URI fields.
    if keyboardTypeRaw == keyboardTypeURL
      || (ct != nil && urlContentTypes.contains(ct!))
    {
      return FieldProfile(
        kind: .url,
        bypassKind: bypassURI,
        shouldBypassTransliteration: true,
        isNumeric: false,
        allowLearning: false,
        priorLatin16: minLean16,
        strictSearch: false,
        isSearch: false,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    // 4. Numeric, phone, decimal, and card-number fields.
    if isNumericField(keyboardTypeRaw: keyboardTypeRaw, textContentTypeRaw: textContentTypeRaw) {
      return FieldProfile(
        kind: .numeric,
        bypassKind: bypassGeneric,
        shouldBypassTransliteration: true,
        isNumeric: true,
        allowLearning: false,
        priorLatin16: minLean16,
        strictSearch: false,
        isSearch: false,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    // 5. Explicit ASCII-only fields.
    if keyboardTypeRaw == keyboardTypeASCIICapable {
      return FieldProfile(
        kind: .ascii,
        bypassKind: bypassGeneric,
        shouldBypassTransliteration: true,
        isNumeric: false,
        allowLearning: false,
        priorLatin16: minLean16,
        strictSearch: false,
        isSearch: false,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    let isExplicitChat =
      returnAction == .send || keyboardTypeRaw == keyboardTypeTwitter

    // 6. Postal address / location fields: Latin-first strict search so place names stay intact.
    if let ct, postalContentTypes.contains(ct), !isExplicitChat {
      return FieldProfile(
        kind: .search,
        bypassKind: bypassNone,
        shouldBypassTransliteration: false,
        isNumeric: false,
        allowLearning: true,
        priorLatin16: -48,
        strictSearch: true,
        isSearch: true,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    // 7. Search / Go / WebSearch / Route fields: gentle English-leaning search prior, no emojis.
    let isSearchReturn =
      returnAction == .search
      || returnAction == .go
      || returnAction == .google
      || returnAction == .yahoo
      || returnAction == .route
    if keyboardTypeRaw == keyboardTypeWebSearch || isSearchReturn {
      return FieldProfile(
        kind: .search,
        bypassKind: bypassNone,
        shouldBypassTransliteration: false,
        isNumeric: false,
        allowLearning: true,
        priorLatin16: -32,
        strictSearch: autocorrectionTypeRaw == autocorrectionNo && keyboardTypeRaw == keyboardTypeWebSearch,
        isSearch: true,
        emojiMode: emojiNone,
        returnAction: returnAction
      )
    }

    // 8. Chat & social composers: neutral bilingual start + idle quick-reaction emoji bar.
    if isExplicitChat {
      return FieldProfile(
        kind: .chat,
        bypassKind: bypassNone,
        shouldBypassTransliteration: false,
        isNumeric: false,
        allowLearning: true,
        priorLatin16: 0,
        strictSearch: false,
        isSearch: false,
        emojiMode: emojiChat,
        returnAction: returnAction
      )
    }

    // 9. Ordinary prose / notes / multi-line text.
    return FieldProfile(
      kind: .prose,
      bypassKind: bypassNone,
      shouldBypassTransliteration: false,
      isNumeric: false,
      allowLearning: true,
      priorLatin16: 0,
      strictSearch: false,
      isSearch: false,
      emojiMode: emojiContextual,
      returnAction: returnAction
    )
  }

  static func bypassFieldKind(
    keyboardTypeRaw: Int,
    isSecureTextEntry: Bool,
    textContentTypeRaw: String? = nil
  ) -> Int {
    return classify(
      keyboardTypeRaw: keyboardTypeRaw,
      returnKeyTypeRaw: ReturnAction.default.rawValue,
      isSecureTextEntry: isSecureTextEntry,
      textContentTypeRaw: textContentTypeRaw
    ).bypassKind
  }

  static func isNumericField(keyboardTypeRaw: Int, textContentTypeRaw: String? = nil) -> Bool {
    switch keyboardTypeRaw {
    case keyboardTypeNumbersAndPunctuation,
      keyboardTypeNumberPad,
      keyboardTypePhonePad,
      keyboardTypeDecimalPad,
      keyboardTypeASCIICapableNumberPad:
      return true
    default:
      if let ct = normalizedContentType(textContentTypeRaw), numericContentTypes.contains(ct) {
        return true
      }
      return false
    }
  }

  static func shouldBypassTransliteration(
    keyboardTypeRaw: Int,
    isSecureTextEntry: Bool,
    textContentTypeRaw: String? = nil
  ) -> Bool {
    return classify(
      keyboardTypeRaw: keyboardTypeRaw,
      returnKeyTypeRaw: ReturnAction.default.rawValue,
      isSecureTextEntry: isSecureTextEntry,
      textContentTypeRaw: textContentTypeRaw
    ).shouldBypassTransliteration
  }

  static func isVoiceAllowedField(
    keyboardTypeRaw: Int,
    isSecureTextEntry: Bool,
    textContentTypeRaw: String? = nil
  ) -> Bool {
    return !shouldBypassTransliteration(
      keyboardTypeRaw: keyboardTypeRaw,
      isSecureTextEntry: isSecureTextEntry,
      textContentTypeRaw: textContentTypeRaw
    )
  }

  static func effectiveLatin16(profile: FieldProfile?, learned16: Int) -> Int {
    let base = profile?.priorLatin16 ?? 0
    return clampLean(base + learned16)
  }

  static func startLatinFirst(profile: FieldProfile?, learned16: Int) -> Bool {
    return effectiveLatin16(profile: profile, learned16: learned16) <= startLatinThreshold16
  }

  static func isStrictLatinComposing(profile: FieldProfile?, learned16: Int) -> Bool {
    guard let profile else { return false }
    return profile.strictSearch && startLatinFirst(profile: profile, learned16: learned16)
  }

  static func clampLean(_ value: Int) -> Int {
    if value < minLean16 { return minLean16 }
    if value > maxLean16 { return maxLean16 }
    return value
  }

  /// Extracts up to 8 trailing Malayalam characters (excluding Malayalam digits `൦..൯`, including
  /// ZWJ/ZWNJ) immediately before the cursor. Exact parity with Android `FieldClassifier.java`.
  static func extractTrailingMalayalamContext(_ before: String?) -> String {
    guard let before, !before.isEmpty else { return "" }
    let units = Array(before.utf16)
    let end = units.count
    var start = end
    while start > 0 && (end - start) < 8 {
      let c = units[start - 1]
      let isMl =
        ((c >= 0x0D00 && c <= 0x0D7F) && (c < 0x0D66 || c > 0x0D6F))
        || c == 0x200C
        || c == 0x200D
      if !isMl {
        break
      }
      start -= 1
    }
    if start >= end {
      return ""
    }
    let slice = Array(units[start..<end])
    return String(utf16CodeUnits: slice, count: slice.count)
  }

  /// True when `s` ends with a Malayalam consonant (`ക..ഺ`) followed by virama (`്` [U+0D4D]).
  static func endsWithConsonantVirama(_ s: String) -> Bool {
    let units = Array(s.utf16)
    let len = units.count
    if len < 2 || units[len - 1] != 0x0D4D {
      return false
    }
    let prev = units[len - 2]
    return prev >= 0x0D15 && prev <= 0x0D3A
  }

  static func containsWhitespace(_ text: String) -> Bool {
    for c in text.utf16 {
      if MalayalamText.isJavaWhitespace(c) {
        return true
      }
    }
    return false
  }

  /// Returns contiguous ASCII letters immediately preceding the end of `text` (up to 24), or `""`
  /// when `text` does not end with an ASCII letter or is preceded by a digit (such as `5L`) or
  /// Malayalam letter. Mirrors Android `AppContextPolicy.trailingAsciiLatin`.
  static func trailingAsciiLatin(_ text: String?) -> String {
    guard let text, !text.isEmpty else { return "" }
    let units = Array(text.utf16)
    let end = units.count
    guard isAsciiLetter(units[end - 1]) else { return "" }
    var start = end - 1
    while start > 0 && (end - start) < 24 && isAsciiLetter(units[start - 1]) {
      start -= 1
    }
    if start > 0 {
      let prev = units[start - 1]
      if isDecimalDigit(prev) || (prev >= 0x0D00 && prev <= 0x0D7F) {
        return ""
      }
    }
    let slice = Array(units[start..<end])
    return String(utf16CodeUnits: slice, count: slice.count)
  }

  /// True when `raw` contains a deliberate in-word capital after a lowercase letter (e.g. `pO`,
  /// `mA`, `paTh`), sparing the common `iP` prefix (`iPhone`/`iPad`).
  static func hasExplicitMozhiCapital(_ raw: String?) -> Bool {
    guard let raw, raw.utf16.count >= 2 else { return false }
    if raw == "iP" || raw.hasPrefix("iPh") || raw.hasPrefix("iPa") {
      return false
    }
    var seenLower = false
    for c in raw.utf16 {
      if c >= 0x0061 && c <= 0x007A {
        seenLower = true
      } else if c >= 0x0041 && c <= 0x005A && seenLower {
        return true
      }
    }
    return false
  }

  private static func normalizedContentType(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func isAsciiLetter(_ c: UInt16) -> Bool {
    return (c >= 0x0061 && c <= 0x007A) || (c >= 0x0041 && c <= 0x005A)
  }

  private static func isDecimalDigit(_ c: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(c) else { return false }
    return scalar.properties.generalCategory == .decimalNumber
  }
}
