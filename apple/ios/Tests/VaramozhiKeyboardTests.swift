import XCTest
@testable import VaramozhiKeyboardApp

final class VaramozhiKeyboardTests: XCTestCase {

  func testEmbeddedRuleSetFingerprint() {
    let engine = VaramozhiCoreEngine.shared
    XCTAssertEqual(engine.fingerprintHex, "3b330dd11c448093")
    XCTAssertGreaterThan(engine.ruleCount, 1500)
  }

  func testOfficialV2ParitySuite() throws {
    let bundle = Bundle(for: type(of: self))
    let url = try XCTUnwrap(bundle.url(forResource: "Tests", withExtension: "tsv"))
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
      if got != exp {
        if failures.count < 20 {
          failures.append("row \(idx + 1): '\(inp)' -> '\(got)' (expected '\(exp)')")
        }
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
      // Long-press picker selection followed by short press (e.g. long-press k -> ഖ, then i -> ഖി).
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
        // Backspace all typed keys and confirm original committed context is restored cleanly.
        for _ in tc.keys {
          XCTAssertTrue(session.backspace())
        }
        XCTAssertFalse(session.isComposing)
        XCTAssertEqual(session.output, tc.ctx, "backspace restore mismatch for \(tc.ctx) + \(tc.keys)")
      }
    }
  }

  func testPickerMatricesAndStrictSTierOrdering() {
    let keys = MalayalamPickerCatalog.allKeys
    XCTAssertEqual(keys.count, 26)
    XCTAssertTrue(keys.contains("q"))
    XCTAssertFalse(keys.contains("`"))

    let curatedKeys: Set<String> = ["a", "e", "i", "o", "u", "q"]
    let forbiddenClusters: Set<String> = [
      "ംബ", "ഫ്ഫ", "ർമ", "ർവ", "ദ്ഗ", "ഷ്ക", "ബ്ജ", "ക്സ", "ക്ന", "ക്മ",
      "സ്ക", "ത്ക", "ൽക", "ബ്ദ", "സ്ന", "ഷ്ണ", "ദ്മ", "ശ്മ", "സ്ത്ര", "ഷ്ട",
      "പ്ത", "സ്ത", "സ്പ", "ഷ്പ", "സ്മ",
    ]
    for key in keys {
      let matrix = MalayalamPickerCatalog.buildMatrix(for: key)
      XCTAssertEqual(matrix.count, 4)
      XCTAssertEqual(matrix[0].count, 9)
      XCTAssertNil(matrix[3][7], "\(key) [3][7] must be nil for 2-column cancel")
      XCTAssertNil(matrix[3][8], "\(key) [3][8] must be nil for 2-column cancel")

      var labels = Set<String>()
      for r in 0..<4 {
        for c in 0..<9 {
          if r == 3 && c >= 7 { continue }
          guard let t = matrix[r][c] else {
            XCTFail("Unexpected nil tile at (\(r),\(c)) in \(key)")
            continue
          }
          XCTAssertTrue(t.alt.direct, "Picker tile \(t.alt.label) in \(key) must emit directly")
          XCTAssertFalse(t.alt.text.isEmpty, "Picker tile \(t.alt.label) in \(key) has empty text")
          XCTAssertTrue(labels.insert(t.alt.label).inserted, "Duplicate label \(t.alt.label) in \(key)")
          XCTAssertFalse(t.alt.label.contains("\u{25CC}"), "Dotted circle in \(t.alt.label) on \(key)")
          XCTAssertNotEqual(t.alt.text, "\u{0D4D}", "Standalone virama should not appear in \(key) picker")
          XCTAssertFalse(forbiddenClusters.contains(t.alt.label), "Disconnected/visible-virama cluster \(t.alt.label) in \(key)")
          XCTAssertGreaterThanOrEqual(t.shade, 0)
          XCTAssertLessThanOrEqual(t.shade, 1)
          if c > 0, let left = matrix[r][c - 1] {
            XCTAssertGreaterThan(t.shade, left.shade, "Row shade must increase at (\(r),\(c)) on \(key)")
          }
          if r > 0, let up = matrix[r - 1][c] {
            XCTAssertGreaterThan(t.shade, up.shade, "Col shade must increase at (\(r),\(c)) on \(key)")
          }
        }
      }
      XCTAssertEqual(labels.count, 34)
      XCTAssertEqual(matrix[0][0]?.shade, 0)
      XCTAssertEqual(matrix[3][6]?.shade ?? -1, 1, accuracy: 1e-4)
      if !curatedKeys.contains(key) {
        XCTAssertEqual(matrix[3][5]?.alt.label, "\u{00A0}\u{0D47}")
        XCTAssertEqual(matrix[3][6]?.alt.label, "\u{00A0}\u{0D4B}")
      }
    }

    // Visually and functionally paired vowels/signs stay adjacent.
    let eMat = MalayalamPickerCatalog.buildMatrix(for: "e")
    XCTAssertEqual(eMat[0][0]?.alt.text, "എ")
    XCTAssertEqual(eMat[0][1]?.alt.text, "ഏ")
    XCTAssertEqual(eMat[0][2]?.alt.text, "\u{0D46}")
    XCTAssertEqual(eMat[0][3]?.alt.text, "\u{0D47}")

    let oMat = MalayalamPickerCatalog.buildMatrix(for: "o")
    XCTAssertEqual(oMat[0][0]?.alt.text, "ഒ")
    XCTAssertEqual(oMat[0][1]?.alt.text, "ഓ")
    XCTAssertEqual(oMat[0][2]?.alt.text, "\u{0D4A}")
    XCTAssertEqual(oMat[0][3]?.alt.text, "\u{0D4B}")

    // Long-press k -> ഖ must emit Malayalam directly so follow-up i yields ഖി (not khai -> ഖൈ).
    let kTiles = MalayalamPickerCatalog.buildMatrix(for: "k").flatMap { $0 }.compactMap { $0 }
    guard let khaTile = kTiles.first(where: { $0.alt.label == "ഖ" }) else {
      XCTFail("k picker missing ഖ")
      return
    }
    XCTAssertTrue(khaTile.alt.direct)
    XCTAssertEqual(khaTile.alt.text, "ഖ")

    // Strict tier ordering for 's': must include ക്ഷ, ശ, ശ്ശ, സ്റ്റ, ശ്ച before phonetic neighbors.
    let sLabels = MalayalamPickerCatalog.buildMatrix(for: "s").flatMap { $0 }.compactMap { $0?.alt.label }
    XCTAssertTrue(sLabels.contains("ക്ഷ"), "s picker missing ക്ഷ")
    XCTAssertTrue(sLabels.contains("ശ"), "s picker missing ശ")
    XCTAssertTrue(sLabels.contains("ശ്ശ"), "s picker missing ശ്ശ")
    XCTAssertTrue(sLabels.contains("സ്റ്റ"), "s picker missing സ്റ്റ")
    XCTAssertTrue(sLabels.contains("ശ്ച"), "s picker missing ശ്ച")
  }

  func testFullMalayalamUnicodeBlockCoverage() {
    var covered = Set<UInt32>()
    for raw in SymbolPanes.allDirectPaneCharacters() {
      for sc in raw.unicodeScalars where sc.value >= 0x0D00 && sc.value <= 0x0D7F {
        covered.insert(sc.value)
      }
    }
    for key in MalayalamPickerCatalog.allKeys {
      let matrix = MalayalamPickerCatalog.buildMatrix(for: key)
      for row in matrix {
        for tile in row {
          if let t = tile {
            for sc in t.alt.label.unicodeScalars where sc.value >= 0x0D00 && sc.value <= 0x0D7F {
              covered.insert(sc.value)
            }
          }
        }
      }
    }
    // Check all 118 assigned Unicode 17.0 Malayalam block code points (0x0D00..0x0D7F minus 10 reserved).
    let reserved: Set<UInt32> = [
      0x0D0D, 0x0D11, 0x0D45, 0x0D49, 0x0D50, 0x0D51, 0x0D52, 0x0D53, 0x0D64, 0x0D65,
    ]
    var missing: [String] = []
    for cp in UInt32(0x0D00)...UInt32(0x0D7F) where !reserved.contains(cp) {
      if !covered.contains(cp) {
        missing.append(String(format: "U+%04X", cp))
      }
    }
    XCTAssertEqual(covered.count, 118, "Missing Malayalam code points: \(missing)")
    XCTAssertTrue(missing.isEmpty, "Missing Malayalam code points: \(missing)")
  }

  func testOfflineGlideDecoder() throws {
    let modelUrl = try XCTUnwrap(
      Bundle.main.url(forResource: "mozhi_glide_model", withExtension: "bin"),
      "Bundled mozhi_glide_model.bin missing"
    )
    let goldenUrl = try XCTUnwrap(
      Bundle(for: type(of: self)).url(forResource: "glide_golden", withExtension: "tsv"),
      "Bundled glide_golden.tsv missing"
    )
    let dec = try GlideDecoder.load(fromFile: modelUrl.path)
    XCTAssertGreaterThanOrEqual(dec.wordCount, 50000)
    XCTAssertGreaterThanOrEqual(dec.templateCount, 100000)
    XCTAssertGreaterThanOrEqual(dec.unitCount, 500)
    XCTAssertGreaterThanOrEqual(dec.ngramCount, 100000)
    XCTAssertEqual(dec.subwordVocabCount, 4096)
    XCTAssertGreaterThanOrEqual(dec.subwordNgramCount, 100000)

    // Every stroke of the golden file, which the Android Java decoder wrote, must come out the
    // same here. Columns: keys, left, chunking, continue-by-default, new-word list,
    // continuation list.
    let golden = try String(contentsOf: goldenUrl, encoding: .utf8)
    var goldenCases = 0
    for rawLine in golden.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      if rawLine.isEmpty || rawLine.hasPrefix("#") { continue }
      let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard cols.count >= 6, !cols[0].isEmpty else {
        XCTFail("Bad golden glide line: \(rawLine)")
        continue
      }
      let strokeKeys = cols[0]
      let left = cols[1]
      let (xs, ys) = VaramozhiKeyboardTests.glideStroke(strokeKeys)
      let got = dec.decode(
        xs: xs, ys: ys, startChar: strokeKeys.first, endChar: strokeKeys.last,
        left: left, chunking: cols[2] == "1", maxResults: 24
      )
      let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
      let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
        .joined(separator: "|")
      goldenCases += 1
      let what = "glide '\(strokeKeys)' after '\(left)' (chunking=\(cols[2]))"
      XCTAssertEqual(got.preferJoin, cols[3] == "1", "continue by default, \(what)")
      if cols.count >= 7 {
        XCTAssertEqual(got.autoAccept, cols[6] == "1", "auto-accept, \(what)")
      }
      // The lists are compared byte for byte. Swift's String == would also accept a different
      // spelling of the same letters (ൊ written as െ + ാ), and the two decoders must agree
      // exactly.
      XCTAssertTrue(
        gotSpace.utf8.elementsEqual(cols[4].utf8),
        "new-word list, \(what): expected [\(cols[4])], got [\(gotSpace)]"
      )
      XCTAssertTrue(
        gotJoin.utf8.elementsEqual(cols[5].utf8),
        "continuation list, \(what): expected [\(cols[5])], got [\(gotJoin)]"
      )
    }
    XCTAssertGreaterThan(goldenCases, 0, "glide_golden.tsv has no cases")
  }

  /// The owner's own words (GlidePersonal): every line of personal_golden.tsv, which the Android
  /// GlideDecoderTest.java wrote, must hold here too. The first field of a line is its kind:
  /// P text keys weight day (one more use of a word, learned in file order), K typed keys,
  /// L text 0|1 (learnable), C count cost, S size checksum (the words of the P lines as they
  /// are saved), E size checksum (more words than the store holds), and D keys left chunking
  /// continue new-words continuations (a stroke decoded with the P words in place).
  func testOwnersWordsMatchAndroid() throws {
    let modelUrl = try XCTUnwrap(
      Bundle.main.url(forResource: "mozhi_glide_model", withExtension: "bin"),
      "Bundled mozhi_glide_model.bin missing"
    )
    let goldenUrl = try XCTUnwrap(
      Bundle(for: type(of: self)).url(forResource: "personal_golden", withExtension: "tsv"),
      "Bundled personal_golden.tsv missing"
    )
    let dec = try GlideDecoder.load(fromFile: modelUrl.path)

    // Byte for byte, for the reason given in testOfflineGlideDecoder.
    func sameBytes(_ a: String, _ b: String) -> Bool {
      return a.utf8.elementsEqual(b.utf8)
    }
    // FNV-1a over the UTF-16 units of the text, low byte then high byte of each unit: fnv() of
    // the Android GlideDecoderTest.java. Written as Java's Long.toHexString writes it.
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
    // numberedWord() of the Android test: ത followed by the decimal digits of the number
    // written as the ten consonants from ക on. Example: 407 is തങകജ.
    func numberedWord(_ i: Int) -> String {
      var units: [UInt16] = [0x0D24]
      for digit in String(i).utf8 {
        units.append(0x0D15 + UInt16(digit - 48))
      }
      return String(decoding: units, as: UTF16.self)
    }

    // What two strokes give before any word is learned, for the check at the end that
    // forgetting the words brings the plain suggestions back.
    let plainStrokes = ["ente", "car"]
    var plainBefore: [[String]] = []
    for strokeKeys in plainStrokes {
      plainBefore.append(VaramozhiKeyboardTests.glideLists(dec, strokeKeys, "", false))
    }

    let mine = GlidePersonal()
    var lastDay = 0
    // The version of the words the decoder last took, so that it has them as they are when a
    // stroke is decoded.
    var wordsVersion = -1
    var strokes = 0
    var lines = 0
    let golden = try String(contentsOf: goldenUrl, encoding: .utf8)
    for rawLine in golden.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      if rawLine.isEmpty || rawLine.hasPrefix("#") { continue }
      let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      lines += 1
      switch cols[0] {
      case "P":
        guard cols.count >= 5, let weight = Int(cols[3]), let day = Int(cols[4]) else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        lastDay = day
        let learned = mine.learn(cols[1], typed: cols[2], weight: weight, day: day)
        XCTAssertTrue(learned, "learning '\(cols[1])' typed as '\(cols[2])'")
      case "PB":
        guard cols.count >= 6, let weight = Int(cols[4]), let day = Int(cols[5]) else {
          XCTFail("Bad PB line about the owner's words: \(rawLine)")
          continue
        }
        lastDay = day
        let learned = mine.learn(cols[1], prevWord: cols[2], typed: cols[3], weight: weight, day: day)
        XCTAssertTrue(learned, "learning '\(cols[1])' after '\(cols[2])'")
      case "PC":
        guard cols.count >= 5, let weight = Int(cols[3]), let day = Int(cols[4]) else {
          XCTFail("Bad PC line about the owner's words: \(rawLine)")
          continue
        }
        lastDay = day
        let learned = mine.learnChunk(cols[1], chunk: cols[2], weight: weight, day: day)
        XCTAssertTrue(learned, "learning chunk '\(cols[2])' after '\(cols[1])'")
      case "K":
        guard cols.count >= 3 else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        let gotKeys = GlidePersonal.glideKeys(cols[1])
        XCTAssertTrue(
          sameBytes(gotKeys, cols[2]),
          "keys of '\(cols[1])': expected '\(cols[2])', got '\(gotKeys)'"
        )
      case "L":
        guard cols.count >= 3 else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        let gotLearnable = GlidePersonal.isLearnable(cols[1])
        XCTAssertEqual(gotLearnable, cols[2] == "1", "whether '\(cols[1])' is learnable")
      case "C":
        guard cols.count >= 3, let count = Int(cols[1]), let cost = Int(cols[2]) else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        XCTAssertEqual(GlidePersonal.costOfCount(count), cost, "cost of a word used \(count) times")
      case "S":
        guard cols.count >= 3 else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        // Text a glide cannot write is not learned, so it leaves no trace in the checksum.
        let unlearnable: [(String, String)] = [
          ("a", "a"), ("ക", "k"), ("ക്\u{200C}ര", "k-ra"), ("൧൨", "12"),
        ]
        for (text, typed) in unlearnable {
          let learned = mine.learn(text, typed: typed, weight: 1, day: lastDay)
          XCTAssertFalse(learned, "'\(text)' is not text a glide can write")
        }
        let saved = mine.serialize()
        XCTAssertEqual(String(mine.size), cols[1], "number of words learned")
        XCTAssertEqual(fnv(saved), cols[2], "checksum of the words as they are saved")
        // The file the words are kept in reads back to the same words.
        let again = GlidePersonal.parse(saved)
        XCTAssertTrue(sameBytes(again.serialize(), saved), "saved words read back the same")
        XCTAssertEqual(again.size, mine.size, "saved words read back the same")
        let otherKind = GlidePersonal.parse("not a word file")
        XCTAssertEqual(otherKind.size, 0, "a file of another kind reads as no words")
        let brokenText: String = saved + "broken line\nx\ty\t0\t1\n"
        let withBroken = GlidePersonal.parse(brokenText)
        XCTAssertEqual(withBroken.size, mine.size, "broken lines are skipped")
        let fromV1 = GlidePersonal.parse("VMP1\nഷിജുമോൻ\tshijumon\t2\t20000\n")
        XCTAssertEqual(fromV1.size, 1, "legacy VMP1 parse keeps words")
        XCTAssertGreaterThan(fromV1.clusterCount, 0, "legacy VMP1 parse backfills clusters")
      case "E":
        guard cols.count >= 3 else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        let many = GlidePersonal()
        for i in 0..<(GlidePersonal.maxWords + 400) {
          many.learn(numberedWord(i), typed: "", weight: 1 + (i % 3), day: 100 + (i % 7))
        }
        XCTAssertEqual(String(many.size), cols[1], "words kept when there are more than fit")
        XCTAssertEqual(fnv(many.serialize()), cols[2], "checksum when there are more than fit")
      case "D":
        guard cols.count >= 7, !cols[1].isEmpty else {
          XCTFail("Bad line about the owner's words: \(rawLine)")
          continue
        }
        if mine.version != wordsVersion {
          dec.setPersonal(mine.snapshot())
          wordsVersion = mine.version
        }
        strokes += 1
        let got = VaramozhiKeyboardTests.glideLists(dec, cols[1], cols[2], cols[3] == "1")
        let what = "glide '\(cols[1])' after '\(cols[2])' with the owner's words"
        XCTAssertEqual(got[0], cols[4], "continue by default, \(what)")
        XCTAssertTrue(
          sameBytes(got[1], cols[5]),
          "new-word list, \(what): expected [\(cols[5])], got [\(got[1])]"
        )
        XCTAssertTrue(
          sameBytes(got[2], cols[6]),
          "continuation list, \(what): expected [\(cols[6])], got [\(got[2])]"
        )
        if cols.count >= 8 {
          XCTAssertEqual(got[3], cols[7], "auto-accept, \(what)")
        }
      default:
        XCTFail("Unknown kind of line about the owner's words: \(rawLine)")
      }
    }
    XCTAssertGreaterThan(lines, 0, "personal_golden.tsv has no lines")
    XCTAssertGreaterThan(strokes, 0, "personal_golden.tsv has no strokes")

    // Forgotten again: suggestions are what they were.
    dec.setPersonal(GlidePersonal.Snapshot.empty)
    for i in 0..<plainStrokes.count {
      let before = plainBefore[i]
      let after = VaramozhiKeyboardTests.glideLists(dec, plainStrokes[i], "", false)
      let what = "glide '\(plainStrokes[i])' once the words are forgotten"
      XCTAssertEqual(after[0], before[0], "continue by default, \(what)")
      XCTAssertTrue(sameBytes(after[1], before[1]), "new-word list, \(what)")
      XCTAssertTrue(sameBytes(after[2], before[2]), "continuation list, \(what)")
    }
  }

  // The letter keys as the Android GlideDecoderTest.java lays them out, in key-width units.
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

  /// Straight segments between key centers, sampled about every 0.15 key widths. This is
  /// stroke() of the Android GlideDecoderTest.java, point for point.
  private static func glideStroke(_ strokeKeys: String) -> ([Float], [Float]) {
    let chars = Array(strokeKeys)
    var xs: [Float] = []
    var ys: [Float] = []
    if chars.isEmpty {
      return (xs, ys)
    }
    for i in 0..<(chars.count - 1) {
      let a = glideKeyCenter(chars[i])
      let b = glideKeyCenter(chars[i + 1])
      let dx = b.0 - a.0
      let dy = b.1 - a.1
      let d = (dx * dx + dy * dy).squareRoot()
      let steps = max(2, Int(d / 0.15 + 0.5))
      for k in 0..<steps {
        let t = Float(k) / Float(steps)
        xs.append(a.0 + t * dx)
        ys.append(a.1 + t * dy)
      }
    }
    let last = glideKeyCenter(chars[chars.count - 1])
    xs.append(last.0)
    ys.append(last.1)
    return (xs, ys)
  }

  /// One stroke decoded and written out as a line of the golden files has it: whether it
  /// continues by default (1 or 0), the new-word list and the continuation list.
  private static func glideLists(
    _ dec: GlideDecoder, _ strokeKeys: String, _ left: String, _ chunking: Bool
  ) -> [String] {
    let (xs, ys) = glideStroke(strokeKeys)
    let got = dec.decode(
      xs: xs, ys: ys, startChar: strokeKeys.first, endChar: strokeKeys.last,
      left: left, chunking: chunking, maxResults: 24
    )
    let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
    let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
      .joined(separator: "|")
    return [got.preferJoin ? "1" : "0", gotSpace, gotJoin, got.autoAccept ? "1" : "0"]
  }
}
