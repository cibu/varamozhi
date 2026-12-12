#include "rule_compiler.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <limits>
#include <map>
#include <set>
#include <unordered_map>
#include <unordered_set>

#include "utf_util.h"

namespace varamozhi {

namespace {

constexpr size_t kMaxExpansionsPerRule = 2000;
constexpr size_t kMaxTotalExpandedRules = 25000;
constexpr size_t kMaxDomainRangeSpan = 512;
constexpr size_t kMinStylizedContextAlts = 20;

// =============================================================================
// 1. ASCII / UTF-16 String & Unicode Helpers
// =============================================================================

inline bool IsAsciiAlpha(char16_t ch) {
  return (ch >= u'A' && ch <= u'Z') || (ch >= u'a' && ch <= u'z');
}

inline bool IsAsciiDigit(char16_t ch) {
  return ch >= u'0' && ch <= u'9';
}

inline bool IsAsciiAlphaNum(char16_t ch) {
  return IsAsciiAlpha(ch) || IsAsciiDigit(ch);
}

inline bool IsAsciiSpace(char16_t ch) {
  return ch == u' ' || ch == u'\t' || ch == u'\r' || ch == u'\n';
}

inline char16_t ToLowerAscii(char16_t ch) {
  return (ch >= u'A' && ch <= u'Z') ? static_cast<char16_t>(ch + 32) : ch;
}

bool EqualsIgnoreCaseU16(std::u16string_view a, std::u16string_view b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    if (ToLowerAscii(a[i]) != ToLowerAscii(b[i])) return false;
  }
  return true;
}

bool ContainsIgnoreCaseU16(std::u16string_view haystack, std::u16string_view needle) {
  if (needle.empty()) return true;
  if (needle.size() > haystack.size()) return false;
  for (size_t i = 0; i + needle.size() <= haystack.size(); ++i) {
    bool match = true;
    for (size_t j = 0; j < needle.size(); ++j) {
      if (ToLowerAscii(haystack[i + j]) != ToLowerAscii(needle[j])) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

std::string TrimAsciiCopy(std::string_view s) {
  size_t a = 0;
  while (a < s.size() && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
  size_t b = s.size();
  while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
  return std::string(s.substr(a, b - a));
}

bool EqualsIgnoreCaseAscii(std::string_view a, std::string_view b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    if (std::tolower(static_cast<unsigned char>(a[i])) !=
        std::tolower(static_cast<unsigned char>(b[i]))) {
      return false;
    }
  }
  return true;
}

std::string ToLowerAsciiStr(std::string_view s) {
  std::string out(s);
  for (char& c : out) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return out;
}

bool IsIdentU16(std::u16string_view s) {
  if (s.empty()) return false;
  if (!IsAsciiAlpha(s[0]) && s[0] != u'_') return false;
  for (size_t i = 1; i < s.size(); ++i) {
    if (!IsAsciiAlphaNum(s[i]) && s[i] != u'_') return false;
  }
  return true;
}

bool IsRefU16(std::u16string_view s) {
  size_t dot = s.find(u'.');
  if (dot == std::u16string_view::npos) return IsIdentU16(s);
  if (s.find(u'.', dot + 1) != std::u16string_view::npos) return false;
  return IsIdentU16(s.substr(0, dot)) && IsIdentU16(s.substr(dot + 1));
}

bool IsAnyRefU16(std::u16string_view s) {
  size_t dot = s.find(u'.');
  if (dot == std::u16string_view::npos) return false;
  if (s.find(u'.', dot + 1) != std::u16string_view::npos) return false;
  return IsIdentU16(s.substr(0, dot)) && IsIdentU16(s.substr(dot + 1));
}

bool IsQuantifierU16(std::u16string_view s) {
  if (s.empty()) return false;
  size_t i = 0;
  while (i < s.size() && IsAsciiDigit(s[i])) ++i;
  if (i == 0) return false;
  if (i == s.size()) return true;
  if (s[i] != u',') return false;
  ++i;
  while (i < s.size() && IsAsciiDigit(s[i])) ++i;
  return i == s.size();
}

bool IsPropNameU16(std::u16string_view s) {
  if (s.empty()) return false;
  for (char16_t ch : s) {
    if (!IsAsciiAlphaNum(ch) && ch != u'_' && ch != u'=') return false;
  }
  return true;
}

bool IsHexRange(std::u16string_view s, size_t idx, size_t len) {
  if (idx + len > s.size()) return false;
  for (size_t i = 0; i < len; ++i) {
    if (HexValue(s[idx + i]) < 0) return false;
  }
  return true;
}

uint32_t ParseHexRange(std::u16string_view s, size_t idx, size_t len) {
  uint32_t v = 0;
  for (size_t i = 0; i < len; ++i) {
    v = (v << 4) | static_cast<uint32_t>(HexValue(s[idx + i]));
  }
  return v;
}

std::u16string StripLeadingApostrophe(std::u16string_view s) {
  if (s.size() >= 2 && s[0] == u'\'' &&
      (s[1] == u'-' || s[1] == u'+' || s[1] == u'=' || s[1] == u'@' || s[1] == u'\'')) {
    return std::u16string(s.substr(1));
  }
  return std::u16string(s);
}

bool IsBannerRowUtf8(const std::vector<std::string>& cells, size_t cols) {
  if (cells.empty()) return false;
  size_t p = 0;
  while (p < cells[0].size() && std::isspace(static_cast<unsigned char>(cells[0][p]))) ++p;
  if (p >= cells[0].size() || cells[0][p] != '#') return false;
  const size_t lim = std::min(cols, cells.size());
  for (size_t i = 1; i < lim; ++i) {
    if (!TrimAsciiCopy(cells[i]).empty()) return false;
  }
  return true;
}

// Strips visual dotted circle `◌` (U+25CC); odd-backslash `\◌` becomes `\u25CC`.
std::u16string StripVisualDottedCircle(std::u16string_view s) {
  if (s.find(u'\u25CC') == std::u16string_view::npos) return std::u16string(s);
  std::u16string out;
  out.reserve(s.size());
  size_t i = 0;
  while (i < s.size()) {
    if (s[i] == u'\\') {
      size_t j = i;
      while (j < s.size() && s[j] == u'\\') ++j;
      if (j < s.size() && s[j] == u'\u25CC') {
        const size_t cnt = j - i;
        if ((cnt & 1u) == 1u) {
          out.append(cnt - 1, u'\\');
          out.append(u"\\u25CC");
        } else {
          out.append(cnt, u'\\');
        }
        i = j + 1;
        continue;
      }
      out.append(s.substr(i, j - i));
      i = j;
    } else if (s[i] == u'\u25CC') {
      ++i;
    } else {
      out.push_back(s[i++]);
    }
  }
  return out;
}

// Decodes `\u{1..6 hex}`, surrogate pairs `\uD8xx\uDCxx`, and `\uXXXX`.
std::u16string UnescapeUnicodeFull(std::u16string_view s) {
  if (s.find(u"\\u") == std::u16string_view::npos) return std::u16string(s);
  std::u16string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    if (s[i] == u'\\' && i + 1 < s.size() && s[i + 1] == u'u') {
      if (i + 2 < s.size() && s[i + 2] == u'{') {
        size_t cl = s.find(u'}', i + 3);
        if (cl != std::u16string_view::npos) {
          size_t hlen = cl - (i + 3);
          if (hlen >= 1 && hlen <= 6 && IsHexRange(s, i + 3, hlen)) {
            uint32_t cp = ParseHexRange(s, i + 3, hlen);
            if (cp <= 0x10FFFFu) {
              AppendCodePoint(&out, static_cast<char32_t>(cp));
              i = cl + 1;
              continue;
            }
          }
        }
      }
      if (IsHexRange(s, i + 2, 4)) {
        char16_t u16 = static_cast<char16_t>(ParseHexRange(s, i + 2, 4));
        out.push_back(u16);
        i += 6;
        continue;
      }
    }
    out.push_back(s[i++]);
  }
  return out;
}

std::u16string EscapeRegexLiteral(std::u16string_view text) {
  std::u16string out;
  out.reserve(text.size() + 4);
  constexpr std::u16string_view kMeta = u".*+?^${}()|[]\\";
  for (char16_t ch : text) {
    if (kMeta.find(ch) != std::u16string_view::npos) out.push_back(u'\\');
    out.push_back(ch);
  }
  return out;
}

std::u16string EscapeExceptUnicode(std::u16string_view s) {
  if (s.find(u'\\') == std::u16string_view::npos) return std::u16string(s);
  std::u16string out;
  out.reserve(s.size() + 4);
  for (size_t i = 0; i < s.size(); ++i) {
    if (s[i] != u'\\') {
      out.push_back(s[i]);
      continue;
    }
    bool keep = false;
    if (i + 1 < s.size()) {
      char16_t nxt = s[i + 1];
      if (nxt == u'{' || nxt == u'}' || nxt == u'[' || nxt == u']') {
        keep = true;
      } else if (nxt == u'u') {
        if (IsHexRange(s, i + 2, 4)) {
          keep = true;
        } else if (i + 2 < s.size() && s[i + 2] == u'{') {
          size_t cl = s.find(u'}', i + 3);
          if (cl != std::u16string_view::npos) {
            size_t hlen = cl - (i + 3);
            if (hlen >= 1 && hlen <= 6 && IsHexRange(s, i + 3, hlen)) keep = true;
          }
        }
      } else if ((nxt == u'p' || nxt == u'P') && i + 2 < s.size() && s[i + 2] == u'{') {
        size_t cl = s.find(u'}', i + 3);
        if (cl != std::u16string_view::npos &&
            IsPropNameU16(s.substr(i + 3, cl - (i + 3)))) {
          keep = true;
        }
      }
    }
    out.push_back(u'\\');
    if (!keep) out.push_back(u'\\');
  }
  return out;
}

std::u16string EscapePatternFragment(std::u16string_view text, bool* in_class_state = nullptr) {
  std::u16string s = EscapeExceptUnicode(text);
  std::u16string out;
  out.reserve(s.size() + 8);
  bool in_c = in_class_state ? *in_class_state : false;
  for (size_t i = 0; i < s.size();) {
    char16_t c = s[i];
    if (c == u'\\' && i + 1 < s.size()) {
      out.push_back(c);
      out.push_back(s[i + 1]);
      i += 2;
      continue;
    }
    if (in_c) {
      if (c == u']') in_c = false;
      out.push_back(c);
      ++i;
      continue;
    }
    if (c == u'[') {
      in_c = true;
      out.push_back(c);
    } else if (c == u']' || c == u'$' || c == u'^' || c == u'.' || c == u'?') {
      out.push_back(u'\\');
      out.push_back(c);
    } else if (c == u'(' || c == u')' || c == u'|' || c == u'+' || c == u'*') {
      out.push_back(u'[');
      out.push_back(c);
      out.push_back(u']');
    } else {
      out.push_back(c);
    }
    ++i;
  }
  if (in_class_state) *in_class_state = in_c;
  return out;
}

std::u16string DecodeBracketEscapes(std::u16string_view raw) {
  std::u16string out;
  out.reserve(raw.size());
  for (size_t i = 0; i < raw.size();) {
    if (raw[i] == u'\\' && i + 1 < raw.size()) {
      char16_t nxt = raw[i + 1];
      if (nxt == u'[' || nxt == u']' || nxt == u'{' || nxt == u'}') {
        out.push_back(nxt);
      } else {
        out.push_back(u'\\');
        out.push_back(nxt);
      }
      i += 2;
      continue;
    }
    out.push_back(raw[i++]);
  }
  return out;
}

std::u16string EscapeDollars(std::u16string_view s) {
  if (s.find(u'$') == std::u16string_view::npos) return std::u16string(s);
  std::u16string out;
  out.reserve(s.size() + 4);
  for (char16_t c : s) {
    out.push_back(c);
    if (c == u'$') out.push_back(u'$');
  }
  return out;
}

std::u16string CodePointToU16(char32_t cp) {
  std::u16string out;
  AppendCodePoint(&out, cp);
  return out;
}

// =============================================================================
// 2. Character-Class Atom Parser & Template Tokenizer
// =============================================================================

struct CharAtom {
  char32_t cp = 0;
  bool is_raw_dash = false;
  size_t next = 0;
};

bool ReadUnicodeOrCharAtom(std::u16string_view s, size_t idx, CharAtom* out) {
  const size_t n = s.size();
  if (idx >= n) return false;
  if (s[idx] == u'\\') {
    if (idx + 2 < n && s[idx + 1] == u'u' && s[idx + 2] == u'{') {
      size_t cl = s.find(u'}', idx + 3);
      if (cl != std::u16string_view::npos) {
        size_t hlen = cl - (idx + 3);
        if (hlen >= 1 && hlen <= 6 && IsHexRange(s, idx + 3, hlen)) {
          uint32_t cp = ParseHexRange(s, idx + 3, hlen);
          if (cp <= 0x10FFFFu) {
            *out = CharAtom{static_cast<char32_t>(cp), false, cl + 1};
            return true;
          }
        }
      }
      return false;
    }
    if (idx + 5 < n && s[idx + 1] == u'u' && IsHexRange(s, idx + 2, 4)) {
      uint32_t c1 = ParseHexRange(s, idx + 2, 4);
      if (c1 >= 0xD800u && c1 <= 0xDBFFu && idx + 11 < n &&
          s[idx + 6] == u'\\' && s[idx + 7] == u'u' && IsHexRange(s, idx + 8, 4)) {
        uint32_t c2 = ParseHexRange(s, idx + 8, 4);
        if (c2 >= 0xDC00u && c2 <= 0xDFFFu) {
          char32_t cp = ((c1 - 0xD800u) << 10) + (c2 - 0xDC00u) + 0x10000u;
          *out = CharAtom{cp, false, idx + 12};
          return true;
        }
      }
      *out = CharAtom{static_cast<char32_t>(c1), false, idx + 6};
      return true;
    }
    if (idx + 1 >= n) return false;
    char16_t nxt = s[idx + 1];
    if (nxt == u'd' || nxt == u'D' || nxt == u'w' || nxt == u'W' ||
        nxt == u's' || nxt == u'S' || nxt == u'b' || nxt == u'B' ||
        nxt == u'p' || nxt == u'P') {
      return false;
    }
    size_t consumed = 0;
    char32_t cp = DecodeCodePointAt(s, idx + 1, &consumed);
    *out = CharAtom{cp, false, idx + 1 + consumed};
    return true;
  }
  size_t consumed = 0;
  char32_t cp = DecodeCodePointAt(s, idx, &consumed);
  *out = CharAtom{cp, cp == U'-', idx + consumed};
  return true;
}

bool ParseClassAtoms(std::u16string_view body, std::vector<CharAtom>* atoms) {
  atoms->clear();
  for (size_t i = 0; i < body.size();) {
    CharAtom a;
    if (!ReadUnicodeOrCharAtom(body, i, &a)) return false;
    atoms->push_back(a);
    i = a.next;
  }
  return true;
}

bool ExpandClassBody(std::u16string_view body, size_t max_span, std::vector<char32_t>* out) {
  out->clear();
  if (body.empty() || body[0] == u'^') return false;
  std::vector<CharAtom> atoms;
  if (!ParseClassAtoms(body, &atoms)) return false;
  const size_t n = atoms.size();
  for (size_t j = 0; j < n;) {
    if (j + 2 < n && atoms[j + 1].is_raw_dash && !(j == 0 && atoms[j].is_raw_dash)) {
      char32_t a = atoms[j].cp;
      char32_t b = atoms[j + 2].cp;
      if (b < a || static_cast<size_t>(b - a) > max_span) return false;
      for (char32_t cp = a; cp <= b; ++cp) out->push_back(cp);
      j += 3;
    } else {
      out->push_back(atoms[j].cp);
      ++j;
    }
  }
  return true;
}

bool ExpandSimpleClassExpr(std::u16string_view expr, size_t max_vars, size_t max_span,
                           std::vector<std::u16string>* out) {
  out->clear();
  std::vector<std::vector<char32_t>> parts;
  const size_t n = expr.size();
  for (size_t i = 0; i < n;) {
    if (expr[i] == u'[') {
      size_t end = i + 1;
      while (end < n && expr[end] != u']') {
        end += (expr[end] == u'\\') ? 2u : 1u;
      }
      if (end >= n) return false;
      std::vector<char32_t> chars;
      if (!ExpandClassBody(expr.substr(i + 1, end - i - 1), max_span, &chars)) return false;
      parts.push_back(std::move(chars));
      i = end + 1;
    } else {
      CharAtom a;
      if (!ReadUnicodeOrCharAtom(expr, i, &a)) return false;
      parts.push_back({a.cp});
      i = a.next;
    }
  }
  std::vector<std::u16string> acc = {u""};
  for (const auto& p : parts) {
    std::vector<std::u16string> nxt;
    for (const auto& a : acc) {
      for (char32_t cp : p) {
        std::u16string s = a;
        AppendCodePoint(&s, cp);
        nxt.push_back(std::move(s));
        if (nxt.size() > max_vars) return false;
      }
    }
    acc = std::move(nxt);
  }
  *out = std::move(acc);
  return true;
}

enum class BracketListStatus { kNotBracket, kOk, kError };

BracketListStatus ParseBracketList(std::u16string_view raw, std::vector<char32_t>* items) {
  items->clear();
  if (raw.size() < 3 || raw[0] != u'[') return BracketListStatus::kNotBracket;
  size_t close_idx = std::u16string_view::npos;
  for (size_t i = 1; i < raw.size();) {
    if (raw[i] == u'\\') {
      i += 2;
      continue;
    }
    if (raw[i] == u']') {
      close_idx = i;
      break;
    }
    ++i;
  }
  if (close_idx != raw.size() - 1) return BracketListStatus::kNotBracket;
  std::u16string_view body = raw.substr(1, raw.size() - 2);
  if (body[0] == u'^') return BracketListStatus::kNotBracket;

  std::vector<CharAtom> atoms;
  if (!ParseClassAtoms(body, &atoms)) return BracketListStatus::kError;
  for (size_t j = 0; j < atoms.size();) {
    bool is_range = (j + 2 < atoms.size() && atoms[j + 1].is_raw_dash &&
                     !(j == 0 && atoms[j].is_raw_dash));
    if (!is_range) {
      items->push_back(atoms[j].cp);
      ++j;
      continue;
    }
    char32_t first = atoms[j].cp;
    char32_t last = atoms[j + 2].cp;
    if (last < first) return BracketListStatus::kError;
    size_t sz = static_cast<size_t>(last - first) + 1u;
    if (items->size() + sz > kMaxExpansionsPerRule) return BracketListStatus::kError;
    for (char32_t cp = first; cp <= last; ++cp) items->push_back(cp);
    j += 3;
  }
  return BracketListStatus::kOk;
}

enum class SegKind {
  kLit,
  kEscapedBrace,
  kUnicodeEscape,
  kPropEscape,
  kCommit,
  kIgnore,
  kAnyRef,
  kRef,
};

struct TemplateSeg {
  SegKind kind = SegKind::kLit;
  std::u16string text;     // lit, raw escape, ref name, or table name for anyRef
  std::u16string aux;      // decoded char for unicodeEscape, or col name for anyRef
};

bool ParseTemplateSegments(std::u16string_view s, bool allow_quantifiers,
                           bool allow_regex_escapes, std::vector<TemplateSeg>* out) {
  out->clear();
  std::u16string buf;
  auto flush = [&]() {
    if (!buf.empty()) {
      out->push_back(TemplateSeg{SegKind::kLit, std::move(buf), {}});
      buf.clear();
    }
  };

  const size_t n = s.size();
  for (size_t i = 0; i < n;) {
    char16_t ch = s[i];
    if (ch == u'\\') {
      size_t e = i;
      while (e < n && s[e] == u'\\') ++e;
      size_t cnt = e - i;
      char16_t nxt = (e < n) ? s[e] : 0;
      if ((cnt & 1u) == 1u && (nxt == u'{' || nxt == u'}')) {
        if (cnt > 1) buf.append(cnt - 1, u'\\');
        flush();
        out->push_back(TemplateSeg{SegKind::kEscapedBrace, std::u16string(1, nxt), {}});
        i = e + 1;
        continue;
      }
      if ((cnt & 1u) == 1u && nxt == u'u' && e + 1 < n && s[e + 1] == u'{') {
        size_t cl = s.find(u'}', e + 2);
        if (cl != std::u16string_view::npos) {
          size_t hlen = cl - (e + 2);
          if (hlen >= 1 && hlen <= 6 && IsHexRange(s, e + 2, hlen)) {
            uint32_t cp = ParseHexRange(s, e + 2, hlen);
            if (cp <= 0x10FFFFu) {
              if (cnt > 1) buf.append(cnt - 1, u'\\');
              flush();
              out->push_back(TemplateSeg{
                  SegKind::kUnicodeEscape,
                  std::u16string(u"\\u{") + std::u16string(s.substr(e + 2, hlen)) + u"}",
                  CodePointToU16(static_cast<char32_t>(cp))});
              i = cl + 1;
              continue;
            }
          }
        }
      }
      if (allow_regex_escapes && (cnt & 1u) == 1u && (nxt == u'p' || nxt == u'P') &&
          e + 1 < n && s[e + 1] == u'{') {
        size_t cl = s.find(u'}', e + 2);
        if (cl != std::u16string_view::npos &&
            IsPropNameU16(s.substr(e + 2, cl - (e + 2)))) {
          if (cnt > 1) buf.append(cnt - 1, u'\\');
          flush();
          out->push_back(TemplateSeg{
              SegKind::kPropEscape,
              std::u16string(u"\\") + std::u16string(1, nxt) + u"{" +
                  std::u16string(s.substr(e + 2, cl - (e + 2))) + u"}",
              {}});
          i = cl + 1;
          continue;
        }
      }
      buf.append(s.substr(i, cnt));
      i = e;
      continue;
    }

    if (ch == u'{') {
      size_t cl = s.find(u'}', i + 1);
      if (cl == std::u16string_view::npos) return false;
      std::u16string_view inner = s.substr(i + 1, cl - i - 1);
      if (allow_quantifiers && IsQuantifierU16(inner)) {
        buf.push_back(u'{');
        buf.append(inner);
        buf.push_back(u'}');
        i = cl + 1;
        continue;
      }
      if (EqualsIgnoreCaseU16(inner, u"seal") || EqualsIgnoreCaseU16(inner, u"commit")) {
        flush();
        out->push_back(TemplateSeg{SegKind::kCommit, {}, {}});
        i = cl + 1;
        continue;
      }
      if (EqualsIgnoreCaseU16(inner, u"ignore")) {
        flush();
        out->push_back(TemplateSeg{SegKind::kIgnore, {}, {}});
        i = cl + 1;
        continue;
      }
      if (inner.size() >= 4 && EqualsIgnoreCaseU16(inner.substr(0, 4), u"any:")) {
        std::u16string_view ref = TrimUtf16(inner.substr(4));
        if (!IsAnyRefU16(ref)) return false;
        size_t dot = ref.find(u'.');
        flush();
        out->push_back(TemplateSeg{
            SegKind::kAnyRef, std::u16string(ref.substr(0, dot)),
            std::u16string(ref.substr(dot + 1))});
        i = cl + 1;
        continue;
      }
      if (inner.empty() || inner.find(u'{') != std::u16string_view::npos || !IsRefU16(inner)) {
        return false;
      }
      flush();
      out->push_back(TemplateSeg{SegKind::kRef, std::u16string(inner), {}});
      i = cl + 1;
      continue;
    }

    if (ch == u'}') return false;
    buf.push_back(ch);
    ++i;
  }
  flush();
  return true;
}

// =============================================================================
// 3. Modular v2 Tab Parsers (Meta, Symbols, Maps, Rules)
// =============================================================================

struct V2Meta {
  char16_t literal_prefix = 0;  // Default 'none' in v2 unless Meta sets LiteralPrefix
  bool commit_on_space = true;
  std::string ambi_mode = "auto";
  std::string ambi_prefixes;
  char16_t shortcode_trigger = u':';
  char16_t related_key = u'?';
};

bool ParseMetaRows(const std::vector<std::vector<std::string>>& rows, V2Meta* meta) {
  *meta = V2Meta{};
  if (rows.empty()) return true;
  bool has_ambi_mode_row = false;
  size_t start = 0;
  if (!rows[0].empty()) {
    std::string h0 = ToLowerAsciiStr(TrimAsciiCopy(rows[0][0]));
    if (h0 == "setting" || h0 == "key" || h0 == "property") start = 1;
  }

  for (size_t i = start; i < rows.size(); ++i) {
    const auto& cells = rows[i];
    if (IsBannerRowUtf8(cells, 2)) continue;
    std::string rk = cells.empty() ? std::string() : TrimAsciiCopy(cells[0]);
    if (rk.empty()) continue;
    std::string lo = ToLowerAsciiStr(rk);
    std::u16string raw_v = (cells.size() > 1) ? Utf8ToUtf16(cells[1]) : std::u16string();
    std::u16string val_u16(TrimUtf16(StripLeadingApostrophe(raw_v)));
    std::string val = Utf16ToUtf8(val_u16);

    if (lo == "commitonspace") {
      std::string vl = ToLowerAsciiStr(val);
      if (vl == "true" || vl == "yes" || vl == "1") meta->commit_on_space = true;
      else if (vl == "false" || vl == "no" || vl == "0" || vl.empty()) meta->commit_on_space = false;
      else return false;
    } else if (lo == "literalprefix" || lo == "englishescape") {
      std::string vl = ToLowerAsciiStr(val);
      if (vl.empty() || vl == "none" || vl == "false" || vl == "off") {
        meta->literal_prefix = 0;
      } else if (val_u16.size() == 1 && !IsAsciiSpace(val_u16[0])) {
        meta->literal_prefix = val_u16[0];
      } else {
        return false;
      }
    } else if (lo == "ambimode") {
      std::string vl = ToLowerAsciiStr(val);
      if (vl.empty() || vl == "auto" || vl == "explicit" || vl == "none") {
        meta->ambi_mode = vl.empty() ? "auto" : vl;
        has_ambi_mode_row = true;
      } else {
        return false;
      }
    } else if (lo == "ambiprefixes") {
      meta->ambi_prefixes = val;
    } else if (lo == "shortcodetrigger") {
      if (val_u16.empty()) meta->shortcode_trigger = u':';
      else if (val_u16.size() == 1 && !IsAsciiSpace(val_u16[0])) meta->shortcode_trigger = val_u16[0];
      else return false;
    } else if (lo == "relatedkey") {
      if (val_u16.empty()) meta->related_key = u'?';
      else if (val_u16.size() == 1 && !IsAsciiSpace(val_u16[0])) meta->related_key = val_u16[0];
      else return false;
    }
  }
  if (!has_ambi_mode_row && EqualsIgnoreCaseAscii(meta->ambi_prefixes, "none")) {
    meta->ambi_mode = "none";
  }
  return true;
}

enum class TableKind { kConst, kSet, kClass, kMap };

struct MapRow {
  uint32_t row_number = 0;
  std::u16string from_val;
  std::u16string to_val;
};

struct TableEntry {
  TableKind kind = TableKind::kConst;
  std::u16string name;
  std::u16string value;       // for kConst
  std::u16string regex_atom;  // for kConst / kSet / kClass
  bool is_regex_only = false;
  uint32_t row_number = 0;
  std::vector<MapRow> rows;   // for kMap
};

bool HasUnescapedRegexGroup(std::u16string_view s) {
  struct Frame { bool non_cap; bool pipe; };
  std::vector<Frame> stack;
  bool in_c = false;
  const size_t n = s.size();
  for (size_t i = 0; i < n;) {
    char16_t c = s[i];
    if (c == u'\\') {
      i += 2;
      continue;
    }
    if (in_c) {
      if (c == u']') in_c = false;
      ++i;
      continue;
    }
    if (c == u'[') {
      in_c = true;
    } else if (c == u'(') {
      bool nc = (i + 2 < n && s[i + 1] == u'?' && s[i + 2] == u':');
      stack.push_back(Frame{nc, false});
    } else if (c == u'|' && !stack.empty()) {
      stack.back().pipe = true;
    } else if (c == u')' && !stack.empty()) {
      Frame top = stack.back();
      stack.pop_back();
      if (top.non_cap || top.pipe) return true;
    }
    ++i;
  }
  return false;
}

TableEntry ClassifySymbolValue(const std::u16string& name, const std::u16string& raw_val,
                               uint32_t rn) {
  if (raw_val.size() >= 2 && raw_val[0] == u'[') {
    size_t close_idx = std::u16string::npos;
    for (size_t i = 1; i < raw_val.size();) {
      if (raw_val[i] == u'\\') {
        i += 2;
        continue;
      }
      if (raw_val[i] == u']') {
        close_idx = i;
        break;
      }
      ++i;
    }
    if (close_idx == raw_val.size() - 1) {
      std::u16string_view body = std::u16string_view(raw_val).substr(1, raw_val.size() - 2);
      if (!body.empty() && body[0] != u'^') {
        std::vector<CharAtom> atoms;
        if (ParseClassAtoms(body, &atoms) && !atoms.empty()) {
          bool has_range = false;
          bool all_ascii = true;
          for (size_t j = 0; j < atoms.size(); ++j) {
            if (atoms[j].cp > 0x7Fu) {
              all_ascii = false;
              break;
            }
            if (j + 2 < atoms.size() && atoms[j + 1].is_raw_dash &&
                !(j == 0 && atoms[j].is_raw_dash)) {
              has_range = true;
              break;
            }
          }
          if (all_ascii && !has_range) {
            return TableEntry{TableKind::kSet, name, {}, raw_val, true, rn, {}};
          }
        }
      }
      return TableEntry{TableKind::kClass, name, {}, raw_val, true, rn, {}};
    }
  }
  if (HasUnescapedRegexGroup(raw_val)) {
    return TableEntry{TableKind::kClass, name, {}, raw_val, true, rn, {}};
  }
  std::u16string decoded = UnescapeUnicodeFull(DecodeBracketEscapes(raw_val));
  return TableEntry{TableKind::kConst, name, decoded, EscapeRegexLiteral(decoded), false, rn, {}};
}

bool ParseSymbolsRows(const std::vector<std::vector<std::string>>& rows,
                      std::unordered_map<std::u16string, TableEntry>* symbols_map) {
  symbols_map->clear();
  if (rows.empty()) return true;
  struct RawSym { std::u16string raw_val; uint32_t rn; };
  std::unordered_map<std::u16string, RawSym> raw_map;
  std::vector<std::u16string> order;

  size_t start = 0;
  if (rows[0].size() >= 2 &&
      EqualsIgnoreCaseAscii(TrimAsciiCopy(rows[0][0]), "name") &&
      EqualsIgnoreCaseAscii(TrimAsciiCopy(rows[0][1]), "value")) {
    start = 1;
  }

  for (size_t i = start; i < rows.size(); ++i) {
    const auto& cells = rows[i];
    const uint32_t rn = static_cast<uint32_t>(i + 1);
    if (IsBannerRowUtf8(cells, 2)) continue;
    std::u16string name = cells.empty() ? std::u16string()
                                        : std::u16string(TrimUtf16(Utf8ToUtf16(cells[0])));
    std::u16string raw_val = (cells.size() > 1)
                                 ? StripVisualDottedCircle(StripLeadingApostrophe(Utf8ToUtf16(cells[1])))
                                 : std::u16string();
    if (name.empty() && TrimUtf16(raw_val).empty()) continue;
    if (!IsIdentU16(name) || raw_map.count(name) || raw_val.empty()) return false;
    raw_map.emplace(name, RawSym{std::move(raw_val), rn});
    order.push_back(std::move(name));
  }

  std::unordered_set<std::u16string> resolving;
  std::unordered_map<std::u16string, std::u16string> resolved;
  bool ok = true;

  auto resolve_sym = [&](auto&& self, const std::u16string& nm) -> std::u16string {
    auto it = resolved.find(nm);
    if (it != resolved.end()) return it->second;
    auto rit = raw_map.find(nm);
    if (rit == raw_map.end()) {
      ok = false;
      return {};
    }
    if (resolving.count(nm)) {
      ok = false;
      return {};
    }
    resolving.insert(nm);
    std::u16string val = rit->second.raw_val;
    if (val.find(u'{') != std::u16string::npos || val.find(u'}') != std::u16string::npos) {
      std::vector<TemplateSeg> toks;
      if (!ParseTemplateSegments(val, true, true, &toks)) {
        ok = false;
      } else {
        std::u16string parts;
        for (const auto& tk : toks) {
          switch (tk.kind) {
            case SegKind::kLit:
              parts.append(tk.text);
              break;
            case SegKind::kEscapedBrace:
              parts.push_back(u'\\');
              parts.append(tk.text);
              break;
            case SegKind::kUnicodeEscape:
            case SegKind::kPropEscape:
              parts.append(tk.text);
              break;
            case SegKind::kRef:
              if (tk.text != u"empty") {
                if (raw_map.count(tk.text)) parts.append(self(self, tk.text));
                else ok = false;
              }
              break;
            default:
              ok = false;
              break;
          }
        }
        val = std::move(parts);
      }
    }
    resolving.erase(nm);
    resolved.emplace(nm, val);
    symbols_map->emplace(nm, ClassifySymbolValue(nm, val, rit->second.rn));
    return val;
  };

  for (const auto& nm : order) {
    resolve_sym(resolve_sym, nm);
    if (!ok) return false;
  }
  return ok;
}

bool ParseMapsRows(const std::vector<std::vector<std::string>>& rows,
                   const std::unordered_map<std::u16string, TableEntry>& symbols_map,
                   std::unordered_map<std::u16string, TableEntry>* tables_map,
                   std::vector<std::u16string>* map_names_out) {
  *tables_map = symbols_map;
  map_names_out->clear();
  if (rows.empty()) return true;

  size_t start = 0;
  if (rows[0].size() >= 2 &&
      EqualsIgnoreCaseAscii(TrimAsciiCopy(rows[0][0]), "group") &&
      EqualsIgnoreCaseAscii(TrimAsciiCopy(rows[0][1]), "from")) {
    start = 1;
  }

  auto resolve_map_cell = [&](std::u16string_view raw, bool is_out, std::u16string* out) -> bool {
    if (raw.find(u'{') == std::u16string_view::npos &&
        raw.find(u'}') == std::u16string_view::npos) {
      *out = std::u16string(raw);
      return true;
    }
    std::vector<TemplateSeg> toks;
    if (!ParseTemplateSegments(raw, false, false, &toks)) return false;
    out->clear();
    for (const auto& tk : toks) {
      switch (tk.kind) {
        case SegKind::kLit:
          out->append(tk.text);
          break;
        case SegKind::kEscapedBrace:
          if (!is_out) out->push_back(u'\\');
          out->append(tk.text);
          break;
        case SegKind::kUnicodeEscape:
          out->append(is_out ? tk.aux : tk.text);
          break;
        case SegKind::kRef:
          if (tk.text != u"empty") {
            auto sit = symbols_map.find(tk.text);
            if (sit == symbols_map.end()) return false;
            if (is_out) {
              if (sit->second.is_regex_only) return false;
              out->append(sit->second.value);
            } else if (sit->second.kind == TableKind::kConst) {
              for (char16_t c : sit->second.value) {
                if (c == u'\\' || c == u'[' || c == u']' || c == u'{' || c == u'}') {
                  out->push_back(u'\\');
                }
                out->push_back(c);
              }
            } else {
              out->append(sit->second.regex_atom);
            }
          }
          break;
        default:
          return false;
      }
    }
    return true;
  };

  std::unordered_map<std::u16string, std::vector<MapRow>> groups;
  for (size_t i = start; i < rows.size(); ++i) {
    const auto& cells = rows[i];
    const uint32_t rn = static_cast<uint32_t>(i + 1);
    if (IsBannerRowUtf8(cells, 3)) continue;
    std::u16string group = cells.empty() ? std::u16string()
                                         : std::u16string(TrimUtf16(Utf8ToUtf16(cells[0])));
    std::u16string raw_from =
        (cells.size() > 1) ? StripVisualDottedCircle(StripLeadingApostrophe(Utf8ToUtf16(cells[1])))
                           : std::u16string();
    std::u16string raw_to =
        (cells.size() > 2) ? StripVisualDottedCircle(StripLeadingApostrophe(Utf8ToUtf16(cells[2])))
                           : std::u16string();
    if (group.empty() && raw_from.empty() && raw_to.empty()) continue;
    if (!IsIdentU16(group) || raw_from.empty() || symbols_map.count(group)) return false;

    auto git = groups.find(group);
    if (git == groups.end()) {
      map_names_out->push_back(group);
      git = groups.emplace(group, std::vector<MapRow>{}).first;
    }

    std::vector<char32_t> f_items, t_items;
    BracketListStatus fs = ParseBracketList(raw_from, &f_items);
    BracketListStatus ts = (fs != BracketListStatus::kNotBracket)
                               ? ParseBracketList(raw_to, &t_items)
                               : BracketListStatus::kNotBracket;
    if (fs != BracketListStatus::kNotBracket && ts != BracketListStatus::kNotBracket) {
      if (fs == BracketListStatus::kError || ts == BracketListStatus::kError ||
          f_items.size() != t_items.size()) {
        return false;
      }
      for (size_t k = 0; k < f_items.size(); ++k) {
        std::u16string fv;
        if (f_items[k] == U'[' || f_items[k] == U']' || f_items[k] == U'{' || f_items[k] == U'}') {
          fv.push_back(u'\\');
        }
        AppendCodePoint(&fv, f_items[k]);
        git->second.push_back(MapRow{rn, std::move(fv), CodePointToU16(t_items[k])});
      }
    } else {
      std::u16string fv, tv;
      if (!resolve_map_cell(raw_from, false, &fv) || !resolve_map_cell(raw_to, true, &tv)) {
        return false;
      }
      git->second.push_back(MapRow{rn, std::move(fv), std::move(tv)});
    }
  }

  for (const auto& gn : *map_names_out) {
    tables_map->emplace(gn, TableEntry{TableKind::kMap, gn, {}, {}, false, 0, std::move(groups[gn])});
  }
  return true;
}

// =============================================================================
// 4. Domain Analysis, Rule Expansion & Specificity Ranking
// =============================================================================

using TokenDomain = std::vector<char32_t>;  // Sorted unique codepoints.

bool ExpandSimpleDomain(std::u16string_view s_raw, bool is_key,
                        std::vector<TokenDomain>* out) {
  out->clear();
  std::u16string s = UnescapeUnicodeFull(s_raw);
  const size_t n = s.size();
  for (size_t i = 0; i < n;) {
    char16_t ch = s[i];
    if (ch == u'\\' && i + 1 < n) {
      char16_t nxt = s[i + 1];
      if (nxt == u'd' || nxt == u'D' || nxt == u'w' || nxt == u'W' ||
          nxt == u's' || nxt == u'S' || nxt == u'b' || nxt == u'B' ||
          nxt == u'p' || nxt == u'P') {
        return false;
      }
      size_t consumed = 0;
      char32_t cp = DecodeCodePointAt(s, i + 1, &consumed);
      out->push_back({cp});
      i += 1 + consumed;
    } else if (ch == u'[') {
      size_t e = i + 1;
      while (e < n && s[e] != u']') e += (s[e] == u'\\') ? 2u : 1u;
      if (e >= n) return false;
      std::vector<char32_t> chars;
      if (!ExpandClassBody(std::u16string_view(s).substr(i + 1, e - i - 1),
                           kMaxDomainRangeSpan, &chars) || chars.empty()) {
        return false;
      }
      std::sort(chars.begin(), chars.end());
      chars.erase(std::unique(chars.begin(), chars.end()), chars.end());
      out->push_back(std::move(chars));
      i = e + 1;
    } else if (ch == u'{') {
      size_t e = s.find(u'}', i + 1);
      if (e == std::u16string::npos || out->empty()) return false;
      std::u16string_view q = std::u16string_view(s).substr(i + 1, e - i - 1);
      if (q.empty()) return false;
      uint32_t cnt = 0;
      for (char16_t qc : q) {
        if (!IsAsciiDigit(qc)) return false;
        cnt = cnt * 10u + static_cast<uint32_t>(qc - u'0');
        if (cnt > 32u) return false;
      }
      if (cnt == 0u) return false;
      TokenDomain prev = out->back();
      for (uint32_t k = 1; k < cnt; ++k) out->push_back(prev);
      i = e + 1;
    } else if ((!is_key && (ch == u'(' || ch == u')' || ch == u'|' ||
                            ch == u'*' || ch == u'+' || ch == u'?' || ch == u'.')) ||
               (is_key && (ch == u'.' || ch == u'?' ||
                           (ch == u'(' && i + 2 < n && s[i + 1] == u'?' && s[i + 2] == u':')))) {
      return false;
    } else {
      size_t consumed = 0;
      char32_t cp = DecodeCodePointAt(s, i, &consumed);
      out->push_back({cp});
      i += consumed;
    }
  }
  return true;
}

int ComputeRegexWildness(std::u16string_view pat) {
  int w = 0;
  bool in_c = false;
  const size_t n = pat.size();
  for (size_t i = 0; i < n;) {
    char16_t c = pat[i];
    if (c == u'\\') {
      if (i + 1 < n) {
        char16_t nx = pat[i + 1];
        if (nx == u'd' || nx == u'D' || nx == u'w' || nx == u'W' ||
            nx == u's' || nx == u'S' || nx == u'p' || nx == u'P') {
          w += 4;
        }
      }
      i += 2;
      continue;
    }
    if (in_c) {
      if (c == u']') in_c = false;
      ++i;
      continue;
    }
    if (c == u'[') {
      if (i + 2 < n && pat[i + 1] != u'^' && pat[i + 1] != u'\\' && pat[i + 2] == u']') {
        i += 3;
        continue;
      }
      in_c = true;
      w += (i + 1 < n && pat[i + 1] == u'^') ? 4 : 1;
    } else if (c == u'|') {
      w += 2;
    } else if (c == u'.' || c == u'*' || c == u'+' || c == u'?') {
      w += 4;
    } else if (c == u'{') {
      size_t cl = pat.find(u'}', i + 1);
      if (cl != std::u16string_view::npos && IsQuantifierU16(pat.substr(i + 1, cl - i - 1))) {
        w += 4;
        i = cl;
      }
    }
    ++i;
  }
  return w;
}

struct DomainInfo {
  bool has_fixed = false;
  std::vector<TokenDomain> fixed_tokens;
  size_t after_token_count = 0;
  int delim_index = -1;
  bool is_pure_literal = false;
  double domain_size_log = std::numeric_limits<double>::infinity();
  int regex_wildness = 0;
};

DomainInfo AnalyzePatternDomain(std::u16string_view a_re, std::u16string_view r_re,
                                std::u16string_view k_re, bool has_delim,
                                std::u16string_view pat) {
  DomainInfo info;
  info.regex_wildness = ComputeRegexWildness(pat);
  std::vector<TokenDomain> ct, tt, kt;
  if (!ExpandSimpleDomain(a_re, false, &ct) ||
      !ExpandSimpleDomain(r_re, false, &tt) ||
      !ExpandSimpleDomain(k_re, true, &kt)) {
    return info;
  }
  info.has_fixed = true;
  if (has_delim) {
    info.after_token_count = ct.size();
    info.delim_index = static_cast<int>(ct.size() + tt.size());
    info.fixed_tokens.reserve(ct.size() + tt.size() + 1 + kt.size());
    info.fixed_tokens.insert(info.fixed_tokens.end(), ct.begin(), ct.end());
    info.fixed_tokens.insert(info.fixed_tokens.end(), tt.begin(), tt.end());
    info.fixed_tokens.push_back({static_cast<char32_t>(kTransDelim)});
    info.fixed_tokens.insert(info.fixed_tokens.end(), kt.begin(), kt.end());
  } else {
    info.fixed_tokens = std::move(kt);
  }
  info.is_pure_literal = true;
  info.domain_size_log = 0.0;
  for (const auto& s : info.fixed_tokens) {
    if (s.size() > 1) info.is_pure_literal = false;
    info.domain_size_log += std::log(static_cast<double>(std::max<size_t>(1u, s.size())));
  }
  return info;
}

enum class DomainRel { kDisjoint, kEqual, kASub, kBSub, kPartial };

DomainRel CompareDomains(const std::vector<TokenDomain>& a, const std::vector<TokenDomain>& b) {
  if (a.empty() || a.size() != b.size()) return DomainRel::kDisjoint;
  bool a_sub = true;
  bool b_sub = true;
  for (size_t i = a.size(); i-- > 0;) {
    const auto& sa = a[i];
    const auto& sb = b[i];
    if (sa == sb) continue;
    // Both sorted unique vectors -> linear scan for overlap & inclusion.
    size_t ia = 0, ib = 0;
    bool overlap = false;
    bool sa_in_sb = true;
    bool sb_in_sa = true;
    while (ia < sa.size() && ib < sb.size()) {
      if (sa[ia] == sb[ib]) {
        overlap = true;
        ++ia;
        ++ib;
      } else if (sa[ia] < sb[ib]) {
        sa_in_sb = false;
        ++ia;
      } else {
        sb_in_sa = false;
        ++ib;
      }
    }
    if (ia < sa.size()) sa_in_sb = false;
    if (ib < sb.size()) sb_in_sa = false;
    if (!overlap) return DomainRel::kDisjoint;
    if (!sa_in_sb) a_sub = false;
    if (!sb_in_sa) b_sub = false;
  }
  if (a_sub && b_sub) return DomainRel::kEqual;
  if (a_sub) return DomainRel::kASub;
  if (b_sub) return DomainRel::kBSub;
  return DomainRel::kPartial;
}

struct CompiledV2Rule {
  std::u16string pattern;
  std::u16string repl;
  std::u16string raw_repl;
  std::u16string key_display;
  uint32_t row_number = 0;
  uint32_t spec_rank = 0;
  size_t table_bindings_count = 0;
  int has_delim_rank = 3;
  DomainInfo domain;
  bool has_delim = false;
  bool has_capture = false;
  bool is_stylized = false;
  std::u16string style_key;
  bool commit = false;
};

struct CycleDirective {
  bool present = false;
  bool invalid = false;
  bool wrap = false;
  std::vector<std::u16string> items;
};

CycleDirective ParseCycleDirective(std::u16string_view raw_out) {
  CycleDirective res;
  std::u16string_view t = TrimUtf16(raw_out);
  if (t.size() < 8 || t.front() != u'{' || t.back() != u'}') return res;
  std::u16string_view body;
  if (EqualsIgnoreCaseU16(t.substr(0, 7), u"{cycle:")) {
    res.present = true;
    res.wrap = true;
    body = t.substr(7, t.size() - 8);
  } else if (EqualsIgnoreCaseU16(t.substr(0, 7), u"{chain:")) {
    res.present = true;
    res.wrap = false;
    body = t.substr(7, t.size() - 8);
  } else {
    return res;
  }
  std::u16string cur;
  for (size_t i = 0; i < body.size();) {
    if (body[i] == u'\\' && i + 1 < body.size() && body[i + 1] == u'|') {
      cur.push_back(u'|');
      i += 2;
    } else if (body[i] == u'|') {
      res.items.emplace_back(TrimUtf16(cur));
      cur.clear();
      ++i;
    } else {
      cur.push_back(body[i++]);
    }
  }
  res.items.emplace_back(TrimUtf16(cur));
  if (res.items.empty()) {
    res.invalid = true;
    return res;
  }
  for (const auto& it : res.items) {
    if (it.empty()) {
      res.invalid = true;
      return res;
    }
  }
  return res;
}

bool ExpandRulesRows(const std::vector<std::vector<std::string>>& rules_rows,
                     const std::unordered_map<std::u16string, TableEntry>& tables_map,
                     const std::vector<std::u16string>& map_names,
                     const V2Meta& meta, bool has_sc,
                     std::vector<CompiledV2Rule>* out_rules,
                     size_t* authored_rules_out) {
  out_rules->clear();
  *authored_rules_out = 0;

  std::unordered_map<std::u16string, std::u16string> any_regex_cache;
  auto build_any_regex = [&](const std::u16string& table, const std::u16string& col) -> std::u16string {
    std::u16string ck = table + u"." + col;
    auto cit = any_regex_cache.find(ck);
    if (cit != any_regex_cache.end()) return cit->second;
    auto tit = tables_map.find(table);
    if (tit == tables_map.end() || tit->second.kind != TableKind::kMap) return {};
    std::unordered_set<std::u16string> uniq;
    for (const auto& r : tit->second.rows) {
      std::u16string v = UnescapeUnicodeFull(col == u"From" ? r.from_val : r.to_val);
      if (!v.empty()) uniq.insert(std::move(v));
    }
    if (uniq.empty()) {
      any_regex_cache.emplace(ck, std::u16string{});
      return {};
    }
    bool all_single_cp = true;
    std::vector<char32_t> single_cps;
    std::vector<std::u16string> vals(uniq.begin(), uniq.end());
    for (const auto& v : vals) {
      size_t c = 0;
      char32_t cp = DecodeCodePointAt(v, 0, &c);
      if (c != v.size()) {
        all_single_cp = false;
        break;
      }
      single_cps.push_back(cp);
    }
    std::u16string re_str;
    if (all_single_cp) {
      std::sort(single_cps.begin(), single_cps.end());
      re_str.push_back(u'[');
      for (char32_t cp : single_cps) {
        if (cp == U'\\' || cp == U']' || cp == U'^' || cp == U'-') re_str.push_back(u'\\');
        AppendCodePoint(&re_str, cp);
      }
      re_str.push_back(u']');
    } else {
      std::sort(vals.begin(), vals.end(), [](const std::u16string& a, const std::u16string& b) {
        if (a.size() != b.size()) return a.size() > b.size();
        return a < b;
      });
      re_str.append(u"(?:");
      for (size_t i = 0; i < vals.size(); ++i) {
        if (i > 0) re_str.push_back(u'|');
        re_str.append(EscapeRegexLiteral(vals[i]));
      }
      re_str.push_back(u')');
    }
    any_regex_cache.emplace(ck, re_str);
    return re_str;
  };

  // Identify stylized map groups (>= 20 single-cp glyphs, 1-char ASCII alnum From).
  std::unordered_set<std::u16string> sty_groups;
  std::unordered_set<std::u16string> alnum_groups;
  for (const auto& gn : map_names) {
    const auto& m_rows = tables_map.at(gn).rows;
    std::unordered_set<char32_t> uniq_g;
    bool ok_g = !m_rows.empty();
    for (const auto& r : m_rows) {
      if (r.from_val.size() != 1 || !IsAsciiAlphaNum(r.from_val[0])) {
        ok_g = false;
        break;
      }
      std::u16string tv = UnescapeUnicodeFull(r.to_val);
      if (tv.empty()) {
        ok_g = false;
        break;
      }
      size_t consumed = 0;
      char32_t cp = DecodeCodePointAt(tv, 0, &consumed);
      if (consumed != tv.size()) {
        ok_g = false;
        break;
      }
      uniq_g.insert(cp);
    }
    if (ok_g) {
      alnum_groups.insert(gn);
      if (m_rows.size() >= kMinStylizedContextAlts && uniq_g.size() >= kMinStylizedContextAlts) {
        sty_groups.insert(gn);
      }
    }
  }

  struct StyCand {
    bool is_cont = false;
    std::u16string group;
    std::u16string prefix;
  };
  std::unordered_map<std::u16string, std::u16string> sty_entry_pref;
  std::unordered_set<std::u16string> sty_has_cont;
  std::vector<std::pair<size_t, StyCand>> sty_pend;

  auto is_sty_out = [](const std::vector<TemplateSeg>& toks, const std::u16string& g) {
    bool seen = false;
    std::u16string want = g + u".To";
    for (const auto& tk : toks) {
      if (tk.kind == SegKind::kCommit) continue;
      if (!seen && tk.kind == SegKind::kRef && tk.text == want) {
        seen = true;
        continue;
      }
      return false;
    }
    return seen;
  };

  auto check_table_col = [&](const std::u16string& tn, const std::u16string& cn) {
    auto it = tables_map.find(tn);
    return it != tables_map.end() && it->second.kind == TableKind::kMap &&
           (cn == u"From" || cn == u"To");
  };

  auto collect_refs = [&](const std::vector<TemplateSeg>& toks, bool is_out, bool has_rep,
                          std::vector<std::u16string>* t_list,
                          std::unordered_set<std::u16string>* t_seen) -> bool {
    for (const auto& tk : toks) {
      switch (tk.kind) {
        case SegKind::kCommit:
          if (!is_out) return false;
          break;
        case SegKind::kIgnore:
          if (!is_out || has_rep) return false;
          break;
        case SegKind::kAnyRef:
          if (is_out || !check_table_col(tk.text, tk.aux) ||
              build_any_regex(tk.text, tk.aux).empty()) {
            return false;
          }
          break;
        case SegKind::kRef:
          if (tk.text != u"empty") {
            size_t dot = tk.text.find(u'.');
            if (dot != std::u16string::npos) {
              std::u16string tn = tk.text.substr(0, dot);
              std::u16string cn = tk.text.substr(dot + 1);
              if (!check_table_col(tn, cn)) return false;
              if (t_seen->insert(tn).second) t_list->push_back(tn);
            } else {
              auto sit = tables_map.find(tk.text);
              if (sit == tables_map.end() || sit->second.kind == TableKind::kMap) return false;
              if (is_out && sit->second.is_regex_only) return false;
            }
          }
          break;
        default:
          break;
      }
    }
    return true;
  };

  struct RenderedCell {
    std::u16string display;
    std::u16string regex;
    bool commit = false;
  };

  auto render_cell = [&](const std::vector<TemplateSeg>& toks,
                         const std::unordered_map<std::u16string, const MapRow*>& binds,
                         bool is_out) -> RenderedCell {
    RenderedCell rc;
    bool in_class = false;
    for (const auto& tk : toks) {
      switch (tk.kind) {
        case SegKind::kLit:
          rc.display.append(tk.text);
          if (!is_out) rc.regex.append(EscapePatternFragment(tk.text, &in_class));
          break;
        case SegKind::kEscapedBrace:
          rc.display.append(tk.text);
          if (!is_out) {
            rc.regex.push_back(u'\\');
            rc.regex.append(tk.text);
          }
          break;
        case SegKind::kUnicodeEscape:
          rc.display.append(is_out ? tk.aux : tk.text);
          if (!is_out) rc.regex.append(tk.text);
          break;
        case SegKind::kCommit:
          rc.commit = true;
          break;
        case SegKind::kIgnore:
          break;
        case SegKind::kAnyRef: {
          std::u16string ar = build_any_regex(tk.text, tk.aux);
          rc.display.append(ar);
          if (!is_out) rc.regex.append(ar);
          break;
        }
        case SegKind::kRef:
          if (tk.text != u"empty") {
            size_t dot = tk.text.find(u'.');
            if (dot != std::u16string::npos) {
              std::u16string tn = tk.text.substr(0, dot);
              std::u16string cn = tk.text.substr(dot + 1);
              const MapRow* mr = binds.at(tn);
              const std::u16string& v = (cn == u"From") ? mr->from_val : mr->to_val;
              rc.display.append(v);
              if (!is_out) {
                rc.regex.append((cn == u"To") ? EscapeRegexLiteral(UnescapeUnicodeFull(v))
                                              : EscapePatternFragment(v));
              }
            } else {
              const TableEntry& sym = tables_map.at(tk.text);
              const std::u16string& v = (sym.kind == TableKind::kConst) ? sym.value : sym.regex_atom;
              rc.display.append(v);
              if (!is_out) rc.regex.append(sym.regex_atom);
            }
          }
          break;
        default:
          break;
      }
    }
    return rc;
  };

  std::u16string sc_trig_u16 = (meta.shortcode_trigger != 0)
                                   ? std::u16string(1, meta.shortcode_trigger)
                                   : std::u16string();
  std::u16string sc_trig_re = EscapePatternFragment(sc_trig_u16);

  std::vector<CompiledV2Rule> expanded;

  auto emit_rule = [&](const RenderedCell& a_o, const RenderedCell& r_o, const RenderedCell& k_o,
                       std::u16string_view out_disp, size_t b_cnt, uint32_t rn, bool is_commit,
                       const StyCand* sty_cand) {
    if (k_o.display.empty()) return;
    const std::u16string& ctx = a_o.regex;
    const std::u16string& tail = r_o.regex;
    std::u16string rhs_dec = UnescapeUnicodeFull(out_disp);
    const bool has_ctx = !ctx.empty();
    const bool has_delim = !tail.empty() || has_ctx;
    std::u16string lhs = k_o.regex;
    if (has_delim) lhs = tail + std::u16string(1, kTransDelim) + lhs;
    if (has_ctx) lhs = u"(" + ctx + u")" + lhs;
    if (has_sc && !has_delim && !sc_trig_u16.empty() && lhs == sc_trig_re && rhs_dec == sc_trig_u16) {
      return;
    }
    DomainInfo d_info = AnalyzePatternDomain(ctx, tail, k_o.regex, has_delim, lhs);
    std::u16string repl = (has_ctx ? std::u16string(u"$1") : std::u16string()) + EscapeDollars(rhs_dec);
    CompiledV2Rule rec;
    rec.pattern = std::move(lhs);
    rec.repl = std::move(repl);
    rec.raw_repl = std::move(rhs_dec);
    rec.key_display = k_o.display;
    rec.row_number = rn;
    rec.table_bindings_count = b_cnt;
    rec.has_delim_rank = has_delim ? ((has_ctx && !tail.empty()) ? 0 : (!tail.empty() ? 1 : 2)) : 3;
    rec.domain = std::move(d_info);
    rec.has_delim = has_delim;
    rec.has_capture = has_ctx;
    rec.commit = is_commit;
    size_t idx = expanded.size();
    expanded.push_back(std::move(rec));
    if (sty_cand != nullptr) sty_pend.emplace_back(idx, *sty_cand);
  };

  size_t start = 0;
  if (!rules_rows.empty() && rules_rows[0].size() >= 2 &&
      ContainsIgnoreCaseU16(Utf8ToUtf16(rules_rows[0][0]), u"after") &&
      ContainsIgnoreCaseU16(Utf8ToUtf16(rules_rows[0][1]), u"replace")) {
    start = 1;
  }

  for (size_t i = start; i < rules_rows.size(); ++i) {
    const auto& cells = rules_rows[i];
    const uint32_t rn = static_cast<uint32_t>(i + 1);
    if (cells.empty()) continue;

    std::u16string r_a = (cells.size() > 0) ? StripLeadingApostrophe(Utf8ToUtf16(cells[0])) : std::u16string();
    std::u16string r_r = (cells.size() > 1) ? StripLeadingApostrophe(Utf8ToUtf16(cells[1])) : std::u16string();
    std::u16string r_k = (cells.size() > 2) ? StripLeadingApostrophe(Utf8ToUtf16(cells[2])) : std::u16string();
    std::u16string r_o = (cells.size() > 3) ? StripLeadingApostrophe(Utf8ToUtf16(cells[3])) : std::u16string();

    if (r_a.empty() && r_r.empty() && r_k.empty() && r_o.empty()) continue;
    {
      std::u16string_view a_trim = TrimUtf16(r_a);
      if (!a_trim.empty() && a_trim[0] == u'#' && r_r.empty() && r_k.empty() && r_o.empty()) {
        continue;
      }
    }

    ++(*authored_rules_out);
    std::u16string c_a = StripVisualDottedCircle(r_a);
    std::u16string c_r = StripVisualDottedCircle(r_r);
    std::u16string c_k = StripVisualDottedCircle(r_k);
    std::u16string c_o = StripVisualDottedCircle(r_o);
    if (c_k.empty()) return false;

    CycleDirective c_dir = ParseCycleDirective(c_o);
    if (c_dir.invalid) return false;
    if (c_dir.present && c_r.empty()) return false;

    std::vector<TemplateSeg> t_a, t_r, t_k;
    if (!ParseTemplateSegments(c_a, false, false, &t_a) ||
        !ParseTemplateSegments(c_r, false, false, &t_r) ||
        !ParseTemplateSegments(c_k, false, false, &t_k)) {
      return false;
    }
    std::vector<std::vector<TemplateSeg>> out_toks;
    if (c_dir.present) {
      out_toks.resize(c_dir.items.size());
      for (size_t k = 0; k < c_dir.items.size(); ++k) {
        if (!ParseTemplateSegments(c_dir.items[k], false, false, &out_toks[k])) return false;
      }
    } else {
      out_toks.resize(1);
      if (!ParseTemplateSegments(c_o, false, false, &out_toks[0])) return false;
    }

    std::vector<std::u16string> t_list;
    std::unordered_set<std::u16string> t_seen;
    const bool has_rep = !c_r.empty();
    if (!collect_refs(t_a, false, has_rep, &t_list, &t_seen) ||
        !collect_refs(t_r, false, has_rep, &t_list, &t_seen) ||
        !collect_refs(t_k, false, has_rep, &t_list, &t_seen)) {
      return false;
    }
    for (const auto& ot : out_toks) {
      if (!collect_refs(ot, true, has_rep, &t_list, &t_seen)) return false;
    }

    bool has_sty_cand = false;
    StyCand sty_cand;
    if (!c_dir.present && t_r.empty() && t_list.size() == 1 && alnum_groups.count(t_list[0])) {
      const std::u16string& g = t_list[0];
      if (t_a.empty() && t_k.size() == 2 && t_k[0].kind == SegKind::kLit && !t_k[0].text.empty() &&
          t_k[1].kind == SegKind::kRef && t_k[1].text == g + u".From" && is_sty_out(out_toks[0], g)) {
        has_sty_cand = true;
        sty_cand = StyCand{false, g, t_k[0].text};
        if (sty_groups.count(g)) sty_entry_pref[g] = t_k[0].text;
      } else if (t_a.size() == 1 && t_a[0].kind == SegKind::kAnyRef && t_a[0].aux == u"To" &&
                 sty_groups.count(t_a[0].text) && t_k.size() == 1 && t_k[0].kind == SegKind::kRef &&
                 t_k[0].text == g + u".From" && is_sty_out(out_toks[0], g)) {
        has_sty_cand = true;
        sty_cand = StyCand{true, t_a[0].text, {}};
        sty_has_cont.insert(t_a[0].text);
      }
    }

    size_t prod = 1;
    for (const auto& tn : t_list) {
      const size_t rc = tables_map.at(tn).rows.size();
      if (rc == 0) {
        prod = 0;
        break;
      }
      if (prod > kMaxExpansionsPerRule / rc + 1) return false;
      prod *= rc;
    }
    const size_t mult = c_dir.present ? (c_dir.wrap ? (c_dir.items.size() + 1) : c_dir.items.size()) : 1u;
    if (prod * mult > kMaxExpansionsPerRule ||
        expanded.size() + prod * mult > kMaxTotalExpandedRules) {
      return false;
    }

    std::unordered_map<std::u16string, const MapRow*> binds;
    auto walk = [&](auto&& self, size_t idx) -> void {
      if (idx == t_list.size()) {
        RenderedCell a_o = render_cell(t_a, binds, false);
        RenderedCell r_o2 = render_cell(t_r, binds, false);
        RenderedCell k_o = render_cell(t_k, binds, false);
        if (k_o.display.empty()) return;
        if (!c_dir.present) {
          RenderedCell o_o = render_cell(out_toks[0], binds, true);
          emit_rule(a_o, r_o2, k_o, o_o.display, t_list.size(), rn, o_o.commit,
                    has_sty_cand ? &sty_cand : nullptr);
          return;
        }
        if (r_o2.display.empty()) return;
        std::vector<std::u16string> s_disp = {r_o2.display};
        std::vector<std::u16string> s_re = {r_o2.regex};
        std::vector<bool> s_commit = {false};
        for (const auto& ot : out_toks) {
          RenderedCell rnd = render_cell(ot, binds, true);
          std::u16string sd = UnescapeUnicodeFull(rnd.display);
          s_re.push_back(EscapeRegexLiteral(sd));
          s_disp.push_back(std::move(sd));
          s_commit.push_back(rnd.commit);
        }
        const size_t tot = c_dir.wrap ? s_disp.size() : (s_disp.size() - 1);
        for (size_t s_idx = 0; s_idx < tot; ++s_idx) {
          const size_t nx = (s_idx + 1) % s_disp.size();
          RenderedCell step_r{s_disp[s_idx], s_re[s_idx], false};
          emit_rule(a_o, step_r, k_o, s_disp[nx], t_list.size(), rn, s_commit[nx], nullptr);
        }
        return;
      }
      const std::u16string& tn = t_list[idx];
      for (const auto& ro : tables_map.at(tn).rows) {
        binds[tn] = &ro;
        self(self, idx + 1);
      }
      binds.erase(tn);
    };
    walk(walk, 0);
  }

  if (!sty_pend.empty()) {
    std::unordered_set<std::u16string> ok_sty;
    std::unordered_map<std::u16string, std::u16string> pref_map;
    for (const auto& kv : sty_entry_pref) {
      if (sty_has_cont.count(kv.first)) {
        ok_sty.insert(kv.first);
        pref_map[kv.second] = kv.first;
      }
    }
    for (const auto& item : sty_pend) {
      const StyCand& c = item.second;
      std::u16string sk;
      if (c.is_cont) {
        if (ok_sty.count(c.group)) sk = c.group;
      } else {
        if (ok_sty.count(c.group)) sk = c.group;
        else {
          auto pit = pref_map.find(c.prefix);
          if (pit != pref_map.end()) sk = pit->second;
        }
      }
      if (!sk.empty()) {
        expanded[item.first].is_stylized = true;
        expanded[item.first].style_key = std::move(sk);
      }
    }
  }

  // Guardrail 1: Dedup by exact pattern, check domain overlaps, deterministic sort.
  std::unordered_map<std::u16string, size_t> by_pat;
  std::vector<bool> keep(expanded.size(), false);
  for (size_t i = 0; i < expanded.size(); ++i) {
    const auto& r = expanded[i];
    auto it = by_pat.find(r.pattern);
    if (it == by_pat.end()) {
      by_pat.emplace(r.pattern, i);
      keep[i] = true;
      continue;
    }
    const size_t ex_i = it->second;
    const auto& ex = expanded[ex_i];
    if (r.table_bindings_count != ex.table_bindings_count) {
      if (r.table_bindings_count < ex.table_bindings_count) {
        keep[ex_i] = false;
        keep[i] = true;
        it->second = i;
      }
      continue;
    }
    if (r.repl == ex.repl && r.commit == ex.commit) {
      if (r.row_number < ex.row_number) {
        keep[ex_i] = false;
        keep[i] = true;
        it->second = i;
      }
      continue;
    }
    return false;  // Conflicting duplicate pattern.
  }

  out_rules->reserve(by_pat.size());
  for (size_t i = 0; i < expanded.size(); ++i) {
    if (keep[i]) out_rules->push_back(std::move(expanded[i]));
  }

  // Domain overlap check across same-length fixed-token rules.
  std::unordered_map<size_t, std::vector<size_t>> by_len;
  for (size_t i = 0; i < out_rules->size(); ++i) {
    const auto& d = (*out_rules)[i].domain;
    if (d.has_fixed && !d.fixed_tokens.empty()) {
      by_len[d.fixed_tokens.size()].push_back(i);
    }
  }
  for (const auto& kv : by_len) {
    const auto& bkt = kv.second;
    for (size_t ii = 0; ii < bkt.size(); ++ii) {
      const auto& a = (*out_rules)[bkt[ii]];
      if (a.domain.is_pure_literal) continue;
      for (size_t jj = 0; jj < bkt.size(); ++jj) {
        if (ii == jj) continue;
        const auto& b = (*out_rules)[bkt[jj]];
        if ((!b.domain.is_pure_literal && jj < ii) ||
            (a.repl == b.repl && a.commit == b.commit)) {
          continue;
        }
        DomainRel rel = CompareDomains(a.domain.fixed_tokens, b.domain.fixed_tokens);
        if (rel == DomainRel::kEqual && a.table_bindings_count == b.table_bindings_count) {
          return false;
        }
        if (rel == DomainRel::kPartial) {
          if (a.is_stylized && b.is_stylized && a.has_delim && b.has_delim) continue;
          return false;
        }
      }
    }
  }

  std::sort(out_rules->begin(), out_rules->end(),
            [](const CompiledV2Rule& a, const CompiledV2Rule& b) {
              if (a.table_bindings_count != b.table_bindings_count) {
                return a.table_bindings_count < b.table_bindings_count;
              }
              int ap = a.domain.is_pure_literal ? 0 : 1;
              int bp = b.domain.is_pure_literal ? 0 : 1;
              if (ap != bp) return ap < bp;
              if (a.domain.domain_size_log != b.domain.domain_size_log) {
                return a.domain.domain_size_log < b.domain.domain_size_log;
              }
              if (a.domain.regex_wildness != b.domain.regex_wildness) {
                return a.domain.regex_wildness < b.domain.regex_wildness;
              }
              if (a.has_delim_rank != b.has_delim_rank) {
                return a.has_delim_rank < b.has_delim_rank;
              }
              return a.pattern < b.pattern;
            });

  for (size_t idx = 0; idx < out_rules->size(); ++idx) {
    (*out_rules)[idx].spec_rank = static_cast<uint32_t>(idx + 1);
  }
  return true;
}

// =============================================================================
// 5. Partition E: Shortcodes Prefix Trie & Related `?` Cycling Map
// =============================================================================

bool IsEnclosedIdeographic(std::u16string_view emoji) {
  for (size_t i = 0; i < emoji.size();) {
    size_t consumed = 0;
    char32_t cp = DecodeCodePointAt(emoji, i, &consumed);
    i += consumed;
    if ((cp >= 0x1F200u && cp <= 0x1F2FFu) || (cp >= 0x1F100u && cp <= 0x1F1E5u)) return true;
  }
  return false;
}

bool IsTwoLetterFlagCode(std::u16string_view emoji, std::u16string_view name) {
  if (name.size() != 2 || !IsAsciiAlpha(name[0]) || !IsAsciiAlpha(name[1])) return false;
  for (size_t i = 0; i < emoji.size();) {
    size_t consumed = 0;
    char32_t cp = DecodeCodePointAt(emoji, i, &consumed);
    i += consumed;
    if (cp >= 0x1F1E6u && cp <= 0x1F1FFu) return true;
  }
  return false;
}

std::u16string CleanEmojiShortname(std::u16string_view raw_name) {
  std::u16string_view trimmed = TrimUtf16(raw_name);
  size_t cut = trimmed.size();
  for (size_t i = 0; i < trimmed.size(); ++i) {
    if (trimmed[i] == u'*' || trimmed[i] == u'(' || trimmed[i] == u')') {
      cut = i;
      break;
    }
  }
  trimmed = TrimUtf16(trimmed.substr(0, cut));
  std::u16string cleaned;
  cleaned.reserve(trimmed.size());
  for (char16_t ch : trimmed) {
    if (IsAsciiAlphaNum(ch) || ch == u'_' || ch == u'-' || ch >= 0x0080u) cleaned.push_back(ch);
  }
  return cleaned;
}

std::u16string MapNumericEmojiAlias(std::u16string_view name) {
  if (name == u"100") return u"hundred";
  if (name == u"1st") return u"first";
  if (name == u"2nd") return u"second";
  if (name == u"3rd") return u"third";
  if (name == u"911") return u"emergency";
  return {};
}

struct NormalizedEmojiRow {
  uint32_t row_number = 0;
  std::u16string emoji;
  std::u16string name;
};

struct NormalizedRelatedRow {
  uint32_t row_number = 0;
  std::u16string primary;
  std::u16string related;
};

struct ExtraEmoji {
  std::u16string emoji;
  uint32_t row_number = 0;
};

struct EmojiNameInfo {
  std::u16string emoji;
  uint32_t row_number = 0;
};

void BuildEmojiAndRelated(
    const std::vector<NormalizedEmojiRow>& emoji_rows,
    const std::vector<NormalizedRelatedRow>& related_rows,
    RuleSet* rs,
    std::vector<std::pair<std::u16string, EmojiNameInfo>>* ordered_name_to_primary) {
  rs->emoji_trie.clear();
  rs->emoji_trie.push_back(EmojiTrieNode{});
  rs->has_emoji = !emoji_rows.empty();

  std::unordered_map<std::u16string, std::vector<std::u16string>> name_to_all;
  std::unordered_map<std::u16string, std::vector<ExtraEmoji>> primary_to_extras;
  std::unordered_map<std::u16string, uint32_t> emoji_rank;

  for (const auto& er : emoji_rows) {
    std::u16string emoji(TrimUtf16(er.emoji));
    std::u16string name = CleanEmojiShortname(er.name);
    if (!emoji.empty() && emoji_rank.find(emoji) == emoji_rank.end()) {
      emoji_rank.emplace(emoji, er.row_number);
    }
    if (name.empty() || emoji.empty() ||
        IsEnclosedIdeographic(emoji) || IsTwoLetterFlagCode(emoji, name)) {
      continue;
    }
    if (IsAsciiDigit(name[0])) {
      name = MapNumericEmojiAlias(name);
      if (name.empty()) continue;
    }

    auto it = name_to_all.find(name);
    if (it == name_to_all.end()) {
      name_to_all.emplace(name, std::vector<std::u16string>{emoji});
      ordered_name_to_primary->push_back({name, EmojiNameInfo{emoji, er.row_number}});

      uint32_t node_idx = 0;
      for (char16_t ch : name) {
        int32_t child = rs->emoji_trie[node_idx].FindChild(ch);
        if (child < 0) {
          uint32_t new_idx = static_cast<uint32_t>(rs->emoji_trie.size());
          rs->emoji_trie.push_back(EmojiTrieNode{});
          rs->emoji_trie[new_idx].emoji = emoji;
          rs->emoji_trie[new_idx].row_number = er.row_number;
          rs->emoji_trie[node_idx].children.emplace_back(ch, new_idx);
          node_idx = new_idx;
        } else {
          node_idx = static_cast<uint32_t>(child);
        }
      }
    } else {
      auto& all_for_name = it->second;
      if (std::find(all_for_name.begin(), all_for_name.end(), emoji) == all_for_name.end()) {
        all_for_name.push_back(emoji);
        const std::u16string& primary = all_for_name[0];
        if (emoji != primary) {
          auto& extras = primary_to_extras[primary];
          bool exists = false;
          for (const auto& ex : extras) {
            if (ex.emoji == emoji) {
              exists = true;
              break;
            }
          }
          if (!exists) extras.push_back(ExtraEmoji{emoji, er.row_number});
        }
      }
    }
  }

  for (const auto& entry : *ordered_name_to_primary) {
    uint32_t node_idx = 0;
    for (char16_t ch : entry.first) {
      int32_t child = rs->emoji_trie[node_idx].FindChild(ch);
      if (child < 0) break;
      node_idx = static_cast<uint32_t>(child);
    }
    rs->emoji_trie[node_idx].emoji = entry.second.emoji;
    rs->emoji_trie[node_idx].exact = true;
    rs->emoji_trie[node_idx].row_number = entry.second.row_number;
  }

  rs->stats.emoji_count = ordered_name_to_primary->size();

  std::unordered_map<std::u16string, std::vector<std::u16string>> primary_to_related;
  std::unordered_map<std::u16string, uint32_t> related_row_map;
  std::vector<std::u16string> all_primaries_order;
  std::unordered_set<std::u16string> all_primaries_seen;

  for (const auto& kv : primary_to_extras) {
    if (all_primaries_seen.insert(kv.first).second) all_primaries_order.push_back(kv.first);
  }
  for (const auto& rr : related_rows) {
    std::u16string primary(TrimUtf16(rr.primary));
    if (primary.empty() || IsEnclosedIdeographic(primary)) continue;
    auto segmented = SegmentEmojis(rr.related);
    std::vector<std::u16string> filtered;
    filtered.reserve(segmented.size());
    for (auto& e : segmented) {
      if (!e.empty() && !IsEnclosedIdeographic(e)) filtered.push_back(std::move(e));
    }
    if (!filtered.empty()) {
      primary_to_related[primary] = std::move(filtered);
      related_row_map[primary] = rr.row_number;
      if (all_primaries_seen.insert(primary).second) all_primaries_order.push_back(primary);
    }
  }

  rs->stats.related_count = primary_to_related.size();
  rs->max_related_key_len = 0;

  for (const auto& primary : all_primaries_order) {
    std::vector<RelatedEmojiItem> merged;
    std::unordered_set<std::u16string> seen;
    seen.insert(primary);

    uint32_t rel_row = 0;
    auto row_it = related_row_map.find(primary);
    if (row_it != related_row_map.end()) rel_row = row_it->second;

    auto rel_it = primary_to_related.find(primary);
    if (rel_it != primary_to_related.end()) {
      for (const auto& e : rel_it->second) {
        if (seen.insert(e).second) {
          merged.push_back(RelatedEmojiItem{e, rel_row, true});
        }
      }
    }
    auto ex_it = primary_to_extras.find(primary);
    if (ex_it != primary_to_extras.end()) {
      std::vector<ExtraEmoji> extras;
      for (const auto& item : ex_it->second) {
        if (seen.find(item.emoji) == seen.end()) extras.push_back(item);
      }
      std::stable_sort(extras.begin(), extras.end(),
                       [&emoji_rank](const ExtraEmoji& a, const ExtraEmoji& b) {
                         auto ia = emoji_rank.find(a.emoji);
                         auto ib = emoji_rank.find(b.emoji);
                         uint32_t ra = (ia != emoji_rank.end())
                                           ? ia->second
                                           : (std::numeric_limits<uint32_t>::max)();
                         uint32_t rb = (ib != emoji_rank.end())
                                           ? ib->second
                                           : (std::numeric_limits<uint32_t>::max)();
                         return ra < rb;
                       });
      for (const auto& item : extras) {
        if (seen.insert(item.emoji).second) {
          merged.push_back(RelatedEmojiItem{item.emoji, item.row_number, false});
        }
      }
    }
    if (!merged.empty()) {
      if (primary.size() > rs->max_related_key_len) rs->max_related_key_len = primary.size();
      rs->emoji_related_map.emplace(primary, RelatedEmojiEntry{std::move(merged), rel_row});
    }
  }
}

// =============================================================================
// 6. Reverse Suffix Trie, Partition B, Scoped Ambi & Canonical FNV-1a64 Builder
// =============================================================================

struct StyBracketMatch {
  std::vector<char32_t> glyphs;
  char16_t key_char = 0;
  std::u16string ctx_key;
};

bool TryParseV2StyBracket(const CompiledV2Rule& rule, StyBracketMatch* out) {
  const std::u16string& p = rule.pattern;
  if (!rule.has_delim || !rule.has_capture || p.size() < 24 ||
      p[0] != u'(' || p[1] != u'[' || p[p.size() - 2] != kTransDelim) {
    return false;
  }
  char16_t key_ch = p.back();
  if (!IsAsciiAlphaNum(key_ch)) return false;
  if (p[p.size() - 4] != u']' || p[p.size() - 3] != u')') return false;
  std::u16string_view inner = std::u16string_view(p).substr(2, p.size() - 6);
  if (inner.empty() || inner[0] == u'^') return false;
  std::vector<CharAtom> atoms;
  if (!ParseClassAtoms(inner, &atoms) || atoms.size() < kMinStylizedContextAlts) return false;
  out->glyphs.clear();
  out->glyphs.reserve(atoms.size());
  for (const auto& a : atoms) {
    if (a.is_raw_dash) return false;
    out->glyphs.push_back(a.cp);
  }
  out->key_char = key_ch;
  out->ctx_key = std::u16string(inner);
  return true;
}

class FastCharClassBuilder {
 public:
  uint32_t GetOrAdd(const TokenDomain& cps) {
    auto it = key_to_idx_.find(cps);
    if (it != key_to_idx_.end()) return it->second;
    size_t best_s = 0, best_e = 0, j = 0;
    const size_t n = cps.size();
    for (size_t i = 0; i < n; ++i) {
      while (j < n && cps[j] - cps[i] < 256u) ++j;
      if (j - i > best_e - best_s) {
        best_s = i;
        best_e = j;
      }
    }
    FastCharClass cc;
    cc.base_cp = cps.empty() ? 0u : static_cast<uint32_t>(cps[best_s]);
    std::vector<uint32_t> outliers;
    for (char32_t cp : cps) {
      uint32_t c = static_cast<uint32_t>(cp);
      if (c >= cc.base_cp && c < cc.base_cp + 256u) {
        uint32_t off = c - cc.base_cp;
        cc.bits[off >> 6] |= (1ull << (off & 63u));
      } else {
        outliers.push_back(c);
      }
    }
    if (outliers.size() >= 1) cc.outlier0 = outliers[0];
    if (outliers.size() >= 2) cc.outlier1 = outliers[1];
    cc.extra_offset = static_cast<uint32_t>(extra_cps_.size());
    if (outliers.size() > 2) {
      cc.extra_count = static_cast<uint16_t>(outliers.size() - 2);
      extra_cps_.insert(extra_cps_.end(), outliers.begin() + 2, outliers.end());
    }
    uint32_t idx = static_cast<uint32_t>(classes_.size());
    key_to_idx_.emplace(cps, idx);
    classes_.push_back(cc);
    return idx;
  }

  std::vector<FastCharClass> classes_;
  std::vector<uint32_t> extra_cps_;

 private:
  std::map<TokenDomain, uint32_t> key_to_idx_;
};

class Utf16PoolBuilder {
 public:
  std::pair<uint32_t, uint16_t> Intern(std::u16string_view s) {
    if (s.empty()) return {0u, 0u};
    std::u16string key(s);
    auto it = cache_.find(key);
    if (it != cache_.end()) return it->second;
    uint32_t off = static_cast<uint32_t>(units_.size());
    uint16_t len = static_cast<uint16_t>(s.size());
    units_.insert(units_.end(), s.begin(), s.end());
    std::pair<uint32_t, uint16_t> res{off, len};
    cache_.emplace(std::move(key), res);
    return res;
  }

  std::vector<char16_t> units_;

 private:
  std::unordered_map<std::u16string, std::pair<uint32_t, uint16_t>> cache_;
};

void ExpandKeyVariantsForAmbi(std::u16string_view key, std::vector<std::u16string>* out) {
  out->clear();
  // Strip `[...]` segments before checking for regex metacharacters.
  bool in_c = false;
  for (size_t i = 0; i < key.size(); ++i) {
    char16_t c = key[i];
    if (in_c) {
      if (c == u']') in_c = false;
      continue;
    }
    if (c == u'[') {
      in_c = true;
      continue;
    }
    if (c == u'(' || c == u')' || c == u'*' || c == u'+' || c == u'?' ||
        c == u'|' || c == u'^' || c == u'$') {
      return;
    }
  }
  ExpandSimpleClassExpr(key, 64, 16, out);
}

struct ScopedPreEntry {
  std::vector<TokenDomain> pre;
  uint32_t min_sr = (std::numeric_limits<uint32_t>::max)();
};

void DeriveScopedAmbi(
    const std::vector<CompiledV2Rule>& compiled_rules, const V2Meta& meta,
    std::set<std::u16string>* uncond_set,
    std::map<std::u16string, std::map<std::u16string, ScopedPreEntry>>* scoped_raw) {
  uncond_set->clear();
  scoped_raw->clear();
  if (meta.ambi_mode == "none") return;

  std::unordered_set<std::u16string> stand_keys;
  std::unordered_set<std::u16string> ctx_keys;
  struct Cand {
    size_t rule_idx;
    bool has_delim;
    std::vector<std::u16string> vars;
  };
  std::vector<Cand> cands;

  for (size_t idx = 0; idx < compiled_rules.size(); ++idx) {
    const auto& r = compiled_rules[idx];
    if (r.key_display.empty() || r.is_stylized) continue;
    if ((meta.literal_prefix != 0 && r.key_display[0] == meta.literal_prefix) ||
        (meta.shortcode_trigger != 0 && r.key_display[0] == meta.shortcode_trigger)) {
      continue;
    }
    std::vector<std::u16string> vs;
    ExpandKeyVariantsForAmbi(r.key_display, &vs);
    if (vs.empty()) continue;
    auto& tgt = r.has_delim ? ctx_keys : stand_keys;
    for (const auto& v : vs) tgt.insert(v);
    cands.push_back(Cand{idx, r.has_delim, std::move(vs)});
  }

  for (const auto& it : cands) {
    const auto& r = compiled_rules[it.rule_idx];
    for (const auto& v : it.vars) {
      if (v.size() <= 1) continue;
      bool trig = false;
      for (size_t l = 1; l < v.size(); ++l) {
        std::u16string p = v.substr(0, l);
        if (stand_keys.count(p) || (it.has_delim && ctx_keys.count(p))) {
          trig = true;
          break;
        }
      }
      if (!trig) continue;
      for (size_t l = 1; l < v.size(); ++l) {
        std::u16string p = v.substr(0, l);
        if (!it.has_delim) {
          uncond_set->insert(std::move(p));
          continue;
        }
        if (!r.domain.has_fixed || r.domain.delim_index <= 0) {
          uncond_set->insert(std::move(p));
          continue;
        }
        const size_t d_idx = static_cast<size_t>(r.domain.delim_index);
        std::vector<TokenDomain> pre(r.domain.fixed_tokens.begin(),
                                     r.domain.fixed_tokens.begin() + static_cast<ptrdiff_t>(d_idx));
        std::u16string pk;
        for (size_t ti = 0; ti < pre.size(); ++ti) {
          if (ti > 0) pk.push_back(0x0001u);
          if (pre[ti].size() == 1) {
            AppendCodePoint(&pk, pre[ti][0]);
          } else {
            std::vector<std::u16string> strs;
            strs.reserve(pre[ti].size());
            for (char32_t cp : pre[ti]) strs.push_back(CodePointToU16(cp));
            std::sort(strs.begin(), strs.end());
            for (const auto& s : strs) pk.append(s);
          }
        }
        auto& by_pre = (*scoped_raw)[p];
        auto pit = by_pre.find(pk);
        if (pit == by_pre.end()) {
          by_pre.emplace(std::move(pk), ScopedPreEntry{std::move(pre), r.spec_rank});
        } else if (r.spec_rank < pit->second.min_sr) {
          pit->second.min_sr = r.spec_rank;
        }
      }
    }
  }
}

uint64_t ComputeV2CanonicalFingerprint(
    const std::vector<CompiledV2Rule>& compiled_rules, const V2Meta& meta,
    const std::set<std::u16string>& uncond_set,
    const std::map<std::u16string, std::map<std::u16string, ScopedPreEntry>>& scoped_raw,
    const std::vector<std::pair<std::u16string, EmojiNameInfo>>& ordered_emojis,
    const std::unordered_map<std::u16string, RelatedEmojiEntry>& related_map) {
  std::u16string hist_src;
  auto append_sig = [&](std::u16string_view part) {
    if (!hist_src.empty()) hist_src.push_back(u'|');
    hist_src.append(part);
  };

  if (!uncond_set.empty()) {
    std::u16string s = u"U:";
    bool first = true;
    for (const auto& u : uncond_set) {
      if (!first) s.push_back(0x0001u);
      first = false;
      s.append(u);
    }
    append_sig(s);
  }
  if (!scoped_raw.empty()) {
    std::u16string s = u"S:";
    bool first_p = true;
    for (const auto& kv : scoped_raw) {
      if (!first_p) s.push_back(0x0004u);
      first_p = false;
      s.append(kv.first);
      s.push_back(0x0002u);
      bool first_k = true;
      for (const auto& pkv : kv.second) {
        if (!first_k) s.push_back(0x0003u);
        first_k = false;
        s.append(pkv.first);
      }
    }
    append_sig(s);
  }
  if (!related_map.empty() && meta.related_key != 0) {
    append_sig(std::u16string(u"R:") + std::u16string(1, meta.related_key));
  }
  if (!ordered_emojis.empty() && meta.shortcode_trigger != 0) {
    append_sig(std::u16string(u"C:") + std::u16string(1, meta.shortcode_trigger));
  }

  struct FpRule {
    std::u16string pattern;
    std::u16string repl;
    uint64_t spec_rank;
    bool commit;
  };
  std::vector<FpRule> m_list;
  m_list.reserve(compiled_rules.size() + 2);
  for (const auto& r : compiled_rules) {
    m_list.push_back(FpRule{r.pattern, r.repl, r.spec_rank, r.commit});
  }
  if (meta.literal_prefix != 0) {
    std::u16string ep = (meta.literal_prefix == u'\\')
                            ? std::u16string(u"\\\\")
                            : EscapeRegexLiteral(std::u16string_view(&meta.literal_prefix, 1));
    m_list.push_back(FpRule{ep + u"([a-zA-Z`$~]+)", u"$1", 9007199254740991ull, false});
    m_list.push_back(FpRule{u"([a-zA-Z`@\\./0-9$])\u001d([a-zA-Z`@\\./0-9$]+)", u"$1$2",
                            9007199254740991ull, false});
  }
  std::sort(m_list.begin(), m_list.end(),
            [](const FpRule& a, const FpRule& b) { return a.pattern < b.pattern; });

  uint32_t h1 = 0x811C9DC5u;
  uint32_t h2 = 0x9E3779B9u;
  auto mix = [&](std::u16string_view s) {
    for (char16_t c : s) {
      h1 = (h1 ^ static_cast<uint32_t>(c & 0xFFu)) * 0x01000193u;
      h2 = (h2 ^ static_cast<uint32_t>(c >> 8) ^ static_cast<uint32_t>(c & 0xFFu)) * 0x01000193u;
    }
    h1 = (h1 ^ 0x1Fu) * 0x01000193u;
  };

  auto u64_to_u16 = [](uint64_t v) {
    std::string s = std::to_string(v);
    return std::u16string(s.begin(), s.end());
  };

  mix(u"V2");
  std::u16string meta_sig;
  meta_sig.append(meta.literal_prefix != 0 ? std::u16string(1, meta.literal_prefix) : u"none");
  meta_sig.push_back(0);
  meta_sig.append(meta.commit_on_space ? u"true" : u"false");
  meta_sig.push_back(0);
  if (meta.shortcode_trigger != 0) meta_sig.push_back(meta.shortcode_trigger);
  meta_sig.push_back(0);
  if (meta.related_key != 0) meta_sig.push_back(meta.related_key);
  meta_sig.push_back(0);
  meta_sig.append(hist_src);
  mix(meta_sig);

  mix(u"M");
  for (const auto& r : m_list) {
    std::u16string s = u"0";
    s.push_back(0);
    s.append(r.pattern);
    s.push_back(0);
    s.append(r.repl);
    s.push_back(0);
    s.append(u64_to_u16(r.spec_rank));
    if (r.commit) {
      s.push_back(0);
      s.push_back(u'C');
    }
    mix(s);
  }

  mix(u"E");
  std::vector<std::pair<std::u16string, std::u16string>> em_sorted;
  em_sorted.reserve(ordered_emojis.size());
  for (const auto& kv : ordered_emojis) em_sorted.emplace_back(kv.first, kv.second.emoji);
  std::sort(em_sorted.begin(), em_sorted.end(),
            [](const auto& a, const auto& b) { return a.first < b.first; });
  for (const auto& kv : em_sorted) {
    std::u16string s = kv.first;
    s.push_back(0);
    s.append(kv.second);
    mix(s);
  }

  mix(u"R");
  std::vector<std::u16string> rel_keys;
  rel_keys.reserve(related_map.size());
  for (const auto& kv : related_map) rel_keys.push_back(kv.first);
  std::sort(rel_keys.begin(), rel_keys.end());
  for (const auto& k : rel_keys) {
    const auto& lst = related_map.at(k).list;
    std::u16string s = k;
    s.push_back(0);
    for (size_t i = 0; i < lst.size(); ++i) {
      if (i > 0) s.push_back(0x0001u);
      s.append(lst[i].emoji);
    }
    mix(s);
  }

  return (static_cast<uint64_t>(h1) << 32) | static_cast<uint64_t>(h2);
}

bool IsShortcodesHeaderRow(const std::vector<std::string>& row) {
  if (row.size() < 2) return false;
  std::string h0 = ToLowerAsciiStr(TrimAsciiCopy(row[0]));
  std::string h1 = ToLowerAsciiStr(TrimAsciiCopy(row[1]));
  return (h0 == "output" || h0 == "emoji" || h0 == "symbol" || h0 == "char") &&
         (h1 == "shortcode" || h1 == "name" || h1 == "code" || h1 == "key");
}

bool IsRelatedHeaderRow(const std::vector<std::string>& row) {
  if (row.size() < 2) return false;
  std::string h0 = ToLowerAsciiStr(TrimAsciiCopy(row[0]));
  std::string h1 = ToLowerAsciiStr(TrimAsciiCopy(row[1]));
  return (h0 == "primary" || h0 == "emoji" || h0 == "base" || h0 == "start") &&
         (h1 == "variants" || h1 == "variant" || h1 == "related" ||
          h1 == "sequence" || h1 == "list");
}

}  // namespace

std::shared_ptr<const RuleSet> CompileRuleSetFromV2(const RawV2SpreadsheetInput& input) {
  V2Meta meta;
  if (!ParseMetaRows(input.meta_rows, &meta)) return nullptr;

  std::unordered_map<std::u16string, TableEntry> symbols_map;
  if (!ParseSymbolsRows(input.symbols_rows, &symbols_map)) return nullptr;

  std::unordered_map<std::u16string, TableEntry> tables_map;
  std::vector<std::u16string> map_names;
  if (!ParseMapsRows(input.maps_rows, symbols_map, &tables_map, &map_names)) return nullptr;

  std::vector<NormalizedEmojiRow> emoji_rows;
  size_t sc_start = (!input.shortcodes_rows.empty() && IsShortcodesHeaderRow(input.shortcodes_rows[0]))
                        ? 1u : 0u;
  for (size_t i = sc_start; i < input.shortcodes_rows.size(); ++i) {
    const auto& row = input.shortcodes_rows[i];
    if (IsBannerRowUtf8(row, 2) || row.size() < 2) continue;
    if (row.size() > 2 && EqualsIgnoreCaseAscii(TrimAsciiCopy(row[2]), "useless")) continue;
    std::u16string em(TrimUtf16(Utf8ToUtf16(row[0])));
    std::u16string nm(TrimUtf16(Utf8ToUtf16(row[1])));
    if (!em.empty() && !nm.empty()) {
      emoji_rows.push_back(NormalizedEmojiRow{static_cast<uint32_t>(i + 1), std::move(em), std::move(nm)});
    }
  }

  std::vector<NormalizedRelatedRow> related_rows;
  size_t rel_start = (!input.related_rows.empty() && IsRelatedHeaderRow(input.related_rows[0]))
                         ? 1u : 0u;
  for (size_t i = rel_start; i < input.related_rows.size(); ++i) {
    const auto& row = input.related_rows[i];
    if (IsBannerRowUtf8(row, 2) || row.size() < 2) continue;
    std::u16string pri(TrimUtf16(Utf8ToUtf16(row[0])));
    std::u16string rel(TrimUtf16(Utf8ToUtf16(row[1])));
    if (!pri.empty() && !rel.empty()) {
      related_rows.push_back(NormalizedRelatedRow{static_cast<uint32_t>(i + 1), std::move(pri), std::move(rel)});
    }
  }

  const bool has_sc = !emoji_rows.empty();
  std::vector<CompiledV2Rule> compiled_rules;
  size_t authored_rules = 0;
  if (!ExpandRulesRows(input.rules_rows, tables_map, map_names, meta, has_sc,
                       &compiled_rules, &authored_rules)) {
    return nullptr;
  }

  auto rs = std::make_shared<RuleSet>();
  auto store = std::make_unique<V2OwnedStorage>();
  store->trie_ascii_root.fill(-1);
  store->ambi_uncond_ascii.fill(0);
  store->ambi_scoped_ascii.fill(-1);

  FastCharClassBuilder cc_builder;
  Utf16PoolBuilder pool;

  // Partition B stylized tracking.
  std::unordered_map<std::u16string, uint32_t> style_key_to_idx;
  std::vector<std::array<StaticStylizedEntry, 128>> sty_tables_vec;
  std::map<char32_t, std::vector<uint8_t>> glyph_to_styles;
  std::set<std::pair<uint32_t, std::u16string>> reg_ctx;

  auto get_sty_idx = [&](const std::u16string& key) -> uint32_t {
    auto it = style_key_to_idx.find(key);
    if (it != style_key_to_idx.end()) return it->second;
    uint32_t idx = static_cast<uint32_t>(sty_tables_vec.size());
    style_key_to_idx.emplace(key, idx);
    std::array<StaticStylizedEntry, 128> empty_tbl{};
    for (auto& e : empty_tbl) e = StaticStylizedEntry{0u, 0u, 0u, false, false};
    sty_tables_vec.push_back(empty_tbl);
    return idx;
  };

  struct DynTrieNode {
    std::map<uint32_t, uint32_t> exact;
    std::map<uint32_t, uint32_t> classes;
    std::vector<uint32_t> leaves;
  };
  std::vector<DynTrieNode> dyn_nodes;
  std::map<uint32_t, uint32_t> other_roots;

  auto alloc_node = [&]() -> uint32_t {
    uint32_t idx = static_cast<uint32_t>(dyn_nodes.size());
    dyn_nodes.push_back(DynTrieNode{});
    return idx;
  };
  auto get_root = [&](uint32_t cp) -> uint32_t {
    if (cp < 128u) {
      if (store->trie_ascii_root[cp] < 0) {
        store->trie_ascii_root[cp] = static_cast<int32_t>(alloc_node());
      }
      return static_cast<uint32_t>(store->trie_ascii_root[cp]);
    }
    auto it = other_roots.find(cp);
    if (it == other_roots.end()) {
      uint32_t idx = alloc_node();
      other_roots.emplace(cp, idx);
      return idx;
    }
    return it->second;
  };

  size_t sty_rule_count = 0;
  size_t max_rule_u16 = 0;

  for (const auto& r : compiled_rules) {
    StyBracketMatch bs;
    if (TryParseV2StyBracket(r, &bs)) {
      uint32_t s_idx = get_sty_idx(!r.style_key.empty() ? r.style_key : bs.ctx_key);
      if (reg_ctx.emplace(s_idx, bs.ctx_key).second) {
        for (char32_t gcp : bs.glyphs) {
          auto& arr = glyph_to_styles[gcp];
          uint8_t s8 = static_cast<uint8_t>(s_idx);
          if (std::find(arr.begin(), arr.end(), s8) == arr.end() && arr.size() < 4) {
            arr.push_back(s8);
          }
        }
      }
      const size_t kc = static_cast<size_t>(bs.key_char);
      if (!sty_tables_vec[s_idx][kc].valid) {
        auto [ro, rl] = pool.Intern(r.raw_repl);
        sty_tables_vec[s_idx][kc] = StaticStylizedEntry{ro, rl, r.spec_rank, true, r.commit};
      }
      ++sty_rule_count;
      continue;
    }

    if (!r.domain.has_fixed || r.domain.fixed_tokens.empty()) {
      return nullptr;  // Zero-regex runtime requires fixed-length token domains.
    }
    const auto& fixed = r.domain.fixed_tokens;
    bool all_bmp = true;
    size_t max_u = 0;
    for (const auto& ts : fixed) {
      size_t tm = 1;
      for (char32_t cp : ts) {
        if (cp > 0xFFFFu) {
          all_bmp = false;
          tm = 2;
        }
      }
      max_u += tm;
    }
    if (max_u > max_rule_u16) max_rule_u16 = max_u;

    auto [ro, rl] = pool.Intern(r.raw_repl);
    int16_t s_idx = (r.is_stylized && !r.style_key.empty())
                        ? static_cast<int16_t>(get_sty_idx(r.style_key))
                        : static_cast<int16_t>(-1);
    uint32_t leaf_idx = static_cast<uint32_t>(store->trie_leaves.size());
    store->trie_leaves.push_back(RevTrieLeaf{
        ro, rl, r.spec_rank, static_cast<uint16_t>(r.domain.after_token_count),
        all_bmp ? static_cast<int16_t>(fixed.size()) : static_cast<int16_t>(-1),
        s_idx, r.has_delim, r.has_capture,
        r.has_capture && r.domain.delim_index > static_cast<int>(r.domain.after_token_count),
        r.is_stylized, r.commit});

    for (char32_t last_cp : fixed.back()) {
      uint32_t cur = get_root(static_cast<uint32_t>(last_cp));
      for (size_t t = fixed.size() - 1; t-- > 0;) {
        const auto& ts = fixed[t];
        if (ts.size() == 1) {
          uint32_t cp = static_cast<uint32_t>(ts[0]);
          auto it = dyn_nodes[cur].exact.find(cp);
          if (it == dyn_nodes[cur].exact.end()) {
            uint32_t nxt = alloc_node();
            dyn_nodes[cur].exact.emplace(cp, nxt);
            cur = nxt;
          } else {
            cur = it->second;
          }
        } else {
          uint32_t cidx = cc_builder.GetOrAdd(ts);
          auto it = dyn_nodes[cur].classes.find(cidx);
          if (it == dyn_nodes[cur].classes.end()) {
            uint32_t nxt = alloc_node();
            dyn_nodes[cur].classes.emplace(cidx, nxt);
            cur = nxt;
          } else {
            cur = it->second;
          }
        }
      }
      dyn_nodes[cur].leaves.push_back(leaf_idx);
    }
  }

  // Flatten Reverse Suffix Trie into CSR arrays.
  store->trie_nodes.reserve(dyn_nodes.size());
  for (auto& dn : dyn_nodes) {
    uint32_t e_off = static_cast<uint32_t>(store->trie_exact_edges.size());
    for (const auto& kv : dn.exact) {
      store->trie_exact_edges.push_back(RevTrieExactEdge{kv.first, kv.second});
    }
    uint32_t c_off = static_cast<uint32_t>(store->trie_class_edges.size());
    for (const auto& kv : dn.classes) {
      store->trie_class_edges.push_back(RevTrieClassEdge{kv.first, kv.second});
    }
    uint32_t l_off = static_cast<uint32_t>(store->trie_leaf_indices.size());
    std::sort(dn.leaves.begin(), dn.leaves.end(),
              [&](uint32_t a, uint32_t b) {
                return store->trie_leaves[a].spec_rank < store->trie_leaves[b].spec_rank;
              });
    store->trie_leaf_indices.insert(store->trie_leaf_indices.end(), dn.leaves.begin(), dn.leaves.end());
    store->trie_nodes.push_back(RevTrieNode{
        e_off, static_cast<uint16_t>(store->trie_exact_edges.size() - e_off),
        c_off, static_cast<uint16_t>(store->trie_class_edges.size() - c_off),
        l_off, static_cast<uint16_t>(store->trie_leaf_indices.size() - l_off)});
  }
  for (const auto& kv : other_roots) {
    store->trie_other_roots.push_back(RevTrieOtherRoot{kv.first, kv.second});
  }

  // Flatten Partition B stylized tables & glyphs.
  store->sty_glyphs.reserve(glyph_to_styles.size());
  for (const auto& kv : glyph_to_styles) {
    StaticStylizedGlyph g{static_cast<uint32_t>(kv.first),
                          static_cast<uint8_t>(kv.second.size()), {0, 0, 0, 0}};
    for (size_t k = 0; k < kv.second.size(); ++k) g.styles[k] = kv.second[k];
    store->sty_glyphs.push_back(g);
  }
  store->sty_tables.reserve(sty_tables_vec.size() * 128u);
  for (const auto& tbl : sty_tables_vec) {
    store->sty_tables.insert(store->sty_tables.end(), tbl.begin(), tbl.end());
  }

  // Build O(1) context-scoped ambi tables (sharing cc_builder!).
  std::set<std::u16string> uncond_set;
  std::map<std::u16string, std::map<std::u16string, ScopedPreEntry>> scoped_raw;
  DeriveScopedAmbi(compiled_rules, meta, &uncond_set, &scoped_raw);

  size_t ambi_max_len = 0;
  for (const auto& p : uncond_set) {
    if (p.size() > ambi_max_len) ambi_max_len = p.size();
    if (p.size() == 1 && p[0] < 128u) {
      store->ambi_uncond_ascii[p[0]] = 1;
    } else {
      auto [po, pl] = pool.Intern(p);
      store->ambi_uncond_multi.push_back(StaticPoolSlice{po, pl});
    }
  }
  for (const auto& kv : scoped_raw) {
    const auto& p = kv.first;
    if (p.size() > ambi_max_len) ambi_max_len = p.size();
    uint16_t grp_idx = static_cast<uint16_t>(store->ambi_scoped_groups.size());
    uint32_t pat_off = static_cast<uint32_t>(store->ambi_scoped_patterns.size());
    for (const auto& pkv : kv.second) {
      const auto& ent = pkv.second;
      uint32_t tok_off = static_cast<uint32_t>(store->ambi_tokens.size());
      for (const auto& ts : ent.pre) {
        if (ts.size() == 1) {
          store->ambi_tokens.push_back(StaticAmbiToken{-1, static_cast<uint32_t>(ts[0])});
        } else {
          store->ambi_tokens.push_back(StaticAmbiToken{static_cast<int32_t>(cc_builder.GetOrAdd(ts)), 0u});
        }
      }
      store->ambi_scoped_patterns.push_back(StaticAmbiScopedPattern{
          tok_off, static_cast<uint16_t>(store->ambi_tokens.size() - tok_off), ent.min_sr});
    }
    store->ambi_scoped_groups.push_back(StaticAmbiScopedGroup{
        pat_off, static_cast<uint16_t>(store->ambi_scoped_patterns.size() - pat_off)});
    if (p.size() == 1 && p[0] < 128u) {
      store->ambi_scoped_ascii[p[0]] = static_cast<int16_t>(grp_idx);
    } else {
      auto [po, pl] = pool.Intern(p);
      store->ambi_scoped_multi.push_back(StaticAmbiScopedMulti{po, pl, grp_idx});
    }
  }

  store->utf16_pool = std::move(pool.units_);
  store->classes = std::move(cc_builder.classes_);
  store->class_extra_cps = std::move(cc_builder.extra_cps_);

  // Build Partition E1/E2 Shortcode Trie + Related map.
  std::vector<std::pair<std::u16string, EmojiNameInfo>> ordered_emojis;
  BuildEmojiAndRelated(emoji_rows, related_rows, rs.get(), &ordered_emojis);

  const uint64_t fp = ComputeV2CanonicalFingerprint(
      compiled_rules, meta, uncond_set, scoped_raw, ordered_emojis, rs->emoji_related_map);

  // Wire non-owning V2FastTables pointers into owned storage.
  V2FastTables& t = rs->v2;
  t.utf16_pool = store->utf16_pool.data();
  t.utf16_pool_size = store->utf16_pool.size();
  t.classes = store->classes.data();
  t.class_count = store->classes.size();
  t.class_extra_cps = store->class_extra_cps.data();
  t.class_extra_count = store->class_extra_cps.size();

  t.trie_ascii_root = store->trie_ascii_root.data();
  t.trie_other_roots = store->trie_other_roots.data();
  t.trie_other_root_count = store->trie_other_roots.size();
  t.trie_nodes = store->trie_nodes.data();
  t.trie_node_count = store->trie_nodes.size();
  t.trie_exact_edges = store->trie_exact_edges.data();
  t.trie_exact_edge_count = store->trie_exact_edges.size();
  t.trie_class_edges = store->trie_class_edges.data();
  t.trie_class_edge_count = store->trie_class_edges.size();
  t.trie_leaf_indices = store->trie_leaf_indices.data();
  t.trie_leaf_index_count = store->trie_leaf_indices.size();
  t.trie_leaves = store->trie_leaves.data();
  t.trie_leaf_count = store->trie_leaves.size();

  t.sty_glyphs = store->sty_glyphs.data();
  t.sty_glyph_count = store->sty_glyphs.size();
  t.sty_tables = store->sty_tables.data();
  t.sty_style_count = sty_tables_vec.size();

  t.ambi_uncond_ascii = store->ambi_uncond_ascii.data();
  t.ambi_uncond_multi = store->ambi_uncond_multi.data();
  t.ambi_uncond_multi_count = store->ambi_uncond_multi.size();
  t.ambi_scoped_ascii = store->ambi_scoped_ascii.data();
  t.ambi_scoped_multi = store->ambi_scoped_multi.data();
  t.ambi_scoped_multi_count = store->ambi_scoped_multi.size();
  t.ambi_scoped_groups = store->ambi_scoped_groups.data();
  t.ambi_scoped_group_count = store->ambi_scoped_groups.size();
  t.ambi_scoped_patterns = store->ambi_scoped_patterns.data();
  t.ambi_scoped_pattern_count = store->ambi_scoped_patterns.size();
  t.ambi_tokens = store->ambi_tokens.data();
  t.ambi_token_count = store->ambi_tokens.size();
  t.ambi_max_len = ambi_max_len;

  t.max_rule_len = max_rule_u16;
  t.canonical_fingerprint = fp;
  t.authored_rules = authored_rules;
  t.sheet_rules = compiled_rules.size();
  t.stylized_rule_count = sty_rule_count;
  t.literal_prefix = meta.literal_prefix;
  t.shortcode_trigger = meta.shortcode_trigger;
  t.related_key = meta.related_key;
  t.commit_on_space = meta.commit_on_space;

  rs->owned_v2 = std::move(store);
  rs->max_rule_len = max_rule_u16;
  rs->fingerprint = fp;
  rs->stats.authored_rules = authored_rules;
  rs->stats.sheet_rules = compiled_rules.size();
  rs->stats.total_master = compiled_rules.size() + (meta.literal_prefix != 0 ? 2u : 0u);
  rs->stats.trie_count = t.trie_leaf_count;
  rs->stats.trie_node_count = t.trie_node_count;
  rs->stats.char_class_count = t.class_count;
  rs->stats.stylized_count = sty_rule_count;
  rs->stats.stylized_styles_count = sty_tables_vec.size();
  return rs;
}

std::shared_ptr<const RuleSet> CompileRuleSetFromV2Fast(
    const V2FastTables& tables,
    const EmbeddedEmojiRow* emoji, size_t emoji_count,
    const EmbeddedRelatedRow* related, size_t related_count) {
  auto rs = std::make_shared<RuleSet>();
  rs->v2 = tables;
  rs->max_rule_len = tables.max_rule_len;
  rs->fingerprint = tables.canonical_fingerprint;

  rs->stats.authored_rules = tables.authored_rules;
  rs->stats.sheet_rules = tables.sheet_rules;
  rs->stats.total_master = tables.sheet_rules + (tables.literal_prefix != 0 ? 2u : 0u);
  rs->stats.trie_count = tables.trie_leaf_count;
  rs->stats.trie_node_count = tables.trie_node_count;
  rs->stats.char_class_count = tables.class_count;
  rs->stats.stylized_count = tables.stylized_rule_count;
  rs->stats.stylized_styles_count = tables.sty_style_count;

  std::vector<NormalizedEmojiRow> emoji_rows;
  emoji_rows.reserve(emoji_count);
  for (size_t i = 0; i < emoji_count; ++i) {
    emoji_rows.push_back(NormalizedEmojiRow{
        emoji[i].row_number, Utf8ToUtf16(emoji[i].emoji), Utf8ToUtf16(emoji[i].name)});
  }

  std::vector<NormalizedRelatedRow> related_rows;
  related_rows.reserve(related_count);
  for (size_t i = 0; i < related_count; ++i) {
    related_rows.push_back(NormalizedRelatedRow{
        related[i].row_number, Utf8ToUtf16(related[i].primary),
        Utf8ToUtf16(related[i].related)});
  }

  std::vector<std::pair<std::u16string, EmojiNameInfo>> ordered_emojis;
  BuildEmojiAndRelated(emoji_rows, related_rows, rs.get(), &ordered_emojis);
  return rs;
}

}  // namespace varamozhi
