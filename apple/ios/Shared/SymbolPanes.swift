import Foundation

/// Shared symbol-pane, long-press symbol alt, and 3x4 numpad specifications matching Android
/// `v1.65.13` `KeyboardView.java`.
///
/// Covers all 118 Unicode 17.0 Malayalam block code points (`U+0D00` to `U+0D7F`) across the
/// symbol panes, their long-press alts, and `MalayalamPickerCatalog`.
enum SymbolPanes {
  // The top row starts with q, which Mozhi reads as the virama, as it does the backtick.
  static let row1Alpha = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
  static let row1Digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
  static let row2Alpha = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
  static let row3Alpha = ["z", "x", "c", "v", "b", "n", "m"]

  // Pane 1 (1#൧ / #₹൧): Mozhi specials and ASCII symbols (including '-' and ':' directly
  // after moving them off the alpha home row; '|' sits on long-press of '\').
  static let sym1Row2 = ["-", "_", "`", "~", "\\", "^", "@", "#", "%", "/"]
  static let sym1Row3 = ["+", "=", "*", "(", ")", "'", "\"", ":", ";", "!"]

  // Malayalam digits and brackets/currencies.
  static let sym2MlDigits = ["൧", "൨", "൩", "൪", "൫", "൬", "൭", "൮", "൯", "൦"]
  static let sym2Row2 = ["[", "]", "{", "}", "<", ">", "₹", "$", "€", "£"]

  // Number-row mode (3 symbol panes, 10/10/10/9 keys each):
  // Pane 2 holds non-Malayalam extended symbols, Greek, Latin/IAST, and math/typo marks.
  static let sym2Row3Ext = ["&", "–", "—", "×", "÷", "।", "॥", "•", "°", "\u{2026}"]
  static let symMathRow = ["±", "≈", "≠", "≤", "≥", "∞", "©", "®", "™"]

  // Greek letters (uppercase & extra Greek on long press), archaic Malayalam editorial marks /
  // letters / chillus, and rare Malayalam vowels/signs.
  static let sym3Row1 = ["α", "β", "γ", "δ", "θ", "λ", "μ", "π", "σ", "Ω"]
  static let sym3Row2 = ["൹", "ഽ", "൏", "ഩ", "ഺ", "ൿ", "ൔ", "ൕ", "ൖ", "ൎ"]
  static let sym3Row3 = ["ൟ", "ൠ", "\u{0D44}", "ഌ", "ൡ", "\u{0D62}", "\u{0D63}", "\u{0D4C}", "ഄ"]

  // Accented Latin & IAST letters (uppercase & extra accents on long press), traditional
  // Malayalam place numbers & fractions, Vedic marks & archaic viramas.
  static let sym4Row1 = ["é", "è", "á", "ü", "ö", "ñ", "ç", "ā", "ī", "ū"]
  static let sym4Row2 = ["൰", "൱", "൲", "൳", "൴", "൵", "൶", "൷", "൸", "൘"]
  static let sym4Row3 = [
    "൙", "൚", "൛", "൜", "൝", "൞", "\u{0D00}", "\u{0D01}", "\u{0D3B}", "\u{0D3C}",
  ]

  // Default 4-row symbol panes (number row OFF):
  // Pane 1 (`1#൧`, 10/10/9): ASCII digits & everyday symbols
  // Pane 2 (`₹×ഌ`, 10/10/10): brackets/currencies/math & rare Malayalam letters/vowels
  // Pane 3 (`൧൹`, 10/10/8): Malayalam digits/numerals/fractions & date/measure marks
  // Pane 4 (`αé`, 10/10/8): Greek above accented Latin/IAST, archaic signs/Vedic marks & dandas.
  // Circular virama (◌഼ [U+0D3C]) sits on long press of vertical bar virama (◌഻ [U+0D3B]);
  // en dash (– [U+2013]) sits on long press of em dash (— [U+2014]) in 4-row mode and directly
  // in 5-row mode.
  static let sym4rP2Row1 = ["[", "]", "{", "}", "<", ">", "&", "—", "₹", "$"]
  static let sym4rP2Row2 = ["ൟ", "ഽ", "ഺ", "ഩ", "×", "÷", "•", "°", "€", "£"]
  static let sym4rP2Row3 = [
    "ൿ", "ൔ", "ൕ", "ൖ", "ൠ", "\u{0D44}", "ഌ", "\u{0D62}", "ൡ", "\u{0D63}",
  ]
  static let sym4rP3Row3 = ["൙", "൚", "൛", "൜", "൝", "൞", "൹", "൏"]
  static let sym4rP4Row3 = [
    "\u{0D4C}", "ഄ", "\u{0D00}", "\u{0D01}", "\u{0D3B}", "ൎ", "।", "॥",
  ]

  /// One row inside a symbol pane.
  struct RowSpec: Equatable {
    /// Raw characters emitted by keys in this row.
    let keys: [String]
    /// When true, keys emit directly (`CODE_DIRECT`) using `displayLabelForDirect(_:)`;
    /// when false, keys route through regular text/symbol input (`CODE_TEXT`).
    let direct: Bool
  }

  /// Complete specification of one symbol pane, including its upper rows and next-pane switcher.
  struct PaneSpec: Equatable {
    /// 1-based pane index (`1...4` without number row, `1...3` with number row).
    let paneIndex: Int
    /// Label that leads INTO this pane (e.g. `"1#൧"`, `"₹×ഌ"`, `"൧൹"`, `"αé"`).
    let entryLabel: String
    /// Full-width upper rows (2 rows in 4-row mode, 3 rows in 5-row number-row mode).
    let upperRows: [RowSpec]
    /// Keys placed between the left pane switcher (`1.5`) and right Backspace (`1.5`).
    let switcherRow: RowSpec
    /// Label drawn on the left switcher key of `switcherRow`.
    let nextSwitchLabel: String
    /// 1-based pane index activated by the left switcher key.
    let nextPaneIndex: Int
  }

  /// Switcher label on the alpha bottom-left key (`1#൧` without number row, `#₹൧` with it).
  static func alphaSwitcherLabel(numberRow: Bool) -> String {
    numberRow ? "#₹൧" : "1#൧"
  }

  /// Default 4 symbol panes when the dedicated number row is OFF (`1#൧`, `₹×ഌ`, `൧൹`, `αé`).
  static let defaultPanes: [PaneSpec] = [
    PaneSpec(
      paneIndex: 1,
      entryLabel: "1#൧",
      upperRows: [
        RowSpec(keys: row1Digits, direct: false),
        RowSpec(keys: sym1Row2, direct: false),
      ],
      switcherRow: RowSpec(keys: sym1Row3, direct: false),
      nextSwitchLabel: "₹×ഌ",
      nextPaneIndex: 2
    ),
    PaneSpec(
      paneIndex: 2,
      entryLabel: "₹×ഌ",
      upperRows: [
        RowSpec(keys: sym4rP2Row1, direct: true),
        RowSpec(keys: sym4rP2Row2, direct: true),
      ],
      switcherRow: RowSpec(keys: sym4rP2Row3, direct: true),
      nextSwitchLabel: "൧൹",
      nextPaneIndex: 3
    ),
    PaneSpec(
      paneIndex: 3,
      entryLabel: "൧൹",
      upperRows: [
        RowSpec(keys: sym2MlDigits, direct: true),
        RowSpec(keys: sym4Row2, direct: true),
      ],
      switcherRow: RowSpec(keys: sym4rP3Row3, direct: true),
      nextSwitchLabel: "αé",
      nextPaneIndex: 4
    ),
    PaneSpec(
      paneIndex: 4,
      entryLabel: "αé",
      upperRows: [
        RowSpec(keys: sym3Row1, direct: true),
        RowSpec(keys: sym4Row1, direct: true),
      ],
      switcherRow: RowSpec(keys: sym4rP4Row3, direct: true),
      nextSwitchLabel: "1#൧",
      nextPaneIndex: 1
    ),
  ]

  /// Compact 3 symbol panes when the dedicated number row is ON (`#₹൧`, `×αé`, `൹൰`).
  static let numberRowPanes: [PaneSpec] = [
    PaneSpec(
      paneIndex: 1,
      entryLabel: "#₹൧",
      upperRows: [
        RowSpec(keys: sym2MlDigits, direct: true),
        RowSpec(keys: sym1Row2, direct: false),
        RowSpec(keys: sym2Row2, direct: true),
      ],
      switcherRow: RowSpec(keys: sym1Row3, direct: false),
      nextSwitchLabel: "×αé",
      nextPaneIndex: 2
    ),
    PaneSpec(
      paneIndex: 2,
      entryLabel: "×αé",
      upperRows: [
        RowSpec(keys: sym2Row3Ext, direct: true),
        RowSpec(keys: sym3Row1, direct: true),
        RowSpec(keys: sym4Row1, direct: true),
      ],
      switcherRow: RowSpec(keys: symMathRow, direct: true),
      nextSwitchLabel: "൹൰",
      nextPaneIndex: 3
    ),
    PaneSpec(
      paneIndex: 3,
      entryLabel: "൹൰",
      upperRows: [
        RowSpec(keys: sym3Row2, direct: true),
        RowSpec(keys: sym4Row2, direct: true),
        RowSpec(keys: sym4Row3, direct: true),
      ],
      switcherRow: RowSpec(keys: sym3Row3, direct: true),
      nextSwitchLabel: "#₹൧",
      nextPaneIndex: 1
    ),
  ]

  static func panes(numberRow: Bool) -> [PaneSpec] {
    numberRow ? numberRowPanes : defaultPanes
  }

  static func paneCount(numberRow: Bool) -> Int {
    numberRow ? numberRowPanes.count : defaultPanes.count
  }

  /// Display label for direct symbol keys matching Android `KeyboardView.displayLabelForDirect`:
  /// - `◌ൢ` (`U+0D62`) and `◌ൣ` (`U+0D63`) get an explicit dotted circle `◌` (`U+25CC`) so the
  ///   tiny subjoined vocalic L signs stay legible on keycaps.
  /// - Other Malayalam combining signs get an invisible `NBSP` (`U+00A0`) shaping prefix.
  static func displayLabelForDirect(_ raw: String) -> String {
    let scalars = raw.unicodeScalars
    if scalars.count == 1, let s = scalars.first {
      let v = s.value
      if v == 0x0D62 || v == 0x0D63 {
        return "\u{25CC}" + raw
      }
      if MozhiSession.isMalayalamCombiningSign(s) {
        return "\u{00A0}" + raw
      }
    }
    return raw
  }

  private static func literalAlts(_ values: [String]) -> [MalayalamPickerCatalog.Alt] {
    values.map {
      MalayalamPickerCatalog.Alt(label: displayLabelForDirect($0), text: $0, direct: true)
    }
  }

  /// Long-press alternatives for symbol, Greek, and accented Latin/IAST keys, mirroring Android
  /// `v1.65.13` `KeyboardView.altsForSymbol(String)` (including en dash `– [U+2013]` on long-press
  /// of em dash `— [U+2014]` and `◌഼ [U+0D3C]` on long-press of `◌഻ [U+0D3B]`).
  static func altsForSymbol(_ symbol: String) -> [MalayalamPickerCatalog.Alt]? {
    switch symbol {
    case "\\": return literalAlts(["|"])
    case "-": return literalAlts(["\u{2013}", "\u{2014}", "_"])
    case ":": return literalAlts([";", "\u{2026}"])
    case "+": return literalAlts(["-", "±"])
    case ";": return literalAlts([":", "\u{2026}"])
    case "×": return literalAlts(["±", "≈", "≠", "≤", "≥", "∞"])
    case "•": return literalAlts(["·", "§", "\u{2026}"])
    case "°": return literalAlts(["©", "®", "™"])
    case "\u{2014}": return literalAlts(["\u{2013}"])
    case "\u{0D4C}": return literalAlts(["\u{0D57}"])
    case "\u{0D3B}": return literalAlts(["\u{0D3C}"])
    // Greek uppercase & remaining Greek alphabet
    case "α": return literalAlts(["Α", "ε", "η"])
    case "β": return literalAlts(["Β", "ζ"])
    case "γ": return literalAlts(["Γ", "χ"])
    case "δ": return literalAlts(["Δ", "ι", "κ"])
    case "θ": return literalAlts(["Θ", "φ", "Φ", "ψ", "Ψ"])
    case "λ": return literalAlts(["Λ", "ν"])
    case "μ": return literalAlts(["Μ", "ξ", "Ξ"])
    case "π": return literalAlts(["Π", "ρ", "τ"])
    case "σ": return literalAlts(["Σ", "ς", "υ"])
    case "Ω": return literalAlts(["ω", "±", "≈", "≠", "∞"])
    // Non-ASCII Latin uppercase, European & IAST Indic diacritics
    case "é": return literalAlts(["É", "ê", "ë", "ē", "Ē"])
    case "è": return literalAlts(["È", "æ", "œ"])
    case "á": return literalAlts(["Á", "à", "â", "ä", "å"])
    case "ü": return literalAlts(["Ü", "ú", "ù", "û"])
    case "ö": return literalAlts(["Ö", "ó", "ò", "ô", "ō", "Ō", "ø"])
    case "ñ": return literalAlts(["Ñ", "ṇ", "ṅ", "ń"])
    case "ç": return literalAlts(["Ç", "ś", "ṣ", "ß"])
    case "ā": return literalAlts(["Ā", "ṛ", "ṝ", "ḷ", "ḻ"])
    case "ī": return literalAlts(["Ī", "í", "ì", "î", "ï", "ṭ", "ḍ"])
    case "ū": return literalAlts(["Ū", "ḥ", "ṃ"])
    default: return nil
    }
  }

  /// Key specification for the 3x4 numeric/phone keypad (`PAGE_NUMPAD` in Android `v1.65.13`).
  enum NumpadKeyKind: Equatable {
    case direct(String)
    case backspace
    case pageSym(String)
    case enter
  }

  struct NumpadKeySpec: Equatable {
    let kind: NumpadKeyKind
    let label: String
    let alts: [String]
    let weight: Float
    let special: Bool
  }

  /// Dedicated 3x4 numpad layout matching Android `KeyboardView.buildNumpadRows()`.
  static let numpadRows: [[NumpadKeySpec]] = [
    [
      NumpadKeySpec(kind: .direct("1"), label: "1", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("2"), label: "2", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("3"), label: "3", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("-"), label: "-", alts: ["/", ":", "(", ")"], weight: 2.2, special: true),
    ],
    [
      NumpadKeySpec(kind: .direct("4"), label: "4", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("5"), label: "5", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("6"), label: "6", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("+"), label: "+", alts: ["*", "#", " "], weight: 2.2, special: true),
    ],
    [
      NumpadKeySpec(kind: .direct("7"), label: "7", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("8"), label: "8", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("9"), label: "9", alts: [], weight: 2.6, special: false),
      NumpadKeySpec(kind: .backspace, label: "", alts: [], weight: 2.2, special: true),
    ],
    [
      NumpadKeySpec(kind: .pageSym("1#*"), label: "1#*", alts: [], weight: 2.6, special: true),
      NumpadKeySpec(kind: .direct("0"), label: "0", alts: ["+"], weight: 2.6, special: false),
      NumpadKeySpec(kind: .direct("."), label: ".", alts: [",", ":", "/"], weight: 2.6, special: false),
      NumpadKeySpec(kind: .enter, label: "", alts: [], weight: 2.2, special: true),
    ],
  ]

  /// All direct characters reachable across symbol panes (including symbol long-press alts)
  /// for the given `numberRow` mode.
  static func allDirectPaneCharacters(numberRow: Bool = false) -> [String] {
    var out: [String] = []
    for pane in panes(numberRow: numberRow) {
      let rows = pane.upperRows + [pane.switcherRow]
      for row in rows {
        if row.direct {
          out.append(contentsOf: row.keys)
        }
        for key in row.keys {
          if let alts = altsForSymbol(key) {
            out.append(contentsOf: alts.map(\.text))
          }
        }
      }
    }
    return out
  }
}
