import Foundation

/// Adaptive branching-point prefix tree for long glide candidate lists.
///
/// Keeps the top `pinnedTop` whole words directly tappable at the root so common hits remain one
/// tap, and folds the remaining tail into akshara-aligned `prefix ▸` (and nested `+mid ▸`) groups
/// whenever a family holds at least `minGroupSize` candidates. Dominant single groups are expanded
/// directly to their next real branching point so long shared stems (for example `പറയണമെ ▸`) do not
/// require stepping through one-letter folders.
///
/// All prefix lengths and substring offsets are measured in UTF-16 code units, matching Java
/// `String` indices and `MalayalamText.nextAksharaStep` verbatim.
/// Port of Android `GlideCandidateTree.java` (v1.65.13) with exact algorithmic parity.
enum GlideCandidateTree {
  static let minItemsToFold = 12
  static let pinnedTop = 4
  static let minGroupSize = 4
  private static let dominantMinSize = minGroupSize * 2
  private static let dominantPct = 48
  private static let maxUnsplitGroup = 16
  private static let maxExpandSteps = 6

  /// One tile inside the glide candidate pane: either a collapsible group or a finished leaf.
  struct Item: Equatable {
    /// Suffix appended to folded prefix-group folder chips (distinct from `..` continuations).
    static let groupSuffix = " \u{25B8}"

    let isGroup: Bool
    let label: String
    let groupPrefix: String?
    let count: Int
    let leaf: GlideDecoder.Candidate?

    private init(
      isGroup: Bool,
      label: String,
      groupPrefix: String?,
      count: Int,
      leaf: GlideDecoder.Candidate?
    ) {
      self.isGroup = isGroup
      self.label = label
      self.groupPrefix = groupPrefix
      self.count = count
      self.leaf = leaf
    }

    static func group(label: String, groupPrefix: String, count: Int) -> Item {
      return Item(isGroup: true, label: label, groupPrefix: groupPrefix, count: count, leaf: nil)
    }

    static func leaf(label: String, leaf: GlideDecoder.Candidate) -> Item {
      return Item(isGroup: false, label: label, groupPrefix: nil, count: 1, leaf: leaf)
    }
  }

  /// One rendered view of the picker at `activePrefix` (empty at root).
  struct ViewModel: Equatable {
    let activePrefix: String
    let folded: Bool
    let pinned: [Item]
    let items: [Item]

    init(activePrefix: String, folded: Bool, pinned: [Item], items: [Item]) {
      self.activePrefix = activePrefix
      self.folded = folded
      self.pinned = pinned
      self.items = items
    }
  }

  /// Builds the picker view for `candidates` at `activePrefix` (empty for root).
  static func build(
    _ candidates: [GlideDecoder.Candidate],
    activePrefix: String = "",
    attachMode: Bool = false
  ) -> ViewModel {
    if candidates.isEmpty {
      return ViewModel(activePrefix: activePrefix, folded: false, pinned: [], items: [])
    }
    if activePrefix.isEmpty {
      if candidates.count < minItemsToFold {
        return ViewModel(
          activePrefix: "",
          folded: false,
          pinned: [],
          items: flatLeaves(candidates, activePrefix: "", attachMode: attachMode)
        )
      }
      let pinCount = min(pinnedTop, candidates.count)
      var pinned: [Item] = []
      pinned.reserveCapacity(pinCount)
      for i in 0..<pinCount {
        let c = candidates[i]
        pinned.append(
          Item.leaf(label: formatLeaf(c.text, activePrefix: "", attachMode: attachMode), leaf: c))
      }
      let tail = Array(candidates[pinCount..<candidates.count])
      let tailItems = buildFolded(tail, activePrefix: "", attachMode: attachMode)
      var groupCount = 0
      var groupedItems = 0
      for it in tailItems where it.isGroup {
        groupCount += 1
        groupedItems += it.count
      }
      if groupCount < 2 && groupedItems < minGroupSize * 2 {
        return ViewModel(
          activePrefix: "",
          folded: false,
          pinned: [],
          items: flatLeaves(candidates, activePrefix: "", attachMode: attachMode)
        )
      }
      return ViewModel(activePrefix: "", folded: true, pinned: pinned, items: tailItems)
    }

    var matching: [GlideDecoder.Candidate] = []
    matching.reserveCapacity(candidates.count)
    for c in candidates {
      if startsWithAksharaPrefix(c.text, prefix: activePrefix) {
        matching.append(c)
      }
    }
    let items = buildFolded(matching, activePrefix: activePrefix, attachMode: attachMode)
    let hasGroup = items.contains { $0.isGroup }
    return ViewModel(activePrefix: activePrefix, folded: hasGroup, pinned: [], items: items)
  }

  /// Alias of `build(_:activePrefix:attachMode:)` for callers expecting `buildViewModel`.
  static func buildViewModel(
    _ candidates: [GlideDecoder.Candidate],
    activePrefix: String = "",
    attachMode: Bool = false
  ) -> ViewModel {
    return build(candidates, activePrefix: activePrefix, attachMode: attachMode)
  }

  /// True when `text` starts with `prefix` at an exact akshara boundary (never matching
  /// `പറയാനേ` or `പറയ്യാനെ` under `പറയ`, which would strand a combining mark).
  static func startsWithAksharaPrefix(_ text: String, prefix: String) -> Bool {
    let textUnits = Array(text.utf16)
    let prefixUnits = Array(prefix.utf16)
    return startsWithAksharaPrefix(textUnits, prefixUnits)
  }

  private static func startsWithAksharaPrefix(_ textUnits: [UInt16], _ prefixUnits: [UInt16])
    -> Bool
  {
    if !utf16StartsWith(textUnits, prefixUnits) {
      return false
    }
    if prefixUnits.isEmpty || textUnits.count == prefixUnits.count {
      return true
    }
    let next = textUnits[prefixUnits.count]
    return !MalayalamText.isVowelOrTrailingMark(next)
      && next != 0x0D4D
      && next != 0x200C
      && next != 0x200D
  }

  /// Merges existing candidates matching `prefix` with newly re-decoded tail candidates,
  /// preserving existing rank order first and appending novel completions without duplicates.
  static func mergeForPrefix(
    existing: [GlideDecoder.Candidate],
    redecoded: [GlideDecoder.Candidate],
    prefix: String
  ) -> [GlideDecoder.Candidate] {
    let prefixUnits = Array(prefix.utf16)
    var out: [GlideDecoder.Candidate] = []
    out.reserveCapacity(32)
    var seen = Set<String>(minimumCapacity: 48)
    for c in existing {
      if startsWithAksharaPrefix(Array(c.text.utf16), prefixUnits) && seen.insert(dedupKey(c)).inserted {
        out.append(c)
      }
    }
    for c in redecoded {
      if startsWithAksharaPrefix(Array(c.text.utf16), prefixUnits) && seen.insert(dedupKey(c)).inserted {
        out.append(c)
      }
    }
    return out
  }

  /// Longest common prefix across `list`, aligned strictly to akshara boundaries.
  static func aksharaLcp(_ list: [GlideDecoder.Candidate]) -> String {
    if list.isEmpty {
      return ""
    }
    let allUnits: [[UInt16]] = list.map { Array($0.text.utf16) }
    let first = allUnits[0]
    var pos = 0
    while pos < first.count {
      let step = max(1, MalayalamText.nextAksharaStep(first, start: pos))
      let end = min(first.count, pos + step)
      var allMatch = true
      for i in 1..<allUnits.count {
        let other = allUnits[i]
        if other.count < end || !utf16RegionMatches(other, pos, first, pos, end - pos) {
          allMatch = false
          break
        }
        if MalayalamText.nextAksharaStep(other, start: pos) != end - pos {
          allMatch = false
          break
        }
      }
      if !allMatch {
        break
      }
      pos = end
    }
    return utf16String(first, 0, pos)
  }

  private static func dedupKey(_ c: GlideDecoder.Candidate) -> String {
    return c.deleteLeft == 0 ? c.text : "\(c.deleteLeft)\u{0000}\(c.text)"
  }

  private static func flatLeaves(
    _ list: [GlideDecoder.Candidate],
    activePrefix: String,
    attachMode: Bool
  ) -> [Item] {
    var out: [Item] = []
    out.reserveCapacity(list.count)
    for c in list {
      out.append(
        Item.leaf(
          label: formatLeaf(c.text, activePrefix: activePrefix, attachMode: attachMode),
          leaf: c
        )
      )
    }
    return out
  }

  private static func buildFolded(
    _ pool: [GlideDecoder.Candidate],
    activePrefix: String,
    attachMode: Bool
  ) -> [Item] {
    let prefixUnits = Array(activePrefix.utf16)
    let prefixLen = prefixUnits.count
    var exact: [GlideDecoder.Candidate] = []
    var latin: [GlideDecoder.Candidate] = []
    var ml: [GlideDecoder.Candidate] = []
    ml.reserveCapacity(pool.count)
    for c in pool {
      let textUnits = Array(c.text.utf16)
      if !startsWithAksharaPrefix(textUnits, prefixUnits) {
        continue
      }
      if textUnits.count == prefixLen {
        exact.append(c)
      } else if isLatin(textUnits) {
        latin.append(c)
      } else {
        ml.append(c)
      }
    }

    var buckets = bucketByNextAkshara(ml, offset: prefixLen)
    for _ in 0..<maxExpandSteps {
      if buckets.isEmpty {
        break
      }
      var domKey: String? = nil
      var domSize = 0
      for entry in buckets.entries {
        let sz = entry.value.count
        if sz > domSize {
          domSize = sz
          domKey = entry.key
        }
      }
      guard let domKey, let domList = buckets[domKey] else {
        break
      }
      let singleBucket = buckets.count == 1 && domSize >= 2
      let dominant =
        domSize >= maxUnsplitGroup
        || (domSize >= dominantMinSize && domSize * 100 >= ml.count * dominantPct)
      if !singleBucket && !dominant {
        break
      }
      let lcp = aksharaLcp(domList)
      let split = bucketByNextAkshara(domList, offset: lcp.utf16.count)
      if split.count <= 1 {
        break
      }
      var rebuilt = OrderedMap<String, [GlideDecoder.Candidate]>()
      for entry in buckets.entries {
        if entry.key == domKey {
          rebuilt.putAll(split)
        } else {
          rebuilt[entry.key] = entry.value
        }
      }
      buckets = rebuilt
    }

    var out: [Item] = []
    out.reserveCapacity(exact.count + buckets.count + latin.count)
    for c in exact {
      out.append(Item.leaf(label: formatLeaf(c.text, activePrefix: "", attachMode: attachMode), leaf: c))
    }
    for c in latin {
      out.append(
        Item.leaf(
          label: formatLeaf(c.text, activePrefix: activePrefix, attachMode: attachMode),
          leaf: c
        )
      )
    }
    for entry in buckets.entries {
      let b = entry.value
      if b.count >= minGroupSize {
        let gp = aksharaLcp(b)
        let gpUnits = Array(gp.utf16)
        if gpUnits.count > prefixLen {
          let label: String
          if prefixLen == 0 {
            label = (attachMode ? ("+" + gp) : gp) + Item.groupSuffix
          } else {
            label = "+" + utf16String(gpUnits, prefixLen, gpUnits.count) + Item.groupSuffix
          }
          out.append(Item.group(label: label, groupPrefix: gp, count: b.count))
          continue
        }
      }
      for c in b {
        out.append(
          Item.leaf(
            label: formatLeaf(c.text, activePrefix: activePrefix, attachMode: attachMode),
            leaf: c
          )
        )
      }
    }
    return out
  }

  private static func bucketByNextAkshara(
    _ list: [GlideDecoder.Candidate],
    offset: Int
  ) -> OrderedMap<String, [GlideDecoder.Candidate]> {
    var map = OrderedMap<String, [GlideDecoder.Candidate]>()
    for c in list {
      let units = Array(c.text.utf16)
      let key: String
      if units.count <= offset {
        key = c.text + "\u{0000}"
      } else {
        let step = max(1, MalayalamText.nextAksharaStep(units, start: offset))
        key = utf16String(units, 0, min(units.count, offset + step))
      }
      map.modify(key, defaultValue: { [] }) { $0.append(c) }
    }
    return map
  }

  private static func formatLeaf(_ text: String, activePrefix: String, attachMode: Bool) -> String {
    if activePrefix.isEmpty {
      return attachMode ? ("+" + text) : text
    }
    let textUnits = Array(text.utf16)
    let prefixLen = activePrefix.utf16.count
    if textUnits.count <= prefixLen {
      return text
    }
    return "+" + utf16String(textUnits, prefixLen, textUnits.count)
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

  private static func utf16RegionMatches(
    _ a: [UInt16], _ aOff: Int, _ b: [UInt16], _ bOff: Int, _ len: Int
  ) -> Bool {
    if aOff < 0 || bOff < 0 || aOff + len > a.count || bOff + len > b.count {
      return false
    }
    for i in 0..<len {
      if a[aOff + i] != b[bOff + i] {
        return false
      }
    }
    return true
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
