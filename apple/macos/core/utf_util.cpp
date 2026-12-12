#include "utf_util.h"

namespace varamozhi {

namespace {

bool IsHighSurrogate(char16_t ch) {
  return ch >= 0xD800 && ch <= 0xDBFF;
}

bool IsLowSurrogate(char16_t ch) {
  return ch >= 0xDC00 && ch <= 0xDFFF;
}

bool IsRegionalIndicator(char32_t cp) {
  return cp >= 0x1F1E6 && cp <= 0x1F1FF;
}

bool IsEmojiModifier(char32_t cp) {
  return cp == 0xFE0F || cp == 0xFE0E || cp == 0x20E3 ||
         (cp >= 0x1F3FB && cp <= 0x1F3FF) ||
         (cp >= 0xE0020 && cp <= 0xE007F);
}

bool IsWhitespaceUnit(char16_t ch) {
  return ch == u' ' || ch == u'\t' || ch == u'\r' || ch == u'\n' ||
         ch == u'\v' || ch == u'\f' || ch == 0x00A0 || ch == 0xFEFF;
}

// Decodes one code point ending at `end_idx` (exclusive). Sets *start_idx to
// the start of that code point in `text`.
char32_t DecodeCodePointBefore(std::u16string_view text, size_t end_idx, size_t* start_idx) {
  if (end_idx == 0) {
    *start_idx = 0;
    return 0;
  }
  char16_t last = text[end_idx - 1];
  if (IsLowSurrogate(last) && end_idx >= 2 && IsHighSurrogate(text[end_idx - 2])) {
    *start_idx = end_idx - 2;
    char32_t hi = static_cast<char32_t>(text[end_idx - 2] - 0xD800);
    char32_t lo = static_cast<char32_t>(last - 0xDC00);
    return 0x10000u + ((hi << 10) | lo);
  }
  *start_idx = end_idx - 1;
  return static_cast<char32_t>(last);
}

}  // namespace

int HexValue(char16_t ch) {
  if (ch >= u'0' && ch <= u'9') return static_cast<int>(ch - u'0');
  if (ch >= u'a' && ch <= u'f') return static_cast<int>(ch - u'a' + 10);
  if (ch >= u'A' && ch <= u'F') return static_cast<int>(ch - u'A' + 10);
  return -1;
}

void AppendCodePoint(std::u16string* out, char32_t cp) {
  if (cp <= 0xFFFFu) {
    out->push_back(static_cast<char16_t>(cp));
  } else if (cp <= 0x10FFFFu) {
    cp -= 0x10000u;
    out->push_back(static_cast<char16_t>(0xD800u + (cp >> 10)));
    out->push_back(static_cast<char16_t>(0xDC00u + (cp & 0x3FFu)));
  } else {
    out->push_back(0xFFFDu);
  }
}

char32_t DecodeCodePointAt(std::u16string_view utf16, size_t idx, size_t* units_consumed) {
  if (idx >= utf16.size()) {
    if (units_consumed) *units_consumed = 0;
    return 0;
  }
  char16_t first = utf16[idx];
  if (IsHighSurrogate(first) && idx + 1 < utf16.size() && IsLowSurrogate(utf16[idx + 1])) {
    if (units_consumed) *units_consumed = 2;
    char32_t hi = static_cast<char32_t>(first - 0xD800);
    char32_t lo = static_cast<char32_t>(utf16[idx + 1] - 0xDC00);
    return 0x10000u + ((hi << 10) | lo);
  }
  if (units_consumed) *units_consumed = 1;
  return static_cast<char32_t>(first);
}

std::u16string Utf8ToUtf16(std::string_view utf8) {
  std::u16string out;
  out.reserve(utf8.size());
  size_t i = 0;
  const size_t n = utf8.size();

  while (i < n) {
    uint8_t b0 = static_cast<uint8_t>(utf8[i]);
    if (b0 < 0x80u) {
      out.push_back(static_cast<char16_t>(b0));
      ++i;
    } else if ((b0 & 0xE0u) == 0xC0u && i + 1 < n) {
      uint8_t b1 = static_cast<uint8_t>(utf8[i + 1]);
      if ((b1 & 0xC0u) == 0x80u) {
        char32_t cp = (static_cast<char32_t>(b0 & 0x1Fu) << 6) |
                      static_cast<char32_t>(b1 & 0x3Fu);
        if (cp >= 0x80u) {
          AppendCodePoint(&out, cp);
          i += 2;
          continue;
        }
      }
      out.push_back(0xFFFDu);
      ++i;
    } else if ((b0 & 0xF0u) == 0xE0u && i + 2 < n) {
      uint8_t b1 = static_cast<uint8_t>(utf8[i + 1]);
      uint8_t b2 = static_cast<uint8_t>(utf8[i + 2]);
      if ((b1 & 0xC0u) == 0x80u && (b2 & 0xC0u) == 0x80u) {
        char32_t cp = (static_cast<char32_t>(b0 & 0x0Fu) << 12) |
                      (static_cast<char32_t>(b1 & 0x3Fu) << 6) |
                      static_cast<char32_t>(b2 & 0x3Fu);
        if (cp >= 0x800u && !(cp >= 0xD800u && cp <= 0xDFFFu)) {
          AppendCodePoint(&out, cp);
          i += 3;
          continue;
        }
      }
      out.push_back(0xFFFDu);
      ++i;
    } else if ((b0 & 0xF8u) == 0xF0u && i + 3 < n) {
      uint8_t b1 = static_cast<uint8_t>(utf8[i + 1]);
      uint8_t b2 = static_cast<uint8_t>(utf8[i + 2]);
      uint8_t b3 = static_cast<uint8_t>(utf8[i + 3]);
      if ((b1 & 0xC0u) == 0x80u && (b2 & 0xC0u) == 0x80u && (b3 & 0xC0u) == 0x80u) {
        char32_t cp = (static_cast<char32_t>(b0 & 0x07u) << 18) |
                      (static_cast<char32_t>(b1 & 0x3Fu) << 12) |
                      (static_cast<char32_t>(b2 & 0x3Fu) << 6) |
                      static_cast<char32_t>(b3 & 0x3Fu);
        if (cp >= 0x10000u && cp <= 0x10FFFFu) {
          AppendCodePoint(&out, cp);
          i += 4;
          continue;
        }
      }
      out.push_back(0xFFFDu);
      ++i;
    } else {
      out.push_back(0xFFFDu);
      ++i;
    }
  }
  return out;
}

std::string Utf16ToUtf8(std::u16string_view utf16) {
  std::string out;
  out.reserve(utf16.size());
  size_t i = 0;
  while (i < utf16.size()) {
    size_t consumed = 0;
    char32_t cp = DecodeCodePointAt(utf16, i, &consumed);
    i += consumed;
    if (consumed == 1 && (IsHighSurrogate(static_cast<char16_t>(cp)) ||
                          IsLowSurrogate(static_cast<char16_t>(cp)))) {
      cp = 0xFFFDu;
    }
    if (cp < 0x80u) {
      out.push_back(static_cast<char>(cp));
    } else if (cp < 0x800u) {
      out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
      out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else if (cp < 0x10000u) {
      out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
      out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
      out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else {
      out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
      out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
      out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
      out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    }
  }
  return out;
}

std::u16string_view TrimUtf16(std::u16string_view text) {
  size_t start = 0;
  while (start < text.size() && IsWhitespaceUnit(text[start])) {
    ++start;
  }
  size_t end = text.size();
  while (end > start && IsWhitespaceUnit(text[end - 1])) {
    --end;
  }
  return text.substr(start, end - start);
}

std::u16string UnescapeUnicode(std::u16string_view text) {
  std::u16string out;
  out.reserve(text.size());
  for (size_t i = 0; i < text.size(); ++i) {
    if (text[i] == u'\\' && i + 5 < text.size() && text[i + 1] == u'u') {
      int h0 = HexValue(text[i + 2]);
      int h1 = HexValue(text[i + 3]);
      int h2 = HexValue(text[i + 4]);
      int h3 = HexValue(text[i + 5]);
      if (h0 >= 0 && h1 >= 0 && h2 >= 0 && h3 >= 0) {
        char16_t code = static_cast<char16_t>((h0 << 12) | (h1 << 8) | (h2 << 4) | h3);
        out.push_back(code);
        i += 5;
        continue;
      }
    }
    out.push_back(text[i]);
  }
  return out;
}

std::vector<std::u16string> SegmentEmojis(std::u16string_view text) {
  std::vector<std::u16string> clusters;
  size_t pos = 0;
  const size_t n = text.size();

  while (pos < n) {
    while (pos < n && IsWhitespaceUnit(text[pos])) {
      ++pos;
    }
    size_t chunk_start = pos;
    while (pos < n && !IsWhitespaceUnit(text[pos])) {
      ++pos;
    }
    if (chunk_start == pos) break;

    // Decode code points in this whitespace-delimited chunk.
    std::vector<char32_t> cps;
    for (size_t k = chunk_start; k < pos;) {
      size_t consumed = 0;
      cps.push_back(DecodeCodePointAt(text, k, &consumed));
      k += consumed;
    }

    size_t i = 0;
    while (i < cps.size()) {
      std::u16string cluster;
      char32_t first_cp = cps[i++];
      AppendCodePoint(&cluster, first_cp);

      // Pair Regional Indicator symbols (flags like U+1F1EE U+1F1F3).
      if (IsRegionalIndicator(first_cp) && i < cps.size() && IsRegionalIndicator(cps[i])) {
        AppendCodePoint(&cluster, cps[i++]);
      }

      // Attach modifiers, variation selectors, keycaps, tag chars, and ZWJ chains.
      while (i < cps.size()) {
        char32_t cp = cps[i];
        if (IsEmojiModifier(cp)) {
          AppendCodePoint(&cluster, cp);
          ++i;
        } else if (cp == 0x200Du && i + 1 < cps.size()) {
          AppendCodePoint(&cluster, cps[i]);
          AppendCodePoint(&cluster, cps[i + 1]);
          i += 2;
        } else {
          break;
        }
      }
      clusters.push_back(std::move(cluster));
    }
  }
  return clusters;
}

size_t TrailingBackspaceUnits(std::u16string_view text) {
  if (text.empty()) return 0;

  size_t pos = text.size();
  size_t start = pos;
  char32_t cp = DecodeCodePointBefore(text, pos, &start);

  // Fast path: regular BMP non-modifier code unit (Malayalam, ASCII, punctuation)
  // that is NOT preceded by an emoji ZWJ chain.
  if (cp >= 0x0D00u && cp <= 0x0D7Fu) {
    return pos - start;  // Malayalam always backspaces 1 code unit.
  }
  if (!IsEmojiModifier(cp) && !IsRegionalIndicator(cp) && cp <= 0xFFFFu) {
    // Check if preceded by ZWJ (e.g. heart/gender sign inside ZWJ emoji).
    if (start > 0) {
      size_t prev_start = start;
      char32_t prev_cp = DecodeCodePointBefore(text, start, &prev_start);
      if (prev_cp != 0x200Du) {
        return pos - start;  // 1 code unit.
      }
    } else {
      return pos - start;
    }
  }

  // Walk backwards across emoji modifiers, ZWJ chains, and regional indicator pairs.
  size_t cur = pos;
  bool keep_walking = true;
  while (keep_walking && cur > 0) {
    keep_walking = false;
    // Consume trailing modifiers (VS16, skin tone, keycap, tag chars).
    while (cur > 0) {
      size_t prev_s = cur;
      char32_t c = DecodeCodePointBefore(text, cur, &prev_s);
      if (IsEmojiModifier(c)) {
        cur = prev_s;
      } else {
        break;
      }
    }
    if (cur == 0) break;

    // Consume the base code point of this emoji component.
    size_t base_s = cur;
    char32_t base_cp = DecodeCodePointBefore(text, cur, &base_s);
    cur = base_s;

    // If it's a Regional Indicator preceded by another Regional Indicator, consume pair.
    if (IsRegionalIndicator(base_cp) && cur > 0) {
      size_t ri_s = cur;
      char32_t ri_prev = DecodeCodePointBefore(text, cur, &ri_s);
      if (IsRegionalIndicator(ri_prev)) {
        cur = ri_s;
      }
    }

    // If immediately preceded by ZWJ (U+200D) and non-Malayalam emoji component,
    // keep walking across the ZWJ joiner. (Avoid swallowing Malayalam ZWJ chillus.)
    if (cur > 0 && !(base_cp >= 0x0D00u && base_cp <= 0x0D7Fu)) {
      size_t zwj_s = cur;
      char32_t zwj_cp = DecodeCodePointBefore(text, cur, &zwj_s);
      if (zwj_cp == 0x200Du && zwj_s > 0) {
        cur = zwj_s;
        keep_walking = true;
      }
    }
  }

  return text.size() - cur;
}

std::vector<std::vector<std::string>> ParseDelimited(std::string_view text, char delimiter) {
  std::vector<std::vector<std::string>> rows;
  if (text.empty()) return rows;

  // Strip optional UTF-8 BOM.
  if (text.size() >= 3 &&
      static_cast<uint8_t>(text[0]) == 0xEFu &&
      static_cast<uint8_t>(text[1]) == 0xBBu &&
      static_cast<uint8_t>(text[2]) == 0xBFu) {
    text.remove_prefix(3);
  }

  std::vector<std::string> row;
  std::string field;
  bool in_quotes = false;

  for (size_t i = 0; i < text.size(); ++i) {
    char ch = text[i];
    if (in_quotes) {
      if (ch == '"') {
        if (i + 1 < text.size() && text[i + 1] == '"') {
          field.push_back('"');
          ++i;
        } else {
          in_quotes = false;
        }
      } else {
        field.push_back(ch);
      }
    } else if (ch == '"' && field.empty()) {
      in_quotes = true;
    } else if (ch == delimiter) {
      row.push_back(std::move(field));
      field.clear();
    } else if (ch == '\r') {
      // Ignore CR in CRLF.
    } else if (ch == '\n') {
      row.push_back(std::move(field));
      field.clear();
      rows.push_back(std::move(row));
      row.clear();
    } else {
      field.push_back(ch);
    }
  }

  if (!field.empty() || !row.empty()) {
    row.push_back(std::move(field));
    rows.push_back(std::move(row));
  }
  return rows;
}

std::vector<std::vector<std::string>> ParseCsv(std::string_view text) {
  return ParseDelimited(text, ',');
}

std::vector<std::vector<std::string>> ParseTsv(std::string_view text) {
  return ParseDelimited(text, '\t');
}

}  // namespace varamozhi
