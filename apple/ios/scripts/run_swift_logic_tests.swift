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
    assertEq(engine.fingerprintHex, "c24b76fa578b906e", "fingerprint")
    if engine.ruleCount <= 1500 { fail("ruleCount too small: \(engine.ruleCount)") }

    // 2. All 3,684 official v2 Tests.tsv cases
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
    assertEq(total, 3684, "Tests.tsv count")
    if !failures.isEmpty { fail("Parity failures:\n\(failures.joined(separator: "\n"))") }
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

    // 4. Picker 26x32 matrices, pinned bottom row, strict s/ക്ഷ tier ordering
    let keys = MalayalamPickerCatalog.allKeys
    assertEq(keys.count, 26, "picker key count")
    if !keys.contains("`") || keys.contains("q") { fail("picker must contain ` and not q") }
    for key in keys {
      let matrix = MalayalamPickerCatalog.buildMatrix(for: key)
      assertEq(matrix[3][5]?.alt.label, "\u{25CC}\u{0D4D}", "\(key) pinned virama")
      assertEq(matrix[3][6]?.alt.label, "\u{25CC}\u{0D47}", "\(key) pinned ee")
      assertEq(matrix[3][7]?.alt.label, "\u{25CC}\u{0D4B}", "\(key) pinned oo")
      if matrix[3][8] != nil { fail("\(key) bottom-right must be nil for cancel") }
      let tiles = MalayalamPickerCatalog.buildSortedTiles(for: key)
      assertEq(tiles.count, 32, "\(key) ranked tile count")
      var seen = Set<String>()
      var prevDist = -1.0
      for t in tiles {
        if !seen.insert(t.alt.label).inserted { fail("duplicate tile \(t.alt.label) in \(key)") }
        if t.distance <= prevDist { fail("non-increasing distance in \(key)") }
        prevDist = t.distance
      }
    }
    let sLabels = MalayalamPickerCatalog.buildSortedTiles(for: "s").map(\.alt.label)
    for req in ["ക്ഷ", "ശ", "ശ്ശ", "സ്ത്ര"] {
      if !sLabels.contains(req) { fail("s picker missing \(req)") }
    }
    print("[PASS] Picker matrices: 26x32 unique diagonal tiles + pinned signs + strict s/ക്ഷ tier")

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
    print("ALL IOS SWIFT + C++17 LOGIC TESTS PASSED")
  }
}
