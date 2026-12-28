import Foundation

/// Which words people begin a sentence with, and which hardly ever. With nothing before the cursor
/// this is all that is known about the word to come, and it settles many a doubt: `anna` is
/// അമ്മ glided badly far more often than എന്ന, which leans on a word before it, and so do "of" and
/// "them".
///
/// The words were picked by hand from those whose share among first words differs most from their
/// share among all words (news, web and chat text). Verbs that end most written sentences, but may
/// well be a whole answer in a chat (ആണ്, ഉണ്ട്, പറഞ്ഞു), were left out.
///
/// Port of Android `FirstWords.java` with exact parity.
enum FirstWords {
  /// Stands for the word before the first one of a sentence.
  static let nothing = ""

  private static let seldom: Set<String> = makeSet(
    english:
      "and of to for with was were had been be has have not or on by from in at is that than as into "
      + "them him us me its their our out up down off good",
    malayalam:
      "എന്ന എന്ന് എന്നു എന്നീ എന്നും എന്നാണ് എന്നിവ എന്നിവർ എന്നത് എന്നതാണ് തന്നെ തന്നെയാണ് നിന്ന് നിന്നും "
      + "നിന്നുള്ള നിന്നാണ് നിന്നു കൊണ്ട് കൊണ്ടാണ് കൊണ്ടുള്ള മാത്രം മാത്രമേ മാത്രമാണ് കൂടി കൂടിയാണ് പോലെ പോലും "
      + "പോലുള്ള വേണ്ടി വേണ്ടിയാണ് വേണ്ടിയുള്ള തുടങ്ങിയ ആയ ഉള്ള പറ്റി കുറിച്ച് കുറിച്ചുള്ള "
      + "പ്രകാരം മൂലം വഴി തമ്മിൽ തമ്മിലുള്ള ഉപയോഗിച്ച് ചേർന്ന് വെച്ച് വച്ച് ചെയ്ത ചെയ്തു ചെയ്ത് ചെയ്യുന്ന "
      + "ചെയ്യുന്നു ചെയ്യാൻ ചെയ്യും"
  )

  private static let often: Set<String> = makeSet(
    english:
      "i i'm i'll i've how what when where who why please thank thanks yes no ok okay hi hello can "
      + "could did we they he she it it's this there if let's don't sorry",
    malayalam:
      "എന്നാൽ പക്ഷേ പക്ഷെ പിന്നെ ഇനി അപ്പോൾ അപ്പോ അപ്പൊ അതെ ശരി ഞാൻ നീ നിങ്ങൾ ഞങ്ങൾ നമ്മൾ നമുക്ക് അവൻ അവൾ ഇത് "
      + "അത് എനിക്ക് എൻ്റെ ഇന്നലെ നാളെ ഇന്ന് ഇപ്പോൾ എങ്കിൽ എന്നിട്ട് അങ്ങനെ അതുകൊണ്ട് അവിടെ ഇവിടെ എന്ത് എന്താ "
      + "എന്തിന് എപ്പോൾ എവിടെ എങ്ങനെ ആര് ആരാ ഏത്"
  )

  private static func makeSet(english: String, malayalam: String) -> Set<String> {
    var words = Set<String>()
    for w in english.split(separator: " ") {
      words.insert(String(w))
    }
    for w in malayalam.split(separator: " ") {
      words.insert(String(w))
    }
    return words
  }

  /// True when the text before the cursor is empty or its last sentence is over.
  static func isNext(_ left: String?) -> Bool {
    guard let left, !left.isEmpty else { return true }
    let units = Array(left.utf16)
    var end = units.count
    while end > 0 && units[end - 1] == 0x0020 { // ASCII space ' '
      end -= 1
    }
    if end == 0 {
      return true
    }
    let last = units[end - 1]
    return last == 0x002E || last == 0x0021 || last == 0x003F || last == 0x000A // . ! ? \n
  }

  /// How much likelier a word is as the first of a sentence than elsewhere, in sixteenths of a nat.
  /// - Parameter word: Malayalam, or English in small letters.
  static func bonus16(_ word: String) -> Int {
    if seldom.contains(word) { return -32 }
    if often.contains(word) { return 16 }
    return 0
  }
}
