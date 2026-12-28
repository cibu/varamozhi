import Foundation

/// Chooses how the letters just tapped are entered when their word ends. The same letters can be
/// read three ways:
///
/// - as Mozhi, the keyboard's own scheme: `s-c-h-o-o-l` is `സ്ചൂൽ`;
/// - as an English word in Latin letters: `school`;
/// - as that English word in Malayalam letters: `സ്കൂൾ`.
///
/// Each reading has a cost in sixteenths of a nat (16 more is e times less likely), put together
/// from how common the word is and from which way the writer leans. The Mozhi reading stays unless
/// another one is clearly cheaper than it, and no dearer than the Malayalam word the letters spell
/// once some of them are capital (`pole` is `pOle`, `പോലെ`). Capitals mixed into a word
/// (`paThanam`) are Mozhi's own, so such a word is never changed.
///
/// Port of Android `FormChooser.java` (v1.65.13) with exact algorithmic parity.
enum FormChooser {
  /// Which reading to prefer. Defined in `KeyboardColors.swift` (`.auto`, `.mozhi`, `.natural`).
  typealias Priority = TypingPriority

  /// The Mozhi reading of the letters.
  static let mozhi = 0
  /// The English word in Latin letters.
  static let latin = 1
  /// The English word in Malayalam letters.
  static let loan = 2
  /// What the owner chose for these letters before, when it is none of the three.
  static let remembered = 3
  /// A common Malayalam word in an everyday spelling (`njan` -> `ഞാൻ`).
  static let natural = 4

  /// A reading that does not exist.
  static let none = 1 << 20

  /// Cost of a Mozhi reading that is no word the keyboard knows, at the least.
  static let unknownWord16 = 240
  /// Cost of the commonest English word, `the`: about one English word in eighteen.
  static let englishBase16 = 48
  /// How much less often Latin letters are wanted than Malayalam ones: about one word in twenty.
  static let latinBias16 = 48
  /// Cost of an English word no list has (`jetski`, `pdf`), before the two above.
  static let unlistedEnglish16 = 176
  /// A reading has to be this much cheaper than what the letters say in Mozhi to replace it.
  static let margin16 = 16
  /// A capital first letter was pressed on purpose: `Onam`, `Asha`. Asked for on top of the margin.
  static let firstCapital16 = 16
  /// Leaving out a capital of a Malayalam word (`pole` for `pOle`) is this much less likely than
  /// typing it, for each capital left out.
  static let shiftless16 = 16
  /// A word typed all in capitals is this much likelier to be wanted in Latin letters (`PDF`).
  static let capitalsLatin16 = -64
  /// ... and this much less likely to be wanted in Malayalam ones.
  static let capitalsLoan16 = 32
  /// All capitals that spell a Malayalam word at most this uncommon are that word (`AN`, `ആൺ`).
  static let capitalsKnownMax16 = 176

  /// After an English word in Latin letters the next word is most likely English too.
  static let afterLatinLatin16 = -80
  /// ... and less likely to be wanted in Malayalam letters (`from Kerala`, not `from കേരള`).
  static let afterLatinLoan16 = 48
  /// After an English word in Malayalam letters the next one follows suit: `ഗുഡ്` then `മോണിംഗ്`,
  /// `ലവ്` then `യൂ`, although `you` is the commonest English word there is.
  static let afterLoanLoan16 = -80
  /// After any other Malayalam word an English word is somewhat likelier to be wanted in Malayalam
  /// letters too: `എൻ്റെ ടൈം`, `ഒരു ഹൗസ്`.
  static let afterMalayalamLoan16 = -32
  /// With nothing before the word to go by, Malayalam letters have to be this much the likelier:
  /// an English word followed by Malayalam (`call ചെയ്യൂ`) reads better than a word in Malayalam
  /// letters followed by English (`കോൾ me`).
  static let atStartLoan16 = 16

  /// Nothing before the word in this sentence, or something that is no word (a number).
  static let afterOther = 0
  /// The word before is English in Latin letters.
  static let afterLatin = 1
  /// The word before is English in Malayalam letters.
  static let afterLoan = 2
  /// The word before is any other Malayalam word.
  static let afterMalayalam = 3

  /// What the keyboard knows about the three readings of the letters.
  final class Evidence {
    /// The letters as tapped: `school`, `School`, `APK`.
    var keys: String
    /// Their Mozhi reading: `സ്ചൂൽ`.
    var mozhi: String
    /// Cost of the Mozhi reading as a Malayalam word.
    var mozhiCost: Int
    /// True when the Mozhi reading is a word the keyboard knows.
    var mozhiKnown: Bool
    /// The commonest Malayalam word the letters spell with some of them capital, or `nil`.
    var shiftless: String?
    /// Its cost, with `shiftless16` more for every capital it takes after the first; the chooser
    /// adds the one for the first.
    var shiftlessCost: Int
    /// The English word in its usual spelling (`school`, `India`), or `nil` when no list has it.
    var english: String?
    /// How uncommon it is among English words: `the` 0, `school` 108.
    var englishCost: Int
    /// The English word in Malayalam letters (`സ്കൂൾ`), or `nil`.
    var loan: String?
    /// How uncommon that is in Malayalam text, with what it costs to take it on trust.
    var loanCost: Int
    /// True when `loan` comes from the hand-made list of loanwords (`സ്കൂൾ` for `school`); false
    /// when it was read off the English spelling (`അമേരിക്കൻ` for `american`), which can be wrong.
    var loanCurated: Bool
    /// For a form read off the spelling: true when that reading stands well clear of the next one
    /// (`year` is `ഇയർ`), false when it is a near thing and may be another word (`my` read as `മി`).
    var loanSure: Bool
    /// Useful alternatives that are not necessarily safe automatic replacements (e.g. `too` for `to`).
    var suggestions: [String]

    init(
      keys: String = "",
      mozhi: String = "",
      mozhiCost: Int = FormChooser.unknownWord16,
      mozhiKnown: Bool = false,
      shiftless: String? = nil,
      shiftlessCost: Int = FormChooser.none,
      english: String? = nil,
      englishCost: Int = FormChooser.none,
      loan: String? = nil,
      loanCost: Int = FormChooser.none,
      loanCurated: Bool = false,
      loanSure: Bool = false,
      suggestions: [String] = []
    ) {
      self.keys = keys
      self.mozhi = mozhi
      self.mozhiCost = mozhiCost
      self.mozhiKnown = mozhiKnown
      self.shiftless = shiftless
      self.shiftlessCost = shiftlessCost
      self.english = english
      self.englishCost = englishCost
      self.loan = loan
      self.loanCost = loanCost
      self.loanCurated = loanCurated
      self.loanSure = loanSure
      self.suggestions = suggestions
    }
  }

  /// Which way the text around the word and the owner's habits lean; added to the costs.
  struct Lean: Equatable {
    static let none = Lean(
      ownerLatin: 0,
      ownerLoan: 0,
      after: FormChooser.afterOther,
      paragraphLatin: 0,
      appLatin: 0
    )

    /// Added to the cost of Latin letters: negative when they are the more wanted.
    let latin: Int
    /// Added to the cost of a loanword of the hand-made list in Malayalam letters.
    let loan: Int
    /// True right after an English word in Latin letters in the same sentence.
    let afterLatin: Bool
    /// Gentle cross-sentence Latin lean carried across a sentence break in an English paragraph.
    let paragraphLatin: Int
    /// True when either the previous word or the immediately preceding sentence is English.
    let inEnglishRun: Bool
    /// How much likelier the whole message is English than Malayalam before this word, in nats
    /// (`MessageLanguage`).
    let message: Float
    /// How much more than most the owner wants English words in Latin letters, in nats.
    let likesLatin: Float
    private let ownerLoan: Int
    private let after: Int
    private let freshAppLatin: Int

    private init(ownerLatin: Int, ownerLoan: Int, after: Int, paragraphLatin: Int, appLatin: Int) {
      let afterLat = after == FormChooser.afterLatin
      let paraLat = after == FormChooser.afterOther ? paragraphLatin : 0
      let freshApp = (after == FormChooser.afterOther && paraLat == 0) ? appLatin : 0
      self.ownerLoan = ownerLoan
      self.after = after
      self.afterLatin = afterLat
      self.paragraphLatin = paraLat
      self.freshAppLatin = freshApp
      // Keep inEnglishRun tied strictly to actual surrounding English text so an app-level prior
      // (such as a launcher or Maps) does not trigger aggressive auto-spell on app/place names.
      self.inEnglishRun = afterLat || paraLat <= -32
      self.latin = ownerLatin + (afterLat ? FormChooser.afterLatinLatin16 : (paraLat + freshApp))
      self.loan = Lean.computeLoan(
        ownerLoan: ownerLoan,
        after: after,
        paragraphLatin: paraLat,
        freshAppLatin: freshApp,
        curated: true,
        sure: true
      )
      let rawMessage: Float
      if after == FormChooser.afterMalayalam {
        rawMessage = MessageLanguage.malayalam
      } else if after == FormChooser.afterLoan {
        rawMessage = -1.0
      } else if after == FormChooser.afterLatin {
        rawMessage = MessageLanguage.clear + 1.0
      } else {
        rawMessage = MessageLanguage.startFrom(ownerLatin + paraLat + freshApp)
      }
      self.message = MessageLanguage.clamp(rawMessage)
      self.likesLatin = Float(-ownerLatin) / 16.0
    }

    private init(_ other: Lean, message: Float) {
      self.ownerLoan = other.ownerLoan
      self.after = other.after
      self.afterLatin = other.afterLatin
      self.paragraphLatin = other.paragraphLatin
      self.freshAppLatin = other.freshAppLatin
      self.inEnglishRun = other.inEnglishRun
      self.latin = other.latin
      self.loan = other.loan
      self.likesLatin = other.likesLatin
      self.message = message
    }

    /// True right after a word in Malayalam letters, borrowed or not.
    var isAfterMalayalam: Bool {
      return after == FormChooser.afterMalayalam || after == FormChooser.afterLoan
    }

    /// The same leans in a message whose language is known this well (`MessageLanguage`).
    func inMessage(_ nats: Float) -> Lean {
      return Lean(self, message: nats)
    }

    /// The lean of a word from the owner's habits (`FormMemory`), the word before it (`after`),
    /// optional cross-sentence `paragraphLatin`, and optional fresh-start `appLatin`.
    static func of(
      ownerLatin: Int,
      ownerLoan: Int,
      after: Int,
      paragraphLatin: Int = 0,
      appLatin: Int = 0
    ) -> Lean {
      return Lean(
        ownerLatin: ownerLatin,
        ownerLoan: ownerLoan,
        after: after,
        paragraphLatin: paragraphLatin,
        appLatin: appLatin
      )
    }

    /// Added to the cost of the English word in Malayalam letters.
    ///
    /// A form the keyboard read off the spelling by itself (`curated == false`) is helped less than
    /// one the list of loanwords has, because it may be another word altogether (`all` read as
    /// `ആൾ`, `mean` as `മീൻ`): it gains nothing from a Malayalam word before it, follows a loanword
    /// (`ഹാപ്പി ന്യൂ`, then `ഇയർ`) only when the reading is a `sure` one, and an unsure reading
    /// gains nothing from the owner's habits either.
    func loanFor(curated: Bool, sure: Bool) -> Int {
      return Lean.computeLoan(
        ownerLoan: ownerLoan,
        after: after,
        paragraphLatin: paragraphLatin,
        freshAppLatin: freshAppLatin,
        curated: curated,
        sure: sure
      )
    }

    private static func computeLoan(
      ownerLoan: Int,
      after: Int,
      paragraphLatin: Int,
      freshAppLatin: Int,
      curated: Bool,
      sure: Bool
    ) -> Int {
      let owner = (curated || sure) ? ownerLoan : max(0, ownerLoan)
      switch after {
      case FormChooser.afterLatin:
        return owner + FormChooser.afterLatinLoan16
      case FormChooser.afterLoan:
        return owner + ((curated || sure) ? FormChooser.afterLoanLoan16 : 0)
      case FormChooser.afterMalayalam:
        return owner + (curated ? FormChooser.afterMalayalamLoan16 : 0)
      default:
        let fresh = paragraphLatin + freshAppLatin
        return owner + FormChooser.atStartLoan16 + (fresh < 0 ? min(32, (-fresh) / 2) : 0)
      }
    }
  }

  /// The reading to enter, and the others to offer.
  struct Choice: Equatable {
    let form: Int
    let text: String
    /// The other readings, the likelier first; never holds `text`.
    let others: [String]
    /// The three readings themselves; `latin` and `loan` are `nil` when there is none.
    let mozhi: String
    let latin: String?
    let loan: String?
    /// The word the letters most likely are in everyday spelling, when that is another word than
    /// Mozhi's; else `nil`. Which of the two the owner wants says how they spell.
    let everyday: String?
    /// True when the other readings are hardly worth a place on the bar once this is entered.
    let sure: Bool

    init(
      form: Int,
      text: String,
      others: [String],
      mozhi: String,
      latin: String?,
      loan: String?,
      everyday: String? = nil,
      sure: Bool = false
    ) {
      self.form = form
      self.text = text
      self.others = others
      self.mozhi = mozhi
      self.latin = latin
      self.loan = loan
      self.everyday = everyday
      self.sure = sure
    }

    /// Priority changes the winner, never the set of readings available for a swap.
    func withPriority(_ priority: Priority, natural: String) -> Choice {
      var preferred = text
      if priority == .mozhi {
        preferred = mozhi
      } else if priority == .natural {
        preferred = natural
      }
      if preferred == text && (natural == text || others.contains(natural)) {
        return self
      }
      var alternatives: [String] = []
      alternatives.reserveCapacity(others.count + 1)
      FormChooser.addOther(&alternatives, text, chosen: preferred)
      for other in others {
        FormChooser.addOther(&alternatives, other, chosen: preferred)
      }
      FormChooser.addOther(&alternatives, natural, chosen: preferred)
      var selected = (text == preferred) ? form : formOf(preferred)
      if selected == FormChooser.remembered && priority == .natural {
        selected = FormChooser.natural
      }
      return Choice(
        form: selected,
        text: preferred,
        others: alternatives,
        mozhi: mozhi,
        latin: latin,
        loan: loan,
        everyday: everyday,
        sure: false
      )
    }

    /// The same for a word typed with a capital: `Please`, and so the English ones on offer.
    func withCapital() -> Choice {
      let first: String = EnglishEngine.capitalizeFirst(text)
      var alternatives: [String] = []
      alternatives.reserveCapacity(others.count)
      for other in others {
        let capOther: String = EnglishEngine.capitalizeFirst(other)
        FormChooser.addOther(&alternatives, capOther, chosen: first)
      }
      let capLatin: String? = latin.map { (s: String) -> String in
        EnglishEngine.capitalizeFirst(s)
      }
      return Choice(
        form: form,
        text: first,
        others: alternatives,
        mozhi: mozhi,
        latin: capLatin,
        loan: loan,
        everyday: everyday,
        sure: sure
      )
    }

    /// The letters just as they were typed, and what would have been entered as another reading.
    func asTyped(_ keys: String) -> Choice {
      var alternatives: [String] = []
      alternatives.reserveCapacity(others.count + 1)
      FormChooser.addOther(&alternatives, text, chosen: keys)
      for other in others {
        FormChooser.addOther(&alternatives, other, chosen: keys)
      }
      return Choice(
        form: FormChooser.latin,
        text: keys,
        others: alternatives,
        mozhi: mozhi,
        latin: keys,
        loan: loan
      )
    }

    /// Which reading `other` is; `FormChooser.remembered` stands for any Malayalam word that is
    /// neither the Mozhi reading nor the loan form.
    func formOf(_ other: String?) -> Int {
      guard let other else {
        return FormChooser.mozhi
      }
      if other == mozhi {
        return FormChooser.mozhi
      }
      if form == FormChooser.natural && text == other {
        return FormChooser.natural
      }
      if other == loan {
        return FormChooser.loan
      }
      return FormChooser.isLatin(other) ? FormChooser.latin : FormChooser.remembered
    }
  }

  /// Chooses among the readings in `e`.
  ///
  /// - Parameters:
  ///   - e: Evidence gathered for the tapped letters.
  ///   - lean: Which way the surroundings and the owner lean.
  ///   - remembered: What the owner chose for the same letters before, or `nil`.
  static func choose(_ e: Evidence, lean: Lean, remembered: String?) -> Choice {
    let keys = e.keys
    let keyUnits = Array(keys.utf16)
    let lower = isAll(keyUnits, from: 97, to: 122) // 'a'...'z'
    let capitals = keyUnits.count >= 2 && isAll(keyUnits, from: 65, to: 90) // 'A'...'Z'
    let firstCapitalOnly =
      keyUnits.count >= 2
      && isCapital(keyUnits[0])
      && isAll(Array(keyUnits.dropFirst()), from: 97, to: 122)

    var latin: String? = nil
    var latinCost = FormChooser.none
    if let english = e.english {
      latin = latinFor(
        keys: keys,
        english: english,
        lower: lower,
        capitals: capitals,
        firstCapitalOnly: firstCapitalOnly
      )
      latinCost = e.englishCost + englishBase16 + latinBias16 + lean.latin
    } else if !e.mozhiKnown && keyUnits.count >= 2 && (lean.afterLatin || capitals) {
      // No list has the word, but it follows English text (send me the pdf) or is all capitals
      // (PDF): Latin letters as typed.
      latin = keys
      latinCost = unlistedEnglish16 + englishBase16 + latinBias16 + lean.latin
    }

    let loan: String? = (e.loan != nil && e.loan != e.mozhi) ? e.loan : nil
    var loanCost =
      loan != nil ? (e.loanCost + lean.loanFor(curated: e.loanCurated, sure: e.loanSure)) : FormChooser.none
    if capitals {
      if latin != nil { latinCost += capitalsLatin16 }
      if loan != nil { loanCost += capitalsLoan16 }
    }

    var form = FormChooser.mozhi
    if let remembered, !remembered.isEmpty {
      if remembered == e.mozhi {
        form = FormChooser.mozhi
      } else if remembered == latin {
        form = FormChooser.latin
      } else if remembered == loan {
        form = FormChooser.loan
      } else {
        form = FormChooser.remembered
      }
    } else if mayChange(
      keyUnits: keyUnits,
      e: e,
      lean: lean,
      lower: lower,
      capitals: capitals,
      firstCapitalOnly: firstCapitalOnly
    ) {
      let margin = margin16 + ((firstCapitalOnly && e.mozhiKnown) ? firstCapital16 : 0)
      let best = min(latinCost, loanCost)
      // The reading has to beat what was typed by the margin, and be at least as likely as the
      // Malayalam word the letters spell without Shift (pole is പോലെ far more often than pole).
      let beatsShiftless =
        e.shiftless == nil
        || e.shiftless == loan
        || best <= e.shiftlessCost + shiftless16
      if best < FormChooser.none && best + margin <= e.mozhiCost && beatsShiftless {
        form = latinCost <= loanCost ? FormChooser.latin : FormChooser.loan
      }
    }

    let text: String
    switch form {
    case FormChooser.latin:
      text = latin ?? e.mozhi
    case FormChooser.loan:
      text = loan ?? e.mozhi
    case FormChooser.remembered:
      text = remembered ?? e.mozhi
    default:
      text = e.mozhi
    }

    var others: [String] = []
    others.reserveCapacity(3)
    if latinCost <= loanCost {
      addOther(&others, latin, chosen: text)
      addOther(&others, loan, chosen: text)
    } else {
      addOther(&others, loan, chosen: text)
      addOther(&others, latin, chosen: text)
    }
    for suggestion in e.suggestions {
      addOther(&others, suggestion, chosen: text)
    }
    if form == FormChooser.mozhi {
      return Choice(form: form, text: text, others: others, mozhi: e.mozhi, latin: latin, loan: loan)
    }
    // What the letters say in Mozhi comes first among the others: it is what was typed.
    var withMozhi: [String] = []
    withMozhi.reserveCapacity(others.count + 1)
    addOther(&withMozhi, e.mozhi, chosen: text)
    for item in others {
      addOther(&withMozhi, item, chosen: text)
    }
    return Choice(form: form, text: text, others: withMozhi, mozhi: e.mozhi, latin: latin, loan: loan)
  }

  /// The English word as it is entered for the typed `keys`. Small letters give the list's own
  /// spelling: `india` is `India`, `dont` is `don't`. Capitals the writer typed are kept: `India`,
  /// `APK`, and on a word the list spells with an apostrophe, `Dont` is `Don't` and `DONT` is
  /// `DON'T`.
  private static func latinFor(
    keys: String, english: String, lower: Bool, capitals: Bool, firstCapitalOnly: Bool
  ) -> String {
    if lower {
      return english
    }
    if english.utf16.count == keys.utf16.count || !(capitals || firstCapitalOnly) {
      return keys
    }
    if capitals {
      return asciiUppercased(english)
    }
    guard !english.isEmpty else { return english }
    var units = Array(english.utf16)
    if units[0] >= 97 && units[0] <= 122 {
      units[0] -= 32
    }
    return String(utf16CodeUnits: units, count: units.count)
  }

  /// The choice for letters no list has as an English word, when the owner chose `text` for them
  /// before (`gpay` in Latin letters); `nil` when there is no such choice, or it is the Mozhi
  /// reading itself.
  static func rememberedChoice(mozhi: String, text: String?) -> Choice? {
    guard let text, !text.isEmpty, text != mozhi else {
      return nil
    }
    let latin = isLatin(text)
    return Choice(
      form: latin ? FormChooser.latin : FormChooser.remembered,
      text: text,
      others: [mozhi],
      mozhi: mozhi,
      latin: latin ? text : nil,
      loan: nil
    )
  }

  /// The choice that keeps the Mozhi reading and offers nothing else.
  static func keep(_ mozhi: String) -> Choice {
    return Choice(form: FormChooser.mozhi, text: mozhi, others: [], mozhi: mozhi, latin: nil, loan: nil)
  }

  /// False for letters the keyboard must leave as typed: capitals or other Mozhi signs inside the
  /// word, all capitals that spell a common Malayalam word, and a single letter that is no word.
  private static func mayChange(
    keyUnits: [UInt16],
    e: Evidence,
    lean: Lean,
    lower: Bool,
    capitals: Bool,
    firstCapitalOnly: Bool
  ) -> Bool {
    if keyUnits.count == 1 {
      // a and i are words by themselves. The costs keep I and A as ഈ and ആ, two of the commonest
      // Malayalam words, outside English text; a lone ഇ or അ is hardly ever wanted.
      return e.english != nil
    }
    if lower || firstCapitalOnly {
      return true
    }
    // APK, PDF, OK: all capitals. But AN (ആൺ), DO (ഡോ) and ROD (റോഡ്) are how Mozhi writes common
    // words, unless the message is in English, and capitals mixed with small letters are Mozhi's
    // own (paThanam).
    return capitals
      && (!e.mozhiKnown
        || e.mozhiCost > capitalsKnownMax16
        || lean.message >= MessageLanguage.clear)
  }

  static func addOther(_ others: inout [String], _ text: String?, chosen: String) {
    if let text, !text.isEmpty, text != chosen, !others.contains(text) {
      others.append(text)
    }
  }

  private static func isCapital(_ c: UInt16) -> Bool {
    return c >= 65 && c <= 90
  }

  private static func isAll(_ units: [UInt16], from: UInt16, to: UInt16) -> Bool {
    if units.isEmpty {
      return false
    }
    for c in units {
      if c < from || c > to {
        return false
      }
    }
    return true
  }

  private static func asciiUppercased(_ s: String) -> String {
    var out: [UInt16] = []
    out.reserveCapacity(s.utf16.count)
    for c in s.utf16 {
      out.append((c >= 97 && c <= 122) ? (c - 32) : c)
    }
    return String(utf16CodeUnits: out, count: out.count)
  }

  /// True when `text` is in Latin letters: an English word as the chooser writes it.
  static func isLatin(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else {
      return false
    }
    var letter = false
    for c in text.utf16 {
      if c >= 0x80 {
        return false
      }
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
        letter = true
      }
    }
    return letter
  }
}

extension LoneLetter.LeanContext {
  init(_ lean: FormChooser.Lean) {
    self.init(
      message: lean.message,
      afterLatin: lean.afterLatin,
      isAfterMalayalam: lean.isAfterMalayalam
    )
  }
}

extension LoneLetter {
  static func alone(_ letter: UInt16, lean: FormChooser.Lean, mozhiHabit: Float) -> String {
    return alone(letter, lean: LeanContext(lean), mozhiHabit: mozhiHabit)
  }

  static func alone(_ letter: Character, lean: FormChooser.Lean, mozhiHabit: Float) -> String {
    return alone(letter, lean: LeanContext(lean), mozhiHabit: mozhiHabit)
  }
}

extension RecentWord.FormChoice {
  init(_ choice: FormChooser.Choice) {
    self.init(text: choice.text, others: choice.others, sure: choice.sure)
  }
}

extension RecentWord {
  static func buildFormCommitContext(
    choice: FormChooser.Choice,
    trailing: String,
    historyTexts: [String],
    historyEntryId: Int
  ) -> RecentCommitContext? {
    return buildFormCommitContext(
      choice: FormChoice(choice),
      trailing: trailing,
      historyTexts: historyTexts,
      historyEntryId: historyEntryId
    )
  }
}
