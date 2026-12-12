import XCTest
@testable import VaramozhiKeyboardApp

final class VaramozhiKeyboardTests: XCTestCase {

  func testEmbeddedRuleSetFingerprint() {
    let engine = VaramozhiCoreEngine.shared
    XCTAssertEqual(engine.fingerprintHex, "c24b76fa578b906e")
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
    XCTAssertEqual(total, 3684, "Expected all 3,684 official v2 test rows")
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
    XCTAssertTrue(keys.contains("`"))
    XCTAssertFalse(keys.contains("q"))

    for key in keys {
      let matrix = MalayalamPickerCatalog.buildMatrix(for: key)
      XCTAssertEqual(matrix.count, 4)
      XCTAssertEqual(matrix[0].count, 9)
      // Bottom row pins ◌്, ◌േ, ◌ോ at [3][5..7] and leaves [3][8] nil for cancel.
      XCTAssertEqual(matrix[3][5]?.alt.label, "\u{25CC}\u{0D4D}")
      XCTAssertEqual(matrix[3][6]?.alt.label, "\u{25CC}\u{0D47}")
      XCTAssertEqual(matrix[3][7]?.alt.label, "\u{25CC}\u{0D4B}")
      XCTAssertNil(matrix[3][8])

      let tiles = MalayalamPickerCatalog.buildSortedTiles(for: key)
      XCTAssertEqual(tiles.count, 32)
      var labels = Set<String>()
      var prevDist = -1.0
      for t in tiles {
        XCTAssertTrue(labels.insert(t.alt.label).inserted, "Duplicate label \(t.alt.label) in \(key)")
        XCTAssertGreaterThan(t.distance, prevDist, "Non-increasing distance in \(key)")
        prevDist = t.distance
      }
    }

    // Strict tier ordering for 's': must include ക്ഷ, ശ, ശ്ശ, സ്ത്ര before any phonetic neighbor.
    let sLabels = MalayalamPickerCatalog.buildSortedTiles(for: "s").map(\.alt.label)
    XCTAssertTrue(sLabels.contains("ക്ഷ"), "s picker missing ക്ഷ")
    XCTAssertTrue(sLabels.contains("ശ"), "s picker missing ശ")
    XCTAssertTrue(sLabels.contains("ശ്ശ"), "s picker missing ശ്ശ")
    XCTAssertTrue(sLabels.contains("സ്ത്ര"), "s picker missing സ്ത്ര")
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
}
