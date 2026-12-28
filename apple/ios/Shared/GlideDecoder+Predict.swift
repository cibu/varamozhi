import Foundation

// MARK: - Next-Word, Suffix, Sandhi, and Verbal Morphology Predictions

extension GlideDecoder {
  private static let extraVerbSuffixes: [String] = [
    "\u{0D23}\u{0D02}", // ണം
    "\u{0D3E}\u{0D02}", // ാം
    "\u{0D3E}\u{0D28}\u{0D41}\u{0D33}\u{0D4D}\u{0D33}", // ാനുള്ള
    "\u{0D23}\u{0D2E}\u{0D46}\u{0D28}\u{0D4D}\u{0D28}\u{0D4D}", // ണമെന്ന്
    "\u{0D30}\u{0D41}\u{0D24}\u{0D4D}", // രുത്
    "\u{0D3E}\u{0D24}\u{0D46}", // ാതെ
    "\u{0D1F}\u{0D4D}\u{0D1F}\u{0D46}", // ട്ടെ
    "\u{0D3E}\u{0D31}\u{0D41}\u{0D23}\u{0D4D}\u{0D1F}\u{0D4D}", // ാറുണ്ട്
    "\u{0D3E}\u{0D28}\u{0D3E}\u{0D2F}\u{0D3F}", // ാനായി
    "\u{0D23}\u{0D4B}", // ണോ
    "\u{0D3E}\u{0D24}\u{0D4D}\u{0D24}", // ാത്ത
    "\u{0D3E}\u{0D2E}\u{0D4B}", // ാമോ
    "\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", // ല്ലേ
    "\u{0D23}\u{0D2E}\u{0D46}\u{0D28}\u{0D4D}\u{0D28}", // ണമെന്ന
    "\u{0D3E}\u{0D31}\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}", // ാറില്ല
    "\u{0D23}\u{0D2E}\u{0D46}\u{0D19}\u{0D4D}\u{0D15}\u{0D3F}\u{0D7D}", // ണമെങ്കിൽ
    "\u{0D23}\u{0D2E}\u{0D32}\u{0D4D}\u{0D32}\u{0D4B}", // ണമല്ലോ
    "\u{0D23}\u{0D47}", // ണേ
    "\u{0D23}\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}", // ണില്ല
    "\u{0D23}\u{0D2E}\u{0D3E}\u{0D2F}\u{0D3F}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}", // ണമായിരുന്നു
  ]
  private static let extraVerbPen: [Int] = [
    24, 26, 38, 44, 46, 46, 48, 48, 48, 48, 50, 52, 54, 54, 56, 56, 58, 58, 59, 62,
  ]

  private static let passiveVerbSuffixes: [String] = [
    "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D4D}\u{0D1F}", // പ്പെട്ട
    "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D41}", // പ്പെട്ടു
    "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}", // പ്പെടുന്നു
    "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}", // പ്പെടുന്ന
    "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D41}\u{0D02}", // പ്പെടും
    "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D41}\u{0D15}", // പ്പെടുക
  ]
  private static let passiveVerbPen: [Int] = [44, 48, 52, 54, 56, 62]

  private static let modalNaTails: [String] = [
    "\u{0D02}", // ം
    "\u{0D2E}\u{0D46}\u{0D28}\u{0D4D}\u{0D28}\u{0D4D}", // മെന്ന്
    "\u{0D4B}", // ോ
    "\u{0D2E}\u{0D46}\u{0D28}\u{0D4D}\u{0D28}", // മെന്ന
    "\u{0D2E}\u{0D46}\u{0D19}\u{0D4D}\u{0D15}\u{0D3F}\u{0D7D}", // മെങ്കിൽ
    "\u{0D2E}\u{0D32}\u{0D4D}\u{0D32}\u{0D4B}", // മല്ലോ
    "\u{0D32}\u{0D4D}\u{0D32}\u{0D4B}", // ല്ലോ (e.g. പറയണല്ലോ)
    "\u{0D47}", // േ
    "\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}", // ില്ല
    "\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", // ല്ലേ (e.g. പറയണല്ലേ)
    "\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", // ില്ലേ (e.g. പറയണില്ലേ)
    "\u{0D2E}\u{0D3E}\u{0D2F}\u{0D3F}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}", // മായിരുന്നു
  ]
  private static let modalNaPen: [Int] = [0, 34, 38, 42, 46, 48, 48, 48, 50, 52, 52, 54]

  private static let modalNamaTails: [String] = [
    "\u{0D46}\u{0D28}\u{0D4D}\u{0D28}\u{0D4D}", // െന്ന്
    "\u{0D46}\u{0D28}\u{0D4D}\u{0D28}", // െന്ന
    "\u{0D46}\u{0D19}\u{0D4D}\u{0D15}\u{0D3F}\u{0D7D}", // െങ്കിൽ
    "\u{0D32}\u{0D4D}\u{0D32}\u{0D4B}", // ല്ലോ
    "\u{0D3E}\u{0D2F}\u{0D3F}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}", // ായിരുന്നു
  ]
  private static let modalNamaPen: [Int] = [34, 42, 46, 48, 54]

  private static let extraPastSuffixes: [String] = [
    "\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}", // ില്ല
    "\u{0D24}\u{0D3E}\u{0D23}\u{0D4D}", // താണ്
    "\u{0D3F}\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", // ില്ലേ
    "\u{0D24}\u{0D3E}\u{0D23}\u{0D4B}", // താണോ
    "\u{0D24}\u{0D3F}\u{0D28}\u{0D3E}\u{0D7D}", // തിനാൽ
    "\u{0D32}\u{0D4D}\u{0D32}\u{0D47}", // ല്ലേ
    "\u{0D24}\u{0D32}\u{0D4D}\u{0D32}", // തല്ല
    "\u{0D3F}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D4B}", // ിരുന്നോ
    "\u{0D24}\u{0D41}\u{0D15}\u{0D4A}\u{0D23}\u{0D4D}\u{0D1F}\u{0D4D}", // തുകൊണ്ട്
  ]
  private static let extraPastPen: [Int] = [40, 42, 50, 54, 54, 54, 56, 56, 58]

  private static let commonMlStarters: [String] = [
    "ഞാൻ", "എൻ്റെ", "ഒരു", "ഈ", "നല്ല",
    "എന്ന്", "എന്നാൽ", "എന്നാണ്", "എന്നത്",
    "എന്ത്", "എന്താണ്", "എന്താ", "എന്തെങ്കിലും",
    "അതിൽ", "അതിൻ്റെ", "അതിനെ", "അതിന്",
    "അവൻ", "അവൾ", "അവർ", "അവരുടെ", "അവിടെ",
    "അല്ലാതെ", "അല്ലായിരുന്നു", "അല്ലാതെയുള്ള",
    "ഇതിൽ", "ഇതിൻ്റെ", "ഇതിനെ", "ഇതിന്",
    "നമ്മൾ", "നമ്മുടെ", "നമ്മളെ",
    "നിങ്ങൾ", "നിങ്ങളുടെ", "നിങ്ങൾക്ക്", "നിങ്ങളെ",
    "പറഞ്ഞു", "പറയാൻ", "പറയുന്നത്", "പറയണം",
    "ചെയ്യാൻ", "ചെയ്യുന്നത്", "ചെയ്യണം", "ചെയ്യാം",
    "വരാൻ", "വരുന്നത്", "വരണം", "വരാം",
  ]

  private static let commonEnStarters: [String] = [
    "I", "The", "We", "You", "This", "That", "Please", "Thanks",
    "What", "When", "Where", "How", "Can", "Will", "Yes", "No", "Sure", "Okay", "Hello", "Good",
  ]

  private static let cachedStaticStarters: [SpacePrediction] = {
    commonMlStarters.enumerated().map { idx, w in
      SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: 320 + idx)
    }
  }()

  // MARK: - Top-Level Next-Word & Suffix Entry Points

  /// Predicts the top high-confidence continuation for the Space-flick ghost pill, or `nil` when no
  /// prediction clears the calm confidence bar.
  func predictNext(_ leftBeforeCursor: String?, wordGoesOn: Bool) -> SpacePrediction? {
    let list = predictNextList(leftBeforeCursor, wordGoesOn: wordGoesOn, maxResults: 1)
    return list.first
  }

  /// Predicts a ranked list of continuations for the Space-flick pill, Suggest bar, and chooser
  /// pane. When `eagerAutofill` is true, enables relaxed thresholds, 1- to 2-char prefix
  /// completions, partial subword-LM continuations, and next-word predictions after complete words
  /// even before a trailing space is typed.
  func predictNextList(
    _ leftBeforeCursor: String?,
    wordGoesOn: Bool,
    maxResults: Int,
    eagerAutofill: Bool = false
  ) -> [SpacePrediction] {
    guard let leftBeforeCursor, !leftBeforeCursor.isEmpty, !wordGoesOn, maxResults > 0 else {
      return []
    }
    let units = Array(leftBeforeCursor.utf16)
    let last = units[units.count - 1]
    if last == 0x0020 || last == 0x0009 || last == 0x00A0 {
      return predictNextWordList(leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill)
    }
    if symOfChar(last) >= 0 {
      let inWord = predictWordSuffixList(
        leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill
      )
      return eagerAutofill
        ? appendNextWordsAfterCompleteWord(leftBeforeCursor, current: inWord, maxResults: maxResults)
        : inWord
    }
    return predictEnglishForTail(leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill)
  }

  func appendNextWordsAfterCompleteWord(
    _ leftBeforeCursor: String,
    current: [SpacePrediction],
    maxResults: Int
  ) -> [SpacePrediction] {
    let word = cleanLeft(leftBeforeCursor)
    let wUnits = Array(word.utf16)
    let wLen = wUnits.count
    if wLen < 2 {
      return current
    }
    let w = findWord(word)
    let p = personalIndex(word)
    let last = wUnits[wLen - 1]
    let pEnd = wordEndProbability(word)
    let closesWord = last == Self.anusvara || last == Self.virama || MalayalamText.isAtomicChillu(last)
    let shortFragment = wLen <= 2 && pEnd < 0.25 && w < 0 && p < 0
    let looksComplete = !shortFragment
      && ((w >= 0
        && ((Int(wFlags[w]) & Self.wfNoEndings) != 0
          || pEnd >= 0.14
          || closesWord
          || (wLen >= 3 && Int(wCost[w]) <= 186)))
        || p >= 0
        || (closesWord && pEnd >= 0.08 && !hasOpenedChilluMass(word))
        || pEnd >= 0.16
        || (current.isEmpty && lmCostOfText(0, word) <= 72 * wLen))
    if !looksComplete {
      return current
    }
    let reserveNext =
      maxResults >= 48
      ? min(20, max(12, maxResults / 3))
      : min(6, max(1, maxResults / 3))
    let wantNext = current.isEmpty ? maxResults : max(maxResults - current.count, reserveNext)
    if wantNext <= 0 {
      return current
    }
    let nextWords = predictNextWordList(leftBeforeCursor + " ", maxResults: wantNext, eagerAutofill: true)
    if nextWords.isEmpty {
      return current
    }
    let keepInWord =
      current.count + nextWords.count <= maxResults
      ? current.count
      : min(current.count, max(0, maxResults - min(reserveNext, nextWords.count)))
    var out = [SpacePrediction]()
    out.reserveCapacity(maxResults)
    var seen = Set<String>()
    seen.reserveCapacity(maxResults * 2)
    for i in 0..<keepInWord {
      let sp = current[i]
      out.append(sp)
      seen.insert(sp.display)
    }
    for nw in nextWords {
      if out.count >= maxResults { break }
      if nw.text != word && !seen.contains(nw.display) {
        out.append(nw)
        seen.insert(nw.display)
      }
    }
    return out
  }

  static func byPredScore(_ a: SpacePrediction, _ b: SpacePrediction) -> Bool {
    PrefixGroupClusterer.byPredScore(a, b)
  }

  static func putBetterPrediction(_ map: inout [String: SpacePrediction], _ pred: SpacePrediction) {
    let key = "\(pred.deleteLeft)\u{0000}\(pred.text)"
    if let prev = map[key] {
      if pred.score < prev.score {
        map[key] = pred
      }
    } else {
      map[key] = pred
    }
  }

  // MARK: - Next Malayalam Word Predictions

  func predictNextWordList(
    _ leftBeforeCursor: String,
    maxResults: Int,
    eagerAutofill: Bool
  ) -> [SpacePrediction] {
    let leftUnits = Array(leftBeforeCursor.utf16)
    var trimEnd = leftUnits.count
    while trimEnd > 0 {
      let c = leftUnits[trimEnd - 1]
      if c == 0x0020 || c == 0x0009 || c == 0x00A0 {
        trimEnd -= 1
      } else {
        break
      }
    }
    if trimEnd <= 0 {
      return []
    }
    if symOfChar(leftUnits[trimEnd - 1]) < 0 {
      if let prevLatin = Self.previousLatinWordForBigram(leftBeforeCursor) {
        return englishNextWordPredictions(prevLatin, maxResults: maxResults)
      }
      return []
    }
    let ctxWords = extractPrevWords(leftBeforeCursor, dropTrailingIncomplete: false)
    if ctxWords.isEmpty {
      return []
    }
    let prevWord = ctxWords[ctxWords.count - 1]
    let prevWordLen = prevWord.utf16.count
    let pers = personal
    if eagerAutofill
      && findWord(prevWord) < 0
      && personalIndex(prevWord) < 0
      && pers.bigramKeys.isEmpty
      && lmCostOfText(0, prevWord) > 78 * prevWordLen
    {
      return []
    }
    var ctxBuf = [Int](repeating: 0, count: 48)
    var ctxLen = 0
    for cw in ctxWords {
      ctxLen = wordPieces.split(cw, into: &ctxBuf, at: ctxLen)
    }
    if ctxLen == 0 {
      return []
    }
    let h2 = ctxLen >= 2 ? ctxBuf[ctxLen - 2] : WordPieces.nothing
    let h1 = ctxBuf[ctxLen - 1]

    var byWord: [String: SpacePrediction] = [:]
    byWord.reserveCapacity(32)
    var rawCostByWord: [String: Int] = [:]
    rawCostByWord.reserveCapacity(32)
    var hasCalmTrigger = false

    // 1. Personal VMP2 word bigrams (strongest signal when the owner writes this pair often).
    if !pers.bigramKeys.isEmpty {
      var pfxUnits = Array(prevWord.utf16)
      pfxUnits.append(GlidePersonal.pairSep)
      var idx = lowerBoundPersonalBigram(pfxUnits)
      var candBuf = [Int](repeating: 0, count: 16)
      while idx < pers.bigramKeys.count
        && Self.utf16StartsWithUnits(pers.bigramKeys[idx], pfxUnits)
      {
        let nextUnits = Array(pers.bigramKeys[idx][pfxUnits.count...])
        let bonus = pers.bigramBonus[idx]
        idx += 1
        if nextUnits.count < 2 || nextUnits.count > 14 {
          continue
        }
        let next = Self.utf16String(nextUnits)
        if !GlidePersonal.isLearnable(next) {
          continue
        }
        // Only treat as next word if it is a known/personal whole word (not a bound chunk).
        if findWord(next) < 0 && personalIndex(next) < 0 {
          continue
        }
        let cLen = wordPieces.split(next, into: &candBuf, at: 0)
        if cLen <= 0 {
          continue
        }
        let cond = wordPieces.cost(before: ctxBuf, beforeCount: ctxLen, pieces: candBuf, count: cLen)
        let rank = cond - bonus * 2
        if bonus >= 16 || cond <= Self.predictNextListMaxCost16 + bonus {
          let raw = max(0, cond - bonus)
          if bonus >= 20 || cond <= Self.predictNextMaxCost16 + bonus {
            hasCalmTrigger = true
          }
          Self.addNextWordCandidate(&byWord, &rawCostByWord, word: next, rankScore: rank, rawCost: raw)
        }
      }
    }

    let maxListTg =
      eagerAutofill ? Self.predictNextListMaxCost16 + 44 : Self.predictNextListMaxCost16
    let maxListBg =
      eagerAutofill ? Self.predictNextListMaxCost16 + 50 : Self.predictNextListMaxCost16 + 6
    let maxC2 =
      eagerAutofill ? Self.predictNextListMaxCost16 + 52 : Self.predictNextListMaxCost16 + 8
    let maxGeneric =
      eagerAutofill ? Self.predictGenericMaxCost16 + 76 : Self.predictGenericMaxCost16 + 14
    let minLiftTg = eagerAutofill ? -16 : Self.predictNextMinLift16 - 10
    let minLiftBg = eagerAutofill ? -16 : Self.predictNextMinLift16 - 8
    let tgScanCap = eagerAutofill ? 256 : 128
    let bgScanCap = eagerAutofill ? 256 : 128
    let minBgPieceLen = eagerAutofill ? 2 : 3
    let endPenMax = eagerAutofill ? 32 : 18
    let gibberishPrev = eagerAutofill
      && findWord(prevWord) < 0
      && personalIndex(prevWord) < 0
      && lmCostOfText(0, prevWord) > 78 * prevWordLen

    // 2. VMG4 SWNG 3-gram word starts matching (h2, h1).
    let tgPrefix = (Int64(h2) << 32) | (Int64(h1) << 16)
    let tgPrefixHi = UInt64(bitPattern: tgPrefix) >> 16
    var ti = wordPieces.placeOfTriple(tgPrefix)
    var tgScanned = 0
    var contWords: [String] = []
    contWords.reserveCapacity(6)
    var contCosts = [Int](repeating: 0, count: 6)
    while !gibberishPrev
      && ti < wordPieces.triples.count
      && (UInt64(bitPattern: wordPieces.triples[ti]) >> 16) == tgPrefixHi
      && tgScanned < tgScanCap
    {
      let t = Int(wordPieces.triples[ti] & 0xFFFF)
      let c3 = Int(wordPieces.tripleCost[ti])
      ti += 1
      tgScanned += 1
      if t < 2 || t - 2 >= wordPieces.text.count || c3 > maxListTg {
        continue
      }
      let piece = wordPieces.text[t - 2]
      let pUnits = Array(piece.utf16)
      if pUnits.count < 2 || pUnits[0] != WordPieces.wordStart {
        continue
      }
      let stem = Self.utf16String(pUnits, 1, pUnits.count)
      let lift = wordPieces.costAlone(t) - c3
      let endPen = tokenWordEndPenalty(h1, t)
      if isRealNextWord(stem, eager: eagerAutofill) && stem != prevWord && endPen <= endPenMax {
        let fullCost = c3 + endPen
        let triggerMax =
          Self.isGenericFillerWord(stem) ? Self.predictGenericMaxCost16 : Self.predictNextMaxCost16
        if fullCost <= triggerMax
          && (fullCost <= Self.predictNextHighConf16 || lift >= Self.predictNextMinLift16)
        {
          hasCalmTrigger = true
        }
        let listMax = Self.isGenericFillerWord(stem) ? maxGeneric : maxListTg
        if fullCost <= listMax
          && (fullCost <= Self.predictNextHighConf16 + 12 || lift >= minLiftTg)
        {
          let rank = fullCost - min(20, max(0, lift / 2))
          Self.addNextWordCandidate(&byWord, &rawCostByWord, word: stem, rankScore: rank, rawCost: fullCost)
        }
      }
      // Reconstruct 2- or 3-piece complete Malayalam words (e.g. ▁ചെയ് + തു -> ചെയ്തു).
      if c3 <= maxListTg - 2 {
        let contN = collectPieceContinuations(
          prevTok: h1,
          t1: t,
          stem: stem,
          baseCost: c3,
          maxCost: maxListTg + 10,
          eager: eagerAutofill,
          outWords: &contWords,
          outCosts: &contCosts
        )
        for ci in 0..<contN {
          let joined = contWords[ci]
          if joined == prevWord {
            continue
          }
          let totalCost = contCosts[ci]
          let triggerMax =
            Self.isGenericFillerWord(joined)
            ? Self.predictGenericMaxCost16
            : Self.predictNextMaxCost16 + 8
          if totalCost <= triggerMax
            && (totalCost <= Self.predictNextHighConf16 + 8 || lift >= Self.predictNextMinLift16)
          {
            hasCalmTrigger = true
          }
          let listMax = Self.isGenericFillerWord(joined) ? maxGeneric : maxListTg + 10
          if totalCost <= listMax
            && (totalCost <= Self.predictNextHighConf16 + 16 || lift >= minLiftTg)
          {
            let rank = totalCost - min(20, max(0, lift / 2))
            Self.addNextWordCandidate(
              &byWord, &rawCostByWord, word: joined, rankScore: rank, rawCost: totalCost
            )
          }
        }
      }
    }

    // 3. Backoff to VMG4 SWNG 2-gram word starts on h1.
    var bow3 = 0
    let iCtx = wordPieces.findPair(h2, h1)
    if iCtx >= 0 {
      bow3 = Int(wordPieces.pairFallback[iCtx])
    }
    let effBow3 = eagerAutofill ? min(bow3, 40) : bow3
    let bgPrefix = UInt32(h1) << 16
    var bi = wordPieces.placeOfPair(unsignedKey: bgPrefix)
    var bgScanned = 0
    while !gibberishPrev
      && bi < wordPieces.pairs.count
      && (UInt32(bitPattern: wordPieces.pairs[bi]) >> 16) == UInt32(h1)
      && bgScanned < bgScanCap
    {
      let t = Int(wordPieces.pairs[bi] & 0xFFFF)
      let rawC2 = Int(wordPieces.pairCost[bi])
      let c2 = effBow3 + rawC2
      bi += 1
      bgScanned += 1
      if t < 2 || t - 2 >= wordPieces.text.count || c2 > maxC2 {
        continue
      }
      let piece = wordPieces.text[t - 2]
      let pUnits = Array(piece.utf16)
      if pUnits.count < minBgPieceLen || pUnits[0] != WordPieces.wordStart {
        continue
      }
      let stem = Self.utf16String(pUnits, 1, pUnits.count)
      let lift = wordPieces.costAlone(t) - rawC2
      let endPen = tokenWordEndPenalty(h1, t)
      if isRealNextWord(stem, eager: eagerAutofill) && stem != prevWord && endPen <= endPenMax {
        let fullCost = c2 + endPen
        let triggerMax =
          Self.isGenericFillerWord(stem) ? Self.predictGenericMaxCost16 : Self.predictNextMaxCost16
        if fullCost <= triggerMax
          && (fullCost <= Self.predictNextHighConf16 || lift >= Self.predictNextMinLift16 + 6)
        {
          hasCalmTrigger = true
        }
        let listMax = Self.isGenericFillerWord(stem) ? maxGeneric : maxListBg
        if fullCost <= listMax
          && (fullCost <= Self.predictNextHighConf16 + 14 || lift >= minLiftBg)
        {
          let rank = fullCost - min(18, max(0, lift / 2))
          Self.addNextWordCandidate(&byWord, &rawCostByWord, word: stem, rankScore: rank, rawCost: fullCost)
        }
      }
      if c2 <= maxListTg {
        let contN = collectPieceContinuations(
          prevTok: h1,
          t1: t,
          stem: stem,
          baseCost: c2,
          maxCost: maxListTg + 10,
          eager: eagerAutofill,
          outWords: &contWords,
          outCosts: &contCosts
        )
        for ci in 0..<contN {
          let joined = contWords[ci]
          if joined == prevWord {
            continue
          }
          let totalCost = contCosts[ci]
          let triggerMax =
            Self.isGenericFillerWord(joined)
            ? Self.predictGenericMaxCost16
            : Self.predictNextMaxCost16 + 6
          if totalCost <= triggerMax
            && (totalCost <= Self.predictNextHighConf16 + 6
              || lift >= Self.predictNextMinLift16 + 6)
          {
            hasCalmTrigger = true
          }
          let listMax = Self.isGenericFillerWord(joined) ? maxGeneric : maxListTg + 10
          if totalCost <= listMax
            && (totalCost <= Self.predictNextHighConf16 + 16 || lift >= minLiftBg)
          {
            let rank = totalCost - min(18, max(0, lift / 2))
            Self.addNextWordCandidate(
              &byWord, &rawCostByWord, word: joined, rankScore: rank, rawCost: totalCost
            )
          }
        }
      }
    }

    if (!eagerAutofill && !hasCalmTrigger) || byWord.isEmpty {
      return []
    }
    let sorted = byWord.values.sorted(by: Self.byPredScore)
    let limit = min(maxResults, sorted.count)
    var out = [SpacePrediction]()
    out.reserveCapacity(limit)
    for i in 0..<limit {
      let p = sorted[i]
      let raw = rawCostByWord[p.text] ?? p.score
      out.append(SpacePrediction(text: p.text, deleteLeft: 0, attach: false, display: p.display, score: raw))
    }
    return out
  }

  private static func addNextWordCandidate(
    _ byWord: inout [String: SpacePrediction],
    _ rawCostByWord: inout [String: Int],
    word: String,
    rankScore: Int,
    rawCost: Int
  ) {
    if let prev = byWord[word], rankScore >= prev.score {
      return
    }
    byWord[word] = SpacePrediction(text: word, deleteLeft: 0, attach: false, display: word, score: rankScore)
    rawCostByWord[word] = rawCost
  }

  /// Ultra-generic function fillers that require extra confidence before claiming the Space pill.
  private static func isGenericFillerWord(_ word: String) -> Bool {
    word == "ഒരു" || word == "ഈ" || word == "ആ" || word == "ആണ്"
  }

  /// True when `word` is a genuine standalone Malayalam word (not an unfinished stem).
  private func isRealNextWord(_ word: String, eager: Bool) -> Bool {
    let len = word.utf16.count
    if len < 2 || len > 14 {
      return false
    }
    let fw = findWord(word)
    if fw < 0 || Int(wCost[fw]) > (eager ? 182 : 148) {
      return false
    }
    return wordEndProbability(word) >= (eager ? 0.28 : 0.42)
  }

  /// Extra cost (in 1/16 nat) if subword `t` almost always continues inside the same word
  /// (non-▁ continuation far cheaper than starting a new word), preventing stem leakage.
  private func tokenWordEndPenalty(_ prevTok: Int, _ t: Int) -> Int {
    var bestCont = 255
    var bestNew = 255
    let pfx3 = (Int64(prevTok) << 32) | (Int64(t) << 16)
    let pfx3Hi = UInt64(bitPattern: pfx3) >> 16
    var ti = wordPieces.placeOfTriple(pfx3)
    var scanned = 0
    while ti < wordPieces.triples.count
      && (UInt64(bitPattern: wordPieces.triples[ti]) >> 16) == pfx3Hi
      && scanned < 24
    {
      let nx = Int(wordPieces.triples[ti] & 0xFFFF)
      let c = Int(wordPieces.tripleCost[ti])
      ti += 1
      scanned += 1
      if nx < 2 || nx - 2 >= wordPieces.text.count {
        continue
      }
      let p = wordPieces.text[nx - 2]
      guard let firstU = p.utf16.first else { continue }
      if firstU == WordPieces.wordStart {
        if c < bestNew { bestNew = c }
      } else {
        if c < bestCont { bestCont = c }
      }
    }
    var bi = wordPieces.placeOfPair(unsignedKey: UInt32(t) << 16)
    var bScan = 0
    while bi < wordPieces.pairs.count
      && (UInt32(bitPattern: wordPieces.pairs[bi]) >> 16) == UInt32(t)
      && bScan < 24
    {
      let nx = Int(wordPieces.pairs[bi] & 0xFFFF)
      let c = Int(wordPieces.pairCost[bi])
      bi += 1
      bScan += 1
      if nx < 2 || nx - 2 >= wordPieces.text.count {
        continue
      }
      let p = wordPieces.text[nx - 2]
      guard let firstU = p.utf16.first else { continue }
      if firstU == WordPieces.wordStart {
        if c < bestNew { bestNew = c }
      } else {
        if c < bestCont { bestCont = c }
      }
    }
    if bestCont < bestNew {
      return min(64, bestNew - bestCont)
    }
    return 0
  }

  /// Extends a word-start token `t1` by 1 to 2 in-word pieces into up to `outCosts.count` real
  /// lexicon words (e.g. `▁ചെയ് -> ചെയ്തു, ചെയ്യാൻ, ചെയ്യും`). Returns count written.
  private func collectPieceContinuations(
    prevTok: Int,
    t1: Int,
    stem: String,
    baseCost: Int,
    maxCost: Int,
    eager: Bool,
    outWords: inout [String],
    outCosts: inout [Int]
  ) -> Int {
    outWords.removeAll(keepingCapacity: true)
    let cap = outCosts.count
    var count = 0
    var candTok = [Int](repeating: 0, count: 8)
    var candCost = [Int](repeating: 0, count: 8)
    var candN = 0
    let endPenCap = eager ? 32 : 20
    let scanCap = eager ? 48 : 24

    // 3-gram continuations (prevTok, t1 -> t2).
    let pfx3 = (Int64(prevTok) << 32) | (Int64(t1) << 16)
    let pfx3Hi = UInt64(bitPattern: pfx3) >> 16
    var ti = wordPieces.placeOfTriple(pfx3)
    var scanned = 0
    while ti < wordPieces.triples.count
      && (UInt64(bitPattern: wordPieces.triples[ti]) >> 16) == pfx3Hi
      && scanned < scanCap
    {
      let t2 = Int(wordPieces.triples[ti] & 0xFFFF)
      let c = baseCost + Int(wordPieces.tripleCost[ti])
      ti += 1
      scanned += 1
      if c > maxCost || t2 < 2 || t2 - 2 >= wordPieces.text.count {
        continue
      }
      let p2 = wordPieces.text[t2 - 2]
      guard let firstP2 = p2.utf16.first, firstP2 != WordPieces.wordStart else { continue }
      let full = stem + p2
      if isRealNextWord(full, eager: eager) && tokenWordEndPenalty(t1, t2) <= endPenCap {
        count = Self.addPieceContinuation(&outWords, &outCosts, count: count, cap: cap, word: full, cost: c)
      } else if candN < candTok.count && full.utf16.count <= 12 {
        candTok[candN] = t2
        candCost[candN] = c
        candN += 1
      }
    }

    // 2-gram continuations (t1 -> t2).
    var bi = wordPieces.placeOfPair(unsignedKey: UInt32(t1) << 16)
    var bScan = 0
    while bi < wordPieces.pairs.count
      && (UInt32(bitPattern: wordPieces.pairs[bi]) >> 16) == UInt32(t1)
      && bScan < scanCap
    {
      let t2 = Int(wordPieces.pairs[bi] & 0xFFFF)
      let c = baseCost + Int(wordPieces.pairCost[bi])
      bi += 1
      bScan += 1
      if c > maxCost || t2 < 2 || t2 - 2 >= wordPieces.text.count {
        continue
      }
      let p2 = wordPieces.text[t2 - 2]
      guard let firstP2 = p2.utf16.first, firstP2 != WordPieces.wordStart else { continue }
      let full = stem + p2
      if isRealNextWord(full, eager: eager) && tokenWordEndPenalty(t1, t2) <= endPenCap {
        count = Self.addPieceContinuation(&outWords, &outCosts, count: count, cap: cap, word: full, cost: c)
      } else if candN < candTok.count && full.utf16.count <= 12 {
        candTok[candN] = t2
        candCost[candN] = c
        candN += 1
      }
    }

    // Optional 3rd piece if 2 pieces still formed a prefix (e.g. ▁നി + ങ്ങളു + ടെ -> നിങ്ങളുടെ).
    for i in 0..<candN {
      let t2 = candTok[i]
      let c2 = candCost[i]
      if c2 > maxCost {
        continue
      }
      let mid = stem + wordPieces.text[t2 - 2]
      let pfx3b = (Int64(t1) << 32) | (Int64(t2) << 16)
      let pfx3bHi = UInt64(bitPattern: pfx3b) >> 16
      var t3i = wordPieces.placeOfTriple(pfx3b)
      var s3 = 0
      while t3i < wordPieces.triples.count
        && (UInt64(bitPattern: wordPieces.triples[t3i]) >> 16) == pfx3bHi
        && s3 < 16
      {
        let t3 = Int(wordPieces.triples[t3i] & 0xFFFF)
        let c3 = c2 + Int(wordPieces.tripleCost[t3i])
        t3i += 1
        s3 += 1
        if c3 > maxCost || t3 < 2 || t3 - 2 >= wordPieces.text.count {
          continue
        }
        let p3 = wordPieces.text[t3 - 2]
        guard let firstP3 = p3.utf16.first, firstP3 != WordPieces.wordStart else { continue }
        let full3 = mid + p3
        if isRealNextWord(full3, eager: eager) {
          count = Self.addPieceContinuation(&outWords, &outCosts, count: count, cap: cap, word: full3, cost: c3)
        }
      }
    }
    return count
  }

  private static func addPieceContinuation(
    _ outWords: inout [String],
    _ outCosts: inout [Int],
    count: Int,
    cap: Int,
    word: String,
    cost: Int
  ) -> Int {
    for i in 0..<count {
      if outWords[i] == word {
        if cost < outCosts[i] {
          outCosts[i] = cost
        }
        return count
      }
    }
    if count < cap {
      outWords.append(word)
      outCosts[count] = cost
      return count + 1
    }
    var worst = 0
    for i in 1..<count {
      if outCosts[i] > outCosts[worst] {
        worst = i
      }
    }
    if cost < outCosts[worst] {
      outWords[worst] = word
      outCosts[worst] = cost
    }
    return count
  }

  // MARK: - In-Word Suffix, Sandhi, and Prefix Completions

  func predictWordSuffixList(
    _ leftBeforeCursor: String,
    maxResults: Int,
    eagerAutofill: Bool,
    explicitInherentA: Bool = false
  ) -> [SpacePrediction] {
    let word = cleanLeft(leftBeforeCursor)
    let wordUnits = Array(word.utf16)
    let n = wordUnits.count
    if n < (eagerAutofill ? 1 : 2) || n > 18 {
      return []
    }
    let preWords = extractPrevWords(leftBeforeCursor, dropTrailingIncomplete: true)
    var preBuf = [Int](repeating: 0, count: 36)
    var preLen = 0
    for pw in preWords {
      preLen = wordPieces.split(pw, into: &preBuf, at: preLen)
    }
    var wordToks = [Int](repeating: 0, count: 20)
    let wordTokLen = wordPieces.split(word, into: &wordToks, at: 0)
    if wordTokLen <= 0 {
      return []
    }
    let baseCtxCost =
      preLen > 0
      ? wordPieces.cost(before: preBuf, beforeCount: preLen, pieces: wordToks, count: wordTokLen)
      : wordPieces.cost(pieces: wordToks, count: wordTokLen)

    let w = findWord(word)
    let noEndings = w >= 0 && (Int(wFlags[w]) & Self.wfNoEndings) != 0
    let pEnd = wordEndProbability(word)

    var byKey: [String: SpacePrediction] = [:]
    byKey.reserveCapacity(32)
    var hasCalmTrigger = false
    var candBuf = [Int](repeating: 0, count: 24)
    let pers = personal

    // 1. Personal VMP2 chunk continuation (e.g. user repeatedly wrote stem + chunk).
    if !pers.bigramKeys.isEmpty {
      var pfxUnits = wordUnits
      pfxUnits.append(GlidePersonal.pairSep)
      var idx = lowerBoundPersonalBigram(pfxUnits)
      while idx < pers.bigramKeys.count
        && Self.utf16StartsWithUnits(pers.bigramKeys[idx], pfxUnits)
      {
        let chunkUnits = Array(pers.bigramKeys[idx][pfxUnits.count...])
        let bonus = pers.bigramBonus[idx]
        idx += 1
        if chunkUnits.count < (eagerAutofill ? 1 : 2)
          || chunkUnits.count > 10
          || bonus < (eagerAutofill ? 6 : 12)
        {
          continue
        }
        let chunk = Self.utf16String(chunkUnits)
        if pers.morphemeBonusOf(chunk) <= 0 {
          continue
        }
        let full = word + chunk
        let fLen = wordPieces.split(full, into: &candBuf, at: 0)
        if fLen <= 0 {
          continue
        }
        let fCost =
          (preLen > 0
            ? wordPieces.cost(before: preBuf, beforeCount: preLen, pieces: candBuf, count: fLen)
            : wordPieces.cost(pieces: candBuf, count: fLen))
          - bonus * 2
        if fCost
          <= (eagerAutofill
            ? Self.predictSuffixListMaxCost16 + 32 : Self.predictSuffixListMaxCost16)
        {
          if bonus >= 20 && fCost <= Self.predictSuffixMaxCost16 {
            hasCalmTrigger = true
          }
          let disp = Self.formatSuffixDisplay(word, deleteLeft: 0, insert: chunk)
          Self.putBetterPrediction(
            &byKey,
            SpacePrediction(text: chunk, deleteLeft: 0, attach: true, display: disp, score: fCost)
          )
        }
      }
    }

    // 2. Productive Malayalam sandhi endings.
    let verbStem = isVerbStem(word)
    let modalNaStem =
      n >= 3 && wordUnits[n - 1] == 0x0D23 && isVerbStem(Self.utf16String(wordUnits, 0, n - 1))
    let modalNamaStem =
      n >= 4 && wordUnits[n - 2] == 0x0D23 && wordUnits[n - 1] == 0x0D2E
      && isVerbStem(Self.utf16String(wordUnits, 0, n - 2))
    let pastVerbStem = !verbStem && isPastVerbStem(word)
    let hasNounInfl =
      (verbStem || pastVerbStem || modalNaStem || modalNamaStem) && hasAttestedNounInflection(word)
    let openedModalNa =
      n >= 3 && wordUnits[n - 1] == 0x0D7A && isVerbStem(Self.utf16String(wordUnits, 0, n - 1))

    if !noEndings && n >= 2 && !(n == 2 && wordUnits[1] == Self.virama) {
      let kind =
        w >= 0
        ? wordKind(w)
        : Self.kindOf(wordUnits[n - 1], wordUnits[n - 2], n >= 3 ? wordUnits[n - 3] : 0)
      let inflectCost = w >= 0 ? Int(wInfl[w]) : Self.unknownInflect16
      let suppressNounClassA =
        (kind == Self.kA
          && (modalNaStem
            || modalNamaStem
            || ((verbStem || pastVerbStem) && !hasNounInfl)))
        || (kind == Self.kChillu && openedModalNa)
      if kind != Self.kNone && !suppressNounClassA && inflectCost <= (eagerAutofill ? 44 : 36) {
        let cls1 = Self.classOfKind(kind)
        let cls2 = kind == Self.kChilluN ? 2 : (kind == Self.kViramaT ? 3 : -1)
        let classes = cls2 >= 0 ? [cls1, cls2] : [cls1]
        var attestedCount = 0
        var productiveFallback: [SpacePrediction] = []
        productiveFallback.reserveCapacity(24)
        let baseWordCost = w >= 0 ? Int(wCost[w]) : 176
        let allowClassASynth =
          kind != Self.kA || hasNounInfl || pEnd >= (eagerAutofill ? 0.16 : 0.25)
        let canSynthesize =
          allowClassASynth
          && ((w < 0
            && n >= (eagerAutofill ? 2 : 3)
            && pEnd >= (eagerAutofill ? 0.08 : 0.15)
            && lmCostOfText(0, word) <= (eagerAutofill ? 76 : 68) * n)
            || (w >= 0 && inflectCost <= (eagerAutofill ? 36 : 30)))

        for cls in classes {
          let sfs = endingsByClass[cls]
          if sfs.isEmpty { continue }
          for sf in sfs {
            let sfLen = sf.ml.utf16.count
            if sfLen == 0 || sfLen > 14 {
              continue
            }
            let del: Int
            let insert: String
            if kind == Self.kM {
              del = 1
              insert = sf.ml
            } else if kind == Self.kChillu || kind == Self.kChilluN {
              if cls == 2 {
                del = 0
                insert = sf.ml
              } else {
                del = 1
                let lastCh = wordUnits[n - 1]
                let opened: UInt16
                if lastCh == 0x0D7C {
                  let rra =
                    w >= 0
                    ? (Int(wFlags[w]) & Self.wfOpensRra) != 0
                    : !Self.endsLikeNativePlural(word)
                  opened = rra ? 0x0D31 : 0x0D30
                } else {
                  opened = Self.openOf(lastCh)
                }
                insert = String(decoding: [opened], as: UTF16.self) + sf.ml
              }
            } else if kind == Self.kVirama || kind == Self.kViramaT {
              if cls == 3 {
                del = 0
                insert = String(decoding: [wordUnits[n - 2]], as: UTF16.self) + sf.ml
              } else {
                del = 1
                insert = sf.ml
              }
            } else {
              del = 0
              insert = sf.ml
            }
            if explicitInherentA && del == 0
              && !Self.isMozhiACompatibleNext(Self.utf16CharAt(insert, 0))
            {
              continue
            }
            let full = Self.utf16String(wordUnits, 0, n - del) + insert
            if full == word {
              continue
            }
            let fw = findWord(full)
            let fLen = wordPieces.split(full, into: &candBuf, at: 0)
            if fLen <= 0 {
              continue
            }
            let ctxScore =
              preLen > 0
              ? wordPieces.cost(before: preBuf, beforeCount: preLen, pieces: candBuf, count: fLen)
              : wordPieces.cost(pieces: candBuf, count: fLen)
            if fw >= 0 {
              let lexScore = Int(wCost[fw])
              let combined = (lexScore * 2 + ctxScore) / 3 + (inflectCost / 2)
              let competitive =
                (w < 0) || (lexScore <= baseWordCost + 48) || (ctxScore <= baseCtxCost + 28)
              if competitive && combined <= Self.predictSuffixMaxCost16 {
                hasCalmTrigger = true
              }
              if combined
                <= (eagerAutofill
                  ? Self.predictSuffixListMaxCost16 + 32 : Self.predictSuffixListMaxCost16)
                && lexScore <= (eagerAutofill ? 242 : 228)
              {
                let disp = Self.formatSuffixDisplay(
                  word, deleteLeft: del, insert: insert,
                  geminateVirama: kind == Self.kViramaT && cls == 3
                )
                Self.putBetterPrediction(
                  &byKey,
                  SpacePrediction(text: insert, deleteLeft: del, attach: true, display: disp, score: combined)
                )
                attestedCount += 1
              }
            } else if canSynthesize && sf.cost <= 22 {
              // Avoid ungrammatical cross-class synthesis (e.g. അവനിൻ്റെ when അവൻ്റെ applies,
              // or വീടിൽ when വീട്ടിൽ applies).
              if kind == Self.kChilluN && cls == 1 && sf.ml == "\u{0D3F}\u{0D28}\u{0D4D}\u{0D31}\u{0D46}" {
                continue
              }
              if kind == Self.kViramaT && cls == 1 && Self.utf16StartsWith(sf.ml, "\u{0D3F}\u{0D7D}") {
                continue
              }
              let ctxAdj = max(-16, min(24, (ctxScore - baseCtxCost) / 4))
              let prodScore =
                min(210, baseWordCost) + sf.cost * 2 + (inflectCost / 2) + 18 + ctxAdj
              let disp = Self.formatSuffixDisplay(
                word, deleteLeft: del, insert: insert,
                geminateVirama: kind == Self.kViramaT && cls == 3
              )
              productiveFallback.append(
                SpacePrediction(text: insert, deleteLeft: del, attach: true, display: disp, score: prodScore)
              )
            }
          }
        }

        if attestedCount < 6 && !productiveFallback.isEmpty {
          if w < 0 || (attestedCount == 0 && baseWordCost >= 165 && inflectCost <= 26) {
            hasCalmTrigger = true
          }
          for sp in productiveFallback {
            Self.putBetterPrediction(&byKey, sp)
          }
        }
      }
    }

    // 2b. Productive Malayalam verbal morphology for attested verb stems (V), modal -ണ stems,
    //     and past-tense -ു stems (P).
    if verbStem {
      addVerbStemCompletions(
        word, explicitInherentA: explicitInherentA, eagerAutofill: eagerAutofill,
        preBuf: preBuf, preLen: preLen, candBuf: &candBuf, byKey: &byKey
      )
    } else if modalNaStem {
      addVerbModalNaCompletions(
        displayWord: word,
        verbStem: Self.utf16String(wordUnits, 0, n - 1),
        deleteLeft: 0,
        explicitInherentA: explicitInherentA,
        eagerAutofill: eagerAutofill,
        preBuf: preBuf,
        preLen: preLen,
        candBuf: &candBuf,
        byKey: &byKey
      )
    } else if modalNamaStem {
      addVerbModalNamaCompletions(
        displayWord: word,
        verbStem: Self.utf16String(wordUnits, 0, n - 2),
        explicitInherentA: explicitInherentA,
        eagerAutofill: eagerAutofill,
        preBuf: preBuf,
        preLen: preLen,
        candBuf: &candBuf,
        byKey: &byKey
      )
    } else if pastVerbStem {
      addPastVerbStemCompletions(
        word, explicitInherentA: explicitInherentA, eagerAutofill: eagerAutofill,
        preBuf: preBuf, preLen: preLen, candBuf: &candBuf, byKey: &byKey
      )
    }

    // 3. Stem / compound completions from the lexicon.
    let skipEagerInWord = noEndings && n >= 3 && pEnd >= 0.45
    if !eagerAutofill {
      if n >= 3 {
        let lo = boundOf(word, "", 0)
        let hi = min(boundOf(word, "", 1), lo + 96)
        let unfinished = pEnd < 0.35
        let maxCompCost = unfinished ? 168 : (pEnd < 0.50 ? 136 : 112)
        if lo < hi {
          for idx in lo..<hi {
            let off0 = Int(wOff[idx])
            let len = Int(wOff[idx + 1]) - off0
            if len <= n + 1 || len > n + 12 {
              continue
            }
            if explicitInherentA && !Self.isMozhiACompatibleNext(wPool[off0 + n]) {
              continue
            }
            let c = Int(wCost[idx])
            if c > maxCompCost {
              continue
            }
            let full = wordString(idx)
            let tail = Self.utf16Sub(full, from: n)
            let compScore = unfinished ? (c - 8) : (c + 18)
            if unfinished && c < 148 {
              hasCalmTrigger = true
            }
            let disp = Self.formatSuffixDisplay(word, deleteLeft: 0, insert: tail)
            Self.putBetterPrediction(
              &byKey,
              SpacePrediction(text: tail, deleteLeft: 0, attach: true, display: disp, score: compScore)
            )
          }
        }
      }
    } else if !skipEagerInWord {
      let lo = boundOf(word, "", 0)
      let hi = min(boundOf(word, "", 1), lo + (n <= 2 ? 16000 : 2048))
      let unfinished = n <= 2 || pEnd < 0.35
      let maxCompCost =
        n == 1
        ? 148
        : (n == 2
          ? 176
          : (unfinished
            ? (n >= 5 ? 240 : (n >= 4 ? 236 : 204))
            : (pEnd < 0.50 ? 180 : 152)))
      let cap = max(24, maxResults)
      var topIdx = [Int](repeating: 0, count: cap)
      var topCost = [Int](repeating: 0, count: cap)
      var topN = 0
      var worstPos = 0
      var worstCost = maxCompCost + 1
      if lo < hi {
        for idx in lo..<hi {
          let c = Int(wCost[idx])
          if c >= worstCost {
            continue
          }
          let off0 = Int(wOff[idx])
          let len = Int(wOff[idx + 1]) - off0
          if len <= n || len > n + 16 {
            continue
          }
          if explicitInherentA && !Self.isMozhiACompatibleNext(wPool[off0 + n]) {
            continue
          }
          if n == 1 && len == 2 && Self.isMalayalamCombining(wPool[off0 + 1]) {
            // Skip lone 1-akshara abbreviation initials (കെ, സി, വി, പി) while keeping അത്, ആണ്, ഇത്.
            continue
          }
          if topN < cap {
            topIdx[topN] = idx
            topCost[topN] = c
            topN += 1
            if topN == cap {
              worstPos = 0
              worstCost = topCost[0]
              for j in 1..<cap {
                if topCost[j] > worstCost {
                  worstCost = topCost[j]
                  worstPos = j
                }
              }
            }
          } else {
            topIdx[worstPos] = idx
            topCost[worstPos] = c
            worstPos = 0
            worstCost = topCost[0]
            for j in 1..<cap {
              if topCost[j] > worstCost {
                worstCost = topCost[j]
                worstPos = j
              }
            }
          }
        }
      }
      for j in 0..<topN {
        let idx = topIdx[j]
        let c = topCost[j]
        let full = wordString(idx)
        let tail = Self.utf16Sub(full, from: n)
        let compScore = unfinished ? (c - 8) : (c + 18)
        let disp = Self.formatSuffixDisplay(word, deleteLeft: 0, insert: tail)
        Self.putBetterPrediction(
          &byKey,
          SpacePrediction(text: tail, deleteLeft: 0, attach: true, display: disp, score: compScore)
        )
      }

      // 3b. Open a trailing atomic chillu on unfinished stems (e.g. എഴുതൺ -> എഴുതണ -> ..ണം).
      let lastCh = wordUnits[n - 1]
      if n >= 3 && lastCh >= 0x0D7A && lastCh <= 0x0D7E && (w < 0 || openedModalNa) {
        let openCh: UInt16
        if lastCh == 0x0D7C {
          let rra =
            w >= 0 ? (Int(wFlags[w]) & Self.wfOpensRra) != 0 : !Self.endsLikeNativePlural(word)
          openCh = rra ? 0x0D31 : 0x0D30
        } else {
          openCh = Self.openOf(lastCh)
        }
        let stemBase = Self.utf16String(wordUnits, 0, n - 1)
        let openStr = String(decoding: [openCh], as: UTF16.self)
        let opened = stemBase + openStr
        let oLo = boundOf(opened, "", 0)
        let oHi = min(boundOf(opened, "", 1), oLo + 1024)
        if oHi > oLo {
          let oCap = min(20, max(12, maxResults / 2))
          var oIdx = [Int](repeating: 0, count: oCap)
          var oCost = [Int](repeating: 0, count: oCap)
          var oN = 0
          var oWorstPos = 0
          var oWorstCost = 239
          for idx in oLo..<oHi {
            let c = Int(wCost[idx])
            if c >= oWorstCost {
              continue
            }
            let len = Int(wOff[idx + 1]) - Int(wOff[idx])
            if len <= n || len > n + 16 {
              continue
            }
            if oN < oCap {
              oIdx[oN] = idx
              oCost[oN] = c
              oN += 1
              if oN == oCap {
                oWorstPos = 0
                oWorstCost = oCost[0]
                for j in 1..<oCap {
                  if oCost[j] > oWorstCost {
                    oWorstCost = oCost[j]
                    oWorstPos = j
                  }
                }
              }
            } else {
              oIdx[oWorstPos] = idx
              oCost[oWorstPos] = c
              oWorstPos = 0
              oWorstCost = oCost[0]
              for j in 1..<oCap {
                if oCost[j] > oWorstCost {
                  oWorstCost = oCost[j]
                  oWorstPos = j
                }
              }
            }
          }
          for j in 0..<oN {
            let full = wordString(oIdx[j])
            let insert = openStr + Self.utf16Sub(full, from: n)
            let disp = Self.formatSuffixDisplay(word, deleteLeft: 1, insert: insert)
            Self.putBetterPrediction(
              &byKey,
              SpacePrediction(text: insert, deleteLeft: 1, attach: true, display: disp, score: oCost[j] - 4)
            )
          }
        }
        if openedModalNa {
          addVerbModalNaCompletions(
            displayWord: word,
            verbStem: stemBase,
            deleteLeft: 1,
            explicitInherentA: false,
            eagerAutofill: true,
            preBuf: preBuf,
            preLen: preLen,
            candBuf: &candBuf,
            byKey: &byKey
          )
        }
      }
    }

    // 4. Partial subword-LM continuations in eager Suggest-bar mode.
    if eagerAutofill
      && !skipEagerInWord
      && n >= 2
      && wordUnits[n - 1] != Self.anusvara
      && (w >= 0 || personalIndex(word) >= 0 || lmCostOfText(0, word) <= 74 * n)
    {
      let h2 =
        wordTokLen >= 2
        ? wordToks[wordTokLen - 2]
        : (preLen > 0 ? preBuf[preLen - 1] : WordPieces.nothing)
      let h1 = wordToks[wordTokLen - 1]
      collectInWordSubwordPieces(
        word, wordTokLen: wordTokLen, knownWord: w >= 0,
        explicitInherentA: explicitInherentA, h2: h2, h1: h1, byKey: &byKey
      )
    }

    if (!eagerAutofill && !hasCalmTrigger) || byKey.isEmpty {
      return []
    }
    let sorted = byKey.values.sorted(by: Self.byPredScore)
    let bestScore = sorted[0].score
    let spread = eagerAutofill ? 156 : 112
    let limit = min(maxResults, sorted.count)
    var out = [SpacePrediction]()
    out.reserveCapacity(limit)
    for i in 0..<limit {
      let p = sorted[i]
      if i > 0 && p.score > bestScore + spread {
        break
      }
      out.append(p)
    }
    return out
  }

  private func collectInWordSubwordPieces(
    _ word: String,
    wordTokLen: Int,
    knownWord: Bool,
    explicitInherentA: Bool,
    h2: Int,
    h1: Int,
    byKey: inout [String: SpacePrediction]
  ) {
    let wordUnits = Array(word.utf16)
    let lastW = wordUnits[wordUnits.count - 1]
    var pieceCost: [String: Int] = [:]
    pieceCost.reserveCapacity(24)

    let tgPrefix = (Int64(h2) << 32) | (Int64(h1) << 16)
    let tgPrefixHi = UInt64(bitPattern: tgPrefix) >> 16
    var ti = wordPieces.placeOfTriple(tgPrefix)
    var tgScanned = 0
    while ti < wordPieces.triples.count
      && (UInt64(bitPattern: wordPieces.triples[ti]) >> 16) == tgPrefixHi
      && tgScanned < 128
    {
      let t = Int(wordPieces.triples[ti] & 0xFFFF)
      let c3 = Int(wordPieces.tripleCost[ti])
      ti += 1
      tgScanned += 1
      if c3 <= 68 && t >= 2 && t - 2 < wordPieces.text.count {
        Self.recordInWordPiece(
          lastW, explicitInherentA: explicitInherentA, piece: wordPieces.text[t - 2],
          cost: c3, out: &pieceCost
        )
      }
    }

    let h1Len =
      (h1 >= 2 && h1 - 2 < wordPieces.text.count) ? wordPieces.text[h1 - 2].utf16.count : 0
    let allowBgPartial = wordTokLen == 1 || (knownWord && h1Len >= 4)
    var bow3 = 0
    let iCtx = wordPieces.findPair(h2, h1)
    if iCtx >= 0 {
      bow3 = min(Int(wordPieces.pairFallback[iCtx]), 36)
    }
    var bi = wordPieces.placeOfPair(unsignedKey: UInt32(h1) << 16)
    var bgScanned = 0
    while bi < wordPieces.pairs.count
      && (UInt32(bitPattern: wordPieces.pairs[bi]) >> 16) == UInt32(h1)
      && bgScanned < 128
    {
      let t = Int(wordPieces.pairs[bi] & 0xFFFF)
      let c2 = bow3 + Int(wordPieces.pairCost[bi]) + 12
      bi += 1
      bgScanned += 1
      if c2 <= 84 && t >= 2 && t - 2 < wordPieces.text.count {
        let piece = wordPieces.text[t - 2]
        if let firstP = piece.utf16.first, firstP != WordPieces.wordStart {
          let attested = findWord(word + piece) >= 0
          if attested || (c2 <= 64 && allowBgPartial) {
            Self.recordInWordPiece(
              lastW, explicitInherentA: explicitInherentA, piece: piece,
              cost: c2, out: &pieceCost
            )
          }
        }
      }
    }

    if pieceCost.isEmpty {
      return
    }
    var cands = [SpacePrediction]()
    cands.reserveCapacity(pieceCost.count)
    for (piece, step) in pieceCost {
      let full = word + piece
      let isWord = findWord(full) >= 0
      if !isWord && !knownWord && !byKey.isEmpty && step > 48 {
        continue
      }
      var score = isWord ? (164 + step) : (204 + step)
      if piece.utf16.count == 1 && !isWord {
        score += 24
      }
      let disp = Self.formatSuffixDisplay(word, deleteLeft: 0, insert: piece)
      cands.append(SpacePrediction(text: piece, deleteLeft: 0, attach: true, display: disp, score: score))
    }
    cands.sort(by: Self.byPredScore)
    var partialCount = 0
    var added = 0
    for sp in cands {
      if added >= 10 { break }
      if byKey["0\u{0000}" + sp.text] != nil {
        continue
      }
      let isWord = findWord(word + sp.text) >= 0
      if !isWord {
        if partialCount >= 6 {
          continue
        }
        if sp.text.utf16.count == 1 && Self.utf16CharAt(sp.text, 0) != Self.anusvara {
          continue
        }
        if !knownWord && !byKey.isEmpty && MalayalamText.isAtomicChillu(lastW) {
          continue
        }
        partialCount += 1
      }
      Self.putBetterPrediction(&byKey, sp)
      added += 1
    }
  }

  private static func recordInWordPiece(
    _ lastW: UInt16,
    explicitInherentA: Bool,
    piece: String,
    cost: Int,
    out: inout [String: Int]
  ) {
    let pUnits = Array(piece.utf16)
    let pLen = pUnits.count
    if pLen == 0 || pLen > 12 || pUnits[0] == WordPieces.wordStart {
      return
    }
    let firstP = pUnits[0]
    if explicitInherentA && !isMozhiACompatibleNext(firstP) {
      return
    }
    if lastW == Self.chilluN && firstP == 0x0D31 {
      // Never emit legacy virama-less ൻറ.
      return
    }
    if isMalayalamCombining(firstP) {
      if firstP == Self.anusvara || firstP == Self.visarga {
        let ok = MalayalamText.isConsonant(lastW)
          || MalayalamText.isIndependentVowel(lastW)
          || (lastW >= 0x0D3E && lastW <= 0x0D4B)
          || lastW == 0x0D57
        if !ok {
          return
        }
      } else {
        if pLen == 1 {
          return
        }
        if !MalayalamText.isConsonant(lastW) && !(firstP == Self.virama && lastW == Self.chilluN) {
          return
        }
      }
    }
    if let prev = out[piece], cost >= prev {
      return
    }
    out[piece] = cost
  }

  static func formatSuffixDisplay(
    _ word: String,
    deleteLeft: Int,
    insert: String,
    geminateVirama: Bool = false
  ) -> String {
    PrefixGroupClusterer.formatSuffixDisplay(
      word, deleteLeft: deleteLeft, insert: insert, geminateVirama: geminateVirama
    )
  }

  // MARK: - Productive Malayalam Verbal Morphology

  /// True when `next` can legally follow a bare Malayalam consonant after the user typed an
  /// explicit lowercase `'a'` in Mozhi v2.
  private static func isMozhiACompatibleNext(_ next: UInt16) -> Bool {
    if (next >= 0x0D3F && next <= 0x0D4D)
      && next != 0x0D47
      && next != 0x0D48
      && next != 0x0D4C
    {
      return false
    }
    return next != 0x0D62 && next != 0x0D63
  }

  private func isVerbStem(_ word: String) -> Bool {
    let units = Array(word.utf16)
    let n = units.count
    if n < 2 || !MalayalamText.isConsonant(units[n - 1]) {
      return false
    }
    if findWord(word + "\u{0D3E}\u{0D7B}") < 0 {
      return false
    }
    return findWord(word + "\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}") >= 0
      || findWord(word + "\u{0D41}\u{0D15}") >= 0
      || findWord(word + "\u{0D23}\u{0D02}") >= 0
  }

  private func isPastVerbStem(_ word: String) -> Bool {
    let units = Array(word.utf16)
    let n = units.count
    if n < 2 || !MalayalamText.isConsonant(units[n - 1]) {
      return false
    }
    if findWord(word + "\u{0D41}") < 0 {
      return false
    }
    return findWord(word + "\u{0D3F}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D41}\u{0D23}\u{0D4D}\u{0D1F}\u{0D4D}") >= 0
      || (findWord(word + "\u{0D24}\u{0D4D}") >= 0
        && findWord(word + "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D4B}\u{0D7E}") >= 0)
  }

  private func hasAttestedNounInflection(_ word: String) -> Bool {
    findWord(word + "\u{0D2F}\u{0D41}\u{0D1F}\u{0D46}") >= 0
      || findWord(word + "\u{0D2F}\u{0D3F}\u{0D7D}") >= 0
      || findWord(word + "\u{0D2F}\u{0D4D}\u{0D15}\u{0D4D}\u{0D15}\u{0D4D}") >= 0
      || findWord(word + "\u{0D15}\u{0D7E}") >= 0
  }

  func hasOpenedChilluMass(_ word: String) -> Bool {
    let units = Array(word.utf16)
    let n = units.count
    if n < 3 {
      return false
    }
    let last = units[n - 1]
    if last < 0x0D7A || last > 0x0D7E {
      return false
    }
    let stem = Self.utf16String(units, 0, n - 1)
    if last == 0x0D7A && isVerbStem(stem) {
      return true
    }
    let openCh: UInt16 =
      last == 0x0D7C ? (!Self.endsLikeNativePlural(word) ? 0x0D31 : 0x0D30) : Self.openOf(last)
    return prefixMass(stem + String(decoding: [openCh], as: UTF16.self), "") > 0.0
  }

  private func minLexCostOf(_ words: String...) -> Int {
    var best = 255
    for w in words {
      let idx = findWord(w)
      if idx >= 0 {
        let c = Int(wCost[idx])
        if c < best {
          best = c
        }
      }
    }
    return best
  }

  private func offerVerbEnding(
    displayWord: String,
    baseStem: String,
    deleteLeft: Int,
    insertPrefix: String,
    ending: String,
    baseCost: Int,
    synPen: Int,
    explicitInherentA: Bool,
    eagerAutofill: Bool,
    preBuf: [Int],
    preLen: Int,
    candBuf: inout [Int],
    byKey: inout [String: SpacePrediction]
  ) {
    if ending.isEmpty {
      return
    }
    let insert = insertPrefix.isEmpty ? ending : (insertPrefix + ending)
    if explicitInherentA && deleteLeft == 0
      && !Self.isMozhiACompatibleNext(Self.utf16CharAt(insert, 0))
    {
      return
    }
    let full = baseStem + ending
    let fw = findWord(full)
    let score: Int
    if fw >= 0 {
      let c = Int(wCost[fw])
      if !eagerAutofill && c > 224 {
        return
      }
      score = c - (deleteLeft == 0 ? 8 : 4)
    } else if eagerAutofill && baseCost <= 216 {
      var ctxAdj = 0
      if preLen > 0 {
        let fLen = wordPieces.split(full, into: &candBuf, at: 0)
        if fLen > 0 {
          let ctxScore = wordPieces.cost(
            before: preBuf, beforeCount: preLen, pieces: candBuf, count: fLen
          )
          let margScore = wordPieces.cost(pieces: candBuf, count: fLen)
          ctxAdj = max(-8, min(10, (ctxScore - margScore) / 6))
        }
      }
      score = min(244, max(baseCost + min(28, synPen), baseCost + synPen + ctxAdj))
    } else {
      return
    }
    let disp = Self.formatSuffixDisplay(displayWord, deleteLeft: deleteLeft, insert: insert)
    Self.putBetterPrediction(
      &byKey,
      SpacePrediction(text: insert, deleteLeft: deleteLeft, attach: true, display: disp, score: score)
    )
  }

  private func addVerbStemCompletions(
    _ word: String,
    explicitInherentA: Bool,
    eagerAutofill: Bool,
    preBuf: [Int],
    preLen: Int,
    candBuf: inout [Int],
    byKey: inout [String: SpacePrediction]
  ) {
    let baseCost = minLexCostOf(
      word + "\u{0D3E}\u{0D7B}",
      word + "\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}",
      word + "\u{0D41}\u{0D15}",
      word + "\u{0D23}\u{0D02}"
    )
    if baseCost >= 255 {
      return
    }
    if endingsByClass.count > 7 {
      for sf in endingsByClass[7] {
        offerVerbEnding(
          displayWord: word, baseStem: word, deleteLeft: 0, insertPrefix: "", ending: sf.ml,
          baseCost: baseCost, synPen: 28 + sf.cost * 2, explicitInherentA: explicitInherentA,
          eagerAutofill: eagerAutofill, preBuf: preBuf, preLen: preLen, candBuf: &candBuf,
          byKey: &byKey
        )
      }
    }
    for i in 0..<Self.extraVerbSuffixes.count {
      offerVerbEnding(
        displayWord: word, baseStem: word, deleteLeft: 0, insertPrefix: "",
        ending: Self.extraVerbSuffixes[i], baseCost: baseCost, synPen: Self.extraVerbPen[i],
        explicitInherentA: explicitInherentA, eagerAutofill: eagerAutofill, preBuf: preBuf,
        preLen: preLen, candBuf: &candBuf, byKey: &byKey
      )
    }
    let hasPassive =
      findWord(word + "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D4D}\u{0D1F}") >= 0
      || findWord(word + "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D41}") >= 0
      || findWord(word + "\u{0D2A}\u{0D4D}\u{0D2A}\u{0D46}\u{0D1F}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}") >= 0
    if hasPassive {
      for i in 0..<Self.passiveVerbSuffixes.count {
        offerVerbEnding(
          displayWord: word, baseStem: word, deleteLeft: 0, insertPrefix: "",
          ending: Self.passiveVerbSuffixes[i], baseCost: baseCost, synPen: Self.passiveVerbPen[i],
          explicitInherentA: explicitInherentA, eagerAutofill: eagerAutofill, preBuf: preBuf,
          preLen: preLen, candBuf: &candBuf, byKey: &byKey
        )
      }
    }
  }

  private func modalNamBaseCost(_ verbStem: String) -> Int {
    let namCost = wordCostByte(verbStem + "\u{0D23}\u{0D02}")
    let aanCost = wordCostByte(verbStem + "\u{0D3E}\u{0D7B}")
    var baseCost = 255
    if namCost >= 0 {
      baseCost = namCost
    }
    if aanCost >= 0 {
      baseCost = min(baseCost, aanCost + 24)
    }
    return baseCost
  }

  private func addVerbModalNaCompletions(
    displayWord: String,
    verbStem: String,
    deleteLeft: Int,
    explicitInherentA: Bool,
    eagerAutofill: Bool,
    preBuf: [Int],
    preLen: Int,
    candBuf: inout [Int],
    byKey: inout [String: SpacePrediction]
  ) {
    let baseCost = modalNamBaseCost(verbStem)
    if baseCost >= 255 {
      return
    }
    let naStem = verbStem + "\u{0D23}"
    let insPrefix = deleteLeft == 1 ? "\u{0D23}" : ""
    for i in 0..<Self.modalNaTails.count {
      offerVerbEnding(
        displayWord: displayWord, baseStem: naStem, deleteLeft: deleteLeft,
        insertPrefix: insPrefix, ending: Self.modalNaTails[i], baseCost: baseCost,
        synPen: Self.modalNaPen[i], explicitInherentA: explicitInherentA,
        eagerAutofill: eagerAutofill, preBuf: preBuf, preLen: preLen, candBuf: &candBuf,
        byKey: &byKey
      )
    }
  }

  private func addVerbModalNamaCompletions(
    displayWord: String,
    verbStem: String,
    explicitInherentA: Bool,
    eagerAutofill: Bool,
    preBuf: [Int],
    preLen: Int,
    candBuf: inout [Int],
    byKey: inout [String: SpacePrediction]
  ) {
    let baseCost = modalNamBaseCost(verbStem)
    if baseCost >= 255 {
      return
    }
    let namaStem = verbStem + "\u{0D23}\u{0D2E}"
    for i in 0..<Self.modalNamaTails.count {
      offerVerbEnding(
        displayWord: displayWord, baseStem: namaStem, deleteLeft: 0, insertPrefix: "",
        ending: Self.modalNamaTails[i], baseCost: baseCost, synPen: Self.modalNamaPen[i],
        explicitInherentA: explicitInherentA, eagerAutofill: eagerAutofill, preBuf: preBuf,
        preLen: preLen, candBuf: &candBuf, byKey: &byKey
      )
    }
  }

  private func addPastVerbStemCompletions(
    _ word: String,
    explicitInherentA: Bool,
    eagerAutofill: Bool,
    preBuf: [Int],
    preLen: Int,
    candBuf: inout [Int],
    byKey: inout [String: SpacePrediction]
  ) {
    let baseCost = minLexCostOf(
      word + "\u{0D41}",
      word + "\u{0D3F}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D41}\u{0D23}\u{0D4D}\u{0D1F}\u{0D4D}",
      word + "\u{0D24}\u{0D4D}"
    )
    if baseCost >= 255 {
      return
    }
    if endingsByClass.count > 8 {
      for sf in endingsByClass[8] {
        offerVerbEnding(
          displayWord: word, baseStem: word, deleteLeft: 0, insertPrefix: "", ending: sf.ml,
          baseCost: baseCost, synPen: 28 + sf.cost * 2, explicitInherentA: explicitInherentA,
          eagerAutofill: eagerAutofill, preBuf: preBuf, preLen: preLen, candBuf: &candBuf,
          byKey: &byKey
        )
      }
    }
    for i in 0..<Self.extraPastSuffixes.count {
      offerVerbEnding(
        displayWord: word, baseStem: word, deleteLeft: 0, insertPrefix: "",
        ending: Self.extraPastSuffixes[i], baseCost: baseCost, synPen: Self.extraPastPen[i],
        explicitInherentA: explicitInherentA, eagerAutofill: eagerAutofill, preBuf: preBuf,
        preLen: preLen, candBuf: &candBuf, byKey: &byKey
      )
    }
  }

  // MARK: - PrefixGroupClusterer Delegation

  static func expandPrefixGroup(
    _ group: SpacePrediction?,
    currentWord: String?
  ) -> [SpacePrediction] {
    PrefixGroupClusterer.expandPrefixGroup(group, currentWord: currentWord)
  }

  static func collapseBarPrefixGroups(_ items: [SpacePrediction]) -> [SpacePrediction] {
    PrefixGroupClusterer.collapseBarPrefixGroups(items)
  }

  static func clusterSpacePredictions(_ items: [SpacePrediction]) -> [SpacePrediction] {
    PrefixGroupClusterer.clusterSpacePredictions(items)
  }

  static func foldPickerCategory(
    _ items: [SpacePrediction],
    catKind: Int,
    activePrefix: String = ""
  ) -> [SpacePrediction] {
    PrefixGroupClusterer.foldPickerCategory(items, catKind: catKind, activePrefix: activePrefix)
  }

  // MARK: - Starters

  /// Static Malayalam starter list available even before the glide model finishes loading.
  static func commonMalayalamStartersStatic() -> [SpacePrediction] {
    cachedStaticStarters
  }

  /// Returns common beginning starter words and prefix families for an empty or sparse expanded
  /// Suggest list, blending the user's top learned Malayalam words ahead of everyday starters (and
  /// leading with common English starters when inside an English run).
  func commonStarters(preferEnglish: Bool) -> [SpacePrediction] {
    var out = [SpacePrediction]()
    out.reserveCapacity(Self.commonMlStarters.count + 24)
    var seen = Set<String>()
    seen.reserveCapacity((Self.commonMlStarters.count + 24) * 2)
    var score = 310
    if preferEnglish {
      for w in Self.commonEnStarters {
        if seen.insert(w).inserted {
          out.append(SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: score))
          score += 1
        }
      }
    }
    // Promote up to 6 of the user's strongest personal Malayalam words (if any) near the front.
    let pers = personal
    let n = pers.words.count
    if n > 0 {
      var bestIdx = [Int](repeating: 0, count: min(6, n))
      var bestCount = 0
      for i in 0..<n {
        let pwUnits = pers.words[i]
        if pwUnits.count < 2 { continue }
        let pw = Self.utf16String(pwUnits)
        if !GlidePersonal.isLearnable(pw) { continue }
        let c = pers.cost[i]
        if bestCount < bestIdx.count {
          bestIdx[bestCount] = i
          bestCount += 1
        } else {
          var worstPos = 0
          for j in 1..<bestCount {
            if pers.cost[bestIdx[j]] > pers.cost[bestIdx[worstPos]] {
              worstPos = j
            }
          }
          if c < pers.cost[bestIdx[worstPos]] {
            bestIdx[worstPos] = i
          }
        }
      }
      for i in 0..<bestCount {
        for j in (i + 1)..<bestCount {
          if pers.cost[bestIdx[j]] < pers.cost[bestIdx[i]] {
            let tmp = bestIdx[i]
            bestIdx[i] = bestIdx[j]
            bestIdx[j] = tmp
          }
        }
      }
      for i in 0..<bestCount {
        let pw = Self.utf16String(pers.words[bestIdx[i]])
        if seen.insert(pw).inserted {
          out.append(SpacePrediction(text: pw, deleteLeft: 0, attach: false, display: pw, score: score))
          score += 1
        }
      }
    }
    for w in Self.commonMlStarters {
      if seen.insert(w).inserted {
        out.append(SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: score))
        score += 1
      }
    }
    return out
  }
}
