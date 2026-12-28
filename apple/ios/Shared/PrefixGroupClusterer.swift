import Foundation

/// Pure prefix-group collapsing, drill-down expansion, and visual-neighborhood clustering for
/// `SpacePrediction` lists shown on the Suggest bar and expanded `▾` chooser.
///
/// All prefix comparisons, suffix checks, and Malayalam cluster boundaries operate on UTF-16 code
/// units (`[UInt16]`) so indices and lengths match Java `String` semantics verbatim.
/// Port of Android `PrefixGroupClusterer.java` (v1.65.13) with exact algorithmic parity.
enum PrefixGroupClusterer {
  static let pickerCatReplace = 1
  static let pickerCatContinue = 2
  static let pickerCatNext = 3

  private static let virama: UInt16 = 0x0D4D
  private static let minBarGroupTotal = 6
  private static let minBarGroupMembers = 3
  private static let minPickerGroupMembers = 3
  private static let pickerDominantExpandSize = 20
  /// A member this much rarer than the commonest one, in sixteenths of a nat, may be a slip.
  private static let rareMember16 = 80
  private static let maxBarGroupBoost16 = 20
  private static let clusterScoreGap16 = 88
  private static let clusterDeepScoreGap16 = 96

  /// Exact parity with Android `GlideDecoder.BY_PRED_SCORE`.
  static func byPredScore(_ a: SpacePrediction, _ b: SpacePrediction) -> Bool {
    if a.score != b.score {
      return a.score < b.score
    }
    if a.replaceWord && b.replaceWord {
      // Preserve frequency-ordered tap-cost ranking when two tap replacements tie.
      return false
    }
    let c = utf16Compare(a.display, b.display)
    if c != 0 {
      return c < 0
    }
    return utf16Compare(a.text, b.text) < 0
  }

  /// Exact parity with Android `GlideDecoder.isMalayalamCombining(char)`.
  static func isMalayalamCombining(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4D)
      || c == 0x0D57
      || c == 0x0D62
      || c == 0x0D63
      || (c >= 0x0D00 && c <= 0x0D03)
  }

  /// Exact parity with Android `GlideDecoder.formatSuffixDisplay(String, int, String, boolean)`.
  static func formatSuffixDisplay(
    _ word: String,
    deleteLeft: Int,
    insert: String,
    geminateVirama: Bool = false
  ) -> String {
    let insertUnits = Array(insert.utf16)
    if insertUnits.isEmpty {
      return "+"
    }
    let wordUnits = Array(word.utf16)
    let keepEnd = max(0, wordUnits.count - deleteLeft)
    if keepEnd == 0 || wordUnits.count <= 2 || countMalayalamAksharas(wordUnits) < 2 {
      return utf16String(wordUnits, 0, keepEnd) + insert
    }
    if deleteLeft == 0
      && wordUnits.count >= 2
      && wordUnits[wordUnits.count - 1] == virama
      && (geminateVirama || MalayalamText.isConsonant(insertUnits[0]))
    {
      // വീട് + ടിൽ = വീട്ടിൽ -> show "+ട്ടിൽ" instead of "+ടിൽ".
      let lead = String(decoding: [wordUnits[wordUnits.count - 2], virama], as: UTF16.self)
      return "+" + lead + insert
    }
    if isMalayalamCombining(insertUnits[0]) {
      // Pull the full base akshara (never a dangling vowel sign) into the preview.
      var baseStart = keepEnd - 1
      while baseStart > 0 && isMalayalamCombining(wordUnits[baseStart]) {
        baseStart -= 1
      }
      while baseStart >= 2 && wordUnits[baseStart - 1] == virama {
        baseStart -= 2
      }
      if baseStart == 0 {
        return utf16String(wordUnits, 0, keepEnd) + insert
      }
      return "+" + utf16String(wordUnits, baseStart, keepEnd) + insert
    }
    return "+" + insert
  }

  private static func countMalayalamAksharas(_ units: [UInt16]) -> Int {
    if units.isEmpty {
      return 0
    }
    var count = 0
    var i = 0
    while i < units.count {
      let step = MalayalamText.nextAksharaStep(units, start: i)
      i += step > 0 ? step : 1
      count += 1
    }
    return count
  }

  private static func isMalayalamLetter(_ c: UInt16) -> Bool {
    return MalayalamText.isConsonant(c) || MalayalamText.isIndependentVowel(c)
  }

  private static func containsMalayalamChar(_ units: [UInt16]) -> Bool {
    for c in units {
      if c >= 0x0D00 && c <= 0x0D7F {
        return true
      }
    }
    return false
  }

  private static func containsMalayalamLetter(_ units: [UInt16]) -> Bool {
    for c in units {
      if isMalayalamLetter(c) {
        return true
      }
    }
    return false
  }

  /// Returns the leading Malayalam consonant/conjunct cluster of `units` (including any leading
  /// combining vowel sign on the suffix, e.g. `◌ാ [U+0D3E]` in `ാനും`), stopping before any
  /// trailing vowel sign, anusvara, or standalone virama. Returns `[]` if `units` has no leading
  /// Malayalam letter (so ASCII Latin and lone vowel-sign tails are not grouped).
  private static func leadingMalayalamCluster(_ units: [UInt16], includeTrailingVowel: Bool)
    -> [UInt16]
  {
    let len = units.count
    var i = 0
    while i < len && isMalayalamCombining(units[i]) {
      let c = units[i]
      if c == 0x0D02 || c == 0x0D03 || c == virama {
        return []
      }
      i += 1
    }
    if i >= len || !isMalayalamLetter(units[i]) {
      return []
    }
    let cons = MalayalamText.isConsonant(units[i])
    i += 1
    if cons {
      while i + 1 < len && units[i] == virama && MalayalamText.isConsonant(units[i + 1]) {
        i += 2
      }
      if i < len && units[i] == virama {
        return []
      }
    }
    if includeTrailingVowel && i < len {
      let v = units[i]
      if (v >= 0x0D3E && v <= 0x0D4C) || v == 0x0D57 || v == 0x0D62 || v == 0x0D63 {
        i += 1
      }
    }
    return Array(units[0..<i])
  }

  private static func longestCommonSafePrefix(_ group: [SpacePrediction]) -> [UInt16] {
    let first = Array(group[0].text.utf16)
    var end = first.count
    for i in 1..<group.count {
      if end <= 0 { break }
      let t = Array(group[i].text.utf16)
      let lim = min(end, t.count)
      var k = 0
      while k < lim && first[k] == t[k] {
        k += 1
      }
      end = k
    }
    while end > 0 {
      let last = first[end - 1]
      if last == virama || last == 0x200C || last == 0x200D || last == 0x0D4E {
        end -= 1
      } else {
        break
      }
    }
    return end > 0 ? Array(first[0..<end]) : []
  }

  private static func sharedPrefixLen(_ a: [UInt16], _ b: [UInt16]) -> Int {
    let lim = min(a.count, b.count)
    var k = 0
    while k < lim && a[k] == b[k] {
      k += 1
    }
    return k
  }

  private static func isCollapsibleBarContinuation(_ p: SpacePrediction) -> Bool {
    guard p.attach, !p.replaceWord, !p.isAlternate, !p.isPrefixGroup, !p.isEmoji else {
      return false
    }
    guard p.display.utf16.first == 0x002B, !p.text.isEmpty else {
      return false
    }
    return !leadingMalayalamCluster(Array(p.text.utf16), includeTrailingVowel: false).isEmpty
  }

  private static func emitCollapsedGroupOrLeaves(
    _ group: [SpacePrediction],
    into out: inout [SpacePrediction]
  ) {
    if group.count < minBarGroupMembers {
      out.append(contentsOf: group)
      return
    }
    var minS = Int.max
    for p in group {
      if p.score < minS {
        minS = p.score
      }
    }
    // Rare misspellings (തിരുവനനന്തപുരം beside തിരുവനന്തപുരം and its forms) must not cut the
    // beginning that all the others share down to a letter or two.
    let lcpUnits = longestCommonSafePrefix(group)
    var common: [SpacePrediction] = []
    common.reserveCapacity(group.count)
    for p in group {
      if p.score < minS + rareMember16 {
        common.append(p)
      }
    }
    if common.count >= minBarGroupMembers && common.count < group.count {
      let sharedUnits = longestCommonSafePrefix(common)
      if sharedUnits.count >= lcpUnits.count + 3 {
        var sharing: [SpacePrediction] = []
        sharing.reserveCapacity(group.count)
        for p in group {
          if utf16StartsWith(Array(p.text.utf16), sharedUnits) {
            sharing.append(p)
          } else {
            out.append(p)
          }
        }
        emitCollapsedGroupOrLeaves(sharing, into: &out)
        return
      }
    }
    if lcpUnits.isEmpty || !containsMalayalamLetter(lcpUnits) {
      out.append(contentsOf: group)
      return
    }
    var allExact = true
    for p in group {
      if p.text.utf16.count > lcpUnits.count {
        allExact = false
        break
      }
    }
    if allExact {
      out.append(contentsOf: group)
      return
    }
    let lcp = utf16String(lcpUnits, 0, lcpUnits.count)
    let first = group[0]
    let firstDispUnits = Array(first.display.utf16)
    let firstTextUnits = Array(first.text.utf16)
    let lead =
      utf16EndsWith(firstDispUnits, firstTextUnits)
      ? utf16String(firstDispUnits, 0, firstDispUnits.count - firstTextUnits.count)
      : "+"
    let disp = lead + lcp + GlideCandidateTree.Item.groupSuffix
    if lead == "+" && isMalayalamCombining(lcpUnits[0]) {
      out.append(contentsOf: group)
      return
    }
    var sumExp = 0.0
    for p in group {
      sumExp += exp(-Double(p.score - minS) / 16.0)
    }
    let boost = min(maxBarGroupBoost16, Int(floor(16.0 * log(sumExp) + 0.5)))
    let aggScore = minS - boost
    let members = group.sorted(by: byPredScore)
    out.append(
      SpacePrediction(
        text: lcp,
        deleteLeft: first.deleteLeft,
        deleteRight: 0,
        attach: true,
        replaceWord: false,
        isAlternate: false,
        insertWithoutSpace: false,
        display: disp,
        score: aggScore,
        isPrefixGroup: true,
        groupMembers: members
      )
    )
  }

  /// Expands a collapsed `SpacePrediction.isPrefixGroup` chip into direct continuation items
  /// relative to `currentWord` (after the group's prefix has been committed), guaranteeing
  /// lossless drill-down even for synthesized suffixes that are not standalone lexicon entries.
  static func expandPrefixGroup(
    _ group: SpacePrediction?,
    currentWord: String?
  ) -> [SpacePrediction] {
    guard let group,
      group.isPrefixGroup,
      let members = group.groupMembers,
      !members.isEmpty,
      let currentWord,
      !currentWord.isEmpty
    else {
      return []
    }
    var gDispUnits = Array(group.display.utf16)
    if gDispUnits.first == 0x002B { // '+'
      gDispUnits.removeFirst()
    }
    let groupSuffixUnits = Array(GlideCandidateTree.Item.groupSuffix.utf16)
    let dotDotUnits: [UInt16] = [0x002E, 0x002E]
    if utf16EndsWith(gDispUnits, groupSuffixUnits) {
      gDispUnits.removeLast(groupSuffixUnits.count)
    } else if gDispUnits.last == 0x25B8 {
      gDispUnits.removeLast()
      gDispUnits = utf16Trim(gDispUnits)
    } else if utf16EndsWith(gDispUnits, dotDotUnits) {
      gDispUnits.removeLast(2)
    }
    let groupBodyUnits = !gDispUnits.isEmpty ? gDispUnits : Array(group.text.utf16)
    let pfxLen = groupBodyUnits.count
    var out: [SpacePrediction] = []
    out.reserveCapacity(members.count)
    for m in members {
      let mBodyUnits: [UInt16]
      if m.attach && !m.replaceWord && m.display.utf16.first == 0x002B {
        var d = Array(m.display.utf16)
        d.removeFirst()
        mBodyUnits = d
      } else {
        mBodyUnits = Array(m.text.utf16)
      }
      if mBodyUnits.count <= pfxLen || !utf16StartsWith(mBodyUnits, groupBodyUnits) {
        continue
      }
      let tail = utf16String(mBodyUnits, pfxLen, mBodyUnits.count)
      let disp = formatSuffixDisplay(currentWord, deleteLeft: 0, insert: tail)
      out.append(
        SpacePrediction(
          text: tail,
          deleteLeft: 0,
          attach: true,
          display: disp,
          score: m.score
        )
      )
    }
    out.sort(by: byPredScore)
    return out
  }

  /// Collapses dense prefix families of attached `+` continuations (at least `minBarGroupMembers`
  /// siblings sharing a leading Malayalam cluster when at least `minBarGroupTotal` continuations
  /// exist) into a single prominent `+<prefix> ▸` chip ranked by log-sum-exp aggregated
  /// probability mass for the 1-line Suggest bar.
  static func collapseBarPrefixGroups(_ items: [SpacePrediction]) -> [SpacePrediction] {
    if items.count < minBarGroupTotal {
      return items
    }
    let n = items.count
    var firstStandalone = n
    for i in 0..<n {
      if !items[i].attach {
        firstStandalone = i
        break
      }
    }
    var eligible = 0
    var buckets = OrderedMap<String, [SpacePrediction]>()
    var ungroupedMl: [SpacePrediction] = []
    var pinnedIdx: [Int] = []
    var pinnedItem: [SpacePrediction] = []
    for i in 0..<firstStandalone {
      let p = items[i]
      let textUnits = Array(p.text.utf16)
      if isCollapsibleBarContinuation(p) {
        eligible += 1
        let cluster = leadingMalayalamCluster(textUnits, includeTrailingVowel: false)
        let key = "\(p.deleteLeft)\u{0000}\(utf16String(cluster, 0, cluster.count))"
        buckets.modify(key, defaultValue: { [] }) { $0.append(p) }
      } else if !containsMalayalamChar(textUnits) {
        pinnedIdx.append(i)
        pinnedItem.append(p)
      } else {
        ungroupedMl.append(p)
      }
    }
    if eligible < minBarGroupTotal {
      return items
    }
    var collapsedAny = false
    var merged: [SpacePrediction] = []
    merged.reserveCapacity(eligible + ungroupedMl.count)
    merged.append(contentsOf: ungroupedMl)
    for entry in buckets.entries {
      let b = entry.value
      if b.count < minBarGroupMembers {
        merged.append(contentsOf: b)
        continue
      }
      var sub = OrderedMap<String, [SpacePrediction]>()
      for p in b {
        let skUnits = leadingMalayalamCluster(Array(p.text.utf16), includeTrailingVowel: true)
        let sk = utf16String(skUnits, 0, skUnits.count)
        sub.modify(sk, defaultValue: { [] }) { $0.append(p) }
      }
      var bigSubs = 0
      var soleBigKey: String? = nil
      var allDistinctExplicitVowels = sub.count >= 2
      for subEntry in sub.entries {
        let sk = subEntry.key
        if let last = sk.utf16.last {
          if !isMalayalamCombining(last) {
            allDistinctExplicitVowels = false
          }
        } else {
          allDistinctExplicitVowels = false
        }
        if subEntry.value.count >= minBarGroupMembers {
          bigSubs += 1
          soleBigKey = sk
        }
      }
      let soleEndsCombining: Bool
      if let soleBigKey, let last = soleBigKey.utf16.last {
        soleEndsCombining = isMalayalamCombining(last)
      } else {
        soleEndsCombining = false
      }
      let splitByVowel =
        bigSubs >= 2 || (bigSubs == 1 && allDistinctExplicitVowels && soleEndsCombining)
      let beforeSz = merged.count
      if splitByVowel {
        for subEntry in sub.entries {
          emitCollapsedGroupOrLeaves(subEntry.value, into: &merged)
        }
      } else {
        emitCollapsedGroupOrLeaves(b, into: &merged)
      }
      if merged.count - beforeSz < b.count {
        collapsedAny = true
      }
    }
    if !collapsedAny {
      return items
    }
    merged.sort(by: byPredScore)
    for i in 0..<pinnedItem.count {
      let pos = min(pinnedIdx[i], merged.count)
      merged.insert(pinnedItem[i], at: pos)
    }
    if firstStandalone < n {
      merged.append(contentsOf: items[firstStandalone..<n])
    }
    return merged
  }

  private static func pickerClusterKey(_ p: SpacePrediction) -> String {
    let textUnits = Array(p.text.utf16)
    if p.isEmoji || textUnits.isEmpty || !containsMalayalamLetter(textUnits) {
      return ""
    }
    if p.attach && !p.replaceWord {
      let c = leadingMalayalamCluster(textUnits, includeTrailingVowel: false)
      return c.isEmpty ? "" : "S\u{0000}\(p.deleteLeft)\u{0000}\(utf16String(c, 0, c.count))"
    }
    if textUnits.count >= 3 {
      let c = leadingMalayalamCluster(textUnits, includeTrailingVowel: false)
      return c.isEmpty ? "" : "W\u{0000}\(p.deleteLeft)\u{0000}\(utf16String(c, 0, c.count))"
    }
    return ""
  }

  private static func clusterPickerSlice(
    _ items: [SpacePrediction],
    start: Int,
    end: Int,
    into out: inout [SpacePrediction]
  ) {
    let len = end - start
    if len <= 4 {
      for i in start..<end {
        out.append(items[i])
      }
      return
    }
    var keys = Array(repeating: "", count: len)
    var textUnitsList: [[UInt16]] = []
    textUnitsList.reserveCapacity(len)
    for i in 0..<len {
      let item = items[start + i]
      keys[i] = pickerClusterKey(item)
      textUnitsList.append(Array(item.text.utf16))
    }
    var used = Array(repeating: false, count: len)
    var emitted = 0
    for i in 0..<len {
      if used[i] {
        continue
      }
      let lead = items[start + i]
      let leadUnits = textUnitsList[i]
      used[i] = true
      out.append(lead)
      emitted += 1
      let key = keys[i]
      if key.isEmpty {
        continue
      }
      let wordMode = key.utf16.first == 0x0057 // 'W'
      let leadBeforeBurst = emitted - 1
      let maxBurst = leadBeforeBurst < 2 ? 4 : (leadBeforeBurst < 4 ? 8 : 11)
      var sibs: [Int] = []
      for j in (i + 1)..<len {
        if used[j] || key != keys[j] {
          continue
        }
        let cand = items[start + j]
        let sh = sharedPrefixLen(leadUnits, textUnitsList[j])
        if wordMode && sh < 3 {
          continue
        }
        let gap = sh >= 3 ? clusterDeepScoreGap16 : clusterScoreGap16
        if cand.score <= lead.score + gap {
          sibs.append(j)
        }
      }
      if sibs.count > 1 {
        sibs.sort { a, b in
          let pa = items[start + a]
          let pb = items[start + b]
          let sa = pa.score - min(20, (sharedPrefixLen(leadUnits, textUnitsList[a]) / 2) * 8)
          let sb = pb.score - min(20, (sharedPrefixLen(leadUnits, textUnitsList[b]) / 2) * 8)
          if sa != sb {
            return sa < sb
          }
          return a < b
        }
      }
      let take = min(maxBurst, sibs.count)
      for k in 0..<take {
        let j = sibs[k]
        used[j] = true
        out.append(items[start + j])
        emitted += 1
      }
    }
  }

  /// Reorders candidates for the expanded `▾` chooser with bounded leader-anchored prefix
  /// locality so siblings sharing a Malayalam prefix (e.g. `+ണം`, `+ണോ`, `+ണമെന്ന്`, `+ണമല്ലോ`,
  /// `+ണില്ല`) sit in the same visual neighborhood without collapsing them or pushing
  /// high-probability leading clusters far down. Preserves leading `Replace` alternates separately
  /// from `Continue`/`Next` items.
  static func clusterSpacePredictions(_ items: [SpacePrediction]) -> [SpacePrediction] {
    if items.count <= 4 {
      return items
    }
    let n = items.count
    var altCount = 0
    while altCount < n {
      let p = items[altCount]
      if p.isAlternate && p.replaceWord {
        altCount += 1
      } else {
        break
      }
    }
    var out: [SpacePrediction] = []
    out.reserveCapacity(n)
    if altCount > 0 {
      clusterPickerSlice(items, start: 0, end: altCount, into: &out)
    }
    if altCount < n {
      clusterPickerSlice(items, start: altCount, end: n, into: &out)
    }
    return out
  }

  private static func pickerBody(_ p: SpacePrediction, catKind: Int) -> String {
    let disp = p.display
    if catKind == pickerCatContinue {
      let dispUnits = Array(disp.utf16)
      if dispUnits.first == 0x002B { // '+'
        return utf16String(dispUnits, 1, dispUnits.count)
      }
      return p.text
    }
    return !disp.isEmpty ? disp : p.text
  }

  private static func isAsciiLetter(_ c: UInt16) -> Bool {
    return (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A)
  }

  private static func malayalamLetterCount(_ units: [UInt16]) -> Int {
    var count = 0
    for c in units {
      if isMalayalamLetter(c) || MalayalamText.isAtomicChillu(c) {
        count += 1
      }
    }
    return count
  }

  private static func asciiLetterCount(_ units: [UInt16]) -> Int {
    var count = 0
    for c in units {
      if isAsciiLetter(c) {
        count += 1
      }
    }
    return count
  }

  private static func isDependentVowelSign(_ c: UInt16) -> Bool {
    return (c >= 0x0D3E && c <= 0x0D4C) || c == 0x0D57 || c == 0x0D62 || c == 0x0D63
  }

  /// Advances `offset` across one prefix-grouping unit of `units` (one Malayalam consonant/conjunct
  /// or independent vowel, optionally including its vowel sign or word-final virama, or a 2- to
  /// 3-letter ASCII stem chunk).
  private static func nextPickerUnitEnd(
    _ units: [UInt16],
    offset: Int,
    includeVowelSign: Bool
  ) -> Int {
    let len = units.count
    if offset >= len {
      return len
    }
    var i = offset
    var c0 = units[i]
    if c0 >= 0x30 && c0 <= 0x39 {
      return len
    }
    if isAsciiLetter(c0) {
      let want = offset == 0 ? 3 : 2
      let lim = min(len, offset + want)
      while i < lim && isAsciiLetter(units[i]) {
        i += 1
      }
      return i
    }
    while i < len && isMalayalamCombining(units[i]) {
      i += 1
    }
    if i >= len {
      return len
    }
    if units[i] == 0x0D4E && i + 1 < len && MalayalamText.isConsonant(units[i + 1]) {
      i += 1
    }
    c0 = units[i]
    let startsNt =
      c0 == 0x0D7B && i + 2 < len && units[i + 1] == virama && units[i + 2] == 0x0D31
    if MalayalamText.isConsonant(c0) || startsNt {
      i += startsNt ? 3 : 1
      while i < len && units[i] == virama {
        if i + 1 < len && MalayalamText.isConsonant(units[i + 1]) {
          i += 2
          continue
        }
        if i + 2 < len && units[i + 1] == 0x200D && MalayalamText.isConsonant(units[i + 2]) {
          i += 3
          continue
        }
        break
      }
      if includeVowelSign && i < len {
        if isDependentVowelSign(units[i]) {
          i += 1
          if i < len && units[i] == virama {
            i += 1
          }
        } else if units[i] == virama
          && (i + 1 >= len || !MalayalamText.isConsonant(units[i + 1]))
        {
          i += 1
        }
      }
      return i
    }
    i += 1
    if includeVowelSign && i < len && isDependentVowelSign(units[i]) {
      i += 1
    }
    return i
  }

  private static func safeBodyLcp(_ group: [SpacePrediction], catKind: Int) -> [UInt16] {
    let first = Array(pickerBody(group[0], catKind: catKind).utf16)
    var end = first.count
    for i in 1..<group.count {
      if end <= 0 { break }
      let t = Array(pickerBody(group[i], catKind: catKind).utf16)
      let lim = min(end, t.count)
      var k = 0
      while k < lim && first[k] == t[k] {
        k += 1
      }
      end = k
    }
    while end > 0 {
      let last = first[end - 1]
      if last == virama
        || last == 0x200C
        || last == 0x200D
        || last == 0x0D4E
        || (last >= 0x30 && last <= 0x39)
      {
        end -= 1
      } else {
        break
      }
    }
    return end > 0 ? Array(first[0..<end]) : []
  }

  private static func isValidPickerPrefix(
    _ lcpUnits: [UInt16],
    catKind: Int,
    activePrefixLen: Int
  ) -> Bool {
    if lcpUnits.isEmpty || lcpUnits.count <= activePrefixLen {
      return false
    }
    if isMalayalamCombining(lcpUnits[0]) {
      return false
    }
    let mlCount = malayalamLetterCount(lcpUnits)
    if mlCount > 0 {
      return catKind == pickerCatContinue ? mlCount >= 1 : mlCount >= 2
    }
    return asciiLetterCount(lcpUnits) >= 3
  }

  private static func bucketPickerByUnit(
    _ list: [SpacePrediction],
    catKind: Int,
    offset: Int,
    includeVowelSign: Bool
  ) -> OrderedMap<String, [SpacePrediction]> {
    var map = OrderedMap<String, [SpacePrediction]>()
    for p in list {
      let body = pickerBody(p, catKind: catKind)
      let bodyUnits = Array(body.utf16)
      let key: String
      if bodyUnits.count <= offset {
        key = body + "\u{0000}"
      } else {
        let end = nextPickerUnitEnd(bodyUnits, offset: offset, includeVowelSign: includeVowelSign)
        key = utf16String(bodyUnits, 0, min(bodyUnits.count, max(offset + 1, end)))
      }
      map.modify(key, defaultValue: { [] }) { $0.append(p) }
    }
    return map
  }

  private static func shouldSplitBucketByVowel(
    _ sub: OrderedMap<String, [SpacePrediction]>,
    minGroup: Int
  ) -> Bool {
    if sub.count < 2 {
      return false
    }
    var bigSubs = 0
    var hasExplicitVowelBig = false
    for entry in sub.entries {
      if entry.value.count >= minGroup {
        bigSubs += 1
        if let tail = entry.key.utf16.last {
          if isDependentVowelSign(tail) || tail == virama {
            hasExplicitVowelBig = true
          }
        }
      }
    }
    return bigSubs >= 2 || (bigSubs == 1 && hasExplicitVowelBig)
  }

  private static func pickerEffectiveDeleteLeft(_ p: SpacePrediction, catKind: Int) -> Int {
    if catKind == pickerCatNext {
      return 0
    }
    if catKind == pickerCatReplace {
      return p.deleteLeft
    }
    let bodyUnits = Array(pickerBody(p, catKind: pickerCatContinue).utf16)
    let textUnits = Array(p.text.utf16)
    if utf16EndsWith(bodyUnits, textUnits) {
      return p.deleteLeft + (bodyUnits.count - textUnits.count)
    }
    return p.deleteLeft
  }

  private static func pickerStemPrefix(_ p: SpacePrediction, catKind: Int) -> String {
    if catKind != pickerCatContinue {
      return ""
    }
    let bodyUnits = Array(pickerBody(p, catKind: pickerCatContinue).utf16)
    let textUnits = Array(p.text.utf16)
    if !utf16EndsWith(bodyUnits, textUnits) && utf16EndsWith(textUnits, bodyUnits) {
      return utf16String(textUnits, 0, textUnits.count - bodyUnits.count)
    }
    return ""
  }

  @discardableResult
  private static func emitPickerGroupOrLeaves(
    _ group: [SpacePrediction],
    catKind: Int,
    activePrefixLen: Int,
    into out: inout [SpacePrediction]
  ) -> Bool {
    if group.count < minPickerGroupMembers {
      out.append(contentsOf: group)
      return false
    }
    // Keep only members that share one exact buffer edit signature (deleteLeft, deleteRight,
    // stemPrefix) so committing the prefix immediately into the input buffer is lossless for
    // every member of the group; emit any rare differing-edit item as a direct leaf.
    var byEdit = OrderedMap<String, [SpacePrediction]>()
    for p in group {
      let effDelL = pickerEffectiveDeleteLeft(p, catKind: catKind)
      let delR = catKind == pickerCatReplace ? p.deleteRight : 0
      let stem = pickerStemPrefix(p, catKind: catKind)
      let sig = "\(effDelL)\u{0000}\(delR)\u{0000}\(stem)"
      byEdit.modify(sig, defaultValue: { [] }) { $0.append(p) }
    }
    if byEdit.count > 1 {
      var anyFolded = false
      for entry in byEdit.entries {
        if emitPickerGroupOrLeaves(
          entry.value, catKind: catKind, activePrefixLen: activePrefixLen, into: &out)
        {
          anyFolded = true
        }
      }
      return anyFolded
    }
    var minS = Int.max
    var anyAlt = false
    for p in group {
      if p.score < minS {
        minS = p.score
      }
      if p.isAlternate {
        anyAlt = true
      }
    }
    let lcpUnits = safeBodyLcp(group, catKind: catKind)
    var common: [SpacePrediction] = []
    common.reserveCapacity(group.count)
    for p in group {
      if p.score < minS + rareMember16 {
        common.append(p)
      }
    }
    if common.count >= minPickerGroupMembers && common.count < group.count {
      let sharedUnits = safeBodyLcp(common, catKind: catKind)
      if sharedUnits.count >= lcpUnits.count + 3 {
        var sharing: [SpacePrediction] = []
        sharing.reserveCapacity(group.count)
        for p in group {
          if utf16StartsWith(Array(pickerBody(p, catKind: catKind).utf16), sharedUnits) {
            sharing.append(p)
          } else {
            out.append(p)
          }
        }
        return emitPickerGroupOrLeaves(
          sharing, catKind: catKind, activePrefixLen: activePrefixLen, into: &out)
      }
    }
    if !isValidPickerPrefix(lcpUnits, catKind: catKind, activePrefixLen: activePrefixLen) {
      out.append(contentsOf: group)
      return false
    }
    var allExact = true
    for p in group {
      if pickerBody(p, catKind: catKind).utf16.count > lcpUnits.count {
        allExact = false
        break
      }
    }
    if allExact {
      out.append(contentsOf: group)
      return false
    }
    var sumExp = 0.0
    for p in group {
      sumExp += exp(-Double(p.score - minS) / 16.0)
    }
    let boost = min(maxBarGroupBoost16, Int(floor(16.0 * log(sumExp) + 0.5)))
    let aggScore = minS - boost
    let members = group.sorted(by: byPredScore)
    let rep = members[0]
    let effDelL = pickerEffectiveDeleteLeft(rep, catKind: catKind)
    let delR = catKind == pickerCatReplace ? rep.deleteRight : 0
    let lcp = utf16String(lcpUnits, 0, lcpUnits.count)
    let commitText = pickerStemPrefix(rep, catKind: catKind) + lcp
    let disp =
      (catKind == pickerCatContinue ? "+" : "") + lcp + GlideCandidateTree.Item.groupSuffix
    out.append(
      SpacePrediction(
        text: commitText,
        deleteLeft: effDelL,
        deleteRight: delR,
        attach: catKind == pickerCatContinue,
        replaceWord: catKind == pickerCatReplace,
        isAlternate: catKind == pickerCatReplace && anyAlt,
        insertWithoutSpace: false,
        display: disp,
        score: aggScore,
        isPrefixGroup: true,
        groupMembers: members
      )
    )
    return true
  }

  /// Collapses dense shared-prefix families inside a single category of the expanded Suggest list
  /// (`pickerCatReplace`, `pickerCatContinue`, or `pickerCatNext`) into tappable prefix-group
  /// chips (`പട ▸`, `+ത്തി ▸`, `അല്ലാ ▸`) ranked by aggregated probability mass, supporting
  /// recursive drill-down from `activePrefix`.
  static func foldPickerCategory(
    _ items: [SpacePrediction],
    catKind: Int,
    activePrefix: String = ""
  ) -> [SpacePrediction] {
    if items.count < minPickerGroupMembers {
      return items
    }
    let pfx = activePrefix
    let pfxUnits = Array(pfx.utf16)
    let pfxLen = pfxUnits.count
    var pinned: [SpacePrediction] = []
    var pool: [SpacePrediction] = []
    pool.reserveCapacity(items.count)
    for p in items {
      if p.isEmoji || p.isPrefixGroup {
        pinned.append(p)
        continue
      }
      if catKind == pickerCatReplace && p.isJoin {
        pinned.append(p)
        continue
      }
      let bodyUnits = Array(pickerBody(p, catKind: catKind).utf16)
      if bodyUnits.isEmpty
        || !utf16StartsWith(bodyUnits, pfxUnits)
        || bodyUnits.count <= pfxLen
        || isMalayalamCombining(bodyUnits[0])
      {
        pinned.append(p)
        continue
      }
      let lead = bodyUnits[0]
      if !isMalayalamLetter(lead)
        && !MalayalamText.isAtomicChillu(lead)
        && !isAsciiLetter(lead)
        && lead != 0x0D4E
      {
        pinned.append(p)
        continue
      }
      pool.append(p)
    }
    if pool.count < minPickerGroupMembers {
      return items
    }

    // Initial bucketing by the next unit after activePrefix.
    var buckets = bucketPickerByUnit(
      pool, catKind: catKind, offset: pfxLen, includeVowelSign: false)

    // Refine buckets:
    // 1. Split vowel-divergent families (+ത്തി ▸ vs +ത്തെ, അല്ലാ ▸ vs അല്ല).
    // 2. For whole-word categories (Replace, Next), expand 1-akshara Malayalam buckets (പ, അ)
    //    to the 2nd unit so chips show meaningful stems (പട ▸, പാട ▸, അല്ലാ ▸, അതി ▸).
    // 3. Expand a sole all-encompassing bucket (or very large >=20 bucket) to its next branching
    //    point so users never tap through a pointless single-folder wrapper.
    for _ in 0..<4 {
      var changed = false
      var nextBuckets = OrderedMap<String, [SpacePrediction]>()
      let totalBuckets = buckets.count
      for entry in buckets.entries {
        let b = entry.value
        if b.count < minPickerGroupMembers {
          nextBuckets[entry.key] = b
          continue
        }
        let lcpUnits = safeBodyLcp(b, catKind: catKind)
        let splitOff = max(pfxLen, lcpUnits.count)
        let lcpMlCount = malayalamLetterCount(lcpUnits)
        let tooShortWholeWord =
          catKind != pickerCatContinue && pfxLen == 0 && lcpMlCount > 0 && lcpMlCount < 2
        if tooShortWholeWord {
          let vSplit = bucketPickerByUnit(b, catKind: catKind, offset: 0, includeVowelSign: true)
          if vSplit.count > 1 {
            for ve in vSplit.entries {
              let vb = ve.value
              if vb.count >= minPickerGroupMembers {
                let vlcpUnits = safeBodyLcp(vb, catKind: catKind)
                if malayalamLetterCount(vlcpUnits) < 2 {
                  let deep = bucketPickerByUnit(
                    vb,
                    catKind: catKind,
                    offset: max(1, vlcpUnits.count),
                    includeVowelSign: false
                  )
                  nextBuckets.putAll(deep)
                  continue
                }
              }
              nextBuckets[ve.key] = vb
            }
            changed = true
            continue
          }
          let deep = bucketPickerByUnit(
            b,
            catKind: catKind,
            offset: max(1, lcpUnits.count),
            includeVowelSign: false
          )
          if deep.count > 1 || (deep.count == 1 && !deep.containsKey(entry.key)) {
            nextBuckets.putAll(deep)
            changed = true
            continue
          }
        }
        let unitStart = lastUnitStartOf(lcpUnits, minOffset: pfxLen)
        if unitStart < lcpUnits.count {
          let vSub = bucketPickerByUnit(
            b, catKind: catKind, offset: unitStart, includeVowelSign: true)
          if shouldSplitBucketByVowel(vSub, minGroup: minPickerGroupMembers) {
            nextBuckets.putAll(vSub)
            changed = true
            continue
          }
        }
        let expandDominant =
          (totalBuckets == 1 && pinned.isEmpty) || b.count >= pickerDominantExpandSize
        if expandDominant && splitOff > pfxLen {
          let split = bucketPickerByUnit(
            b, catKind: catKind, offset: splitOff, includeVowelSign: false)
          if split.count > 1 {
            var useful = totalBuckets == 1
            if !useful {
              for sbEntry in split.entries {
                if sbEntry.value.count >= minPickerGroupMembers {
                  useful = true
                  break
                }
              }
            }
            if useful {
              nextBuckets.putAll(split)
              changed = true
              continue
            }
          }
        }
        nextBuckets[entry.key] = b
      }
      buckets = nextBuckets
      if !changed {
        break
      }
    }

    var folded: [SpacePrediction] = []
    folded.reserveCapacity(pool.count)
    var collapsedAny = false
    for entry in buckets.entries {
      if emitPickerGroupOrLeaves(
        entry.value, catKind: catKind, activePrefixLen: pfxLen, into: &folded)
      {
        collapsedAny = true
      }
    }
    if !collapsedAny {
      return items
    }
    if folded.count == 1 && folded[0].isPrefixGroup && pinned.isEmpty {
      let sole = folded[0]
      let deeper = foldPickerCategory(
        sole.groupMembers ?? [], catKind: catKind, activePrefix: sole.text)
      if deeper.count > 1 && deeper.count < items.count {
        return deeper
      }
      return items
    }
    var result: [SpacePrediction] = []
    result.reserveCapacity(pinned.count + folded.count)
    result.append(contentsOf: folded)
    result.sort(by: byPredScore)
    if !pinned.isEmpty {
      // Keep exact-match leaves (when drilled in) at the head; blend other pinned items by score.
      var exactHead: [SpacePrediction] = []
      for p in pinned {
        if !pfx.isEmpty && pickerBody(p, catKind: catKind) == pfx {
          exactHead.append(p)
        } else {
          result.append(p)
        }
      }
      result.sort(by: byPredScore)
      if !exactHead.isEmpty {
        exactHead.append(contentsOf: result)
        result = exactHead
      }
    }
    return result.count < items.count ? result : items
  }

  /// Finds the start index of the last unit inside `lcpUnits` at or after `minOffset`.
  private static func lastUnitStartOf(_ lcpUnits: [UInt16], minOffset: Int) -> Int {
    var pos = minOffset
    var lastStart = minOffset
    while pos < lcpUnits.count {
      lastStart = pos
      let next = nextPickerUnitEnd(lcpUnits, offset: pos, includeVowelSign: true)
      if next <= pos {
        break
      }
      pos = next
    }
    return lastStart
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

  private static func utf16Compare(_ a: String, _ b: String) -> Int {
    let au = Array(a.utf16)
    let bu = Array(b.utf16)
    let lim = min(au.count, bu.count)
    for i in 0..<lim {
      if au[i] != bu[i] {
        return au[i] < bu[i] ? -1 : 1
      }
    }
    if au.count != bu.count {
      return au.count < bu.count ? -1 : 1
    }
    return 0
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

    func containsKey(_ key: Key) -> Bool {
      return indexByKey[key] != nil
    }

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

    mutating func putAll(_ other: OrderedMap<Key, Value>) {
      for entry in other.entries {
        self[entry.key] = entry.value
      }
    }

    mutating func modify(_ key: Key, defaultValue: () -> Value, _ body: (inout Value) -> Void) {
      if let idx = indexByKey[key] {
        body(&entries[idx].value)
        return
      }
      let idx = entries.count
      indexByKey[key] = idx
      entries.append((key, defaultValue()))
      body(&entries[idx].value)
    }
  }
}
