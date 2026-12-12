#ifndef VARAMOZHI_MACOS_IME_LOGIC_H_
#define VARAMOZHI_MACOS_IME_LOGIC_H_

#include <algorithm>
#include <cstddef>
#include <memory>
#include <string>
#include <string_view>

#include "mozhi_engine.h"
#include "utf_util.h"

namespace varamozhi {
namespace macos {

// Result of handling a single keystroke inside the macOS IMKit controller.
struct KeyAction {
  bool handled = false;
  size_t replace_before_units = 0;  // UTF-16 units before caret absorbed into marked text.
  bool has_commit = false;
  std::u16string commit_text;
  bool update_marked = false;
  std::u16string marked_text;
};

inline bool IsMalayalamCombiningSign(char16_t c) {
  return (c >= 0x0D00 && c <= 0x0D03) || c == 0x0D3B || c == 0x0D3C ||
         (c >= 0x0D3E && c <= 0x0D4D) || c == 0x0D57 || c == 0x0D62 || c == 0x0D63;
}

inline bool IsBareMalayalamConsonant(char16_t c) {
  return c >= 0x0D15 && c <= 0x0D3A;
}

inline bool IsRepositionVowelStarter(char16_t c) {
  return c == u'i' || c == u'u' || c == u'e' || c == u'o' || c == u'I' || c == u'U' ||
         c == u'E' || c == u'O' || c == u'A' || c == u'R';
}

inline std::u16string ExtractTrailingMalayalamContext(std::u16string_view before) {
  size_t end = before.size();
  size_t start = end;
  while (start > 0 && (end - start) < 8) {
    char16_t c = before[start - 1];
    bool is_ml = (c >= 0x0D00 && c <= 0x0D7F) || c == 0x200C || c == 0x200D;
    if (!is_ml) break;
    --start;
  }
  return std::u16string(before.substr(start, end - start));
}

// Pure C++17 keystroke and composition state machine backing VaramozhiInputController.
class MacosImeLogic {
 public:
  static constexpr size_t kMaxComposedUnits = 64;
  static constexpr size_t kKeepTailUnits = 16;

  explicit MacosImeLogic(std::shared_ptr<const RuleSet> rules = nullptr)
      : session_(std::move(rules)) {}

  void SetRuleSet(std::shared_ptr<const RuleSet> rules) { session_.SetRuleSet(std::move(rules)); }
  std::shared_ptr<const RuleSet> GetRuleSet() const { return session_.GetRuleSet(); }

  void SetMalayalamEnabled(bool enabled) { malayalam_enabled_ = enabled; }
  bool IsMalayalamEnabled() const { return malayalam_enabled_; }
  bool HasMarkedText() const { return !composed_.empty(); }
  const std::u16string& MarkedText() const { return composed_; }

  KeyAction HandlePrintableAscii(char16_t ch, std::u16string_view chars_before_caret = {}) {
    KeyAction act;
    if (!malayalam_enabled_) {
      return act;
    }
    if (ch == u' ') {
      if (composed_.empty() && !session_.HasActiveWord()) {
        return act;
      }
      EditOp op = session_.Translate(u' ', composed_);
      ApplyEdit(op);
      act.handled = true;
      act.has_commit = true;
      act.commit_text = std::move(composed_);
      act.update_marked = true;
      act.marked_text.clear();
      composed_.clear();
      session_.ClearHistory();
      return act;
    }
    if (ch < 0x21 || ch > 0x7E) {
      return act;
    }

    // If starting fresh right after committed Malayalam text (repositioned caret), check whether
    // `ch` attaches to or modifies that trailing Malayalam context (e.g. സ|നിൽ + u -> സുനിൽ).
    if (composed_.empty() && !chars_before_caret.empty()) {
      std::u16string ctx = ExtractTrailingMalayalamContext(chars_before_caret);
      if (!ctx.empty()) {
        std::u16string seed = ctx;
        if (IsBareMalayalamConsonant(ctx.back()) && IsRepositionVowelStarter(ch)) {
          seed.push_back(0x0D4D);
        }
        MozhiSession probe(session_.GetRuleSet());
        EditOp pop = probe.Translate(ch, seed);
        std::u16string cand = seed;
        cand.erase(cand.size() - std::min(pop.back, cand.size()));
        cand.append(pop.insert);
        bool interacts =
            cand.size() < ctx.size() || cand.compare(0, ctx.size(), ctx) != 0 ||
            (cand.size() > ctx.size() && IsMalayalamCombiningSign(cand[ctx.size()]));
        if (interacts) {
          session_.ClearHistory();
          EditOp op = session_.Translate(ch, seed);
          composed_ = seed;
          ApplyEdit(op);
          act.handled = true;
          act.replace_before_units = ctx.size();
          act.update_marked = true;
          act.marked_text = composed_;
          return act;
        }
      }
    }

    EditOp op = session_.Translate(ch, composed_);
    ApplyEdit(op);
    act.handled = true;
    act.update_marked = true;

    if (composed_.size() > kMaxComposedUnits) {
      size_t split = composed_.size() - kKeepTailUnits;
      // Do not split a UTF-16 surrogate pair.
      if (split > 0 && split < composed_.size() &&
          composed_[split] >= 0xDC00 && composed_[split] <= 0xDFFF) {
        --split;
      }
      act.has_commit = true;
      act.commit_text = composed_.substr(0, split);
      composed_.erase(0, split);
    }
    act.marked_text = composed_;
    return act;
  }

  KeyAction HandleBackspace() {
    KeyAction act;
    if (!malayalam_enabled_ || composed_.empty()) {
      session_.ClearHistory();
      return act;
    }
    EditOp op = session_.ProcessBackspace(composed_, 1);
    ApplyEdit(op);
    act.handled = true;
    act.update_marked = true;
    act.marked_text = composed_;
    if (composed_.empty()) {
      session_.ClearHistory();
    }
    return act;
  }

  std::u16string FlushComposition() {
    session_.ClearHistory();
    std::u16string out = std::move(composed_);
    composed_.clear();
    return out;
  }

 private:
  void ApplyEdit(const EditOp& op) {
    const size_t erase_n = std::min(op.back, composed_.size());
    composed_.erase(composed_.size() - erase_n);
    composed_.append(op.insert);
  }

  MozhiSession session_;
  std::u16string composed_;
  bool malayalam_enabled_ = true;
};

}  // namespace macos
}  // namespace varamozhi

#endif  // VARAMOZHI_MACOS_IME_LOGIC_H_
