import Foundation

@main
struct SwiftLogicRunner {
  static func fail(_ msg: String) -> Never {
    fputs("FAIL: \(msg)\n", stderr)
    exit(1)
  }

  static func assertTrue(_ cond: Bool, _ msg: String) {
    if !cond {
      fail(msg)
    }
  }

  static func assertEq<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
    if a != b {
      fail("\(msg): got '\(a)', expected '\(b)'")
    }
  }

  static func sameBytes(_ a: String, _ b: String) -> Bool {
    return a.utf8.elementsEqual(b.utf8)
  }

  /// Exact Swift port of Android `TestSwipe.over(keys)`: eased trajectory between QWERTY key
  /// centers sampled every 12 ms (`REPORT_MS = 12L`) starting at `1000 ms`.
  static func testSwipe(_ strokeKeys: String) -> (xs: [Float], ys: [Float], ms: [Int64]) {
    let keyRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let keyRowX: [Float] = [0.5, 1.0, 2.0]
    func center(_ ch: Character) -> (Float, Float) {
      for (r, row) in keyRows.enumerated() {
        if let idx = row.firstIndex(of: ch) {
          return (keyRowX[r] + Float(row.distance(from: row.startIndex, to: idx)), Float(r))
        }
      }
      fail("Not a letter key: \(ch)")
    }
    let chars = Array(strokeKeys)
    if chars.isEmpty { fail("Golden glide case without keys") }
    let stops = chars.map { center($0) }
    var xs: [Float] = [stops[0].0]
    var ys: [Float] = [stops[0].1]
    var times: [Float] = [0]
    var time: Float = 0
    for i in 1..<stops.count {
      let dx = stops[i].0 - stops[i - 1].0
      let dy = stops[i].1 - stops[i - 1].1
      let dist = Float((Double(dx) * Double(dx) + Double(dy) * Double(dy)).squareRoot())
      let takes: Float = 95.0 + 45.0 * dist
      let reports = max(2, Int(floorf(takes / 12.0 + 0.5)))
      for k in 1...reports {
        let t = Float(k) / Float(reports)
        let eased = t * t * (3.0 - 2.0 * t)
        let along: Float = 0.45 * t + 0.55 * eased
        xs.append(stops[i - 1].0 + along * dx)
        ys.append(stops[i - 1].1 + along * dy)
        times.append(time + t * takes)
      }
      time += takes
    }
    let ms = times.map { Int64(1000) + Int64(floorf($0 + 0.5)) }
    return (xs, ys, ms)
  }

  static func makeCircle(
    cx: Float, cy: Float, rx: Float, ry: Float, count n: Int
  ) -> HandwritingRecognizer.Stroke {
    var xs = [Float](repeating: 0, count: n)
    var ys = [Float](repeating: 0, count: n)
    for i in 0..<n {
      let a = 2.0 * Double.pi * Double(i) / Double(n - 1)
      xs[i] = cx + Float(cos(a)) * rx
      ys[i] = cy + Float(sin(a)) * ry
    }
    return HandwritingRecognizer.Stroke(xs: xs, ys: ys, count: n)
  }

  static func hasPredDisplay(_ list: [SpacePrediction], _ display: String) -> Bool {
    return list.contains { $0.display == display }
  }

  static func noDottedCircle(_ list: [SpacePrediction]) -> Bool {
    return !list.contains { $0.display.contains("\u{25CC}") }
  }

  static func main() throws {
    // Line by line, so that what was already printed is in the log if a later check stops the run.
    _ = setvbuf(stdout, nil, _IOLBF, 0)
    guard CommandLine.arguments.count >= 2 else {
      fail("Usage: varamozhi_ios_logic_test <Tests.tsv> [<Shared/Resources> <Tests/Resources>]")
    }
    let testsTsvPath = CommandLine.arguments[1]

    // 1. Fingerprint & rule count
    let engine = VaramozhiCoreEngine.shared
    assertEq(engine.fingerprintHex, "3b330dd11c448093", "fingerprint")
    if engine.ruleCount <= 1500 { fail("ruleCount too small: \(engine.ruleCount)") }

    // 2. All 3,690 official v2 Tests.tsv cases
    try verifyOfficialV2Parity(engine: engine, testsTsvPath: testsTsvPath)

    // 3. Repositioned-cursor context & Backspace restore
    verifyCursorContextAndBackspace(engine: engine)

    // 4. Picker 26x34 matrices
    verifyPickerMatrices()

    // 5. Full 118/118 Unicode 17.0 Malayalam block coverage in BOTH 4-pane default & 3-pane number-row modes
    verifyUnicodeCoverage()

    guard CommandLine.arguments.count >= 4 else {
      print("[SKIP] Bundled model & golden checks: pass <Shared/Resources> <Tests/Resources>")
      print("ALL IOS SWIFT + C++17 LOGIC TESTS PASSED")
      return
    }
    let sharedResourcesDir = URL(fileURLWithPath: CommandLine.arguments[2])
    let testsResourcesDir = URL(fileURLWithPath: CommandLine.arguments[3])

    // 6. Key geometry, colors, and VM1 look config codes (geometry_golden.tsv: 6,430/6,430 rows)
    try verifyGeometryColorsAndLookCodes(
      geoURL: testsResourcesDir.appendingPathComponent("geometry_golden.tsv"))

    // 7. Offline Transliterator (VMT1) via MappedFile against vmt1_golden.tsv (40/40 exact parity)
    let transliterator = try verifyTransliterator(
      modelURL: sharedResourcesDir.appendingPathComponent("mozhi_translit_model.bin"),
      goldenURL: testsResourcesDir.appendingPathComponent("vmt1_golden.tsv"))

    // 8. Offline HandwritingRecognizer (VMH1) via MappedFile against hw_golden.bin (24/24 exact parity)
    try verifyHandwritingRecognizer(
      modelURL: sharedResourcesDir.appendingPathComponent("mozhi_handwriting_model.bin"),
      goldenURL: testsResourcesDir.appendingPathComponent("hw_golden.bin"))

    // 9. Offline SwipeReader (VSR1) via MappedFile smoke test
    let swipeReader = try verifySwipeReader(
      modelURL: sharedResourcesDir.appendingPathComponent("swipe_reader.bin"))

    // 10. Standalone EnglishEngine (all 7 bundled resources)
    try verifyEnglishEngine(sharedResourcesDir: sharedResourcesDir)

    // 11. Offline GlideDecoder wired identically to Android ModelFiles.java (571/571 glide + 122/122 personal)
    let decoder = try loadFullGlideDecoder(
      engine: engine,
      sharedResourcesDir: sharedResourcesDir,
      swipeReader: swipeReader,
      transliterator: transliterator)
    try verifyGlideAndPersonalGoldens(
      decoder: decoder,
      glideGoldenURL: testsResourcesDir.appendingPathComponent("glide_golden.tsv"),
      personalGoldenURL: testsResourcesDir.appendingPathComponent("personal_golden.tsv"))

    // 12. Full v2.0.0 / Android v1.65.13 shared module checks
    verifyV2SharedModules(engine: engine, decoder: decoder)

    print("ALL IOS SWIFT + C++17 LOGIC TESTS PASSED")
  }

  // MARK: - 2. Official v2 Parity

  static func verifyOfficialV2Parity(engine: VaramozhiCoreEngine, testsTsvPath: String) throws {
    let content = try String(contentsOfFile: testsTsvPath, encoding: .utf8)
    func stripLeadingApos(_ s: String) -> String {
      guard s.count >= 2, s.first == "'" else { return s }
      let second = s[s.index(after: s.startIndex)]
      if second == "-" || second == "+" || second == "=" || second == "@" || second == "'" {
        return String(s.dropFirst())
      }
      return s
    }

    var total = 0
    var failures: [String] = []
    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    for (idx, rawLine) in lines.enumerated() where idx >= 1 {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard cols.count >= 2 else { continue }
      let inp = stripLeadingApos(cols[0])
      let exp = stripLeadingApos(cols[1])
      if inp.isEmpty && exp.isEmpty { continue }
      total += 1
      let got = engine.transliterateWord(inp)
      if got != exp && failures.count < 20 {
        failures.append("row \(idx + 1): '\(inp)' -> '\(got)' (expected '\(exp)')")
      }
    }
    assertEq(total, 3690, "Tests.tsv count")
    if !failures.isEmpty { fail("Parity failures:\n\(failures.joined(separator: "\n"))") }
    assertEq(engine.transliterateWord("ndt"), "ൻഡ്", "ndt -> ൻഡ്")
    assertEq(engine.transliterateWord("ndth"), "ൻഢ്", "ndth -> ൻഢ്")
    assertEq(engine.transliterateWord("landtan"), "ലൻഡൻ", "landtan -> ലൻഡൻ")
    print("[PASS] Official v2 parity: \(total)/\(total) (fingerprint=\(engine.fingerprintHex))")
  }

  // MARK: - 3. Cursor Context & Backspace

  static func verifyCursorContextAndBackspace(engine: VaramozhiCoreEngine) {
    let cursorCases: [(ctx: String, keys: String, expect: String, interacts: Bool)] = [
      ("സ", "u", "സു", true),
      ("സ", "uu", "സൂ", true),
      ("സ", "i", "സി", true),
      ("സ", "ii", "സീ", true),
      ("സ", "a", "സാ", true),
      ("സ", "e", "സെ", true),
      ("സ", "ea", "സേ", true),
      ("സ", "ei", "സൈ", true),
      ("സ", "o", "സൊ", true),
      ("സ", "oa", "സോ", true),
      ("സ", "ou", "സൗ", true),
      ("സ", "R", "സൃ", true),
      ("സ", "`", "സ്", true),
      ("സ", "m", "സം", true),
      ("സ", "ma", "സമ", true),
      ("സ്", "u", "സു", true),
      ("സ്", "a", "സ", true),
      ("ൻ", "u", "നു", true),
      ("അ", "a", "ആ", true),
      ("സ", "k", "സക്", false),
      ("സ", "n", "സൻ", false),
      ("ഖ", "i", "ഖി", true),
      ("ഖ", "ii", "ഖീ", true),
      ("ഖ", "u", "ഖു", true),
      ("ഖ", "uu", "ഖൂ", true),
      ("ഖ", "e", "ഖെ", true),
      ("ഖ", "ea", "ഖേ", true),
      ("ഖ", "ei", "ഖൈ", true),
      ("ഖ", "o", "ഖൊ", true),
      ("ഖ", "oa", "ഖോ", true),
      ("ഖ", "ou", "ഖൗ", true),
      ("ഖ", "a", "ഖാ", true),
      ("ഖ", "R", "ഖൃ", true),
      ("ഖ", "q", "ഖ്", true),
      ("ഖ", "m", "ഖം", true),
      ("ഖ", "ma", "ഖമ", true),
      ("ഖ", "H", "ഖഃ", true),
      ("ഖ", "ilam", "ഖിലം", true),
      ("ക്ഷ", "i", "ക്ഷി", true),
      ("ൻ്റ", "e", "ൻ്റെ", true),
      ("സഖ", "i", "സഖി", true),
      ("ർ", "i", "രി", true),
      ("ർ", "a", "ര", true),
      ("ൽ", "i", "ലി", true),
      ("ൾ", "i", "ളി", true),
      ("ൺ", "i", "ണി", true),
      ("ൻ", "i", "നി", true),
      ("കാർ", "i", "കാരി", true),
      ("ഖ", "k", "ഖക്", false),
      ("ഖ", "n", "ഖൻ", false),
    ]
    for tc in cursorCases {
      let firstKey = String(tc.keys.prefix(1))
      assertEq(
        MozhiSession.interactsWithContext(engine: engine, ctx: tc.ctx, text: firstKey),
        tc.interacts,
        "interacts \(tc.ctx)+\(tc.keys)"
      )
      if tc.interacts {
        let session = MozhiSession(engine: engine)
        session.startWithContext(tc.ctx, text: firstKey)
        for ch in tc.keys.dropFirst() {
          session.append(String(ch))
        }
        assertEq(session.output, tc.expect, "reposition \(tc.ctx)+\(tc.keys)")
        for _ in tc.keys {
          if !session.backspace() { fail("expected backspace consumed for \(tc.ctx)+\(tc.keys)") }
        }
        if session.isComposing { fail("expected not composing after full backspace") }
        assertEq(session.output, tc.ctx, "backspace restore \(tc.ctx)+\(tc.keys)")
      }
    }
    print("[PASS] Repositioned-cursor context & Backspace restore: \(cursorCases.count)/\(cursorCases.count)")
  }

  // MARK: - 4. Picker Matrices

  static func verifyPickerMatrices() {
    let keys = MalayalamPickerCatalog.allKeys
    assertEq(keys.count, 26, "picker key count")
    if !keys.contains("q") || keys.contains("`") { fail("picker must contain q and not `") }
    let curatedKeys: Set<String> = ["a", "e", "i", "o", "u", "q"]
    let forbiddenClusters: Set<String> = [
      "ംബ", "ഫ്ഫ", "ർമ", "ർവ", "ദ്ഗ", "ഷ്ക", "ബ്ജ", "ക്സ", "ക്ന", "ക്മ",
      "സ്ക", "ത്ക", "ൽക", "ബ്ദ", "സ്ന", "ഷ്ണ", "ദ്മ", "ശ്മ", "സ്ത്ര", "ഷ്ട",
      "പ്ത", "സ്ത", "സ്പ", "ഷ്പ", "സ്മ",
    ]
    for key in keys {
      let matrix = MalayalamPickerCatalog.buildMatrix(for: key)
      if matrix[3][7] != nil || matrix[3][8] != nil {
        fail("\(key) [3][7..8] must be nil for 2-column cancel")
      }
      var seen = Set<String>()
      for r in 0..<4 {
        for c in 0..<9 {
          if r == 3 && c >= 7 { continue }
          guard let t = matrix[r][c] else { fail("nil tile at (\(r),\(c)) in \(key)") }
          if !t.alt.direct || t.alt.text.isEmpty {
            fail("picker tile must emit directly: \(key) \(t.alt.label)")
          }
          if !seen.insert(t.alt.label).inserted { fail("duplicate tile \(t.alt.label) in \(key)") }
          if t.alt.label.contains("\u{25CC}") { fail("dotted circle in \(t.alt.label) on \(key)") }
          if t.alt.text == "\u{0D4D}" { fail("standalone virama in \(key) picker") }
          if forbiddenClusters.contains(t.alt.label) {
            fail("disconnected/visible-virama cluster \(t.alt.label) in \(key)")
          }
          if t.shade < 0 || t.shade > 1 { fail("invalid shade \(t.shade) in \(key)") }
          if c > 0, let left = matrix[r][c - 1], !(t.shade > left.shade) {
            fail("non-increasing row shade at (\(r),\(c)) in \(key)")
          }
          if r > 0, let up = matrix[r - 1][c], !(t.shade > up.shade) {
            fail("non-increasing col shade at (\(r),\(c)) in \(key)")
          }
        }
      }
      assertEq(seen.count, 34, "\(key) unique tile count")
      if matrix[0][0]?.shade != 0 { fail("\(key) (0,0) shade != 0") }
      if abs((matrix[3][6]?.shade ?? -1) - 1) > 1e-4 { fail("\(key) (3,6) shade != 1") }
      if !curatedKeys.contains(key) {
        assertEq(matrix[3][5]?.alt.label, "\u{00A0}\u{0D47}", "\(key) pinned ee")
        assertEq(matrix[3][6]?.alt.label, "\u{00A0}\u{0D4B}", "\(key) pinned oo")
      }
    }
    let eMat = MalayalamPickerCatalog.buildMatrix(for: "e")
    assertEq(eMat[0][0]?.alt.text, "എ", "e[0][0]")
    assertEq(eMat[0][1]?.alt.text, "ഏ", "e[0][1]")
    assertEq(eMat[0][2]?.alt.text, "\u{0D46}", "e[0][2]")
    assertEq(eMat[0][3]?.alt.text, "\u{0D47}", "e[0][3]")
    let oMat = MalayalamPickerCatalog.buildMatrix(for: "o")
    assertEq(oMat[0][0]?.alt.text, "ഒ", "o[0][0]")
    assertEq(oMat[0][1]?.alt.text, "ഓ", "o[0][1]")
    assertEq(oMat[0][2]?.alt.text, "\u{0D4A}", "o[0][2]")
    assertEq(oMat[0][3]?.alt.text, "\u{0D4B}", "o[0][3]")
    let kTiles = MalayalamPickerCatalog.buildMatrix(for: "k").flatMap { $0 }.compactMap { $0 }
    guard let khaTile = kTiles.first(where: { $0.alt.label == "ഖ" }) else {
      fail("k picker missing ഖ")
    }
    assertEq(khaTile.alt.direct, true, "k picker ഖ direct")
    assertEq(khaTile.alt.text, "ഖ", "k picker ഖ text")
    let sLabels = MalayalamPickerCatalog.buildMatrix(for: "s").flatMap { $0 }.compactMap { $0?.alt.label }
    for req in ["ക്ഷ", "ശ", "ശ്ശ", "സ്റ്റ", "ശ്ച"] {
      if !sLabels.contains(req) { fail("s picker missing \(req)") }
    }
    print("[PASS] Picker matrices: 26x34 clean ligatures/attached forms, 2-col ×, unbroken gradient, strict s/ക്ഷ tier")
  }

  // MARK: - 5. Unicode 17.0 Malayalam Block Coverage (4-pane default & 3-pane number-row)

  static func verifyUnicodeCoverage() {
    let keys = MalayalamPickerCatalog.allKeys
    let reserved: Set<UInt32> = [
      0x0D0D, 0x0D11, 0x0D45, 0x0D49, 0x0D50, 0x0D51, 0x0D52, 0x0D53, 0x0D64, 0x0D65,
    ]
    for numberRow in [false, true] {
      assertEq(
        SymbolPanes.paneCount(numberRow: numberRow),
        numberRow ? 3 : 4,
        "SymbolPanes.paneCount(numberRow: \(numberRow))"
      )
      var covered = Set<UInt32>()
      for raw in SymbolPanes.allDirectPaneCharacters(numberRow: numberRow) {
        for sc in raw.unicodeScalars where sc.value >= 0x0D00 && sc.value <= 0x0D7F {
          covered.insert(sc.value)
        }
      }
      for key in keys {
        for row in MalayalamPickerCatalog.buildMatrix(for: key) {
          for tile in row {
            if let t = tile {
              for sc in t.alt.label.unicodeScalars where sc.value >= 0x0D00 && sc.value <= 0x0D7F {
                covered.insert(sc.value)
              }
            }
          }
        }
      }
      var missing: [String] = []
      for cp in UInt32(0x0D00)...UInt32(0x0D7F) where !reserved.contains(cp) {
        if !covered.contains(cp) { missing.append(String(format: "U+%04X", cp)) }
      }
      if !missing.isEmpty || covered.count != 118 {
        fail("Malayalam Unicode block coverage (numberRow=\(numberRow)): \(covered.count)/118, missing: \(missing)")
      }
    }
    assertEq(SymbolPanes.numpadRows.count, 4, "3x4 numpad row count")
    assertTrue(SymbolPanes.sym1Row2.contains("-"), "sym1Row2 includes '-'")
    assertTrue(SymbolPanes.sym1Row3.contains(":"), "sym1Row3 includes ':'")
    assertTrue(
      SymbolPanes.altsForSymbol("\\")?.contains(where: { $0.text == "|" }) == true,
      "backslash long-press includes pipe '|'"
    )
    assertEq(LookConfigCodec.defaultLatinFont, 2, "iPhone default Latin font is Noto Sans")
    assertTrue(
      SymbolPanes.altsForSymbol("\u{0D3B}")?.contains(where: { $0.text == "\u{0D3C}" }) == true,
      "vertical-bar virama long-press includes circular virama ◌഼ [U+0D3C]"
    )
    assertTrue(
      SymbolPanes.altsForSymbol("\u{2014}")?.contains(where: { $0.text == "\u{2013}" }) == true,
      "em dash long-press includes en dash"
    )
    print("[PASS] Unicode 17.0 Malayalam block coverage: 118/118 (both 4-pane default and 3-pane number-row modes)")
  }

  // MARK: - 6. Key Geometry, Colors, & VM1 Look Config Codes

  static func verifyGeometryColorsAndLookCodes(geoURL: URL) throws {
    let geoText = try String(contentsOf: geoURL, encoding: .utf8)
    var geo = KeyGeometry()
    var geoRows = 0
    var colorRows = 0
    var codeRows = 0
    var mismatches = 0
    func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) <= 0.002 }
    func hex6(_ c: UInt32) -> String { String(format: "%06X", c & 0xFFFFFF) }

    for rawLine in geoText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty || line.hasPrefix("#") { continue }
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      if cols[0] == "color" {
        guard cols.count >= 5, let f = Int(cols[1]), let t = Int(cols[2]) else {
          fail("Bad color golden line: \(line)")
        }
        let c = KeyboardColors.colorOf(family: f, tone: t)
        let ink = KeyboardColors.contrastInk(c)
        let gotC = hex6(c)
        let gotInk = hex6(ink)
        colorRows += 1
        if gotC != cols[3] || gotInk != cols[4] {
          mismatches += 1
          if mismatches <= 20 {
            print("MISMATCH color (\(f),\(t)): expected \(cols[3])/\(cols[4]), got \(gotC)/\(gotInk)")
          }
        }
      } else if cols[0] == "code" {
        guard cols.count >= 24,
              let theme = Int(cols[2]), let app = Int(cols[3]), let cap = Int(cols[4]),
              let ml = Int(cols[5]), let latin = Int(cols[6]), let bold = Int(cols[7]),
              let kh = Int(cols[8]), let rg = Int(cols[9]), let bg = Int(cols[10]),
              let gx = Int(cols[19]), let gy = Int(cols[20]), let gsc = Int(cols[21]),
              let aa = Int(cols[22]), let lw = Int(cols[23]) else {
          fail("Bad code golden line: \(line)")
        }
        codeRows += 1
        guard let res = LookConfigCodec.decodeConfig(cols[1]) else {
          mismatches += 1
          print("MISMATCH code decode nil for \(cols[1])")
          continue
        }
        let f = res.fields
        let reencoded = LookConfigCodec.encode(f)
        let ok = !res.partial && !res.newerVersion
          && reencoded == cols[1]
          && f.theme == theme && f.appearance == app && f.keycap == cap
          && f.mlFont == ml && f.latinFont == latin && (f.bold ? 1 : 0) == bold
          && f.keyHeightDp == kh && f.rowGapDp == rg && f.bottomGapDp == bg
          && hex6(f.keyColorLight) == cols[11] && hex6(f.keyColorDark) == cols[12]
          && hex6(f.bgColorLight) == cols[13] && hex6(f.bgColorDark) == cols[14]
          && hex6(f.candNearLight) == cols[15] && hex6(f.candNearDark) == cols[16]
          && hex6(f.candFarLight) == cols[17] && hex6(f.candFarDark) == cols[18]
          && f.glideX == gx && f.glideY == gy && f.glideScale == gsc
          && (f.autoAcceptGlide ? 1 : 0) == aa && (f.learnWords ? 1 : 0) == lw
        if !ok {
          mismatches += 1
          print("MISMATCH code \(cols[1]): reencoded=\(reencoded), partial=\(res.partial)")
        }
      } else {
        guard cols.count >= 14,
              let cap = Int(cols[1]), let kh = Int(cols[2]),
              let rg = Int(cols[3]), let bg = Int(cols[4]),
              let w = Float(cols[5]),
              let eCapH = Float(cols[6]), let eRowGap = Float(cols[7]),
              let eTopPad = Float(cols[8]), let eBottomGap = Float(cols[9]),
              let eSquare = Float(cols[10]), let eGlyph = Float(cols[11]),
              let eHeight = Float(cols[12]), let eMaxH = Int(cols[13]) else {
          fail("Bad geometry golden line: \(line)")
        }
        let profile: KeyGeometry.Profile = cols[0] == "iphone" ? .iphone : .android
        geo.compute(
          profile: profile, keycap: cap, keyHeightDp: kh, rowGapDp: rg, bottomGapDp: bg,
          widthPx: w, density: 1)
        let gotMaxH = geo.maxKeyHeightDp(keycap: cap, density: 1)
        geoRows += 1
        let ok = near(geo.capH, eCapH) && near(geo.rowGap, eRowGap)
          && near(geo.topPad, eTopPad) && near(geo.bottomGap, eBottomGap)
          && near(geo.square, eSquare) && near(geo.glyphBasis, eGlyph)
          && near(geo.height, eHeight) && gotMaxH == eMaxH
        if !ok {
          mismatches += 1
          if mismatches <= 20 {
            print("MISMATCH geo \(line)")
            print(String(
              format: "  actual: %.3f %.3f %.3f %.3f %.3f %.3f %.3f %d",
              geo.capH, geo.rowGap, geo.topPad, geo.bottomGap,
              geo.square, geo.glyphBasis, geo.height, gotMaxH))
          }
        }
      }
    }
    let totalRows = geoRows + colorRows + codeRows
    assertEq(totalRows, 6430, "geometry_golden.tsv row count")
    if mismatches > 0 {
      fail("Key geometry/color/code differs from Android golden file in \(mismatches) rows")
    }
    assertEq(
      LookConfigCodec.encode(.installDefault()),
      LookConfigCodec.defaultConfigCode,
      "installDefault look code"
    )
    assertEq(LookConfigCodec.encode(.wireBase()), "VM1-4HO", "wireBase look code")
    var g4 = KeyGeometry()
    var g5 = KeyGeometry()
    g4.compute(
      profile: .iphone, keycap: KeyGeometry.capRect, keyHeightDp: 46, rowGapDp: 15,
      bottomGapDp: 24, numberRow: false, widthPx: 390, density: 1)
    g5.compute(
      profile: .iphone, keycap: KeyGeometry.capRect, keyHeightDp: 46, rowGapDp: 15,
      bottomGapDp: 24, numberRow: true, widthPx: 390, density: 1)
    assertTrue(
      abs((g5.height - g4.height) - (g4.capH + g4.rowGap)) < 0.01,
      "5-row number-row geometry adds capH + rowGap"
    )
    print("[PASS] Key geometry, colors & VM1 codes match Android golden file: \(totalRows)/\(totalRows) rows (\(geoRows) geometry, \(colorRows) colors, \(codeRows) VM1 codes)")
  }

  // MARK: - 7. Transliterator VMT1

  static func verifyTransliterator(modelURL: URL, goldenURL: URL) throws -> Transliterator {
    let t0 = DispatchTime.now().uptimeNanoseconds
    let mapped = try MappedFile(contentsOf: modelURL)
    let tr = try Transliterator.load(mappedFile: mapped)
    let loadMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6

    assertTrue(tr.order >= 4 && tr.order <= 6, "VMT1 order in 4...6, got \(tr.order)")
    assertTrue(tr.vocabSize >= 256 && tr.vocabSize <= 1024, "VMT1 vocab in 256...1024, got \(tr.vocabSize)")
    var totalNodes = 0
    for k in 0..<tr.order {
      totalNodes += tr.nodeCount(k)
    }
    assertTrue(totalNodes >= 50_000, "VMT1 has >= 50k nodes, got \(totalNodes)")

    assertTrue(tr.transliterate("", maxResults: 5).isEmpty, "VMT1 empty input guard")
    assertTrue(tr.transliterate("k-ra", maxResults: 5).isEmpty, "VMT1 hyphen guard")
    assertTrue(tr.transliterate("Keralam", maxResults: 5).isEmpty, "VMT1 uppercase guard")
    assertTrue(tr.transliterate("aaaaaaaaaaaaaaaaaaaaaaaaaaaaa", maxResults: 5).isEmpty, "VMT1 overlong guard")

    let goldenText = try String(contentsOf: goldenURL, encoding: .utf8)
    var goldenTotal = 0
    var goldenMismatches = 0
    for rawLine in goldenText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty { continue }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard parts.count >= 2 else { continue }
      goldenTotal += 1
      let got = tr.transliterate(parts[0], beam: 24, maxResults: 5)
      var match = got.count == parts.count - 1
      if match {
        for i in 1..<parts.count {
          guard let colon = parts[i].lastIndex(of: ":") else {
            fail("Bad vmt1_golden entry: \(parts[i])")
          }
          let wantText = String(parts[i][..<colon])
          guard let wantCost = Int(parts[i][parts[i].index(after: colon)...]) else {
            fail("Bad vmt1_golden cost: \(parts[i])")
          }
          let h = got[i - 1]
          if !sameBytes(h.text, wantText) || h.cost16 != wantCost {
            match = false
            break
          }
        }
      }
      if !match {
        goldenMismatches += 1
        let gotStr = got.map { "\($0.text):\($0.cost16)" }.joined(separator: "\t")
        print("MISMATCH VMT1 '\(parts[0])'")
        print("  expected: \(line)")
        print("  actual:   \(parts[0])\t\(gotStr)")
      }
    }
    assertEq(goldenTotal, 40, "vmt1_golden.tsv row count")
    if goldenMismatches > 0 {
      fail("Transliterator VMT1 differs from golden file in \(goldenMismatches) of \(goldenTotal) rows")
    }
    // Verify forced alignment (`pairCost16` / `glidedCost16`) handles same-j epsilon-Malayalam
    // transitions (e.g. silent inherent vowel 'a' in "tha" -> "ത").
    let thaPair = tr.pairCost16("tha", "ത")
    let thaGlide = tr.glidedCost16("tha", "ത")
    assertTrue(thaPair > 0 && thaGlide > 0, "VMT1 pairCost16/glidedCost16('tha','ത') must align: \(thaPair)/\(thaGlide)")
    print(String(
      format: "[PASS] Transliterator VMT1 matches golden file: %d/%d exact (order=%d, vocab=%d, nodes=%d, load %.1f ms)",
      goldenTotal, goldenTotal, tr.order, tr.vocabSize, totalNodes, loadMs))
    return tr
  }

  // MARK: - 8. HandwritingRecognizer VMH1

  static func verifyHandwritingRecognizer(modelURL: URL, goldenURL: URL) throws {
    let t0 = DispatchTime.now().uptimeNanoseconds
    let mapped = try MappedFile(contentsOf: modelURL)
    let rec = try HandwritingRecognizer.load(mappedFile: mapped)
    let loadMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6

    assertTrue(rec.classCount >= 300, "VMH1 expected >= 300 classes, got \(rec.classCount)")
    assertEq(rec.embeddingDim, 128, "VMH1 embeddingDim")

    var hasTha = false
    var hasKsha = false
    var hasNta = false
    for i in 0..<rec.classCount {
      let t = rec.classText(i)
      if t == "ഠ" {
        hasTha = true
        assertEq(rec.classHint(i), "ttha", "ഠ hint")
      } else if t == "ക്ഷ" {
        hasKsha = true
        assertEq(rec.classHint(i), "ksha", "ക്ഷ hint")
      } else if t == "ൻ്റ" {
        hasNta = true
        assertEq(rec.classHint(i), "nta", "ൻ്റ hint")
      }
    }
    assertTrue(hasTha && hasKsha && hasNta, "VMH1 core classes (ഠ/ക്ഷ/ൻ്റ) present")

    let goldenMapped = try MappedFile(contentsOf: goldenURL)
    var cursor = BinaryCursor(file: goldenMapped)
    let magic = try cursor.readI32()
    assertEq(magic, 0x47484D56, "hw_golden.bin VMHG magic")
    let goldenTotal = Int(try cursor.readI32())
    assertEq(goldenTotal, 24, "hw_golden.bin case count")

    var img = [Float](repeating: 0, count: HandwritingRecognizer.inW * HandwritingRecognizer.inH)
    var logits = [Float](repeating: 0, count: rec.classCount)
    var emb = [Float](repeating: 0, count: rec.embeddingDim)
    var goldenMatches = 0
    var maxLogitDiff: Float = 0
    var maxEmbDiff: Float = 0
    for i in 0..<goldenTotal {
      for p in 0..<img.count {
        img[p] = try cursor.readF32()
      }
      let wantBest = Int(try cursor.readU16())
      let wantLogit = try cursor.readF32()
      let wantEmb0 = try cursor.readF32()
      rec.forwardRaw(img, logitsOut: &logits, embOut: &emb)
      var gotBest = 0
      for c in 1..<logits.count {
        if logits[c] > logits[gotBest] { gotBest = c }
      }
      if gotBest == wantBest {
        goldenMatches += 1
      } else {
        print("MISMATCH VMH1 case \(i): expected class \(wantBest) (\(rec.classText(wantBest))), got \(gotBest) (\(rec.classText(gotBest)))")
      }
      maxLogitDiff = max(maxLogitDiff, abs(logits[wantBest] - wantLogit))
      maxEmbDiff = max(maxEmbDiff, abs(emb[0] - wantEmb0))
    }
    assertEq(goldenMatches, goldenTotal, "VMH1 golden argmax parity")
    assertTrue(maxLogitDiff < 1e-3, "VMH1 maxLogitDiff < 1e-3, got \(maxLogitDiff)")
    assertTrue(maxEmbDiff < 1e-3, "VMH1 maxEmbDiff < 1e-3, got \(maxEmbDiff)")

    // Smoke check: circle recognition, context reranking (ഠ at word start vs ം after മലയാള),
    // and HandwritingPersonal prototype serialization & boost.
    let circle = makeCircle(cx: 200, cy: 120, rx: 52, ry: 56, count: 40)
    let atStart = rec.recognize([circle], trimFirstLeadIn: false, leftContext: "", personal: nil, maxResults: 8)
    assertTrue(!atStart.isEmpty && atStart.candidates[0].text == "ഠ", "circle at start ranks ഠ #1")
    let afterCons = rec.recognize([circle], trimFirstLeadIn: false, leftContext: "മലയാള", personal: nil, maxResults: 8)
    assertTrue(
      !afterCons.isEmpty
        && (afterCons.candidates[0].text == "\u{0D02}"
          || (afterCons.candidates.count > 1 && afterCons.candidates[1].text == "\u{0D02}")),
      "circle after മലയാള ranks ം in top-2"
    )
    if let circleEmb = atStart.embedding {
      let hp = HandwritingPersonal()
      assertTrue(hp.observe("റ", embedding: circleEmb) && hp.size == 1, "HandwritingPersonal observe")
      let restored = HandwritingPersonal.fromBytes(hp.toBytes())
      assertEq(restored.size, 1, "HandwritingPersonal round-trip")
      let boosted = rec.recognize([circle], trimFirstLeadIn: false, leftContext: "", personal: restored, maxResults: 5)
      assertTrue(!boosted.isEmpty && boosted.candidates[0].text == "റ", "HandwritingPersonal lifts taught class to #1")
    } else {
      fail("VMH1 circle recognition returned nil embedding")
    }

    print(String(
      format: "[PASS] Handwriting recognizer VMH1 matches golden file: %d/%d exact (classes=%d, maxLogitDiff=%.5f, maxEmbDiff=%.5f, load %.1f ms)",
      goldenMatches, goldenTotal, rec.classCount, maxLogitDiff, maxEmbDiff, loadMs))
  }

  // MARK: - 9. SwipeReader VSR1 Smoke Test

  static func verifySwipeReader(modelURL: URL) throws -> SwipeReader {
    let t0 = DispatchTime.now().uptimeNanoseconds
    let mapped = try MappedFile(contentsOf: modelURL)
    let reader = try SwipeReader.load(mappedFile: mapped)
    let loadMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6

    var keyX = [Float](repeating: 0, count: 26)
    var keyY = [Float](repeating: 0, count: 26)
    var keyValid = [Bool](repeating: false, count: 26)
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let xOffsets: [Float] = [0.5, 1.0, 2.0]
    for r in 0..<rows.count {
      var col = 0
      for b in rows[r].utf8 {
        let idx = Int(b - 97)
        keyX[idx] = xOffsets[r] + Float(col)
        keyY[idx] = Float(r)
        keyValid[idx] = true
        col += 1
      }
    }
    let sw = testSwipe("keralam")
    let reading = reader.read(
      xs: sw.xs, ys: sw.ys, ms: sw.ms, count: sw.xs.count,
      keyX: keyX, keyY: keyY, keyValid: keyValid)
    assertTrue(reading.steps > 0, "SwipeReader produced > 0 steps")
    assertTrue(!reading.plain.isEmpty, "SwipeReader produced non-empty plain reading")
    let kIdx = Int(UInt8(ascii: "k") - 97)
    let mIdx = Int(UInt8(ascii: "m") - 97)
    assertTrue(reading.opens[kIdx] > 0.1, "SwipeReader opens on 'k', got \(reading.opens[kIdx])")
    assertTrue(reading.closes[mIdx] > 0.1, "SwipeReader closes on 'm', got \(reading.closes[mIdx])")
    assertTrue(reading.seen != 0, "SwipeReader seen bitmask non-zero")
    let loadMsStr = String(format: "%.1f", loadMs)
    print(
      "[PASS] SwipeReader VSR1 smoke test: loaded via mmap (\(loadMsStr) ms), 'keralam' -> steps=\(reading.steps), plain='\(reading.plain)'"
    )
    return reader
  }

  // MARK: - 10. Standalone EnglishEngine (7 Resources)

  static func verifyEnglishEngine(sharedResourcesDir: URL) throws {
    let t0 = DispatchTime.now().uptimeNanoseconds
    let ee = EnglishEngine()
    try ee.loadGlideWords(contentsOf: sharedResourcesDir.appendingPathComponent("english_glide_words.txt"))
    try ee.loadCommonWords(contentsOf: sharedResourcesDir.appendingPathComponent("english_common_words.txt"))
    try ee.loadBigrams(contentsOf: sharedResourcesDir.appendingPathComponent("english_bigrams.tsv"))
    try ee.loadPronunciations(contentsOf: sharedResourcesDir.appendingPathComponent("english_pronunciations.tsv"))
    try ee.loadAbbreviations(contentsOf: sharedResourcesDir.appendingPathComponent("abbreviations.txt"))
    try ee.loadSpellWords(contentsOf: sharedResourcesDir.appendingPathComponent("english_spell_words.txt"))
    let quietMapped = try MappedFile(
      contentsOf: sharedResourcesDir.appendingPathComponent("english_quiet_words.bin"))
    try ee.loadQuietWords(from: quietMapped)
    let loadMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6

    assertTrue(ee.isReady && ee.isSpellLoaded, "EnglishEngine ready with extended spell tier")
    assertTrue(ee.isKnownSpelling("ibuprofen"), "ibuprofen in extended spell tier")
    assertTrue(!ee.contains("ibuprofen"), "ibuprofen kept out of core contains()")
    let ibuFixes = ee.correctSpelling("ibuprophen", rawKeys: "ibuprophen", maxResults: 3)
    assertTrue(
      ibuFixes.contains(where: { $0.word == "ibuprofen" }),
      "EnglishEngine corrects ibuprophen -> ibuprofen, got \(ibuFixes.map(\.word))"
    )
    let ibuPrefix = ee.completePrefix("ibupr", rawKeys: "ibupr", maxResults: 5)
    assertTrue(
      ibuPrefix.contains(where: { $0.word == "ibuprofen" }),
      "EnglishEngine completes ibupr -> ibuprofen"
    )
    assertTrue(
      ee.contains("downloadable") && ee.isKnownSpelling("downloadable"),
      "EnglishEngine contains downloadable"
    )
    assertTrue(ee.bigramBonus16(prevWord: "a", nextWord: "lot") > 0, "EnglishEngine bigram 'a lot'")
    assertTrue(
      ee.bigramBonus16(prevWord: "good", nextWord: "morning") > 0,
      "EnglishEngine bigram 'good morning'"
    )
    assertTrue(!ee.predictNext("good", maxResults: 8).isEmpty, "EnglishEngine predictNext('good')")
    let dontCompletions = ee.completePrefix("dont", rawKeys: "dont", maxResults: 5)
    assertTrue(
      dontCompletions.contains(where: { $0.word == "don't" }),
      "EnglishEngine contraction completion dont -> don't"
    )
    assertEq(ee.contractionPeer("its"), "it's", "EnglishEngine contractionPeer its -> it's")
    assertTrue(
      ee.isAbbreviation("bjp") && ee.isAbbreviation("pdf") && ee.isAbbreviation("cpm"),
      "EnglishEngine abbreviations (bjp/pdf/cpm)"
    )
    assertTrue(ee.abbreviationCost("bjp") != nil, "EnglishEngine abbreviationCost('bjp')")
    assertEq(ee.pronounced("able"), "ഏബിൾ", "EnglishEngine pronunciation able -> ഏബിൾ")
    assertTrue(
      ee.isQuietWord("jam") && !ee.isQuietWord("the")
        && ee.correctSpelling("jam", rawKeys: "jam", maxResults: 3).isEmpty,
      "EnglishEngine quiet word 'jam' suppresses spurious correction"
    )
    print(String(
      format: "[PASS] EnglishEngine (7 bundled resources, load %.0f ms): ibuprophen->ibuprofen, downloadable, bigrams, contractions, acronyms, quiet words",
      loadMs))
  }

  // MARK: - 11. Full GlideDecoder Collaborator Wiring + Golden Suites

  static func loadFullGlideDecoder(
    engine: VaramozhiCoreEngine,
    sharedResourcesDir: URL,
    swipeReader: SwipeReader,
    transliterator: Transliterator
  ) throws -> GlideDecoder {
    let glideMapped = try MappedFile(
      contentsOf: sharedResourcesDir.appendingPathComponent("mozhi_glide_model.bin"))
    let dec = try GlideDecoder.load(mappedFile: glideMapped)
    dec.setMozhiReader { raw in engine.transliterateWord(raw) }
    dec.setSwipeReader(swipeReader)
    dec.setTransliterator(transliterator)
    try dec.loadEnglishWords(contentsOf: sharedResourcesDir.appendingPathComponent("english_glide_words.txt"))
    try dec.loadCommonEnglishWords(contentsOf: sharedResourcesDir.appendingPathComponent("english_common_words.txt"))
    try dec.loadEnglishBigrams(contentsOf: sharedResourcesDir.appendingPathComponent("english_bigrams.tsv"))
    try dec.loadPronunciations(contentsOf: sharedResourcesDir.appendingPathComponent("english_pronunciations.tsv"))
    try dec.loadAbbreviations(contentsOf: sharedResourcesDir.appendingPathComponent("abbreviations.txt"))
    try dec.loadSpellEnglishWords(contentsOf: sharedResourcesDir.appendingPathComponent("english_spell_words.txt"))
    let quietMapped = try MappedFile(
      contentsOf: sharedResourcesDir.appendingPathComponent("english_quiet_words.bin"))
    try dec.englishEngine().loadQuietWords(from: quietMapped)
    let spellings = try Spellings.load(
      contentsOf: sharedResourcesDir.appendingPathComponent("mozhi_spellings.tsv"))
    dec.setSpellings(spellings)
    return dec
  }

  static func verifyGlideAndPersonalGoldens(
    decoder dec: GlideDecoder,
    glideGoldenURL: URL,
    personalGoldenURL: URL
  ) throws {
    if dec.wordCount < 50000 { fail("Glide model has too few words: \(dec.wordCount)") }
    if dec.templateCount < 100000 {
      fail("Glide model has too few glide spellings: \(dec.templateCount)")
    }
    if dec.unitCount < 500 { fail("Glide model has too few spelling units: \(dec.unitCount)") }
    if dec.ngramCount < 100000 { fail("Glide model has too few n-grams: \(dec.ngramCount)") }
    if dec.subwordVocabCount != 4096 {
      fail("Glide model unexpected subword vocab: \(dec.subwordVocabCount)")
    }
    if dec.subwordNgramCount < 100000 {
      fail("Glide model has too few subword n-grams: \(dec.subwordNgramCount)")
    }

    var laterReport: [String] = []
    func reportMismatch(_ atOnce: Bool, _ what: String, _ expected: String, _ actual: String) {
      let report = ["MISMATCH \(what)", "  expected: \(expected)", "  actual:   \(actual)"]
      if atOnce {
        for line in report { print(line) }
      } else {
        laterReport.append(contentsOf: report)
      }
    }

    func decodeLists(_ strokeKeys: String, _ left: String, _ chunking: Bool) -> [String] {
      let sw = testSwipe(strokeKeys)
      let got = dec.decode(
        xs: sw.xs, ys: sw.ys, ms: sw.ms, count: sw.xs.count,
        left: left, chunking: chunking, maxResults: 24)
      let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
      let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
        .joined(separator: "|")
      return [got.preferJoin ? "1" : "0", gotSpace, gotJoin, got.autoAccept ? "1" : "0"]
    }

    // 11a. glide_golden.tsv (571 strokes)
    let golden = try String(contentsOf: glideGoldenURL, encoding: .utf8)
    var goldenCases = 0
    var goldenMismatches = 0
    var decodeMs: [Double] = []
    for rawLine in golden.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty || line.hasPrefix("#") { continue }
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard cols.count >= 6 else { fail("Bad golden glide line: \(line)") }
      let strokeKeys = cols[0]
      let left = cols[1]
      let sw = testSwipe(strokeKeys)
      let decodeStart = DispatchTime.now().uptimeNanoseconds
      let got = dec.decode(
        xs: sw.xs, ys: sw.ys, ms: sw.ms, count: sw.xs.count,
        left: left, chunking: cols[2] == "1", maxResults: 24)
      decodeMs.append(Double(DispatchTime.now().uptimeNanoseconds - decodeStart) / 1e6)
      let gotDefault = got.preferJoin ? "1" : "0"
      let gotAuto = got.autoAccept ? "1" : "0"
      let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
      let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
        .joined(separator: "|")
      goldenCases += 1
      let sameDefault = gotDefault == cols[3]
      let sameSpace = sameBytes(gotSpace, cols[4])
      let sameJoin = sameBytes(gotJoin, cols[5])
      let sameAuto = cols.count < 7 || gotAuto == cols[6]
      if !(sameDefault && sameSpace && sameJoin && sameAuto) {
        goldenMismatches += 1
        let expAuto = cols.count >= 7 ? cols[6] : "-"
        reportMismatch(
          goldenMismatches <= 12,
          "glide '\(strokeKeys)' after '\(left)' (chunking=\(cols[2]))",
          "continue=\(cols[3]) auto=\(expAuto) new=[\(cols[4])] join=[\(cols[5])]",
          "continue=\(gotDefault) auto=\(gotAuto) new=[\(gotSpace)] join=[\(gotJoin)]")
      }
    }
    assertEq(goldenCases, 571, "glide_golden.tsv stroke count")
    if goldenMismatches > 0 {
      fputs(
        "FAIL: Glide decoder differs from the Android golden file in \(goldenMismatches) of \(goldenCases) strokes\n",
        stderr)
    }

    // 11b. personal_golden.tsv (122 data lines / 123 total lines)
    let personalText = try String(contentsOf: personalGoldenURL, encoding: .utf8)
    var personalLines = 0
    var personalStrokes = 0
    var personalMismatches = 0

    func personalMismatch(_ what: String, _ expected: String, _ actual: String) {
      personalMismatches += 1
      reportMismatch(personalMismatches <= 7, "owner's words: \(what)", expected, actual)
    }

    func fnv(_ text: String) -> String {
      var h: UInt64 = 0xcbf29ce484222325
      for c in text.utf16 {
        h ^= UInt64(c & 0xFF)
        h = h &* 0x100000001b3
        h ^= UInt64((c >> 8) & 0xFF)
        h = h &* 0x100000001b3
      }
      return String(h, radix: 16)
    }

    func numberedWord(_ i: Int) -> String {
      var units: [UInt16] = [0x0D24]
      for digit in String(i).utf8 {
        units.append(0x0D15 + UInt16(digit - 48))
      }
      return String(decoding: units, as: UTF16.self)
    }

    let plainStrokes = ["ente", "car"]
    let plainBefore = plainStrokes.map { decodeLists($0, "", false) }

    let mine = GlidePersonal()
    var lastDay = 0
    var wordsVersion = -1
    var sawSaved = false
    var sawMany = false
    for rawLine in personalText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty || line.hasPrefix("#") { continue }
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      personalLines += 1
      switch cols[0] {
      case "P":
        guard cols.count >= 5, let weight = Int(cols[3]), let day = Int(cols[4]) else {
          fail("Bad P line in personal_golden.tsv: \(line)")
        }
        lastDay = day
        if !mine.learn(cols[1], typed: cols[2], weight: weight, day: day) {
          personalMismatch("learning '\(cols[1])' typed as '\(cols[2])'", "learned", "not learned")
        }
      case "PB":
        guard cols.count >= 6, let weight = Int(cols[4]), let day = Int(cols[5]) else {
          fail("Bad PB line in personal_golden.tsv: \(line)")
        }
        lastDay = day
        if !mine.learn(cols[1], prevWord: cols[2], typed: cols[3], weight: weight, day: day) {
          personalMismatch("learning '\(cols[1])' after '\(cols[2])'", "learned", "not learned")
        }
      case "PC":
        guard cols.count >= 5, let weight = Int(cols[3]), let day = Int(cols[4]) else {
          fail("Bad PC line in personal_golden.tsv: \(line)")
        }
        lastDay = day
        if !mine.learnChunk(cols[1], chunk: cols[2], weight: weight, day: day) {
          personalMismatch("learning chunk '\(cols[2])' after '\(cols[1])'", "learned", "not learned")
        }
      case "K":
        guard cols.count >= 3 else { fail("Bad K line: \(line)") }
        let gotKeys = GlidePersonal.glideKeys(cols[1])
        if !sameBytes(gotKeys, cols[2]) {
          personalMismatch("keys of '\(cols[1])'", "'\(cols[2])'", "'\(gotKeys)'")
        }
      case "L":
        guard cols.count >= 3 else { fail("Bad L line: \(line)") }
        let gotLearnable = GlidePersonal.isLearnable(cols[1]) ? "1" : "0"
        if gotLearnable != cols[2] {
          personalMismatch("whether '\(cols[1])' is learnable", cols[2], gotLearnable)
        }
      case "C":
        guard cols.count >= 3, let count = Int(cols[1]) else { fail("Bad C line: \(line)") }
        let gotCost = String(GlidePersonal.costOfCount(count))
        if gotCost != cols[2] {
          personalMismatch("cost of a word used \(count) times", cols[2], gotCost)
        }
      case "S":
        guard cols.count >= 3 else { fail("Bad S line: \(line)") }
        sawSaved = true
        let unlearnable: [(String, String)] = [
          ("a", "a"), ("ക", "k"), ("ക്\u{200C}ര", "k-ra"), ("൧൨", "12"),
        ]
        for (text, typed) in unlearnable {
          if mine.learn(text, typed: typed, weight: 1, day: lastDay) {
            personalMismatch("learning '\(text)'", "not learned", "learned")
          }
        }
        let saved = mine.serialize()
        let wantSaved = "size=\(cols[1]) checksum=\(cols[2])"
        let gotSaved = "size=\(mine.size) checksum=\(fnv(saved))"
        if gotSaved != wantSaved {
          personalMismatch("the words as they are saved", wantSaved, gotSaved)
        }
        let again = GlidePersonal.parse(saved)
        if !(sameBytes(again.serialize(), saved) && again.size == mine.size) {
          personalMismatch("saved words read back", "same \(mine.size) words", "\(again.size) words")
        }
        if GlidePersonal.parse("not a word file").size != 0 {
          personalMismatch("invalid file header", "0 words", "non-zero")
        }
        let brokenText: String = saved + "broken line\nx\ty\t0\t1\n"
        if GlidePersonal.parse(brokenText).size != mine.size {
          personalMismatch("saved words with broken trailing lines", "\(mine.size) words", "mismatch")
        }
        let fromV1 = GlidePersonal.parse("VMP1\nഷിജുമോൻ\tshijumon\t2\t20000\n")
        if fromV1.size != 1 || fromV1.clusterCount == 0 {
          personalMismatch("legacy VMP1 parse with cluster backfill", "1 word and >=1 cluster", "\(fromV1.size)/\(fromV1.clusterCount)")
        }
      case "E":
        guard cols.count >= 3 else { fail("Bad E line: \(line)") }
        sawMany = true
        let many = GlidePersonal()
        for i in 0..<(GlidePersonal.maxWords + 400) {
          _ = many.learn(numberedWord(i), typed: "", weight: 1 + (i % 3), day: 100 + (i % 7))
        }
        let wantMany = "size=\(cols[1]) checksum=\(cols[2])"
        let gotMany = "size=\(many.size) checksum=\(fnv(many.serialize()))"
        if gotMany != wantMany {
          personalMismatch("more words than store holds", wantMany, gotMany)
        }
      case "D":
        guard cols.count >= 7, !cols[1].isEmpty else { fail("Bad D line: \(line)") }
        if mine.version != wordsVersion {
          dec.setPersonal(mine.snapshot())
          wordsVersion = mine.version
        }
        let got = decodeLists(cols[1], cols[2], cols[3] == "1")
        personalStrokes += 1
        let sameAuto = cols.count < 8 || got[3] == cols[7]
        if !(got[0] == cols[4] && sameBytes(got[1], cols[5]) && sameBytes(got[2], cols[6]) && sameAuto) {
          let expAuto = cols.count >= 8 ? cols[7] : "-"
          personalMismatch(
            "glide '\(cols[1])' after '\(cols[2])' (chunking=\(cols[3]))",
            "continue=\(cols[4]) auto=\(expAuto) new=[\(cols[5])] join=[\(cols[6])]",
            "continue=\(got[0]) auto=\(got[3]) new=[\(got[1])] join=[\(got[2])]")
        }
      default:
        fail("Unknown kind of line in personal_golden.tsv: \(line)")
      }
    }
    assertEq(personalLines, 122, "personal_golden.tsv data line count (123 lines with header)")
    assertTrue(sawSaved && sawMany && personalStrokes > 0, "personal_golden.tsv has S, E, and D lines")

    dec.setPersonal(GlidePersonal.Snapshot.empty)
    for i in 0..<plainStrokes.count {
      let before = plainBefore[i]
      let after = decodeLists(plainStrokes[i], "", false)
      if !(after[0] == before[0] && sameBytes(after[1], before[1]) && sameBytes(after[2], before[2])) {
        personalMismatch(
          "glide '\(plainStrokes[i])' once forgotten",
          "continue=\(before[0]) new=[\(before[1])] join=[\(before[2])]",
          "continue=\(after[0]) new=[\(after[1])] join=[\(after[2])]")
      }
    }

    if personalMismatches > 0 {
      fputs(
        "FAIL: Owner's words differ from Android golden file in \(personalMismatches) checks (\(personalLines) lines)\n",
        stderr)
    }
    if goldenMismatches > 0 || personalMismatches > 0 {
      for line in laterReport { print(line) }
      exit(1)
    }

    let sortedMs = decodeMs.sorted()
    let timing = String(
      format: "per stroke median %.2f ms, p95 %.2f ms, max %.2f ms",
      sortedMs[sortedMs.count / 2],
      sortedMs[min(sortedMs.count - 1, sortedMs.count * 95 / 100)],
      sortedMs[sortedMs.count - 1])
    let modelSize = "words=\(dec.wordCount), spellings=\(dec.templateCount), units=\(dec.unitCount), subwords=\(dec.subwordVocabCount), sw-ngrams=\(dec.subwordNgramCount)"
    print("[PASS] Glide decoder matches Android golden files: \(goldenCases)/\(goldenCases) strokes, owner's words \(personalLines)/\(personalLines) lines (\(personalStrokes) strokes) (\(modelSize), n-grams=\(dec.ngramCount); \(timing))")
  }

  // MARK: - 12. v2.0.0 / Android v1.65.13 Shared Modules

  static func verifyV2SharedModules(engine: VaramozhiCoreEngine, decoder dec: GlideDecoder) {
    // 12a. ezhutha modal completions (എഴുതണം, +ണം, +ണോ, +ണമെന്ന്, +ണമല്ലോ, +ണില്ല)
    let ezhA = dec.suggestForTap(
      leftBeforeCursor: "എഴുത", rawMozhiKeys: "ezhutha",
      tapX: nil, tapY: nil, tapCount: 0, wordGoesOn: false,
      maxResults: GlideDecoder.maxSpacePredictions, eagerAutofill: true)
    let namIdx = ezhA.firstIndex(where: { $0.display == "+ണം" }) ?? -1
    assertTrue(namIdx >= 0 && namIdx < 10 && noDottedCircle(ezhA), "ezhutha surfaces +ണം in top 10")
    for want in ["+ണോ", "+ണമെന്ന്", "+ണമല്ലോ", "+ണില്ല"] {
      assertTrue(hasPredDisplay(ezhA, want), "ezhutha surfaces modal continuation \(want)")
    }
    let ezhLower = dec.suggestForTap(
      leftBeforeCursor: "എഴുതൻ", rawMozhiKeys: "ezhuthan",
      tapX: nil, tapY: nil, tapCount: 0, wordGoesOn: false,
      maxResults: 24, eagerAutofill: true)
    assertTrue(hasPredDisplay(ezhLower, "എഴുതണം"), "ezhuthan finds എഴുതണം")

    // 12b. PrefixGroupClusterer: foldPickerCategory (Cat 1/2/3), collapseBarPrefixGroups, clusterSpacePredictions
    let c1Words = [
      "പടം", "പദം", "പാടാം", "പാതം", "padam", "പടങ്ങൾ", "പടത്തിൽ", "പടത്തിൻ്റെ",
      "പടത്തെ", "പാടാൻ", "പാടുന്ന", "പാടുകൾ",
    ]
    let cat1Raw = c1Words.enumerated().map { idx, w in
      SpacePrediction(
        text: w, deleteLeft: 3, attach: true, replaceWord: true, isAlternate: true,
        display: w, score: 100 + idx * 2)
    }
    let cat1Folded = PrefixGroupClusterer.foldPickerCategory(
      cat1Raw, catKind: PrefixGroupClusterer.pickerCatReplace, activePrefix: "")
    guard let padaGrp = cat1Folded.first(where: { $0.isPrefixGroup && $0.display == "പട \u{25B8}" }) else {
      fail("PrefixGroupClusterer Cat 1 missing 'പട ▸'")
    }
    assertEq(padaGrp.deleteLeft, 3, "Cat 1 പട ▸ deleteLeft")
    assertEq(padaGrp.text, "പട", "Cat 1 പട ▸ text")
    assertEq(padaGrp.groupMembers?.count ?? 0, 5, "Cat 1 പട ▸ member count")
    assertTrue(hasPredDisplay(cat1Folded, "പാട \u{25B8}"), "Cat 1 has പാട ▸")
    let expPada = PrefixGroupClusterer.expandPrefixGroup(padaGrp, currentWord: "പട")
    assertTrue(
      hasPredDisplay(expPada, "പടം") && hasPredDisplay(expPada, "പടത്തിൽ") && noDottedCircle(expPada),
      "expandPrefixGroup(പട ▸) restores leaves cleanly"
    )

    let overlapRaw = [
      SpacePrediction(text: "ിൽ", deleteLeft: 1, attach: true, display: "+ൻ്റിൽ", score: 120),
      SpacePrediction(text: "ിലെ", deleteLeft: 1, attach: true, display: "+ൻ്റിലെ", score: 122),
      SpacePrediction(text: "ിൻ്റെ", deleteLeft: 1, attach: true, display: "+ൻ്റിൻ്റെ", score: 124),
      SpacePrediction(text: "ാണ്", deleteLeft: 1, attach: true, display: "+ൻ്റാണ്", score: 126),
    ]
    let overlapFolded = PrefixGroupClusterer.foldPickerCategory(
      overlapRaw, catKind: PrefixGroupClusterer.pickerCatContinue, activePrefix: "")
    guard let ntiGrp = overlapFolded.first(where: { $0.isPrefixGroup && $0.display == "+ൻ്റി \u{25B8}" }) else {
      fail("PrefixGroupClusterer Cat 2 overlap missing '+ൻ്റി ▸'")
    }
    assertEq(ntiGrp.deleteLeft, 4, "Cat 2 overlap +ൻ്റി ▸ effective deleteLeft")

    let c3Next = [
      "ആണ്", "അല്ല", "അല്ലാതെ", "അല്ലായിരുന്നു", "അല്ലാതെയുള്ള",
      "എന്ന്", "എന്നാൽ", "എന്നാണ്", "എന്നത്",
      "അത്", "അതിൽ", "അതിൻ്റെ", "അതിനെ", "നല്ല",
    ]
    let cat3Raw = c3Next.enumerated().map { idx, w in
      SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: 110 + idx * 2)
    }
    let cat3Folded = PrefixGroupClusterer.foldPickerCategory(
      cat3Raw, catKind: PrefixGroupClusterer.pickerCatNext, activePrefix: "")
    assertTrue(
      hasPredDisplay(cat3Folded, "അല്ലാ \u{25B8}")
        && hasPredDisplay(cat3Folded, "അതി \u{25B8}")
        && hasPredDisplay(cat3Folded, "എന്ന \u{25B8}"),
      "Cat 3 folding emits അല്ലാ ▸, അതി ▸, എന്ന ▸"
    )

    let barCollapsed = PrefixGroupClusterer.collapseBarPrefixGroups(ezhA)
    assertTrue(
      barCollapsed.contains(where: { $0.isPrefixGroup && $0.text == "ണ" && $0.display == "+ണ \u{25B8}" })
        && noDottedCircle(barCollapsed),
      "collapseBarPrefixGroups emits +ണ ▸ chip for ezhutha cleanly"
    )
    let clustered = PrefixGroupClusterer.clusterSpacePredictions(cat3Raw)
    assertEq(clustered.count, cat3Raw.count, "clusterSpacePredictions preserves item count")

    // 12c. GlideCandidateTree (▸)
    let swParayane = testSwipe("parayane")
    let rNe = dec.decode(
      xs: swParayane.xs, ys: swParayane.ys, ms: swParayane.ms, count: swParayane.xs.count,
      left: "", chunking: false, maxResults: 48)
    let treeVm = GlideCandidateTree.build(rNe.space, activePrefix: "", attachMode: false)
    assertTrue(
      treeVm.folded && treeVm.pinned.count == GlideCandidateTree.pinnedTop,
      "GlideCandidateTree folds parayane with top 4 pinned"
    )
    assertTrue(
      treeVm.items.contains(where: { $0.isGroup && $0.groupPrefix == "പറയ" && $0.label.hasSuffix(GlideCandidateTree.Item.groupSuffix) }),
      "GlideCandidateTree surfaces പറയ ▸ branching group"
    )
    let mergedParaya = GlideCandidateTree.mergeForPrefix(
      existing: rNe.space, redecoded: rNe.space, prefix: "പറയ")
    assertTrue(
      !mergedParaya.isEmpty && !mergedParaya.contains(where: { $0.text == "പറയാനേ" }),
      "GlideCandidateTree.mergeForPrefix honors akshara boundaries"
    )

    // 12d. GlideSlotTuner (selectAndUpdate, uncoveredAnchors, blank empty cell)
    assertEq(GlideSlotTuner.displayOption(""), "", "blank empty cell displayOption(\"\")")
    assertEq(
      GlideSlotTuner.displayOption(GlideSlotTuner.emptyAkshara), "",
      "blank empty cell displayOption(emptyAkshara)"
    )
    let parayaneAnchor = GlideDecoder.Candidate(text: "പറയാനേ", deleteLeft: 0, attach: false, keys: "parayane")
    let neScorer = dec.createEqualizerScorer(
      leftBeforeCursor: "", replaceWord: false, replaceDeleteLeft: 0, prefixMode: false,
      typedKeys: "", strokeXs: swParayane.xs, strokeYs: swParayane.ys,
      strokeMs: swParayane.ms, strokeCount: swParayane.xs.count)
    guard let tuner = GlideSlotTuner.build(
      [parayaneAnchor], explicitAnchor: parayaneAnchor, targetOptions: 6,
      prefixAligned: false, scorer: neScorer) else {
      fail("GlideSlotTuner failed to build on പറയാനേ")
    }
    assertEq(tuner.slotCount, 4, "GlideSlotTuner slotCount")
    guard let yaIdx = tuner.options[2].firstIndex(of: "യ") else {
      fail("GlideSlotTuner missing യ in col 2")
    }
    assertTrue(tuner.selectAndUpdate(slot: 2, option: yaIdx), "GlideSlotTuner.selectAndUpdate(2, യ)")
    assertEq(tuner.options[3][1], "ണേ", "GlideSlotTuner promotes ണേ after selecting യ")

    let setCoverPool: [GlideDecoder.Candidate] = [
      GlideDecoder.Candidate(text: "പറയണേ", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പറയാനേ", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പരയാണെ", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പരയനെ", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പറഞ്ഞു", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പറഞ്ഞൂ", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പാടാം", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പടാം", deleteLeft: 0, attach: false),
      GlideDecoder.Candidate(text: "പറയുന്നത്", deleteLeft: 0, attach: false),
    ]
    guard let scCur = GlideSlotTuner.build(
      setCoverPool, explicitAnchor: setCoverPool[0], targetOptions: 6, prefixAligned: false) else {
      fail("GlideSlotTuner failed to build set-cover anchor")
    }
    let uncovered = GlideSlotTuner.uncoveredAnchors(
      setCoverPool, currentTuner: scCur, maxAnchors: 5,
      maxSlots: GlideSlotTuner.maxExplicitSlots, targetOptions: 6, prefixAligned: false)
    assertEq(uncovered.map(\.text), ["പറഞ്ഞു", "പാടാം", "പറയുന്നത്"], "GlideSlotTuner.uncoveredAnchors set-cover")

    let loneCand = GlideDecoder.Candidate(text: "പടത്തിൽ", deleteLeft: 0, attach: false)
    guard let loneTuner = GlideSlotTuner.build(
      [loneCand], explicitAnchor: loneCand, targetOptions: 6, prefixAligned: false) else {
      fail("GlideSlotTuner failed on പടത്തിൽ")
    }
    guard let emp3 = loneTuner.options[3].firstIndex(of: GlideSlotTuner.emptyAkshara) else {
      fail("GlideSlotTuner missing emptyAkshara in rightmost slot of പടത്തിൽ")
    }
    assertTrue(
      loneTuner.selectAndUpdate(slot: 3, option: emp3) && loneTuner.assembledText() == "പടത്തി",
      "GlideSlotTuner empty cell shortens പടത്തിൽ -> പടത്തി"
    )

    // 12e. FormChooser + TapReader (Auto / Mozhi / Natural)
    let afterMy = FormChooser.Lean.of(ownerLatin: 0, ownerLoan: 0, after: FormChooser.afterLatin)
    let schoolMozhi = engine.transliterateWord("school")
    let schoolAuto =
      dec.chooseTappedWord(
        keys: "school", mozhi: schoolMozhi, before: "my ", lean: afterMy,
        remembered: "school", ontoNumber: false, priority: .auto,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(schoolMozhi)
    let schoolMoz =
      dec.chooseTappedWord(
        keys: "school", mozhi: schoolMozhi, before: "my ", lean: afterMy,
        remembered: "school", ontoNumber: false, priority: .mozhi,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(schoolMozhi)
    let schoolNat =
      dec.chooseTappedWord(
        keys: "school", mozhi: schoolMozhi, before: "my ", lean: afterMy,
        remembered: "school", ontoNumber: false, priority: .natural,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(schoolMozhi)
    assertEq(schoolAuto.text, "school", "FormChooser Auto school")
    assertEq(schoolMoz.text, "സ്ചൂൽ", "FormChooser Mozhi school")
    assertEq(schoolNat.text, "സ്കൂൾ", "FormChooser Natural school")

    let neutralLean = FormChooser.Lean.of(ownerLatin: 0, ownerLoan: 0, after: FormChooser.afterOther)
    let hruswamMozhi = engine.transliterateWord("hruswam")
    let hruswamAuto =
      dec.chooseTappedWord(
        keys: "hruswam", mozhi: hruswamMozhi, before: "", lean: neutralLean,
        remembered: nil, ontoNumber: false, priority: .auto,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(hruswamMozhi)
    let hruswamMoz =
      dec.chooseTappedWord(
        keys: "hruswam", mozhi: hruswamMozhi, before: "", lean: neutralLean,
        remembered: nil, ontoNumber: false, priority: .mozhi,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(hruswamMozhi)
    let hruswamNat =
      dec.chooseTappedWord(
        keys: "hruswam", mozhi: hruswamMozhi, before: "", lean: neutralLean,
        remembered: nil, ontoNumber: false, priority: .natural,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(hruswamMozhi)
    assertEq(hruswamAuto.text, "ഹൃസ്വം", "FormChooser + TapReader Auto hruswam -> ഹൃസ്വം")
    assertEq(hruswamNat.text, "ഹൃസ്വം", "FormChooser + TapReader Natural hruswam -> ഹൃസ്വം")
    assertEq(hruswamMoz.text, hruswamMozhi, "FormChooser Mozhi hruswam stays literal")
    let readings = dec.malayalamReadings(
      keys: "hruswam", mozhi: hruswamMozhi, before: "", tapX: nil, tapY: nil, tapCount: 0)
    assertTrue(readings.contains(where: { $0.text == "ഹൃസ്വം" }), "TapReader malayalamReadings finds ഹൃസ്വം")

    // Mozhi output prominence on touch typing (ngum -> ങും in first two bar slots) & glide.
    let ngumMozhi = engine.transliterateWord("ngum")
    assertEq(ngumMozhi, "ങും", "Mozhi ngum -> ങും")
    let ngumChoice =
      dec.chooseTappedWord(
        keys: "ngum", mozhi: ngumMozhi, before: "", lean: neutralLean,
        remembered: nil, ontoNumber: false, priority: .auto,
        tapX: nil, tapY: nil, tapCount: 0) ?? FormChooser.keep(ngumMozhi)
    let ngumBar = TapBar.withReadings(
      dec.suggestForTap(
        leftBeforeCursor: ngumMozhi, rawMozhiKeys: "ngum",
        tapX: nil, tapY: nil, tapCount: 0, wordGoesOn: false, maxResults: 12),
      choice: ngumChoice,
      mozhiLen: ngumMozhi.utf16.count,
      explicitPriority: false
    ).map(\.display)
    assertTrue(
      ngumBar.count >= 3 && ngumBar.prefix(3).contains("ങും"),
      "tap ngum keeps ങും in first three bar slots, got \(ngumBar)"
    )
    // Remembered ngum -> ങും still keeps ങും at slot 0 ahead of Malayalam readings and next words.
    let ngumRemChoice = dec.chooseTappedWord(
      keys: "ngum", mozhi: ngumMozhi, before: "", lean: neutralLean,
      remembered: ngumMozhi, ontoNumber: false, priority: .auto,
      tapX: nil, tapY: nil, tapCount: 0)
    assertTrue(ngumRemChoice != nil, "remembered ngum -> ങും returns non-nil Mozhi choice")
    if let ngumRemChoice {
      let nextOnly = [
        SpacePrediction(text: "ഇടയിൽ", deleteLeft: 0, attach: false, replaceWord: false, display: "ഇടയിൽ", score: 89),
        SpacePrediction(text: "നും", deleteLeft: 0, attach: false, replaceWord: false, display: "നും", score: 84),
      ]
      let remBar = TapBar.withReadings(
        nextOnly, choice: ngumRemChoice, mozhiLen: ngumMozhi.utf16.count, explicitPriority: false
      ).map(\.display)
      assertTrue(
        remBar.count >= 3 && remBar[0] == "ങും" && remBar.prefix(4).contains("ngum")
          && !remBar.prefix(3).contains("ഇടയിൽ"),
        "remembered ngum puts ങും and its readings strictly ahead of next words, got \(remBar)"
      )
    }
    let ngumSwipe = testSwipe("ngum")
    let ngumGlide = dec.decode(
      xs: ngumSwipe.xs, ys: ngumSwipe.ys, ms: ngumSwipe.ms, count: ngumSwipe.xs.count,
      left: "", chunking: false, maxResults: 24
    )
    let ngumGlideTop2 = ngumGlide.space.prefix(2).map(\.text)
    assertTrue(
      ngumGlideTop2.contains("ങും"),
      "glide ngum offers ങും in first two candidates, got \(ngumGlide.space.prefix(6).map(\.text))"
    )

    // 12f. EditUndoStack
    let undoStack = EditUndoStack()
    assertTrue(undoStack.isEmpty && !undoStack.hasProminentTop, "fresh EditUndoStack empty")
    undoStack.push(removed: "സ്ചൂൽ", inserted: "സ്കൂൾ", prominent: true, cursorAfter: 5)
    undoStack.alsoInsertedRight(" ")
    assertTrue(undoStack.hasProminentTop && undoStack.size == 1, "EditUndoStack push & prominence")
    guard let top = undoStack.peek() else { fail("EditUndoStack peek nil") }
    assertEq(top.insertedRight, " ", "EditUndoStack alsoInsertedRight")
    assertTrue(top.matches(leftBeforeCursor: "സ്കൂൾ", currentCursor: 5), "EditUndoStack matches")
    assertTrue(!top.matches(leftBeforeCursor: "സ്കൂൾ", currentCursor: 9), "EditUndoStack rejects cursor drift")
    undoStack.clearProminence()
    assertTrue(!undoStack.hasProminentTop, "EditUndoStack clearProminence")
    assertEq(undoStack.pop()?.removed, "സ്ചൂൽ", "EditUndoStack pop")
    for i in 0..<(EditUndoStack.maxDepth + 5) {
      undoStack.push(removed: "a\(i)", inserted: "b\(i)", prominent: false, cursorAfter: -1)
    }
    assertEq(undoStack.size, EditUndoStack.maxDepth, "EditUndoStack bounded to maxDepth")

    // 12g. EmojiPickerData + EmojiSuggestions
    assertEq(EmojiPickerData.categoryCount, 8, "EmojiPickerData 8 categories")
    for cat in 0..<EmojiPickerData.categoryCount {
      assertTrue(
        !EmojiPickerData.emojisForCategory(cat, recents: []).isEmpty,
        "EmojiPickerData category \(cat) non-empty"
      )
    }
    let usage = EmojiPickerData.UsageState()
    usage.record("\u{1F525}")
    usage.record("\u{1F525}")
    usage.record("\u{1F602}")
    let usageRestored = EmojiSuggestions.loadUsageData(EmojiSuggestions.serializeUsageData(usage))
    assertEq(usageRestored.ranked(limit: 2), ["\u{1F525}", "\u{1F602}"], "Emoji usage frecency round-trip")
    let gmEmojis = EmojiSuggestions.forContext(leftBeforeCursor: "good morning", extraWord: nil, maxResults: 2)
    assertTrue(gmEmojis.contains("\u{2600}\u{FE0F}"), "EmojiSuggestions 'good morning' -> ☀️")
    let mlEmojis = EmojiSuggestions.forContext(leftBeforeCursor: "നന്ദി", extraWord: nil, maxResults: 2)
    assertTrue(mlEmojis.contains("\u{1F64F}"), "EmojiSuggestions 'നന്ദി' -> 🙏")
    assertTrue(
      !EmojiSuggestions.quickBarForField(
        emojiMode: FieldClassifier.emojiChat, leftBeforeCursor: "", recents: nil, maxResults: 6).isEmpty,
      "EmojiSuggestions chat quick bar active on empty chat box"
    )
    assertTrue(
      EmojiSuggestions.quickBarForField(
        emojiMode: FieldClassifier.emojiNone, leftBeforeCursor: "", recents: nil, maxResults: 6).isEmpty,
      "EmojiSuggestions suppressed in emojiNone field"
    )

    // 12h. PhantomHint (all 17 iOS lessons, voice permanently masked)
    assertEq(PhantomHint.count, 18, "PhantomHint total IDs")
    assertEq(PhantomHint.iosLessonCount, 17, "PhantomHint iOS lesson count")
    assertEq(PhantomHint.iosUnavailableMask, 1 << PhantomHint.voice, "PhantomHint masks voice on iOS")
    let hint = PhantomHint()
    assertTrue(!hint.isEligible(PhantomHint.voice), "PhantomHint voice never eligible on iOS")
    hint.onSessionStart(newSession: true, eligible: true)
    var seenLessons = Set<Int>()
    for _ in 0..<PhantomHint.iosLessonCount {
      let id = hint.pickForIdle(showTips: true, emptyBox: true)
      assertTrue(id != PhantomHint.none && id != PhantomHint.voice, "PhantomHint picked valid iOS lesson: \(id)")
      seenLessons.insert(id)
      hint.markShown(id)
    }
    assertEq(seenLessons.count, PhantomHint.iosLessonCount, "PhantomHint cycles through all 17 distinct iOS lessons")
    assertTrue(!seenLessons.contains(PhantomHint.voice), "PhantomHint never picks Android-only voice")
    hint.markUsed(PhantomHint.glide)
    assertTrue(hint.isEligible(PhantomHint.glide), "PhantomHint stays eligible after 1 use")
    hint.markUsed(PhantomHint.glide)
    assertTrue(!hint.isEligible(PhantomHint.glide), "PhantomHint retires after 2 uses")
    hint.markDismissed(PhantomHint.handwrite)
    assertTrue(hint.isDismissed(PhantomHint.handwrite) && !hint.isEligible(PhantomHint.handwrite), "PhantomHint dismiss")
    let savedHint = hint.serialize()
    let restoredHint = PhantomHint()
    restoredHint.load(savedHint)
    assertEq(restoredHint.serialize(), savedHint, "PhantomHint VPH5 serialize/load round-trip")

    // 12i. FieldClassifier (password, URL, email, numeric, search, chat, prose)
    let pPass = FieldClassifier.classify(isSecureTextEntry: true)
    assertTrue(
      pPass.kind == .password && pPass.shouldBypassTransliteration
        && !pPass.allowLearning && pPass.emojiMode == FieldClassifier.emojiNone,
      "FieldClassifier password"
    )
    let pUrl = FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeURL)
    assertTrue(
      pUrl.kind == .url && pUrl.bypassKind == FieldClassifier.bypassURI
        && pUrl.shouldBypassTransliteration && !pUrl.allowLearning,
      "FieldClassifier URL"
    )
    let pEmail = FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeEmailAddress)
    assertTrue(
      pEmail.kind == .email && pEmail.bypassKind == FieldClassifier.bypassEmail
        && pEmail.shouldBypassTransliteration && !pEmail.allowLearning,
      "FieldClassifier email"
    )
    let pNum = FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeNumberPad)
    assertTrue(
      pNum.kind == .numeric && pNum.isNumeric && pNum.shouldBypassTransliteration && !pNum.allowLearning,
      "FieldClassifier numeric"
    )
    let pSearch = FieldClassifier.classify(
      keyboardTypeRaw: FieldClassifier.keyboardTypeWebSearch,
      returnKeyTypeRaw: ReturnAction.search.rawValue)
    assertTrue(
      pSearch.kind == .search && pSearch.isSearch && !pSearch.shouldBypassTransliteration
        && pSearch.emojiMode == FieldClassifier.emojiNone && pSearch.priorLatin16 < 0,
      "FieldClassifier search"
    )
    let pChat = FieldClassifier.classify(returnKeyTypeRaw: ReturnAction.send.rawValue)
    assertTrue(
      pChat.kind == .chat && pChat.emojiMode == FieldClassifier.emojiChat
        && pChat.allowLearning && pChat.priorLatin16 == 0,
      "FieldClassifier chat"
    )
    let pProse = FieldClassifier.classify()
    assertTrue(
      pProse.kind == .prose && pProse.emojiMode == FieldClassifier.emojiContextual && pProse.allowLearning,
      "FieldClassifier prose"
    )

    print("[PASS] v2.0.0 shared modules: ezhutha modals, PrefixGroupClusterer, GlideCandidateTree, GlideSlotTuner, FormChooser/TapReader, EditUndoStack, Emoji, PhantomHint (17 iOS lessons), FieldClassifier")
  }
}
