#include "mozhi_engine.h"

#include <algorithm>
#include <array>
#include <limits>

#include "embedded_rules.h"
#include "utf_util.h"

namespace varamozhi {

namespace {

constexpr size_t kMinTruncatedContextWindow = 24;
constexpr size_t kMaxSyncedTokenLen = 64;
constexpr size_t kMinContextWindowCap = 64;
constexpr uint32_t kBuiltinSpecRank = (std::numeric_limits<uint32_t>::max)();

constexpr std::array<uint8_t, 128> MakeEng1Table() {
  std::array<uint8_t, 128> t{};
  for (int c = 'A'; c <= 'Z'; ++c) t[static_cast<size_t>(c)] = 1;
  for (int c = 'a'; c <= 'z'; ++c) t[static_cast<size_t>(c)] = 1;
  t[static_cast<size_t>('`')] = 1;
  t[static_cast<size_t>('$')] = 1;
  t[static_cast<size_t>('~')] = 1;
  return t;
}

constexpr std::array<uint8_t, 128> MakeEng2Table() {
  std::array<uint8_t, 128> t{};
  for (int c = 'A'; c <= 'Z'; ++c) t[static_cast<size_t>(c)] = 1;
  for (int c = 'a'; c <= 'z'; ++c) t[static_cast<size_t>(c)] = 1;
  for (int c = '0'; c <= '9'; ++c) t[static_cast<size_t>(c)] = 1;
  t[static_cast<size_t>('`')] = 1;
  t[static_cast<size_t>('@')] = 1;
  t[static_cast<size_t>('.')] = 1;
  t[static_cast<size_t>('/')] = 1;
  t[static_cast<size_t>('$')] = 1;
  return t;
}

constexpr std::array<uint8_t, 128> MakeScTable() {
  std::array<uint8_t, 128> t{};
  for (int c = 'A'; c <= 'Z'; ++c) t[static_cast<size_t>(c)] = 1;
  for (int c = 'a'; c <= 'z'; ++c) t[static_cast<size_t>(c)] = 1;
  for (int c = '0'; c <= '9'; ++c) t[static_cast<size_t>(c)] = 1;
  t[static_cast<size_t>('_')] = 1;
  t[static_cast<size_t>('-')] = 1;
  t[static_cast<size_t>('\'')] = 1;
  t[static_cast<size_t>('(')] = 1;
  t[static_cast<size_t>(')')] = 1;
  t[static_cast<size_t>('*')] = 1;
  t[static_cast<size_t>('/')] = 1;
  t[static_cast<size_t>('\\')] = 1;
  return t;
}

constexpr std::array<uint8_t, 128> kEng1Ascii = MakeEng1Table();
constexpr std::array<uint8_t, 128> kEng2Ascii = MakeEng2Table();
constexpr std::array<uint8_t, 128> kScAscii = MakeScTable();

inline bool IsValidScChar(char16_t ch) {
  return (ch < 128u) ? (kScAscii[ch] != 0) : (ch >= 0x00C0u && ch <= 0x024Fu);
}

inline bool IsAsciiAlphaNum(char16_t ch) {
  return (ch >= u'A' && ch <= u'Z') ||
         (ch >= u'a' && ch <= u'z') ||
         (ch >= u'0' && ch <= u'9');
}

inline bool IsWordCharOrMalayalam(char16_t ch) {
  return IsAsciiAlphaNum(ch) || (ch >= 0x0D00u && ch <= 0x0D7Fu);
}

inline bool IsWhitespace(char16_t ch) {
  return ch == u' ' || ch == u'\t' || ch == u'\r' || ch == u'\n';
}

inline bool EndsWith(std::u16string_view text, std::u16string_view suffix) {
  return text.size() >= suffix.size() &&
         text.substr(text.size() - suffix.size()) == suffix;
}

// Decodes one Unicode scalar value ending at `pos` (`pos > 0`).
inline char32_t DecodePrevCodePoint(std::u16string_view s, size_t pos, size_t* prev_pos) {
  const char16_t c1 = s[pos - 1];
  if (c1 >= 0xDC00u && c1 <= 0xDFFFu && pos >= 2) {
    const char16_t c0 = s[pos - 2];
    if (c0 >= 0xD800u && c0 <= 0xDBFFu) {
      *prev_pos = pos - 2;
      return ((static_cast<char32_t>(c0) - 0xD800u) << 10) +
             (static_cast<char32_t>(c1) - 0xDC00u) + 0x10000u;
    }
  }
  *prev_pos = pos - 1;
  return static_cast<char32_t>(c1);
}

inline size_t AdvCodePoints(std::u16string_view s, size_t pos, size_t count) {
  for (size_t k = 0; k < count && pos < s.size(); ++k) {
    const char16_t c = s[pos];
    pos += (c >= 0xD800u && c <= 0xDBFFu && pos + 1 < s.size()) ? 2u : 1u;
  }
  return pos;
}

struct TransformResult {
  bool matched = false;
  int back = 0;
  std::u16string chars;
  uint32_t spec_rank = kBuiltinSpecRank;
  int32_t style_idx = -1;
  bool has_delim = false;
  bool has_ar = false;
  bool is_stylized = false;
  bool commit = false;
};

struct BestCandidate {
  size_t idx = (std::numeric_limits<size_t>::max)();
  uint32_t spec_rank = (std::numeric_limits<uint32_t>::max)();
  bool matched = false;
  int back = 0;
  std::u16string chars;
  int32_t style_idx = -1;
  bool has_delim = false;
  bool has_ar = false;
  bool is_stylized = false;
  bool commit = false;
};

inline bool IsBetter(size_t idx, uint32_t spec_rank, const BestCandidate& best) {
  return idx < best.idx || (idx == best.idx && spec_rank < best.spec_rank);
}

// =============================================================================
// Zero-Regex Reverse Suffix Trie Walker (v2)
// =============================================================================

void WalkRevTrie(const V2FastTables& v2, uint32_t node_idx, std::u16string_view str,
                 size_t pos, bool has_delim, size_t ch_len, BestCandidate* best) {
  const RevTrieNode& node = v2.trie_nodes[node_idx];
  if (node.leaf_count > 0) {
    const uint32_t* lidx_ptr = v2.trie_leaf_indices + node.leaf_offset;
    for (uint16_t i = 0; i < node.leaf_count; ++i) {
      const RevTrieLeaf& lf = v2.trie_leaves[lidx_ptr[i]];
      if (lf.has_delim && !has_delim) continue;
      if (IsBetter(pos, lf.spec_rank, *best)) {
        best->idx = pos;
        best->spec_rank = lf.spec_rank;
        best->matched = true;
        best->back =
            static_cast<int>(str.size() - pos) - (lf.has_delim ? 1 : 0) - static_cast<int>(ch_len);
        best->chars.clear();
        if (lf.has_capture && lf.after_tok > 0) {
          const size_t after_end =
              (lf.fixed_u16 >= 0) ? (pos + lf.after_tok) : AdvCodePoints(str, pos, lf.after_tok);
          best->chars.append(str.substr(pos, after_end - pos));
        }
        if (lf.repl_len > 0) {
          best->chars.append(v2.utf16_pool + lf.repl_offset, lf.repl_len);
        }
        best->style_idx = lf.style_idx;
        best->has_delim = lf.has_delim;
        best->has_ar = lf.has_ar;
        best->is_stylized = lf.is_stylized;
        best->commit = lf.commit;
      }
      break;
    }
  }

  if (pos == 0) return;
  size_t next_pos = 0;
  const char32_t cp = DecodePrevCodePoint(str, pos, &next_pos);

  if (node.exact_count > 0) {
    const RevTrieExactEdge* edges = v2.trie_exact_edges + node.exact_offset;
    if (node.exact_count <= 8u) {
      for (uint16_t i = 0; i < node.exact_count; ++i) {
        if (edges[i].cp == static_cast<uint32_t>(cp)) {
          WalkRevTrie(v2, edges[i].child_node, str, next_pos, has_delim, ch_len, best);
          break;
        }
      }
    } else {
      uint16_t lo = 0;
      uint16_t hi = node.exact_count;
      const uint32_t target = static_cast<uint32_t>(cp);
      while (lo < hi) {
        const uint16_t mid = static_cast<uint16_t>(lo + ((hi - lo) >> 1));
        if (edges[mid].cp < target) {
          lo = static_cast<uint16_t>(mid + 1);
        } else {
          hi = mid;
        }
      }
      if (lo < node.exact_count && edges[lo].cp == target) {
        WalkRevTrie(v2, edges[lo].child_node, str, next_pos, has_delim, ch_len, best);
      }
    }
  }

  if (node.class_count > 0) {
    const RevTrieClassEdge* cedges = v2.trie_class_edges + node.class_offset;
    for (uint16_t i = 0; i < node.class_count; ++i) {
      if (v2.classes[cedges[i].class_idx].Matches(cp, v2.class_extra_cps)) {
        WalkRevTrie(v2, cedges[i].child_node, str, next_pos, has_delim, ch_len, best);
      }
    }
  }
}

int32_t FindTrieRoot(const V2FastTables& v2, char32_t cp) {
  if (cp < 128u) return v2.trie_ascii_root ? v2.trie_ascii_root[cp] : -1;
  if (v2.trie_other_root_count == 0) return -1;
  size_t lo = 0;
  size_t hi = v2.trie_other_root_count;
  const uint32_t target = static_cast<uint32_t>(cp);
  while (lo < hi) {
    const size_t mid = lo + ((hi - lo) >> 1);
    if (v2.trie_other_roots[mid].cp < target) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo < v2.trie_other_root_count && v2.trie_other_roots[lo].cp == target) {
    return static_cast<int32_t>(v2.trie_other_roots[lo].node_idx);
  }
  return -1;
}

// =============================================================================
// O(1)-Reject Backward English Escape / Join Scanner (eng1 / eng2, zero regex)
// =============================================================================

void MatchEnglishFast(const V2FastTables& v2, std::u16string_view str, int transat,
                      bool has_delim, size_t ch_len, BestCandidate* best) {
  if (v2.literal_prefix == 0) return;
  const size_t len = str.size();
  const char16_t lc = str[len - 1];
  if (lc >= 128u) return;

  // eng2: ([a-zA-Z`@./0-9$])\u001D([a-zA-Z`@./0-9$]+) with 2-char pre-delimiter
  // lookback so `\foo/` -> `foo/` and `\go/link` -> `go/link` beat `o\u001D/` -> `👏`,
  // while preserving `\o/` -> `👏` and `o/` -> `ഒ/`.
  if (has_delim && kEng2Ascii[lc] && transat >= 1 && static_cast<size_t>(transat) < len - 1) {
    const size_t tp = static_cast<size_t>(transat);
    const char16_t pc = str[tp - 1];
    if (pc < 128u && kEng2Ascii[pc]) {
      bool ok = true;
      for (size_t p = len - 2; p > tp; --p) {
        if (str[p] >= 128u || !kEng2Ascii[str[p]]) {
          ok = false;
          break;
        }
      }
      if (ok) {
        const size_t idx =
            (tp >= 2 && str[tp - 2] < 128u && kEng2Ascii[str[tp - 2]]) ? (tp - 2) : (tp - 1);
        if (IsBetter(idx, kBuiltinSpecRank, *best)) {
          best->idx = idx;
          best->spec_rank = kBuiltinSpecRank;
          best->matched = true;
          best->back = static_cast<int>(len - idx) - 1 - static_cast<int>(ch_len);
          best->chars.assign(str.substr(idx, tp - idx));
          best->chars.append(str.substr(tp + 1));
          best->style_idx = -1;
          best->has_delim = true;
          best->has_ar = false;
          best->is_stylized = false;
          best->commit = false;
        }
      }
    }
  }

  // eng1: <literal_prefix>([a-zA-Z`$~]+)
  if (kEng1Ascii[lc]) {
    size_t p = len - 1;
    while (p > 0 && str[p - 1] < 128u && kEng1Ascii[str[p - 1]]) {
      --p;
    }
    if (p > 0 && str[p - 1] == v2.literal_prefix) {
      const size_t idx = p - 1;
      if (IsBetter(idx, kBuiltinSpecRank, *best)) {
        best->idx = idx;
        best->spec_rank = kBuiltinSpecRank;
        best->matched = true;
        best->back = static_cast<int>(len - idx) - static_cast<int>(ch_len);
        best->chars.assign(str.substr(p));
        best->style_idx = -1;
        best->has_delim = false;
        best->has_ar = false;
        best->is_stylized = false;
        best->commit = false;
      }
    }
  }
}

// =============================================================================
// Partition B: Stylized Continuation with Sticky `active_style_idx` + Back Scan
// =============================================================================

const StaticStylizedGlyph* FindV2StylizedGlyph(const V2FastTables& v2, char32_t cp) {
  if (v2.sty_glyph_count == 0) return nullptr;
  size_t lo = 0;
  size_t hi = v2.sty_glyph_count;
  const uint32_t target = static_cast<uint32_t>(cp);
  while (lo < hi) {
    const size_t mid = lo + ((hi - lo) >> 1);
    if (v2.sty_glyphs[mid].cp < target) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo < v2.sty_glyph_count && v2.sty_glyphs[lo].cp == target) {
    return &v2.sty_glyphs[lo];
  }
  return nullptr;
}

uint32_t DisambiguateStyleByBackwardScan(const V2FastTables& v2, std::u16string_view str,
                                         size_t pos, const StaticStylizedGlyph* cands) {
  while (pos > 0) {
    size_t prev_pos = 0;
    const char32_t cp = DecodePrevCodePoint(str, pos, &prev_pos);
    const StaticStylizedGlyph* ps = FindV2StylizedGlyph(v2, cp);
    if (!ps) break;
    if (ps->style_count == 1) {
      const uint8_t s0 = ps->styles[0];
      for (uint8_t k = 0; k < cands->style_count; ++k) {
        if (cands->styles[k] == s0) return s0;
      }
    }
    pos = prev_pos;
  }
  return cands->styles[0];
}

void TryStylizedContinuation(const V2FastTables& v2, std::u16string_view str,
                             char16_t last_ch, size_t ch_len, int32_t active_style_idx,
                             BestCandidate* best) {
  const size_t len = str.size();
  if (v2.sty_style_count == 0 || len < 3 || str[len - 2] != kTransDelim ||
      !IsAsciiAlphaNum(last_ch)) {
    return;
  }

  size_t idx = 0;
  const char32_t cp = DecodePrevCodePoint(str, len - 2, &idx);
  const StaticStylizedGlyph* g = FindV2StylizedGlyph(v2, cp);
  if (!g || g->style_count == 0) return;

  uint32_t chosen = g->styles[0];
  bool found_active = false;
  if (active_style_idx >= 0) {
    for (uint8_t k = 0; k < g->style_count; ++k) {
      if (static_cast<int32_t>(g->styles[k]) == active_style_idx) {
        chosen = g->styles[k];
        found_active = true;
        break;
      }
    }
  }
  if (!found_active && g->style_count > 1) {
    chosen = DisambiguateStyleByBackwardScan(v2, str, idx, g);
  }

  const StaticStylizedEntry& hit = v2.sty_tables[chosen * 128u + static_cast<size_t>(last_ch)];
  if (!hit.valid) return;
  if (IsBetter(idx, hit.spec_rank, *best)) {
    const size_t glyph_len = (len - 2) - idx;
    best->idx = idx;
    best->spec_rank = hit.spec_rank;
    best->matched = true;
    best->back = static_cast<int>(glyph_len) + 1 - static_cast<int>(ch_len);
    best->chars.assign(str.substr(idx, glyph_len));
    if (hit.repl_len > 0) {
      best->chars.append(v2.utf16_pool + hit.repl_offset, hit.repl_len);
    }
    best->style_idx = static_cast<int32_t>(chosen);
    best->has_delim = true;
    best->has_ar = false;
    best->is_stylized = true;
    best->commit = hit.commit;
  }
}

// =============================================================================
// Partition E1 & E2: Shortcode Prefix Trie + Related `?` Cycling
// =============================================================================

void TryEmojiTrie(const RuleSet& rs, std::u16string_view str, int transat,
                  bool has_delim, size_t ch_len, BestCandidate* best) {
  const char16_t sc_trig = rs.v2.shortcode_trigger;
  if (sc_trig == 0) return;
  const size_t len = str.size();
  const size_t search_start = has_delim ? static_cast<size_t>(transat + 1) : 0;
  // O(1) guard avoiding rfind(sc_trig) on 95%+ of keystrokes.
  if (search_start >= len - 1) return;

  const size_t colon_idx = str.rfind(sc_trig);
  if (colon_idx == std::u16string_view::npos || colon_idx < search_start ||
      colon_idx >= len - 1 || colon_idx > best->idx) {
    return;
  }

  // Guard against mid-word trigger hijacking (e.g., `pazhamozhi:muTTaayi`).
  if (colon_idx > 0) {
    size_t before_idx = colon_idx - 1;
    if (str[before_idx] == kTransDelim) {
      if (before_idx > 0 && IsWordCharOrMalayalam(str[before_idx - 1])) return;
    } else if (IsWordCharOrMalayalam(str[before_idx])) {
      return;
    }
  }

  if (rs.emoji_trie.empty()) return;
  uint32_t node_idx = 0;
  for (size_t k = colon_idx + 1; k < len; ++k) {
    int32_t child = rs.emoji_trie[node_idx].FindChild(str[k]);
    if (child < 0) return;
    node_idx = static_cast<uint32_t>(child);
  }

  const auto& node = rs.emoji_trie[node_idx];
  if (node.emoji.empty()) return;

  if (IsBetter(colon_idx, 0u, *best)) {
    best->idx = colon_idx;
    best->spec_rank = 0u;
    best->matched = true;
    best->back = static_cast<int>(len - colon_idx) - static_cast<int>(ch_len);
    best->chars = node.emoji;
    best->style_idx = -1;
    best->has_delim = false;
    best->has_ar = false;
    best->is_stylized = false;
    best->commit = false;
  }
}

void TryEmojiRelatedCycling(const RuleSet& rs, std::u16string_view str,
                            size_t ch_len, BestCandidate* best) {
  const char16_t rel_key = rs.v2.related_key;
  const size_t len = str.size();
  size_t q_start = len - 1;
  while (q_start > 0 && str[q_start - 1] == rel_key) {
    --q_start;
  }
  if (q_start == 0 || str[q_start - 1] != kTransDelim) return;

  const size_t q_count = len - q_start;
  const size_t delim_pos = q_start - 1;
  const size_t max_try = std::min(delim_pos, rs.max_related_key_len);

  std::u16string cand;
  for (size_t e_len = max_try; e_len >= 1; --e_len) {
    cand.assign(str.substr(delim_pos - e_len, e_len));
    auto it = rs.emoji_related_map.find(cand);
    if (it != rs.emoji_related_map.end() && q_count <= it->second.list.size()) {
      const size_t idx = delim_pos - e_len;
      const std::u16string& target = it->second.list[q_count - 1].emoji;

      if (IsBetter(idx, 0u, *best)) {
        best->idx = idx;
        best->spec_rank = 0u;
        best->matched = true;
        best->back = static_cast<int>(e_len + q_count) - static_cast<int>(ch_len);
        best->chars = target;
        best->style_idx = -1;
        best->has_delim = false;
        best->has_ar = false;
        best->is_stylized = false;
        best->commit = false;
      }
      break;
    }
  }
}

// =============================================================================
// O(1) Context-Scoped `ambi` Predicates (v2, zero regex)
// =============================================================================

bool MatchScopedPre(const V2FastTables& v2, uint32_t tok_offset, uint16_t tok_len,
                    std::u16string_view text, int transat) {
  if (transat <= 0 || static_cast<size_t>(transat) > text.size()) return false;
  size_t pos = static_cast<size_t>(transat);
  for (int i = static_cast<int>(tok_len) - 1; i >= 0; --i) {
    if (pos == 0) return false;
    size_t prev_pos = 0;
    const char32_t cp = DecodePrevCodePoint(text, pos, &prev_pos);
    const StaticAmbiToken& tk = v2.ambi_tokens[tok_offset + static_cast<size_t>(i)];
    if (tk.class_idx < 0) {
      if (static_cast<uint32_t>(cp) != tk.cp) return false;
    } else {
      if (!v2.classes[tk.class_idx].Matches(cp, v2.class_extra_cps)) return false;
    }
    pos = prev_pos;
  }
  return true;
}

int32_t FindScopedAmbiMulti(const V2FastTables& v2, std::u16string_view cand) {
  size_t lo = 0;
  size_t hi = v2.ambi_scoped_multi_count;
  while (lo < hi) {
    const size_t mid = lo + ((hi - lo) >> 1);
    const StaticAmbiScopedMulti& m = v2.ambi_scoped_multi[mid];
    const std::u16string_view key(v2.utf16_pool + m.prefix_offset, m.prefix_len);
    const int cmp = key.compare(cand);
    if (cmp < 0) {
      lo = mid + 1;
    } else if (cmp > 0) {
      hi = mid;
    } else {
      return static_cast<int32_t>(m.group_idx);
    }
  }
  return -1;
}

bool DynAmbi(const RuleSet& rs, std::u16string_view s) {
  if (s.empty()) return false;
  const char16_t c0 = s[0];
  if (!rs.emoji_related_map.empty() && rs.v2.related_key != 0 && c0 == rs.v2.related_key) {
    for (size_t i = 1; i < s.size(); ++i) {
      if (s[i] != rs.v2.related_key) return false;
    }
    return true;
  }
  if (rs.has_emoji && rs.v2.shortcode_trigger != 0 && c0 == rs.v2.shortcode_trigger) {
    for (size_t i = 1; i < s.size(); ++i) {
      if (!IsValidScChar(s[i])) return false;
    }
    return true;
  }
  return false;
}

bool CheckAmbi(const RuleSet& rs, std::u16string_view cand,
               std::u16string_view text, int transat,
               bool scoped_only, int32_t req_end, int64_t max_sr) {
  const size_t n = cand.size();
  if (n == 0) return false;
  const V2FastTables& v2 = rs.v2;
  const char16_t c0 = cand[0];

  if (!scoped_only) {
    if (n == 1 && ((rs.v2.related_key != 0 && c0 == rs.v2.related_key && !rs.emoji_related_map.empty()) ||
                   (rs.v2.shortcode_trigger != 0 && c0 == rs.v2.shortcode_trigger && rs.has_emoji))) {
      return true;
    }
    if (n == 1 && c0 < 128u) {
      if (v2.ambi_uncond_ascii && v2.ambi_uncond_ascii[c0] != 0) return true;
    } else if (n <= v2.ambi_max_len) {
      for (size_t i = 0; i < v2.ambi_uncond_multi_count; ++i) {
        const StaticPoolSlice& u = v2.ambi_uncond_multi[i];
        if (u.len == n && std::u16string_view(v2.utf16_pool + u.offset, u.len) == cand) {
          return true;
        }
      }
    }
  }

  if (n <= v2.ambi_max_len) {
    const int32_t grp_idx =
        (n == 1 && c0 < 128u)
            ? (v2.ambi_scoped_ascii ? static_cast<int32_t>(v2.ambi_scoped_ascii[c0]) : -1)
            : FindScopedAmbiMulti(v2, cand);
    if (grp_idx >= 0) {
      const StaticAmbiScopedGroup& grp = v2.ambi_scoped_groups[grp_idx];
      for (uint16_t i = 0; i < grp.pattern_count; ++i) {
        const StaticAmbiScopedPattern& pat = v2.ambi_scoped_patterns[grp.pattern_offset + i];
        if (max_sr >= 0 && static_cast<int64_t>(pat.min_spec_rank) > max_sr) continue;
        if (req_end >= 0) {
          const StaticAmbiToken& last_tk = v2.ambi_tokens[pat.tok_offset + pat.tok_len - 1];
          if (last_tk.class_idx < 0) {
            if (last_tk.cp != static_cast<uint32_t>(req_end)) continue;
          } else {
            if (!v2.classes[last_tk.class_idx].Matches(static_cast<char32_t>(req_end),
                                                       v2.class_extra_cps)) {
              continue;
            }
          }
        }
        if (MatchScopedPre(v2, pat.tok_offset, pat.tok_len, text, transat)) return true;
      }
    }
  }

  return scoped_only ? false : DynAmbi(rs, cand);
}

bool CanExtendAmbi(const RuleSet& rs, std::u16string_view prev, char16_t ch,
                   std::u16string_view text, int transat, std::u16string* scratch) {
  const char16_t c0 = prev[0];
  if (rs.has_emoji && rs.v2.shortcode_trigger != 0 && c0 == rs.v2.shortcode_trigger) {
    return IsValidScChar(ch);
  }
  if (!rs.emoji_related_map.empty() && rs.v2.related_key != 0 && c0 == rs.v2.related_key) {
    return ch == rs.v2.related_key;
  }
  if (prev.size() + 1 > rs.v2.ambi_max_len) return false;
  scratch->assign(prev);
  scratch->push_back(ch);
  return CheckAmbi(rs, *scratch, text, transat, /*scoped_only=*/false, -1, -1);
}

// =============================================================================
// Core Single-Step Matcher
// =============================================================================

TransformResult Transform(const RuleSet& rs, std::u16string_view prevstr,
                          int transat, std::u16string_view ch,
                          int32_t active_style_idx, std::u16string* scratch_str) {
  const bool has_delim = (transat > 0 && static_cast<size_t>(transat) <= prevstr.size());
  scratch_str->clear();
  if (has_delim) {
    scratch_str->append(prevstr.substr(0, static_cast<size_t>(transat)));
    scratch_str->push_back(kTransDelim);
    scratch_str->append(prevstr.substr(static_cast<size_t>(transat)));
    scratch_str->append(ch);
  } else {
    scratch_str->append(prevstr);
    scratch_str->append(ch);
  }

  std::u16string_view str(*scratch_str);
  if (str.empty()) return {};
  const size_t len = str.size();
  const char16_t last_ch = str.back();
  const size_t ch_len = ch.size();
  BestCandidate best;

  // 1. Zero-Regex Reverse Suffix Trie (all non-stylized v2 rules in O(1)).
  size_t last_pos = 0;
  const char32_t last_cp = DecodePrevCodePoint(str, len, &last_pos);
  const int32_t root = FindTrieRoot(rs.v2, last_cp);
  if (root >= 0) {
    WalkRevTrie(rs.v2, static_cast<uint32_t>(root), str, last_pos, has_delim, ch_len, &best);
  }

  // 2. O(1)-reject backward English escape / join (zero regex).
  MatchEnglishFast(rs.v2, str, transat, has_delim, ch_len, &best);

  // 3. Partition B: Stylized continuation with sticky active_style_idx.
  if (has_delim) {
    TryStylizedContinuation(rs.v2, str, last_ch, ch_len, active_style_idx, &best);
  }

  // 4. Partition E1: Direct Shortcode Prefix Trie lookup.
  if (rs.has_emoji) {
    TryEmojiTrie(rs, str, transat, has_delim, ch_len, &best);
  }

  // 5. Partition E2: Related Emoji `?` cycling lookup.
  if (rs.v2.related_key != 0 && last_ch == rs.v2.related_key && has_delim &&
      !rs.emoji_related_map.empty()) {
    TryEmojiRelatedCycling(rs, str, ch_len, &best);
  }

  TransformResult out;
  if (best.matched) {
    out.matched = true;
    out.back = best.back;
    out.chars = std::move(best.chars);
    out.spec_rank = best.spec_rank;
    out.style_idx = best.style_idx;
    out.has_delim = best.has_delim;
    out.has_ar = best.has_ar;
    out.is_stylized = best.is_stylized;
    out.commit = best.commit;
  }
  return out;
}

bool TrailingGlyphMatchesStyle(const RuleSet& rs, std::u16string_view text, int32_t style_idx) {
  if (text.empty() || style_idx < 0) return false;
  size_t prev_pos = 0;
  const char32_t cp = DecodePrevCodePoint(text, text.size(), &prev_pos);
  const StaticStylizedGlyph* g = FindV2StylizedGlyph(rs.v2, cp);
  if (!g) return false;
  for (uint8_t k = 0; k < g->style_count; ++k) {
    if (static_cast<int32_t>(g->styles[k]) == style_idx) return true;
  }
  return false;
}

std::u16string_view ExtractTrailingToken(std::u16string_view text) {
  size_t pos = text.size();
  while (pos > 0 && !IsWhitespace(text[pos - 1])) {
    --pos;
  }
  std::u16string_view tok = text.substr(pos);
  if (tok.size() > kMaxSyncedTokenLen) {
    tok = tok.substr(tok.size() - kMaxSyncedTokenLen);
  }
  return tok;
}

bool ContainsNonAscii(std::u16string_view text) {
  for (char16_t ch : text) {
    if (ch >= 0x80u) return true;
  }
  return false;
}

bool ContextMatches(std::u16string_view doc_before, std::u16string_view curr) {
  if (doc_before.empty()) {
    return curr.empty();
  }
  if (curr.empty()) {
    return IsWhitespace(doc_before.back());
  }
  if (doc_before.size() >= curr.size()) {
    return EndsWith(doc_before, curr);
  }
  return doc_before.size() >= kMinTruncatedContextWindow && EndsWith(curr, doc_before);
}

}  // namespace

MozhiSession::MozhiSession(std::shared_ptr<const RuleSet> rules)
    : rules_(rules ? std::move(rules) : GetEmbeddedRuleSet()) {
  state_.scratch_str.reserve(128);
}

void MozhiSession::SetRuleSet(std::shared_ptr<const RuleSet> rules) {
  if (rules) {
    rules_ = std::move(rules);
  }
}

void MozhiSession::ClearHistory() {
  state_.prev = BufferState{};
  state_.curr = BufferState{};
  state_.ambi.clear();
  state_.active_style_idx = -1;
  has_history_ = false;
}

void MozhiSession::SyncWithContext(std::u16string_view chars_before_caret) {
  if (has_history_ && ContextMatches(chars_before_caret, state_.curr.text)) {
    return;
  }
  state_.prev = BufferState{};
  state_.ambi.clear();
  state_.active_style_idx = -1;
  std::u16string_view trailing = ExtractTrailingToken(chars_before_caret);
  state_.curr.text.assign(trailing);
  state_.curr.transat =
      (!trailing.empty() && ContainsNonAscii(trailing)) ? static_cast<int>(trailing.size()) : -1;
  has_history_ = true;
}

EditOp MozhiSession::ApplyKeystroke(const RuleSet& rs, EngineState* state, char16_t ch) {
  const std::u16string_view ch_sv(&ch, 1);
  const int32_t style_hint = state->active_style_idx;
  TransformResult result;
  size_t ambi_used_len = 0;
  char16_t ambi_used_c0 = 0;

  if (!state->ambi.empty()) {
    state->scratch_ambi.assign(state->ambi);
    state->scratch_ambi.push_back(ch);
    result = Transform(rs, state->prev.text, state->prev.transat, state->scratch_ambi,
                       style_hint, &state->scratch_str);
    if (result.matched && result.back < 0) {
      result.matched = false;
    }
  }

  if (result.matched) {
    ambi_used_len = state->ambi.size();
    ambi_used_c0 = state->ambi[0];
    const size_t prev_len = state->prev.text.size();
    const size_t back_u = static_cast<size_t>(result.back);
    const size_t keep_len = (back_u <= prev_len) ? (prev_len - back_u) : 0;
    std::u16string rebased;
    rebased.reserve(keep_len + result.chars.size());
    rebased.append(state->prev.text.data(), keep_len);
    rebased.append(result.chars);
    result.back = static_cast<int>(state->curr.text.size());
    result.chars = std::move(rebased);
  } else {
    result = Transform(rs, state->curr.text, state->curr.transat, ch_sv,
                       style_hint, &state->scratch_str);
  }

  // Stylized script mode (\1..\4) and v2 `{seal}`/`{commit}` rules clear
  // ambiguous-prefix lookback and propagate sticky `active_style_idx`.
  if (result.matched && (result.is_stylized || result.commit)) {
    state->prev = BufferState{};
    state->ambi.clear();
    state->active_style_idx = result.is_stylized ? result.style_idx : -1;
  } else {
    state->active_style_idx = -1;
    const bool ctx_ambi = (ambi_used_len > 0 && result.matched && result.has_delim);
    const bool has_ar = (result.matched && result.has_ar);
    if (!state->ambi.empty() &&
        CanExtendAmbi(rs, state->ambi, ch, state->prev.text, state->prev.transat,
                      &state->scratch_ambi)) {
      state->ambi.push_back(ch);
    } else if (ctx_ambi
                   ? (ambi_used_len == 1 &&
                      CheckAmbi(rs, ch_sv, state->curr.text, state->curr.transat,
                                /*scoped_only=*/true,
                                static_cast<int32_t>(ambi_used_c0),
                                static_cast<int64_t>(result.spec_rank)))
                   : CheckAmbi(rs, ch_sv, state->curr.text, state->curr.transat,
                               /*scoped_only=*/has_ar, -1, -1)) {
      state->prev = state->curr;
      state->ambi.assign(1, ch);
    } else {
      state->prev = BufferState{};
      state->ambi.clear();
    }
  }

  EditOp op;
  if (result.matched) {
    const size_t curr_len = state->curr.text.size();
    const size_t raw_back =
        (result.back > 0) ? std::min(static_cast<size_t>(result.back), curr_len) : 0;
    const std::u16string_view old_tail =
        std::u16string_view(state->curr.text).substr(curr_len - raw_back);

    // Trim unchanged prefix from EditOp to minimize TSF document churn and
    // preserve rich-text character formatting on preceding letters.
    size_t common = 0;
    const size_t min_len = std::min(old_tail.size(), result.chars.size());
    while (common < min_len && old_tail[common] == result.chars[common]) {
      ++common;
    }
    // Never split a UTF-16 surrogate pair across the edit boundary.
    if (common > 0 && old_tail[common - 1] >= 0xD800u && old_tail[common - 1] <= 0xDBFFu) {
      --common;
    }
    op.back = raw_back - common;
    op.insert = result.chars.substr(common);

    state->curr.text.resize(curr_len - raw_back);
    state->curr.text.append(result.chars);
    state->curr.transat = static_cast<int>(state->curr.text.size());
  } else {
    op.back = 0;
    op.insert.assign(1, ch);
    state->curr.text.push_back(ch);
  }

  // Space boundary resets active word buffer when `CommitOnSpace` is true;
  // otherwise enforce dynamic sliding context cap `max(64, max_rule_len + 16)`
  // when `!ambi` so spaceless inputs stay strictly O(1) per keystroke.
  const size_t space_pos = rs.v2.commit_on_space ? state->curr.text.rfind(u' ') : std::u16string::npos;
  if (space_pos != std::u16string::npos) {
    state->curr.text.erase(0, space_pos + 1);
    state->curr.transat = (state->curr.transat > static_cast<int>(space_pos))
                              ? (state->curr.transat - static_cast<int>(space_pos + 1))
                              : -1;
    state->active_style_idx = -1;
  } else {
    const size_t cap = std::max<size_t>(kMinContextWindowCap, rs.max_rule_len + 16u);
    if (state->ambi.empty() && state->curr.transat > static_cast<int>(cap)) {
      size_t trim = static_cast<size_t>(state->curr.transat) - cap;
      if (trim < state->curr.text.size() &&
          state->curr.text[trim] >= 0xDC00u && state->curr.text[trim] <= 0xDFFFu) {
        ++trim;
      }
      state->curr.text.erase(0, trim);
      state->curr.transat = (state->curr.transat >= static_cast<int>(trim))
                                ? (state->curr.transat - static_cast<int>(trim))
                                : -1;
    }
  }

  return op;
}

EditOp MozhiSession::Translate(char16_t ch, std::u16string_view chars_before_caret) {
  std::shared_ptr<const RuleSet> rs = rules_;
  SyncWithContext(chars_before_caret);
  EditOp op = ApplyKeystroke(*rs, &state_, ch);
  if (op.back > chars_before_caret.size()) {
    op.back = chars_before_caret.size();
  }
  return op;
}

EditOp MozhiSession::TranslateStep(char16_t ch) {
  std::shared_ptr<const RuleSet> rs = rules_;
  has_history_ = true;
  return ApplyKeystroke(*rs, &state_, ch);
}

EditOp MozhiSession::ProcessBackspace(std::u16string_view chars_before_caret, size_t back_units) {
  if (chars_before_caret.empty() || back_units == 0) {
    ClearHistory();
    return EditOp{0, u""};
  }

  size_t delete_units = 0;
  if (back_units == 1) {
    delete_units = TrailingBackspaceUnits(chars_before_caret);
  } else {
    delete_units = std::min(back_units, chars_before_caret.size());
    size_t cut = chars_before_caret.size() - delete_units;
    if (cut > 0 && cut < chars_before_caret.size()) {
      char16_t prev_cu = chars_before_caret[cut - 1];
      char16_t cut_cu = chars_before_caret[cut];
      if (prev_cu >= 0xD800u && prev_cu <= 0xDBFFu &&
          cut_cu >= 0xDC00u && cut_cu <= 0xDFFFu) {
        ++delete_units;
      }
    }
  }

  const bool was_synced = has_history_ && ContextMatches(chars_before_caret, state_.curr.text);
  const int prev_transat = state_.curr.transat;
  const size_t prev_curr_len = state_.curr.text.size();

  std::u16string_view remaining =
      chars_before_caret.substr(0, chars_before_caret.size() - delete_units);
  std::u16string_view trailing = ExtractTrailingToken(remaining);

  state_.prev = BufferState{};
  state_.ambi.clear();
  state_.curr.text.assign(trailing);

  if (trailing.empty()) {
    state_.curr.transat = -1;
    state_.active_style_idx = -1;
  } else if (was_synced && prev_transat >= 0 && delete_units <= prev_curr_len) {
    state_.curr.transat = std::min(prev_transat, static_cast<int>(trailing.size()));
    std::shared_ptr<const RuleSet> rs = rules_;
    if (state_.active_style_idx >= 0 &&
        !TrailingGlyphMatchesStyle(*rs, trailing, state_.active_style_idx)) {
      state_.active_style_idx = -1;
    }
  } else {
    state_.curr.transat =
        ContainsNonAscii(trailing) ? static_cast<int>(trailing.size()) : -1;
    state_.active_style_idx = -1;
  }
  has_history_ = true;

  return EditOp{delete_units, u""};
}

std::u16string MozhiSession::Transliterate(std::u16string_view input) const {
  if (input.empty()) return {};
  std::shared_ptr<const RuleSet> rs = rules_;
  EngineState temp;
  temp.scratch_str.reserve(128);
  std::u16string out;
  out.reserve(input.size() * 2);

  for (char16_t ch : input) {
    EditOp op = ApplyKeystroke(*rs, &temp, ch);
    if (op.back > 0) {
      size_t trim = std::min(op.back, out.size());
      out.resize(out.size() - trim);
    }
    out.append(op.insert);
  }
  return out;
}

}  // namespace varamozhi
