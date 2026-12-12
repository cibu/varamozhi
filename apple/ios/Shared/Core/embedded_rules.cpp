#include "embedded_rules.h"

#include <iterator>

namespace varamozhi {

namespace {

#include "embedded_rules.inc"

V2FastTables BuildStaticV2Tables() {
  V2FastTables t;
  t.utf16_pool = kV2Utf16Pool;
  t.utf16_pool_size = kV2Utf16PoolSize;

  t.classes = kV2CharClasses;
  t.class_count = kV2CharClassCount;
  t.class_extra_cps = kV2CharClassExtraCps;
  t.class_extra_count = kV2CharClassExtraCpsCount;

  t.trie_ascii_root = kV2TrieAsciiRoot;
  t.trie_other_roots = kV2TrieOtherRoots;
  t.trie_other_root_count = kV2TrieOtherRootCount;
  t.trie_nodes = kV2TrieNodes;
  t.trie_node_count = kV2TrieNodeCount;
  t.trie_exact_edges = kV2TrieExactEdges;
  t.trie_exact_edge_count = kV2TrieExactEdgeCount;
  t.trie_class_edges = kV2TrieClassEdges;
  t.trie_class_edge_count = kV2TrieClassEdgeCount;
  t.trie_leaf_indices = kV2TrieLeafIndices;
  t.trie_leaf_index_count = kV2TrieLeafIndexCount;
  t.trie_leaves = kV2TrieLeaves;
  t.trie_leaf_count = kV2TrieLeafCount;

  t.sty_glyphs = kV2StylizedGlyphs;
  t.sty_glyph_count = kV2StylizedGlyphCount;
  t.sty_tables = &kV2StylizedTables[0][0];
  t.sty_style_count = kV2StylizedStyleCount;

  t.ambi_uncond_ascii = kEmbeddedAmbiUncondAscii;
  t.ambi_uncond_multi = kEmbeddedAmbiUncondMulti;
  t.ambi_uncond_multi_count = kEmbeddedAmbiUncondMultiCount;
  t.ambi_scoped_ascii = kEmbeddedAmbiScopedAscii;
  t.ambi_scoped_multi = kEmbeddedAmbiScopedMulti;
  t.ambi_scoped_multi_count = kEmbeddedAmbiScopedMultiCount;
  t.ambi_scoped_groups = kEmbeddedAmbiScopedGroups;
  t.ambi_scoped_group_count = kEmbeddedAmbiScopedGroupCount;
  t.ambi_scoped_patterns = kEmbeddedAmbiScopedPatterns;
  t.ambi_scoped_pattern_count = kEmbeddedAmbiScopedPatternCount;
  t.ambi_tokens = kEmbeddedAmbiTokens;
  t.ambi_token_count = kEmbeddedAmbiTokenCount;
  t.ambi_max_len = kV2AmbiMaxLen;

  t.max_rule_len = kMaxRuleLen;
  t.canonical_fingerprint = kV2CanonicalFingerprint;
  t.authored_rules = kV2AuthoredRules;
  t.sheet_rules = kV2SheetRules;
  t.stylized_rule_count = kV2StylizedRuleCount;

  t.literal_prefix = kV2LiteralPrefix;
  t.shortcode_trigger = kV2ShortcodeTrigger;
  t.related_key = kV2RelatedKey;
  t.commit_on_space = kV2CommitOnSpace;
  return t;
}

}  // namespace

std::shared_ptr<const RuleSet> GetEmbeddedRuleSet() {
  static const std::shared_ptr<const RuleSet> kCached = CompileRuleSetFromV2Fast(
      BuildStaticV2Tables(),
      kEmbeddedEmojiRows, std::size(kEmbeddedEmojiRows),
      kEmbeddedRelatedRows, std::size(kEmbeddedRelatedRows));
  return kCached;
}

}  // namespace varamozhi
