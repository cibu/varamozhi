import Foundation

@main
struct SwiftLogicRunner {
  static func fail(_ msg: String) -> Never {
    fputs("FAIL: \(msg)\n", stderr)
    exit(1)
  }

  static func assertEq<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
    if a != b {
      fail("\(msg): got '\(a)', expected '\(b)'")
    }
  }

  static func main() throws {
    // Line by line, so that what was already printed is in the log if a later check stops the run.
    _ = setvbuf(stdout, nil, _IOLBF, 0)
    guard CommandLine.arguments.count >= 2 else {
      fail(
        "Usage: varamozhi_ios_logic_test <Tests.tsv> [<mozhi_glide_model.bin> <glide_golden.tsv>"
          + " [<geometry_golden.tsv> [<personal_golden.tsv>]]]")
    }
    let testsTsvPath = CommandLine.arguments[1]

    // 1. Fingerprint & rule count
    let engine = VaramozhiCoreEngine.shared
    assertEq(engine.fingerprintHex, "3b330dd11c448093", "fingerprint")
    if engine.ruleCount <= 1500 { fail("ruleCount too small: \(engine.ruleCount)") }

    // 2. All 3,690 official v2 Tests.tsv cases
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

    // 3. Repositioned-cursor context & Backspace restore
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

    // 4. Picker 26x34 matrices, 2-col ×, unbroken gradient, zero dotted circles/virama/disconnected clusters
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

    // 5. Full 118/118 Unicode 17.0 Malayalam block coverage
    var covered = Set<UInt32>()
    for raw in SymbolPanes.allDirectPaneCharacters() {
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
    let reserved: Set<UInt32> = [
      0x0D0D, 0x0D11, 0x0D45, 0x0D49, 0x0D50, 0x0D51, 0x0D52, 0x0D53, 0x0D64, 0x0D65,
    ]
    var missing: [String] = []
    for cp in UInt32(0x0D00)...UInt32(0x0D7F) where !reserved.contains(cp) {
      if !covered.contains(cp) { missing.append(String(format: "U+%04X", cp)) }
    }
    if !missing.isEmpty || covered.count != 118 {
      fail("Malayalam Unicode block coverage \(covered.count)/118, missing: \(missing)")
    }
    print("[PASS] Unicode 17.0 Malayalam block coverage: 118/118")

    // 6. Offline glide decoder: every stroke of the golden file, which the Android Java decoder
    // wrote, must come out the same here: the same default, new-word list and continuation list.
    if CommandLine.arguments.count >= 4 {
      let modelPath = CommandLine.arguments[2]
      let goldenPath = CommandLine.arguments[3]
      let loadStart = DispatchTime.now().uptimeNanoseconds
      let dec = try GlideDecoder.load(fromFile: modelPath)
      let loadMs = Double(DispatchTime.now().uptimeNanoseconds - loadStart) / 1e6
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
      // Straight segments between key centers, sampled about every 0.15 key widths. This is
      // stroke() of the Android GlideDecoderTest.java, point for point.
      func stroke(_ strokeKeys: String) -> ([Float], [Float]) {
        let chars = Array(strokeKeys)
        if chars.isEmpty { fail("Golden glide case without keys") }
        var xs: [Float] = []
        var ys: [Float] = []
        for i in 0..<(chars.count - 1) {
          let a = center(chars[i])
          let b = center(chars[i + 1])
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
        let last = center(chars[chars.count - 1])
        xs.append(last.0)
        ys.append(last.1)
        return (xs, ys)
      }

      // A stroke or line that differs is reported in three lines. The first few of each golden
      // file are printed at once and the rest at the very end, so that the two lines that say how
      // many differ stay among the lines the build script shows on the run page.
      var laterReport: [String] = []
      func reportMismatch(_ atOnce: Bool, _ what: String, _ expected: String, _ actual: String) {
        let report = ["MISMATCH \(what)", "  expected: \(expected)", "  actual:   \(actual)"]
        if atOnce {
          for line in report {
            print(line)
          }
        } else {
          laterReport.append(contentsOf: report)
        }
      }

      // Columns: keys, left, chunking, continue-by-default, new-word list, continuation list.
      let golden = try String(contentsOfFile: goldenPath, encoding: .utf8)
      var goldenCases = 0
      var goldenMismatches = 0
      var decodeMs: [Double] = []
      for rawLine in golden.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        if rawLine.isEmpty || rawLine.hasPrefix("#") { continue }
        let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard cols.count >= 6 else { fail("Bad golden glide line: \(rawLine)") }
        let strokeKeys = cols[0]
        let left = cols[1]
        let (xs, ys) = stroke(strokeKeys)
        let decodeStart = DispatchTime.now().uptimeNanoseconds
        let got = dec.decode(
          xs: xs, ys: ys, startChar: strokeKeys.first, endChar: strokeKeys.last,
          left: left, chunking: cols[2] == "1", maxResults: 24
        )
        decodeMs.append(Double(DispatchTime.now().uptimeNanoseconds - decodeStart) / 1e6)
        let gotDefault = got.preferJoin ? "1" : "0"
        let gotAuto = got.autoAccept ? "1" : "0"
        let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
        let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
          .joined(separator: "|")
        goldenCases += 1
        // The lists are compared byte for byte. Swift's String == would also accept a different
        // spelling of the same letters (ൊ written as െ + ാ), and the two decoders must agree
        // exactly.
        let sameDefault = gotDefault == cols[3]
        let sameSpace = gotSpace.utf8.elementsEqual(cols[4].utf8)
        let sameJoin = gotJoin.utf8.elementsEqual(cols[5].utf8)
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
      if goldenCases == 0 { fail("No glide cases in \(goldenPath)") }
      if goldenMismatches > 0 {
        // Said at once, so that it is in the log whatever happens in the next section.
        fputs(
          "FAIL: Glide decoder differs from the Android golden file in \(goldenMismatches) of \(goldenCases) strokes\n",
          stderr)
      }

      // 6b. The owner's own words: every line of personal_golden.tsv, which the Android
      // GlideDecoderTest.java wrote, must hold here too. The first field of a line is its kind:
      //   P text keys weight day    one more use of a word, learned in file order
      //   K typed keys              the keys a glide passes for what was typed
      //   L text 0|1                whether the text is a word worth remembering
      //   C count cost              the cost of a word used that many times
      //   S size checksum           the words learned from the P lines, as they are saved
      //   E size checksum           more words than the store holds: the least used go
      //   D keys left chunking continue new-words continuations
      //                             a stroke decoded with the P words in place
      var personalLines = 0
      var personalStrokes = 0
      var personalMismatches = 0
      var personalChecked = false
      if CommandLine.arguments.count >= 6 {
        personalChecked = true
        let personalPath = CommandLine.arguments[5]
        guard let personalText = try? String(contentsOfFile: personalPath, encoding: .utf8) else {
          fail("Cannot read the lines about the owner's words in \(personalPath)")
        }

        func personalMismatch(_ what: String, _ expected: String, _ actual: String) {
          personalMismatches += 1
          reportMismatch(personalMismatches <= 7, "owner's words: \(what)", expected, actual)
        }
        // Byte for byte, for the reason given at the golden check above.
        func sameBytes(_ a: String, _ b: String) -> Bool {
          return a.utf8.elementsEqual(b.utf8)
        }
        // FNV-1a over the UTF-16 units of the text, low byte then high byte of each unit: fnv()
        // of the Android GlideDecoderTest.java. Written as Java's Long.toHexString writes it.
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
        // One stroke decoded and written out as the golden check above does it: whether it
        // continues by default, the new-word list and the continuation list.
        func decodeLists(_ strokeKeys: String, _ left: String, _ chunking: Bool) -> [String] {
          let (xs, ys) = stroke(strokeKeys)
          let got = dec.decode(
            xs: xs, ys: ys, startChar: strokeKeys.first, endChar: strokeKeys.last,
            left: left, chunking: chunking, maxResults: 24
          )
          let gotSpace = got.space.prefix(6).map { $0.text }.joined(separator: "|")
          let gotJoin = got.join.prefix(6).map { "\($0.text):\($0.deleteLeft)" }
            .joined(separator: "|")
          return [got.preferJoin ? "1" : "0", gotSpace, gotJoin, got.autoAccept ? "1" : "0"]
        }

        // What two strokes give before any word is learned, for the check at the end that
        // forgetting the words brings the plain suggestions back.
        let plainStrokes = ["ente", "car"]
        var plainBefore: [[String]] = []
        for strokeKeys in plainStrokes {
          plainBefore.append(decodeLists(strokeKeys, "", false))
        }

        let mine = GlidePersonal()
        var lastDay = 0
        // The version of the words the decoder last took, so that it has them as they are when
        // a stroke is decoded.
        var wordsVersion = -1
        var sawSaved = false
        var sawMany = false
        for rawLine in personalText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
          if rawLine.isEmpty || rawLine.hasPrefix("#") { continue }
          let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
          personalLines += 1
          switch cols[0] {
          case "P":
            guard cols.count >= 5, let weight = Int(cols[3]), let day = Int(cols[4]) else {
              fail("Bad line about the owner's words: \(rawLine)")
            }
            lastDay = day
            if !mine.learn(cols[1], typed: cols[2], weight: weight, day: day) {
              personalMismatch("learning '\(cols[1])' typed as '\(cols[2])'", "learned", "not learned")
            }
          case "PB":
            guard cols.count >= 6, let weight = Int(cols[4]), let day = Int(cols[5]) else {
              fail("Bad PB line about the owner's words: \(rawLine)")
            }
            lastDay = day
            if !mine.learn(cols[1], prevWord: cols[2], typed: cols[3], weight: weight, day: day) {
              personalMismatch("learning '\(cols[1])' after '\(cols[2])'", "learned", "not learned")
            }
          case "PC":
            guard cols.count >= 5, let weight = Int(cols[3]), let day = Int(cols[4]) else {
              fail("Bad PC line about the owner's words: \(rawLine)")
            }
            lastDay = day
            if !mine.learnChunk(cols[1], chunk: cols[2], weight: weight, day: day) {
              personalMismatch("learning chunk '\(cols[2])' after '\(cols[1])'", "learned", "not learned")
            }
          case "K":
            guard cols.count >= 3 else { fail("Bad line about the owner's words: \(rawLine)") }
            let gotKeys = GlidePersonal.glideKeys(cols[1])
            if !sameBytes(gotKeys, cols[2]) {
              personalMismatch("keys of '\(cols[1])'", "'\(cols[2])'", "'\(gotKeys)'")
            }
          case "L":
            guard cols.count >= 3 else { fail("Bad line about the owner's words: \(rawLine)") }
            let gotLearnable = GlidePersonal.isLearnable(cols[1]) ? "1" : "0"
            if gotLearnable != cols[2] {
              personalMismatch("whether '\(cols[1])' is learnable", cols[2], gotLearnable)
            }
          case "C":
            guard cols.count >= 3, let count = Int(cols[1]) else {
              fail("Bad line about the owner's words: \(rawLine)")
            }
            let gotCost = String(GlidePersonal.costOfCount(count))
            if gotCost != cols[2] {
              personalMismatch("cost of a word used \(count) times", cols[2], gotCost)
            }
          case "S":
            guard cols.count >= 3 else { fail("Bad line about the owner's words: \(rawLine)") }
            sawSaved = true
            // Text a glide cannot write is not learned, so it leaves no trace in the checksum.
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
            // The file the words are kept in reads back to the same words.
            let again = GlidePersonal.parse(saved)
            if !(sameBytes(again.serialize(), saved) && again.size == mine.size) {
              personalMismatch(
                "saved words read back", "the same \(mine.size) words",
                "\(again.size) words, or the same number written differently")
            }
            let otherKind = GlidePersonal.parse("not a word file")
            if otherKind.size != 0 {
              personalMismatch("a file of another kind", "0 words", "\(otherKind.size) words")
            }
            let brokenText: String = saved + "broken line\nx\ty\t0\t1\n"
            let withBroken = GlidePersonal.parse(brokenText)
            if withBroken.size != mine.size {
              personalMismatch(
                "saved words followed by broken lines", "\(mine.size) words",
                "\(withBroken.size) words")
            }
            let fromV1 = GlidePersonal.parse("VMP1\nഷിജുമോൻ\tshijumon\t2\t20000\n")
            if fromV1.size != 1 || fromV1.clusterCount == 0 {
              personalMismatch(
                "legacy VMP1 parse with cluster backfill", "1 word and >=1 cluster",
                "\(fromV1.size) words, \(fromV1.clusterCount) clusters")
            }
          case "E":
            guard cols.count >= 3 else { fail("Bad line about the owner's words: \(rawLine)") }
            sawMany = true
            let many = GlidePersonal()
            for i in 0..<(GlidePersonal.maxWords + 400) {
              many.learn(numberedWord(i), typed: "", weight: 1 + (i % 3), day: 100 + (i % 7))
            }
            let wantMany = "size=\(cols[1]) checksum=\(cols[2])"
            let gotMany = "size=\(many.size) checksum=\(fnv(many.serialize()))"
            if gotMany != wantMany {
              personalMismatch("more words than the store holds", wantMany, gotMany)
            }
          case "D":
            guard cols.count >= 7, !cols[1].isEmpty else {
              fail("Bad line about the owner's words: \(rawLine)")
            }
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
            fail("Unknown kind of line about the owner's words: \(rawLine)")
          }
        }
        if personalLines == 0 { fail("No lines about the owner's words in \(personalPath)") }
        if !sawSaved || !sawMany || personalStrokes == 0 {
          fail("The lines about the owner's words in \(personalPath) lack an S, an E or a D line")
        }

        // Forgotten again: suggestions are what they were.
        dec.setPersonal(GlidePersonal.Snapshot.empty)
        for i in 0..<plainStrokes.count {
          let before = plainBefore[i]
          let after = decodeLists(plainStrokes[i], "", false)
          if !(after[0] == before[0] && sameBytes(after[1], before[1]) && sameBytes(after[2], before[2])) {
            personalMismatch(
              "glide '\(plainStrokes[i])' once the words are forgotten",
              "continue=\(before[0]) new=[\(before[1])] join=[\(before[2])]",
              "continue=\(after[0]) new=[\(after[1])] join=[\(after[2])]")
          }
        }
      }

      if personalMismatches > 0 {
        fputs(
          "FAIL: The owner's words differ from the Android golden file in \(personalMismatches) checks (\(personalLines) lines)\n",
          stderr)
      }
      if goldenMismatches > 0 || personalMismatches > 0 {
        for line in laterReport {
          print(line)
        }
        exit(1)
      }
      let modelSize = "words=\(dec.wordCount), spellings=\(dec.templateCount), units=\(dec.unitCount), subwords=\(dec.subwordVocabCount), sw-ngrams=\(dec.subwordNgramCount)"
      // How long the decoder takes on this machine, so a slow port shows up in the build log.
      let sortedMs = decodeMs.sorted()
      let timing = String(
        format: "load %.0f ms; per stroke median %.2f ms, p95 %.2f ms, max %.2f ms",
        loadMs,
        sortedMs[sortedMs.count / 2],
        sortedMs[min(sortedMs.count - 1, sortedMs.count * 95 / 100)],
        sortedMs[sortedMs.count - 1])
      var ownersWords = ""
      if personalChecked {
        ownersWords = ", owner's words \(personalLines)/\(personalLines) lines (\(personalStrokes) strokes)"
      }
      print("[PASS] Glide decoder matches the Android golden file: \(goldenCases)/\(goldenCases) strokes\(ownersWords) (\(modelSize), n-grams=\(dec.ngramCount); \(timing))")
      if !personalChecked {
        print("[SKIP] Owner's words golden check: pass <personal_golden.tsv> as the fifth argument to run it")
      }
    } else {
      print("[SKIP] Glide decoder golden check: pass <model.bin> <glide_golden.tsv> to run it")
    }

    // 7. Key geometry and color grid: match all 6,426 rows emitted by Android's KeyGeometryTest.
    if CommandLine.arguments.count >= 5 {
      let geoPath = CommandLine.arguments[4]
      let geoText = try String(contentsOfFile: geoPath, encoding: .utf8)
      var geo = KeyGeometry()
      var geoRows = 0
      var colorRows = 0
      var geoMismatches = 0
      func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) <= 0.002 }
      for rawLine in geoText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        if rawLine.isEmpty || rawLine.hasPrefix("#") { continue }
        let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        if cols[0] == "color" {
          guard cols.count >= 5, let f = Int(cols[1]), let t = Int(cols[2]) else {
            fail("Bad color golden line: \(rawLine)")
          }
          let c = KeyboardColors.colorOf(family: f, tone: t)
          let ink = KeyboardColors.contrastInk(c)
          let gotC = String(format: "%06X", c & 0xFFFFFF)
          let gotInk = String(format: "%06X", ink & 0xFFFFFF)
          colorRows += 1
          if gotC != cols[3] || gotInk != cols[4] {
            geoMismatches += 1
            if geoMismatches <= 20 {
              print("MISMATCH color (\(f),\(t)): expected \(cols[3])/\(cols[4]), got \(gotC)/\(gotInk)")
            }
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
            fail("Bad geometry golden line: \(rawLine)")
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
            geoMismatches += 1
            if geoMismatches <= 20 {
              print("MISMATCH geo \(rawLine)")
              print(String(
                format: "  actual: %.3f %.3f %.3f %.3f %.3f %.3f %.3f %d",
                geo.capH, geo.rowGap, geo.topPad, geo.bottomGap,
                geo.square, geo.glyphBasis, geo.height, gotMaxH))
            }
          }
        }
      }
      let totalRows = geoRows + colorRows
      assertEq(totalRows, 6426, "geometry_golden.tsv row count")
      if geoMismatches > 0 {
        fail("Key geometry/color differs from Android golden file in \(geoMismatches) rows")
      }
      print("[PASS] Key geometry & colors match Android golden file: \(totalRows)/\(totalRows) rows (\(geoRows) geometry, \(colorRows) colors)")
    } else {
      print("[SKIP] Key geometry golden check: pass <geometry_golden.tsv> to run it")
    }
    print("ALL IOS SWIFT + C++17 LOGIC TESTS PASSED")
  }
}
