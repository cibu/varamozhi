import Foundation

/// Whole-word probability scorer (in sixteenths of a nat, lower is better) conditioned on the
/// active input (glide stroke or tapped keys) and left context.
protocol GlideSlotWordScorer: AnyObject {
  /// Whole-word cost (`-log P(word | input, context) * 16`, lower is more probable).
  func scoreWordCost16(_ candidateWord: String, deleteLeft: Int, attach: Bool) -> Int

  /// Optional lexicon discovery of single-akshara replacements `a` for which `prefix + a + suffix`
  /// forms a real word in the vocabulary.
  func suggestSlotAksharas(
    prefix: String,
    suffix: String,
    currentSlot: String,
    deleteLeft: Int,
    attach: Bool,
    maxResults: Int
  ) -> [String]
}

extension GlideSlotWordScorer {
  func suggestSlotAksharas(
    prefix: String,
    suffix: String,
    currentSlot: String,
    deleteLeft: Int,
    attach: Bool,
    maxResults: Int
  ) -> [String] {
    return []
  }
}

/// Akshara-level confusion slot switcher ("equalizer") for ambiguous Malayalam outputs.
///
/// Models each slot column `k` as single-slot replacements `W(k <- a)` around the currently
/// selected word `W`, ranking candidate aksharas by whole-word probability given the active input
/// (glide stroke or tapped keys) and left context. Whenever the user selects a different akshara
/// in column `c`, column `c` stays stable under the user's thumb while every other column `j != c`
/// is recomputed and re-ranked around the newly assembled word.
///
/// All akshara slicing and combining-sign checks operate on UTF-16 code units (`[UInt16]`) for
/// exact parity with Android `GlideSlotTuner.java` (v1.65.13).
final class GlideSlotTuner {
  typealias WordScorer = GlideSlotWordScorer

  static let minSlots = 2
  static let maxSlots = 7
  /// Maximum akshara slots when expanding a prefix chip so the equalizer never scrolls horizontally.
  static let maxPrefixSlots = 6
  static let minExplicitSlots = 1
  static let maxExplicitSlots = 16
  static let maxOptionsPerSlot = 6
  /// Upper bound on option rows per akshara slot when filling tall equalizer pages.
  static let maxPageOptions = 10
  /// Sentinel akshara representing an omitted/empty equalizer slot (rendered blank).
  static let emptyAkshara = ""
  private static let minAlignedCandidates = 3

  private static let tierExactPool = 0
  private static let tierNearPool = 4
  private static let tierDirect = 6
  private static let tierLexicon = 8
  private static let tierCluster = 10
  private static let tierAlignedPool = 12
  private static let tierExtended = 14
  private static let tierSweep = 20
  private static let tierConfSweep = 22

  private struct PoolEntry {
    let text: String
    let slots: [String]
    let rank: Int
  }

  private struct ScoredOption {
    let akshara: String
    let score: Int
    let order: Int
  }

  let deleteLeft: Int
  let attach: Bool
  let anchorText: String
  let anchorKeys: String
  private(set) var options: [[String]]
  private(set) var selected: [Int]

  private let anchorSlots: [String]
  private let sourceCandidates: [GlideDecoder.Candidate]
  private let poolEntries: [PoolEntry]
  private let poolRankByText: [String: Int]
  private let optionLimit: Int
  private let prefixAligned: Bool
  private let defaultScorer: WordScorer?

  private init(
    deleteLeft: Int,
    attach: Bool,
    anchorText: String,
    anchorKeys: String,
    anchorSlots: [String],
    sourceCandidates: [GlideDecoder.Candidate],
    poolEntries: [PoolEntry],
    poolRankByText: [String: Int],
    optionLimit: Int,
    prefixAligned: Bool,
    defaultScorer: WordScorer?,
    options: [[String]],
    selected: [Int]
  ) {
    self.deleteLeft = deleteLeft
    self.attach = attach
    self.anchorText = anchorText
    self.anchorKeys = anchorKeys
    self.anchorSlots = anchorSlots
    self.sourceCandidates = sourceCandidates
    self.poolEntries = poolEntries
    self.poolRankByText = poolRankByText
    self.optionLimit = optionLimit
    self.prefixAligned = prefixAligned
    self.defaultScorer = defaultScorer
    self.options = options
    self.selected = selected
  }

  /// True when the assembled word can be previewed live in the input buffer via marked text
  /// (all equalizer modes: swaps, sandhi joins, and new-word continuations).
  var supportsLivePreview: Bool {
    return true
  }

  var slotCount: Int {
    return options.count
  }

  var maxOptions: Int {
    var m = 0
    for col in options {
      if col.count > m {
        m = col.count
      }
    }
    return m
  }

  /// Builds a slot tuner anchored on `explicitAnchor` (or the first Malayalam candidate when
  /// `nil`). When `explicitAnchor` is non-nil, relaxes the neighbor-count gate so deliberately
  /// picking any Malayalam word or prefix opens the equalizer.
  static func build(
    _ candidates: [GlideDecoder.Candidate],
    explicitAnchor: GlideDecoder.Candidate? = nil,
    targetOptions: Int = maxOptionsPerSlot,
    prefixAligned: Bool = false,
    scorer: WordScorer? = nil
  ) -> GlideSlotTuner? {
    let explicit = explicitAnchor != nil
    let limit = max(
      2, min(maxPageOptions, targetOptions > 0 ? targetOptions : maxOptionsPerSlot))
    if !explicit && candidates.count < minAlignedCandidates {
      return nil
    }
    var anchor: GlideDecoder.Candidate? = explicit ? explicitAnchor : nil
    if anchor == nil {
      for c in candidates {
        if isTunableMalayalam(c) {
          anchor = c
          break
        }
      }
    }
    guard let anchor, isTunableMalayalam(anchor) else {
      return nil
    }
    let anchorSlots = splitAksharas(anchor.text)
    let nSlots = anchorSlots.count
    let minAllowedSlots = explicit ? minExplicitSlots : minSlots
    let maxAllowedSlots = explicit ? maxExplicitSlots : maxSlots
    if nSlots < minAllowedSlots || nSlots > maxAllowedSlots {
      return nil
    }

    // Pre-split compatible Malayalam pool entries once so both initial scoring and subsequent
    // single-slot conditional updates avoid re-splitting pool strings.
    var poolEntries: [PoolEntry] = []
    poolEntries.reserveCapacity(candidates.count)
    var poolRankByText: [String: Int] = [:]
    poolRankByText.reserveCapacity(max(8, candidates.count * 2))
    let maxDiff = max(2, nSlots - 1)
    var aligned = 1
    var observedDiff = Array(repeating: false, count: nSlots)
    for (i, c) in candidates.enumerated() {
      if !isTunableMalayalam(c) || c.deleteLeft != anchor.deleteLeft {
        continue
      }
      if poolRankByText[c.text] == nil {
        poolRankByText[c.text] = i
        let slots = splitAksharas(c.text)
        poolEntries.append(PoolEntry(text: c.text, slots: slots, rank: i))
        if c.text != anchor.text && slots.count == nSlots {
          var diff = 0
          for k in 0..<nSlots {
            if slots[k] != anchorSlots[k] {
              diff += 1
            }
          }
          if diff > 0 && diff <= maxDiff {
            aligned += 1
            for k in 0..<nSlots {
              if slots[k] != anchorSlots[k] {
                observedDiff[k] = true
              }
            }
          }
        }
      }
    }
    if !explicit && aligned < minAlignedCandidates {
      return nil
    }
    var observedAmbiguous = 0
    for k in 0..<nSlots where observedDiff[k] {
      observedAmbiguous += 1
    }
    if !explicit && observedAmbiguous < 1 {
      return nil
    }

    var opts: [[String]] = []
    opts.reserveCapacity(nSlots)
    var totalAmbiguous = 0
    for k in 0..<nSlots {
      let col = buildSlotOptions(
        slotIdx: k,
        curSlots: anchorSlots,
        pinnedAkshara: anchorSlots[k],
        anchorSlots: anchorSlots,
        poolEntries: poolEntries,
        poolRankByText: poolRankByText,
        deleteLeft: anchor.deleteLeft,
        attach: anchor.attach,
        prefixAligned: prefixAligned,
        limit: limit,
        scorer: scorer
      )
      opts.append(col)
      if col.count >= 2 {
        totalAmbiguous += 1
      }
    }
    if totalAmbiguous < (explicit ? 1 : 2) {
      return nil
    }
    return GlideSlotTuner(
      deleteLeft: anchor.deleteLeft,
      attach: anchor.attach,
      anchorText: anchor.text,
      anchorKeys: anchor.keys,
      anchorSlots: anchorSlots,
      sourceCandidates: candidates,
      poolEntries: poolEntries,
      poolRankByText: poolRankByText,
      optionLimit: limit,
      prefixAligned: prefixAligned,
      defaultScorer: scorer,
      options: opts,
      selected: Array(repeating: 0, count: nSlots)
    )
  }

  /// Re-anchors this equalizer onto a different candidate `anchor`, preserving the current
  /// candidate pool, row budget, alignment mode, and whole-word scorer unless overridden.
  func reanchor(
    to anchor: GlideDecoder.Candidate,
    candidates: [GlideDecoder.Candidate]? = nil,
    targetOptions: Int? = nil,
    prefixAligned: Bool? = nil,
    scorer: WordScorer? = nil
  ) -> GlideSlotTuner? {
    return GlideSlotTuner.build(
      candidates ?? sourceCandidates,
      explicitAnchor: anchor,
      targetOptions: targetOptions ?? optionLimit,
      prefixAligned: prefixAligned ?? self.prefixAligned,
      scorer: scorer ?? defaultScorer
    )
  }

  /// Re-anchors this equalizer onto a folded prefix chip (`prefixText`, e.g. `"പറ.."`, `"+ണ ▸"`),
  /// selecting the best non-scrolling anchor via `pickPrefixAnchor` and enabling prefix alignment.
  func reanchorToPrefix(
    _ prefixText: String,
    members: [GlideDecoder.Candidate]? = nil,
    deleteLeft: Int? = nil,
    attach: Bool? = nil,
    targetOptions: Int? = nil,
    scorer: WordScorer? = nil
  ) -> GlideSlotTuner? {
    let pool = members ?? sourceCandidates
    guard
      let anchor = GlideSlotTuner.pickPrefixAnchor(
        prefixText,
        members: pool,
        defaultDeleteLeft: deleteLeft ?? self.deleteLeft,
        defaultAttach: attach ?? self.attach
      )
    else {
      return nil
    }
    return GlideSlotTuner.build(
      pool,
      explicitAnchor: anchor,
      targetOptions: targetOptions ?? optionLimit,
      prefixAligned: true,
      scorer: scorer ?? defaultScorer
    )
  }

  /// Builds a prefix-aligned equalizer directly for a folded prefix chip (`prefixText`).
  static func reanchorToPrefix(
    _ prefixText: String,
    members: [GlideDecoder.Candidate],
    defaultDeleteLeft: Int = 0,
    defaultAttach: Bool = false,
    targetOptions: Int = maxOptionsPerSlot,
    scorer: WordScorer? = nil
  ) -> GlideSlotTuner? {
    guard
      let anchor = pickPrefixAnchor(
        prefixText,
        members: members,
        defaultDeleteLeft: defaultDeleteLeft,
        defaultAttach: defaultAttach
      )
    else {
      return nil
    }
    return build(
      members,
      explicitAnchor: anchor,
      targetOptions: targetOptions,
      prefixAligned: true,
      scorer: scorer
    )
  }

  /// Builds ranked single-slot replacement options for slot `slotIdx` around `curSlots`,
  /// pinning `pinnedAkshara` at index 0 and ranking rows `1 ..< limit` by whole-word probability
  /// `P(W(slotIdx <- a) | input, context)`.
  private static func buildSlotOptions(
    slotIdx: Int,
    curSlots: [String],
    pinnedAkshara: String,
    anchorSlots: [String],
    poolEntries: [PoolEntry],
    poolRankByText: [String: Int],
    deleteLeft: Int,
    attach: Bool,
    prefixAligned: Bool,
    limit: Int,
    scorer: WordScorer?
  ) -> [String] {
    let nSlots = curSlots.count
    var proposals = OrderedMap<String, Int>()
    let currentWord = assembleSlots(curSlots, replaceIdx: -1, replacement: nil)
    let seedAkshara =
      !pinnedAkshara.isEmpty
      ? pinnedAkshara
      : (slotIdx < anchorSlots.count ? anchorSlots[slotIdx] : "")

    // 1. Decoded pool candidates, prioritized by single-slot proximity to the CURRENT word.
    let maxDiff = max(2, nSlots - 1)
    var topPoolPartner: String? = nil
    for pe in poolEntries {
      if pe.slots.count == nSlots {
        let ak = pe.slots[slotIdx]
        if ak == pinnedAkshara {
          continue
        }
        var otherDiff = 0
        for m in 0..<nSlots {
          if m != slotIdx && pe.slots[m] != curSlots[m] {
            otherDiff += 1
          }
        }
        if otherDiff == 0 {
          addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierExactPool)
          if topPoolPartner == nil {
            topPoolPartner = ak
          }
        } else if otherDiff == 1 {
          addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierNearPool)
          if topPoolPartner == nil {
            topPoolPartner = ak
          }
        } else if otherDiff + 1 <= maxDiff {
          addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierAlignedPool)
          if topPoolPartner == nil {
            topPoolPartner = ak
          }
        }
      } else if prefixAligned && slotIdx < pe.slots.count {
        let ak = pe.slots[slotIdx]
        if ak == pinnedAkshara {
          continue
        }
        var samePrefix = true
        for m in 0..<slotIdx {
          if pe.slots[m] != curSlots[m] {
            samePrefix = false
            break
          }
        }
        addProposal(
          &proposals,
          ak,
          pinnedAkshara: pinnedAkshara,
          tier: samePrefix ? tierNearPool : tierAlignedPool
        )
      }
    }

    // 2. Always keep the original anchor's akshara reachable if this slot moved away from it
    // (including when the slot is currently empty so the user can restore it in one tap).
    if slotIdx < anchorSlots.count && anchorSlots[slotIdx] != pinnedAkshara {
      addProposal(&proposals, anchorSlots[slotIdx], pinnedAkshara: pinnedAkshara, tier: tierDirect)
    }

    // 3. Direct linguistic partners of the current slot (or anchor slot when currently empty),
    // plus top pool partner / vocalic-r.
    if !seedAkshara.isEmpty {
      addDirectPartners(
        &proposals,
        seed: seedAkshara,
        curSlots: curSlots,
        slotIdx: slotIdx,
        pinnedAkshara: pinnedAkshara,
        tier: tierDirect
      )
    }
    if let topPoolPartner {
      addProposal(
        &proposals, toggleVowelLength(topPoolPartner), pinnedAkshara: pinnedAkshara, tier: tierDirect)
      addProposal(
        &proposals,
        toggleConfusableConsonant(topPoolPartner),
        pinnedAkshara: pinnedAkshara,
        tier: tierDirect
      )
      addProposal(
        &proposals, toggleVocalicR(topPoolPartner), pinnedAkshara: pinnedAkshara, tier: tierDirect)
    }
    if slotIdx < anchorSlots.count
      && anchorSlots[slotIdx] != seedAkshara
      && anchorSlots[slotIdx] != pinnedAkshara
    {
      addDirectPartners(
        &proposals,
        seed: anchorSlots[slotIdx],
        curSlots: curSlots,
        slotIdx: slotIdx,
        pinnedAkshara: pinnedAkshara,
        tier: tierCluster
      )
    }

    // 4. Lexicon single-slot real-word discovery conditioned on the CURRENT prefix and suffix.
    if let scorer {
      var pre = ""
      for m in 0..<slotIdx {
        pre += curSlots[m]
      }
      var suf = ""
      for m in (slotIdx + 1)..<nSlots {
        suf += curSlots[m]
      }
      let lexSlots = scorer.suggestSlotAksharas(
        prefix: pre,
        suffix: suf,
        currentSlot: seedAkshara,
        deleteLeft: deleteLeft,
        attach: attach,
        maxResults: 24
      )
      for ak in lexSlots {
        if !ak.isEmpty && ak != pinnedAkshara && containsMalayalam(ak) {
          addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierLexicon)
        }
      }
    }

    // 5. Geminate/cluster, extended phonetic, and full vowel/chillu neighborhood so every slot
    // stays rich up to full page height even when the candidate pool is sparse.
    var scratch: [String] = []
    scratch.reserveCapacity(24)
    if !seedAkshara.isEmpty {
      addClusterPartners(&scratch, seedAkshara, limit: 12)
      for ak in scratch {
        addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierCluster)
      }

      scratch.removeAll(keepingCapacity: true)
      addExtendedPartners(&scratch, seedAkshara, limit: 16)
      for ak in scratch {
        addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierExtended)
      }

      scratch.removeAll(keepingCapacity: true)
      fillLowerProbChoices(&scratch, seedAkshara, limit: 20)
      for ak in scratch {
        addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierSweep)
      }

      if let confBase = toggleConfusableConsonant(seedAkshara) {
        scratch.removeAll(keepingCapacity: true)
        fillLowerProbChoices(&scratch, confBase, limit: 16)
        for ak in scratch {
          addProposal(&proposals, ak, pinnedAkshara: pinnedAkshara, tier: tierConfSweep)
        }
      }
    }

    // 5b. Empty (omit-akshara) option whenever at least one other slot remains non-empty and the
    // shortened word stays valid (never empty, never starting with a lone combining sign).
    // Guaranteed visible on the effective rightmost non-empty column(s) so users can peel off
    // unwanted trailing syllables (and scored naturally on all columns by the whole-word scorer).
    var nonEmptyOthers = 0
    var lastNonEmptySlot = -1
    for m in 0..<nSlots {
      if !curSlots[m].isEmpty {
        lastNonEmptySlot = m
        if m != slotIdx {
          nonEmptyOthers += 1
        }
      }
    }
    var canBeEmpty = false
    var guaranteeEmpty = false
    if nSlots >= 2 && nonEmptyOthers >= 1 && pinnedAkshara != emptyAkshara {
      guaranteeEmpty = slotIdx >= max(1, lastNonEmptySlot - 1)
      let omitted = assembleSlots(curSlots, replaceIdx: slotIdx, replacement: emptyAkshara)
      let inPool = !omitted.isEmpty && poolRankByText[omitted] != nil
      if (guaranteeEmpty || inPool),
        !omitted.isEmpty,
        omitted != currentWord,
        let firstUnit = omitted.utf16.first,
        !isMalayalamCombining(firstUnit)
      {
        canBeEmpty = true
        // Only compete in whole-word scoring when the shortened word is already a decoded pool
        // candidate; otherwise pin the blank cell predictably at the bottom of rightmost slots
        // without burning extra OOV scorer calls on truncated fragments.
        if inPool {
          proposals[emptyAkshara] = tierNearPool
        }
      }
    }

    // 6. Score every proposed replacement by whole-word probability P(W(slotIdx <- a) | input).
    var scored: [ScoredOption] = []
    scored.reserveCapacity(proposals.count)
    var order = 0
    for entry in proposals.entries {
      let ak = entry.key
      let tier = entry.value
      let assembled = assembleSlots(curSlots, replaceIdx: slotIdx, replacement: ak)
      guard let firstUnit = assembled.utf16.first, !isMalayalamCombining(firstUnit) else {
        continue
      }
      if scorer != nil && assembled == currentWord {
        // Skip redundant no-op replacements (e.g. വാ before a lone ◌ൃ [U+0D43] producing identical വൃ).
        continue
      }
      let exactRank = poolRankByText[assembled]
      let score: Int
      if let scorer {
        let wordCost = scorer.scoreWordCost16(assembled, deleteLeft: deleteLeft, attach: attach)
        let poolBonus = exactRank != nil ? (-28 + min(20, exactRank! * 2)) : 0
        score = wordCost + poolBonus + tier
      } else if let rank = exactRank {
        score = -256 + min(120, rank * 4) + tier
      } else {
        score = tier * 16 + order
      }
      scored.append(ScoredOption(akshara: ak, score: score, order: order))
      order += 1
    }
    scored.sort { a, b in
      if a.score != b.score {
        return a.score < b.score
      }
      return a.order < b.order
    }

    let count = min(limit, 1 + scored.count)
    var out: [String] = []
    out.reserveCapacity(min(limit, count + 1))
    out.append(pinnedAkshara)
    var hasEmpty = pinnedAkshara == emptyAkshara
    if count > 1 {
      for i in 1..<count {
        let ak = scored[i - 1].akshara
        out.append(ak)
        if ak == emptyAkshara {
          hasEmpty = true
        }
      }
    }
    if canBeEmpty && guaranteeEmpty && !hasEmpty && limit >= 2 {
      if out.count < limit {
        out.append(emptyAkshara)
      } else {
        out[limit - 1] = emptyAkshara
      }
    }
    return out
  }

  private static func addDirectPartners(
    _ proposals: inout OrderedMap<String, Int>,
    seed: String,
    curSlots: [String],
    slotIdx: Int,
    pinnedAkshara: String,
    tier: Int
  ) {
    addProposal(&proposals, toggleVowelLength(seed), pinnedAkshara: pinnedAkshara, tier: tier)
    let conf = toggleConfusableConsonant(seed)
    addProposal(&proposals, conf, pinnedAkshara: pinnedAkshara, tier: tier)
    addProposal(&proposals, toggleVocalicR(seed), pinnedAkshara: pinnedAkshara, tier: tier)
    if let conf {
      addProposal(&proposals, toggleVowelLength(conf), pinnedAkshara: pinnedAkshara, tier: tier)
    }
    if slotIdx > 0
      && (seed == "\u{0D30}\u{0D41}" || seed == "\u{0D31}\u{0D41}")
      && canAttachVocalicR(previousNonEmptySlot(curSlots, slotIdx: slotIdx))
    {
      // Offer ◌ൃ [U+0D43] after a consonant so a split വ | രു can collapse back into വൃ.
      addProposal(&proposals, "\u{0D43}", pinnedAkshara: pinnedAkshara, tier: tier)
    } else if seed == "\u{0D43}" {
      addProposal(&proposals, "\u{0D30}\u{0D41}", pinnedAkshara: pinnedAkshara, tier: tier)
      addProposal(&proposals, "\u{0D31}\u{0D41}", pinnedAkshara: pinnedAkshara, tier: tier)
      addProposal(&proposals, "\u{0D30}\u{0D42}", pinnedAkshara: pinnedAkshara, tier: tier)
      addProposal(&proposals, "\u{0D31}\u{0D42}", pinnedAkshara: pinnedAkshara, tier: tier)
      addProposal(&proposals, "\u{0D30}", pinnedAkshara: pinnedAkshara, tier: tierExtended)
      addProposal(&proposals, "\u{0D31}", pinnedAkshara: pinnedAkshara, tier: tierExtended)
    }
  }

  private static func addProposal(
    _ proposals: inout OrderedMap<String, Int>,
    _ ak: String?,
    pinnedAkshara: String,
    tier: Int
  ) {
    guard let ak, !ak.isEmpty, ak != pinnedAkshara else {
      return
    }
    if let prev = proposals[ak] {
      if tier < prev {
        proposals[ak] = tier
      }
    } else {
      proposals[ak] = tier
    }
  }

  private static func previousNonEmptySlot(_ curSlots: [String], slotIdx: Int) -> String? {
    var m = slotIdx - 1
    while m >= 0 {
      if !curSlots[m].isEmpty {
        return curSlots[m]
      }
      m -= 1
    }
    return nil
  }

  private static func assembleSlots(
    _ curSlots: [String],
    replaceIdx: Int,
    replacement: String?
  ) -> String {
    var outUnits: [UInt16] = []
    outUnits.reserveCapacity(curSlots.count * 2)
    for i in 0..<curSlots.count {
      let part = (i == replaceIdx) ? (replacement ?? "") : curSlots[i]
      if part.isEmpty {
        continue
      }
      let partUnits = Array(part.utf16)
      if partUnits.count == 1 && partUnits[0] == 0x0D43 && outUnits.count >= 2 {
        let prev = outUnits[outUnits.count - 1]
        let before = outUnits[outUnits.count - 2]
        // Strip a conflicting trailing sign or virama on the preceding consonant so attaching
        // ◌ൃ [U+0D43] produces വൃ instead of a double vowel sign.
        if MalayalamText.isConsonant(before)
          && (prev == 0x0D4D || (prev >= 0x0D3E && prev <= 0x0D4C) || prev == 0x0D57)
        {
          outUnits.removeLast()
        }
      }
      outUnits.append(contentsOf: partUnits)
    }
    return String(decoding: outUnits, as: UTF16.self)
  }

  /// Picks the best equalizer starting anchor for a folded prefix chip (such as `പറ..`, `+ത്തി..`,
  /// `+ണ ▸`, or `പറയ ▸`). Short prefixes expand using the highest-ranked continuation member so
  /// the equalizer gets meaningful continuation slots, while staying within `maxPrefixSlots`
  /// aksharas to avoid horizontal scrolling.
  static func pickPrefixAnchor(
    _ prefixText: String?,
    members: [GlideDecoder.Candidate],
    defaultDeleteLeft: Int,
    defaultAttach: Bool
  ) -> GlideDecoder.Candidate? {
    var clean = cleanPrefixText(prefixText)
    let pfxSlots = clean.isEmpty ? [] : splitAksharas(clean)
    let pLen = pfxSlots.count
    let minTarget = pLen <= 1 ? 2 : (pLen == 2 ? 3 : min(maxPrefixSlots, pLen + 1))

    if !members.isEmpty {
      // Pass 1: highest-ranked continuation member with enough slots and zero horizontal scroll.
      for c in members {
        if !isTunableMalayalam(c) {
          continue
        }
        let n = splitAksharas(c.text).count
        if n >= minTarget && n <= maxPrefixSlots {
          return c
        }
      }
      // Pass 2: any multi-akshara member fitting cleanly without horizontal scroll.
      for c in members {
        if !isTunableMalayalam(c) {
          continue
        }
        let n = splitAksharas(c.text).count
        if n >= 2 && n <= maxPrefixSlots {
          return c
        }
      }
      // Pass 3: if all members are longer than maxPrefixSlots, use the prefix itself when it fits
      // comfortably, otherwise cap the top member cleanly to maxPrefixSlots aksharas.
      if pLen >= 2 && pLen <= maxPrefixSlots && containsMalayalam(clean) {
        return GlideDecoder.Candidate(
          text: clean, deleteLeft: defaultDeleteLeft, attach: defaultAttach, keys: "")
      }
      for c in members {
        if !isTunableMalayalam(c) {
          continue
        }
        let s = splitAksharas(c.text)
        if s.count > maxPrefixSlots {
          let capped = s[0..<maxPrefixSlots].joined()
          return GlideDecoder.Candidate(
            text: capped, deleteLeft: c.deleteLeft, attach: c.attach, keys: c.keys)
        }
        return c
      }
    }
    if pLen > 0 && containsMalayalam(clean) {
      if pLen > maxPrefixSlots {
        clean = pfxSlots[0..<maxPrefixSlots].joined()
      }
      return GlideDecoder.Candidate(
        text: clean, deleteLeft: defaultDeleteLeft, attach: defaultAttach, keys: "")
    }
    return nil
  }

  private static func cleanPrefixText(_ s: String?) -> String {
    guard let s else { return "" }
    var units = utf16Trim(Array(s.utf16))
    if units.first == 0x002B { // '+'
      units.removeFirst()
    }
    let dotDot: [UInt16] = [0x002E, 0x002E]
    if utf16EndsWith(units, dotDot) {
      units.removeLast(2)
    } else if units.last == 0x25B8 {
      units.removeLast()
    }
    units = utf16Trim(units)
    return String(decoding: units, as: UTF16.self)
  }

  /// Filters candidate anchors to at most `maxSlots` aksharas so anchor switching never scrolls
  /// horizontally.
  static func filterMaxSlots(
    _ candidates: [GlideDecoder.Candidate],
    maxSlots: Int
  ) -> [GlideDecoder.Candidate] {
    if candidates.isEmpty {
      return []
    }
    var out: [GlideDecoder.Candidate] = []
    out.reserveCapacity(candidates.count)
    for c in candidates {
      if isTunableMalayalam(c) && splitAksharas(c.text).count <= maxSlots {
        out.append(c)
      }
    }
    return out
  }

  /// True when `cand` can already be assembled directly by this equalizer (matching delete/attach
  /// mode and every akshara position, including consonant + combining `◌ൃ [U+0D43]` merges).
  func canAssemble(_ cand: GlideDecoder.Candidate?) -> Bool {
    guard let cand,
      !cand.text.isEmpty,
      cand.deleteLeft == deleteLeft,
      cand.attach == attach
    else {
      return false
    }
    return canAssembleText(cand.text)
  }

  /// True when `text` can be produced by picking one option from each slot of this equalizer
  /// (supporting empty/omitted slots and consonant + combining `◌ൃ [U+0D43]` merges).
  func canAssembleText(_ text: String?) -> Bool {
    guard let text, !text.isEmpty else {
      return false
    }
    let target = GlideSlotTuner.splitAksharas(text)
    let n = options.count
    let m = target.count
    if m == 0 || m > n {
      return false
    }
    var dp = Array(repeating: Array(repeating: false, count: m + 1), count: n + 1)
    dp[0][0] = true
    for k in 0..<n {
      let hasEmpty = GlideSlotTuner.slotContains(options[k], GlideSlotTuner.emptyAkshara)
      let nextHasVr =
        k + 1 < n && GlideSlotTuner.slotContains(options[k + 1], "\u{0D43}")
      for t in 0...m {
        if !dp[k][t] {
          continue
        }
        if hasEmpty {
          dp[k + 1][t] = true
        }
        if t < m && GlideSlotTuner.slotContains(options[k], target[t]) {
          dp[k + 1][t + 1] = true
        }
        if nextHasVr && t < m {
          let mergedUnits = Array(target[t].utf16)
          if mergedUnits.count >= 2 && mergedUnits[mergedUnits.count - 1] == 0x0D43 {
            let baseUnits = Array(mergedUnits[0..<(mergedUnits.count - 1)])
            if GlideSlotTuner.slotHasVocalicRBase(options[k], baseUnits: baseUnits) {
              dp[k + 2][t + 1] = true
            }
          }
        }
      }
    }
    return dp[n][m]
  }

  private static func slotContains(_ slotOpts: [String], _ ak: String) -> Bool {
    for opt in slotOpts {
      if opt == ak {
        return true
      }
    }
    return false
  }

  private static func slotHasVocalicRBase(_ slotOpts: [String], baseUnits: [UInt16]) -> Bool {
    for opt in slotOpts {
      let optUnits = Array(opt.utf16)
      if optUnits == baseUnits {
        return true
      }
      if optUnits.count == baseUnits.count + 1 && utf16StartsWith(optUnits, baseUnits) {
        let last = optUnits[optUnits.count - 1]
        if last == 0x0D4D || (last >= 0x0D3E && last <= 0x0D4C) || last == 0x0D57 {
          return true
        }
      }
    }
    return false
  }

  /// Picks up to `maxAnchors` alternative starting-point Malayalam candidates for the equalizer's
  /// second row using greedy reachability set-cover: omits the currently selected candidate, omits
  /// any candidate already reachable by `currentTuner`, and omits any candidate already reachable
  /// by the equalizer of an earlier anchor in the returned list.
  static func uncoveredAnchors(
    _ candidates: [GlideDecoder.Candidate],
    currentTuner: GlideSlotTuner?,
    maxAnchors: Int
  ) -> [GlideDecoder.Candidate] {
    let rows =
      currentTuner != nil
      ? max(maxOptionsPerSlot, currentTuner!.maxOptions)
      : maxOptionsPerSlot
    let scorer = currentTuner?.defaultScorer
    return uncoveredAnchors(
      candidates,
      currentTuner: currentTuner,
      maxAnchors: maxAnchors,
      maxSlots: maxExplicitSlots,
      targetOptions: rows,
      prefixAligned: false,
      scorer: scorer
    )
  }

  static func uncoveredAnchors(
    _ candidates: [GlideDecoder.Candidate],
    currentTuner: GlideSlotTuner?,
    maxAnchors: Int,
    maxSlots: Int,
    targetOptions: Int,
    prefixAligned: Bool
  ) -> [GlideDecoder.Candidate] {
    let scorer = currentTuner?.defaultScorer
    return uncoveredAnchors(
      candidates,
      currentTuner: currentTuner,
      maxAnchors: maxAnchors,
      maxSlots: maxSlots,
      targetOptions: targetOptions,
      prefixAligned: prefixAligned,
      scorer: scorer
    )
  }

  static func uncoveredAnchors(
    _ candidates: [GlideDecoder.Candidate],
    currentTuner: GlideSlotTuner?,
    maxAnchors: Int,
    maxSlots: Int,
    targetOptions: Int,
    prefixAligned: Bool,
    scorer: WordScorer?
  ) -> [GlideDecoder.Candidate] {
    var out: [GlideDecoder.Candidate] = []
    if candidates.isEmpty || maxAnchors <= 0 {
      return out
    }
    out.reserveCapacity(max(1, maxAnchors))
    let capSlots = max(minExplicitSlots, min(maxExplicitSlots, maxSlots))
    var covered: [GlideSlotTuner] = []
    covered.reserveCapacity(maxAnchors + 1)
    if let currentTuner {
      covered.append(currentTuner)
    }
    for c in candidates {
      if out.count >= maxAnchors {
        break
      }
      if !isTunableMalayalam(c) || containsAnchorText(out, text: c.text) {
        continue
      }
      if let currentTuner, c.text == currentTuner.anchorText {
        continue
      }
      let s = splitAksharas(c.text)
      if s.count < minExplicitSlots || s.count > capSlots {
        continue
      }
      var alreadyReachable = false
      for tuner in covered {
        if tuner.canAssemble(c) {
          alreadyReachable = true
          break
        }
      }
      if alreadyReachable {
        continue
      }
      if let candTuner = build(
        candidates,
        explicitAnchor: c,
        targetOptions: targetOptions,
        prefixAligned: prefixAligned,
        scorer: scorer
      ) {
        out.append(c)
        covered.append(candTuner)
      }
    }
    return out
  }

  private static func containsAnchorText(_ list: [GlideDecoder.Candidate], text: String) -> Bool {
    for c in list {
      if c.text == text {
        return true
      }
    }
    return false
  }

  private static func isTunableMalayalam(_ c: GlideDecoder.Candidate) -> Bool {
    if c.text.isEmpty {
      return false
    }
    let units = Array(c.text.utf16)
    return !isLatin(units) && containsMalayalam(units)
  }

  func select(slot: Int, option: Int) {
    if slot < 0 || slot >= options.count || option < 0 || option >= options[slot].count {
      return
    }
    let next = GlideSlotTuner.assembleSlots(
      currentSlots(), replaceIdx: slot, replacement: options[slot][option])
    guard let firstUnit = next.utf16.first, !GlideSlotTuner.isMalayalamCombining(firstUnit) else {
      return
    }
    selected[slot] = option
  }

  /// Selects `option` in column `slot` while keeping column `slot` untouched, and recomputes every
  /// other column `j != slot` around the newly assembled word `W` using the whole-word conditional
  /// scorer. Returns `true` when the selected option actually changed.
  @discardableResult
  func selectAndUpdate(slot: Int, option: Int, overrideScorer: WordScorer? = nil) -> Bool {
    if slot < 0 || slot >= options.count || option < 0 || option >= options[slot].count {
      return false
    }
    if selected[slot] == option {
      return false
    }
    let next = GlideSlotTuner.assembleSlots(
      currentSlots(), replaceIdx: slot, replacement: options[slot][option])
    guard let firstUnit = next.utf16.first, !GlideSlotTuner.isMalayalamCombining(firstUnit) else {
      return false
    }
    selected[slot] = option
    let activeScorer = overrideScorer ?? defaultScorer
    let curSlots = currentSlots()
    for j in 0..<options.count {
      if j == slot {
        continue
      }
      options[j] = GlideSlotTuner.buildSlotOptions(
        slotIdx: j,
        curSlots: curSlots,
        pinnedAkshara: curSlots[j],
        anchorSlots: anchorSlots,
        poolEntries: poolEntries,
        poolRankByText: poolRankByText,
        deleteLeft: deleteLeft,
        attach: attach,
        prefixAligned: prefixAligned,
        limit: optionLimit,
        scorer: activeScorer
      )
      selected[j] = 0
    }
    return true
  }

  private func currentSlots() -> [String] {
    var cur: [String] = []
    cur.reserveCapacity(options.count)
    for i in 0..<options.count {
      cur.append(options[i][selected[i]])
    }
    return cur
  }

  func assembledText() -> String {
    return GlideSlotTuner.assembleSlots(currentSlots(), replaceIdx: -1, replacement: nil)
  }

  /// Tile label for an option: blank (`""`) for an empty/omitted slot, dotted circle before a lone
  /// combining `◌ൃ [U+0D43]`, or the akshara verbatim.
  static func displayOption(_ opt: String?) -> String {
    guard let opt, !opt.isEmpty else {
      return ""
    }
    let units = Array(opt.utf16)
    if units.count == 1 && units[0] == 0x0D43 {
      return "\u{25CC}" + opt
    }
    return opt
  }

  private static func canAttachVocalicR(_ prev: String?) -> Bool {
    guard let prev, let last = prev.utf16.last else {
      return false
    }
    return MalayalamText.isConsonant(last) || last == 0x0D4D
  }

  /// Toggles vocalic-r sign `◌ൃ [U+0D43]` and consonant-plus-ra-u `◌്രു [U+0D4D U+0D30 U+0D41]`.
  static func toggleVocalicR(_ ak: String?) -> String? {
    guard let ak, !ak.isEmpty else {
      return nil
    }
    let units = Array(ak.utf16)
    let len = units.count
    if len >= 2 && units[len - 1] == 0x0D43 {
      return utf16String(units, 0, len - 1) + "\u{0D4D}\u{0D30}\u{0D41}" // ഹൃ -> ഹ്രു
    }
    let raU: [UInt16] = [0x0D4D, 0x0D30, 0x0D41]
    if len >= 4 && utf16EndsWith(units, raU) {
      return utf16String(units, 0, len - 3) + "\u{0D43}" // ഹ്രു -> ഹൃ
    }
    return nil
  }

  func assembledCandidate() -> GlideDecoder.Candidate {
    return GlideDecoder.Candidate(
      text: assembledText(), deleteLeft: deleteLeft, attach: attach, keys: anchorKeys)
  }

  static func splitAksharas(_ text: String) -> [String] {
    let units = Array(text.utf16)
    var out: [String] = []
    out.reserveCapacity(units.count)
    var i = 0
    while i < units.count {
      let step = max(1, MalayalamText.nextAksharaStep(units, start: i))
      out.append(utf16String(units, i, min(units.count, i + step)))
      i += step
    }
    return out
  }

  private static func addUnique(_ list: inout [String], _ value: String?, limit: Int) {
    guard let value, !value.isEmpty, list.count < limit else {
      return
    }
    if !list.contains(value) {
      list.append(value)
    }
  }

  private static func containsMalayalam(_ s: String) -> Bool {
    return containsMalayalam(Array(s.utf16))
  }

  private static func containsMalayalam(_ units: [UInt16]) -> Bool {
    for c in units {
      if MalayalamText.isMalayalamBlock(c) {
        return true
      }
    }
    return false
  }

  /// Toggles short/long vowel length on a single akshara (for example `റ` <-> `റാ`).
  static func toggleVowelLength(_ ak: String) -> String? {
    let units = Array(ak.utf16)
    let len = units.count
    if len == 0 {
      return nil
    }
    let last = units[len - 1]
    if len == 1 {
      switch last {
      case 0x0D05: return "\u{0D06}" // അ -> ആ
      case 0x0D06: return "\u{0D05}" // ആ -> അ
      case 0x0D07: return "\u{0D08}" // ഇ -> ഈ
      case 0x0D08: return "\u{0D07}" // ഈ -> ഇ
      case 0x0D09: return "\u{0D0A}" // ഉ -> ഊ
      case 0x0D0A: return "\u{0D09}" // ഊ -> ഉ
      case 0x0D0E: return "\u{0D0F}" // എ -> ഏ
      case 0x0D0F: return "\u{0D0E}" // ഏ -> എ
      case 0x0D12: return "\u{0D13}" // ഒ -> ഓ
      case 0x0D13: return "\u{0D12}" // ഓ -> ഒ
      default: break
      }
    }
    if MalayalamText.isConsonant(last) {
      return ak + "\u{0D3E}" // inherent a -> ◌ാ [U+0D3E]
    }
    let base = utf16String(units, 0, len - 1)
    switch last {
    case 0x0D3E: return base // ◌ാ [U+0D3E] -> inherent a
    case 0x0D3F: return base + "\u{0D40}" // ◌ി [U+0D3F] -> ◌ീ [U+0D40]
    case 0x0D40: return base + "\u{0D3F}" // ◌ീ [U+0D40] -> ◌ി [U+0D3F]
    case 0x0D41: return base + "\u{0D42}" // ◌ു [U+0D41] -> ◌ൂ [U+0D42]
    case 0x0D42: return base + "\u{0D41}" // ◌ൂ [U+0D42] -> ◌ു [U+0D41]
    case 0x0D46: return base + "\u{0D47}" // ◌െ [U+0D46] -> ◌േ [U+0D47]
    case 0x0D47: return base + "\u{0D46}" // ◌േ [U+0D47] -> ◌െ [U+0D46]
    case 0x0D4A: return base + "\u{0D4B}" // ◌ൊ [U+0D4A] -> ◌ോ [U+0D4B]
    case 0x0D4B: return base + "\u{0D4A}" // ◌ോ [U+0D4B] -> ◌ൊ [U+0D4A]
    default: return nil
    }
  }

  /// Swaps a single consonant/chillu with its direct Mozhi glide partner (`ര <-> റ`, `ന <-> ണ`,
  /// `ല <-> ള`, `ൻ <-> ൺ`, `ൽ <-> ൾ`).
  static func toggleConfusableConsonant(_ ak: String) -> String? {
    let units = Array(ak.utf16)
    if units.isEmpty {
      return nil
    }
    if units.count == 2 && units[0] == 0x0D32 && units[1] == 0x0D4D {
      return "\u{0D7D}" // ല് -> ൽ
    }
    // Keep conjuncts intact (only swap plain onset + optional vowel sign or lone chillu).
    if units.count >= 2 && units[1] == 0x0D4D {
      return nil
    }
    let c0 = units[0]
    let rest = utf16String(units, 1, units.count)
    switch c0 {
    case 0x0D30: return "\u{0D31}" + rest // ര -> റ
    case 0x0D31: return "\u{0D30}" + rest // റ -> ര
    case 0x0D28: return "\u{0D23}" + rest // ന -> ണ
    case 0x0D23: return "\u{0D28}" + rest // ണ -> ന
    case 0x0D32: return "\u{0D33}" + rest // ല -> ള
    case 0x0D33: return "\u{0D32}" + rest // ള -> ല
    case 0x0D7B: return "\u{0D7A}" + rest // ൻ -> ൺ
    case 0x0D7A: return "\u{0D7B}" + rest // ൺ -> ൻ
    case 0x0D7D: return "\u{0D7E}" + rest // ൽ -> ൾ
    case 0x0D7E: return "\u{0D7D}" + rest // ൾ -> ൽ
    default: return nil
    }
  }

  /// Adds secondary Malayalam akshara partners (anusvara/visarga stems, virama opening, vocalic-r,
  /// diphthongs, chillu opening, and close Mozhi glide consonants) so every slot starts with
  /// high-value orthographic swaps before falling back to lower-probability vowel forms.
  private static func addExtendedPartners(_ out: inout [String], _ ak: String, limit: Int) {
    if ak.isEmpty || out.count >= limit {
      return
    }
    let units = Array(ak.utf16)
    let len = units.count
    let last = units[len - 1]
    if (last == 0x0D02 || last == 0x0D03) && len >= 2 {
      let stem = utf16String(units, 0, len - 1)
      let lastStr = utf16Char(last)
      if let v = toggleVowelLength(stem) {
        addUnique(&out, v + lastStr, limit: limit)
      }
      if let c = toggleConfusableConsonant(stem) {
        addUnique(&out, c + lastStr, limit: limit)
      }
      if let vr = toggleVocalicR(stem) {
        addUnique(&out, vr + lastStr, limit: limit)
      }
      addSecondaryConsonantsWithTail(&out, stem: stem, extraTail: lastStr, limit: limit)
      addUnique(&out, stem, limit: limit)
      return
    }
    if last == 0x0D4D && len >= 2 {
      let base = utf16String(units, 0, len - 1)
      addUnique(&out, base, limit: limit) // ക് -> ക
      addUnique(&out, base + "\u{0D41}", limit: limit) // ക് -> കു
      addSecondaryConsonants(&out, onset: base, rest: "\u{0D4D}", limit: limit)
      return
    }
    if last == 0x0D48 && len >= 2 {
      let base = utf16String(units, 0, len - 1)
      addUnique(&out, base + "\u{0D46}", limit: limit) // ◌ൈ [U+0D48] -> ◌െ [U+0D46]
      addUnique(&out, base + "\u{0D47}", limit: limit) // ◌ൈ [U+0D48] -> ◌േ [U+0D47]
    } else if (last == 0x0D57 || last == 0x0D4C) && len >= 2 {
      let base = utf16String(units, 0, len - 1)
      addUnique(&out, base + "\u{0D4A}", limit: limit) // ◌ൗ [U+0D57] -> ◌ൊ [U+0D4A]
      addUnique(&out, base + "\u{0D4B}", limit: limit) // ◌ൗ [U+0D57] -> ◌ോ [U+0D4B]
    } else if len == 1 {
      switch last {
      case 0x0D10: // ഐ
        addUnique(&out, "\u{0D0E}", limit: limit)
        addUnique(&out, "\u{0D0F}", limit: limit)
        return
      case 0x0D14: // ഔ
        addUnique(&out, "\u{0D12}", limit: limit)
        addUnique(&out, "\u{0D13}", limit: limit)
        return
      case 0x0D0B: // ഋ
        addUnique(&out, "\u{0D30}\u{0D41}", limit: limit)
        addUnique(&out, "\u{0D31}\u{0D41}", limit: limit)
        return
      case 0x0D7B:
        addUnique(&out, "\u{0D28}", limit: limit) // ൻ -> ന
        return
      case 0x0D7A:
        addUnique(&out, "\u{0D23}", limit: limit) // ൺ -> ണ
        return
      case 0x0D7C:
        addUnique(&out, "\u{0D30}", limit: limit) // ർ -> ര
        addUnique(&out, "\u{0D31}", limit: limit) // ർ -> റ
        return
      case 0x0D7D:
        addUnique(&out, "\u{0D32}", limit: limit) // ൽ -> ല
        return
      case 0x0D7E:
        addUnique(&out, "\u{0D33}", limit: limit) // ൾ -> ള
        return
      case 0x0D7F:
        addUnique(&out, "\u{0D15}\u{0D4D}", limit: limit) // ൿ -> ക്
        return
      default:
        break
      }
    }
    if MalayalamText.isConsonant(last) {
      addUnique(&out, ak + "\u{0D4D}", limit: limit) // ക -> ക്
    }
    let c0 = units[0]
    let rest = utf16String(units, 1, len)
    if len == 1 || units[1] != 0x0D4D {
      addSecondaryConsonants(&out, onset: utf16Char(c0), rest: rest, limit: limit)
    }
  }

  private static func addSecondaryConsonantsWithTail(
    _ out: inout [String],
    stem: String,
    extraTail: String,
    limit: Int
  ) {
    let units = Array(stem.utf16)
    if units.isEmpty {
      return
    }
    let c0 = units[0]
    let rest = utf16String(units, 1, units.count)
    if units.count == 1 || units[1] != 0x0D4D {
      addSecondaryConsonants(&out, onset: utf16Char(c0), rest: rest + extraTail, limit: limit)
    }
  }

  /// Adds single <-> geminate and common nasal-stop cluster swaps while preserving the vowel sign
  /// (for example `ട <-> ട്ട`, `ത്തി <-> തി`, `ഞ്ഞു <-> ഞു`, `ണ്ട <-> ന്ത <-> ൻ്റ`, `ങ്ങ <-> ങ്ക <-> ക്ക`).
  private static func addClusterPartners(_ out: inout [String], _ ak: String, limit: Int) {
    if ak.isEmpty || out.count >= limit {
      return
    }
    var extra = ""
    var core = ak
    let units = Array(ak.utf16)
    let last = units[units.count - 1]
    if (last == 0x0D02 || last == 0x0D03) && units.count >= 2 {
      extra = utf16Char(last)
      core = utf16String(units, 0, units.count - 1)
    }
    guard let parts = splitOnsetAndSign(core) else {
      return
    }
    let onset = parts.onset
    let onsetUnits = Array(onset.utf16)
    let sign = parts.sign + extra
    if onsetUnits.count == 1 {
      let c = onsetUnits[0]
      if isGeminableConsonant(c) {
        let ch = utf16Char(c)
        addUnique(&out, ch + "\u{0D4D}" + ch + sign, limit: limit)
      }
    } else if onsetUnits.count == 3 && onsetUnits[1] == 0x0D4D {
      let a = onsetUnits[0]
      let b = onsetUnits[2]
      if a == b {
        addUnique(&out, utf16Char(a) + sign, limit: limit) // ത്തി -> തി, ഞ്ഞു -> ഞു, റ്റ -> റ
      }
      if onset == "\u{0D23}\u{0D4D}\u{0D1F}" { // ണ്ട -> ന്ത, ൻ്റ, ട്ട
        addUnique(&out, "\u{0D28}\u{0D4D}\u{0D24}" + sign, limit: limit)
        addUnique(&out, "\u{0D7B}\u{0D4D}\u{0D31}" + sign, limit: limit)
        addUnique(&out, "\u{0D1F}\u{0D4D}\u{0D1F}" + sign, limit: limit)
      } else if onset == "\u{0D28}\u{0D4D}\u{0D24}" { // ന്ത -> ണ്ട, ൻ്റ, ത്ത
        addUnique(&out, "\u{0D23}\u{0D4D}\u{0D1F}" + sign, limit: limit)
        addUnique(&out, "\u{0D7B}\u{0D4D}\u{0D31}" + sign, limit: limit)
        addUnique(&out, "\u{0D24}\u{0D4D}\u{0D24}" + sign, limit: limit)
      } else if onset == "\u{0D7B}\u{0D4D}\u{0D31}" { // ൻ്റ -> ന്ത, ണ്ട, റ്റ
        addUnique(&out, "\u{0D28}\u{0D4D}\u{0D24}" + sign, limit: limit)
        addUnique(&out, "\u{0D23}\u{0D4D}\u{0D1F}" + sign, limit: limit)
        addUnique(&out, "\u{0D31}\u{0D4D}\u{0D31}" + sign, limit: limit)
      } else if onset == "\u{0D2E}\u{0D4D}\u{0D2A}" { // മ്പ -> പ്പ, ബ
        addUnique(&out, "\u{0D2A}\u{0D4D}\u{0D2A}" + sign, limit: limit)
        addUnique(&out, "\u{0D2C}" + sign, limit: limit)
      } else if onset == "\u{0D19}\u{0D4D}\u{0D19}" { // ങ്ങ -> ങ്ക, ക്ക
        addUnique(&out, "\u{0D19}\u{0D4D}\u{0D15}" + sign, limit: limit)
        addUnique(&out, "\u{0D15}\u{0D4D}\u{0D15}" + sign, limit: limit)
      } else if onset == "\u{0D19}\u{0D4D}\u{0D15}" { // ങ്ക -> ങ്ങ, ക്ക
        addUnique(&out, "\u{0D19}\u{0D4D}\u{0D19}" + sign, limit: limit)
        addUnique(&out, "\u{0D15}\u{0D4D}\u{0D15}" + sign, limit: limit)
      } else if onset == "\u{0D1E}\u{0D4D}\u{0D1A}" { // ഞ്ച -> ഞ്ഞ, ച്ച
        addUnique(&out, "\u{0D1E}\u{0D4D}\u{0D1E}" + sign, limit: limit)
        addUnique(&out, "\u{0D1A}\u{0D4D}\u{0D1A}" + sign, limit: limit)
      } else if onset == "\u{0D1E}\u{0D4D}\u{0D1E}" { // ഞ്ഞ -> ഞ്ച
        addUnique(&out, "\u{0D1E}\u{0D4D}\u{0D1A}" + sign, limit: limit)
      }
    }
  }

  private static func isGeminableConsonant(_ c: UInt16) -> Bool {
    switch c {
    case 0x0D15, // ക
      0x0D1A, // ച
      0x0D1F, // ട
      0x0D23, // ണ
      0x0D24, // ത
      0x0D28, // ന
      0x0D2A, // പ
      0x0D2E, // മ
      0x0D2F, // യ
      0x0D31, // റ -> റ്റ
      0x0D32, // ല
      0x0D33, // ള
      0x0D35, // വ
      0x0D38, // സ
      0x0D1E: // ഞ
      return true
    default:
      return false
    }
  }

  private static let independentVowels: [String] = [
    "\u{0D05}", "\u{0D06}", "\u{0D07}", "\u{0D08}", "\u{0D09}", "\u{0D0A}",
    "\u{0D0E}", "\u{0D0F}", "\u{0D12}", "\u{0D13}", "\u{0D10}", "\u{0D14}", "\u{0D0B}",
  ]

  private static let chilluFallbacks: [String] = [
    "\u{0D7B}", "\u{0D7A}", "\u{0D7D}", "\u{0D7E}", "\u{0D7C}",
    "\u{0D28}", "\u{0D23}", "\u{0D32}", "\u{0D33}", "\u{0D30}", "\u{0D7F}",
  ]

  private static let vowelSweepA: [String] = [
    "", "\u{0D3E}", "\u{0D3F}", "\u{0D41}", "\u{0D46}", "\u{0D4A}", "\u{0D4D}", "\u{0D02}",
    "\u{0D40}", "\u{0D42}", "\u{0D47}", "\u{0D4B}", "\u{0D48}", "\u{0D57}", "\u{0D43}",
  ]
  private static let vowelSweepI: [String] = [
    "\u{0D3F}", "\u{0D40}", "\u{0D46}", "\u{0D47}", "", "\u{0D3E}", "\u{0D41}", "\u{0D4D}",
    "\u{0D4A}", "\u{0D4B}", "\u{0D42}", "\u{0D02}",
  ]
  private static let vowelSweepU: [String] = [
    "\u{0D41}", "\u{0D42}", "", "\u{0D4A}", "\u{0D4B}", "\u{0D4D}", "\u{0D3F}", "\u{0D3E}",
    "\u{0D46}", "\u{0D47}", "\u{0D43}", "\u{0D02}",
  ]
  private static let vowelSweepE: [String] = [
    "\u{0D46}", "\u{0D47}", "", "\u{0D3E}", "\u{0D3F}", "\u{0D40}", "\u{0D48}", "\u{0D41}",
    "\u{0D4A}", "\u{0D4B}", "\u{0D4D}", "\u{0D02}",
  ]
  private static let vowelSweepO: [String] = [
    "\u{0D4A}", "\u{0D4B}", "\u{0D41}", "\u{0D42}", "", "\u{0D3E}", "\u{0D57}", "\u{0D46}",
    "\u{0D47}", "\u{0D4D}", "\u{0D02}",
  ]
  private static let vowelSweepVirama: [String] = [
    "", "\u{0D41}", "\u{0D3F}", "\u{0D3E}", "\u{0D46}", "\u{0D4A}", "\u{0D02}", "\u{0D40}",
    "\u{0D42}", "\u{0D47}", "\u{0D4B}",
  ]

  /// Fills remaining equalizer rows up to `limit` with lower-probability Malayalam variations on the
  /// slot's onset (nearest vowel signs, virama/anusvara, independent vowels, or chillus), never
  /// emitting lone combining marks or invalid conjunct+vocalic-r combinations.
  private static func fillLowerProbChoices(_ out: inout [String], _ ak: String, limit: Int) {
    if ak.isEmpty || out.count >= limit {
      return
    }
    let units = Array(ak.utf16)
    if units.count == 1 {
      let c = units[0]
      if isSlotIndependentVowel(c) {
        for v in independentVowels {
          if out.count >= limit { break }
          addUnique(&out, v, limit: limit)
        }
        return
      }
      if isSlotChillu(c) {
        for ch in chilluFallbacks {
          if out.count >= limit { break }
          addUnique(&out, ch, limit: limit)
        }
        return
      }
    }
    let last = units[units.count - 1]
    if (last == 0x0D02 || last == 0x0D03) && units.count >= 2 {
      let stem = utf16String(units, 0, units.count - 1)
      let lastStr = utf16Char(last)
      if let parts = splitOnsetAndSign(stem) {
        let onset = parts.onset
        let onsetLen = onset.utf16.count
        let sweep = vowelSweepFor(parts.sign)
        for s in sweep {
          if out.count >= limit { break }
          if s == "\u{0D4D}" || s == "\u{0D02}" || (s == "\u{0D43}" && onsetLen != 1) {
            continue
          }
          addUnique(&out, onset + s + lastStr, limit: limit)
        }
        for s in sweep {
          if out.count >= limit { break }
          if s == "\u{0D43}" && onsetLen != 1 {
            continue
          }
          addUnique(&out, onset + s, limit: limit)
        }
      }
      return
    }
    guard let parts = splitOnsetAndSign(ak) else {
      return
    }
    let onset = parts.onset
    let onsetLen = onset.utf16.count
    let sweep = vowelSweepFor(parts.sign)
    for s in sweep {
      if out.count >= limit { break }
      if s == "\u{0D43}" && onsetLen != 1 {
        continue
      }
      addUnique(&out, onset + s, limit: limit)
    }
  }

  /// Splits a consonant/conjunct akshara into `(onset, trailingSignOrVirama)`, returning `nil` for
  /// independent vowels, lone chillus, or non-Malayalam tokens.
  private static func splitOnsetAndSign(_ ak: String) -> (onset: String, sign: String)? {
    let units = Array(ak.utf16)
    let len = units.count
    if len == 0 {
      return nil
    }
    let last = units[len - 1]
    if MalayalamText.isConsonant(last) {
      return (ak, "")
    }
    if len >= 2
      && (last == 0x0D4D || (last >= 0x0D3E && last <= 0x0D4C) || last == 0x0D57)
    {
      if MalayalamText.isConsonant(units[len - 2]) {
        return (utf16String(units, 0, len - 1), utf16Char(last))
      }
    }
    return nil
  }

  private static func vowelSweepFor(_ sign: String) -> [String] {
    if sign.isEmpty || sign == "\u{0D3E}" {
      return vowelSweepA
    }
    guard let c = sign.utf16.first else {
      return vowelSweepA
    }
    if c == 0x0D3F || c == 0x0D40 { return vowelSweepI }
    if c == 0x0D41 || c == 0x0D42 || c == 0x0D43 { return vowelSweepU }
    if c == 0x0D46 || c == 0x0D47 || c == 0x0D48 { return vowelSweepE }
    if c == 0x0D4A || c == 0x0D4B || c == 0x0D4C || c == 0x0D57 { return vowelSweepO }
    if c == 0x0D4D { return vowelSweepVirama }
    return vowelSweepA
  }

  private static func isSlotIndependentVowel(_ c: UInt16) -> Bool {
    return c >= 0x0D05 && c <= 0x0D14
  }

  private static func isSlotChillu(_ c: UInt16) -> Bool {
    return c >= 0x0D7A && c <= 0x0D7F
  }

  private static func addSecondaryConsonants(
    _ out: inout [String],
    onset: String,
    rest: String,
    limit: Int
  ) {
    let units = Array(onset.utf16)
    if units.count != 1 {
      return
    }
    switch units[0] {
    case 0x0D15: // ക -> ഖ, ഗ
      addUnique(&out, "\u{0D16}" + rest, limit: limit)
      addUnique(&out, "\u{0D17}" + rest, limit: limit)
    case 0x0D16: // ഖ -> ക, ഗ
      addUnique(&out, "\u{0D15}" + rest, limit: limit)
      addUnique(&out, "\u{0D17}" + rest, limit: limit)
    case 0x0D17: // ഗ -> ഘ, ക
      addUnique(&out, "\u{0D18}" + rest, limit: limit)
      addUnique(&out, "\u{0D15}" + rest, limit: limit)
    case 0x0D18: // ഘ -> ഗ
      addUnique(&out, "\u{0D17}" + rest, limit: limit)
    case 0x0D1A: // ച -> ഛ, ജ
      addUnique(&out, "\u{0D1B}" + rest, limit: limit)
      addUnique(&out, "\u{0D1C}" + rest, limit: limit)
    case 0x0D1B: // ഛ -> ച
      addUnique(&out, "\u{0D1A}" + rest, limit: limit)
    case 0x0D1C: // ജ -> ഝ, ച
      addUnique(&out, "\u{0D1D}" + rest, limit: limit)
      addUnique(&out, "\u{0D1A}" + rest, limit: limit)
    case 0x0D1D: // ഝ -> ജ
      addUnique(&out, "\u{0D1C}" + rest, limit: limit)
    case 0x0D1F: // ട -> ത, ഠ, ഡ
      addUnique(&out, "\u{0D24}" + rest, limit: limit)
      addUnique(&out, "\u{0D20}" + rest, limit: limit)
      addUnique(&out, "\u{0D21}" + rest, limit: limit)
    case 0x0D20: // ഠ -> ട, ഥ
      addUnique(&out, "\u{0D1F}" + rest, limit: limit)
      addUnique(&out, "\u{0D25}" + rest, limit: limit)
    case 0x0D21: // ഡ -> ദ, ഢ, ട
      addUnique(&out, "\u{0D26}" + rest, limit: limit)
      addUnique(&out, "\u{0D22}" + rest, limit: limit)
      addUnique(&out, "\u{0D1F}" + rest, limit: limit)
    case 0x0D22: // ഢ -> ഡ, ധ
      addUnique(&out, "\u{0D21}" + rest, limit: limit)
      addUnique(&out, "\u{0D27}" + rest, limit: limit)
    case 0x0D24: // ത -> ട, ഥ, ദ
      addUnique(&out, "\u{0D1F}" + rest, limit: limit)
      addUnique(&out, "\u{0D25}" + rest, limit: limit)
      addUnique(&out, "\u{0D26}" + rest, limit: limit)
    case 0x0D25: // ഥ -> ത, ഠ
      addUnique(&out, "\u{0D24}" + rest, limit: limit)
      addUnique(&out, "\u{0D20}" + rest, limit: limit)
    case 0x0D26: // ദ -> ഡ, ധ, ത
      addUnique(&out, "\u{0D21}" + rest, limit: limit)
      addUnique(&out, "\u{0D27}" + rest, limit: limit)
      addUnique(&out, "\u{0D24}" + rest, limit: limit)
    case 0x0D27: // ധ -> ദ, ഢ
      addUnique(&out, "\u{0D26}" + rest, limit: limit)
      addUnique(&out, "\u{0D22}" + rest, limit: limit)
    case 0x0D28: // ന -> ഞ
      addUnique(&out, "\u{0D1E}" + rest, limit: limit)
    case 0x0D1E: // ഞ -> ന
      addUnique(&out, "\u{0D28}" + rest, limit: limit)
    case 0x0D2A: // പ -> ഫ, ബ
      addUnique(&out, "\u{0D2B}" + rest, limit: limit)
      addUnique(&out, "\u{0D2C}" + rest, limit: limit)
    case 0x0D2B: // ഫ -> പ, ഭ
      addUnique(&out, "\u{0D2A}" + rest, limit: limit)
      addUnique(&out, "\u{0D2D}" + rest, limit: limit)
    case 0x0D2C: // ബ -> ഭ, പ, വ
      addUnique(&out, "\u{0D2D}" + rest, limit: limit)
      addUnique(&out, "\u{0D2A}" + rest, limit: limit)
      addUnique(&out, "\u{0D35}" + rest, limit: limit)
    case 0x0D2D: // ഭ -> ബ, ഫ
      addUnique(&out, "\u{0D2C}" + rest, limit: limit)
      addUnique(&out, "\u{0D2B}" + rest, limit: limit)
    case 0x0D2E: // മ -> ന
      addUnique(&out, "\u{0D28}" + rest, limit: limit)
    case 0x0D2F: // യ -> വ
      addUnique(&out, "\u{0D35}" + rest, limit: limit)
    case 0x0D32: // ല -> ഴ
      addUnique(&out, "\u{0D34}" + rest, limit: limit)
    case 0x0D33: // ള -> ഴ
      addUnique(&out, "\u{0D34}" + rest, limit: limit)
    case 0x0D34: // ഴ -> ള, ല
      addUnique(&out, "\u{0D33}" + rest, limit: limit)
      addUnique(&out, "\u{0D32}" + rest, limit: limit)
    case 0x0D35: // വ -> ബ, യ
      addUnique(&out, "\u{0D2C}" + rest, limit: limit)
      addUnique(&out, "\u{0D2F}" + rest, limit: limit)
    case 0x0D38: // സ -> ശ, ഷ
      addUnique(&out, "\u{0D36}" + rest, limit: limit)
      addUnique(&out, "\u{0D37}" + rest, limit: limit)
    case 0x0D36: // ശ -> സ, ഷ
      addUnique(&out, "\u{0D38}" + rest, limit: limit)
      addUnique(&out, "\u{0D37}" + rest, limit: limit)
    case 0x0D37: // ഷ -> ശ, സ
      addUnique(&out, "\u{0D36}" + rest, limit: limit)
      addUnique(&out, "\u{0D38}" + rest, limit: limit)
    case 0x0D39: // ഹ -> ഖ
      addUnique(&out, "\u{0D16}" + rest, limit: limit)
    default:
      break
    }
  }

  private static func isMalayalamCombining(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4D)
      || c == 0x0D57
      || c == 0x0D62
      || c == 0x0D63
      || (c >= 0x0D00 && c <= 0x0D03)
  }

  /// Exact parity with Android `FormChooser.isLatin(String)`.
  private static func isLatin(_ units: [UInt16]) -> Bool {
    if units.isEmpty {
      return false
    }
    var letter = false
    for c in units {
      if c >= 0x80 {
        return false
      }
      if (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) {
        letter = true
      }
    }
    return letter
  }

  private static func utf16StartsWith(_ units: [UInt16], _ prefix: [UInt16]) -> Bool {
    if units.count < prefix.count {
      return false
    }
    for i in 0..<prefix.count {
      if units[i] != prefix[i] {
        return false
      }
    }
    return true
  }

  private static func utf16EndsWith(_ units: [UInt16], _ suffix: [UInt16]) -> Bool {
    if units.count < suffix.count {
      return false
    }
    let off = units.count - suffix.count
    for i in 0..<suffix.count {
      if units[off + i] != suffix[i] {
        return false
      }
    }
    return true
  }

  private static func utf16Trim(_ units: [UInt16]) -> [UInt16] {
    var lo = 0
    var hi = units.count
    while lo < hi && units[lo] <= 0x0020 {
      lo += 1
    }
    while hi > lo && units[hi - 1] <= 0x0020 {
      hi -= 1
    }
    return Array(units[lo..<hi])
  }

  private static func utf16Char(_ unit: UInt16) -> String {
    return String(decoding: [unit], as: UTF16.self)
  }

  private static func utf16String(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
    guard start >= 0, end > start, start < units.count else { return "" }
    let hi = min(end, units.count)
    return String(decoding: units[start..<hi], as: UTF16.self)
  }

  /// Insertion-ordered map matching Java `LinkedHashMap` iteration and update-in-place semantics.
  private struct OrderedMap<Key: Hashable, Value> {
    private(set) var entries: [(key: Key, value: Value)] = []
    private var indexByKey: [Key: Int] = [:]

    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }

    subscript(key: Key) -> Value? {
      get {
        guard let idx = indexByKey[key] else { return nil }
        return entries[idx].value
      }
      set {
        if let v = newValue {
          if let idx = indexByKey[key] {
            entries[idx].value = v
          } else {
            indexByKey[key] = entries.count
            entries.append((key, v))
          }
        } else if let idx = indexByKey.removeValue(forKey: key) {
          entries.remove(at: idx)
          for i in idx..<entries.count {
            indexByKey[entries[i].key] = i
          }
        }
      }
    }
  }
}
