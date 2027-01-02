import Foundation

// MARK: - Tap Suggestions, Typo Recovery, Form Choosing, and English Tap Engine

extension GlideDecoder {
  static let tapReplaceMaxCost16 = 240
  static let tapTypoMaxCost16 = 268
  static let tapPrefixMaxCost16 = 232

  /// Readings that score worse than this are guesses.
  static let unsureReading16 = 200
  /// Readings e^-5 times as likely as the best one are not worth a place on the bar.
  static let readingReach: Float = 5.0
  static let maxOtherReadings = 8

  /// A curated loanword form costs this much more for being spelled the English way.
  static let loanCurated16 = 8
  /// A form the transliterator reads off the English spelling costs this much more.
  static let loanRead16 = 24
  /// The transliterator's first reading is trusted when it leads its second by this much.
  static let loanReadLead16 = 40
  /// ... and is a sure one (`you`, `യൂ`; not `my`, `മി`) when it leads by this much.
  static let loanReadSureLead16 = 56
  /// Cost of a curated form the word list does not have.
  static let loanUnlisted16 = 250
  /// Cost of a lone vowel letter that is no word (`ഇ`, `അ`).
  static let loneVowel16 = 150
  /// Cost of `ഈ` (this) and `ആ` (that), which are among the commonest words of the language.
  static let demonstrative16 = 80
  /// A stem with an ending counts as a known word up to this cost.
  static let knownFormMax16 = 224
  /// Letters that Mozhi reads differently as capitals; the vowels are tried first.
  static let shiftVowels: [UInt16] = Array("aeiou".utf16)
  static let shiftConsonants: [UInt16] = Array("tdnlr".utf16)
  static let shiftlessMaxKeys = 14
  static let shiftlessMaxLetters = 8

  /// A word made up of two parts is rarer than the rarest listed one.
  static let derivedWord16 = 16
  /// What a separately glided ending costs on the scale of the words: in an English line as much
  /// as a common word, so `think` and `w-e-r-e` is not `thinker`.
  static let englishEnding16 = -70
  /// ... and in a Malayalam line, onto a loan: `ഡൗൺലോഡ്` and `a-b-l-e`.
  static let loanEnding16 = 40

  /// These lose their vowel behind a number: `2020ൽ`, `10ന്`.
  static let endingsOfNumbers: [String: String] = [
    "il": "ൽ",
    "nu": "ന്",
    "inu": "ന്",
  ]

  /// What a guess at a word written without its vowels may cost: `njn` is 9.6, `kfc` as `കാഫ്ക` 17.
  static let shorthand: Float = 11.5
  static let beyondDoubt: Float = 4.0
  static let inTheRunning: Float = 4.0

  /// What is known before anything is written.
  static let newMessage: FormChooser.Lean =
    FormChooser.Lean.none.inMessage(MessageLanguage.usualStart)
  static let never: Float = -99.0
  /// A word found 2.5 times in a million words of Malayalam has a home there.
  static let atHomeMax16 = 206
  /// Such a word goes into Malayalam letters this much more readily in a Malayalam message,
  static let atHome: Float = 3.5
  /// ... and any other this much less.
  static let stranger: Float = 3.0
  /// A second reading this many nats behind the first is still worth a place on the bar.
  static let closeReading: Float = 2.5
  /// Cost of an English word only the long spelling list has.
  static let rareEnglish16 = 176
  /// Cost of hitting one wrong key: about one word in thirty.
  static let slip16 = 56

  // MARK: - Tap Candidate Gathering & Reading

  /// Words of the word lists and of the owner for exactly the tapped letters, or for letters one
  /// slip of the finger away. Everyday spellings count: long vowels (`ee` for `i`), voiced letters
  /// (`g` for `k`), and `ru`, `ri` or `r` for `◌ൃ`.
  private func wordsForTaps(_ q: TapQuery) -> [String: TapCand] {
    var found: [String: TapCand] = [:]
    found.reserveCapacity(32)
    let keys = q.keys
    let n = q.length
    scanTapExactBucket(keys, qLen: n, extraPen: 0, byText: &found)
    var vowels = [UInt8](repeating: 0, count: Self.maxKeyLen)
    let vowelsLen = Self.buildManglishVowelCanon(q.raw, out: &vowels)
    let otherVowels = vowelsLen >= 2 && !Self.sameKeySeq(keys, n, vowels, vowelsLen)
    if otherVowels {
      scanTapExactBucket(vowels, qLen: vowelsLen, extraPen: 2, byText: &found)
    }
    let base = vowelsLen >= 2 ? vowels : keys
    let baseLen = vowelsLen >= 2 ? vowelsLen : n
    var voiced = [UInt8](repeating: 0, count: Self.maxKeyLen)
    let voicedLen = Self.buildManglishVoiceCanon(base, inLen: baseLen, out: &voiced)
    let otherVoice =
      voicedLen >= 2
      && !Self.sameKeySeq(keys, n, voiced, voicedLen)
      && !Self.sameKeySeq(base, baseLen, voiced, voicedLen)
    if otherVoice {
      scanTapExactBucket(voiced, qLen: voicedLen, extraPen: 6, byText: &found)
    }
    if !q.shifted && baseLen >= 3 {
      scanVocalicR(base, len: baseLen, dropU: false, extraPen: 8, found: &found)
      scanVocalicR(base, len: baseLen, dropU: true, extraPen: 10, found: &found)
    }
    if !q.shifted && q.raw.utf16.count >= 3 {
      scanTapEnglishPhonetic(q.raw, qKeys: keys, qLen: n, byText: &found)
    }
    if n >= 4 {
      scanTapTypoBuckets(
        qKeys: keys, qX: q.x, qY: q.y, qHasCoord: q.touched, qLen: n, extraPen: 0, byText: &found
      )
      if found.isEmpty && otherVowels && vowelsLen >= 4 {
        scanTapTypoBuckets(
          qKeys: vowels, qX: nil, qY: nil, qHasCoord: nil, qLen: vowelsLen, extraPen: 4,
          byText: &found
        )
      }
      if found.isEmpty && otherVoice && voicedLen >= 4 {
        scanTapTypoBuckets(
          qKeys: voiced, qX: nil, qY: nil, qHasCoord: nil, qLen: voicedLen, extraPen: 8,
          byText: &found
        )
      }
    }
    let pers = personal
    for i in 0..<pers.words.count {
      guard let own = pers.keys[i], own.count == n, n >= 2, own[0] == keys[0] else {
        continue
      }
      var other = -1
      var others = 0
      for j in 1..<n {
        if others >= 2 { break }
        if own[j] != keys[j] {
          other = j
          others += 1
        }
      }
      if others == 0 {
        Self.putBetterTapCand(
          &found, text: Self.utf16String(pers.words[i]), fit: 0, prior: pers.cost[i],
          kind: TapReader.sameLetters
        )
      } else if others == 1 && n >= 4 {
        let slip = tapSubstitutionPen(
          tapped: Int(keys[other]), target: Int(own[other]),
          x: q.x[other], y: q.y[other], hasCoord: q.touched[other]
        )
        if slip >= 0 {
          Self.putBetterTapCand(
            &found, text: Self.utf16String(pers.words[i]), fit: slip, prior: pers.cost[i],
            kind: TapReader.oneSlip
          )
        }
      }
    }
    preferPersonalCosts(&found)
    return found
  }

  /// Reads `ru`, `ri` or `r` as `◌ൃ`: `hrudayam` is `ഹൃദയം`, `krushnan` `കൃഷ്ണൻ`, `suhruth` `സുഹൃത്ത്`.
  private func scanVocalicR(
    _ keys: [UInt8],
    len: Int,
    dropU: Bool,
    extraPen: Int,
    found: inout [String: TapCand]
  ) {
    var read = [UInt8](repeating: 0, count: Self.maxKeyLen)
    let n = Self.buildManglishVocalicRCanon(keys, inLen: len, out: &read, dropU: dropU)
    if n < 2 || Self.sameKeySeq(keys, len, read, n) {
      return
    }
    scanTapExactBucket(read, qLen: n, extraPen: extraPen, byText: &found)
    var voiced = [UInt8](repeating: 0, count: Self.maxKeyLen)
    let m = Self.buildManglishVoiceCanon(read, inLen: n, out: &voiced)
    if m >= 2 && !Self.sameKeySeq(read, n, voiced, m) {
      scanTapExactBucket(voiced, qLen: m, extraPen: extraPen + 4, byText: &found)
    }
  }

  /// A word the owner uses costs what it costs them, if that is less.
  private func preferPersonalCosts(_ found: inout [String: TapCand]) {
    let pers = personal
    if pers.words.isEmpty {
      return
    }
    for c in found.values {
      let own = personalIndex(c.text)
      if own >= 0 && pers.cost[own] < c.prior {
        c.prior = pers.cost[own]
        c.cost = c.fit + c.prior
      }
    }
  }

  private static func sameStart(_ longer: [UInt8], _ keys: [UInt8], _ len: Int) -> Bool {
    for j in 0..<len {
      if longer[j] != keys[j] {
        return false
      }
    }
    return true
  }

  private func getLastRead() -> LastRead? {
    stateLock.lock()
    defer { stateLock.unlock() }
    return lastRead
  }

  private func setLastRead(_ value: LastRead?) {
    stateLock.lock()
    lastRead = value
    stateLock.unlock()
  }

  /// Every way to read the tapped letters as a Malayalam word, the likeliest first; empty for
  /// capitals inside the word and signs, which only Mozhi has, and for what is no word at all.
  func malayalamReadings(
    keys: String?,
    mozhi: String?,
    before: String?,
    tapX: [Float]?,
    tapY: [Float]?,
    tapCount: Int
  ) -> [TapReader.Reading] {
    guard transliterator != nil,
      let mozhi, !mozhi.isEmpty,
      let keys, keys.utf16.count <= 28,
      Self.withoutFirstCapital(keys) != nil
    else {
      return []
    }
    return readTaps(
      query: TapQuery(typed: keys, tapX: tapX, tapY: tapY, tapCount: tapCount),
      mozhi: mozhi,
      before: wordBefore(before, dropLast: false),
      words: nil
    )
  }

  private func readTaps(
    query: TapQuery,
    mozhi: String,
    before: String?,
    words: [String: TapCand]?
  ) -> [TapReader.Reading] {
    if let last = getLastRead(), last.answers(query, mozhi, before) {
      return last.readings
    }
    let tapWordsMap: [String: TapCand]
    if let words {
      tapWordsMap = words
    } else {
      tapWordsMap = query.length < 2 ? [:] : wordsForTaps(query)
    }
    var found: [String: TapReader.Found] = [:]
    found.reserveCapacity(tapWordsMap.count)
    for c in tapWordsMap.values where c.kind != TapReader.longer {
      found[c.text] = TapReader.Found(kind: c.kind, off16: c.fit)
    }
    let scheme = mozhiReader
    let said: TapReader.AsMozhi
    if query.capital, let scheme {
      said = TapReader.AsMozhi(
        word: mozhi, small: scheme.read(query.raw), habit: mozhiHabit,
        capital: Self.capitalSays(before)
      )
    } else {
      said = TapReader.AsMozhi(word: mozhi, small: nil, habit: mozhiHabit, capital: 0.0)
    }
    let readings = TapReader(ear: transliterator, words: tapWords).read(
      query.raw, mozhi: said, found: found, sentence: wordsAfter(before)
    )
    setLastRead(LastRead(query: query, mozhi: mozhi, before: before, readings: readings))
    return readings
  }

  /// How much the capital that a word begins with speaks for Mozhi, where it has a meaning
  /// (`ആനി` is `Ani`): less at the start of a sentence, where others put one, too.
  private static func capitalSays(_ before: String?) -> Float {
    before == FirstWords.nothing ? 1.0 : 3.0
  }

  /// The last Malayalam word of the sentence before the one that is being written;
  /// `FirstWords.nothing` when that one is the first, `nil` when there are only English ones.
  private func wordBefore(_ left: String?, dropLast: Bool) -> String? {
    let words = extractPrevWords(left, dropTrailingIncomplete: dropLast)
    if let last = words.last {
      return last
    }
    guard let left else { return FirstWords.nothing }
    let leftLen = left.utf16.count
    let end = leftLen - (dropLast ? Self.trailingMalayalamLen(left) : 0)
    return (end == 0 || FirstWords.isNext(Self.utf16Sub(left, 0, end))) ? FirstWords.nothing : nil
  }

  /// Which words are likelier after `before` than elsewhere: those that begin sentences, and
  /// those that this owner has written there.
  private func wordsAfter(_ before: String?) -> TapReader.Sentence? {
    guard let before else { return nil }
    if before == FirstWords.nothing {
      return TapReader.Sentence { word in
        -Float(FirstWords.bonus16(word)) / 16.0
      }
    }
    let pers = personal
    if pers.bigramKeys.isEmpty {
      return nil
    }
    return TapReader.Sentence { word in
      -Float(pers.bigramBonusOf(before, word)) / 16.0
    }
  }

  /// Puts the likeliest other readings of the typed letters among the suggested whole words.
  private static func addReadings(
    _ readings: [TapReader.Reading],
    typed: String,
    typedLen: Int,
    allowAbbrev: Bool,
    into out: inout [SpacePrediction]
  ) {
    guard let best = readings.first else { return }
    var shown = 0
    for r in readings {
      if r.cost - best.cost > Self.readingReach || shown >= Self.maxOtherReadings {
        break
      }
      if r.asLetters && !allowAbbrev {
        continue
      }
      if r.text != typed {
        out.append(
          SpacePrediction(
            text: r.text,
            deleteLeft: typedLen,
            attach: true,
            replaceWord: true,
            display: r.text,
            score: Self.scoreOf(r),
            reading: true
          )
        )
        shown += 1
      }
    }
  }

  /// A reading's cost on the scale of the suggestions: what a word costs that is spelled well.
  private static func scoreOf(_ r: TapReader.Reading) -> Int {
    max(60, javaRound(16.0 * Double(r.cost + 1.8)))
  }

  // MARK: - Suggest While Tapping

  /// Produces ranked suggestions while typing letter-by-letter in Mozhi.
  func suggestForTap(
    leftBeforeCursor: String?,
    rawMozhiKeys: String?,
    tapX: [Float]?,
    tapY: [Float]?,
    tapCount: Int,
    wordGoesOn: Bool,
    maxResults: Int,
    eagerAutofill: Bool = false
  ) -> [SpacePrediction] {
    guard let leftBeforeCursor, !leftBeforeCursor.isEmpty, !wordGoesOn, maxResults > 0 else {
      return []
    }
    let leftUnits = Array(leftBeforeCursor.utf16)
    let leftLen = leftUnits.count
    let last = leftUnits[leftLen - 1]
    if last == 0x0020 || last == 0x0009 || last == 0x00A0 {
      return predictNextWordList(leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill)
    }
    let rawLower = Self.toPureAsciiLower(rawMozhiKeys)
    let trailMlLen = rawLower != nil ? Self.trailingMalayalamLen(leftBeforeCursor) : 0
    let afterDigit = Self.isPrecededByAsciiDigit(leftBeforeCursor, trailMlLen: trailMlLen)
    let afterAscii = afterDigit || Self.isPrecededByAsciiLetter(leftBeforeCursor, trailMlLen: trailMlLen)
    let offerLatin = Self.shouldOfferVerbatimLatin(rawMozhiKeys, rawLower: rawLower, afterDigit: afterAscii)
    let latinDeleteLen = offerLatin ? trailMlLen : 0

    if symOfChar(last) < 0 {
      if offerLatin && latinDeleteLen > 0, let rawMozhiKeys {
        return [Self.makeVerbatimLatin(rawMozhiKeys, deleteLeft: latinDeleteLen, score: 188, afterDigit: afterAscii)]
      }
      return predictEnglishForTail(leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill)
    }
    guard let rawMozhiKeys, !rawMozhiKeys.isEmpty else {
      return predictNextList(
        leftBeforeCursor, wordGoesOn: false, maxResults: maxResults, eagerAutofill: eagerAutofill
      )
    }

    let word = cleanLeft(leftBeforeCursor)
    let wordUnits = Array(word.utf16)
    let wordLen = wordUnits.count
    if wordLen < 1 || wordLen > 20 {
      if offerLatin && latinDeleteLen > 0 {
        return [Self.makeVerbatimLatin(rawMozhiKeys, deleteLeft: latinDeleteLen, score: 188, afterDigit: afterAscii)]
      }
      return []
    }

    let query = TapQuery(typed: rawMozhiKeys, tapX: tapX, tapY: tapY, tapCount: tapCount)
    let qKeys = query.keys
    let qLen = query.length
    let hasExplicitShift = query.shifted
    let rawUnits = Array(rawMozhiKeys.utf16)
    let explicitInherentA =
      MalayalamText.isConsonant(wordUnits[wordLen - 1])
      && rawUnits[rawUnits.count - 1] == 97 // 'a'
    if qLen < 2 {
      var shortOut: [SpacePrediction] =
        wordLen >= (eagerAutofill ? 1 : 2)
        ? predictWordSuffixList(
          leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill,
          explicitInherentA: explicitInherentA
        )
        : []
      if eagerAutofill && shortOut.isEmpty && wordLen >= 2 {
        shortOut = appendNextWordsAfterCompleteWord(
          leftBeforeCursor, current: shortOut, maxResults: maxResults
        )
      }
      if offerLatin && latinDeleteLen > 0 {
        Self.ensureVerbatimLatin(
          &shortOut, raw: rawMozhiKeys, deleteLeft: latinDeleteLen,
          maxResults: maxResults, afterDigit: afterAscii
        )
      }
      return shortOut
    }

    let k0 = Int(qKeys[0])
    var byText = wordsForTaps(query)
    let pers = personal

    // Assess literal typed word strength early so strong long words skip expensive prefix scans.
    let wLit = findWord(word)
    let pLit = personalIndex(word)
    let passiveOnceLit = wLit < 0 && pLit >= 0 && pers.cost[pLit] >= GlidePersonal.passiveOnceCost
    var litPrior = wLit >= 0 ? Int(wCost[wLit]) : 260
    if pLit >= 0 {
      litPrior = min(litPrior, passiveOnceLit ? 190 : pers.cost[pLit])
    }
    if wLit < 0 && (pLit < 0 || passiveOnceLit) && wordLen >= 3 {
      let kf = knownFormCost(word)
      if kf >= 0 {
        litPrior = min(litPrior, kf)
      }
    }
    let litStrong = litPrior <= 185

    // 3. Manglish prefix completions across chillu/virama seams (qLen >= 3, e.g. keral -> കേരളം).
    if qLen >= 3 && (!litStrong || qLen <= 5) {
      let k1 = qKeys[1]
      let k2 = qKeys[2]
      let s0 = bucketStart[k0 * 26]
      let s1 = bucketStart[(k0 + 1) * 26]
      if s0 < s1 {
        for t in s0..<s1 {
          let off = templateOff(t)
          let len = templateLen(t)
          if len <= qLen || len > qLen + 10 {
            continue
          }
          if templateKey(off + 1) != k1 || templateKey(off + 2) != k2 {
            continue
          }
          let pen = Int(tPen[t])
          if pen > 24 {
            continue
          }
          let w = Int(tWord[t])
          let prior = Int(wCost[w])
          if prior > (litStrong ? 168 : (qLen >= 6 ? 204 : 184)) {
            continue
          }
          var match = true
          if qLen > 3 {
            for j in 3..<qLen {
              if templateKey(off + j) != qKeys[j] {
                match = false
                break
              }
            }
          }
          if !match {
            continue
          }
          let fit = pen + 14 + (len - qLen) * 3
          let maxPfxScan = qLen >= 6 ? Self.tapPrefixMaxCost16 + 36 : Self.tapPrefixMaxCost16 + 24
          if fit + prior > maxPfxScan {
            continue
          }
          let text = wordString(w)
          Self.putBetterTapCand(&byText, text: text, fit: fit, prior: prior, kind: 2)
        }
      }
    }

    // 4. The owner's own longer words.
    for i in 0..<pers.words.count {
      guard qLen >= 3, let pk = pers.keys[i], pk.count > qLen, pk.count <= qLen + 10,
        Self.sameStart(pk, qKeys, qLen)
      else {
        continue
      }
      Self.putBetterTapCand(
        &byText,
        text: Self.utf16String(pers.words[i]),
        fit: 20 + (pk.count - qLen) * 4,
        prior: pers.cost[i],
        kind: TapReader.longer
      )
    }
    preferPersonalCosts(&byText)

    // 5. Context rescoring of top whole-word candidates via VMG4 SWNG 3-gram + VMP2 bigrams.
    let prevWords = extractPrevWords(leftBeforeCursor, dropTrailingIncomplete: true)
    let prevWord = prevWords.last ?? ""
    var tapList = byText.values.sorted(by: Self.byTapCost)
    if !tapList.isEmpty && (!prevWords.isEmpty || !pers.bigramKeys.isEmpty) {
      var ctxBuf = [Int](repeating: 0, count: 48)
      var ctxLen = 0
      for pw in prevWords {
        ctxLen = wordPieces.split(pw, into: &ctxBuf, at: ctxLen)
      }
      var candBuf = [Int](repeating: 0, count: 24)
      let lim = min(16, tapList.count)
      for i in 0..<lim {
        let tc = tapList[i]
        if ctxLen > 0 {
          let cLen = wordPieces.split(tc.text, into: &candBuf, at: 0)
          if cLen > 0 {
            let ctxC = wordPieces.cost(before: ctxBuf, beforeCount: ctxLen, pieces: candBuf, count: cLen)
            let uncC = wordPieces.cost(pieces: candBuf, count: cLen)
            let delta = ((ctxC - uncC) * Self.swLmNum) / Self.swLmDen
            tc.cost += max(-72, min(64, delta))
          }
        }
        if !prevWord.isEmpty {
          let bg = pers.bigramBonusOf(prevWord, tc.text)
          if bg > 0 {
            tc.cost -= bg
          }
        }
      }
      tapList.sort(by: Self.byTapCost)
    }

    // 6. Whole words: every reading of the letters, and longer words that begin with them.
    var wholeWords = [SpacePrediction]()
    wholeWords.reserveCapacity(16)
    var bestWholeCost = Self.intMax
    for tc in tapList {
      if wholeWords.count >= 12 { break }
      if tc.text == word || (tc.kind != TapReader.longer && !hasExplicitShift) {
        continue
      }
      let maxAllowed: Int
      if tc.kind == TapReader.sameLetters {
        maxAllowed = Self.tapReplaceMaxCost16
      } else if tc.kind == TapReader.oneSlip {
        maxAllowed = Self.tapTypoMaxCost16
      } else {
        maxAllowed = Self.tapPrefixMaxCost16 + (qLen >= 6 ? 24 : 0)
      }
      if tc.cost > maxAllowed || (bestWholeCost < Self.intMax && tc.cost > bestWholeCost + 96) {
        continue
      }
      if litStrong {
        let news =
          tc.kind == TapReader.longer
          ? (tc.cost <= litPrior + 16 && tc.cost <= 152)
          : (tc.kind == TapReader.sameLetters && tc.fit <= 24 && tc.cost + 32 < litPrior)
        if !news {
          continue
        }
      }
      bestWholeCost = min(bestWholeCost, tc.cost)
      wholeWords.append(
        SpacePrediction(
          text: tc.text,
          deleteLeft: wordLen,
          attach: true,
          replaceWord: true,
          display: tc.text,
          score: tc.cost,
          reading: tc.kind != TapReader.longer
        )
      )
    }
    var pfxMass: Double = -1.0
    let allowTwoLetter: Bool
    if let rawLower {
      if rawLower.utf16.count >= 3 {
        allowTwoLetter = true
      } else if wLit < 0 && pLit < 0 {
        pfxMass = prefixMass(word, "")
        allowTwoLetter = pfxMass == 0.0
      } else {
        allowTwoLetter = false
      }
    } else {
      allowTwoLetter = false
    }
    if !hasExplicitShift && rawLower != nil {
      Self.addReadings(
        readTaps(
          query: query, mozhi: word,
          before: wordBefore(leftBeforeCursor, dropLast: true), words: byText
        ),
        typed: word,
        typedLen: wordLen,
        allowAbbrev: allowTwoLetter,
        into: &wholeWords
      )
    }
    wholeWords.sort(by: Self.byPredScore)

    // 6b. Script-mixing for touch-typed English words and acronyms.
    if let rawLower, rawLower.utf16.count >= 2 {
      let latDel = latinDeleteLen > 0 ? latinDeleteLen : wordLen
      if let curatedMl = englishByExact[rawLower], allowTwoLetter {
        let bestMl = pickBestCuratedMalayalam(curatedMl, wholeWords: wholeWords)
        var mlIdx = Self.indexOfPredictionText(wholeWords, bestMl)
        let mlScore: Int
        if mlIdx >= 0 {
          mlScore = wholeWords[mlIdx].score
        } else if bestMl != word {
          mlScore =
            litStrong
            ? max(litPrior + 14, 160)
            : (wholeWords.isEmpty ? 150 : min(wholeWords[0].score + 2, 168))
          wholeWords.append(
            SpacePrediction(
              text: bestMl, deleteLeft: wordLen, attach: true, replaceWord: true,
              display: bestMl, score: mlScore
            )
          )
          mlIdx = wholeWords.count - 1
        } else {
          mlScore = litStrong ? max(litPrior + 14, 160) : 156
          mlIdx = wholeWords.count - 1
        }
        let latinDisplay = rawMozhiKeys
        if Self.indexOfPredictionText(wholeWords, latinDisplay) < 0 {
          let enScore = litStrong ? max(mlScore + 1, litPrior + 15) : mlScore + 1
          wholeWords.insert(
            Self.makeVerbatimLatin(latinDisplay, deleteLeft: latDel, score: enScore, afterDigit: afterDigit),
            at: mlIdx + 1
          )
        }
      } else if (wholeWords.isEmpty || wholeWords[0].score > Self.unsureReading16)
        && wLit < 0
        && pLit < 0
        && (pfxMass >= 0.0 ? pfxMass : prefixMass(word, "")) == 0.0
      {
        let beforeW =
          (trailMlLen > 0 && trailMlLen <= leftLen)
          ? Self.utf16Sub(leftBeforeCursor, 0, leftLen - trailMlLen)
          : ""
        let ctxBefore = formAfter(beforeW)
        let afterMl = ctxBefore == FormChooser.afterMalayalam || ctxBefore == FormChooser.afterLoan
        if afterMl && !wholeWords.isEmpty {
          let latSc = wholeWords[0].score + 1
          wholeWords.insert(
            Self.makeVerbatimLatin(rawMozhiKeys, deleteLeft: latDel, score: latSc, afterDigit: afterDigit),
            at: 1
          )
        } else {
          wholeWords.insert(
            Self.makeVerbatimLatin(rawMozhiKeys, deleteLeft: latDel, score: 188, afterDigit: afterDigit),
            at: 0
          )
        }
      }
    }

    // Suggestion-only forms are still useful with Auto-accept off.
    if offerLatin && !afterDigit, let rawLower, rawMozhiKeys == rawLower, latinDeleteLen > 0 {
      var at = min(2, wholeWords.count)
      for alt in spellingSuggestions(rawLower) {
        if alt != word && Self.indexOfPredictionText(wholeWords, alt) < 0 {
          wholeWords.insert(
            SpacePrediction(
              text: alt, deleteLeft: latinDeleteLen, attach: true, replaceWord: true,
              display: alt, score: 189
            ),
            at: at
          )
          at += 1
        }
      }
    }

    // 6c. Bilingual English spell correction and prefix auto-complete while tapping.
    if let rawLower,
      !afterDigit,
      latinDeleteLen > 0,
      typingPriority == .auto,
      !Self.isMixedCaseMozhi(rawMozhiKeys),
      englishEngineStorage.isReady
    {
      let beforeWord =
        (trailMlLen > 0 && trailMlLen <= leftLen)
        ? Self.utf16Sub(leftBeforeCursor, 0, leftLen - trailMlLen)
        : ""
      if EnglishEngine.endsWithLatinApostrophe(beforeWord)
        && EnglishEngine.isApostropheClitic(rawMozhiKeys)
      {
        if Self.indexOfPredictionText(wholeWords, rawMozhiKeys) < 0 {
          wholeWords.insert(
            SpacePrediction(
              text: rawMozhiKeys, deleteLeft: latinDeleteLen, attach: true, replaceWord: true,
              display: rawMozhiKeys, score: 96
            ),
            at: 0
          )
        }
      } else if rawLower.utf16.count >= 2 {
        let afterCtx = formAfter(beforeWord)
        let inEnRun = afterCtx == FormChooser.afterLatin || formContextLean(beforeWord) <= -32
        let mlEmpty =
          wLit < 0 && pLit < 0 && prefixMass(word, "") == 0.0 && !hasOpenedChilluMass(word)
        var addedEnglish = false
        if rawLower.utf16.count >= 3
          && !englishEngineStorage.isKnownSpelling(rawLower)
          && englishWithoutApostrophe[rawLower] == nil
          && (inEnRun || (mlEmpty && wLit < 0 && pLit < 0))
        {
          let corrs = englishEngineStorage.correctSpelling(
            rawLower, rawKeys: rawMozhiKeys, tapX: tapX, tapY: tapY, tapCount: tapCount,
            maxResults: 3
          )
          for (i, cs) in corrs.enumerated() {
            let cw = cs.word
            if cw != word && Self.indexOfPredictionText(wholeWords, cw) < 0 {
              if inEnRun {
                let sc = 120 + min(48, cs.score / 4) + i * 2
                wholeWords.append(
                  SpacePrediction(
                    text: cw, deleteLeft: latinDeleteLen, attach: true, replaceWord: true,
                    display: cw, score: sc
                  )
                )
              } else {
                let baseSc = 190 + i * 4
                let vIdx = Self.indexOfPredictionText(wholeWords, rawMozhiKeys)
                var lastMlLex = -1
                for k in 0..<wholeWords.count {
                  let e = wholeWords[k]
                  if !FormChooser.isLatin(e.text)
                    && e.score <= 232
                    && (findWord(e.text) >= 0 || personalIndex(e.text) >= 0)
                  {
                    lastMlLex = k
                  }
                }
                var ins = max(vIdx >= 0 ? vIdx + 1 : 0, lastMlLex + 1)
                while ins < wholeWords.count {
                  if wholeWords[ins].score <= baseSc {
                    ins += 1
                  } else {
                    break
                  }
                }
                var sc = baseSc
                for k in 0..<ins {
                  sc = max(sc, wholeWords[k].score + 1)
                }
                wholeWords.insert(
                  SpacePrediction(
                    text: cw, deleteLeft: latinDeleteLen, attach: true, replaceWord: true,
                    display: cw, score: sc
                  ),
                  at: ins
                )
              }
              addedEnglish = true
            }
          }
        }
        if inEnRun || (rawLower.utf16.count >= 3 && mlEmpty) {
          let comps = englishEngineStorage.completePrefix(
            rawLower, rawKeys: rawMozhiKeys, maxResults: inEnRun ? 6 : 3
          )
          var neutralCompBase = 198
          if !inEnRun {
            for e in wholeWords {
              neutralCompBase = max(neutralCompBase, e.score + 2)
            }
          }
          for (i, cp) in comps.enumerated() {
            let cw = cp.word
            if cw != word && Self.indexOfPredictionText(wholeWords, cw) < 0 {
              let sc =
                inEnRun
                ? (112 + min(48, cp.prior16 / 4) + i * 2)
                : (neutralCompBase + i * 4)
              wholeWords.append(
                SpacePrediction(
                  text: cw, deleteLeft: latinDeleteLen, attach: true, replaceWord: true,
                  display: cw, score: sc
                )
              )
              addedEnglish = true
            }
          }
        }
        if addedEnglish && inEnRun {
          wholeWords.sort(by: Self.byPredScore)
        }
      }
    }

    // 7. Gather literal-word inflections and completions.
    let skipOovSuffixes =
      wLit < 0
      && pLit < 0
      && !wholeWords.isEmpty
      && wholeWords[0].score <= 200
      && prefixMass(word, "") == 0.0
      && !hasOpenedChilluMass(word)
    var suffixes: [SpacePrediction] =
      skipOovSuffixes
      ? []
      : (wordLen >= (eagerAutofill ? 1 : 2)
        ? predictWordSuffixList(
          leftBeforeCursor, maxResults: maxResults, eagerAutofill: eagerAutofill,
          explicitInherentA: explicitInherentA
        )
        : [])

    if wholeWords.isEmpty {
      var out =
        eagerAutofill && !skipOovSuffixes
        ? appendNextWordsAfterCompleteWord(leftBeforeCursor, current: suffixes, maxResults: maxResults)
        : suffixes
      if offerLatin && latinDeleteLen > 0 {
        Self.ensureVerbatimLatin(
          &out, raw: rawMozhiKeys, deleteLeft: latinDeleteLen,
          maxResults: maxResults, afterDigit: afterDigit
        )
      }
      return out
    }
    if suffixes.isEmpty {
      var out = wholeWords.count > maxResults ? Array(wholeWords.prefix(maxResults)) : wholeWords
      if eagerAutofill {
        if !skipOovSuffixes {
          out = appendNextWordsAfterCompleteWord(leftBeforeCursor, current: out, maxResults: maxResults)
        } else {
          appendContinuationsForTopReading(
            leftBeforeCursor, word: word, topWhole: wholeWords[0], out: &out, maxResults: maxResults
          )
        }
      }
      if offerLatin && latinDeleteLen > 0 {
        Self.ensureVerbatimLatin(
          &out, raw: rawMozhiKeys, deleteLeft: latinDeleteLen,
          maxResults: maxResults, afterDigit: afterDigit
        )
      }
      return out
    }

    // Keep 1-codepoint natural-spelling replacements as readings of the whole word instead of a
    // second chip for the ending.
    for wi in 0..<wholeWords.count {
      let wp = wholeWords[wi]
      if wp.reading && Self.utf16StartsWith(wp.text, word) && wp.text.utf16.count <= wordLen + 1 {
        if let dup = Self.findSuffixForFull(suffixes, word: word, targetFull: wp.text) {
          if dup.score < wp.score {
            wholeWords[wi] = wp.withScore(dup.score)
          }
          if let idx = suffixes.firstIndex(of: dup) {
            suffixes.remove(at: idx)
          }
        }
      }
    }
    wholeWords.sort(by: Self.byPredScore)

    // 8. Merge whole-word replacements and suffixes without duplicating any resulting full word.
    var merged = [SpacePrediction]()
    merged.reserveCapacity(maxResults)
    var seenFull = Set<String>()
    seenFull.reserveCapacity(maxResults * 2)
    let topWhole = wholeWords[0]
    let pTop = personalIndex(topWhole.text)
    let topDictBeatsUnlistedPersonal =
      wLit < 0
      && pLit >= 0
      && !hasExplicitShift
      && topWhole.reading
      && findWord(topWhole.text) >= 0
      && pTop >= 0
      && pers.cost[pTop] <= pers.cost[pLit]
    let wholeLeads =
      !litStrong
      || (!hasExplicitShift && topWhole.score + 20 < litPrior)
      || topDictBeatsUnlistedPersonal
    if wholeLeads {
      var combined = [SpacePrediction]()
      combined.reserveCapacity(wholeWords.count + suffixes.count)
      combined.append(contentsOf: suffixes)
      combined.append(contentsOf: wholeWords)
      combined.sort(by: Self.byPredScore)
      Self.addMergedTapPredictions(
        &merged, seenFull: &seenFull, src: combined, word: word,
        maxResults: maxResults, preferSuffixes: suffixes
      )
    } else {
      let suffixLeads = !suffixes.isEmpty && suffixes[0].score <= topWhole.score + 8
      if suffixLeads {
        let promoteAlt =
          topWhole.score <= litPrior + 24
          && (suffixes.count < 2 || topWhole.score <= suffixes[1].score + 16)
        var si = 0
        Self.addOneMergedTap(&merged, seenFull: &seenFull, pred: suffixes[si], word: word)
        si += 1
        var wi = 0
        if promoteAlt && wi < wholeWords.count && merged.count < maxResults {
          Self.addOneMergedTap(&merged, seenFull: &seenFull, pred: wholeWords[wi], word: word)
          wi += 1
        }
        var tail = [SpacePrediction]()
        if si < suffixes.count { tail.append(contentsOf: suffixes[si...]) }
        if wi < wholeWords.count { tail.append(contentsOf: wholeWords[wi...]) }
        tail.sort(by: Self.byPredScore)
        Self.addMergedTapPredictions(
          &merged, seenFull: &seenFull, src: tail, word: word,
          maxResults: maxResults, preferSuffixes: suffixes
        )
      } else {
        var combined = [SpacePrediction]()
        combined.reserveCapacity(wholeWords.count + suffixes.count)
        combined.append(contentsOf: suffixes)
        combined.append(contentsOf: wholeWords)
        combined.sort(by: Self.byPredScore)
        Self.addMergedTapPredictions(
          &merged, seenFull: &seenFull, src: combined, word: word,
          maxResults: maxResults, preferSuffixes: suffixes
        )
      }
    }
    if eagerAutofill && !skipOovSuffixes {
      merged = appendNextWordsAfterCompleteWord(
        leftBeforeCursor, current: merged, maxResults: maxResults
      )
    }
    if offerLatin && latinDeleteLen > 0 {
      Self.ensureVerbatimLatin(
        &merged, raw: rawMozhiKeys, deleteLeft: latinDeleteLen,
        maxResults: maxResults, afterDigit: afterDigit
      )
    }
    return merged
  }

  private func appendContinuationsForTopReading(
    _ leftBeforeCursor: String,
    word: String,
    topWhole: SpacePrediction,
    out: inout [SpacePrediction],
    maxResults: Int
  ) {
    let topText = topWhole.text
    if topText.isEmpty || out.count >= maxResults {
      return
    }
    let leftLen = leftBeforeCursor.utf16.count
    let wordLen = word.utf16.count
    let beforeWord = leftLen >= wordLen ? Self.utf16Sub(leftBeforeCursor, 0, leftLen - wordLen) : ""
    let topLeft = beforeWord + topText
    var seen = Set<String>()
    seen.reserveCapacity(maxResults * 2)
    for item in out {
      seen.insert(item.display)
    }
    let baseScore = max(210, topWhole.score + 36)
    let topLen = topText.utf16.count
    if !FormChooser.isLatin(topText)
      && topWhole.reading
      && (findWord(topText) >= 0 || personalIndex(topText) >= 0)
    {
      let sufCap = min(20, max(6, (maxResults - out.count) / 2))
      let topSuf = predictWordSuffixList(topLeft, maxResults: sufCap, eagerAutofill: true)
      for (i, s) in topSuf.enumerated() {
        if out.count >= maxResults { break }
        if !s.attach || s.replaceWord || s.deleteLeft < 0 || s.deleteLeft > topLen
          || seen.contains(s.display)
        {
          continue
        }
        let full = Self.utf16Sub(topText, 0, topLen - s.deleteLeft) + s.text
        out.append(
          SpacePrediction(
            text: full,
            deleteLeft: wordLen,
            attach: true,
            replaceWord: false,
            display: s.display,
            score: max(baseScore + i, s.score)
          )
        )
        seen.insert(s.display)
      }
    }
    let wantNext = min(18, maxResults - out.count)
    if wantNext > 0 {
      let nextWords = predictNextWordList(topLeft + " ", maxResults: wantNext, eagerAutofill: true)
      let nextBase = max(baseScore + 28, 250)
      for (i, nw) in nextWords.enumerated() {
        if out.count >= maxResults { break }
        if nw.text != topText && !seen.contains(nw.display) {
          out.append(nw.withScore(max(nextBase + i, nw.score)))
          seen.insert(nw.display)
        }
      }
    }
  }

  // MARK: - Spellings, Natural Readings, and Word Joins

  /// Readings to show even if they are not reliable enough to enter automatically.
  func spellingSuggestions(_ lower: String) -> [String] {
    var out = [String]()
    out.reserveCapacity(3)
    let entry = commonEnglish[lower] ?? curatedEnglish[lower]
    guard let entry else {
      if let abbr = abbrevByLetters[lower] {
        out.append(abbr.malayalam)
        return out
      }
      if lower.utf16.count >= 6, let derived = englishEndings.inMalayalam(lower, withRe: true) {
        addMalayalamWithVariant(&out, lower: lower, ml: derived)
      }
      return out
    }
    let bucket = (Int(entry.keys[0]) << 5) | Int(entry.keys[entry.keys.count - 1])
    if let peers = englishByEnds[bucket] {
      for peer in peers {
        if peer.english != entry.english
          && peer.prior <= entry.prior + Self.repeatWindow16
          && peer.keys == entry.keys
          && !peer.english.utf16.contains(0x0027)
        {
          out.append(peer.english)
        }
      }
    }
    if let contractionPeer = englishEngineStorage.contractionPeer(lower),
      Self.asciiLowerCase(contractionPeer) != lower,
      !out.contains(contractionPeer)
    {
      out.append(contractionPeer)
    }
    if lower.utf16.count < 3 && pronunciations[lower] == nil && abbrevByLetters[lower] == nil {
      return out
    }
    if let ml = naturalSpelling(lower) {
      addMalayalamWithVariant(&out, lower: lower, ml: ml)
    }
    return out
  }

  private func addMalayalamWithVariant(_ out: inout [String], lower: String, ml: String) {
    out.append(ml)
    if Self.utf16EndsWith(lower, "ing") {
      if Self.utf16EndsWith(ml, "ിംഗ്") {
        out.append(Self.utf16Sub(ml, 0, ml.utf16.count - "ിംഗ്".utf16.count) + "ിങ്")
      } else if Self.utf16EndsWith(ml, "ിങ്") {
        out.append(Self.utf16Sub(ml, 0, ml.utf16.count - "ിങ്".utf16.count) + "ിംഗ്")
      }
    } else if Self.utf16EndsWith(lower, "able") {
      if let longE = ableLongEVariant(lower: lower, ml: ml) {
        out.append(longE)
      }
    }
  }

  private func ableLongEVariant(lower: String, ml: String) -> String? {
    let suffixLen = "ബിൾ".utf16.count
    if englishByExact[lower] != nil
      || !Self.utf16EndsWith(ml, "ബിൾ")
      || Self.utf16EndsWith(ml, "േബിൾ")
      || Self.utf16EndsWith(ml, "ഏബിൾ")
      || ml.utf16.count <= suffixLen
    {
      return nil
    }
    let base = Self.utf16Sub(ml, 0, ml.utf16.count - suffixLen)
    let lastU = Self.utf16CharAt(base, base.utf16.count - 1)
    return MalayalamText.isConsonant(lastU) ? (base + "േബിൾ") : nil
  }

  /// Shared by tap and glide: prefer a known pronunciation over a letter-by-letter guess.
  func naturalSpelling(_ lower: String) -> String? {
    if let pronunciation = pronunciations[lower] {
      return pronunciation
    }
    if let listed = englishByExact[lower], !listed.isEmpty {
      return listed[0]
    }
    if let abbr = abbrevByLetters[lower] {
      return abbr.malayalam
    }
    let lowerLen = lower.utf16.count
    let guesses: [Transliterator.Hypothesis] =
      (transliterator != nil && lowerLen >= 3)
      ? transliterator!.transliterate(lower, maxResults: 8)
      : []
    if lowerLen >= 5, let first = guesses.first {
      let lead = guesses.count > 1 ? guesses[1].cost16 - first.cost16 : Self.loanReadLead16
      if lead >= Self.loanReadLead16 && knownWordCost(first.text) != FormChooser.none {
        return first.text
      }
    }
    if let derived = englishEndings.inMalayalam(lower, withRe: false) {
      return derived
    }
    guard let first = guesses.first else {
      return englishEndings.inMalayalam(lower, withRe: true)
    }
    if lowerLen < 5 {
      if guesses.count > 1 && guesses[1].cost16 - first.cost16 < Self.loanReadLead16 {
        return nil
      }
      return knownWordCost(first.text) != FormChooser.none ? first.text : nil
    }
    if Self.utf16StartsWith(lower, "re") && first.cost16 > 52 * lowerLen {
      if let reDerived = englishEndings.inMalayalam(lower, withRe: true) {
        return reDerived
      }
    }
    return Float(first.cost16) <= 56.8 * (Float(lowerLen) + 1.5) ? first.text : nil
  }

  private static func trailingLatinWord(_ left: String?) -> String? {
    guard let left, !left.isEmpty else { return nil }
    let units = Array(left.utf16)
    let end = units.count
    var start = end
    while start > 0 && end - start < 24 {
      let c = units[start - 1]
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
        start -= 1
      } else {
        break
      }
    }
    let len = end - start
    if len < 2 {
      return nil
    }
    if start > 0 {
      let prev = units[start - 1]
      if isJavaLetterOrDigit(prev) || prev == 0x0027 {
        return nil
      }
    }
    let word = utf16String(units, start, end)
    // Do not attach lowercase suffixes onto ALL-CAPS abbreviations (PDF, APK).
    return word == asciiUpperCase(word) ? nil : word
  }

  /// An English ending (`able`, `ing`), or the second half of an English word, for the word before
  /// the cursor; `nil` when there is none.
  func buildWordJoin(
    _ s: Stroke,
    left: String?,
    leftMl: String,
    strongMlJoined: String?,
    spaceEnglish: [Scored]?,
    newWords: [Scored]
  ) -> JoinPlan? {
    let leftLatin = leftMl.isEmpty ? Self.trailingLatinWord(left) : nil
    let leftEn: String?
    if let leftLatin {
      leftEn = Self.asciiLowerCase(leftLatin)
    } else if !leftMl.isEmpty {
      leftEn = loanToEnglish[leftMl]
    } else {
      leftEn = nil
    }
    guard let leftEn else { return nil }
    var bestOpt: EnglishEndings.Join? = nil
    var bestFit = Self.intMax

    // 1. Check regular English suffixes directly against the stroke.
    for rule in EnglishEndings.endings {
      if rule.keys.count < 2 {
        continue
      }
      if leftLatin == nil && !rule.hasMalayalam {
        continue
      }
      let fit = readCost(rule.keys, rule.keys.count, s)
      if fit < 0 || fit > Self.englishCloseFit16
        || (bestOpt != nil && bestOpt!.listed && fit >= bestFit)
      {
        continue
      }
      if let opt = englishEndings.join(
        leftEn, rule.text, keys: Self.keyLetters(rule.keys), unlisted: true
      ) {
        if bestOpt == nil
          || (opt.listed && !bestOpt!.listed)
          || (opt.listed == bestOpt!.listed && fit < bestFit)
        {
          bestOpt = opt
          bestFit = fit
        }
      }
    }

    // 2. For Latin + Latin, also check matched standalone English words (screen + shot, re + start).
    if leftLatin != nil, let spaceEnglish {
      for en in spaceEnglish {
        if en.fit > Self.englishCloseFit16 || en.fit >= bestFit {
          continue
        }
        guard let partLower = Self.toPureAsciiLower(en.text) else { continue }
        if let opt = englishEndings.join(
          leftEn, partLower, keys: Self.keyLetters(en.keys), unlisted: false
        ), opt.listed {
          if bestOpt == nil || !bestOpt!.listed || en.fit < bestFit {
            bestOpt = opt
            bestFit = en.fit
          }
        }
      }
    }
    guard let bestOpt else { return nil }
    let fitsBest =
      bestOpt.certain
      && Self.beatsNewWords(
        ending: bestOpt.ending ?? bestOpt.text,
        cost: bestFit + (leftLatin != nil ? Self.englishEnding16 : Self.loanEnding16),
        newWords: newWords
      )
    if leftLatin != nil {
      let cand = Candidate(
        text: bestOpt.text,
        deleteLeft: bestOpt.deleteLeft,
        attach: true,
        keys: bestOpt.keys,
        inlineReadings: fitsBest ? 2 : 0,
        promoteJoin: !fitsBest && bestOpt.prominent
      )
      return JoinPlan(candidates: [cand], autoJoin: fitsBest, fit16: bestFit)
    }
    guard let optEnding = bestOpt.ending else { return nil }
    var autoJoin = fitsBest && strongMlJoined == nil
    var mlCands = loanJoinCandidates(
      leftMl: leftMl, suffix: optEnding, keys: bestOpt.keys,
      autoJoin: autoJoin, promoteInline: bestOpt.prominent
    )
    if mlCands.isEmpty {
      return nil
    }
    if !autoJoin && fitsBest, let strongMlJoined {
      let leftMlLen = leftMl.utf16.count
      for ci in mlCands {
        let candJoined = Self.utf16Sub(leftMl, 0, max(0, leftMlLen - ci.deleteLeft)) + ci.text
        if strongMlJoined == candJoined {
          autoJoin = true
          mlCands = loanJoinCandidates(
            leftMl: leftMl, suffix: optEnding, keys: bestOpt.keys,
            autoJoin: true, promoteInline: bestOpt.prominent
          )
          break
        }
      }
    }
    return mlCands.isEmpty ? nil : JoinPlan(candidates: mlCands, autoJoin: autoJoin, fit16: bestFit)
  }

  private static func beatsNewWords(ending: String, cost: Int, newWords: [Scored]) -> Bool {
    for word in newWords {
      if asciiLowerCase(word.text) != ending {
        return cost <= word.cost
      }
    }
    return true
  }

  private func loanJoinCandidates(
    leftMl: String,
    suffix: String,
    keys: String,
    autoJoin: Bool,
    promoteInline: Bool
  ) -> [Candidate] {
    guard let full = EnglishEndings.attach(leftMl, suffix), full != leftMl else {
      return []
    }
    var forms = [full]
    if suffix == "able" {
      if let variant = ableLongEVariant(lower: suffix, ml: full) {
        forms.append(variant)
      }
    } else if suffix == "ing" && Self.utf16EndsWith(full, "ിംഗ്") {
      forms.append(Self.utf16Sub(full, 0, full.utf16.count - "ിംഗ്".utf16.count) + "ിങ്")
    }
    let alignAkshara = suffix == "able" || suffix == "ed" || suffix == "er"
    let leftUnits = Array(leftMl.utf16)
    let leftLen = leftUnits.count
    var out = [Candidate]()
    out.reserveCapacity(forms.count)
    for (i, target) in forms.enumerated() {
      let targetUnits = Array(target.utf16)
      var prefix = 0
      let lim = min(leftLen, targetUnits.count)
      while prefix < lim && leftUnits[prefix] == targetUnits[prefix] {
        prefix += 1
      }
      if alignAkshara && prefix < leftLen && leftUnits[prefix] == Self.virama {
        let step = MalayalamText.prevAksharaStep(leftUnits)
        if step > 0 && step < leftLen {
          prefix = min(prefix, leftLen - step)
        }
      }
      let del = leftLen - prefix
      let ins = Self.utf16String(targetUnits, prefix, targetUnits.count)
      if !ins.isEmpty {
        out.append(
          Candidate(
            text: ins,
            deleteLeft: del,
            attach: true,
            keys: keys,
            inlineReadings: (i == 0 && autoJoin) ? max(2, forms.count) : 0,
            promoteJoin: i == 0 && !autoJoin && promoteInline
          )
        )
      }
    }
    return out
  }

  static func appendUniqueJoinCandidates(_ out: inout [Candidate], _ joinList: [Scored]) {
    for sc in joinList {
      var dup = false
      for existing in out {
        if existing.text == sc.text && existing.deleteLeft == sc.deleteLeft {
          dup = true
          break
        }
      }
      if !dup {
        out.append(Candidate(text: sc.text, deleteLeft: sc.deleteLeft, attach: true, keys: keyLetters(sc.keys)))
      }
    }
  }

  /// One-tap `+suffix` chips when a user types a word right after a single space following a Latin
  /// word or Malayalam loanword that forms a valid join.
  func joinedTapPredictions(
    beforeWord: String?,
    rawKeys: String?,
    currentDeleteLen: Int,
    trailing: String?,
    asAlt: Bool
  ) -> [SpacePrediction] {
    guard let beforeWord else { return [] }
    let bwUnits = Array(beforeWord.utf16)
    if bwUnits.count < 3 || bwUnits[bwUnits.count - 1] != 0x0020 {
      return []
    }
    if bwUnits[bwUnits.count - 2] == 0x0020 {
      return []
    }
    let withoutSpace = Self.utf16String(bwUnits, 0, bwUnits.count - 1)
    guard let partLower = Self.toPureAsciiLower(rawKeys), partLower.utf16.count >= 2 else {
      return []
    }
    let leftMl = cleanLeft(withoutSpace)
    let leftLatin = leftMl.isEmpty ? Self.trailingLatinWord(withoutSpace) : nil
    let leftEn = leftLatin.map { Self.asciiLowerCase($0) } ?? loanToEnglish[leftMl]
    guard let leftEn else { return [] }
    guard let opt = englishEndings.join(leftEn, partLower, keys: partLower, unlisted: true),
      opt.prominent
    else {
      return []
    }
    let trail = trailing ?? ""
    let trailLen = trail.utf16.count
    let cands: [Candidate]
    if leftLatin != nil {
      cands = [Candidate(text: opt.text, deleteLeft: opt.deleteLeft, attach: true, keys: partLower)]
    } else if let ending = opt.ending {
      guard let rule = EnglishEndings.find(ending), rule.hasMalayalam else {
        return []
      }
      cands = loanJoinCandidates(
        leftMl: leftMl, suffix: ending, keys: partLower, autoJoin: false, promoteInline: true
      )
    } else {
      return []
    }
    var out = [SpacePrediction]()
    out.reserveCapacity(cands.count)
    for (i, c) in cands.enumerated() {
      let del = currentDeleteLen + 1 + c.deleteLeft + trailLen
      let disp = "+" + c.text
      if asAlt {
        out.append(
          SpacePrediction(
            text: c.text + trail,
            deleteLeft: del,
            deleteRight: 0,
            attach: true,
            replaceWord: true,
            isAlternate: true,
            insertWithoutSpace: false,
            display: disp,
            score: 105 + i
          ).asJoin()
        )
      } else {
        out.append(
          SpacePrediction(
            text: c.text,
            deleteLeft: del,
            attach: true,
            replaceWord: true,
            display: disp,
            score: 148 + i
          ).asJoin()
        )
      }
    }
    return out
  }

  // MARK: - FormChooser Decision Pipeline

  /// What the space bar enters for the letters tapped since the last space, and the other readings
  /// to offer; `nil` to leave them as Mozhi reads them, with nothing to offer.
  func chooseTappedWord(
    keys: String,
    mozhi: String,
    before: String?,
    lean: FormChooser.Lean,
    remembered: String?,
    ontoNumber: Bool,
    priority: TypingPriority,
    tapX: [Float]?,
    tapY: [Float]?,
    tapCount: Int
  ) -> FormChooser.Choice? {
    let decides = remembered == nil && priority == .auto
    let lower = Self.toPureAsciiLower(keys)
    let keysLen = keys.utf16.count
    if decides && keysLen == 1 && lower != nil {
      let letter = Self.utf16CharAt(keys, 0)
      let chosenText =
        ontoNumber
        ? keys
        : LoneLetter.alone(letter, lean: lean, mozhiHabit: mozhiHabit - TapReader.usualMozhiHabit)
      return letterAs(letter, text: chosenText, mozhi: mozhi)
    }
    let e = formEvidence(
      keys: keys, mozhi: mozhi, reader: mozhiReader, unlisted: lean.afterLatin && !ontoNumber
    )
    if decides && staysAsTyped(keys: keys, mozhi: mozhi, e: e, lean: lean, ontoNumber: ontoNumber) {
      return leftAsTyped(keys: keys, mozhi: mozhi, e: e)
    }
    let asBefore: FormChooser.Choice? =
      e == nil
      ? FormChooser.rememberedChoice(mozhi: mozhi, text: remembered)
      : FormChooser.choose(e!, lean: lean, remembered: remembered)
    let small = keysLen >= 2 ? Self.withoutFirstCapital(keys) : nil
    var readings: [TapReader.Reading] =
      small != nil
      ? malayalamReadings(
        keys: keys, mozhi: mozhi, before: before, tapX: tapX, tapY: tapY, tapCount: tapCount
      )
      : []
    if ontoNumber && !Self.isWordOntoNumber(keys: keys, readings: readings) {
      let ending = decides ? Self.endingsOfNumbers[keys] : nil
      if let ending {
        return FormChooser.Choice(
          form: FormChooser.natural, text: ending, others: [mozhi, keys],
          mozhi: mozhi, latin: keys, loan: nil
        )
      }
      return asBefore
    }
    if decides && WordShape.hasNoVowel(keys) {
      readings = Self.withoutMozhi(readings)
      if !isSaid(readings: readings, e: e, lean: lean) {
        return leftAsTyped(keys: keys, mozhi: mozhi, e: e)
      }
    }
    if decides, let asBefore, asBefore.text == keys, small == nil,
      let lower, abbreviations[lower] != nil
    {
      return leftAsTyped(keys: keys, mozhi: mozhi, e: e)
    }
    var choice = asBefore
    if remembered == nil && !readings.isEmpty, let small {
      if small == keys {
        choice = weigh(
          keys: keys, mozhi: mozhi, e: e, readings: readings,
          lean: lean, tapX: tapX, tapY: tapY, tapCount: tapCount
        )
      } else {
        choice = weigh(
          keys: small,
          mozhi: mozhi,
          e: formEvidence(keys: small, mozhi: mozhi, reader: mozhiReader, unlisted: lean.afterLatin),
          readings: readings,
          lean: lean,
          tapX: tapX,
          tapY: tapY,
          tapCount: tapCount
        ).withCapital()
      }
    } else if choice == nil, let remembered, remembered == mozhi, !mozhi.isEmpty {
      var others: [String] = []
      others.reserveCapacity(4)
      let natural = naturalSpelling(keys: keys, lower: lower, mozhi: mozhi, e: e, readings: readings)
      FormChooser.addOther(&others, natural, chosen: mozhi)
      for r in readings {
        if others.count >= 2 { break }
        FormChooser.addOther(&others, r.text, chosen: mozhi)
      }
      FormChooser.addOther(&others, keys, chosen: mozhi)
      choice = FormChooser.Choice(
        form: FormChooser.mozhi, text: mozhi, others: others, mozhi: mozhi, latin: keys, loan: nil
      )
    }
    if priority == .auto {
      return choice
    }
    let natural = naturalSpelling(keys: keys, lower: lower, mozhi: mozhi, e: e, readings: readings)
    let resolved: FormChooser.Choice
    if let choice {
      resolved = choice
    } else {
      var others = [String]()
      others.reserveCapacity(2)
      FormChooser.addOther(&others, natural, chosen: mozhi)
      FormChooser.addOther(&others, keys, chosen: mozhi)
      resolved = FormChooser.Choice(
        form: FormChooser.mozhi, text: mozhi, others: others, mozhi: mozhi, latin: keys, loan: nil
      )
    }
    return resolved.withPriority(priority, natural: natural)
  }

  /// One letter as the word `text`, with what else it may be; see `LoneLetter`.
  func letterAs(_ letter: UInt16, text: String, mozhi: String) -> FormChooser.Choice {
    let latin = LoneLetter.asTyped(letter)
    var others = [String]()
    others.reserveCapacity(4)
    FormChooser.addOther(&others, LoneLetter.word(letter), chosen: text)
    FormChooser.addOther(&others, latin, chosen: text)
    FormChooser.addOther(&others, LetterNames.of(letter), chosen: text)
    FormChooser.addOther(&others, mozhi, chosen: text)
    let form =
      FormChooser.isLatin(text)
      ? FormChooser.latin
      : (text == mozhi ? FormChooser.mozhi : FormChooser.natural)
    return FormChooser.Choice(
      form: form, text: text, others: others, mozhi: mozhi, latin: latin, loan: nil
    )
  }

  private func staysAsTyped(
    keys: String,
    mozhi: String,
    e: FormChooser.Evidence?,
    lean: FormChooser.Lean,
    ontoNumber: Bool
  ) -> Bool {
    let inEnglish = lean.message >= MessageLanguage.clear
    if ontoNumber {
      let enMatch = e?.english.map { Self.asciiLowerCase($0) == Self.asciiLowerCase(keys) } ?? false
      return inEnglish || WordShape.isOrdinalEnding(keys) || WordShape.hasNoVowel(keys) || enMatch
    }
    if WordShape.isHyphenated(keys) {
      return inEnglish || isHyphenatedEnglish(keys)
    }
    if WordShape.isMurmur(keys) {
      return true
    }
    let first = WordShape.firstOfName(keys)
    if inEnglish {
      return WordShape.hasInnerCapital(keys)
    }
    guard let first else { return false }
    return knownWordCost(mozhi) == FormChooser.none
      && ((first.utf16.count >= 3 && usualEnglish(first) != nil) || (e?.english != nil))
  }

  private func isHyphenatedEnglish(_ keys: String) -> Bool {
    let parts = Self.asciiLowerCase(keys).split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    var all = true
    for part in parts {
      let ok = part.utf16.count == 1 || usualEnglish(part) != nil || englishEngineStorage.isKnownSpelling(part)
      all = all && ok
    }
    return all || usualEnglish(parts.joined()) != nil
  }

  private static func withoutMozhi(_ readings: [TapReader.Reading]) -> [TapReader.Reading] {
    var others = [TapReader.Reading]()
    others.reserveCapacity(readings.count)
    for r in readings where !r.mozhi || r.asLetters {
      others.append(r)
    }
    return others
  }

  private static func isWordOntoNumber(keys: String, readings: [TapReader.Reading]) -> Bool {
    keys.utf16.count >= 4 && !readings.isEmpty && readings[0].listed
  }

  private func isSaid(
    readings: [TapReader.Reading],
    e: FormChooser.Evidence?,
    lean: FormChooser.Lean
  ) -> Bool {
    if e?.english != nil {
      return true
    }
    if lean.message >= MessageLanguage.clear {
      return false
    }
    return !readings.isEmpty && readings[0].listed && readings[0].cost <= Self.shorthand
  }

  private func leftAsTyped(
    keys: String, mozhi: String, e: FormChooser.Evidence?
  ) -> FormChooser.Choice {
    var others = [String]()
    others.reserveCapacity(3)
    let loan = e?.loan
    let lower = Self.toPureAsciiLower(keys)
    FormChooser.addOther(&others, loan, chosen: keys)
    if let lower, !WordShape.isMurmur(keys),
      (WordShape.hasNoVowel(keys) || abbreviations[lower] != nil)
    {
      FormChooser.addOther(&others, LetterNames.spell(keys), chosen: keys)
    }
    FormChooser.addOther(&others, mozhi, chosen: keys)
    return FormChooser.Choice(
      form: FormChooser.latin, text: keys, others: others, mozhi: mozhi, latin: keys, loan: loan
    )
  }

  private func weigh(
    keys: String,
    mozhi: String,
    e: FormChooser.Evidence?,
    readings: [TapReader.Reading],
    lean: FormChooser.Lean,
    tapX: [Float]?,
    tapY: [Float]?,
    tapCount: Int
  ) -> FormChooser.Choice {
    let n = keys.utf16.count
    var english = e?.english
    let borrowed = (e != nil && (e!.loanCurated || e!.loanSure)) ? e!.loan : nil

    // The word in Malayalam letters.
    var first: TapReader.Reading? = nil
    var second: TapReader.Reading? = nil
    var malayalam = Self.never
    var leading = Self.never
    for r in readings {
      let isBorrowed = r.text == borrowed
      if english != nil && !isBorrowed && !r.mozhi && !Self.isUsualSpelling(r, letters: n) {
        continue
      }
      let chance =
        isBorrowed
        ? chanceAsSaid(english!, r.text, lean)
        : TapReader.chanceInMalayalam(r, borrowed: false)
      malayalam = TapReader.eitherChance(malayalam, chance)
      if first == nil || (english != nil && chance > leading) {
        second = first
        first = r
        leading = chance
      } else if second == nil, let f = first, r.cost - f.cost < Self.closeReading {
        second = r
      }
    }

    // The word in Latin letters: in an English message, or in a Malayalam one.
    var slip = false
    var nearMiss: String? = nil
    var latin: Float
    if english != nil, let e {
      latin = chanceOfLatin(keys, e.englishCost, lean)
    } else {
      let together = TapReader.together(readings)
      latin =
        lean.message + malayalam
        + Self.unknownEnglishOdds(malayalam: together, letters: englishEngineStorage.lettersCost(keys))
      var fix = n >= 3 ? nearestEnglish(keys, tapX: tapX, tapY: tapY, tapCount: tapCount) : nil
      if let f = fix, !f.isSafe(letters: n, lean: lean) {
        nearMiss =
          (!readings[0].listed || englishEngineStorage.isQuietWord(keys)) ? f.to.word : nil
        fix = nil
      }
      if let f = fix {
        english = f.to.word
        slip = true
        latin = max(latin, chanceOfLatin(f.to.word, f.to.score + Self.slip16, lean))
      } else if englishEngineStorage.isReady
        && (englishEngineStorage.isKnownSpelling(keys) || englishEngineStorage.isQuietWord(keys))
      {
        english = keys
        latin = max(latin, lean.message + malayalam + Self.rareEnglishOdds(malayalam: together, length: n))
      }
    }

    let loan = e?.loan
    let isLatin = first == nil || latin > malayalam
    let text = !isLatin ? first!.text : (english ?? keys)
    let form =
      isLatin
      ? FormChooser.latin
      : (text == mozhi ? FormChooser.mozhi : (text == loan ? FormChooser.loan : FormChooser.natural))

    var others = [String]()
    others.reserveCapacity(6)
    if isLatin {
      let meant = first ?? readings[0]
      if let e, let eEnglish = e.english {
        let said = naturalSpelling(keys: keys, lower: keys, mozhi: mozhi, e: e, readings: readings)
        let other =
          lean.message < MessageLanguage.clear
          && Self.isUsualSpelling(meant, letters: n)
          && TapReader.chanceInMalayalam(meant, borrowed: false)
            >= chanceAsSaid(eEnglish, said, FormChooser.Lean.none)
        FormChooser.addOther(&others, other ? meant.text : said, chosen: text)
        FormChooser.addOther(&others, mozhi, chosen: text)
        FormChooser.addOther(&others, said, chosen: text)
      } else {
        FormChooser.addOther(&others, meant.text, chosen: text)
        FormChooser.addOther(&others, mozhi, chosen: text)
      }
      FormChooser.addOther(&others, meant.text, chosen: text)
      FormChooser.addOther(&others, loan, chosen: text)
    } else {
      if let sec = second, sec.listed, first!.text != borrowed {
        FormChooser.addOther(&others, sec.text, chosen: text)
      }
      FormChooser.addOther(&others, mozhi, chosen: text)
      if first!.text == borrowed {
        FormChooser.addOther(&others, english, chosen: text)
      }
      FormChooser.addOther(&others, english ?? keys, chosen: text)
      FormChooser.addOther(&others, second?.text, chosen: text)
      FormChooser.addOther(&others, loan, chosen: text)
    }
    if let nearMiss {
      FormChooser.addOther(&others, nearMiss, chosen: text)
    }
    FormChooser.addOther(&others, mozhi, chosen: text)
    if slip {
      FormChooser.addOther(&others, keys, chosen: text)
    }
    if let e {
      for suggestion in e.suggestions {
        FormChooser.addOther(&others, suggestion, chosen: text)
      }
    }
    return FormChooser.Choice(
      form: form,
      text: text,
      others: others,
      mozhi: mozhi,
      latin: english ?? keys,
      loan: loan,
      everyday: isLatin ? nil : Self.otherThanMozhi(readings),
      sure: isLatin && (latin - malayalam > Self.beyondDoubt)
    )
  }

  private static func isUsualSpelling(_ r: TapReader.Reading, letters: Int) -> Bool {
    guard let f = r.found else { return false }
    return f.kind == TapReader.sameLetters && TapReader.isFaithful(r, letters: letters)
  }

  func chanceAsSaid(_ english: String, _ form: String, _ lean: FormChooser.Lean) -> Float {
    let rarity = rarityInMalayalam[english]
    let r = TapReader.Reading(form)
    r.listed16 = rarity ?? tapWords.listedCost(form)
    let asLetters16 = LetterNames.areNames(form) ? tapWords.abbreviationCost(english) : -1
    if asLetters16 >= 0 && (r.listed16 < 0 || asLetters16 < r.listed16) {
      r.listed16 = asLetters16
    }
    r.listed = r.listed16 >= 0
    r.sound16 = r.listed ? 0 : tapWords.soundCost(form)
    let chance = TapReader.chanceInMalayalam(r, borrowed: true)
    if lean.message > MessageLanguage.malayalam / 2.0 {
      return chance
    }
    return (r.listed && r.listed16 <= Self.atHomeMax16) ? (chance + Self.atHome) : (chance - Self.stranger)
  }

  private static func otherThanMozhi(_ readings: [TapReader.Reading]) -> String? {
    guard let best = readings.first else { return nil }
    var mozhi: TapReader.Reading? = nil
    var everyday: TapReader.Reading? = nil
    for r in readings {
      if r.cost - best.cost > Self.inTheRunning {
        break
      }
      if r.mozhi && mozhi == nil {
        mozhi = r
      } else if !r.mozhi && everyday == nil {
        everyday = r
      }
    }
    guard let mozhi, let everyday,
      !TapReader.sameButForLastVowel(mozhi.text, everyday.text)
    else {
      return nil
    }
    return everyday.text
  }

  func chanceOfLatin(_ word: String, _ englishCost16: Int, _ lean: FormChooser.Lean) -> Float {
    let inEnglish = lean.message + MessageLanguage.chanceInEnglish(englishCost16)
    let inMalayalam = MessageLanguage.chanceInserted(word, englishCost16: englishCost16) + lean.likesLatin
    let open = lean.message > MessageLanguage.malayalam / 2.0
    return TapReader.eitherChance(inEnglish, inMalayalam) + (open ? 0.5 : 0.0)
  }

  private func nearestEnglish(
    _ keys: String, tapX: [Float]?, tapY: [Float]?, tapCount: Int
  ) -> EnglishFix? {
    if !englishEngineStorage.isReady || englishEngineStorage.isKnownSpelling(keys) {
      return nil
    }
    let fixes = englishEngineStorage.correctSpelling(
      keys, rawKeys: keys, tapX: tapX, tapY: tapY, tapCount: tapCount, maxResults: 2
    )
    guard let first = fixes.first, Self.asciiLowerCase(first.word) != Self.asciiLowerCase(keys) else {
      return nil
    }
    let lead = fixes.count == 1 ? Self.intMax : (fixes[1].score - first.score)
    return EnglishFix(to: first, lead16: lead)
  }

  static func unknownEnglishOdds(malayalam: Float, letters: Float) -> Float {
    -2.73 + 0.74 * malayalam - 0.43 * letters
  }

  static func rareEnglishOdds(malayalam: Float, length: Int) -> Float {
    -3.3 + 0.45 * malayalam - 0.2 * Float(length)
  }

  private func naturalSpelling(
    keys: String,
    lower: String?,
    mozhi: String,
    e: FormChooser.Evidence?,
    readings: [TapReader.Reading]
  ) -> String {
    guard let lower, lower.utf16.count > 1 else {
      return mozhi
    }
    if lower != keys {
      if Self.utf16Sub(keys, from: 1) != Self.utf16Sub(lower, from: 1)
        && keys != Self.asciiUpperCase(keys)
      {
        return mozhi
      }
      if knownWordCost(mozhi) <= FormChooser.capitalsKnownMax16 {
        return mozhi
      }
    }
    if let e, e.english != nil {
      if let said = pronunciations[lower] {
        return said
      }
      if (e.loanCurated || e.loanSure), let loan = e.loan {
        return loan
      }
      let literal = wordCostByte(mozhi)
      if literal >= 0 && literal <= FormChooser.capitalsKnownMax16 {
        return mozhi
      }
      if let spelling = naturalSpelling(lower) {
        return spelling
      }
    }
    if lower == keys && lower.utf16.count >= 6 && wordCostByte(mozhi) < 0 {
      if let derived = englishEndings.inMalayalam(lower, withRe: true) {
        return derived
      }
    }
    return readings.first?.text ?? mozhi
  }

  // MARK: - Context Analysis & English Tail Suggestions

  /// What kind of word the text before a new word ends with, for `FormChooser.Lean.of`.
  func formAfter(_ before: String?) -> Int {
    guard let before else { return FormChooser.afterOther }
    let units = Array(before.utf16)
    var end = units.count
    while end > 0 {
      let c = units[end - 1]
      if c == 0x0020 || c == 0x00A0 || c == 0x002C || c == 0x003B || c == 0x003A
        || c == 0x0022 || c == 0x0027 || c == 0x0028 || c == 0x0029
      {
        end -= 1
      } else {
        break
      }
    }
    if end == 0 {
      return FormChooser.afterOther
    }
    var start = end
    let last = units[end - 1]
    if (last >= 97 && last <= 122) || (last >= 65 && last <= 90) {
      while start > 0 {
        let c = units[start - 1]
        if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 0x0027 {
          start -= 1
        } else {
          break
        }
      }
      if start > 0 && Self.isJavaLetterOrDigit(units[start - 1]) {
        return FormChooser.afterOther
      }
      let word = Self.utf16String(units, start, end)
      return (end - start >= 2 || word == "I" || word == "a")
        ? FormChooser.afterLatin
        : FormChooser.afterOther
    }
    if last >= 0x0D00 && last <= 0x0D7F {
      while start > 0 {
        let c = units[start - 1]
        if (c >= 0x0D00 && c <= 0x0D7F) || c == 0x200C || c == 0x200D {
          start -= 1
        } else {
          break
        }
      }
      return isLoanForm(Self.utf16String(units, start, end))
        ? FormChooser.afterLoan
        : FormChooser.afterMalayalam
    }
    return FormChooser.afterOther
  }

  /// Gentle cross-sentence Latin lean (in sixteenths of a nat) when `before` ends at a sentence or
  /// line break directly after an English sentence of at least two Latin words.
  func formContextLean(_ before: String?) -> Int {
    guard let before, !before.isEmpty, formAfter(before) == FormChooser.afterOther else {
      return 0
    }
    let units = Array(before.utf16)
    var i = units.count
    var latin = 0
    var ml = 0
    var seen = 0
    var mostRecentLatin = false
    while i > 0 && seen < 6 {
      while i > 0 && !Self.isContextTokenChar(units[i - 1]) {
        i -= 1
      }
      if i <= 0 { break }
      let end = i
      while i > 0 && Self.isContextTokenChar(units[i - 1]) {
        i -= 1
      }
      var hasLat = false
      var hasMl = false
      for k in i..<end {
        let c = units[k]
        if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
          hasLat = true
        } else if c >= 0x0D00 && c <= 0x0D7F {
          hasMl = true
        }
      }
      let tokLen = end - i
      if hasMl && !hasLat {
        ml += 1
        seen += 1
      } else if hasLat && !hasMl {
        let ok = tokLen >= 2 || (tokLen == 1 && (units[i] == 73 || units[i] == 97))
        if ok {
          if seen == 0 {
            mostRecentLatin = true
          }
          latin += 1
          seen += 1
        }
      }
    }
    if mostRecentLatin && latin >= 2 && latin > ml {
      return -56
    }
    return 0
  }

  private static func isContextTokenChar(_ c: UInt16) -> Bool {
    (c >= 97 && c <= 122)
      || (c >= 65 && c <= 90)
      || (c >= 0x0D00 && c <= 0x0D7F)
      || c == 0x0027
      || c == 0x200C
      || c == 0x200D
  }

  static func previousLatinWordForBigram(_ left: String?) -> String? {
    guard let left, !left.isEmpty else { return nil }
    let units = Array(left.utf16)
    var end = units.count
    while end > 0 {
      let c = units[end - 1]
      if c == 0x0020 || c == 0x0009 || c == 0x00A0 || c == 0x002C || c == 0x003B || c == 0x003A {
        end -= 1
      } else {
        break
      }
    }
    if end <= 0 { return nil }
    var start = end
    while start > 0 && end - start < 24 {
      let c = units[start - 1]
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 0x0027 {
        start -= 1
      } else {
        break
      }
    }
    if start == end { return nil }
    if start > 0 && isJavaLetterOrDigit(units[start - 1]) {
      return nil
    }
    let w = utf16String(units, start, end)
    if w == "'" || (end - start == 1 && asciiLowerCase(w) != "i" && asciiLowerCase(w) != "a") {
      return nil
    }
    return w
  }

  func englishNextWordPredictions(_ prevLatin: String, maxResults: Int) -> [SpacePrediction] {
    if typingPriority != .auto && !englishEngineStorage.contains(prevLatin) {
      return []
    }
    let next = englishEngineStorage.predictNext(prevLatin, maxResults: maxResults)
    if next.isEmpty { return [] }
    return next.enumerated().map { idx, w in
      SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: 120 + idx * 4)
    }
  }

  func predictEnglishForTail(
    _ leftBeforeCursor: String?,
    maxResults: Int,
    eagerAutofill: Bool
  ) -> [SpacePrediction] {
    guard let leftBeforeCursor, !leftBeforeCursor.isEmpty, maxResults > 0,
      englishEngineStorage.isReady
    else {
      return []
    }
    let units = Array(leftBeforeCursor.utf16)
    let end = units.count
    var start = end
    while start > 0 && end - start < 24 {
      let c = units[start - 1]
      if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 0x0027 {
        start -= 1
      } else {
        break
      }
    }
    if start == end || (start > 0 && Self.isJavaLetterOrDigit(units[start - 1])) {
      return []
    }
    let tail = Self.utf16String(units, start, end)
    let tailLen = end - start
    let lower = Self.asciiLowerCase(tail)
    var out = [SpacePrediction]()
    out.reserveCapacity(maxResults)
    if tailLen >= 3 && !englishEngineStorage.isKnownSpelling(lower) && !lower.utf16.contains(0x0027) {
      appendLatinSpellSwaps(
        lower: lower, rawWord: tail, deleteLeft: tailLen, deleteRight: 0,
        limit: min(4, maxResults), out: &out
      )
    }
    if eagerAutofill && out.count < maxResults
      && (englishEngineStorage.contains(lower) || lower == "i" || lower == "a")
    {
      let next = englishEngineStorage.predictNext(lower, maxResults: maxResults - out.count)
      for (i, w) in next.enumerated() {
        if out.count >= maxResults { break }
        out.append(SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: 132 + i * 4))
      }
    }
    return out
  }

  /// Returns English spelling-correction chips replacing the whole ASCII Latin word spanning the
  /// cursor (`left` + `after`).
  func suggestEnglishWordAtCursor(
    left: String?, after: String?, maxResults: Int
  ) -> [SpacePrediction] {
    if maxResults <= 0 || !englishEngineStorage.isReady {
      return []
    }
    let lUnits = Array((left ?? "").utf16)
    let rUnits = Array((after ?? "").utf16)
    var start = lUnits.count
    while start > 0 && lUnits.count - start <= 24 && Self.isAsciiAlphaChar(lUnits[start - 1]) {
      start -= 1
    }
    var end = 0
    while end < rUnits.count && end <= 24 && Self.isAsciiAlphaChar(rUnits[end]) {
      end += 1
    }
    let delL = lUnits.count - start
    let delR = end
    let total = delL + delR
    if total < 3 || total > 24 {
      return []
    }
    if (start > 0 && Self.isLatinWordGlue(lUnits[start - 1]))
      || (end < rUnits.count && Self.isLatinWordGlue(rUnits[end]))
    {
      return []
    }
    let word = Self.utf16String(lUnits, start, lUnits.count) + Self.utf16String(rUnits, 0, end)
    let lower = Self.asciiLowerCase(word)
    if englishEngineStorage.isKnownSpelling(lower) {
      return []
    }
    var out = [SpacePrediction]()
    out.reserveCapacity(min(4, maxResults))
    appendLatinSpellSwaps(
      lower: lower, rawWord: word, deleteLeft: delL, deleteRight: delR,
      limit: min(4, maxResults), out: &out
    )
    return out
  }

  private func appendLatinSpellSwaps(
    lower: String,
    rawWord: String,
    deleteLeft: Int,
    deleteRight: Int,
    limit: Int,
    out: inout [SpacePrediction]
  ) {
    let corrs = englishEngineStorage.correctSpelling(
      lower, rawKeys: rawWord, tapX: nil, tapY: nil, tapCount: 0, maxResults: limit
    )
    let rawLower = Self.asciiLowerCase(rawWord)
    for (i, cs) in corrs.enumerated() {
      if out.count >= limit { break }
      let w = cs.word
      if Self.asciiLowerCase(w) != rawLower {
        out.append(
          SpacePrediction(
            text: w,
            deleteLeft: deleteLeft,
            deleteRight: deleteRight,
            attach: true,
            replaceWord: true,
            isAlternate: true,
            display: w,
            score: 108 + i * 4
          )
        )
      }
    }
  }

  private static func isAsciiAlphaChar(_ c: UInt16) -> Bool {
    (c >= 97 && c <= 122) || (c >= 65 && c <= 90)
  }

  private static func isLatinWordGlue(_ c: UInt16) -> Bool {
    isJavaLetterOrDigit(c)
      || c == 0x0027 // '
      || c == 0x005F // _
      || c == 0x0040 // @
      || c == 0x002F // /
      || c == 0x003A // :
  }

  private static func isMixedCaseMozhi(_ keys: String?) -> Bool {
    guard let keys else { return false }
    let units = Array(keys.utf16)
    if units.count < 2 { return false }
    var hasUpper = false
    var hasLower = false
    for i in 1..<units.count {
      let c = units[i]
      if c >= 65 && c <= 90 {
        hasUpper = true
      } else if c >= 97 && c <= 122 {
        hasLower = true
      }
    }
    if hasUpper && hasLower {
      return true
    }
    let first = units[0]
    return hasUpper && first >= 97 && first <= 122
  }

  // MARK: - Form Evidence & Latin Composing Helpers

  func formEvidence(
    keys: String,
    mozhi: String?,
    reader: MozhiReader?,
    unlisted: Bool
  ) -> FormChooser.Evidence? {
    guard let lower = Self.toPureAsciiLower(keys),
      lower.utf16.count <= 32,
      let mozhi, !mozhi.isEmpty
    else {
      return nil
    }
    var en = commonEnglish[lower] ?? curatedEnglish[lower] ?? englishWithoutApostrophe[lower]
    if en == nil {
      let ps = englishEngineStorage.personal()
      let pi = ps.indexOf(lower)
      if pi >= 0 {
        en = Self.englishEntry(ps.displays[pi], prior: ps.prior16[pi])
      }
    }
    let curated = englishByExact[lower]
    var english = en?.english
    var englishCost = en?.prior ?? FormChooser.none
    let lowerLen = lower.utf16.count
    if english == nil && lowerLen == 1 {
      let c0 = Self.utf16CharAt(lower, 0)
      if c0 == 97 { // 'a'
        english = "a"
        englishCost = 16
      } else if c0 == 105 { // 'i'
        english = "I"
        englishCost = 24
      } else if c0 == 117 { // 'u'
        english = "u"
        englishCost = 72
      }
    }
    let keyUnits = Array(keys.utf16)
    var capitals = keyUnits.count >= 2 && lower != keys
    if capitals {
      for u in keyUnits {
        if u < 65 || u > 90 {
          capitals = false
          break
        }
      }
    }
    if english == nil && curated == nil && !unlisted && !capitals {
      return nil
    }
    let e = FormChooser.Evidence()
    e.keys = keys
    e.mozhi = mozhi
    e.english = english
    e.englishCost = englishCost
    if lower == keys {
      e.suggestions = spellingSuggestions(lower)
    }

    let mozhiLen = mozhi.utf16.count
    var cost = english != nil ? staticWordCost(mozhi) : knownWordCost(mozhi)
    if cost == FormChooser.none && mozhiLen >= 3 && english == nil && curated == nil {
      let form = knownFormCost(mozhi)
      if form >= 0 && form <= Self.knownFormMax16 {
        cost = form
      }
    }
    if cost == FormChooser.none && mozhiLen == 1 {
      let vowel = Self.utf16CharAt(mozhi, 0)
      if vowel >= 0x0D05 && vowel <= 0x0D14 {
        cost = (vowel == 0x0D08 || vowel == 0x0D06) ? Self.demonstrative16 : Self.loneVowel16
      }
    }
    e.mozhiKnown = cost != FormChooser.none
    e.mozhiCost =
      e.mozhiKnown ? cost : max(FormChooser.unknownWord16, wordContextCost16(leftContext: "", word: mozhi))

    if english != nil || curated != nil {
      if let curated {
        var firstListed = false
        for i in 0..<curated.count {
          var listed = staticWordCost(curated[i])
          if listed == FormChooser.none {
            listed = knownWordCost(curated[i])
          }
          let c = (listed != FormChooser.none ? listed : Self.loanUnlisted16) + Self.loanCurated16
          if i == 0 || (!firstListed && c < e.loanCost) {
            e.loan = curated[i]
            e.loanCost = c
            e.loanCurated = true
            e.loanSure = true
          }
          firstListed = firstListed || (i == 0 && listed != FormChooser.none)
        }
      }
      if let tr = transliterator, lowerLen >= 2 && lowerLen <= 24 {
        let hyps = tr.transliterate(lower, maxResults: 8)
        if let first = hyps.first {
          let lead = hyps.count > 1 ? hyps[1].cost16 - first.cost16 : Self.loanReadLead16
          var listed = staticWordCost(first.text)
          if listed == FormChooser.none {
            listed = knownWordCost(first.text)
          }
          if listed != FormChooser.none
            && lead >= Self.loanReadLead16
            && TapReader.isFaithful(spelled16: first.cost16, listed16: listed, letters: lowerLen)
            && listed + Self.loanRead16 < e.loanCost
          {
            e.loan = first.text
            e.loanCost = listed + Self.loanRead16
            e.loanCurated = false
            e.loanSure = lead >= Self.loanReadSureLead16
          }
        }
      }
    }

    // The commonest Malayalam word the same letters spell with some of them capital.
    if let reader, lower == keys, keyUnits.count >= 2, keyUnits.count <= Self.shiftlessMaxKeys {
      var pos = [Int](repeating: 0, count: Self.shiftlessMaxLetters)
      var np = 0
      for i in 0..<keyUnits.count {
        if np >= pos.count { break }
        if Self.shiftVowels.contains(keyUnits[i]) {
          pos[np] = i
          np += 1
        }
      }
      for i in 0..<keyUnits.count {
        if np >= pos.count { break }
        if Self.shiftConsonants.contains(keyUnits[i]) {
          pos[np] = i
          np += 1
        }
      }
      let maskLim = 1 << np
      if maskLim > 1 {
        var buf = keyUnits
        for mask in 1..<maskLim {
          for i in 0..<keyUnits.count { buf[i] = keyUnits[i] }
          for b in 0..<np where (mask & (1 << b)) != 0 {
            buf[pos[b]] -= 32
          }
          let word = reader.read(Self.utf16String(buf))
          if word.isEmpty || word == mozhi {
            continue
          }
          var c = english != nil ? staticWordCost(word) : knownWordCost(word)
          if c == FormChooser.none {
            continue
          }
          c += FormChooser.shiftless16 * (mask.nonzeroBitCount - 1)
          if c < e.shiftlessCost {
            e.shiftless = word
            e.shiftlessCost = c
          }
        }
      }
    }
    return e
  }

  /// Static corpus cost of `word`, ignoring `GlidePersonal` counts.
  func staticWordCost(_ word: String) -> Int {
    let w = findWord(word)
    return w >= 0 ? Int(wCost[w]) : FormChooser.none
  }

  /// Cost of `word` when the word list or the owner's own words have it, else `FormChooser.none`.
  func knownWordCost(_ word: String) -> Int {
    let w = findWord(word)
    var cost = w >= 0 ? Int(wCost[w]) : FormChooser.none
    let p = personalIndex(word)
    if p >= 0 {
      cost = min(cost, personal.cost[p])
    }
    return cost
  }

  private static func isPrecededByAsciiDigit(_ left: String?, trailMlLen: Int) -> Bool {
    guard let left, trailMlLen > 0 else { return false }
    let len = left.utf16.count
    if len <= trailMlLen { return false }
    let c = utf16CharAt(left, len - trailMlLen - 1)
    return (c >= 48 && c <= 57) || (c >= 0x0D66 && c <= 0x0D6F)
  }

  private static func isPrecededByAsciiLetter(_ left: String?, trailMlLen: Int) -> Bool {
    guard let left, trailMlLen > 0 else { return false }
    let len = left.utf16.count
    if len <= trailMlLen { return false }
    let c = utf16CharAt(left, len - trailMlLen - 1)
    return (c >= 97 && c <= 122) || (c >= 65 && c <= 90)
  }

  /// True when a non-strict Latin-first composing word should flip live to Malayalam.
  func shouldAutoFlipLatinToMalayalam(rawKeys: String?, mozhiOut: String?) -> Bool {
    guard let rawKeys, let mozhiOut, rawKeys.utf16.count >= 3 else {
      return false
    }
    guard let lower = Self.toPureAsciiLower(rawKeys), rawKeys != Self.asciiUpperCase(rawKeys) else {
      return false
    }
    if englishEngineStorage.hasPrefix(lower) || englishWithoutApostrophe[lower] != nil {
      return false
    }
    let probe =
      Self.utf16EndsWith(mozhiOut, "\u{0D4D}")
      ? Self.utf16Sub(mozhiOut, 0, mozhiOut.utf16.count - 1)
      : mozhiOut
    return !probe.isEmpty && prefixMass(probe, "") >= 5.0e-5
  }

  /// Suggest-bar completions and typo fixes when extending a committed ASCII Latin fragment in place.
  func suggestForLatinEdit(
    wholeWord: String?,
    typedRaw: String?,
    typedMl: String?,
    maxResults: Int
  ) -> [SpacePrediction] {
    guard maxResults > 0, let wholeWord, !wholeWord.isEmpty else { return [] }
    var out = [SpacePrediction]()
    out.reserveCapacity(min(maxResults, 12))
    let lower = Self.asciiLowerCase(wholeWord)
    let wholeLen = wholeWord.utf16.count
    if englishEngineStorage.isReady && wholeLen >= 2 {
      if wholeLen >= 3 && !englishEngineStorage.isKnownSpelling(lower) {
        let corrs = englishEngineStorage.correctSpelling(
          lower, rawKeys: wholeWord, tapX: nil, tapY: nil, tapCount: 0, maxResults: 3
        )
        for (i, cs) in corrs.enumerated() {
          if out.count >= maxResults { break }
          let w = cs.word
          if Self.asciiLowerCase(w) != lower && Self.indexOfPredictionText(out, w) < 0 {
            out.append(
              SpacePrediction(
                text: w, deleteLeft: wholeLen, attach: true, replaceWord: true,
                display: w, score: 112 + i * 4
              )
            )
          }
        }
      }
      let comps = englishEngineStorage.completePrefix(lower, rawKeys: wholeWord, maxResults: 6)
      for (i, cp) in comps.enumerated() {
        if out.count >= maxResults { break }
        if Self.asciiLowerCase(cp.word) != lower && Self.indexOfPredictionText(out, cp.word) < 0 {
          out.append(
            SpacePrediction(
              text: cp.word, deleteLeft: wholeLen, attach: true, replaceWord: true,
              display: cp.word, score: 124 + min(40, cp.prior16 / 4) + i * 2
            )
          )
        }
      }
    }
    if let typedMl, !typedMl.isEmpty,
      let typedRaw, !typedRaw.isEmpty,
      typedMl != typedRaw,
      out.count < maxResults
    {
      out.append(
        SpacePrediction(
          text: typedMl, deleteLeft: typedRaw.utf16.count, attach: true, replaceWord: true,
          display: "+" + typedMl, score: 196
        )
      )
    }
    out.sort { $0.score < $1.score }
    return out
  }

  /// Adapts `suggestForTap` output (computed against `curMl`) so every chip replaces the raw ASCII
  /// Latin composing text `raw` currently shown in the editor.
  func remapForLatinComposing(
    _ preds: [SpacePrediction]?,
    raw: String?,
    curMl: String?,
    tapX: [Float]? = nil,
    tapY: [Float]? = nil,
    tapCount: Int = 0,
    maxResults: Int
  ) -> [SpacePrediction] {
    guard let raw, !raw.isEmpty else { return preds ?? [] }
    let rawLen = raw.utf16.count
    let mlLen = curMl?.utf16.count ?? 0
    let cap = max(maxResults, 12)
    var out = [SpacePrediction]()
    out.reserveCapacity(cap + 8)
    let lower = Self.toPureAsciiLower(raw)
    var hasSpellCorr = false
    if let lower, lower.utf16.count >= 2, englishEngineStorage.isReady {
      let comps = englishEngineStorage.completePrefix(lower, rawKeys: raw, maxResults: 6)
      for (i, cp) in comps.enumerated() {
        if cp.word != raw && Self.indexOfPredictionText(out, cp.word) < 0 {
          out.append(
            SpacePrediction(
              text: cp.word, deleteLeft: rawLen, attach: true, replaceWord: true,
              display: cp.word, score: 104 + min(48, cp.prior16 / 4) + i * 2
            )
          )
        }
      }
      if lower.utf16.count >= 3
        && !englishEngineStorage.isKnownSpelling(lower)
        && englishWithoutApostrophe[lower] == nil
      {
        let corrs = englishEngineStorage.correctSpelling(
          lower, rawKeys: raw, tapX: tapX, tapY: tapY, tapCount: tapCount, maxResults: 3
        )
        for (i, cs) in corrs.enumerated() {
          let w = cs.word
          if Self.asciiLowerCase(w) != lower && Self.indexOfPredictionText(out, w) < 0 {
            out.append(
              SpacePrediction(
                text: w, deleteLeft: rawLen, attach: true, replaceWord: true,
                display: w, score: 130 + i * 4
              )
            )
            hasSpellCorr = true
          }
        }
      }
    }
    if let preds {
      for p in preds {
        if p.isPrefixGroup || p.deleteRight != 0 {
          continue
        }
        if p.replaceWord && p.deleteLeft == mlLen {
          if Self.indexOfPredictionText(out, p.text) < 0 {
            let sc = FormChooser.isLatin(p.text) ? p.score : max(p.score, 120)
            out.append(
              SpacePrediction(
                text: p.text,
                deleteLeft: rawLen,
                deleteRight: 0,
                attach: p.attach,
                replaceWord: true,
                isAlternate: p.isAlternate,
                insertWithoutSpace: p.insertWithoutSpace,
                display: p.display,
                score: sc
              )
            )
          }
        } else if !p.replaceWord
          && p.attach
          && p.deleteLeft >= 0
          && p.deleteLeft <= mlLen
          && !p.text.isEmpty,
          let curMl,
          !FormChooser.isLatin(p.text)
        {
          let combined = Self.utf16Sub(curMl, 0, mlLen - p.deleteLeft) + p.text
          if Self.indexOfPredictionText(out, combined) < 0 {
            out.append(
              SpacePrediction(
                text: combined, deleteLeft: rawLen, attach: true, replaceWord: true,
                display: combined, score: max(p.score, 148)
              )
            )
          }
        } else if !p.replaceWord
          && !p.attach
          && !p.isAlternate
          && !p.isEmoji
          && !p.text.isEmpty
        {
          if Self.indexOfPredictionText(out, p.text) < 0 {
            out.append(p.withScore(max(p.score, 224)))
          }
        }
      }
    }
    if let lower,
      englishEngineStorage.isReady,
      (englishEngineStorage.contains(lower) || lower == "i" || lower == "a")
    {
      let enNext = englishEngineStorage.predictNext(lower, maxResults: 14)
      for (i, w) in enNext.enumerated() {
        if Self.indexOfPredictionText(out, w) < 0 {
          out.append(SpacePrediction(text: w, deleteLeft: 0, attach: false, display: w, score: 212 + i * 2))
        }
      }
    }
    if let curMl, !curMl.isEmpty, curMl != raw, Self.indexOfPredictionText(out, curMl) < 0 {
      let deferMl =
        hasSpellCorr
        && lower != nil
        && lower!.utf16.count >= 3
        && knownWordCost(curMl) == FormChooser.none
        && prefixMass(curMl, "") == 0.0
      out.append(
        SpacePrediction(
          text: curMl, deleteLeft: rawLen, attach: true, replaceWord: true,
          display: curMl, score: deferMl ? 138 : 116
        )
      )
    }
    out.sort { $0.score < $1.score }
    return out.count > cap ? Array(out.prefix(cap)) : out
  }

  private static func shouldOfferVerbatimLatin(
    _ raw: String?, rawLower: String?, afterDigit: Bool
  ) -> Bool {
    guard raw != nil, let rawLower else { return false }
    let n = rawLower.utf16.count
    return n > 0 && n <= 32
  }

  private static func hasLatinWithin(_ list: [SpacePrediction], limit: Int) -> Bool {
    let n = min(limit, list.count)
    for i in 0..<n {
      if FormChooser.isLatin(list[i].text) {
        return true
      }
    }
    return false
  }

  /// Ensures at least one Latin candidate sits in slots `0...targetIdx` of the Suggest bar.
  static func promoteLatinIntoBarHead(
    _ list: [SpacePrediction], targetIdx: Int
  ) -> [SpacePrediction] {
    if targetIdx < 0 || list.count <= targetIdx + 1 {
      return list
    }
    if hasLatinWithin(list, limit: targetIdx + 1) {
      return list
    }
    var found = -1
    for i in (targetIdx + 1)..<list.count {
      if FormChooser.isLatin(list[i].text) {
        found = i
        break
      }
    }
    if found < 0 {
      return list
    }
    var out = list
    let item = out.remove(at: found)
    let score = targetIdx > 0 ? out[targetIdx - 1].score + 1 : item.score
    out.insert(item.withScore(score), at: targetIdx)
    return out
  }

  /// Verbatim Latin chip usable while the VMG4 model finishes loading on cold start.
  static func fallbackVerbatimLatin(
    leftBeforeCursor: String?, rawMozhiKeys: String?
  ) -> [SpacePrediction] {
    let rawLower = toPureAsciiLower(rawMozhiKeys)
    let deleteLeft = rawLower != nil ? trailingMalayalamLen(leftBeforeCursor) : 0
    let afterDigit = isPrecededByAsciiDigit(leftBeforeCursor, trailMlLen: deleteLeft)
    guard let rawMozhiKeys,
      shouldOfferVerbatimLatin(rawMozhiKeys, rawLower: rawLower, afterDigit: afterDigit),
      deleteLeft > 0
    else {
      return []
    }
    return [makeVerbatimLatin(rawMozhiKeys, deleteLeft: deleteLeft, score: 188, afterDigit: afterDigit)]
  }

  private static func makeVerbatimLatin(
    _ raw: String, deleteLeft: Int, score: Int, afterDigit: Bool
  ) -> SpacePrediction {
    let display = afterDigit ? ("+" + raw) : raw
    return SpacePrediction(
      text: raw, deleteLeft: deleteLeft, attach: true, replaceWord: true,
      display: display, score: score
    )
  }

  private static func ensureVerbatimLatin(
    _ list: inout [SpacePrediction],
    raw: String,
    deleteLeft: Int,
    maxResults: Int,
    afterDigit: Bool
  ) {
    if maxResults <= 0 || deleteLeft <= 0 {
      return
    }
    var inWord = 0
    while inWord < list.count && (list[inWord].replaceWord || list[inWord].attach) {
      inWord += 1
    }
    let targetSlot = min(inWord, 2)
    let existing = indexOfPredictionText(list, raw)
    if existing >= 0 {
      if afterDigit {
        let cur = list.remove(at: existing)
        let topScore = list.isEmpty ? cur.score : min(cur.score, max(120, list[0].score - 1))
        list.insert(makeVerbatimLatin(raw, deleteLeft: deleteLeft, score: topScore, afterDigit: true), at: 0)
      } else if existing > targetSlot && !hasLatinWithin(list, limit: targetSlot + 1) {
        let cur = list.remove(at: existing)
        let score = targetSlot > 0 ? list[targetSlot - 1].score + 1 : cur.score
        list.insert(cur.withScore(score), at: targetSlot)
      }
      return
    }
    var insertAt = afterDigit ? 0 : targetSlot
    if insertAt >= maxResults {
      insertAt = maxResults - 1
    }
    let score =
      insertAt > 0
      ? list[insertAt - 1].score + 1
      : (list.isEmpty ? 188 : max(120, list[0].score - 1))
    list.insert(makeVerbatimLatin(raw, deleteLeft: deleteLeft, score: score, afterDigit: afterDigit), at: insertAt)
    while list.count > maxResults {
      list.removeLast()
    }
  }

  private func pickBestCuratedMalayalam(_ mls: [String], wholeWords: [SpacePrediction]) -> String {
    for ml in mls {
      if Self.indexOfPredictionText(wholeWords, ml) >= 0 {
        return ml
      }
    }
    var best = mls[0]
    var bestCost = Self.intMax
    for ml in mls {
      let w = findWord(ml)
      if w >= 0 {
        let c = Int(wCost[w])
        if c < bestCost {
          bestCost = c
          best = ml
        }
      }
    }
    return best
  }

  private static func indexOfPredictionText(_ list: [SpacePrediction], _ text: String) -> Int {
    for i in 0..<list.count {
      if list[i].text == text {
        return i
      }
    }
    return -1
  }

  // MARK: - Bucket & Typo Scanners (Zero-Copy mmap tKeys/wPool)

  private func scanTapExactBucket(
    _ keys: [UInt8],
    qLen: Int,
    extraPen: Int,
    byText: inout [String: TapCand]
  ) {
    let k0 = Int(keys[0])
    let kLast = Int(keys[qLen - 1])
    let bStart = bucketStart[k0 * 26 + kLast]
    let bEnd = bucketStart[k0 * 26 + kLast + 1]
    if bStart >= bEnd { return }
    for t in bStart..<bEnd {
      let off = templateOff(t)
      let len = templateLen(t)
      if len != qLen {
        continue
      }
      var match = true
      if qLen > 2 {
        for j in 1..<(qLen - 1) {
          if templateKey(off + j) != keys[j] {
            match = false
            break
          }
        }
      }
      if !match {
        continue
      }
      let fit = Int(tPen[t]) + extraPen
      let w = Int(tWord[t])
      let prior = Int(wCost[w])
      if fit + prior > Self.tapReplaceMaxCost16 + 32 {
        continue
      }
      Self.putBetterTapCand(&byText, text: wordString(w), fit: fit, prior: prior, kind: 0)
    }
  }

  private static func buildManglishVowelCanon(_ raw: String, out: inout [UInt8]) -> Int {
    EnglishPhoneticIndex.buildManglishVowelCanon(raw, out: &out, maxKeyLen: maxKeyLen)
  }

  private static func buildManglishVocalicRCanon(
    _ input: [UInt8], inLen: Int, out: inout [UInt8], dropU: Bool
  ) -> Int {
    EnglishPhoneticIndex.buildManglishVocalicRCanon(
      input, inLen: inLen, out: &out, dropU: dropU, maxKeyLen: maxKeyLen
    )
  }

  private static func buildManglishVoiceCanon(
    _ input: [UInt8], inLen: Int, out: inout [UInt8]
  ) -> Int {
    EnglishPhoneticIndex.buildManglishVoiceCanon(input, inLen: inLen, out: &out, maxKeyLen: maxKeyLen)
  }

  private func scanTapEnglishPhonetic(
    _ raw: String,
    qKeys: [UInt8],
    qLen: Int,
    byText: inout [String: TapCand]
  ) {
    EnglishPhoneticIndex.scanTapEnglishPhonetic(
      raw, qKeys: qKeys, qLen: qLen, maxKeyLen: Self.maxKeyLen
    ) { keys, len, extraPen in
      self.scanTapExactBucket(keys, qLen: len, extraPen: extraPen, byText: &byText)
    }
  }

  private static func sameKeySeq(_ a: [UInt8], _ aLen: Int, _ b: [UInt8], _ bLen: Int) -> Bool {
    EnglishPhoneticIndex.sameKeySeq(a, aLen, b, bLen)
  }

  private static func addMergedTapPredictions(
    _ merged: inout [SpacePrediction],
    seenFull: inout Set<String>,
    src: [SpacePrediction],
    word: String,
    maxResults: Int,
    preferSuffixes: [SpacePrediction]?
  ) {
    let wordLen = word.utf16.count
    for p in src {
      if merged.count >= maxResults { break }
      if let preferSuffixes,
        p.replaceWord,
        utf16StartsWith(p.text, word),
        !(p.reading && p.text.utf16.count <= wordLen + 1)
      {
        if let matchingSuffix = findSuffixForFull(preferSuffixes, word: word, targetFull: p.text) {
          addOneMergedTap(&merged, seenFull: &seenFull, pred: matchingSuffix, word: word)
          continue
        }
      }
      addOneMergedTap(&merged, seenFull: &seenFull, pred: p, word: word)
    }
  }

  private static func findSuffixForFull(
    _ suffixes: [SpacePrediction], word: String, targetFull: String
  ) -> SpacePrediction? {
    let n = word.utf16.count
    for s in suffixes {
      let full = utf16Sub(word, 0, max(0, n - s.deleteLeft)) + s.text
      if targetFull == full {
        return s
      }
    }
    return nil
  }

  private static func addOneMergedTap(
    _ merged: inout [SpacePrediction],
    seenFull: inout Set<String>,
    pred: SpacePrediction,
    word: String
  ) {
    let n = word.utf16.count
    let full = utf16Sub(word, 0, max(0, n - pred.deleteLeft)) + pred.text
    if seenFull.insert(full).inserted {
      merged.append(pred)
    }
  }

  private static func putBetterTapCand(
    _ map: inout [String: TapCand],
    text: String,
    fit: Int,
    prior: Int,
    kind: Int
  ) {
    let cost = fit + prior
    if let prev = map[text] {
      if cost < prev.cost || (cost == prev.cost && kind < prev.kind) {
        map[text] = TapCand(text: text, fit: fit, prior: prior, kind: kind)
      }
    } else {
      map[text] = TapCand(text: text, fit: fit, prior: prior, kind: kind)
    }
  }

  private static func byTapCost(_ a: TapCand, _ b: TapCand) -> Bool {
    if a.cost != b.cost {
      return a.cost < b.cost
    }
    if a.kind != b.kind {
      return a.kind < b.kind
    }
    if a.prior != b.prior {
      return a.prior < b.prior
    }
    return utf16Compare(a.text, b.text) < 0
  }

  private func scanTapTypoBuckets(
    qKeys: [UInt8],
    qX: [Float]?,
    qY: [Float]?,
    qHasCoord: [Bool]?,
    qLen: Int,
    extraPen: Int,
    byText: inout [String: TapCand]
  ) {
    let k0 = Int(qKeys[0])
    let kLast = Int(qKeys[qLen - 1])
    let hasLastCoord = qHasCoord != nil && qHasCoord![qLen - 1]
    let hasFirstCoord = qHasCoord != nil && qHasCoord![0]
    var endKeys = [Int](repeating: 0, count: 5)
    var endTransposeOnly = [Bool](repeating: false, count: 5)
    let endN = collectTapEndKeys(
      kLast: kLast,
      kPrev: Int(qKeys[qLen - 2]),
      lastX: hasLastCoord ? qX![qLen - 1] : 0.0,
      lastY: hasLastCoord ? qY![qLen - 1] : 0.0,
      hasCoord: hasLastCoord,
      outKeys: &endKeys,
      outTransposeOnly: &endTransposeOnly
    )
    for ei in 0..<endN {
      let ek = endKeys[ei]
      scanOneTypoBucket(
        sk: k0, ek: ek, qKeys: qKeys, qX: qX, qY: qY, qHasCoord: qHasCoord,
        qLen: qLen, extraPen: extraPen, transOnly: endTransposeOnly[ei],
        checkStart: false, allowLenDelta: ek == kLast, byText: &byText
      )
    }
    var startKeys = [Int](repeating: 0, count: 5)
    var startTransposeOnly = [Bool](repeating: false, count: 5)
    let startN = collectTapEndKeys(
      kLast: k0,
      kPrev: Int(qKeys[1]),
      lastX: hasFirstCoord ? qX![0] : 0.0,
      lastY: hasFirstCoord ? qY![0] : 0.0,
      hasCoord: hasFirstCoord,
      outKeys: &startKeys,
      outTransposeOnly: &startTransposeOnly
    )
    if startN > 1 {
      for si in 1..<startN {
        scanOneTypoBucket(
          sk: startKeys[si], ek: kLast, qKeys: qKeys, qX: qX, qY: qY, qHasCoord: qHasCoord,
          qLen: qLen, extraPen: extraPen, transOnly: startTransposeOnly[si],
          checkStart: true, allowLenDelta: false, byText: &byText
        )
      }
    }
  }

  private func scanOneTypoBucket(
    sk: Int,
    ek: Int,
    qKeys: [UInt8],
    qX: [Float]?,
    qY: [Float]?,
    qHasCoord: [Bool]?,
    qLen: Int,
    extraPen: Int,
    transOnly: Bool,
    checkStart: Bool,
    allowLenDelta: Bool,
    byText: inout [String: TapCand]
  ) {
    let s0 = bucketStart[sk * 26 + ek]
    let s1 = bucketStart[sk * 26 + ek + 1]
    if s0 >= s1 { return }
    for t in s0..<s1 {
      let off = templateOff(t)
      let len = templateLen(t)
      if len == qLen {
        let pen = matchTapTypoSameLen(
          qKeys: qKeys, qX: qX, qY: qY, qHasCoord: qHasCoord,
          qLen: qLen, off: off, transposeOnly: transOnly, checkStart: checkStart
        )
        if pen < 0 { continue }
        let fit = Int(tPen[t]) + pen + extraPen
        let w = Int(tWord[t])
        let prior = Int(wCost[w])
        if fit + prior > Self.tapTypoMaxCost16 + 24 { continue }
        Self.putBetterTapCand(&byText, text: wordString(w), fit: fit, prior: prior, kind: 1)
      } else if allowLenDelta && !transOnly && qLen >= 5 && len == qLen + 1 {
        let w = Int(tWord[t])
        let prior = Int(wCost[w])
        if prior > 212 { continue }
        if isOneOmission(qKeys: qKeys, qLen: qLen, off: off, tLen: len) {
          let fit = Int(tPen[t]) + 44 + extraPen
          if fit + prior <= Self.tapTypoMaxCost16 + 16 {
            Self.putBetterTapCand(&byText, text: wordString(w), fit: fit, prior: prior, kind: 1)
          }
        }
      } else if allowLenDelta && !transOnly && qLen >= 5 && len == qLen - 1 {
        let w = Int(tWord[t])
        let prior = Int(wCost[w])
        if prior > 212 { continue }
        if isOneAdjacentExtra(qKeys: qKeys, qLen: qLen, off: off, tLen: len) {
          let fit = Int(tPen[t]) + 48 + extraPen
          if fit + prior <= Self.tapTypoMaxCost16 + 16 {
            Self.putBetterTapCand(&byText, text: wordString(w), fit: fit, prior: prior, kind: 1)
          }
        }
      }
    }
  }

  private func collectTapEndKeys(
    kLast: Int,
    kPrev: Int,
    lastX: Float,
    lastY: Float,
    hasCoord: Bool,
    outKeys: inout [Int],
    outTransposeOnly: inout [Bool]
  ) -> Int {
    outKeys[0] = kLast
    outTransposeOnly[0] = false
    var n = 1
    var bestD: [Float] = [99.0, 99.0, 99.0]
    var bestK = [-1, -1, -1]
    for k in 0..<26 {
      if k == kLast || !keyValid[k] { continue }
      let d = hasCoord ? Self.dist(lastX - keyX[k], lastY - keyY[k]) : keyPairDist[kLast][k]
      if d > 1.25 || keyPairDist[kLast][k] > 1.55 { continue }
      for slot in 0..<3 {
        if d < bestD[slot] {
          var s = 2
          while s > slot {
            bestD[s] = bestD[s - 1]
            bestK[s] = bestK[s - 1]
            s -= 1
          }
          bestD[slot] = d
          bestK[slot] = k
          break
        }
      }
    }
    for slot in 0..<3 where bestK[slot] >= 0 {
      outKeys[n] = bestK[slot]
      outTransposeOnly[n] = false
      n += 1
    }
    if kPrev != kLast {
      var already = false
      for i in 0..<n where outKeys[i] == kPrev {
        already = true
        break
      }
      if !already && n < outKeys.count {
        outKeys[n] = kPrev
        outTransposeOnly[n] = true
        n += 1
      }
    }
    return n
  }

  private func tapSubstitutionPen(
    tapped: Int, target: Int, x: Float, y: Float, hasCoord: Bool
  ) -> Int {
    if keyPairDist[tapped][target] > 1.55 {
      return -1
    }
    if hasCoord {
      let dTarget = Self.dist(x - keyX[target], y - keyY[target])
      if dTarget > 1.35 {
        return -1
      }
      let dTapped = Self.dist(x - keyX[tapped], y - keyY[tapped])
      return 18 + Self.javaRound(36.0 * max(0.0, dTarget * dTarget - dTapped * dTapped))
    }
    let d = keyPairDist[tapped][target]
    if d > 1.25 {
      return -1
    }
    return 16 + Self.javaRound(22.0 * d * d)
  }

  private func matchTapTypoSameLen(
    qKeys: [UInt8],
    qX: [Float]?,
    qY: [Float]?,
    qHasCoord: [Bool]?,
    qLen: Int,
    off: Int,
    transposeOnly: Bool,
    checkStart: Bool
  ) -> Int {
    var m1 = -1
    var m2 = -1
    let startJ = checkStart ? 0 : 1
    for j in startJ..<qLen {
      if templateKey(off + j) != qKeys[j] {
        if m1 < 0 {
          m1 = j
        } else if m2 < 0 {
          m2 = j
        } else {
          return -1
        }
      }
    }
    if m1 < 0 {
      return -1 // exact match already scored in Pass 1
    }
    if m2 < 0 {
      if transposeOnly { return -1 }
      let hc = qHasCoord != nil && qHasCoord![m1]
      return tapSubstitutionPen(
        tapped: Int(qKeys[m1]),
        target: Int(templateKey(off + m1)),
        x: hc ? qX![m1] : 0.0,
        y: hc ? qY![m1] : 0.0,
        hasCoord: hc
      )
    }
    if m2 == m1 + 1 && templateKey(off + m1) == qKeys[m2] && templateKey(off + m2) == qKeys[m1] {
      return m1 == 0 ? 44 : 34
    }
    return -1
  }

  private func isOneOmission(qKeys: [UInt8], qLen: Int, off: Int, tLen: Int) -> Bool {
    var qi = 1
    var ti = 1
    var skipped = false
    while qi < qLen - 1 && ti < tLen - 1 {
      if qKeys[qi] == templateKey(off + ti) {
        qi += 1
        ti += 1
      } else if !skipped {
        skipped = true
        ti += 1
      } else {
        return false
      }
    }
    return true
  }

  private func isOneAdjacentExtra(qKeys: [UInt8], qLen: Int, off: Int, tLen: Int) -> Bool {
    var qi = 1
    var ti = 1
    var skippedIdx = -1
    while qi < qLen - 1 && ti < tLen - 1 {
      if qKeys[qi] == templateKey(off + ti) {
        qi += 1
        ti += 1
      } else if skippedIdx < 0 {
        skippedIdx = qi
        qi += 1
      } else {
        return false
      }
    }
    if skippedIdx < 0 {
      skippedIdx = qLen - 2
    }
    let sk = Int(qKeys[skippedIdx])
    let leftK = Int(qKeys[skippedIdx - 1])
    let rightK = Int(qKeys[skippedIdx + 1])
    return keyPairDist[sk][leftK] <= 1.25 || keyPairDist[sk][rightK] <= 1.25
  }
}
