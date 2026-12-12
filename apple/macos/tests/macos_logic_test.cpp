#include <cassert>
#include <iostream>
#include <string>
#include <vector>

#include "embedded_rules.h"
#include "macos_ime_logic.h"
#include "utf_util.h"

using namespace varamozhi;
using namespace varamozhi::macos;

namespace {

std::string TypeWord(MacosImeLogic* logic, const std::string& keys) {
  std::u16string committed;
  for (char c : keys) {
    KeyAction act = logic->HandlePrintableAscii(static_cast<char16_t>(c));
    if (act.has_commit) committed.append(act.commit_text);
  }
  committed.append(logic->FlushComposition());
  return Utf16ToUtf8(committed);
}

void TestBasicTransliteration() {
  MacosImeLogic logic(GetEmbeddedRuleSet());
  assert(TypeWord(&logic, "malayaaLam") == "മലയാളം");
  assert(TypeWord(&logic, "namaskaaram ") == "നമസ്കാരം ");
  assert(TypeWord(&logic, "ente") == "എൻ്റെ");
  assert(TypeWord(&logic, "ksha") == "ക്ഷ");
  assert(TypeWord(&logic, "\\Unicode") == "Unicode");
  assert(TypeWord(&logic, ":heart") == "❤️");
}

void TestBackspaceInsideComposition() {
  MacosImeLogic logic(GetEmbeddedRuleSet());
  logic.HandlePrintableAscii(u'k');
  logic.HandlePrintableAscii(u'a');
  assert(Utf16ToUtf8(logic.MarkedText()) == "ക");
  KeyAction bs = logic.HandleBackspace();
  assert(bs.handled);
  assert(bs.marked_text.empty());
  assert(!logic.HasMarkedText());
  KeyAction bs2 = logic.HandleBackspace();
  assert(!bs2.handled);
}

void TestRepositionedCursorContext() {
  struct Case {
    const char* before;
    const char* keys;
    const char* expect;
    size_t expect_replace;
  };
  Case cases[] = {
      {"സ", "u", "സു", 1},
      {"സ", "uu", "സൂ", 1},
      {"സ", "i", "സി", 1},
      {"സ", "e", "സെ", 1},
      {"സ", "ea", "സേ", 1},
      {"സ", "o", "സൊ", 1},
      {"സ", "oa", "സോ", 1},
      {"സ", "a", "സാ", 1},
      {"സ", "R", "സൃ", 1},
      {"സ", "`", "സ്", 1},
      {"സ്", "u", "സു", 2},
      {"ൻ", "u", "നു", 1},
      {"അ", "a", "ആ", 1},
  };
  for (const auto& tc : cases) {
    MacosImeLogic logic(GetEmbeddedRuleSet());
    std::u16string before = Utf8ToUtf16(tc.before);
    std::u16string keys = Utf8ToUtf16(tc.keys);
    KeyAction first = logic.HandlePrintableAscii(keys[0], before);
    assert(first.handled);
    assert(first.replace_before_units == tc.expect_replace);
    for (size_t i = 1; i < keys.size(); ++i) {
      logic.HandlePrintableAscii(keys[i]);
    }
    std::string got = Utf16ToUtf8(logic.FlushComposition());
    if (got != tc.expect) {
      std::cerr << "FAIL reposition: " << tc.before << " + " << tc.keys << " -> " << got
                << " (expected " << tc.expect << ")\n";
      assert(false);
    }
  }
  // Non-interacting consonant after സ should NOT replace സ.
  MacosImeLogic logic(GetEmbeddedRuleSet());
  KeyAction k_act = logic.HandlePrintableAscii(u'k', Utf8ToUtf16("സ"));
  assert(k_act.handled);
  assert(k_act.replace_before_units == 0);
  assert(Utf16ToUtf8(k_act.marked_text) == "ക്");
}

void TestEnglishModeToggle() {
  MacosImeLogic logic(GetEmbeddedRuleSet());
  logic.SetMalayalamEnabled(false);
  assert(!logic.HandlePrintableAscii(u'a').handled);
  logic.SetMalayalamEnabled(true);
  assert(logic.HandlePrintableAscii(u'a').handled);
}

}  // namespace

int main() {
  auto rs = GetEmbeddedRuleSet();
  assert(rs && rs->fingerprint == 0x3b330dd11c448093ULL);
  TestBasicTransliteration();
  TestBackspaceInsideComposition();
  TestRepositionedCursorContext();
  TestEnglishModeToggle();
  std::cout << "ALL MACOS IME LOGIC TESTS PASSED (fingerprint=0x" << std::hex << rs->fingerprint
            << std::dec << ")\n";
  return 0;
}
