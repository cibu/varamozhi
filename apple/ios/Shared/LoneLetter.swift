import Foundation

/// One letter tapped as a word by itself: `k`, `plan b`, `vitamin c`, `e masam`, `e. m. s.`.
///
/// Mozhi reads `b` as `ബ്`, which can begin a word but never is one. What is meant depends on the
/// message:
/// - in English: the letter (`plan b`)
/// - not known yet: the letter (`k`)
/// - in Malayalam, a capital: the letter (`പ്ലാൻ B`)
/// - in Malayalam, a small one: a word that points (`e masam` -> `ഈ മാസം`) or the letter's name
///   (`vitamin c` -> `വിറ്റാമിൻ സി`)
///
/// A full stop makes an initial of it, and Malayalam has names for those: `e. m. s.` -> `ഇ. എം. എസ്.`
enum LoneLetter {
  /// One English message in ten begins with `I`, and some with `A`: this many nats speak for them.
  private static let englishI: Float = 3.0
  private static let englishA: Float = 1.3
  /// Thresholds matching `MessageLanguage.MALAYALAM` (-6) and `MessageLanguage.CLEAR` (1.5).
  private static let messageMalayalam: Float = -6.0
  private static let messageClear: Float = 1.5

  /// Lightweight projection of `FormChooser.Lean` fields needed by `alone`.
  struct LeanContext {
    let message: Float
    let afterLatin: Bool
    let isAfterMalayalam: Bool

    init(message: Float, afterLatin: Bool, isAfterMalayalam: Bool) {
      self.message = message
      self.afterLatin = afterLatin
      self.isAfterMalayalam = isAfterMalayalam
    }
  }

  /// What the letter is when anything but a full stop ends it.
  ///
  /// - Parameters:
  ///   - letter: UTF-16 code unit of the single tapped letter.
  ///   - message: message language log-odds in nats (negative = Malayalam, positive = English).
  ///   - afterLatin: true immediately after a Latin word in the same sentence.
  ///   - isAfterMalayalam: true immediately after a Malayalam word or Malayalam-script loanword.
  ///   - mozhiHabit: nats by which the owner types Mozhi more than most do; `I` is `ഈ` there.
  static func alone(
    _ letter: UInt16,
    message: Float,
    afterLatin: Bool,
    isAfterMalayalam: Bool,
    mozhiHabit: Float
  ) -> String {
    if let w = word(letter), message + asEnglishWord(letter) <= max(0.0, mozhiHabit) {
      return w
    }
    let inMalayalam = message <= messageMalayalam / 2.0
      || (message < messageClear && isAfterMalayalam)
    return inMalayalam && !afterLatin && isSmall(letter)
      ? LetterNames.of(letter)
      : asTyped(letter)
  }

  /// What the letter is when anything but a full stop ends it, using a `LeanContext`.
  static func alone(_ letter: UInt16, lean: LeanContext, mozhiHabit: Float) -> String {
    alone(
      letter,
      message: lean.message,
      afterLatin: lean.afterLatin,
      isAfterMalayalam: lean.isAfterMalayalam,
      mozhiHabit: mozhiHabit
    )
  }

  /// Character overload of `alone`.
  static func alone(
    _ letter: Character,
    message: Float,
    afterLatin: Bool,
    isAfterMalayalam: Bool,
    mozhiHabit: Float
  ) -> String {
    guard let u = letter.utf16.first, letter.utf16.count == 1 else {
      return String(letter)
    }
    return alone(
      u,
      message: message,
      afterLatin: afterLatin,
      isAfterMalayalam: isAfterMalayalam,
      mozhiHabit: mozhiHabit
    )
  }

  /// Character overload of `alone` taking `LeanContext`.
  static func alone(_ letter: Character, lean: LeanContext, mozhiHabit: Float) -> String {
    alone(
      letter,
      message: lean.message,
      afterLatin: lean.afterLatin,
      isAfterMalayalam: lean.isAfterMalayalam,
      mozhiHabit: mozhiHabit
    )
  }

  /// What it is before a full stop.
  static func initial(_ letter: UInt16, message: Float) -> String {
    message < 0.0 && isSmall(letter) ? LetterNames.of(letter) : unitString(letter)
  }

  /// Character overload of `initial`.
  static func initial(_ letter: Character, message: Float) -> String {
    guard let u = letter.utf16.first, letter.utf16.count == 1 else {
      return String(letter)
    }
    return initial(u, message: message)
  }

  /// The letter as English writes it: `I` is always a capital.
  static func asTyped(_ letter: UInt16) -> String {
    letter == 105 ? "I" : unitString(letter) // 'i'
  }

  /// Character overload of `asTyped`.
  static func asTyped(_ letter: Character) -> String {
    letter == "i" ? "I" : String(letter)
  }

  /// The Malayalam word that people write with this letter alone, or `nil`: `a` -> `ആ`,
  /// `e` and `i` -> `ഈ`, `o` -> `ഓ`.
  static func word(_ letter: UInt16) -> String? {
    switch letter | 0x20 {
    case 97: return "ആ"       // 'a'
    case 101, 105: return "ഈ" // 'e', 'i'
    case 111: return "ഓ"      // 'o'
    default: return nil
    }
  }

  /// Character overload of `word`.
  static func word(_ letter: Character) -> String? {
    guard let u = letter.utf16.first, letter.utf16.count == 1 else {
      return nil
    }
    return word(u)
  }

  @inline(__always)
  private static func asEnglishWord(_ letter: UInt16) -> Float {
    let small = letter | 0x20
    if small == 105 { return englishI } // 'i'
    if small == 97 { return englishA }  // 'a'
    return 0.0
  }

  @inline(__always)
  private static func isSmall(_ letter: UInt16) -> Bool {
    letter >= 97 // 'a'
  }

  @inline(__always)
  private static func unitString(_ letter: UInt16) -> String {
    if let scalar = UnicodeScalar(letter) {
      return String(scalar)
    }
    return String(utf16CodeUnits: [letter], count: 1)
  }
}
