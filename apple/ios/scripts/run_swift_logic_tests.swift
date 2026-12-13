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
    guard CommandLine.arguments.count >= 2 else {
      fail("Usage: varamozhi_ios_logic_test <path/to/Tests.tsv>")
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
    if !keys.contains("`") || keys.contains("q") { fail("picker must contain ` and not q") }
    let curatedKeys: Set<String> = ["a", "e", "i", "o", "u", "`"]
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

    // 6. Offline Glide V2 exact-pinned 3-layer decoder (words + morphology + subwords)
    if CommandLine.arguments.count >= 3 {
      let dictPath = CommandLine.arguments[2]
      let dec = try GlideDecoder.load(fromFile: dictPath)
      if dec.entryCount < 10000 { fail("Glide dict W too small: \(dec.entryCount)") }
      if dec.stemCount < 2000 { fail("Glide dict S too small: \(dec.stemCount)") }
      if dec.suffixCount < 200 { fail("Glide dict X too small: \(dec.suffixCount)") }
      if dec.pieceCount < 1000 { fail("Glide dict P too small: \(dec.pieceCount)") }
      let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
      let xOff: [Float] = [0.5, 1.0, 2.0]
      func center(_ ch: Character) -> (Float, Float) {
        for (r, row) in rows.enumerated() {
          if let idx = row.firstIndex(of: ch) {
            return (xOff[r] + Float(row.distance(from: row.startIndex, to: idx)), Float(r))
          }
        }
        fail("Unknown key \(ch)")
      }
      func makeSwipe(_ s: String) -> ([Float], [Float]) {
        let pts = s.map(center)
        var xs: [Float] = [], ys: [Float] = []
        for i in 0..<(pts.count - 1) {
          for step in 0..<5 {
            let t = Float(step) / 5.0
            xs.append(pts[i].0 + t * (pts[i + 1].0 - pts[i].0))
            ys.append(pts[i].1 + t * (pts[i + 1].1 - pts[i].1))
          }
        }
        xs.append(pts.last!.0); ys.append(pts.last!.1)
        return (xs, ys)
      }
      let glideCases: [(String, String)] = [
        // Layer 1 exact words
        ("ente", "എൻ്റെ"), ("ninte", "നിൻ്റെ"), ("thante", "തൻ്റെ"),
        ("njan", "ഞാൻ"), ("malayalam", "മലയാളം"), ("keralam", "കേരളം"),
        ("namaskaram", "നമസ്കാരം"), ("varamozhi", "വരമൊഴി"), ("sulekha", "സൂലേഖ"),
        ("gogle", "ഗൂഗിൾ"), ("whatsap", "വാട്സാപ്പ്"),
        // Layer 2 agglutinative inflections
        ("keralathil", "കേരളത്തിൽ"), ("keralathinte", "കേരളത്തിൻ്റെ"),
        ("varamozhiyil", "വരമൊഴിയിൽ"), ("goglil", "ഗൂഗിളിൽ"),
        ("whatsapil", "വാട്സാപ്പിൽ"), ("kozhikoteku", "കോഴിക്കോട്ടേക്ക്"),
        ("bengaluruvil", "ബെംഗളൂരുവിൽ"), ("landanil", "ലണ്ടനിൽ"),
        ("cheyumpol", "ചെയ്യുമ്പോൾ"),
        // Layer 3 unseen names, brands, places & 2-morpheme compounds
        ("krishnakumar", "കൃഷ്ണകുമാർ"), ("hariprasad", "ഹരിപ്രസാദ്"),
        ("ramachandran", "രാമചന്ദ്രൻ"), ("kotarakara", "കൊട്ടാരക്കര"),
        ("perinthalmana", "പെരിന്തൽമണ്ണ"), ("muvatupuzha", "മൂവാറ്റുപുഴ"),
        ("zomato", "സൊമാറ്റോ"), ("lakshmidevi", "ലക്ഷ്മിദേവി"),
        ("devanandan", "ദേവനന്ദൻ"), ("shyamprasad", "ശ്യാംപ്രസാദ്"),
      ]
      for (path, expect) in glideCases {
        let (xs, ys) = makeSwipe(path)
        let cands = dec.decodeCandidates(
          xs: xs, ys: ys, startChar: path.first, endChar: path.last,
          preferJoin: false, maxResults: 16
        )
        if cands.isEmpty { fail("glide \(path) returned empty candidates") }
        let words = cands.map { $0.word }
        assertEq(words[0], expect, "glide \(path) (top5=\(words.prefix(5)))")
      }
      // Strict endpoint pinning check: e..e must not leak neighbor-letter words like വേണ്ടേ / രണ്ടേ
      let (exs, eys) = makeSwipe("ente")
      let eWords = dec.decodeCandidates(
        xs: exs, ys: eys, startChar: "e", endChar: "e", preferJoin: false, maxResults: 16
      ).map { $0.word }
      if eWords.contains("വേണ്ടേ") || eWords.contains("രണ്ടേ") {
        fail("Endpoint pinning leaked neighbor word in ente: \(eWords)")
      }
      // Split-chunk whole-akshara multi-glide test: thiru + vana + ntha + pu + ram + nala -> തിരുവനന്തപുരം നല്ല
      let splitSeq = ["thiru", "vana", "ntha", "pu", "ram", "nala"]
      var prevJoin = false
      var composed = ""
      for part in splitSeq {
        let (xs, ys) = makeSwipe(part)
        let cands = dec.decodeCandidates(
          xs: xs, ys: ys, startChar: part.first, endChar: part.last,
          preferJoin: prevJoin, maxResults: 16
        )
        guard let top = cands.first else { fail("split chunk \(part) returned empty") }
        let attach = !composed.isEmpty && (prevJoin || top.boundSuffix)
        if !composed.isEmpty && !attach { composed += " " }
        composed += top.word
        prevJoin = top.joinPrefix
      }
      assertEq(composed, "തിരുവനന്തപുരം നല്ല", "split-chunk multi-glide")
      // Akshara-by-akshara composition of സ്തുതിപാഠകർ (including sthu -> സ്തു and tha -> ഠ without letter doubling)
      let sthuthiSteps: [(String, String)] = [
        ("sthu", "സ്തു"), ("thi", "തി"), ("pa", "പാ"), ("tha", "ഠ"), ("kar", "കർ"), ("nala", "നല്ല"),
      ]
      prevJoin = false
      var sthuthiOut = ""
      for (part, want) in sthuthiSteps {
        let (xs, ys) = makeSwipe(part)
        let cands = dec.decodeCandidates(
          xs: xs, ys: ys, startChar: part.first, endChar: part.last,
          preferJoin: prevJoin, maxResults: 24
        )
        guard let picked = cands.first(where: { $0.word == want }) else {
          fail("akshara \(part) missing \(want); got \(cands.prefix(10).map { $0.word })")
        }
        let attach = !sthuthiOut.isEmpty && (prevJoin || picked.boundSuffix)
        if !sthuthiOut.isEmpty && !attach { sthuthiOut += " " }
        sthuthiOut += picked.word
        prevJoin = picked.joinPrefix
      }
      assertEq(sthuthiOut, "സ്തുതിപാഠകർ നല്ല", "akshara-by-akshara സ്തുതിപാഠകർ")
      // Double-letter / case-folded homograph coverage check (e.g. പാഠം, പടം+പാദം, കള+കല)
      let (pxs, pys) = makeSwipe("padam")
      let padamWords = dec.decodeCandidates(
        xs: pxs, ys: pys, startChar: "p", endChar: "m", preferJoin: false, maxResults: 16
      ).map { $0.word }
      if !padamWords.contains("പടം") || !padamWords.contains("പാദം") {
        fail("padam missing homographs പടം/പാദം: \(padamWords)")
      }
      // Adversarial gibberish check: random consonant swipes must reject cleanly instead of emitting salad
      for junk in ["vshkhrj", "vshxkzj", "zxcvbj", "bghjxz"] {
        let (xs, ys) = makeSwipe(junk)
        let cands = dec.decodeCandidates(
          xs: xs, ys: ys, startChar: junk.first, endChar: junk.last,
          preferJoin: false, maxResults: 16
        )
        if !cands.isEmpty {
          fail("gibberish swipe \(junk) unexpectedly produced \(cands.map { $0.word })")
        }
      }
      print("[PASS] Glide V2 split-chunk decoder (W=\(dec.entryCount), S=\(dec.stemCount), X=\(dec.suffixCount), P=\(dec.pieceCount)): \(glideCases.count)/\(glideCases.count) L1+L2+L3 + തിരുവനന്തപുരം + സ്തുതിപാഠകർ + 0 gibberish")
    }
    print("ALL IOS SWIFT + C++17 LOGIC TESTS PASSED")
  }
}
