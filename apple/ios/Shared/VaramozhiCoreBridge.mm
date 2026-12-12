#import "VaramozhiCoreBridge.h"

#include <algorithm>
#include <cstdio>
#include <memory>
#include <string>

#include "Core/embedded_rules.h"
#include "Core/mozhi_engine.h"

namespace {

std::u16string U16FromNSString(NSString *s) {
  if (!s || s.length == 0) return {};
  std::u16string out(s.length, u'\0');
  [s getCharacters:reinterpret_cast<unichar *>(&out[0]) range:NSMakeRange(0, s.length)];
  return out;
}

NSString *NSStringFromU16(const std::u16string &s) {
  if (s.empty()) return @"";
  return [NSString stringWithCharacters:reinterpret_cast<const unichar *>(s.data())
                                 length:s.size()];
}

bool IsBareMalayalamConsonant(char16_t c) {
  return c >= 0x0D15 && c <= 0x0D3A;
}

bool IsRepositionVowelStarter(char16_t c) {
  return c == u'i' || c == u'u' || c == u'e' || c == u'o' ||
         c == u'I' || c == u'U' || c == u'E' || c == u'O' ||
         c == u'A' || c == u'R';
}

}  // namespace

@implementation VaramozhiCoreEngine {
  std::shared_ptr<const varamozhi::RuleSet> _rules;
}

+ (VaramozhiCoreEngine *)shared {
  static VaramozhiCoreEngine *instance = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    instance = [[VaramozhiCoreEngine alloc] init];
  });
  return instance;
}

- (instancetype)init {
  self = [super init];
  if (self) {
    _rules = varamozhi::GetEmbeddedRuleSet();
  }
  return self;
}

- (NSString *)fingerprintHex {
  if (!_rules) return @"";
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%016llx",
                static_cast<unsigned long long>(_rules->fingerprint));
  return [NSString stringWithUTF8String:buf];
}

- (NSUInteger)ruleCount {
  return _rules ? static_cast<NSUInteger>(_rules->stats.sheet_rules) : 0;
}

- (NSString *)relatedKey {
  if (!_rules || _rules->v2.related_key == 0) return @"";
  unichar ch = static_cast<unichar>(_rules->v2.related_key);
  return [NSString stringWithCharacters:&ch length:1];
}

- (NSString *)transliterateWord:(NSString *)raw {
  if (!_rules || raw.length == 0) return @"";
  varamozhi::MozhiSession session(_rules);
  std::u16string input = U16FromNSString(raw);
  return NSStringFromU16(session.Transliterate(input));
}

- (NSString *)transliterateFromContext:(NSString *)contextPrefix raw:(NSString *)raw {
  if (contextPrefix.length == 0) {
    return [self transliterateWord:raw];
  }
  if (!_rules || raw.length == 0) {
    return contextPrefix;
  }
  std::u16string buf = U16FromNSString(contextPrefix);
  std::u16string raw_u16 = U16FromNSString(raw);
  if (!buf.empty() && !raw_u16.empty() &&
      IsBareMalayalamConsonant(buf.back()) &&
      IsRepositionVowelStarter(raw_u16.front())) {
    buf.push_back(0x0D4D);
  }
  varamozhi::MozhiSession session(_rules);
  for (char16_t ch : raw_u16) {
    varamozhi::EditOp op = session.Translate(ch, buf);
    const size_t trim = std::min(op.back, buf.size());
    buf.resize(buf.size() - trim);
    buf.append(op.insert);
  }
  return NSStringFromU16(buf);
}

- (NSArray<NSString *> *)relatedEmojisForOutput:(NSString *)output {
  if (!_rules || _rules->emoji_related_map.empty() || output.length == 0) {
    return @[];
  }
  std::u16string out = U16FromNSString(output);
  const size_t max_len = std::min(_rules->max_related_key_len, out.size());
  for (size_t len = max_len; len >= 1; --len) {
    std::u16string tail = out.substr(out.size() - len);
    auto it = _rules->emoji_related_map.find(tail);
    if (it != _rules->emoji_related_map.end()) {
      NSMutableArray<NSString *> *res =
          [NSMutableArray arrayWithCapacity:it->second.list.size()];
      for (const auto &item : it->second.list) {
        [res addObject:NSStringFromU16(item.emoji)];
      }
      return res;
    }
  }
  return @[];
}

@end
