import Foundation

/// The Suggest bar for the word being tapped: which of its readings stand where.
/// Port of Android `TapBar.java` (v1.65.13) with exact algorithmic parity.
enum TapBar {
  /// As many readings of the tapped letters stand before the longer words that begin with them.
  private static let leadingReadings = 2
  /// ... and the rest after this many of those.
  private static let longerWordsBetween = 2

  /// Puts the readings of the word being tapped on the Suggest bar, so that each is one tap away.
  /// When Space will enter something other than what the letters say in Mozhi, that comes first;
  /// then the two likeliest others, one of them in Latin letters; then two longer words; then the
  /// remaining readings. `school` shows `സ്കൂൾ`, `സ്ചൂൽ`, `school`, `സ്കൂളിൽ`. When the word stays
  /// as typed (`pin`, `പിൻ`), the bar keeps its order and the readings it lacks are added third.
  ///
  /// A chip that already says a reading is that reading's chip and keeps what it replaces; the
  /// chip for the letters as typed (`india`) becomes the word as it will be written (`India`).
  ///
  /// - Parameters:
  ///   - preds: Current Suggest bar predictions.
  ///   - choice: Form chooser decision for the tapped letters.
  ///   - mozhiLen: UTF-16 length of the Mozhi reading now in the text, which every such chip
  ///     replaces.
  ///   - explicitPriority: Also pin a literal reading when the user explicitly chose a priority.
  static func withReadings(
    _ preds: [SpacePrediction],
    choice: FormChooser.Choice,
    mozhiLen: Int,
    explicitPriority: Bool
  ) -> [SpacePrediction] {
    if choice.form == FormChooser.mozhi && !explicitPriority {
      return withMissingReadings(preds, mozhi: choice.mozhi, readings: choice.others, mozhiLen: mozhiLen)
    }
    var lead: [String] = []
    lead.reserveCapacity(leadingReadings + 1)
    var later: [String] = []
    later.reserveCapacity(choice.others.count)
    lead.append(choice.text)
    let leadSize = 1 + leadingReadings
    for other in choice.others {
      if lead.count < leadSize {
        lead.append(other)
      } else {
        later.append(other)
      }
    }
    if !choice.mozhi.isEmpty && choice.mozhi != choice.text && !lead.contains(choice.mozhi) {
      later.removeAll { $0 == choice.mozhi }
      if lead.count >= leadSize {
        later.insert(lead.removeLast(), at: 0)
      }
      lead.append(choice.mozhi)
    }
    var had = [SpacePrediction?](repeating: nil, count: lead.count + later.count)
    var rest: [SpacePrediction] = []
    rest.reserveCapacity(preds.count)
    var best = 150
    for p in preds {
      best = min(best, p.score)
      let at =
        (p.replaceWord && !p.isAlternate && !p.isPrefixGroup)
        ? indexOfReading(lead: lead, later: later, text: p.text)
        : -1
      if at >= 0 && had[at] == nil {
        had[at] = p
      } else {
        rest.append(p)
      }
    }
    // Scored as the likeliest, in order, so that the bar keeps them first however it groups the
    // chips after them.
    var out: [SpacePrediction] = []
    out.reserveCapacity(preds.count + had.count)
    for j in 0..<lead.count {
      out.append(
        readingChip(lead[j], had: had[j], mozhiLen: mozhiLen, score: max(0, best - lead.count + j))
      )
    }
    let longer = min(longerWordsBetween, rest.count)
    if longer > 0 {
      out.append(contentsOf: rest[0..<longer])
    }
    let score = out[out.count - 1].score
    for j in 0..<later.count {
      out.append(readingChip(later[j], had: had[lead.count + j], mozhiLen: mozhiLen, score: score))
    }
    if longer < rest.count {
      out.append(contentsOf: rest[longer..<rest.count])
    }
    return out
  }

  private static func withMissingReadings(
    _ preds: [SpacePrediction], mozhi: String, readings: [String], mozhiLen: Int
  ) -> [SpacePrediction] {
    var out: [SpacePrediction] = []
    out.reserveCapacity(preds.count + readings.count + 1)
    let hasMozhi = !mozhi.isEmpty
    var hadMozhi: SpacePrediction? = nil
    var best = 150
    for p in preds {
      best = min(best, p.score)
      if hasMozhi && hadMozhi == nil && p.replaceWord && !p.isAlternate && !p.isPrefixGroup
        && p.text == mozhi
      {
        hadMozhi = p
      } else {
        out.append(p)
      }
    }
    var start = 0
    if hasMozhi {
      out.insert(readingChip(mozhi, had: hadMozhi, mozhiLen: mozhiLen, score: max(0, best - 1)), at: 0)
      start = 1
    }
    var inWord = 0
    while start + inWord < out.count && inWord < longerWordsBetween {
      let p = out[start + inWord]
      if (!p.replaceWord && !p.attach) || FormChooser.isLatin(p.text) {
        break
      }
      inWord += 1
    }
    var at = start + inWord
    let score = at > 0 ? out[at - 1].score : 150
    for reading in readings {
      var has = false
      for p in out {
        if p.replaceWord && !p.isAlternate && !p.isPrefixGroup
          && indexOfReading(lead: [reading], later: [], text: p.text) == 0
        {
          has = true
          break
        }
      }
      if !has {
        out.insert(readingChip(reading, had: nil, mozhiLen: mozhiLen, score: score), at: at)
        at += 1
      }
    }
    return out
  }

  private static func indexOfReading(lead: [String], later: [String], text: String) -> Int {
    let total = lead.count + later.count
    for j in 0..<total {
      let reading = j < lead.count ? lead[j] : later[j - lead.count]
      if text == reading || (FormChooser.isLatin(reading) && asciiEqualsIgnoreCase(text, reading)) {
        return j
      }
    }
    return -1
  }

  private static func readingChip(
    _ reading: String, had: SpacePrediction?, mozhiLen: Int, score: Int
  ) -> SpacePrediction {
    return SpacePrediction(
      text: reading,
      deleteLeft: had?.deleteLeft ?? mozhiLen,
      attach: true,
      replaceWord: true,
      display: reading,
      score: score
    )
  }

  /// Which reading of the letters `keys` the chip `text` is, picked while the word was being
  /// tapped: one of `FormChooser`'s forms, or `-1` when it is no reading of these letters but a
  /// longer word, a correction, or another suggestion. Only a reading is remembered.
  ///
  /// - Parameters:
  ///   - keys: Raw letters tapped.
  ///   - mozhi: What the letters say in Mozhi.
  ///   - choice: The readings the keyboard knows, or `nil` when the letters are no English word.
  ///   - text: Text of the tapped chip.
  static func formPicked(
    keys: String, mozhi: String, choice: FormChooser.Choice?, text: String?
  ) -> Int {
    guard let text, !text.isEmpty else {
      return -1
    }
    if text == mozhi {
      return FormChooser.mozhi
    }
    if let choice, !FormChooser.isLatin(text),
      (text == choice.text || choice.others.contains(text))
    {
      return choice.formOf(text)
    }
    if FormChooser.isLatin(text)
      && (asciiEqualsIgnoreCase(text, keys)
        || ((choice?.latin).map { asciiEqualsIgnoreCase(text, $0) } ?? false))
    {
      return FormChooser.latin
    }
    return -1
  }

  private static func asciiEqualsIgnoreCase(_ a: String, _ b: String) -> Bool {
    let au = Array(a.utf16)
    let bu = Array(b.utf16)
    if au.count != bu.count { return false }
    for i in 0..<au.count {
      var ca = au[i]
      var cb = bu[i]
      if ca >= 65 && ca <= 90 { ca += 32 }
      if cb >= 65 && cb <= 90 { cb += 32 }
      if ca != cb { return false }
    }
    return true
  }
}
