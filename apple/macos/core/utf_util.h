#ifndef VARAMOZHI_CORE_UTF_UTIL_H_
#define VARAMOZHI_CORE_UTF_UTIL_H_

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace varamozhi {

// Converts UTF-8 to UTF-16, encoding supplementary code points as surrogate
// pairs and replacing malformed byte sequences with U+FFFD.
std::u16string Utf8ToUtf16(std::string_view utf8);

// Converts UTF-16 to UTF-8, decoding valid surrogate pairs and replacing lone
// surrogates with U+FFFD.
std::string Utf16ToUtf8(std::u16string_view utf16);

// Decodes one Unicode scalar value starting at utf16[idx]. Sets *units_consumed
// to 2 for a valid surrogate pair or 1 otherwise.
char32_t DecodeCodePointAt(std::u16string_view utf16, size_t idx, size_t* units_consumed);

// Appends a Unicode scalar value to a UTF-16 string (1 or 2 code units).
void AppendCodePoint(std::u16string* out, char32_t cp);

// Trims leading and trailing ASCII/Unicode whitespace from a UTF-16 view.
std::u16string_view TrimUtf16(std::u16string_view text);

// Decodes `\uXXXX` 4-hex-digit escape sequences into literal UTF-16 code units.
std::u16string UnescapeUnicode(std::u16string_view text);

// Segments a Related Emojis cell into individual emoji grapheme clusters
// (preserving regional indicator flag pairs, variation selectors U+FE0F/FE0E,
// keycap U+20E3, skin tones U+1F3FB..U+1F3FF, tag chars U+E0020..U+E007F, and
// ZWJ U+200D chains).
std::vector<std::u16string> SegmentEmojis(std::u16string_view text);

// Computes how many UTF-16 code units should be removed by a single Backspace
// at the end of `text`:
//   - Malayalam/BMP text (e.g., `കി`, `ക്`, ASCII): returns 1 code unit.
//   - Standalone supplementary code point (e.g., `𝕄`, `😊`): returns 2 units.
//   - Emoji cluster ending in variation selector, skin tone, keycap, tag, ZWJ
//     sequence, or regional indicator pair (e.g., `❤️`, `🖐️`, `🇮🇳`, `👨‍👩‍👧`):
//     returns the full trailing emoji cluster length.
size_t TrailingBackspaceUnits(std::u16string_view text);

// Parses RFC-4180 delimited UTF-8 text (handles UTF-8 BOM, CRLF, multiline
// quoted fields, and doubled `""` quotes inside quoted cells).
std::vector<std::vector<std::string>> ParseDelimited(std::string_view text, char delimiter);
std::vector<std::vector<std::string>> ParseCsv(std::string_view text);
std::vector<std::vector<std::string>> ParseTsv(std::string_view text);

// Hex helper: returns 0..15 for [0-9A-Fa-f], or -1 otherwise.
int HexValue(char16_t ch);

}  // namespace varamozhi

#endif  // VARAMOZHI_CORE_UTF_UTIL_H_
