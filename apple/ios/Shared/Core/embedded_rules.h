#ifndef VARAMOZHI_CORE_EMBEDDED_RULES_H_
#define VARAMOZHI_CORE_EMBEDDED_RULES_H_

#include <memory>

#include "rule_compiler.h"

namespace varamozhi {

// Returns a cached immutable RuleSet compiled from the embedded official Mozhi 2
// snapshot (core/embedded_rules.inc). Boots 100% offline with zero disk I/O.
std::shared_ptr<const RuleSet> GetEmbeddedRuleSet();

}  // namespace varamozhi

#endif  // VARAMOZHI_CORE_EMBEDDED_RULES_H_
