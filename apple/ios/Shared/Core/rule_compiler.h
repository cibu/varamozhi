#ifndef VARAMOZHI_CORE_RULE_COMPILER_H_
#define VARAMOZHI_CORE_RULE_COMPILER_H_

#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

namespace varamozhi {

// Internal delimiter inserted at `transat` separating transformed buffer prefix
// from untransformed raw input suffix.
constexpr char16_t kTransDelim = 0x001D;

// Fast 256-bit dense bitmap character-class matcher with 2 inline outliers and
// an optional overflow slice. Shared by the zero-regex Reverse Suffix Trie and
// O(1) context-scoped `ambi` pre-delimiter matchers.
struct FastCharClass {
  uint32_t base_cp = 0;
  uint64_t bits[4] = {0, 0, 0, 0};
  uint32_t outlier0 = 0xFFFFFFFFu;
  uint32_t outlier1 = 0xFFFFFFFFu;
  uint32_t extra_offset = 0;
  uint16_t extra_count = 0;

  bool Matches(char32_t cp, const uint32_t* extra_cps = nullptr) const {
    const uint32_t c = static_cast<uint32_t>(cp);
    if (c >= base_cp && c < base_cp + 256u) {
      const uint32_t off = c - base_cp;
      if ((bits[off >> 6] >> (off & 63u)) & 1ull) return true;
    }
    if (c == outlier0 || c == outlier1) return true;
    if (extra_count > 0 && extra_cps != nullptr) {
      for (uint16_t i = 0; i < extra_count; ++i) {
        if (extra_cps[extra_offset + i] == c) return true;
      }
    }
    return false;
  }
};

// Static CSR Reverse Suffix Trie structures for zero-regex v2 execution.
struct RevTrieOtherRoot {
  uint32_t cp;
  uint32_t node_idx;
};

struct RevTrieExactEdge {
  uint32_t cp;
  uint32_t child_node;
};

struct RevTrieClassEdge {
  uint32_t class_idx;
  uint32_t child_node;
};

struct RevTrieNode {
  uint32_t exact_offset;
  uint16_t exact_count;
  uint32_t class_offset;
  uint16_t class_count;
  uint32_t leaf_offset;
  uint16_t leaf_count;
};

struct RevTrieLeaf {
  uint32_t repl_offset;
  uint16_t repl_len;
  uint32_t spec_rank;
  uint16_t after_tok;
  int16_t fixed_u16;   // >= 0 iff all pattern tokens are single BMP UTF-16 units
  int16_t style_idx;   // >= 0 for stylized entry rules (\1..\4)
  bool has_delim;
  bool has_capture;
  bool has_ar;         // true iff rule has both After and Replace
  bool is_stylized;
  bool commit;
};

// Partition B stylized continuation structures (zero runtime regex).
struct StaticStylizedEntry {
  uint32_t repl_offset;
  uint16_t repl_len;
  uint32_t spec_rank;
  bool valid;
  bool commit;
};

struct StaticStylizedGlyph {
  uint32_t cp;
  uint8_t style_count;
  uint8_t styles[4];
};

// O(1) context-scoped `ambi` lookup structures.
struct StaticPoolSlice {
  uint32_t offset;
  uint16_t len;
};

struct StaticAmbiToken {
  int32_t class_idx;  // < 0 -> exact codepoint `cp`; >= 0 -> classes[class_idx]
  uint32_t cp;
};

struct StaticAmbiScopedPattern {
  uint32_t tok_offset;
  uint16_t tok_len;
  uint32_t min_spec_rank;
};

struct StaticAmbiScopedGroup {
  uint32_t pattern_offset;
  uint16_t pattern_count;
};

struct StaticAmbiScopedMulti {
  uint32_t prefix_offset;
  uint16_t prefix_len;
  uint16_t group_idx;
};

// Non-owning view into compiled zero-regex v2 tables (either static `.rodata`
// or dynamically compiled `V2OwnedStorage` owned by the enclosing `RuleSet`).
struct V2FastTables {
  const char16_t* utf16_pool = nullptr;
  size_t utf16_pool_size = 0;

  const FastCharClass* classes = nullptr;
  size_t class_count = 0;
  const uint32_t* class_extra_cps = nullptr;
  size_t class_extra_count = 0;

  const int32_t* trie_ascii_root = nullptr;  // 128 entries (-1 if empty)
  const RevTrieOtherRoot* trie_other_roots = nullptr;
  size_t trie_other_root_count = 0;
  const RevTrieNode* trie_nodes = nullptr;
  size_t trie_node_count = 0;
  const RevTrieExactEdge* trie_exact_edges = nullptr;
  size_t trie_exact_edge_count = 0;
  const RevTrieClassEdge* trie_class_edges = nullptr;
  size_t trie_class_edge_count = 0;
  const uint32_t* trie_leaf_indices = nullptr;
  size_t trie_leaf_index_count = 0;
  const RevTrieLeaf* trie_leaves = nullptr;
  size_t trie_leaf_count = 0;

  const StaticStylizedGlyph* sty_glyphs = nullptr;
  size_t sty_glyph_count = 0;
  // Flat array of `sty_style_count * 128` entries indexed by `style * 128 + ch`.
  const StaticStylizedEntry* sty_tables = nullptr;
  size_t sty_style_count = 0;

  const uint8_t* ambi_uncond_ascii = nullptr;  // 128 entries
  const StaticPoolSlice* ambi_uncond_multi = nullptr;
  size_t ambi_uncond_multi_count = 0;
  const int16_t* ambi_scoped_ascii = nullptr;  // 128 entries (-1 if none)
  const StaticAmbiScopedMulti* ambi_scoped_multi = nullptr;
  size_t ambi_scoped_multi_count = 0;
  const StaticAmbiScopedGroup* ambi_scoped_groups = nullptr;
  size_t ambi_scoped_group_count = 0;
  const StaticAmbiScopedPattern* ambi_scoped_patterns = nullptr;
  size_t ambi_scoped_pattern_count = 0;
  const StaticAmbiToken* ambi_tokens = nullptr;
  size_t ambi_token_count = 0;
  size_t ambi_max_len = 0;

  size_t max_rule_len = 0;
  uint64_t canonical_fingerprint = 0;
  size_t authored_rules = 0;
  size_t sheet_rules = 0;
  size_t stylized_rule_count = 0;

  char16_t literal_prefix = u'\\';   // 0 disables inline English escape
  char16_t shortcode_trigger = u':';
  char16_t related_key = u'?';
  bool commit_on_space = true;
};

// Heap storage backing `V2FastTables` when compiled at runtime from live CSV/TSV.
struct V2OwnedStorage {
  std::vector<char16_t> utf16_pool;
  std::vector<FastCharClass> classes;
  std::vector<uint32_t> class_extra_cps;

  std::array<int32_t, 128> trie_ascii_root{};
  std::vector<RevTrieOtherRoot> trie_other_roots;
  std::vector<RevTrieNode> trie_nodes;
  std::vector<RevTrieExactEdge> trie_exact_edges;
  std::vector<RevTrieClassEdge> trie_class_edges;
  std::vector<uint32_t> trie_leaf_indices;
  std::vector<RevTrieLeaf> trie_leaves;

  std::vector<StaticStylizedGlyph> sty_glyphs;
  std::vector<StaticStylizedEntry> sty_tables;  // sty_style_count * 128

  std::array<uint8_t, 128> ambi_uncond_ascii{};
  std::vector<StaticPoolSlice> ambi_uncond_multi;
  std::array<int16_t, 128> ambi_scoped_ascii{};
  std::vector<StaticAmbiScopedMulti> ambi_scoped_multi;
  std::vector<StaticAmbiScopedGroup> ambi_scoped_groups;
  std::vector<StaticAmbiScopedPattern> ambi_scoped_patterns;
  std::vector<StaticAmbiToken> ambi_tokens;
};

// Partition E1: Compact arena-allocated Shortcode Prefix Trie node.
struct EmojiTrieNode {
  std::vector<std::pair<char16_t, uint32_t>> children;
  std::u16string emoji;
  uint32_t row_number = 0;
  bool exact = false;

  int32_t FindChild(char16_t ch) const {
    for (const auto& kv : children) {
      if (kv.first == ch) return static_cast<int32_t>(kv.second);
    }
    return -1;
  }
};

// Partition E2: Related Emoji `?` cycling item & chain.
struct RelatedEmojiItem {
  std::u16string emoji;
  uint32_t row_number = 0;
  bool from_related_tab = true;
};

struct RelatedEmojiEntry {
  std::vector<RelatedEmojiItem> list;
  uint32_t row_number = 0;
};

struct RuleSetStats {
  size_t authored_rules = 0;
  size_t total_master = 0;
  size_t sheet_rules = 0;
  size_t trie_count = 0;
  size_t trie_node_count = 0;
  size_t char_class_count = 0;
  size_t stylized_count = 0;
  size_t emoji_count = 0;
  size_t related_count = 0;
  size_t stylized_styles_count = 0;
};

// Immutable compiled zero-regex Mozhi 2 v2 RuleSet.
// Safe to share concurrently across threads via std::shared_ptr<const RuleSet>.
struct RuleSet {
  // Owned backing vectors for dynamically compiled v2 spreadsheets (null for
  // static compiled-in `.rodata` rulesets). Must outlive `v2` pointers.
  std::unique_ptr<V2OwnedStorage> owned_v2;

  // Zero-regex modular v2 Reverse Suffix Trie, Partition B, and scoped ambi.
  V2FastTables v2;

  // Partition E1: Shortcode Prefix Trie (index 0 is root).
  bool has_emoji = false;
  std::vector<EmojiTrieNode> emoji_trie;

  // Partition E2: Related `?` cycling map.
  std::unordered_map<std::u16string, RelatedEmojiEntry> emoji_related_map;
  size_t max_related_key_len = 0;

  // Maximum rule pattern length in UTF-16 units (drives dynamic sliding context cap).
  size_t max_rule_len = 0;

  // Canonical 64-bit semantic fingerprint for zero-churn background sync.
  uint64_t fingerprint = 0;

  RuleSetStats stats;
};

// Input rows for compiling a modular v2 spreadsheet (UTF-8 CSV/TSV cells).
struct RawV2SpreadsheetInput {
  std::vector<std::vector<std::string>> meta_rows;
  std::vector<std::vector<std::string>> symbols_rows;
  std::vector<std::vector<std::string>> maps_rows;
  std::vector<std::vector<std::string>> rules_rows;
  std::vector<std::vector<std::string>> shortcodes_rows;
  std::vector<std::vector<std::string>> related_rows;
};

// Compact pre-filtered Shortcodes & Related structs emitted by tools/compile_rules.py.
struct EmbeddedEmojiRow {
  uint32_t row_number;
  const char* emoji;
  const char* name;
};

struct EmbeddedRelatedRow {
  uint32_t row_number;
  const char* primary;
  const char* related;
};

// Compiles a modular v2 spreadsheet (Meta, Symbols, Maps, Rules, Shortcodes,
// Related) at runtime into an immutable zero-regex RuleSet. Returns nullptr if
// compilation fails (e.g. invalid template or conflicting rules).
std::shared_ptr<const RuleSet> CompileRuleSetFromV2(const RawV2SpreadsheetInput& input);

// Instantiates a zero-regex v2 RuleSet directly from static `.rodata` tables.
std::shared_ptr<const RuleSet> CompileRuleSetFromV2Fast(
    const V2FastTables& tables,
    const EmbeddedEmojiRow* emoji, size_t emoji_count,
    const EmbeddedRelatedRow* related, size_t related_count);

}  // namespace varamozhi

#endif  // VARAMOZHI_CORE_RULE_COMPILER_H_
