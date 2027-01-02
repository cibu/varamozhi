import XCTest
@testable import VaramozhiKeyboardApp

final class VaramozhiKeyboardTests: XCTestCase {

  // MARK: - Resource & Swipe Helpers

  private func locateResource(
    _ name: String, withExtension ext: String, in bundle: Bundle
  ) -> URL? {
    return bundle.url(forResource: name, withExtension: ext)
      ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "Resources")
  }

  private func appResource(_ name: String, withExtension ext: String) throws -> URL {
    return try XCTUnwrap(
      locateResource(name, withExtension: ext, in: .main)
        ?? locateResource(name, withExtension: ext, in: Bundle(for: type(of: self))),
      "Bundled app resource \(name).\(ext) missing"
    )
  }

  private func testResource(_ name: String, withExtension ext: String) throws -> URL {
    return try XCTUnwrap(
      locateResource(name, withExtension: ext, in: Bundle(for: type(of: self)))
        ?? locateResource(name, withExtension: ext, in: .main),
      "Bundled test resource \(name).\(ext) missing"
    )
  }

  private func loadFullGlideDecoder() throws -> GlideDecoder {
    let glideMapped = try MappedFile(contentsOf: try appResource("mozhi_glide_model", withExtension: "bin"))
    let dec = try GlideDecoder.load(mappedFile: glideMapped)
    let engine = VaramozhiCoreEngine.shared
    dec.setMozhiReader { raw in engine.transliterateWord(raw) }
    let swipeMapped = try MappedFile(contentsOf: try appResource("swipe_reader", withExtension: "bin"))
    dec.setSwipeReader(try SwipeReader.load(mappedFile: swipeMapped))
    let translitMapped = try MappedFile(contentsOf: try appResource("mozhi_translit_model", withExtension: "bin"))
    dec.setTransliterator(try Transliterator.load(mappedFile: translitMapped))
    try dec.loadEnglishWords(contentsOf: try appResource("english_glide_words", withExtension: "txt"))
    try dec.loadCommonEnglishWords(contentsOf: try appResource("english_common_words", withExtension: "txt"))
    try dec.loadEnglishBigrams(contentsOf: try appResource("english_bigrams", withExtension: "tsv"))
    try dec.loadPronunciations(contentsOf: try appResource("english_pronunciations", withExtension: "tsv"))
    try dec.loadAbbreviations(contentsOf: try appResource("abbreviations", withExtension: "txt"))
    try dec.loadSpellEnglishWords(contentsOf: try appResource("english_spell_words", withExtension: "txt"))
    let quietMapped = try MappedFile(contentsOf: try appResource("english_quiet_words", withExtension: "bin"))
    try dec.englishEngine().loadQuietWords(from: quietMapped)
    dec.setSpellings(try Spellings.load(contentsOf: try appResource("mozhi_spellings", withExtension: "tsv")))
    return dec
  }

  private static let glideKeyRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
  private static let glideKeyRowX: [Float] = [0.5, 1.0, 2.0]

  private static func glideKeyCenter(_ ch: Character) -> (Float, Float) {
    for (r, row) in glideKeyRows.enumerated() {
      if let idx = row.firstIndex(of: ch) {
        return (glideKeyRowX[r] + Float(row.distance(from: row.startIndex, to: idx)), Float(r))
      }
    }
    XCTFail("Not a letter key: \(ch)")
    return (0, 0)
  }

  /// Exact port of Android `TestSwipe.over(keys)` (12 ms eased touch points starting at 1000 ms).
  private static func testSwipe(_ strokeKeys: String) -> (xs: [Float], ys: [Float], ms: [Int64]) {
    let chars = Array(strokeKeys)
    guard !chars.isEmpty else { return ([], [], []) }
    let stops = chars.map { glideKeyCenter($0) }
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

  private static func glideLists(
    _ dec: GlideDecoder, _ strokeKeys: String, _ left: String, _ chunking: Bool
  ) -> [String] {
    let sw = testSwipe(strokeKeys)
    let got = dec.decode(
      xs: sw.xs, ys: sw.ys, ms: sw.ms, count: sw.xs.count,
      left: left, chunking: chunking, maxResults: 24)
    let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
    let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
      .joined(separator: "|")
    return [got.preferJoin ? "1" : "0", gotSpace, gotJoin, got.autoAccept ? "1" : "0"]
  }

  // MARK: - Core Mozhi Engine & Session

  func testEmbeddedRuleSetFingerprint() {
    let engine = VaramozhiCoreEngine.shared
    XCTAssertEqual(engine.fingerprintHex, "3b330dd11c448093")
    XCTAssertGreaterThan(engine.ruleCount, 1500)
  }

  func testOfficialV2ParitySuite() throws {
    let url = try testResource("Tests", withExtension: "tsv")
    let content = try String(contentsOf: url, encoding: .utf8)
    let engine = VaramozhiCoreEngine.shared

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
    XCTAssertEqual(total, 3690, "Expected all 3,690 official v2 test rows")
    XCTAssertEqual(engine.transliterateWord("ndt"), "ൻഡ്")
    XCTAssertEqual(engine.transliterateWord("ndth"), "ൻഢ്")
    XCTAssertTrue(failures.isEmpty, "Parity mismatches:\n\(failures.joined(separator: "\n"))")
  }

  func testRepositionedCursorContextAndBackspaceRestore() {
    let engine = VaramozhiCoreEngine.shared
    let cases: [(ctx: String, keys: String, expect: String, interacts: Bool)] = [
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
      ("ഖ", "ilam", "ഖിലം", true),
      ("ക്ഷ", "i", "ക്ഷി", true),
      ("ൻ്റ", "e", "ൻ്റെ", true),
      ("കാർ", "i", "കാരി", true),
      ("ഖ", "k", "ഖക്", false),
    ]
    for tc in cases {
      let firstKey = String(tc.keys.prefix(1))
      XCTAssertEqual(
        MozhiSession.interactsWithContext(engine: engine, ctx: tc.ctx, text: firstKey),
        tc.interacts,
        "interacts mismatch for \(tc.ctx) + \(tc.keys)"
      )
      if tc.interacts {
        let session = MozhiSession(engine: engine)
        session.startWithContext(tc.ctx, text: firstKey)
        for ch in tc.keys.dropFirst() {
          session.append(String(ch))
        }
        XCTAssertEqual(session.output, tc.expect, "output mismatch for \(tc.ctx) + \(tc.keys)")
        for _ in tc.keys {
          XCTAssertTrue(session.backspace())
        }
        XCTAssertFalse(session.isComposing)
        XCTAssertEqual(session.output, tc.ctx, "backspace restore mismatch for \(tc.ctx) + \(tc.keys)")
      }
    }
  }

  // MARK: - Picker, Symbol Panes, Key Geometry & Look Config Codes

  func testPickerMatricesAndFullMalayalamUnicodeCoverage() {
    let keys = MalayalamPickerCatalog.allKeys
    XCTAssertEqual(keys.count, 26)
    XCTAssertTrue(keys.contains("q"))
    XCTAssertFalse(keys.contains("`"))

    for key in keys {
      let matrix = MalayalamPickerCatalog.buildMatrix(for: key)
      XCTAssertEqual(matrix.count, 4)
      XCTAssertEqual(matrix[0].count, 9)
      XCTAssertNil(matrix[3][7])
      XCTAssertNil(matrix[3][8])
      var labels = Set<String>()
      for r in 0..<4 {
        for c in 0..<9 {
          if r == 3 && c >= 7 { continue }
          guard let t = matrix[r][c] else {
            XCTFail("Unexpected nil tile at (\(r),\(c)) in \(key)")
            continue
          }
          XCTAssertTrue(t.alt.direct)
          XCTAssertFalse(t.alt.text.isEmpty)
          XCTAssertTrue(labels.insert(t.alt.label).inserted)
          XCTAssertFalse(t.alt.label.contains("\u{25CC}"))
          XCTAssertNotEqual(t.alt.text, "\u{0D4D}")
        }
      }
      XCTAssertEqual(labels.count, 34)
    }

    let reserved: Set<UInt32> = [
      0x0D0D, 0x0D11, 0x0D45, 0x0D49, 0x0D50, 0x0D51, 0x0D52, 0x0D53, 0x0D64, 0x0D65,
    ]
    for numberRow in [false, true] {
      XCTAssertEqual(SymbolPanes.paneCount(numberRow: numberRow), numberRow ? 3 : 4)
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
      for cp in UInt32(0x0D00)...UInt32(0x0D7F) where !reserved.contains(cp) {
        XCTAssertTrue(covered.contains(cp), "Missing U+\(String(format: "%04X", cp)) (numberRow=\(numberRow))")
      }
      XCTAssertEqual(covered.count, 118)
    }
    XCTAssertEqual(SymbolPanes.numpadRows.count, 4)
    XCTAssertTrue(SymbolPanes.sym1Row2.contains("-"))
    XCTAssertTrue(SymbolPanes.sym1Row3.contains(":"))
    XCTAssertTrue(SymbolPanes.altsForSymbol("\\")?.contains(where: { $0.text == "|" }) == true)
    XCTAssertEqual(LookConfigCodec.defaultLatinFont, 2)
  }

  func testKeyGeometryColorsAndLookConfigCodec() throws {
    let geoUrl = try testResource("geometry_golden", withExtension: "tsv")
    let geoText = try String(contentsOf: geoUrl, encoding: .utf8)
    var geo = KeyGeometry()
    var rows = 0
    for rawLine in geoText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty || line.hasPrefix("#") { continue }
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      rows += 1
      if cols[0] == "color" {
        let f = try XCTUnwrap(Int(cols[1]))
        let t = try XCTUnwrap(Int(cols[2]))
        let c = KeyboardColors.colorOf(family: f, tone: t)
        let ink = KeyboardColors.contrastInk(c)
        XCTAssertEqual(String(format: "%06X", c & 0xFFFFFF), cols[3])
        XCTAssertEqual(String(format: "%06X", ink & 0xFFFFFF), cols[4])
      } else if cols[0] == "code" {
        let res = try XCTUnwrap(LookConfigCodec.decodeConfig(cols[1]))
        XCTAssertFalse(res.partial)
        XCTAssertFalse(res.newerVersion)
        XCTAssertEqual(LookConfigCodec.encode(res.fields), cols[1])
      } else {
        let profile: KeyGeometry.Profile = cols[0] == "iphone" ? .iphone : .android
        let cap = try XCTUnwrap(Int(cols[1]))
        let kh = try XCTUnwrap(Int(cols[2]))
        let rg = try XCTUnwrap(Int(cols[3]))
        let bg = try XCTUnwrap(Int(cols[4]))
        let w = try XCTUnwrap(Float(cols[5]))
        geo.compute(profile: profile, keycap: cap, keyHeightDp: kh, rowGapDp: rg, bottomGapDp: bg, widthPx: w, density: 1)
        XCTAssertEqual(geo.height, try XCTUnwrap(Float(cols[12])), accuracy: 0.002)
        XCTAssertEqual(geo.maxKeyHeightDp(keycap: cap, density: 1), try XCTUnwrap(Int(cols[13])))
      }
    }
    XCTAssertEqual(rows, 6430)
    XCTAssertEqual(LookConfigCodec.encode(.installDefault()), LookConfigCodec.defaultConfigCode)
    XCTAssertEqual(LookConfigCodec.encode(.wireBase()), "VM1-4HO")
  }

  // MARK: - Transliterator, HandwritingRecognizer, EnglishEngine, & GlideDecoder

  func testTransliteratorVmt1GoldenParity() throws {
    let modelUrl = try appResource("mozhi_translit_model", withExtension: "bin")
    let goldenUrl = try testResource("vmt1_golden", withExtension: "tsv")
    let tr = try Transliterator.load(mappedFile: try MappedFile(contentsOf: modelUrl))
    XCTAssertGreaterThanOrEqual(tr.order, 4)
    XCTAssertGreaterThanOrEqual(tr.vocabSize, 256)

    let goldenText = try String(contentsOf: goldenUrl, encoding: .utf8)
    var total = 0
    for rawLine in goldenText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty { continue }
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard parts.count >= 2 else { continue }
      total += 1
      let got = tr.transliterate(parts[0], beam: 24, maxResults: 5)
      XCTAssertEqual(got.count, parts.count - 1, "hypothesis count for \(parts[0])")
      for i in 1..<parts.count {
        let colon = try XCTUnwrap(parts[i].lastIndex(of: ":"))
        let wantText = String(parts[i][..<colon])
        let wantCost = try XCTUnwrap(Int(parts[i][parts[i].index(after: colon)...]))
        XCTAssertTrue(got[i - 1].text.utf8.elementsEqual(wantText.utf8), "VMT1 text for \(parts[0])")
        XCTAssertEqual(got[i - 1].cost16, wantCost, "VMT1 cost16 for \(parts[0])")
      }
    }
    XCTAssertEqual(total, 40)
  }

  func testHandwritingRecognizerVmh1GoldenParity() throws {
    let modelUrl = try appResource("mozhi_handwriting_model", withExtension: "bin")
    let goldenUrl = try testResource("hw_golden", withExtension: "bin")
    let rec = try HandwritingRecognizer.load(mappedFile: try MappedFile(contentsOf: modelUrl))
    XCTAssertGreaterThanOrEqual(rec.classCount, 300)
    XCTAssertEqual(rec.embeddingDim, 128)

    var cursor = BinaryCursor(file: try MappedFile(contentsOf: goldenUrl))
    XCTAssertEqual(try cursor.readI32(), 0x47484D56)
    let count = Int(try cursor.readI32())
    XCTAssertEqual(count, 24)
    var img = [Float](repeating: 0, count: HandwritingRecognizer.inW * HandwritingRecognizer.inH)
    var logits = [Float](repeating: 0, count: rec.classCount)
    var emb = [Float](repeating: 0, count: rec.embeddingDim)
    for i in 0..<count {
      for p in 0..<img.count {
        img[p] = try cursor.readF32()
      }
      let wantBest = Int(try cursor.readU16())
      let wantLogit = try cursor.readF32()
      let wantEmb0 = try cursor.readF32()
      rec.forwardRaw(img, logitsOut: &logits, embOut: &emb)
      var gotBest = 0
      for c in 1..<logits.count where logits[c] > logits[gotBest] {
        gotBest = c
      }
      XCTAssertEqual(gotBest, wantBest, "VMH1 argmax mismatch at case \(i)")
      XCTAssertEqual(logits[wantBest], wantLogit, accuracy: 1e-3)
      XCTAssertEqual(emb[0], wantEmb0, accuracy: 1e-3)
    }
  }

  func testEnglishEngineResources() throws {
    let ee = EnglishEngine()
    try ee.loadGlideWords(contentsOf: try appResource("english_glide_words", withExtension: "txt"))
    try ee.loadCommonWords(contentsOf: try appResource("english_common_words", withExtension: "txt"))
    try ee.loadBigrams(contentsOf: try appResource("english_bigrams", withExtension: "tsv"))
    try ee.loadPronunciations(contentsOf: try appResource("english_pronunciations", withExtension: "tsv"))
    try ee.loadAbbreviations(contentsOf: try appResource("abbreviations", withExtension: "txt"))
    try ee.loadSpellWords(contentsOf: try appResource("english_spell_words", withExtension: "txt"))
    try ee.loadQuietWords(from: try MappedFile(contentsOf: try appResource("english_quiet_words", withExtension: "bin")))

    XCTAssertTrue(ee.isKnownSpelling("ibuprofen"))
    XCTAssertTrue(ee.correctSpelling("ibuprophen", rawKeys: "ibuprophen", maxResults: 3).contains { $0.word == "ibuprofen" })
    XCTAssertTrue(ee.contains("downloadable"))
    XCTAssertGreaterThan(ee.bigramBonus16(prevWord: "good", nextWord: "morning"), 0)
    XCTAssertEqual(ee.contractionPeer("its"), "it's")
    XCTAssertTrue(ee.isAbbreviation("bjp"))
    XCTAssertTrue(ee.isQuietWord("jam"))
  }

  func testOfflineGlideDecoderGoldenParity() throws {
    let dec = try loadFullGlideDecoder()
    let goldenUrl = try testResource("glide_golden", withExtension: "tsv")
    XCTAssertGreaterThanOrEqual(dec.wordCount, 50000)
    XCTAssertGreaterThanOrEqual(dec.templateCount, 100000)
    XCTAssertEqual(dec.subwordVocabCount, 4096)

    let golden = try String(contentsOf: goldenUrl, encoding: .utf8)
    var goldenCases = 0
    for rawLine in golden.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty || line.hasPrefix("#") { continue }
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard cols.count >= 6, !cols[0].isEmpty else {
        XCTFail("Bad golden glide line: \(line)")
        continue
      }
      let got = VaramozhiKeyboardTests.glideLists(dec, cols[0], cols[1], cols[2] == "1")
      goldenCases += 1
      XCTAssertEqual(got[0], cols[3], "continue by default: \(cols[0])")
      XCTAssertTrue(got[1].utf8.elementsEqual(cols[4].utf8), "space list: \(cols[0])")
      XCTAssertTrue(got[2].utf8.elementsEqual(cols[5].utf8), "join list: \(cols[0])")
      if cols.count >= 7 {
        XCTAssertEqual(got[3], cols[6], "auto-accept: \(cols[0])")
      }
    }
    XCTAssertEqual(goldenCases, 571)
  }

  func testOwnersWordsMatchAndroid() throws {
    let dec = try loadFullGlideDecoder()
    let goldenUrl = try testResource("personal_golden", withExtension: "tsv")

    func sameBytes(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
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
    let plainBefore = plainStrokes.map { VaramozhiKeyboardTests.glideLists(dec, $0, "", false) }
    let mine = GlidePersonal()
    var wordsVersion = -1
    var lines = 0
    let golden = try String(contentsOf: goldenUrl, encoding: .utf8)
    for rawLine in golden.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
      if line.isEmpty || line.hasPrefix("#") { continue }
      let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      lines += 1
      switch cols[0] {
      case "P":
        XCTAssertTrue(mine.learn(cols[1], typed: cols[2], weight: try XCTUnwrap(Int(cols[3])), day: try XCTUnwrap(Int(cols[4]))))
      case "PB":
        XCTAssertTrue(mine.learn(cols[1], prevWord: cols[2], typed: cols[3], weight: try XCTUnwrap(Int(cols[4])), day: try XCTUnwrap(Int(cols[5]))))
      case "PC":
        XCTAssertTrue(mine.learnChunk(cols[1], chunk: cols[2], weight: try XCTUnwrap(Int(cols[3])), day: try XCTUnwrap(Int(cols[4]))))
      case "K":
        XCTAssertTrue(sameBytes(GlidePersonal.glideKeys(cols[1]), cols[2]))
      case "L":
        XCTAssertEqual(GlidePersonal.isLearnable(cols[1]), cols[2] == "1")
      case "C":
        XCTAssertEqual(GlidePersonal.costOfCount(try XCTUnwrap(Int(cols[1]))), try XCTUnwrap(Int(cols[2])))
      case "S":
        let saved = mine.serialize()
        XCTAssertEqual(String(mine.size), cols[1])
        XCTAssertEqual(fnv(saved), cols[2])
        XCTAssertEqual(GlidePersonal.parse(saved).size, mine.size)
      case "E":
        let many = GlidePersonal()
        for i in 0..<(GlidePersonal.maxWords + 400) {
          _ = many.learn(numberedWord(i), typed: "", weight: 1 + (i % 3), day: 100 + (i % 7))
        }
        XCTAssertEqual(String(many.size), cols[1])
        XCTAssertEqual(fnv(many.serialize()), cols[2])
      case "D":
        if mine.version != wordsVersion {
          dec.setPersonal(mine.snapshot())
          wordsVersion = mine.version
        }
        let got = VaramozhiKeyboardTests.glideLists(dec, cols[1], cols[2], cols[3] == "1")
        XCTAssertEqual(got[0], cols[4])
        XCTAssertTrue(sameBytes(got[1], cols[5]))
        XCTAssertTrue(sameBytes(got[2], cols[6]))
        if cols.count >= 8 {
          XCTAssertEqual(got[3], cols[7])
        }
      default:
        XCTFail("Unknown line in personal_golden.tsv: \(line)")
      }
    }
    XCTAssertEqual(lines, 122)

    dec.setPersonal(GlidePersonal.Snapshot.empty)
    for i in 0..<plainStrokes.count {
      let after = VaramozhiKeyboardTests.glideLists(dec, plainStrokes[i], "", false)
      XCTAssertEqual(after[0], plainBefore[i][0])
      XCTAssertTrue(sameBytes(after[1], plainBefore[i][1]))
      XCTAssertTrue(sameBytes(after[2], plainBefore[i][2]))
    }
  }

  // MARK: - Equalizer, Prefix Grouping, Undo Stack, PhantomHint, & FieldClassifier

  func testSlotTunerPrefixClustererUndoHintAndFieldClassifier() throws {
    // GlideSlotTuner
    XCTAssertEqual(GlideSlotTuner.displayOption(""), "")
    let pool: [GlideDecoder.Candidate] = [
      GlideDecoder.Candidate(text: "പറയാനേ", deleteLeft: 0, attach: false, keys: "parayane"),
      GlideDecoder.Candidate(text: "പറയാനോ", deleteLeft: 0, attach: false, keys: "parayane"),
      GlideDecoder.Candidate(text: "പറയണേ", deleteLeft: 0, attach: false, keys: "parayane"),
      GlideDecoder.Candidate(text: "പറയണം", deleteLeft: 0, attach: false, keys: "parayane"),
    ]
    let tuner = try XCTUnwrap(GlideSlotTuner.build(pool, explicitAnchor: pool[0], targetOptions: 6, prefixAligned: false))
    let yaIdx = try XCTUnwrap(tuner.options[2].firstIndex(of: "യ"))
    XCTAssertTrue(tuner.selectAndUpdate(slot: 2, option: yaIdx))
    XCTAssertEqual(tuner.options[3][1], "ണേ")

    // PrefixGroupClusterer
    let rawNext = ["ആണ്", "അല്ല", "അല്ലാതെ", "അല്ലായിരുന്നു", "അല്ലാതെയുള്ള"].enumerated().map { idx, w in
      SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: 100 + idx)
    }
    let foldedNext = PrefixGroupClusterer.foldPickerCategory(
      rawNext, catKind: PrefixGroupClusterer.pickerCatNext, activePrefix: "")
    XCTAssertTrue(foldedNext.contains { $0.isPrefixGroup && $0.display == "അല്ലാ \u{25B8}" })

    // EditUndoStack
    let stack = EditUndoStack()
    stack.push(removed: "സ്ചൂൽ", inserted: "സ്കൂൾ", prominent: true, cursorAfter: 5)
    XCTAssertTrue(stack.hasProminentTop)
    XCTAssertEqual(stack.pop()?.removed, "സ്ചൂൽ")
    XCTAssertTrue(stack.isEmpty)

    // PhantomHint (17 iOS lessons, voice masked)
    XCTAssertEqual(PhantomHint.iosLessonCount, 17)
    let hint = PhantomHint()
    XCTAssertFalse(hint.isEligible(PhantomHint.voice))
    hint.onSessionStart(newSession: true, eligible: true)
    var seen = Set<Int>()
    for _ in 0..<PhantomHint.iosLessonCount {
      let id = hint.pickForIdle(showTips: true, emptyBox: true)
      XCTAssertNotEqual(id, PhantomHint.none)
      XCTAssertNotEqual(id, PhantomHint.voice)
      seen.insert(id)
      hint.markShown(id)
    }
    XCTAssertEqual(seen.count, 17)

    // FieldClassifier
    XCTAssertEqual(FieldClassifier.classify(isSecureTextEntry: true).kind, .password)
    XCTAssertEqual(FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeURL).kind, .url)
    XCTAssertEqual(FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeEmailAddress).kind, .email)
    XCTAssertEqual(FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeNumberPad).kind, .numeric)
    XCTAssertEqual(FieldClassifier.classify(keyboardTypeRaw: FieldClassifier.keyboardTypeWebSearch).kind, .search)
    XCTAssertEqual(FieldClassifier.classify(returnKeyTypeRaw: ReturnAction.send.rawValue).kind, .chat)
  }
}
