#ifndef VARAMOZHI_CORE_MOZHI_ENGINE_H_
#define VARAMOZHI_CORE_MOZHI_ENGINE_H_

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>

#include "rule_compiler.h"

namespace varamozhi {

// Atomic document edit produced by a single keystroke or Backspace.
// The host IME deletes `back` UTF-16 code units immediately before the caret
// and inserts `insert` in their place.
struct EditOp {
  size_t back = 0;
  std::u16string insert;
};

// Stateful keystroke-by-keystroke Mozhi 2 transliteration session.
// Designed for direct embedding in a Windows TSF Text Input Processor
// (and portable across Linux/macOS/Windows unit tests).
class MozhiSession {
 public:
  // Constructs a session using `rules` (defaults to embedded Mozhi 2 rules if null).
  explicit MozhiSession(std::shared_ptr<const RuleSet> rules = nullptr);

  // Hot-swaps the active RuleSet safely without losing current typing state.
  void SetRuleSet(std::shared_ptr<const RuleSet> rules);
  std::shared_ptr<const RuleSet> GetRuleSet() const { return rules_; }

  // Clears lookback & word buffer history (call on focus change, arrow keys,
  // Enter, Tab, Escape, Ctrl shortcuts, or IME mode toggle).
  void ClearHistory();

  // Returns true if the session currently tracks an active non-empty word
  // before the caret (used by TSF to decide when to intercept VK_BACK).
  bool HasActiveWord() const { return !state_.curr.text.empty(); }

  // Processes one typed UTF-16 code unit `ch` given the surrounding text
  // immediately before the caret (`chars_before_caret`, typically up to 32
  // WCHARs read from the TSF document). Automatically resynchronizes if the
  // caret jumped or external edits occurred.
  EditOp Translate(char16_t ch, std::u16string_view chars_before_caret);

  // Processes a keystroke without external document context (pure stream mode).
  EditOp TranslateStep(char16_t ch);

  // Processes Backspace given the text currently before the caret (BEFORE
  // deletion). When `back_units == 1`, automatically expands across surrogate
  // pairs and emoji grapheme clusters (variation selectors, ZWJ chains, skin
  // tones, regional indicator flag pairs) while deleting 1 code unit for
  // Malayalam/BMP characters. Updates internal state and returns the EditOp
  // (`{delete_units, u""}`) to apply to the document.
  EditOp ProcessBackspace(std::u16string_view chars_before_caret, size_t back_units = 1);

  // Batch transliteration helper (stateless with respect to the session's
  // interactive state; uses a fresh temporary state with the active RuleSet).
  std::u16string Transliterate(std::u16string_view input) const;

 private:
  struct BufferState {
    std::u16string text;
    int transat = -1;
  };

  struct EngineState {
    BufferState prev;
    BufferState curr;
    std::u16string ambi;
    int32_t active_style_idx = -1;
    std::u16string scratch_str;
    std::u16string scratch_ambi;
  };

  static EditOp ApplyKeystroke(const RuleSet& rs, EngineState* state, char16_t ch);
  void SyncWithContext(std::u16string_view chars_before_caret);

  std::shared_ptr<const RuleSet> rules_;
  EngineState state_;
  bool has_history_ = false;
};

}  // namespace varamozhi

#endif  // VARAMOZHI_CORE_MOZHI_ENGINE_H_
