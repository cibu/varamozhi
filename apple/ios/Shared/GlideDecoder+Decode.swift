import Foundation

extension GlideDecoder {
  // MARK: - Join-Odds, Spelling, Long-List & Equalizer Constants

  private static let joinUsual: Float = -0.5
  private static let joinCostWeight: Float = 0.45
  private static let joinEnded: Float = 0.18
  private static let joinLetter: Float = 0.39
  private static let joinSentence: Float = 0.35
  private static let joinVowel: Float = 0.96
  private static let joinWholeWord: Float = 0.91
  private static let joinOverGrammar: Float = 0.84
  private static let joinUnfinished: Float = 1.5
  private static let uncommon16 = 180
  private static let joinAgain: Float = 1.8
  private static let modeClear: Float = 1.25
  private static let modeSure: Float = 9.0

  private static let spellingPool = 10
  private static let spellingReach16 = 72
  private static let spellingWeight: Float = 0.2
  private static let spellingLetter16: Float = 3.4

  private static let sKey: UInt8 = UInt8(ascii: "s") - 97
  private static let owner16 = 48
  private static let rareWord16 = 8
  private static let rareName16 = 32
  private static let maxListWord = 24

  static let borrowed16 = 30
  private static let spellingsWindow16 = 96
  private static let likely16 = 340

  private static let maxEqualizerGroups = 40
  private static let maxEqualizerStrokeFit16 = 480
  private static let maxEqualizerLexFullScan = 1024
  private static let maxEqualizerLexOnsetScan = 256

  // MARK: - Stroke Preparation

  func prepareStroke(_ xs: [Float], _ ys: [Float], _ ms: [Int64]?, _ count: Int) -> Stroke? {
    guard let reader = swipeReader, count >= 2, xs.count >= count, ys.count >= count else {
      return nil
    }
    var travelled: Float = 0
    for i in 1..<count {
      travelled += Self.dist(xs[i] - xs[i - 1], ys[i] - ys[i - 1])
    }
    if !(travelled >= Self.minStroke && travelled < Self.longestStroke) {
      return nil
    }
    let reading = reader.read(
      xs: xs, ys: ys, ms: ms, count: count, keyX: keyX, keyY: keyY, keyValid: keyValid)
    let s = Stroke(read: reading)
    s.startCount = likeliestKeys(reading.opens, into: &s.startKeys)
    s.endCount = likeliestKeys(reading.closes, into: &s.endKeys)
    findMoments(s)
    return s
  }

  private func likeliestKeys(_ chance: [Float], into keys: inout [Int]) -> Int {
    var n = 0
    var used = 0
    while n < keys.count {
      var best = -1
      for k in 0..<26 {
        if keyValid[k] && ((used >> k) & 1) == 0 && (best < 0 || chance[k] > chance[best]) {
          best = k
        }
      }
      if best < 0 || (n > 0 && chance[best] < Self.edgeKeyMin) {
        break
      }
      used |= 1 << best
      keys[n] = best
      n += 1
    }
    return n
  }

  private func findMoments(_ s: Stroke) {
    let r = s.read
    var t = 0
    while t < r.steps && s.moments < Self.maxMoments {
      if r.meant(t) < Self.momentMin && s.moments > 0 && t < r.steps - 1 {
        t += 1
        continue
      }
      let from = t
      var letters: Float = 0
      while t < r.steps
        && (t == from
          || (r.meant(t) >= Self.momentMin && r.agreement(t - 1, t) >= Self.momentAgree))
      {
        letters += r.meant(t)
        t += 1
      }
      if letters <= Self.momentLetters {
        Self.addMoment(s, from: from, to: t)
      } else {
        var step = from
        while step < t && s.moments < Self.maxMoments {
          Self.addMoment(s, from: step, to: step + 1)
          step += 1
        }
      }
    }
    if s.moments >= 2 {
      Self.setEdge(s, moment: 0, keys: s.startKeys, count: s.startCount, chance: r.opens)
      Self.setEdge(s, moment: s.moments - 1, keys: s.endKeys, count: s.endCount, chance: r.closes)
    }
  }

  private static func addMoment(_ s: Stroke, from: Int, to: Int) {
    var unmeant = [Float](repeating: 1.0, count: 26)
    var nothing: Float = 1.0
    for t in from..<to {
      for k in 0..<26 {
        unmeant[k] *= 1.0 - s.read.chance(t, k)
      }
      nothing *= 1.0 - s.read.meant(t)
    }
    let n = s.moments
    s.skipCost[n] = natCost16(Double(nothing))
    s.letterCount[n] = 0
    for k in 0..<26 {
      let cost = natCost16(Double(1.0 - unmeant[k]))
      if cost <= momentLetterMax16 {
        insertLetter(s, moment: n, key: k, cost: cost)
      }
    }
    if s.letterCount[n] > 0 {
      s.moments += 1
    }
  }

  private static func insertLetter(_ s: Stroke, moment: Int, key: Int, cost: Int) {
    var n = s.letterCount[moment]
    var at = n
    while at > 0 && s.letterCost[moment][at - 1] > cost {
      at -= 1
    }
    if at >= s.letterKey[moment].count { return }
    n = min(n + 1, s.letterKey[moment].count)
    var i = n - 1
    while i > at {
      s.letterKey[moment][i] = s.letterKey[moment][i - 1]
      s.letterCost[moment][i] = s.letterCost[moment][i - 1]
      i -= 1
    }
    s.letterKey[moment][at] = key
    s.letterCost[moment][at] = cost
    s.letterCount[moment] = n
  }

  private static func setEdge(
    _ s: Stroke, moment: Int, keys: [Int], count: Int, chance: [Float]
  ) {
    s.letterCount[moment] = 0
    for i in 0..<count {
      insertLetter(s, moment: moment, key: keys[i], cost: natCost16(Double(min(Float(1.0), chance[keys[i]]))))
    }
  }

  private static func natCost16(_ chance: Double) -> Int {
    Int(-16.0 * log(chance + 1e-6))
  }

  // MARK: - Main Glide Decode Entry Points

  /// Convenience overload preserving compatibility with legacy callers without timestamps.
  func decode(
    xs: [Float],
    ys: [Float],
    startChar: Character? = nil,
    endChar: Character? = nil,
    left: String,
    chunking: Bool,
    maxResults: Int
  ) -> Result {
    _ = startChar
    _ = endChar
    return decode(
      xs: xs,
      ys: ys,
      ms: nil,
      count: min(xs.count, ys.count),
      left: left,
      chunking: chunking,
      maxResults: maxResults,
      preview: nil
    )
  }

  /// Decodes one stroke into `space` (new word) and `join` (continuation) candidate lists.
  func decode(
    xs: [Float],
    ys: [Float],
    ms: [Int64]?,
    count: Int,
    left: String?,
    chunking: Bool,
    maxResults: Int,
    preview: String? = nil
  ) -> Result {
    guard maxResults > 0, let s = prepareStroke(xs, ys, ms, count) else {
      return .empty
    }

    let leftText = cleanLeft(left)
    let canJoin = !leftText.isEmpty
    let hasPersonal = !personal.words.isEmpty
    let hasRichPersonal = !personal.isEmpty

    var spaceMap: [String: Scored] = [:]
    spaceMap.reserveCapacity(64)
    var joinMap: [String: Scored] = [:]
    joinMap.reserveCapacity(64)

    // 1. Known words: whole words first so the best sets the pruning threshold for inflections.
    var known: [Scored] = []
    known.reserveCapacity(64)
    for si in 0..<s.startCount {
      walkWords(s, startIdx: s.startKeys[si], out: &known, requiredPrefix: nil, endings: false)
      if hasPersonal {
        scorePersonal(s, s.startKeys[si], &known)
      }
    }
    findInAnySpelling(s, out: &known, requiredPrefix: nil)
    for si in 0..<s.startCount {
      if interrupted { return .empty }
      let from = s.startKeys[si]
      walkWords(s, startIdx: from, out: &known, requiredPrefix: nil, endings: true)
      scoreStemSuffix(s, startIdx: from, out: &known, requiredPrefix: nil)
      scoreModalVerbForms(s, startIdx: from, out: &known, requiredPrefix: nil)
      scoreNameParts(s, startIdx: from, out: &known)
    }
    if hasPersonal {
      preferPersonal(&known)
    }
    for sc in known {
      Self.putBetter(&spaceMap, sc)
    }
    scoreAbbreviations(s, spaceMap: &spaceMap)

    // 2. Every reading of the keys the stroke turned on, as a new word.
    var spaceReadings: [Reading] = []
    spaceReadings.reserveCapacity(Self.maxReadings)
    let start = Hyp()
    start.state = Self.stStart
    let seeds = [start]
    beamSearch(s, seeds, &spaceReadings)
    addSpaceReadings(s, spaceReadings, hasPersonal: hasPersonal, spaceMap: &spaceMap)
    if interrupted { return .empty }

    // 2b. Wide prefix-anchored pass for long out-of-lexicon strokes (e.g. ചിറാപുഞ്ചി).
    if s.read.plain.utf16.count >= Self.longStrokeLetters
      && !Self.hasKnownLeader(spaceMap)
      && !spaceReadings.isEmpty
    {
      let leadText = spaceReadings[0].text
      let firstStep = MalayalamText.nextAksharaStep(leadText, start: 0)
      let widerSeeds: [Hyp] =
        (firstStep > 0 && firstStep < leadText.utf16.count)
        ? matchPrefixSeeds(s, baseSeeds: seeds, prefix: Self.utf16Sub(leadText, 0, firstStep))
        : []
      if !widerSeeds.isEmpty {
        var wideReadings: [Reading] = []
        wideReadings.reserveCapacity(Self.maxReadings)
        beamSearch(s, widerSeeds, &wideReadings, wide: true)
        addSpaceReadings(s, wideReadings, hasPersonal: hasPersonal, spaceMap: &spaceMap)
      }
    }

    // 2c. Calibrate L2 stem+suffix forms and blend SWNG marginal into unlisted beam readings.
    var calSwBuf = [Int](repeating: 0, count: 32)
    var l2AdjCache: [String: Int]? = nil
    if !spaceMap.isEmpty {
      var preList = Array(spaceMap.values)
      preList.sort(by: Self.byCost)
      let lim = min(Self.rescorePool, preList.count)
      for i in 0..<lim {
        let sc = preList[i]
        let prior0 = sc.cost - sc.fit
        if !sc.known && sc.text.utf16.count >= Self.oovSwMinLen {
          let cLen = wordPieces.split(sc.text, into: &calSwBuf, at: 0)
          if cLen > 0 {
            let sm = wordPieces.cost(pieces: calSwBuf, count: cLen)
            let charLm = lmCostOfText(0, sc.text) + endCost(sc.text, histOf(sc.text, sc.text.utf16.count))
            let newPrior = (Self.oovLmNum * charLm + Self.oovSmNum * sm) / 100 + Self.oovBias16
            sc.cost += (newPrior - prior0)
          }
        } else if sc.l2Only && findWord(sc.text) < 0 {
          let adj = l2CalibrationAdj(sc.text, prior0, &calSwBuf)
          sc.cost += adj
          if l2AdjCache == nil { l2AdjCache = [:] }
          l2AdjCache![sc.text] = adj
        }
      }
    }

    // 3. The same stroke as a continuation of the text before the cursor.
    if canJoin {
      let kept0 = leftText
      let kept1 = Self.utf16Sub(leftText, 0, leftText.utf16.count - 1)
      let kept = [kept0, kept1]
      let keptMass = [prefixMass(kept0, ""), prefixMass(kept1, "")]
      var joinReadings: [Reading] = []
      joinReadings.reserveCapacity(Self.maxReadings)
      beamSearch(s, joinSeeds(leftText), &joinReadings)
      for r in joinReadings {
        var fit = readCost(r.keys, r.keys.count, s)
        if fit < 0 { continue }
        fit += r.pen
        if fit > Self.rejectFit16 { continue }
        let del = r.deleteLeft
        joinBacked = false
        var prior = joinPrior(leftText, del, kept[del], keptMass[del], r.text, r.lm)
        if hasPersonal {
          prior = min(prior, personalJoinCost(kept[del], r.text))
        }
        if !personal.clusters.isEmpty {
          prior -= personalClusterBonus(r.text)
        }
        let rLen = r.text.utf16.count
        if !joinBacked && r.lm > Self.lmJunkPerChar16 * (rLen + 1) + (rLen == 1 ? 32 : 0) {
          continue
        }
        Self.putBetter(&joinMap, Scored(r.text, del, fit, prior, joinBacked, r.keys))
      }
      known.sort(by: Self.byCost)
      let histLeft = histOf(leftText, leftText.utf16.count)
      var taken = 0
      for k in known {
        if taken >= 32 { break }
        let first = Self.utf16CharAt(k.text, 0)
        if first >= 0x0D05 && first <= 0x0D14 { continue }
        taken += 1
        var own = k.cost - k.fit
        if k.l2Only && spaceMap[k.text] !== k && findWord(k.text) < 0 {
          if let cachedAdj = l2AdjCache?[k.text] {
            own += cachedAdj
          } else {
            own += l2CalibrationAdj(k.text, own, &calSwBuf)
          }
        }
        let lm = lmCostOfText(histLeft, k.text)
        joinBacked = false
        var prior = joinPrior(leftText, 0, kept[0], keptMass[0], k.text, lm)
        prior = min(prior, own + Self.compound16)
        if hasPersonal {
          prior = min(prior, personalJoinCost(kept[0], k.text))
        }
        Self.putBetter(&joinMap, Scored(k.text, 0, k.fit, prior, true, k.keys))
      }
    }

    // 4. Sentence context and owner's personal patterns.
    let before = extractPrevWords(left, dropTrailingIncomplete: false)
    let beforeLast = canJoin ? extractPrevWords(left, dropTrailingIncomplete: true) : []
    let first = FirstWords.isNext(left)
    weighWords(spaceMap.values, before: before, first: first)
    weighEndings(joinMap.values, left: leftText, before: beforeLast)
    if hasRichPersonal {
      preferOwnWords(spaceMap.values, last: Self.lastOf(before))
      preferOwnEndings(joinMap.values, left: leftText, last: Self.lastOf(beforeLast))
    }

    if interrupted { return .empty }
    var spaceList = Self.rank(spaceMap, maxResults: maxResults)
    let joinList = Self.rank(joinMap, maxResults: maxResults)
    spellOut(s, spaceList)
    spellOut(s, joinList)
    weighSpelling(&spaceList)

    let lean = leanAfter(left)
    let english = scoreEnglish(
      s,
      lean: lean,
      previous: first ? FirstWords.nothing : Self.previousLatinWordForBigram(left),
      preview: preview,
      malayalam: spaceList.isEmpty ? FormChooser.none : spaceList[0].cost
    )
    if spaceList.isEmpty && joinList.isEmpty {
      return onlyEnglish(s, left: left, leftText: leftText, english: english, lean: lean)
    }

    var words: [Scored] = []
    words.reserveCapacity(spaceList.count + english.count)
    words.append(contentsOf: spaceList)
    words.append(contentsOf: english)
    words.sort(by: Self.byCost)

    var preferJoin = words.isEmpty
    var modeOdds: Float = Self.modeSure
    var inOtherLetters: Scored? = nil
    if !words.isEmpty {
      if !joinList.isEmpty {
        var ended = wordEndProbability(leftText)
        if hasPersonal && personalPrefixCost(leftText, "") >= 0 {
          ended = personalExact ? max(ended, 0.5) : min(ended, 0.25)
        }
        let odds = joinOdds(
          left: leftText,
          before: beforeLast,
          join: joinList[0],
          word: words[0],
          ended: ended,
          chunking: chunking
        )
        preferJoin = odds > 0
        modeOdds = abs(odds)
      }
      preferUnwrittenVowel(&words)
      inOtherLetters = putInUsualLetters(&words, lean: lean)
    }

    let winners = preferJoin ? joinList : words
    let best = winners[0]
    let margin = winners.count >= 2 ? (winners[1].cost - best.cost) : 999
    let autoAccept = best.fit <= Self.autoAcceptMaxFit16
      && modeOdds >= Self.modeClear
      && best.known
      && best.keys != nil
      && (preferJoin
        ? (best.keys!.count >= Self.autoAcceptMinKeys && margin >= Self.autoAcceptMinMargin16)
        : (Self.shareOfBest(words, same: inOtherLetters) >= Self.autoAcceptShare))

    var newWords: [Candidate] = []
    newWords.reserveCapacity(words.count)
    for word in words {
      newWords.append(Candidate(text: word.text, deleteLeft: 0, attach: false, keys: Self.keyLetters(word.keys)))
    }
    if !preferJoin {
      addPlainMozhiReading(s, words: &newWords, lean: lean, bestFit16: best.fit)
      Self.bringUpEnglish(&newWords)
    }
    addGlideReadings(&newWords, lean: lean)
    pairLoanEnglishTwins(&newWords, lean: lean)

    var malayalamJoined: String? = nil
    if preferJoin && joinList[0].known && joinList[0].cost <= 200 {
      malayalamJoined = Self.joined(leftText, joinList[0])
    }
    let wordJoin = buildWordJoin(
      s,
      left: left,
      leftMl: leftText,
      strongMlJoined: malayalamJoined,
      spaceEnglish: english,
      newWords: words
    )
    var joins: [Candidate] = []
    joins.reserveCapacity(joinList.count + 2)
    if let wordJoin = wordJoin {
      joins.append(contentsOf: wordJoin.candidates)
      if wordJoin.autoJoin && !joins.isEmpty {
        Self.appendUniqueJoinCandidates(&joins, joinList)
        return Result(
          space: newWords,
          join: joins,
          preferJoin: true,
          autoAccept: true,
          bestKnown: true,
          bestFit16: wordJoin.fit16,
          bestMargin16: 999,
          bestKeyLen: joins[0].keys.utf16.count,
          chance: 1.0
        )
      }
    }
    Self.appendUniqueJoinCandidates(&joins, joinList)
    return Result(
      space: newWords,
      join: joins,
      preferJoin: preferJoin,
      autoAccept: autoAccept,
      bestKnown: best.known,
      bestFit16: best.fit,
      bestMargin16: margin,
      bestKeyLen: best.keys?.count ?? 0,
      chance: Self.shareOfBest(winners, same: inOtherLetters) / (1.0 + exp(-modeOdds))
    )
  }

  /// Two-stage tail re-decoding: locks `prefix` at the front of the stroke and dedicates the full
  /// beam exclusively to the remaining tail.
  func decodeWithPrefix(
    xs: [Float],
    ys: [Float],
    ms: [Int64]?,
    count: Int,
    left: String?,
    attachMode: Bool,
    prefix: String?,
    maxResults: Int
  ) -> [Candidate] {
    guard count >= 2, maxResults > 0, let prefix = prefix, !prefix.isEmpty else {
      return []
    }
    guard let s = prepareStroke(xs, ys, ms, count) else { return [] }
    let leftText = attachMode ? cleanLeft(left) : ""
    if attachMode && leftText.isEmpty { return [] }
    let hasPersonal = !personal.words.isEmpty
    var map: [String: Scored] = [:]
    map.reserveCapacity(48)

    if !attachMode {
      var known: [Scored] = []
      known.reserveCapacity(32)
      for si in 0..<s.startCount {
        let from = s.startKeys[si]
        walkWords(s, startIdx: from, out: &known, requiredPrefix: prefix, endings: false)
        walkWords(s, startIdx: from, out: &known, requiredPrefix: prefix, endings: true)
        scoreStemSuffix(s, startIdx: from, out: &known, requiredPrefix: prefix)
        scoreModalVerbForms(s, startIdx: from, out: &known, requiredPrefix: prefix)
        if hasPersonal {
          scorePersonal(s, from, &known)
        }
      }
      findInAnySpelling(s, out: &known, requiredPrefix: prefix)
      if hasPersonal {
        preferPersonal(&known)
      }
      for sc in known {
        if GlideCandidateTree.startsWithAksharaPrefix(sc.text, prefix: prefix) {
          Self.putBetter(&map, sc)
        }
      }
    }

    let baseSeeds: [Hyp]
    if attachMode {
      baseSeeds = joinSeeds(leftText)
    } else {
      let start = Hyp()
      start.state = Self.stStart
      baseSeeds = [start]
    }
    let lockedSeeds = matchPrefixSeeds(s, baseSeeds: baseSeeds, prefix: prefix)
    if !lockedSeeds.isEmpty {
      var readings: [Reading] = []
      readings.reserveCapacity(Self.maxReadings * 2)
      beamSearch(s, lockedSeeds, &readings, wide: true)
      let kept: [String] = attachMode
        ? [leftText, Self.utf16Sub(leftText, 0, leftText.utf16.count - 1)]
        : []
      let keptMass: [Double] = attachMode
        ? [prefixMass(kept[0], ""), prefixMass(kept[1], "")]
        : []
      for r in readings {
        if !GlideCandidateTree.startsWithAksharaPrefix(r.text, prefix: prefix) { continue }
        var fit = readCost(r.keys, r.keys.count, s)
        if fit < 0 { continue }
        fit += r.pen
        if fit > Self.rejectFit16 + 48 { continue }
        var prior: Int
        var backed: Bool
        if attachMode {
          let del = r.deleteLeft
          joinBacked = false
          prior = joinPrior(leftText, del, kept[del], keptMass[del], r.text, r.lm)
          if hasPersonal {
            prior = min(prior, personalJoinCost(kept[del], r.text))
          }
          backed = joinBacked
        } else {
          prior = Self.oov16 + r.lm + r.endPen
          let wordIdx = findWord(r.text)
          if wordIdx >= 0 {
            let wc = Int(wCost[wordIdx])
              + (Self.canonicalChilluLOrNull(r.text) != nil ? Self.brokenChilluLPen16 : 0)
            prior = min(prior, wc)
          }
          let l2 = knownFormCost(r.text)
          if l2 >= 0 { prior = min(prior, l2) }
          backed = wordIdx >= 0 || l2 >= 0
          let rUnits = Array(r.text.utf16)
          if !backed && !rUnits.isEmpty && rUnits[rUnits.count - 1] != Self.virama {
            let mass = aksharaPrefixMass(r.text, "")
            if mass > 0 {
              prior = min(prior, Self.cost16(mass) + Self.chunk16)
              backed = true
            }
          }
          if hasPersonal {
            let own = personalPrefixCost(r.text, "")
            if own >= 0 {
              prior = min(prior, own + (personalExact ? 0 : Self.chunk16))
              backed = true
            }
          }
        }
        if !personal.clusters.isEmpty {
          prior -= personalClusterBonus(r.text)
        }
        let rLen = r.text.utf16.count
        if !backed
          && r.lm + (attachMode ? 0 : r.endPen)
            > Self.lmJunkPerChar16 * (rLen + 1) + Self.fragment16 + 32
        {
          continue
        }
        Self.putBetter(&map, Scored(r.text, r.deleteLeft, fit, prior, backed, r.keys))
      }
    }

    let ranked = Self.rank(map, maxResults: maxResults)
    if ranked.isEmpty { return [] }
    spellOut(s, ranked)
    var out: [Candidate] = []
    out.reserveCapacity(ranked.count)
    for sc in ranked {
      out.append(Candidate(
        text: sc.text,
        deleteLeft: attachMode ? sc.deleteLeft : 0,
        attach: attachMode,
        keys: Self.keyLetters(sc.keys)
      ))
    }
    return out
  }

  /// Moves an existing reading of the winning stroke to the front when `priority` is `.mozhi` or
  /// `.natural`, without changing auto-accept or join decisions.
  func prioritizeGlide(
    _ result: Result, preview: String?, priority: TypingPriority
  ) -> Result {
    if priority == .auto || result.preferJoin || result.space.count < 2 {
      return result
    }
    let words = result.space
    let top = words[0]
    var spelling: String? = nil
    let scanLim = min(words.count - 1, max(2, top.inlineReadings))
    for i in 0...scanLim {
      let candidate = words[i].text
      let matchesPreview = preview != nil && Self.asciiLowerCase(candidate) == Self.asciiLowerCase(preview!)
      if FormChooser.isLatin(candidate)
        && (i <= top.inlineReadings || (!result.autoAccept && matchesPreview))
      {
        spelling = Self.toPureAsciiLower(candidate)
        break
      }
    }
    var target: String? = nil
    if priority == .mozhi, let reader = mozhiReader {
      if let sp = spelling {
        target = reader.read(sp)
      } else if let prev = preview, top.keys == prev {
        let literal = reader.read(prev)
        if knownWordCost(literal) <= Self.knownFormMax16 {
          target = literal
        }
      }
    } else if priority == .natural {
      target = spelling.flatMap { naturalSpelling($0) }
      if target == nil && FormChooser.isLatin(top.text) {
        for word in words {
          if !FormChooser.isLatin(word.text) {
            target = word.text
            break
          }
        }
      }
    }
    guard let target = target, top.text != target else {
      return result
    }
    for i in 1..<words.count {
      let preferred = words[i]
      if preferred.text == target {
        var ordered = words
        ordered.remove(at: i)
        ordered.insert(
          Candidate(
            text: preferred.text,
            deleteLeft: 0,
            attach: false,
            keys: preferred.keys,
            inlineReadings: max(top.inlineReadings, min(i, 4))
          ),
          at: 0
        )
        return Result(
          space: ordered,
          join: result.join,
          preferJoin: false,
          autoAccept: result.autoAccept,
          bestKnown: result.bestKnown,
          bestFit16: result.bestFit16,
          bestMargin16: result.bestMargin16,
          bestKeyLen: result.bestKeyLen,
          chance: result.chance
        )
      }
    }
    return result
  }

  // MARK: - Prefix-Locked Seed Matching

  private func matchPrefixSeeds(_ s: Stroke, baseSeeds: [Hyp], prefix: String) -> [Hyp] {
    let pLen = prefix.utf16.count
    let n = s.moments
    if n <= 0 || pLen <= 0 || baseSeeds.isEmpty { return [] }
    nextSeq = baseSeeds.count
    var frontier: [Hyp] = []
    var frontierMatched: [Int] = []
    for i in 0..<baseSeeds.count {
      let seed = baseSeeds[i]
      if Self.utf16StartsWith(prefix, seed.ml) {
        seed.seq = i
        frontier.append(seed)
        frontierMatched.append(seed.ml.utf16.count)
      }
    }
    var done: [Hyp] = []
    let maxSteps = pLen * 2 + 4
    for _ in 0..<maxSteps {
      if frontier.isEmpty { break }
      var next: [Hyp] = []
      var nextMatched: [Int] = []
      for fi in 0..<frontier.count {
        let h = frontier[fi]
        let matched = frontierMatched[fi]
        if matched == pLen {
          if h.state != Self.stOnset {
            done.append(h)
            continue
          }
          expandPrefixUnitType(s, h, Self.uVsign, prefix, matched, &next, &nextMatched)
          continue
        }
        let state = h.state
        for type in 0..<Self.uTypes {
          let allowed: Bool
          switch state {
          case Self.stStart: allowed = (type == Self.uOnset || type == Self.uVindep)
          case Self.stOnset: allowed = (type == Self.uVsign || (type == Self.uVfinal && h.unit >= 0))
          case Self.stVowel: allowed = (type == Self.uOnset || type == Self.uCoda)
          case Self.stCoda, Self.stJoinVirama: allowed = (type == Self.uOnset)
          case Self.stNeedSign: allowed = (type == Self.uVsign)
          case Self.stAfterM: allowed = (type == Self.uOnset)
          default: allowed = false
          }
          if allowed {
            expandPrefixUnitType(s, h, type, prefix, matched, &next, &nextMatched)
          }
        }
      }
      if next.isEmpty { break }
      var order = Array(0..<next.count)
      order.sort { Self.hypByCost(next[$0], next[$1]) }
      var pruned: [Hyp] = []
      var prunedMatched: [Int] = []
      for idx in order {
        if pruned.count >= 32 { break }
        let h = next[idx]
        let m = nextMatched[idx]
        var dup = false
        for j in 0..<pruned.count {
          let o = pruned[j]
          if o.at == h.at && o.state == h.state && o.lastKey == h.lastKey
            && o.deleteLeft == h.deleteLeft && prunedMatched[j] == m
          {
            dup = true
            break
          }
        }
        if !dup {
          prunedMatched.append(m)
          pruned.append(h)
        }
      }
      frontier = pruned
      frontierMatched = prunedMatched
    }
    if done.isEmpty { return [] }
    done.sort(by: Self.hypByCost)
    var kept: [Hyp] = []
    for h in done {
      if kept.count >= 4 { break }
      var dup = false
      for o in kept {
        if o.at == h.at && o.state == h.state && o.lastKey == h.lastKey && o.deleteLeft == h.deleteLeft {
          dup = true
          break
        }
      }
      if !dup { kept.append(h) }
    }
    return kept
  }

  private func expandPrefixUnitType(
    _ s: Stroke,
    _ h: Hyp,
    _ type: Int,
    _ prefix: String,
    _ matched: Int,
    _ out: inout [Hyp],
    _ outMatched: inout [Int]
  ) {
    let byFirst = unitsBy[type]
    let pLen = prefix.utf16.count
    let nextIsMark: Bool
    if matched < pLen {
      let c = Self.utf16CharAt(prefix, matched)
      nextIsMark = Self.isMalayalamCombining(c) || c == Self.virama
    } else {
      nextIsMark = false
    }
    if h.lastKey >= 0 && h.state != Self.stAfterM {
      for u in byFirst[h.lastKey] {
        if uKeys[u].count >= 2 && prefixUnitMatches(h, u, prefix, matched, nextIsMark) {
          let ml = effectiveUnitMl(h, u)
          matchPrefixRest(s, h, u, ml, matched + ml.utf16.count, 1, h.at, 0, &out, &outMatched)
        }
      }
    }
    var skipCost = 0
    var q = h.at + 1
    while q < s.moments {
      let lc = s.letterCount[q]
      for a in 0..<lc {
        let units = byFirst[s.letterKey[q][a]]
        if units.isEmpty { continue }
        let add = skipCost + s.letterCost[q][a]
        for u in units {
          if h.state == Self.stStart && (uFlags[u] & Self.ufNotInitial) != 0 { continue }
          if !prefixUnitMatches(h, u, prefix, matched, nextIsMark) { continue }
          let extra = add + (h.state == Self.stAfterM && !uAfterM[u] ? Self.afterMOther16 : 0)
          let ml = effectiveUnitMl(h, u)
          matchPrefixRest(s, h, u, ml, matched + ml.utf16.count, 1, q, extra, &out, &outMatched)
        }
      }
      skipCost += s.skipCost[q]
      if s.isEdge(q) || skipCost > Self.skipMax16 { break }
      q += 1
    }
  }

  private func effectiveUnitMl(_ h: Hyp, _ u: Int) -> String {
    let ml = uMl[u]
    if h.afterChilluN && uType[u] == Self.uOnset && ml == Self.rraGeminate {
      return Self.viramaRra
    }
    return ml
  }

  private func prefixUnitMatches(
    _ h: Hyp, _ u: Int, _ prefix: String, _ matched: Int, _ nextIsMark: Bool
  ) -> Bool {
    let ml = effectiveUnitMl(h, u)
    if ml.isEmpty {
      return uType[u] == Self.uVsign && !nextIsMark
    }
    return Self.utf16RegionMatches(prefix, matched, ml, 0, ml.utf16.count)
  }

  private func matchPrefixRest(
    _ s: Stroke,
    _ h: Hyp,
    _ u: Int,
    _ ml: String,
    _ nextMatched: Int,
    _ j: Int,
    _ lastAt: Int,
    _ addCost: Int,
    _ out: inout [Hyp],
    _ outMatched: inout [Int]
  ) {
    let keys = uKeys[u]
    if j == keys.count {
      var hist = h.hist
      var lm = 0
      var hash = h.hash
      for c in ml.utf16 {
        let sym = symOfChar(c)
        lm += lmCostOf(hist, sym)
        hist = Self.pushHist(hist, sym)
        hash = hash &* 31 &+ Int64(c)
      }
      hash = hash &* 31 &+ (ml.isEmpty ? 1 : 0)
      let nh = Hyp()
      nh.parent = h
      nh.unit = u
      nh.ml = ml
      nh.at = lastAt
      nh.lastKey = Int(keys[keys.count - 1])
      nh.hist = hist
      nh.cost = h.cost + addCost + uPen[u] + lm
      nh.lm = h.lm + lm
      nh.pen = h.pen + uPen[u]
      nh.deleteLeft = h.deleteLeft
      nh.hash = hash
      nh.seq = nextSeq
      nextSeq += 1
      switch uType[u] {
      case Self.uOnset: nh.state = Self.stOnset
      case Self.uCoda: nh.state = Self.stCoda
      case Self.uVfinal: nh.state = Self.stEnd
      default: nh.state = Self.stVowel
      }
      out.append(nh)
      outMatched.append(nextMatched)
      return
    }
    let want = Int(keys[j])
    var skipCost = 0
    var tried = 0
    var q = lastAt + 1
    while q < s.moments && tried < 2 {
      let lc = s.letterCount[q]
      for a in 0..<lc {
        if s.letterKey[q][a] == want {
          tried += 1
          matchPrefixRest(
            s, h, u, ml, nextMatched, j + 1, q, addCost + skipCost + s.letterCost[q][a], &out, &outMatched)
          break
        }
      }
      skipCost += s.skipCost[q]
      if skipCost > Self.skipMax16 { break }
      q += 1
    }
  }

  // MARK: - Space Readings, Context Rescoring, & Mode Selection

  private func addSpaceReadings(
    _ s: Stroke, _ readings: [Reading], hasPersonal: Bool, spaceMap: inout [String: Scored]
  ) {
    for r in readings {
      var fit = readCost(r.keys, r.keys.count, s)
      if fit < 0 { continue }
      fit += r.pen
      if fit > Self.rejectFit16 { continue }
      var prior = Self.oov16 + r.lm + r.endPen
      let wordIdx = findWord(r.text)
      if wordIdx >= 0 {
        let wc = Int(wCost[wordIdx])
          + (Self.canonicalChilluLOrNull(r.text) != nil ? Self.brokenChilluLPen16 : 0)
        prior = min(prior, wc)
      }
      let l2 = knownFormCost(r.text)
      if l2 >= 0 { prior = min(prior, l2) }
      var backed = wordIdx >= 0 || l2 >= 0
      let rUnits = Array(r.text.utf16)
      if !backed && !rUnits.isEmpty && rUnits[rUnits.count - 1] != Self.virama {
        let mass = aksharaPrefixMass(r.text, "")
        if mass > 0 {
          prior = min(prior, Self.cost16(mass) + Self.chunk16)
          backed = true
        }
      }
      if hasPersonal {
        let own = personalPrefixCost(r.text, "")
        if own >= 0 {
          prior = min(prior, own + (personalExact ? 0 : Self.chunk16))
          backed = true
        }
      }
      if !personal.clusters.isEmpty {
        prior -= personalClusterBonus(r.text)
      }
      if !backed && r.lm + r.endPen > Self.lmJunkPerChar16 * (rUnits.count + 1) + Self.fragment16 {
        continue
      }
      let l2Only = wordIdx < 0 && l2 >= 0 && !hasPersonal
      Self.putBetter(&spaceMap, Scored(r.text, 0, fit, prior, backed, l2Only, r.keys))
    }
  }

  private static func hasKnownLeader(_ map: [String: Scored]) -> Bool {
    var best: Scored? = nil
    for sc in map.values {
      if best == nil || sc.cost < best!.cost { best = sc }
    }
    return best?.known == true
  }

  func stemCanMatchPrefix(_ w: Int, trimRight: Int, prefix: String?) -> Bool {
    guard let prefix = prefix else { return true }
    let off = Int(wOff[w])
    let sLen = max(0, (Int(wOff[w + 1]) - off) - trimRight)
    let pUnits = Array(prefix.utf16)
    let cmp = min(sLen, pUnits.count)
    for i in 0..<cmp {
      if wPool[off + i] != pUnits[i] { return false }
    }
    return true
  }

  private func weighWords<C: Collection>(_ words: C, before: [String], first: Bool) where C.Element == Scored {
    var context = [Int](repeating: 0, count: 64)
    var pieces = [Int](repeating: 0, count: 32)
    let length = splitAll(before, into: &context)
    if length > 0 {
      for word in Self.cheapest(words, count: 16) {
        let n = wordPieces.split(word.text, into: &pieces, at: 0)
        if n > 0 {
          let here = wordPieces.cost(before: context, beforeCount: length, pieces: pieces, count: n)
            - wordPieces.cost(pieces: pieces, count: n)
          word.cost += max(-96, min(80, here * Self.swLmNum / Self.swLmDen))
        }
      }
    }
    if first {
      for word in words {
        word.cost -= FirstWords.bonus16(word.text)
      }
    }
  }

  private func weighEndings<C: Collection>(
    _ endings: C, left: String, before: [String]
  ) where C.Element == Scored {
    if endings.isEmpty { return }
    var context = [Int](repeating: 0, count: 64)
    var pieces = [Int](repeating: 0, count: 32)
    let length = splitAll(before, into: &context)
    var n = wordPieces.split(left, into: &pieces, at: 0)
    let leftAlone = wordPieces.cost(pieces: pieces, count: n)
    let leftHere = length > 0 ? wordPieces.cost(before: context, beforeCount: length, pieces: pieces, count: n) : 0
    let top = Self.cheapest(endings, count: 20)
    var more = [Int](repeating: 0, count: top.count)
    var least = Self.intMax
    for i in 0..<more.count {
      let ending = top[i]
      n = wordPieces.split(Self.joined(left, ending), into: &pieces, at: 0)
      if n == 0 { continue }
      let alone = wordPieces.cost(pieces: pieces, count: n)
      more[i] = (alone - leftAlone) * Self.swLmNum / Self.swLmDen
      least = min(least, more[i])
      if length > 0 {
        let here = wordPieces.cost(before: context, beforeCount: length, pieces: pieces, count: n)
          - leftHere - (alone - leftAlone)
        ending.cost += max(-48, min(48, here * Self.swLmNum / Self.swLmDen))
      }
    }
    if least < Self.intMax {
      for i in 0..<more.count {
        let unusual = min(64, max(0, more[i] - least))
        top[i].cost += unusual * Self.swIntraNum / Self.swIntraDen
      }
    }
  }

  private func preferOwnWords<C: Collection>(_ words: C, last: String) where C.Element == Scored {
    for word in words {
      let after = personalBigramBonus(last, word.text)
      let piece = personalMorphemeBonus(word.text)
      word.cost -= after + piece / 2
      if after > 0 || piece >= 16 { word.known = true }
    }
  }

  private func preferOwnEndings<C: Collection>(
    _ endings: C, left: String, last: String
  ) where C.Element == Scored {
    for ending in endings {
      let after = max(
        personalBigramBonus(left, ending.text),
        personalBigramBonus(last, Self.joined(left, ending))
      )
      let piece = personalMorphemeBonus(ending.text)
      ending.cost -= after + piece
      if after > 0 || piece >= 16 { ending.known = true }
    }
  }

  private func splitAll(_ words: [String], into pieces: inout [Int]) -> Int {
    var n = 0
    for word in words {
      n = wordPieces.split(word, into: &pieces, at: n)
    }
    return n
  }

  private static func cheapest<C: Collection>(_ all: C, count: Int) -> [Scored] where C.Element == Scored {
    var sorted = Array(all)
    sorted.sort(by: byCost)
    return sorted.count <= count ? sorted : Array(sorted[0..<count])
  }

  private static func joined(_ left: String, _ ending: Scored) -> String {
    let keep = max(0, left.utf16.count - ending.deleteLeft)
    return utf16Sub(left, 0, keep) + ending.text
  }

  private static func lastOf(_ words: [String]) -> String {
    words.last ?? ""
  }

  private func joinOdds(
    left: String, before: [String], join: Scored, word: Scored, ended: Double, chunking: Bool
  ) -> Float {
    let end = min(0.998, max(0.002, ended))
    var odds = Self.joinUsual
      + Self.joinCostWeight * Float(word.cost - join.cost) / 16.0
      - Self.joinEnded * Float(log(end / (1.0 - end)))
      - Self.joinLetter * Float(join.text.utf16.count)
    if FormChooser.isLatin(word.text) {
      if MessageLanguage.isGrammar(Self.asciiLowerCase(word.text)) {
        odds += Self.joinOverGrammar
      }
    } else {
      odds -= Self.joinSentence * Float(joinedInSentence16(left: left, before: before, join: join, word: word.text)) / 16.0
      if !word.text.isEmpty && Self.utf16CharAt(word.text, 0) <= 0x0D14 {
        odds += Self.joinVowel
      }
      if join.text == word.text {
        odds -= Self.joinWholeWord
      }
    }
    if ended < 0.05 && staticWordCost(left) > Self.uncommon16 {
      odds += Self.joinUnfinished
    }
    return chunking ? (odds + Self.joinAgain) : odds
  }

  private func joinedInSentence16(
    left: String, before: [String], join: Scored, word: String
  ) -> Int {
    var context = [Int](repeating: 0, count: 64)
    var pieces = [Int](repeating: 0, count: 32)
    var length = splitAll(before, into: &context)
    let joinedCount = wordPieces.split(Self.joined(left, join), into: &pieces, at: 0)
    var asOne = wordPieces.cost(before: context, beforeCount: length, pieces: pieces, count: joinedCount)
    let first = wordPieces.split(left, into: &pieces, at: 0)
    asOne -= wordPieces.cost(before: context, beforeCount: length, pieces: pieces, count: first)
    for i in 0..<first {
      if length >= context.count { break }
      context[length] = pieces[i]
      length += 1
    }
    let wordCount = wordPieces.split(word, into: &pieces, at: 0)
    let asTwo = wordPieces.cost(before: context, beforeCount: length, pieces: pieces, count: wordCount)
    return max(-64, min(64, (asOne - asTwo) * Self.swLmNum / Self.swLmDen))
  }

  private func onlyEnglish(
    _ s: Stroke, left: String?, leftText: String, english: [Scored], lean: FormChooser.Lean
  ) -> Result {
    var words: [Candidate] = []
    words.reserveCapacity(english.count + 4)
    for word in english {
      words.append(Candidate(text: word.text, deleteLeft: 0, attach: false, keys: Self.keyLetters(word.keys)))
    }
    addGlideReadings(&words, lean: lean)
    if let firstEnglish = english.first {
      addPlainMozhiReading(s, words: &words, lean: lean, bestFit16: firstEnglish.fit)
    }
    if let join = buildWordJoin(
      s, left: left, leftMl: leftText, strongMlJoined: nil, spaceEnglish: english, newWords: english
    ), !join.candidates.isEmpty, (join.autoJoin || words.count >= 2) {
      return Result(
        space: words,
        join: join.candidates,
        preferJoin: join.autoJoin,
        autoAccept: join.autoJoin,
        bestKnown: true,
        bestFit16: join.fit16,
        bestMargin16: 999,
        bestKeyLen: join.candidates[0].keys.utf16.count,
        chance: join.autoJoin ? 1.0 : Self.shareOfBest(english, same: nil)
      )
    }
    guard let first = english.first, let firstKeys = first.keys, firstKeys.count >= 5 else {
      return .empty
    }
    let share = Self.shareOfBest(english, same: nil)
    return Result(
      space: words,
      join: [],
      preferJoin: false,
      autoAccept: first.fit <= Self.autoAcceptMaxFit16 && share >= Self.autoAcceptShare,
      bestKnown: true,
      bestFit16: first.fit,
      bestMargin16: english.count > 1 ? (english[1].cost - first.cost) : 999,
      bestKeyLen: firstKeys.count,
      chance: share
    )
  }

  private static func shareOfBest(_ words: [Scored], same: Scored?) -> Float {
    guard let best = words.first else { return 0 }
    var sum = 1.0
    for i in 1..<words.count {
      let other = words[i]
      if other !== same {
        sum += exp(Double(best.cost - other.cost) / 16.0)
      }
    }
    return Float(1.0 / sum)
  }

  private func preferUnwrittenVowel(_ words: inout [Scored]) {
    guard let first = words.first, Self.utf16EndsWith(first.text, "\u{0D41}") else { return }
    var i = 1
    while i < words.count && words[i].cost <= first.cost + 56 {
      let word = words[i]
      if Self.utf16EndsWith(word.text, "\u{0D4D}") && TapReader.sameButForLastVowel(word.text, first.text) {
        let without = tapWords.listedCost(word.text)
        let with = tapWords.listedCost(first.text)
        if without >= 0 && (with < 0 || without <= with - 8) {
          word.cost = first.cost
          words.remove(at: i)
          words.insert(word, at: 0)
        }
        return
      }
      i += 1
    }
  }

  private func putInUsualLetters(_ words: inout [Scored], lean: FormChooser.Lean) -> Scored? {
    guard let first = words.first else { return nil }
    let latin = FormChooser.isLatin(first.text)
    let englishOpt = latin ? Self.asciiLowerCase(first.text) : (loanToEnglish[first.text] ?? abbrevMlToEn[first.text])
    guard let english = englishOpt else { return nil }
    let abbr = abbrevByLetters[english]
    let form = (latin ? loanOf(english) : first.text) ?? abbr?.malayalam
    let entry = usualEnglish(english)
    let enText = entry?.english ?? abbr?.letters
    let enPrior = entry?.prior ?? abbr?.englishPrior16 ?? -1
    guard let form = form, let enText = enText else { return nil }
    let wantsLatin = chanceOfLatin(english, enPrior, lean) > chanceAsSaid(english, form, lean)
    let targetText = latin ? form : enText
    var at = 1
    while at < words.count && words[at].text != targetText {
      at += 1
    }
    let other: Scored
    if at < words.count {
      other = words.remove(at: at)
    } else {
      other = Scored(targetText, 0, first.fit, first.cost - first.fit, true, first.keys)
    }
    other.cost = first.cost
    words.insert(other, at: wantsLatin == latin ? 1 : 0)
    return words[1]
  }

  private func loanOf(_ english: String) -> String? {
    guard let reader = mozhiReader else { return nil }
    guard let e = formEvidence(keys: english, mozhi: reader.read(english), reader: nil, unlisted: false) else {
      return nil
    }
    return (e.loanCurated || e.loanSure) ? e.loan : nil
  }

  private static func bringUpEnglish(_ words: inout [Candidate]) {
    for i in 0..<words.count {
      if FormChooser.isLatin(words[i].text) {
        if i > 2 {
          let w = words.remove(at: i)
          words.insert(w, at: 2)
        }
        return
      }
    }
  }

  private func weighSpelling(_ words: inout [Scored]) {
    guard let ear = transliterator, words.count >= 2 else { return }
    var n = 0
    while n < words.count && n < Self.spellingPool
      && words[n].cost <= words[0].cost + Self.spellingReach16
    {
      n += 1
    }
    var spelled = [Int](repeating: 0, count: n)
    var best = Self.intMax
    for i in 0..<n {
      let word = words[i]
      if abbrevMlToEn[word.text] != nil {
        spelled[i] = -2
        continue
      }
      spelled[i] = ear.glidedCost16(Self.keyLetters(word.keys), word.text)
      if spelled[i] >= 0 {
        best = min(best, spelled[i])
      }
    }
    if best == Self.intMax { return }
    var firstCost = Float.nan
    for i in 0..<n {
      if spelled[i] == -2 { continue }
      let word = words[i]
      let cost = Self.spellingWeight * Float(spelled[i] >= 0 ? spelled[i] : best + 160)
        - Self.spellingLetter16 * Float(word.text.utf16.count)
      if firstCost.isNaN { firstCost = cost }
      word.cost += Self.javaRound(cost - firstCost)
    }
    words.sort(by: Self.byCost)
  }

  func leanAfter(_ left: String?) -> FormChooser.Lean {
    let start = MessageLanguage.startFrom(appLatin16 + ownerLatin16)
    return FormChooser.Lean.of(ownerLatin: ownerLatin16, ownerLoan: 0, after: FormChooser.afterOther)
      .inMessage(MessageLanguage.of(left, start: start, words: self))
  }

  // MARK: - English & Abbreviation Glide Scoring

  static func maxAbbrevFit16(_ keyLen: Int) -> Int {
    keyLen <= 2 ? 96 : (keyLen == 3 ? 180 : rejectFit16)
  }

  private func scoreAbbreviations(_ s: Stroke, spaceMap: inout [String: Scored]) {
    if abbrevsByEnds.isEmpty { return }
    for si in 0..<s.startCount {
      for ei in 0..<s.endCount {
        guard let bucket = abbrevsByEnds[(s.startKeys[si] << 5) | s.endKeys[ei]] else { continue }
        for e in bucket {
          let fit = readCost(e.keys, e.keys.count, s)
          if fit < 0 || fit > Self.maxAbbrevFit16(e.keys.count) { continue }
          Self.putBetter(&spaceMap, Scored(e.malayalam, 0, fit, e.cost16, true, e.keys))
        }
      }
    }
  }

  private func scoreEnglish(
    _ s: Stroke, lean: FormChooser.Lean, previous: String?, preview: String?, malayalam: Int
  ) -> [Scored] {
    var hits: [Scored] = []
    hits.reserveCapacity(16)
    var best = malayalam
    let previewLower = preview.map { Self.asciiLowerCase($0) }

    for si in 0..<s.startCount {
      for ei in 0..<s.endCount {
        guard let bucket = englishByEnds[(s.startKeys[si] << 5) | s.endKeys[ei]] else { continue }
        for e in bucket {
          let eLower = Self.asciiLowerCase(e.english)
          let traced = e.keys.count >= 4 && previewLower == eLower
          let usual = e.prior - companyBonus16(previous, e.english)
          let prior = Self.englishGlide16
            + Self.javaRound(-16.0 * chanceOfLatin(eLower, usual, lean))
          if !traced && prior > best + Self.englishWindow16 { continue }
          let fit = readCost(e.keys, e.keys.count, s)
          if fit < 0 || fit > Self.rejectFit16 || (!traced && fit + prior > best + Self.englishWindow16) {
            continue
          }
          hits.append(Scored(e.english, 0, fit, prior, true, e.keys))
          best = min(best, fit + prior)
        }
      }
    }

    if !abbrevsByEnds.isEmpty {
      for si in 0..<s.startCount {
        for ei in 0..<s.endCount {
          guard let bucket = abbrevsByEnds[(s.startKeys[si] << 5) | s.endKeys[ei]] else { continue }
          for e in bucket {
            if commonEnglish[e.letters] != nil || curatedEnglish[e.letters] != nil { continue }
            let traced = e.keys.count >= 3 && previewLower == e.letters
            let prior = Self.englishGlide16
              + Self.javaRound(-16.0 * chanceOfLatin(e.letters, e.englishPrior16, lean))
            if !traced && prior > best + Self.englishWindow16 { continue }
            let fit = readCost(e.keys, e.keys.count, s)
            if fit < 0 || fit > Self.maxAbbrevFit16(e.keys.count)
              || (!traced && fit + prior > best + Self.englishWindow16)
            {
              continue
            }
            hits.append(Scored(e.letters, 0, fit, prior, true, e.keys))
            best = min(best, fit + prior)
          }
        }
      }
    }

    walkLongEnglishList(s, lean: lean, previous: previous, preview: preview, best: best, hits: &hits)
    addDerivedWord(s, letters: s.read.plain, lean: lean, hits: &hits)
    if let preview = preview {
      addDerivedWord(s, letters: preview, lean: lean, hits: &hits)
    }
    hits.sort(by: Self.byCost)
    if let firstHit = hits.first {
      best = min(best, firstHit.cost)
    }
    var out: [Scored] = []
    out.reserveCapacity(Self.maxEnglishHits)
    for hit in hits {
      let traced = (hit.keys?.count ?? 0) >= 4 && previewLower == Self.asciiLowerCase(hit.text)
      if traced || (out.count < Self.maxEnglishHits && hit.cost <= best + Self.englishWindow16) {
        out.append(hit)
      }
    }
    return out
  }

  private func companyBonus16(_ previous: String?, _ word: String) -> Int {
    guard let previous = previous else { return 0 }
    if previous == FirstWords.nothing {
      return FirstWords.bonus16(Self.asciiLowerCase(word))
    }
    return englishEngineStorage.bigramBonus16(prevWord: previous, nextWord: word)
  }

  private func walkLongEnglishList(
    _ s: Stroke,
    lean: FormChooser.Lean,
    previous: String?,
    preview: String?,
    best bestIn: Int,
    hits: inout [Scored]
  ) {
    let list = englishEngineStorage.longList()
    if list.lowers.isEmpty { return }
    var best = bestIn
    let least = Self.englishGlide16 + Self.javaRound(-16.0 * chanceOfLatin("", list.leastPrior, lean))
    let worst = min(Self.rejectFit16, best + Self.englishWindow16 - least)
    if worst <= 0 { return }

    let read = s.read
    let follow = read.makeFollower(longest: Self.maxKeyLen + 1)
    var floorVal = read.chanceAt(Float(worst) / 16.0)
    var keysAfter = [Int](repeating: 0, count: Self.maxListWord + 1)
    var keys = [UInt8](repeating: 0, count: Self.maxKeyLen + 1)

    for si in 0..<s.startCount {
      let firstByte = UInt8(97 + s.startKeys[si])
      let first = String(decoding: [firstByte], as: UTF8.self)
      var n = EnglishPersonal.binarySearch(list.lowers, first)
      if n < 0 { n = -n - 1 }
      var beforeBytes: [UInt8] = []
      var have = 0
      var hopeless = Self.intMax
      while n < list.lowers.count {
        let word = list.lowers[n]
        let wordBytes = Array(word.utf8)
        if wordBytes.isEmpty || wordBytes[0] != firstByte { break }
        let len = wordBytes.count
        var shared = 0
        let most = min(min(len, beforeBytes.count), hopeless)
        while shared < most && wordBytes[shared] == beforeBytes[shared] {
          shared += 1
        }
        if shared >= hopeless || len > Self.maxListWord {
          n += 1
          continue
        }
        hopeless = Self.intMax
        var at = min(shared, have)
        while at < len {
          let key = Int(wordBytes[at]) - 97
          var d = keysAfter[at]
          if key >= 0 && key < 26 && (d == 0 || Int(keys[d - 1]) != key) {
            if d == Self.maxKeyLen || ((read.seen >> key) & 1) == 0
              || follow.set(d + 1, key, floorVal) < floorVal
            {
              hopeless = at + 1
              break
            }
            keys[d] = UInt8(key)
            d += 1
          }
          at += 1
          keysAfter[at] = d
        }
        have = at
        beforeBytes = wordBytes
        let count = keysAfter[at]
        if at < len || count < 2 {
          n += 1
          continue
        }
        var fit = Self.costOf16(read, Double(follow.after(count).atEnd()))
        let usual = Int(list.priors[n])
          + (list.displays[n] == word ? Self.rareWord16 : Self.rareName16)
          - companyBonus16(previous, word)
        var prior = Self.englishGlide16 + Self.javaRound(-16.0 * chanceOfLatin(word, usual, lean))
        let traced = count >= 4 && word == preview
        if fit <= Self.rejectFit16 && (traced || fit + prior <= best + Self.englishWindow16) {
          hits.append(Scored(list.displays[n], 0, fit, prior, true, Array(keys[0..<count])))
          best = min(best, fit + prior)
          floorVal = read.chanceAt(Float(min(Self.rejectFit16, best + Self.englishWindow16 - least)) / 16.0)
        }
        if count < Self.maxKeyLen
          && ((read.seen >> Int(Self.sKey)) & 1) != 0
          && keys[count - 1] != Self.sKey
          && follow.set(count + 1, Int(Self.sKey), floorVal) >= floorVal
        {
          fit = Self.costOf16(read, Double(follow.after(count + 1).atEnd()))
          prior += Self.owner16
          if fit <= Self.rejectFit16 && fit + prior <= best + Self.englishWindow16
            && list.indexOf(word + "s") < 0 && list.indexOf(word + "'s") < 0
          {
            keys[count] = Self.sKey
            hits.append(Scored(list.displays[n] + "'s", 0, fit, prior, true, Array(keys[0..<(count + 1)])))
            best = min(best, fit + prior)
          }
        }
        n += 1
      }
    }
  }

  private func addDerivedWord(
    _ s: Stroke, letters: String, lean: FormChooser.Lean, hits: inout [Scored]
  ) {
    guard let word = Self.toPureAsciiLower(letters), englishEndings.isDerived(word) else { return }
    let keys = Self.keysOfEnglish(word)
    for hit in hits {
      if hit.keys == keys { return }
    }
    let fit = readCost(keys, keys.count, s)
    if fit >= 0 && fit <= Self.englishCloseFit16 {
      let prior = Self.englishGlide16
        + Self.javaRound(-16.0 * chanceOfLatin(word, Self.englishPrior(0) + Self.derivedWord16, lean))
      hits.append(Scored(word, 0, fit, prior, false, keys))
    }
  }

  private func addGlideReadings(_ words: inout [Candidate], lean: FormChooser.Lean) {
    var at = 0
    while at < words.count && at < 3 && !FormChooser.isLatin(words[at].text) {
      at += 1
    }
    if at >= words.count || at >= 3 { return }
    let english = words[at]
    guard let lower = Self.toPureAsciiLower(english.text) else { return }
    var readings = spellingSuggestions(lower)
    if at == 2 && readings.contains(words[0].text) {
      let item = words.remove(at: at)
      words.insert(item, at: 1)
      at = 1
    }
    var next = at + 1
    while next < words.count && FormChooser.isLatin(words[next].text) {
      next += 1
    }
    let hasSibling = !readings.isEmpty && FormChooser.isLatin(readings[0])
    let inEnglish = lean.message >= MessageLanguage.clear
    while !inEnglish && next < 3 && next < words.count
      && (at > 0 || (!hasSibling && knownWordCost(words[next].text) != FormChooser.none))
    {
      next += 1
    }
    if let reader = mozhiReader {
      let fixed = reader.read(lower)
      if !fixed.isEmpty {
        let firstU = Self.utf16CharAt(fixed, 0)
        if MalayalamText.isMalayalamBlock(firstU) && !MalayalamText.isVowelOrTrailingMark(firstU) {
          readings.insert(fixed, at: min(1, readings.count))
        }
      }
    }
    for reading in readings {
      var pos = 0
      while pos < words.count && words[pos].text != reading {
        pos += 1
      }
      if pos < next { continue }
      let alt = pos < words.count
        ? words.remove(at: pos)
        : Candidate(text: reading, deleteLeft: 0, attach: false, keys: english.keys)
      words.insert(alt, at: next)
      next += 1
    }
    if at == 0 || readings.contains(words[0].text) {
      let winner = words[0]
      words[0] = Candidate(
        text: winner.text, deleteLeft: 0, attach: false, keys: winner.keys, inlineReadings: next - 1)
    }
  }

  private static let plainMozhiMaxFit16 = 28
  private static let plainMozhiTightFit16 = 20
  private static let plainMozhiOovMaxKeys = 5

  /// Keeps the exact Mozhi reading of a clean glided key path (e.g. `ngum -> ങും`) prominent
  /// when the stroke tightly matches those keys while the winning Malayalam candidate missed keys
  /// or hallucinated an unglided leading vowel (such as `നും` or `എങ്ങും`).
  private func addPlainMozhiReading(
    _ s: Stroke, words: inout [Candidate], lean: FormChooser.Lean, bestFit16: Int
  ) {
    guard let reader = mozhiReader, !words.isEmpty, lean.message < MessageLanguage.clear else {
      return
    }
    let plain = s.read.plain
    let plainBytes = Array(plain.utf8)
    let pn = plainBytes.count
    if pn < 3 || pn > 16 { return }
    let top = words[0]
    if FormChooser.isLatin(top.text)
      || top.inlineReadings > 0
      || abbrevMlToEn[top.text] != nil
      || loanToEnglish[top.text] != nil
    {
      return
    }
    let literal = reader.read(plain)
    let known = knownWordCost(literal) != FormChooser.none
    if !known && pn > Self.plainMozhiOovMaxKeys { return }
    if !isPlausiblePlainMozhi(literal, known: known) || top.text == literal { return }
    var keys = [UInt8](repeating: 0, count: pn)
    for i in 0..<pn {
      let b = plainBytes[i]
      if b < 97 || b > 122 { return }
      keys[i] = b - 97
    }
    let plainFit16 = readCost(keys, pn, s)
    let maxFit = known ? Self.plainMozhiMaxFit16 : Self.plainMozhiTightFit16
    if plainFit16 < 0 || plainFit16 > maxFit { return }
    let requiredGap = known ? max(24, pn * 6) : max(36, pn * 12)
    let winnerMissedStroke = bestFit16 >= plainFit16 + requiredGap
    let pf = plainBytes[0]
    let plainStartsConsonant = pf != 97 && pf != 101 && pf != 105 && pf != 111 && pf != 117
    let topFirst = top.text.utf16.first ?? 0
    let winnerInsertedHeadVowel =
      plainStartsConsonant
      && topFirst >= 0x0D05
      && topFirst <= 0x0D14
      && plainFit16 <= Self.plainMozhiTightFit16
    if !winnerMissedStroke && !winnerInsertedHeadVowel { return }
    var existing = -1
    for i in 1..<words.count {
      if words[i].text == literal {
        existing = i
        break
      }
    }
    let target = 1
    if existing == target { return }
    let cand = existing > 0
      ? words.remove(at: existing)
      : Candidate(text: literal, deleteLeft: 0, attach: false, keys: plain)
    words.insert(cand, at: min(target, words.count))
  }

  private func isPlausiblePlainMozhi(_ literal: String, known: Bool) -> Bool {
    let units = Array(literal.utf16)
    let len = units.count
    if len == 0 { return false }
    let first = units[0]
    if !MalayalamText.isMalayalamBlock(first) || MalayalamText.isVowelOrTrailingMark(first) {
      return false
    }
    for c in units {
      if !MalayalamText.isMalayalamBlock(c) && c != 0x200C && c != 0x200D {
        return false
      }
    }
    if known { return true }
    if units[len - 1] == Self.virama { return false }
    // Reject unattested word-initial heterorganic clusters (e.g. gpi -> ഗ്പി, sbi -> സ്ബി)
    // unless the second consonant is a glide/liquid (ര, യ, വ, ല).
    if len >= 3 && units[1] == Self.virama && MalayalamText.isConsonant(units[0]) {
      let c0 = units[0]
      let c2 = units[2]
      if c2 != c0 && c2 != 0x0D30 && c2 != 0x0D2F && c2 != 0x0D35 && c2 != 0x0D32 {
        return false
      }
    }
    var viramaChain = 0
    for c in units {
      if c == Self.virama {
        viramaChain += 1
        if viramaChain >= 2 { return false }
      } else if !MalayalamText.isConsonant(c) {
        viramaChain = 0
      }
    }
    return true
  }

  private func pairLoanEnglishTwins(_ words: inout [Candidate], lean: FormChooser.Lean) {
    if words.count < 2 { return }
    var seenLatin = Set<String>()
    seenLatin.reserveCapacity(words.count * 2)
    for w in words {
      if FormChooser.isLatin(w.text) {
        seenLatin.insert(Self.asciiLowerCase(w.text))
      }
    }
    let top = words[0]
    let preferEnglishFirst = FormChooser.isLatin(top.text) || lean.message >= MessageLanguage.clear
    let minInsert = min(words.count, max(1, top.inlineReadings + 1))
    var inspected = 0
    var added = 0
    var i = 1
    while i < words.count && inspected < 12 && added < 6 {
      let c = words[i]
      if FormChooser.isLatin(c.text) {
        i += 1
        continue
      }
      inspected += 1
      guard let enDisplay = englishTwinDisplayOf(c) else {
        i += 1
        continue
      }
      let enLower = Self.asciiLowerCase(enDisplay)
      if !seenLatin.insert(enLower).inserted {
        i += 1
        continue
      }
      let insAt = preferEnglishFirst ? max(minInsert, i) : max(minInsert, i + 1)
      let enKeys = !c.keys.isEmpty ? c.keys : Self.collapseAsciiLetters(enLower)
      words.insert(Candidate(text: enDisplay, deleteLeft: 0, attach: false, keys: enKeys), at: insAt)
      added += 1
      i += (insAt <= i + 1) ? 2 : 1
    }
  }

  private func englishTwinDisplayOf(_ c: Candidate) -> String? {
    if c.text.isEmpty || FormChooser.isLatin(c.text) { return nil }
    let ml = c.text
    var en = loanToEnglish[ml] ?? abbrevMlToEn[ml] ?? deriveIngEnglishTwin(ml)
    if en == nil && c.keys.utf16.count >= 4 {
      let kl = Self.asciiLowerCase(c.keys)
      if usualEnglish(kl) != nil && matchesLoanForm(kl, ml) {
        en = kl
      }
    }
    guard let en = en else { return nil }
    if let entry = usualEnglish(en) { return entry.english }
    if let abbr = abbrevByLetters[en] { return abbr.letters }
    return englishEngineStorage.isKnownSpelling(en) ? en : nil
  }

  private func deriveIngEnglishTwin(_ ml: String) -> String? {
    let mLen = ml.utf16.count
    let cut: Int
    if Self.utf16EndsWith(ml, "\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}") { // ◌ിംഗ്
      cut = mLen - 4
    } else if Self.utf16EndsWith(ml, "\u{0D3F}\u{0D19}\u{0D4D}") { // ◌ിങ്
      cut = mLen - 3
    } else {
      return nil
    }
    if cut < 2 { return nil }
    let stemVirama = Self.utf16Sub(ml, 0, cut) + "\u{0D4D}"
    guard let baseEn = loanToEnglish[stemVirama], baseEn.utf16.count >= 3 else { return nil }
    var forms: [String] = [baseEn + "ing"]
    if baseEn.hasSuffix("e") && !baseEn.hasSuffix("ee") && baseEn.utf16.count >= 4 {
      forms.append(Self.utf16Sub(baseEn, 0, baseEn.utf16.count - 1) + "ing")
    }
    if let last = baseEn.utf8.last, last >= 97 && last <= 122 {
      if last != 97 && last != 101 && last != 105 && last != 111 && last != 117
        && last != 119 && last != 120 && last != 121
      {
        forms.append(baseEn + String(decoding: [last], as: UTF8.self) + "ing")
      }
    }
    for f in forms {
      if usualEnglish(f) != nil || englishEngineStorage.isKnownSpelling(f) { return f }
    }
    return nil
  }

  private func matchesLoanForm(_ lowerEn: String, _ ml: String) -> Bool {
    guard let nat = naturalSpelling(lowerEn) else { return false }
    if nat == ml { return true }
    if lowerEn.hasSuffix("ing") {
      let nLen = nat.utf16.count
      if Self.utf16EndsWith(nat, "\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}")
        && (Self.utf16Sub(nat, 0, nLen - 4) + "\u{0D3F}\u{0D19}\u{0D4D}") == ml
      {
        return true
      }
      if Self.utf16EndsWith(nat, "\u{0D3F}\u{0D19}\u{0D4D}")
        && (Self.utf16Sub(nat, 0, nLen - 3) + "\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}") == ml
      {
        return true
      }
    }
    return Self.utf16Replace(nat, "\u{0D28}\u{0D4D}\u{0D31}", "\u{0D7B}\u{0D4D}\u{0D31}")
      == Self.utf16Replace(ml, "\u{0D28}\u{0D4D}\u{0D31}", "\u{0D7B}\u{0D4D}\u{0D31}")
  }

  private static func collapseAsciiLetters(_ lower: String) -> String {
    var out: [UInt8] = []
    out.reserveCapacity(lower.utf8.count)
    var prev: UInt8 = 0
    for ch in lower.utf8 {
      if ch >= 97 && ch <= 122 && ch != prev {
        out.append(ch)
        prev = ch
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  // MARK: - Ranking Helpers

  static func byCost(_ a: Scored, _ b: Scored) -> Bool {
    if a.cost != b.cost { return a.cost < b.cost }
    let c = utf16Compare(a.text, b.text)
    if c != 0 { return c < 0 }
    if a.deleteLeft != b.deleteLeft { return a.deleteLeft < b.deleteLeft }
    return a.fit < b.fit
  }

  private static func putBetter(_ map: inout [String: Scored], _ cand: Scored) {
    let id = cand.deleteLeft == 0 ? cand.text : "\(cand.deleteLeft)\(cand.text)"
    if let prev = map[id] {
      if cand.cost < prev.cost { map[id] = cand }
    } else {
      map[id] = cand
    }
  }

  private static func rank(_ map: [String: Scored], maxResults: Int) -> [Scored] {
    var all = Array(map.values)
    all.sort(by: byCost)
    var out: [Scored] = []
    out.reserveCapacity(min(maxResults, all.count))
    guard let first = all.first else { return out }
    for sc in all {
      if out.count >= maxResults { break }
      let behind = sc.cost - first.cost
      if behind > window16 { break }
      if !sc.known && sc.fit > tightFitOov16 && behind > oovWindow16 { continue }
      out.append(sc)
    }
    return out
  }

  // MARK: - Known-Word Walks & SpelledWords Integration

  private func walkWords(
    _ s: Stroke,
    startIdx: Int,
    out: inout [Scored],
    requiredPrefix: String?,
    endings: Bool
  ) {
    let read = s.read
    let follow = read.makeFollower(longest: Self.maxKeyLen + 1)
    var best = Self.cheapestCost(out)
    var floorVal = Self.floorFor(read, best)
    var hopeless = Self.intMax
    var have = 0
    var live = [[Suffix]?](repeating: nil, count: Self.classLetters.count)
    let from = bucketStart[startIdx * 26]
    let to = bucketStart[(startIdx + 1) * 26]
    if from >= to { return }
    for n in from..<to {
      let shared = Int(spellShared[n])
      if shared >= hopeless { continue }
      hopeless = Self.intMax
      let t = Int(spellOrder[n])
      let off = templateOff(t)
      let len = endings ? templateStemLen(t) : templateLen(t)
      var d = min(min(shared, have), len)
      while d < len {
        let key = Int(templateKey(off + d))
        if ((read.seen >> key) & 1) == 0 || follow.set(d + 1, key, floorVal) < floorVal {
          hopeless = d + 1
          break
        }
        d += 1
      }
      have = d
      let w = Int(tWord[t])
      if d < len
        || (requiredPrefix != nil && !stemCanMatchPrefix(w, trimRight: endings ? 1 : 2, prefix: requiredPrefix))
      {
        continue
      }
      if endings {
        if len >= 2 {
          best = addEndings(
            s,
            t: t,
            off: off,
            stem: len,
            done: follow.after(len),
            best: best,
            live: &live,
            out: &out,
            requiredPrefix: requiredPrefix
          )
        }
        continue
      }
      let fit = Self.costOf16(read, Double(follow.after(len).atEnd())) + Int(tPen[t])
      let prior = Int(wCost[w])
      if fit > Self.rejectFit16 || fit + prior > best + Self.window16 { continue }
      let used = copyTemplateKeys(off: off, len: len)
      best = min(best, addListed(w, fit: fit, prior: prior, keys: used, requiredPrefix: requiredPrefix, out: &out))
      floorVal = Self.floorFor(read, best)
    }
  }

  private func findInAnySpelling(_ s: Stroke, out: inout [Scored], requiredPrefix: String?) {
    guard let known = spellings else { return }
    findSpelled(s, spelt: known.bySound, more16: 0, out: &out, requiredPrefix: requiredPrefix)
    findSpelled(s, spelt: known.asInEnglish, more16: Self.borrowed16, out: &out, requiredPrefix: requiredPrefix)
  }

  private func findSpelled(
    _ s: Stroke,
    spelt: [Spellings.Group],
    more16: Int,
    out: inout [Scored],
    requiredPrefix: String?
  ) {
    let limit = min(Self.cheapestCost(out), Self.likely16) + Self.spellingsWindow16 - more16
    let p = personal
    if let own = owned, requiredPrefix == nil {
      own.find(glide: s.read, spelt: spelt, limit16: limit, farthest16: Self.rejectFit16) { w, fit in
        if w >= p.words.count { return 0 }
        out.append(Scored(Self.utf16String(p.words[w]), 0, fit + more16, p.cost[w], true, nil))
        return fit + p.cost[w] + Self.spellingsWindow16
      }
    }
    if let listed = listed {
      listed.find(glide: s.read, spelt: spelt, limit16: limit, farthest16: Self.rejectFit16) { w, fit in
        if requiredPrefix != nil && !self.stemCanMatchPrefix(w, trimRight: 2, prefix: requiredPrefix) {
          return limit
        }
        let cost = self.addListed(
          w, fit: fit + more16, prior: Int(self.wCost[w]), keys: nil, requiredPrefix: requiredPrefix, out: &out)
        return cost - more16 + Self.spellingsWindow16
      }
    }
  }

  private func addListed(
    _ w: Int,
    fit: Int,
    prior: Int,
    keys: [UInt8]?,
    requiredPrefix: String?,
    out: inout [Scored]
  ) -> Int {
    var word = wordString(w)
    if let chillu = Self.canonicalChilluLOrNull(word) {
      if requiredPrefix == nil || Self.utf16StartsWith(word, requiredPrefix!) {
        out.append(Scored(word, 0, fit, prior + Self.brokenChilluLPen16, true, keys))
      }
      word = chillu
    }
    if let req = requiredPrefix, !Self.utf16StartsWith(word, req) {
      return Self.intMax / 2
    }
    out.append(Scored(word, 0, fit, prior, true, keys))
    return fit + prior
  }

  private func spellOut(_ s: Stroke, _ words: [Scored]) {
    guard let known = spellings else { return }
    for word in words {
      if word.keys == nil {
        word.keys = SpelledWords.spell(spellings: known, glide: s.read, word: word.text)
      }
    }
  }

  private static func cheapestCost(_ list: [Scored]) -> Int {
    var best = intMax - window16
    for sc in list {
      if sc.cost < best { best = sc.cost }
    }
    return best
  }

  private static func floorFor(_ read: SwipeReader.Reading, _ best: Int) -> Float {
    read.chanceAt(Float(min(rejectFit16, best + window16)) / 16.0)
  }

  private static func costOf16(_ read: SwipeReader.Reading, _ chance: Double) -> Int {
    let nats = read.costOf(chance)
    return (!nats.isFinite || nats > 1e6) ? (intMax / 4) : Int(16.0 * nats + 0.5)
  }

  private static func tailOf(_ s: Stroke, _ keys: [UInt8]) -> SwipeReader.Reading.Tail {
    if let cached = s.tails[keys] { return cached }
    let tail = s.read.tail(keys)
    s.tails[keys] = tail
    return tail
  }

  private func addEndings(
    _ s: Stroke,
    t: Int,
    off: Int,
    stem: Int,
    done: SwipeReader.Reading.Row,
    best bestIn: Int,
    live: inout [[Suffix]?],
    out: inout [Scored],
    requiredPrefix: String?
  ) -> Int {
    var best = bestIn
    let w = Int(tWord[t])
    let lastKey = templateKey(off + stem - 1)
    let base = Int(wCost[w]) + Int(wInfl[w]) + Self.l2_16
    let reach = Self.costOf16(s.read, Double(done.most()))
    if base + reach > best + Self.window16 { return best }
    let kind = wordKind(w)
    let isInfinitive = isVerbInfinitive(w)
    let cls1 = Self.classOfKind(kind)
    let cls2 = (kind == Self.kChilluN && !isInfinitive) ? 2 : (kind == Self.kViramaT ? 3 : -1)
    var word: String? = nil

    var cls = cls1
    while cls >= 0 {
      if live[cls] == nil {
        live[cls] = endingsSeen(s, cls)
      }
      for sf in live[cls]! {
        if isInfinitive && Self.isNominalOnlyChilluEnding(sf.ml) { continue }
        let prior = base + sf.cost + (isInfinitive && sf.ml == "\u{0D47}" ? 16 : 0)
        let tail = Self.tailOf(s, sf.keys)
        let shares = lastKey == sf.keys[0]
        let len = stem + sf.keys.count - (shares ? 1 : 0)
        if len > Self.maxKeyLen
          || prior + reach + (shares ? tail.restCost16 : tail.cost16) > best + Self.window16
        {
          continue
        }
        let fit = Self.costOf16(s.read, Double(s.read.join(done, tail, shares))) + Int(tPen[t])
        if fit > Self.rejectFit16 || fit + prior > best + Self.window16 { continue }
        if word == nil { word = wordString(w) }
        let wStr = word!
        var used = copyTemplateKeys(off: off, len: stem)
        used.reserveCapacity(len)
        let sfStart = shares ? 1 : 0
        if sfStart < sf.keys.count {
          used.append(contentsOf: sf.keys[sfStart..<sf.keys.count])
        }
        let n = wStr.utf16.count
        if kind == Self.kChillu && Self.utf16CharAt(wStr, n - 1) == 0x0D7C {
          let rra = (Int(wFlags[w]) & Self.wfOpensRra) != 0
          let open = Self.utf16Sub(wStr, 0, n - 1)
          let usual = open + (rra ? "\u{0D31}" : "\u{0D30}") + sf.ml
          let unusual = open + (rra ? "\u{0D30}" : "\u{0D31}") + sf.ml
          if requiredPrefix == nil || Self.utf16StartsWith(usual, requiredPrefix!) {
            out.append(Scored(usual, 0, fit, prior, true, true, used))
            best = min(best, fit + prior)
          }
          if requiredPrefix == nil || Self.utf16StartsWith(unusual, requiredPrefix!) {
            out.append(Scored(unusual, 0, fit, prior + Self.unusualOpening16, true, true, used))
          }
        } else {
          let full = Self.attach(wStr, kind: kind, cls: cls, ending: sf.ml)
          if requiredPrefix == nil || Self.utf16StartsWith(full, requiredPrefix!) {
            out.append(Scored(full, 0, fit, prior, true, true, used))
            best = min(best, fit + prior)
          }
        }
      }
      cls = (cls == cls1 && cls2 != cls1) ? cls2 : -1
    }
    return best
  }

  private func endingsSeen(_ s: Stroke, _ cls: Int) -> [Suffix] {
    var seen: [Suffix] = []
    for sf in endingsOf[cls] {
      if s.read.sees(sf.keys, 0, sf.keys.count) {
        seen.append(sf)
      }
    }
    return seen
  }

  private func scoreStemSuffix(
    _ s: Stroke, startIdx: Int, out: inout [Scored], requiredPrefix: String?
  ) {
    let stems = stemsByStart[startIdx]
    if stems.isEmpty { return }
    var best = Self.cheapestCost(out)
    let read = s.read
    let follow = read.makeFollower(longest: Self.maxKeyLen + 1)
    let floorVal = Self.floorFor(read, best)
    for st in stems {
      let stemLen = st.keys.count
      if st.cost + Self.l2_16 > best + Self.window16 || !read.sees(st.keys, 0, stemLen) {
        continue
      }
      if let req = requiredPrefix {
        let cmp = min(st.ml.utf16.count, req.utf16.count)
        if !Self.utf16RegionMatches(st.ml, 0, req, 0, cmp) { continue }
      }
      var d = 0
      while d < stemLen && follow.set(d + 1, Int(st.keys[d]), floorVal) >= floorVal {
        d += 1
      }
      if d < stemLen { continue }
      for ei in 0..<s.endCount {
        let suffixes = suffixesByEnd[s.endKeys[ei]]
        if suffixes.isEmpty { continue }
        for sf in suffixes {
          let prior = st.cost + sf.cost + Self.l2_16
          if sf.cls != st.cls || prior > best + Self.window16 || !read.sees(sf.keys, 0, sf.keys.count) {
            continue
          }
          let shares = st.keys[stemLen - 1] == sf.keys[0]
          let fit = Self.costOf16(read, Double(read.join(follow.after(stemLen), Self.tailOf(s, sf.keys), shares)))
          if fit > Self.rejectFit16 || fit + prior > best + Self.window16 { continue }
          let full = st.ml + sf.ml
          guard let keys = Self.joinKeys(st.keys, sf.keys) else { continue }
          if let req = requiredPrefix, !Self.utf16StartsWith(full, req) { continue }
          out.append(Scored(full, 0, fit, prior, true, true, keys))
          best = min(best, fit + prior)
        }
      }
    }
  }

  private func scoreModalVerbForms(
    _ s: Stroke, startIdx: Int, out: inout [Scored], requiredPrefix: String?
  ) {
    let stems = modalStemsByStart[startIdx]
    if stems.isEmpty { return }
    for ms in stems {
      if requiredPrefix != nil && !stemCanMatchPrefix(ms.wordIdx, trimRight: 1, prefix: requiredPrefix) {
        continue
      }
      if !s.read.sees(ms.keys, 0, ms.keys.count) { continue }
      var naStem: String? = nil
      let baseCost = Int(wCost[ms.wordIdx]) + Self.l2_16
      for ei in 0..<s.endCount {
        let tails = modalTailsByEnd[s.endKeys[ei]]
        if tails.isEmpty { continue }
        for mt in tails {
          guard let keys = Self.joinKeys(ms.keys, mt.keys) else { continue }
          var fit = readCost(keys, keys.count, s)
          if fit < 0 { continue }
          fit += ms.pen
          if fit > Self.rejectFit16 { continue }
          if naStem == nil {
            let off = Int(wOff[ms.wordIdx])
            naStem = wPool.string(from: off, to: Int(wOff[ms.wordIdx + 1]) - 1)
          }
          let full = naStem! + mt.ml
          if let req = requiredPrefix, !Self.utf16StartsWith(full, req) { continue }
          out.append(Scored(full, 0, fit, baseCost + mt.pen, true, keys))
        }
      }
    }
  }

  private func scoreNameParts(_ s: Stroke, startIdx: Int, out: inout [Scored]) {
    let lefts = leftByStart[startIdx]
    if lefts.isEmpty { return }
    for lp in lefts {
      if !s.read.sees(lp.keys, 0, lp.keys.count) { continue }
      for ei in 0..<s.endCount {
        let rights = rightByEnd[s.endKeys[ei]]
        if rights.isEmpty { continue }
        for rp in rights {
          if lp.ml == rp.ml { continue }
          guard let keys = Self.joinKeys(lp.keys, rp.keys) else { continue }
          let fit = readCost(keys, keys.count, s)
          if fit < 0 { continue }
          out.append(Scored(lp.ml + rp.ml, 0, fit, lp.cost + rp.cost + Self.nameParts16, true, keys))
        }
      }
    }
  }

  func readCost(_ keys: [UInt8], _ len: Int, _ s: Stroke) -> Int {
    if !s.read.sees(keys, 0, len) { return -1 }
    let nats = s.read.cost(keys, len, Float(Self.rejectFit16) / 16.0)
    return nats == Float.greatestFiniteMagnitude ? -1 : Int(16.0 * nats + 0.5)
  }

  // MARK: - Equalizer Whole-Word Scorer (GlideSlotTuner)

  func createEqualizerScorer(
    leftBeforeCursor: String?,
    replaceWord: Bool,
    replaceDeleteLeft: Int,
    prefixMode: Bool,
    typedKeys: String?,
    strokeXs: [Float]?,
    strokeYs: [Float]?,
    strokeMs: [Int64]?,
    strokeCount: Int
  ) -> GlideSlotWordScorer {
    EqualizerScorer(
      decoder: self,
      leftBeforeCursor: leftBeforeCursor,
      replaceWord: replaceWord,
      replaceDeleteLeft: replaceDeleteLeft,
      prefixMode: prefixMode,
      typedKeys: typedKeys,
      strokeXs: strokeXs,
      strokeYs: strokeYs,
      strokeMs: strokeMs,
      strokeCount: strokeCount
    )
  }

  final class EqualizerScorer: GlideSlotWordScorer {
    private let decoder: GlideDecoder
    private let replaceWord: Bool
    private let prefixMode: Bool
    private var standaloneCtxBuf = [Int](repeating: 0, count: 48)
    private let standaloneCtxLen: Int
    private let standalonePrevWord: String
    private let attachTrailingWord: String
    private var attachCtxBuf = [Int](repeating: 0, count: 48)
    private let attachCtxLen: Int
    private let attachPrevWord: String
    private let reading: SwipeReader.Reading?
    private let strokeFollower: SwipeReader.Reading.GroupFollower?
    private var groupIds = [UInt8](repeating: 0, count: GlideDecoder.maxEqualizerGroups)
    private var wordGroups = [Spellings.Group?](repeating: nil, count: GlideDecoder.maxEqualizerGroups)
    private var candBuf = [Int](repeating: 0, count: 32)
    private let lowerKeys: String
    private let collapsedKeys: String
    private let exactMozhi: String?
    private let explicitMozhiCase: Bool
    private var scoreCache: [String: Int] = [:]

    init(
      decoder: GlideDecoder,
      leftBeforeCursor: String?,
      replaceWord: Bool,
      replaceDeleteLeft: Int,
      prefixMode: Bool,
      typedKeys: String?,
      strokeXs: [Float]?,
      strokeYs: [Float]?,
      strokeMs: [Int64]?,
      strokeCount: Int
    ) {
      self.decoder = decoder
      self.replaceWord = replaceWord
      self.prefixMode = prefixMode
      self.scoreCache.reserveCapacity(128)
      let rawLeft = leftBeforeCursor ?? ""
      let rawLen = rawLeft.utf16.count

      let standaloneLeft: String
      if replaceWord {
        if replaceDeleteLeft > 0 && replaceDeleteLeft <= rawLen {
          standaloneLeft = GlideDecoder.utf16Sub(rawLeft, 0, rawLen - replaceDeleteLeft)
        } else {
          let trail = GlideDecoder.trailingMalayalamOrWord(rawLeft)
          standaloneLeft = GlideDecoder.utf16Sub(rawLeft, 0, rawLen - trail.utf16.count)
        }
      } else {
        standaloneLeft = rawLeft
      }
      var sLen = 0
      var sPrev = ""
      if let wp = decoder.wordPieces, !standaloneLeft.isEmpty {
        let prevWords = decoder.extractPrevWords(standaloneLeft, dropTrailingIncomplete: false)
        for pw in prevWords {
          sLen = wp.split(pw, into: &standaloneCtxBuf, at: sLen)
        }
        if let last = prevWords.last { sPrev = last }
      }
      self.standaloneCtxLen = sLen
      self.standalonePrevWord = sPrev

      let attachTrail = GlideDecoder.trailingMalayalamOrWord(rawLeft)
      self.attachTrailingWord = attachTrail
      let attachLeft = GlideDecoder.utf16Sub(rawLeft, 0, max(0, rawLen - attachTrail.utf16.count))
      var aLen = 0
      var aPrev = ""
      if let wp = decoder.wordPieces, !attachLeft.isEmpty {
        let prevWords = decoder.extractPrevWords(attachLeft, dropTrailingIncomplete: false)
        for pw in prevWords {
          aLen = wp.split(pw, into: &attachCtxBuf, at: aLen)
        }
        if let last = prevWords.last { aPrev = last }
      }
      self.attachCtxLen = aLen
      self.attachPrevWord = aPrev

      var r: SwipeReader.Reading? = nil
      if let reader = decoder.swipeReader,
        decoder.spellings != nil,
        let xs = strokeXs,
        let ys = strokeYs,
        let ms = strokeMs,
        strokeCount >= 2,
        xs.count >= strokeCount,
        ys.count >= strokeCount
      {
        var travelled: Float = 0
        for i in 1..<strokeCount {
          travelled += GlideDecoder.dist(xs[i] - xs[i - 1], ys[i] - ys[i - 1])
        }
        if travelled >= GlideDecoder.minStroke && travelled < GlideDecoder.longestStroke {
          r = reader.read(
            xs: xs, ys: ys, ms: ms, count: strokeCount,
            keyX: decoder.keyX, keyY: decoder.keyY, keyValid: decoder.keyValid
          )
        }
      }
      self.reading = r
      self.strokeFollower = r?.groupFollower(longest: GlideDecoder.maxEqualizerGroups)

      let clean = GlideDecoder.extractAsciiLetters(typedKeys)
      self.lowerKeys = GlideDecoder.asciiLowerCase(clean)
      self.collapsedKeys = GlideDecoder.collapseRepeats(self.lowerKeys)
      self.explicitMozhiCase = clean != self.lowerKeys
      self.exactMozhi = (r == nil && !clean.isEmpty) ? decoder.mozhiReader?.read(clean) : nil
    }

    func scoreWordCost16(_ candidateWord: String, deleteLeft: Int, attach: Bool) -> Int {
      if candidateWord.isEmpty { return 1024 }
      let isSandhiAttach = attach && !replaceWord && !attachTrailingWord.isEmpty
      let cacheKey = isSandhiAttach ? "\(deleteLeft)\t\(candidateWord)" : candidateWord
      if let cached = scoreCache[cacheKey] { return cached }

      let fullWord: String
      let ctxBuf: [Int]
      let ctxLen: Int
      let prevWord: String
      if isSandhiAttach {
        let keep = max(0, attachTrailingWord.utf16.count - max(0, deleteLeft))
        fullWord = GlideDecoder.utf16Sub(attachTrailingWord, 0, keep) + candidateWord
        ctxBuf = attachCtxBuf
        ctxLen = attachCtxLen
        prevWord = attachPrevWord
      } else {
        fullWord = candidateWord
        ctxBuf = standaloneCtxBuf
        ctxLen = standaloneCtxLen
        prevWord = standalonePrevWord
      }

      let lmCost = wholeWordLmCost16(fullWord, ctxBuf: ctxBuf, ctxLen: ctxLen, prevWord: prevWord)
      let fitCost = inputFitCost16(candidateWord)
      let total = lmCost + fitCost
      scoreCache[cacheKey] = total
      return total
    }

    private func wholeWordLmCost16(
      _ fullWord: String, ctxBuf: [Int], ctxLen: Int, prevWord: String
    ) -> Int {
      let lex = decoder.wordCostByte(fullWord)
      let pers = decoder.personal.wordCostOf(fullWord)
      let uni: Int
      if lex >= 0 && pers >= 0 {
        uni = min(lex, pers)
      } else {
        uni = lex >= 0 ? lex : pers
      }

      var subword = -1
      if let wp = decoder.wordPieces {
        let cLen = wp.split(fullWord, into: &candBuf, at: 0)
        if cLen > 0 {
          subword = wp.cost(before: ctxBuf, beforeCount: ctxLen, pieces: candBuf, count: cLen)
          if !prevWord.isEmpty {
            subword = max(0, subword - decoder.personal.bigramBonusOf(prevWord, fullWord))
          }
        }
      }

      var lm: Int
      if uni >= 0 {
        lm = subword >= 0 ? (uni + subword) / 2 : uni
      } else {
        let charLm = decoder.marginalSeqCost16(fullWord)
        let base: Int
        if subword >= 0 && charLm >= 0 {
          base = (subword + charLm) / 2
        } else if subword >= 0 {
          base = subword
        } else if charLm >= 0 {
          base = charLm
        } else {
          base = 320
        }
        let oovPen = (prefixMode && decoder.aksharaPrefixMass(fullWord, "") > 1e-6) ? 48 : 112
        lm = base + oovPen
      }
      if GlideDecoder.canonicalChilluLOrNull(fullWord) != nil {
        lm += GlideDecoder.brokenChilluLPen16
      }
      return lm
    }

    private func inputFitCost16(_ candidateWord: String) -> Int {
      if reading != nil && strokeFollower != nil {
        return scoreStrokeFit16(candidateWord)
      }
      if !lowerKeys.isEmpty {
        return scoreTypedKeysFit16(candidateWord)
      }
      return 0
    }

    private func scoreStrokeFit16(_ word: String) -> Int {
      guard let sp = decoder.spellings, !word.isEmpty else { return 0 }
      let chars = Array(word.utf16)
      let n = sp.split(chars, from: 0, to: chars.count, out: &groupIds)
      if n <= 0 || n > GlideDecoder.maxEqualizerGroups {
        return GlideDecoder.maxEqualizerStrokeFit16
      }
      var best = evalStrokeGroups(n, spelt: sp.bySound, cap16: GlideDecoder.maxEqualizerStrokeFit16)
      let engCap = min(GlideDecoder.maxEqualizerStrokeFit16, best - GlideDecoder.borrowed16)
      if engCap > 0 {
        let eng = evalStrokeGroups(n, spelt: sp.asInEnglish, cap16: engCap)
        if eng < GlideDecoder.maxEqualizerStrokeFit16 {
          best = min(best, eng + GlideDecoder.borrowed16)
        }
      }
      return best
    }

    private func evalStrokeGroups(_ n: Int, spelt: [Spellings.Group], cap16: Int) -> Int {
      guard let reading = reading, let follower = strokeFollower else {
        return GlideDecoder.maxEqualizerStrokeFit16
      }
      let floorVal = reading.chanceAt(Float(cap16) / 16.0)
      for d in 0..<n {
        let g = spelt[Int(groupIds[d])]
        wordGroups[d] = g
        let prevEnd = d == 0 ? -1 : wordGroups[d - 1]!.end
        if follower.set(d + 1, g, prevEnd, floorVal) < floorVal {
          return GlideDecoder.maxEqualizerStrokeFit16
        }
      }
      let nats = reading.costOf(Double(follower.after(n).atEnd()))
      if !nats.isFinite || nats > Float(cap16) / 16.0 {
        return GlideDecoder.maxEqualizerStrokeFit16
      }
      return min(cap16, GlideDecoder.javaRound(16.0 * nats))
    }

    private func scoreTypedKeysFit16(_ word: String) -> Int {
      let bonus = (explicitMozhiCase && word == exactMozhi) ? -32 : 0
      if let tr = decoder.transliterator {
        let pc = tr.pairCost16(lowerKeys, word)
        if pc >= 0 {
          return max(0, GlideDecoder.javaRound(0.45 * Float(pc) - 7.5 * Float(word.utf16.count)) + bonus)
        }
      }
      let approx = primaryKeysOf(word)
      if approx.isEmpty { return 320 + bonus }
      let dist = GlideDecoder.editDistanceCapped(collapsedKeys, approx, cap: 6)
      return max(0, 200 + dist * 44 + bonus)
    }

    private func primaryKeysOf(_ word: String) -> String {
      guard let sp = decoder.spellings, !word.isEmpty else { return "" }
      let chars = Array(word.utf16)
      let n = sp.split(chars, from: 0, to: chars.count, out: &groupIds)
      if n <= 0 { return "" }
      var out: [UInt8] = []
      out.reserveCapacity(n * 2)
      for i in 0..<n {
        let g = sp.bySound[Int(groupIds[i])]
        if g.keys.isEmpty { continue }
        for k in g.keys[0] {
          let ch = 97 &+ k
          if out.isEmpty || out[out.count - 1] != ch {
            out.append(ch)
          }
        }
      }
      return String(decoding: out, as: UTF8.self)
    }

    func suggestSlotAksharas(
      prefix: String,
      suffix: String,
      currentSlot: String,
      deleteLeft: Int,
      attach: Bool,
      maxResults: Int
    ) -> [String] {
      if decoder.wordCount == 0 || maxResults <= 0 { return [] }
      let fullPrefix: String
      if attach && !replaceWord && !attachTrailingWord.isEmpty {
        let keep = max(0, attachTrailingWord.utf16.count - max(0, deleteLeft))
        fullPrefix = GlideDecoder.utf16Sub(attachTrailingWord, 0, keep) + prefix
      } else {
        fullPrefix = prefix
      }
      if fullPrefix.isEmpty { return [] }
      let lo = decoder.boundOf(fullPrefix, "", 0)
      let hi = decoder.boundOf(fullPrefix, "", 1)
      if lo >= hi { return [] }

      let sufUnits = Array(suffix.utf16)
      let pLen = fullPrefix.utf16.count
      var bestAk = [String](repeating: "", count: maxResults)
      var bestCost = [Int](repeating: 0, count: maxResults)
      var found = 0
      if hi - lo <= GlideDecoder.maxEqualizerLexFullScan {
        scanLexSlotRange(
          lo: lo, hi: hi, pLen: pLen, suffixUnits: sufUnits,
          bestAk: &bestAk, bestCost: &bestCost, found: &found, maxResults: maxResults
        )
      } else {
        let family = GlideDecoder.onsetFamilyChars(currentSlot)
        for chU in family {
          let ch = GlideDecoder.utf16String([chU])
          let subLo = decoder.boundOf(fullPrefix, ch, 0)
          let subHi = min(decoder.boundOf(fullPrefix, ch, 1), subLo + GlideDecoder.maxEqualizerLexOnsetScan)
          if subLo < subHi {
            scanLexSlotRange(
              lo: subLo, hi: subHi, pLen: pLen, suffixUnits: sufUnits,
              bestAk: &bestAk, bestCost: &bestCost, found: &found, maxResults: maxResults
            )
          }
        }
      }
      if found == 0 { return [] }
      return Array(bestAk[0..<found])
    }

    private func scanLexSlotRange(
      lo: Int,
      hi: Int,
      pLen: Int,
      suffixUnits: [UInt16],
      bestAk: inout [String],
      bestCost: inout [Int],
      found: inout Int,
      maxResults: Int
    ) {
      let sLen = suffixUnits.count
      for i in lo..<hi {
        let off = Int(decoder.wOff[i])
        let wLen = Int(decoder.wOff[i + 1]) - off
        let midLen = wLen - pLen - sLen
        if midLen <= 0 || midLen > 8 { continue }
        if pLen > 0 && GlideDecoder.isMalayalamCombining(decoder.wPool[off + pLen]) { continue }
        if sLen > 0 {
          let sOff = off + wLen - sLen
          var match = true
          for j in 0..<sLen {
            if decoder.wPool[sOff + j] != suffixUnits[j] { match = false; break }
          }
          if !match { continue }
        }
        let cost = Int(decoder.wCost[i])
        if found == maxResults && cost >= bestCost[maxResults - 1] { continue }
        let midUnits = decoder.wPool.copyUnits(from: off + pLen, to: off + pLen + midLen)
        if MalayalamText.nextAksharaStep(midUnits, start: 0) != midLen { continue }
        let mid = GlideDecoder.utf16String(midUnits)
        var existing = -1
        for k in 0..<found {
          if bestAk[k] == mid { existing = k; break }
        }
        if existing >= 0 {
          if cost < bestCost[existing] {
            bestCost[existing] = cost
            var pos = existing
            while pos > 0 && bestCost[pos] < bestCost[pos - 1] {
              bestCost.swapAt(pos, pos - 1)
              bestAk.swapAt(pos, pos - 1)
              pos -= 1
            }
          }
        } else {
          var pos = found < maxResults ? found : maxResults - 1
          if found < maxResults { found += 1 }
          while pos > 0 && cost < bestCost[pos - 1] {
            bestCost[pos] = bestCost[pos - 1]
            bestAk[pos] = bestAk[pos - 1]
            pos -= 1
          }
          bestCost[pos] = cost
          bestAk[pos] = mid
        }
      }
    }
  }

  static func trailingMalayalamOrWord(_ left: String?) -> String {
    guard let left = left, !left.isEmpty else { return "" }
    let units = Array(left.utf16)
    let end = units.count
    var start = end
    while start > 0 {
      let c = units[start - 1]
      if MalayalamText.isMalayalamBlock(c) || c == 0x200D || c == 0x200C {
        start -= 1
      } else {
        break
      }
    }
    return start < end ? utf16String(units, start, end) : ""
  }

  static func extractAsciiLetters(_ s: String?) -> String {
    guard let s = s, !s.isEmpty else { return "" }
    var out: [UInt8] = []
    out.reserveCapacity(s.utf8.count)
    for c in s.utf8 {
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
        out.append(c)
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  static func collapseRepeats(_ s: String?) -> String {
    guard let s = s else { return "" }
    let units = Array(s.utf16)
    if units.count <= 1 { return s }
    var out: [UInt16] = []
    out.reserveCapacity(units.count)
    var prev: UInt16 = 0
    for c in units {
      if c != prev {
        out.append(c)
        prev = c
      }
    }
    return utf16String(out)
  }

  static func editDistanceCapped(_ a: String, _ b: String, cap: Int) -> Int {
    let au = Array(a.utf16)
    let bu = Array(b.utf16)
    let n = au.count
    let m = bu.count
    if abs(n - m) >= cap { return cap }
    var prev = [Int](0...m)
    var curr = [Int](repeating: 0, count: m + 1)
    for i in 1...max(1, n) {
      if i > n { break }
      curr[0] = i
      var rowMin = i
      let ca = au[i - 1]
      for j in 1...max(1, m) {
        if j > m { break }
        let sub = prev[j - 1] + (ca == bu[j - 1] ? 0 : 1)
        let ins = curr[j - 1] + 1
        let del = prev[j] + 1
        let v = min(sub, min(ins, del))
        curr[j] = v
        if v < rowMin { rowMin = v }
      }
      if rowMin >= cap { return cap }
      swap(&prev, &curr)
    }
    return min(cap, prev[m])
  }

  static func onsetFamilyChars(_ slot: String?) -> [UInt16] {
    guard let slot = slot, !slot.isEmpty else { return [] }
    let c0 = utf16CharAt(slot, 0)
    switch c0 {
    case 0x0D15: return [0x0D15, 0x0D16, 0x0D17]
    case 0x0D16: return [0x0D16, 0x0D15, 0x0D17]
    case 0x0D17: return [0x0D17, 0x0D18, 0x0D15]
    case 0x0D1A: return [0x0D1A, 0x0D1B, 0x0D1C]
    case 0x0D1C: return [0x0D1C, 0x0D1D, 0x0D1A]
    case 0x0D1F: return [0x0D1F, 0x0D24, 0x0D20, 0x0D21]
    case 0x0D21: return [0x0D21, 0x0D26, 0x0D1F, 0x0D22]
    case 0x0D23: return [0x0D23, 0x0D28, 0x0D7A, 0x0D7B]
    case 0x0D24: return [0x0D24, 0x0D1F, 0x0D25, 0x0D26]
    case 0x0D26: return [0x0D26, 0x0D21, 0x0D27, 0x0D24]
    case 0x0D28: return [0x0D28, 0x0D23, 0x0D1E, 0x0D7B, 0x0D7A]
    case 0x0D2A: return [0x0D2A, 0x0D2B, 0x0D2C]
    case 0x0D2C: return [0x0D2C, 0x0D2D, 0x0D2A, 0x0D35]
    case 0x0D2E: return [0x0D2E, 0x0D28]
    case 0x0D2F: return [0x0D2F, 0x0D35]
    case 0x0D30: return [0x0D30, 0x0D31, 0x0D7C]
    case 0x0D31: return [0x0D31, 0x0D30, 0x0D7C]
    case 0x0D32: return [0x0D32, 0x0D33, 0x0D34, 0x0D7D, 0x0D7E]
    case 0x0D33: return [0x0D33, 0x0D32, 0x0D34, 0x0D7E, 0x0D7D]
    case 0x0D34: return [0x0D34, 0x0D33, 0x0D32]
    case 0x0D35: return [0x0D35, 0x0D2C, 0x0D2F]
    case 0x0D36: return [0x0D36, 0x0D38, 0x0D37]
    case 0x0D37: return [0x0D37, 0x0D36, 0x0D38]
    case 0x0D38: return [0x0D38, 0x0D36, 0x0D37]
    case 0x0D7A: return [0x0D7A, 0x0D7B, 0x0D23, 0x0D28]
    case 0x0D7B: return [0x0D7B, 0x0D7A, 0x0D28, 0x0D23]
    case 0x0D7D: return [0x0D7D, 0x0D7E, 0x0D32, 0x0D33]
    case 0x0D7E: return [0x0D7E, 0x0D7D, 0x0D33, 0x0D32]
    default: return [c0]
    }
  }
}
