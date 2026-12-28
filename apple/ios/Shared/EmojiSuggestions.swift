import Foundation

/// Pure-Swift contextual and quick-reaction emoji suggestions for the Suggest bar.
///
/// Uses a compact bilingual (Malayalam + English) cue table plus Malayalam stem prefixes so
/// everyday chat words and inflections surface 1 to 2 relevant emojis without cluttering search,
/// browser, or utility fields. Integrates with `EmojiPickerData.UsageState` for frequency/recency
/// personalization persisted via `Data` or `[String: Int]`, and with `FieldClassifier` for
/// trait-aware chat vs. prose vs. search gating.
///
/// Port of Android `EmojiSuggestions.java` with exact cue table and ranking parity.
enum EmojiSuggestions {
  /// Popular quick reactions shown on an empty chat bar after the owner's own recent emojis.
  static let defaultChatBar: [String] = [
    "\u{1F602}", // 😂
    "\u{2764}\u{FE0F}", // ❤️
    "\u{1F64F}", // 🙏
    "\u{1F44D}", // 👍
    "\u{1F60A}", // 😊
    "\u{1F60D}", // 😍
    "\u{1F923}", // 🤣
    "\u{1F525}", // 🔥
    "\u{1F389}", // 🎉
    "\u{1F44C}", // 👌
    "\u{1F605}", // 😅
    "\u{1F64C}", // 🙌
  ]

  private static let exactPhrases: [String: [String]] = [
    "good morning": ["\u{2600}\u{FE0F}", "\u{1F305}"],
    "good night": ["\u{1F319}", "\u{1F634}"],
    "happy birthday": ["\u{1F382}", "\u{1F389}"],
    "thank you": ["\u{1F64F}", "\u{1F60A}"],
    "thanks a": ["\u{1F64F}"],
    "miss you": ["\u{2764}\u{FE0F}", "\u{1F97A}"],
    "love you": ["\u{2764}\u{FE0F}", "\u{1F970}"],
    "all the": ["\u{1F44D}"],
    "the best": ["\u{1F44D}", "\u{1F340}"],
    "new year": ["\u{1F386}", "\u{1F389}"],
    "well done": ["\u{1F44F}", "\u{1F44D}"],
    "take care": ["\u{1F917}", "\u{2764}\u{FE0F}"],
    "happy onam": ["\u{1F33C}", "\u{1F389}"],
    "happy vishu": ["\u{1F33C}", "\u{2728}"],
    "merry christmas": ["\u{1F384}", "\u{1F385}"],
    "eid mubarak": ["\u{1F319}", "\u{2728}"],
    "happy diwali": ["\u{1FA94}", "\u{2728}"],
    "\u{0D17}\u{0D41}\u{0D21}\u{0D4D} \u{0D2E}\u{0D4B}\u{0D7C}\u{0D23}\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}": ["\u{2600}\u{FE0F}", "\u{1F305}"], // ഗുഡ് മോർണിംഗ്
    "\u{0D17}\u{0D41}\u{0D21}\u{0D4D} \u{0D28}\u{0D48}\u{0D31}\u{0D4D}\u{0D31}\u{0D4D}": ["\u{1F319}", "\u{1F634}"], // ഗുഡ് നൈറ്റ്
    "\u{0D39}\u{0D3E}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D3F} \u{0D2C}\u{0D7C}\u{0D24}\u{0D4D}\u{0D24}\u{0D4D}\u{0D21}\u{0D47}": ["\u{1F382}", "\u{1F389}"], // ഹാപ്പി ബർത്ത്ഡേ
    "\u{0D13}\u{0D23}\u{0D02} \u{0D06}\u{0D36}\u{0D02}\u{0D38}\u{0D15}\u{0D7E}": ["\u{1F33C}", "\u{1F389}"], // ഓണം ആശംസകൾ
    "\u{0D2A}\u{0D3F}\u{0D31}\u{0D28}\u{0D4D}\u{0D28}\u{0D3E}\u{0D7E} \u{0D06}\u{0D36}\u{0D02}\u{0D38}\u{0D15}\u{0D7E}": ["\u{1F382}", "\u{1F389}"], // പിറന്നാൾ ആശംസകൾ
  ]

  private static let exactWords: [String: [String]] = {
    var m: [String: [String]] = [:]
    func add(_ keys: [String], _ emojis: [String]) {
      for k in keys { m[k] = emojis }
    }

    // Greetings & farewells.
    add(["hi", "hello", "hey", "bye", "\u{0D39}\u{0D3E}\u{0D2F}\u{0D4D}", "\u{0D39}\u{0D32}\u{0D4B}", "\u{0D2C}\u{0D48}"], ["\u{1F44B}"])
    add(["\u{0D28}\u{0D2E}\u{0D38}\u{0D4D}\u{0D15}\u{0D3E}\u{0D30}\u{0D02}", "\u{0D38}\u{0D4D}\u{0D35}\u{0D3E}\u{0D17}\u{0D24}\u{0D02}", "welcome", "namaste"], ["\u{1F64F}", "\u{1F490}"])
    add(["gm", "morning", "\u{0D38}\u{0D41}\u{0D2A}\u{0D4D}\u{0D30}\u{0D2D}\u{0D3E}\u{0D24}\u{0D02}"], ["\u{2600}\u{FE0F}", "\u{1F305}"])
    add(["gn", "night", "goodnight", "\u{0D36}\u{0D41}\u{0D2D}\u{0D30}\u{0D3E}\u{0D24}\u{0D4D}\u{0D30}\u{0D3F}"], ["\u{1F319}", "\u{1F634}"])

    // Gratitude, apology & prayer.
    add(["thanks", "thank", "thx", "ty", "\u{0D28}\u{0D28}\u{0D4D}\u{0D26}\u{0D3F}", "\u{0D24}\u{0D3E}\u{0D19}\u{0D4D}\u{0D15}\u{0D4D}\u{0D38}\u{0D4D}"], ["\u{1F64F}", "\u{1F60A}"])
    add(["sorry", "apologies", "\u{0D15}\u{0D4D}\u{0D37}\u{0D2E}\u{0D3F}\u{0D15}\u{0D4D}\u{0D15}\u{0D23}\u{0D02}", "\u{0D38}\u{0D4B}\u{0D31}\u{0D3F}"], ["\u{1F64F}", "\u{1F614}"])
    add(["please", "pls", "pray", "praying", "prayers", "\u{0D26}\u{0D2F}\u{0D35}\u{0D3E}\u{0D2F}\u{0D3F}", "\u{0D2A}\u{0D4D}\u{0D32}\u{0D40}\u{0D38}\u{0D4D}", "\u{0D2A}\u{0D4D}\u{0D30}\u{0D3E}\u{0D7C}\u{0D24}\u{0D4D}\u{0D25}\u{0D28}"], ["\u{1F64F}"])

    // Agreement, approval & praise.
    add(["ok", "okay", "okie", "sure", "yes", "yep", "\u{0D36}\u{0D30}\u{0D3F}", "\u{0D13}\u{0D15}\u{0D4D}\u{0D15}\u{0D47}", "\u{0D05}\u{0D24}\u{0D46}"], ["\u{1F44D}", "\u{1F44C}"])
    add(["good", "great", "nice", "fine", "\u{0D28}\u{0D32}\u{0D4D}\u{0D32}", "\u{0D28}\u{0D32}\u{0D4D}\u{0D32}\u{0D24}\u{0D4D}", "\u{0D15}\u{0D4A}\u{0D33}\u{0D4D}\u{0D33}\u{0D3E}\u{0D02}", "\u{0D28}\u{0D28}\u{0D4D}\u{0D28}\u{0D3E}\u{0D2F}\u{0D3F}"], ["\u{1F44D}", "\u{1F60A}"])
    add([
      "super", "awesome", "amazing", "lit", "fire", "mass",
      "\u{0D38}\u{0D42}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D7C}", "\u{0D2A}\u{0D4A}\u{0D33}\u{0D3F}", "\u{0D05}\u{0D1F}\u{0D3F}\u{0D2A}\u{0D4A}\u{0D33}\u{0D3F}",
      "\u{0D15}\u{0D3F}\u{0D1F}\u{0D3F}\u{0D32}\u{0D7B}", "\u{0D17}\u{0D02}\u{0D2D}\u{0D40}\u{0D30}\u{0D02}", "\u{0D2E}\u{0D3E}\u{0D38}\u{0D4D}\u{0D38}\u{0D4D}",
    ], ["\u{1F525}", "\u{1F44C}"])
    add(["done", "completed", "finished", "\u{0D15}\u{0D34}\u{0D3F}\u{0D1E}\u{0D4D}\u{0D1E}\u{0D41}"], ["\u{2705}", "\u{1F44D}"])
    add(["congrats", "congratulations", "bravo", "\u{0D05}\u{0D2D}\u{0D3F}\u{0D28}\u{0D28}\u{0D4D}\u{0D26}\u{0D28}\u{0D19}\u{0D4D}\u{0D19}\u{0D7E}", "\u{0D06}\u{0D36}\u{0D02}\u{0D38}\u{0D15}\u{0D7E}"], ["\u{1F389}", "\u{1F44F}"])
    add(["clap", "claps", "applause", "\u{0D15}\u{0D48}\u{0D2F}\u{0D1F}\u{0D3F}"], ["\u{1F44F}"])
    add(["100", "perfect", "\u{0D15}\u{0D43}\u{0D24}\u{0D4D}\u{0D2F}\u{0D02}"], ["\u{1F4AF}"])

    // Laughter & emotions.
    add(["lol", "lmao", "haha", "hahaha", "hehe", "funny", "laugh", "joke", "\u{0D1A}\u{0D3F}\u{0D30}\u{0D3F}", "\u{0D39}\u{0D39}\u{0D39}", "\u{0D24}\u{0D2E}\u{0D3E}\u{0D36}"], ["\u{1F602}", "\u{1F923}"])
    add(["happy", "glad", "joy", "smile", "\u{0D38}\u{0D28}\u{0D4D}\u{0D24}\u{0D4B}\u{0D37}\u{0D02}", "\u{0D39}\u{0D3E}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D3F}"], ["\u{1F60A}", "\u{1F604}"])
    add(["love", "lovely", "heart", "sweet", "dear", "\u{0D38}\u{0D4D}\u{0D28}\u{0D47}\u{0D39}\u{0D02}", "\u{0D07}\u{0D37}\u{0D4D}\u{0D1F}\u{0D02}", "\u{0D39}\u{0D43}\u{0D26}\u{0D2F}\u{0D02}", "\u{0D32}\u{0D35}\u{0D4D}"], ["\u{2764}\u{FE0F}", "\u{1F60D}"])
    add(["hug", "hugs", "\u{0D15}\u{0D46}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D3F}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D3F}\u{0D1F}\u{0D3F}"], ["\u{1F917}"])
    add(["sad", "upset", "\u{0D38}\u{0D19}\u{0D4D}\u{0D15}\u{0D1F}\u{0D02}", "\u{0D35}\u{0D3F}\u{0D37}\u{0D2E}\u{0D02}"], ["\u{1F614}", "\u{1F622}"])
    add(["cry", "crying", "tears", "\u{0D15}\u{0D30}\u{0D1A}\u{0D4D}\u{0D1A}\u{0D3F}\u{0D7D}", "\u{0D15}\u{0D30}\u{0D2F}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}"], ["\u{1F62D}", "\u{1F622}"])
    add(["angry", "mad", "furious", "\u{0D26}\u{0D47}\u{0D37}\u{0D4D}\u{0D2F}\u{0D02}", "\u{0D15}\u{0D32}\u{0D3F}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D4D}"], ["\u{1F620}", "\u{1F621}"])
    add(["wow", "omg", "shock", "shocked", "\u{0D05}\u{0D2F}\u{0D4D}\u{0D2F}\u{0D4B}", "\u{0D05}\u{0D2E}\u{0D4D}\u{0D2A}\u{0D4B}", "\u{0D35}\u{0D57}"], ["\u{1F62E}", "\u{1F92F}"])
    add(["think", "thinking", "hmm", "confused", "\u{0D06}\u{0D32}\u{0D4B}\u{0D1A}\u{0D3F}\u{0D15}\u{0D4D}\u{0D15}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D46}"], ["\u{1F914}"])
    add(["cool", "boss", "swag", "\u{0D15}\u{0D42}\u{0D7E}"], ["\u{1F60E}"])
    add(["sleep", "sleepy", "tired", "\u{0D09}\u{0D31}\u{0D15}\u{0D4D}\u{0D15}\u{0D02}", "\u{0D15}\u{0D4D}\u{0D37}\u{0D40}\u{0D23}\u{0D02}"], ["\u{1F634}", "\u{1F971}"])
    add(["sick", "fever", "unwell", "\u{0D2A}\u{0D28}\u{0D3F}", "\u{0D35}\u{0D2F}\u{0D4D}\u{0D2F}"], ["\u{1F912}", "\u{1F637}"])

    // Celebrations & festivals.
    add(["birthday", "bday", "hbd", "\u{0D2A}\u{0D3F}\u{0D31}\u{0D28}\u{0D4D}\u{0D28}\u{0D3E}\u{0D7E}", "\u{0D1C}\u{0D28}\u{0D4D}\u{0D2E}\u{0D26}\u{0D3F}\u{0D28}\u{0D02}"], ["\u{1F382}", "\u{1F389}"])
    add(["wedding", "marriage", "anniversary", "\u{0D15}\u{0D32}\u{0D4D}\u{0D2F}\u{0D3E}\u{0D23}\u{0D02}", "\u{0D35}\u{0D3F}\u{0D35}\u{0D3E}\u{0D39}\u{0D02}"], ["\u{1F48D}", "\u{1F490}"])
    add(["party", "celebrate", "celebration", "\u{0D2A}\u{0D3E}\u{0D7C}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D3F}", "\u{0D06}\u{0D18}\u{0D4B}\u{0D37}\u{0D02}"], ["\u{1F973}", "\u{1F389}"])
    add(["gift", "present", "\u{0D38}\u{0D2E}\u{0D4D}\u{0D2E}\u{0D3E}\u{0D28}\u{0D02}"], ["\u{1F381}"])
    add(["onam", "\u{0D13}\u{0D23}\u{0D02}"], ["\u{1F33C}", "\u{1F389}"])
    add(["vishu", "\u{0D35}\u{0D3F}\u{0D37}\u{0D41}"], ["\u{1F33C}", "\u{2728}"])
    add(["christmas", "xmas", "\u{0D15}\u{0D4D}\u{0D30}\u{0D3F}\u{0D38}\u{0D4D}\u{0D2E}\u{0D38}\u{0D4D}"], ["\u{1F384}", "\u{1F385}"])
    add(["eid", "\u{0D2A}\u{0D46}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D3E}\u{0D7E}"], ["\u{1F319}", "\u{2728}"])
    add(["diwali", "deepavali", "\u{0D26}\u{0D40}\u{0D2A}\u{0D3E}\u{0D35}\u{0D32}\u{0D3F}"], ["\u{1FA94}", "\u{2728}"])
    add(["flower", "flowers", "rose", "\u{0D2A}\u{0D42}\u{0D35}\u{0D4D}", "\u{0D2A}\u{0D42}\u{0D15}\u{0D4D}\u{0D15}\u{0D7E}", "\u{0D31}\u{0D4B}\u{0D38}\u{0D4D}"], ["\u{1F339}", "\u{1F490}"])

    // Food & drink.
    add(["tea", "chai", "coffee", "\u{0D1A}\u{0D3E}\u{0D2F}", "\u{0D15}\u{0D3E}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D3F}"], ["\u{2615}"])
    add([
      "food", "lunch", "dinner", "breakfast", "biryani", "sadya",
      "\u{0D2D}\u{0D15}\u{0D4D}\u{0D37}\u{0D23}\u{0D02}", "\u{0D0A}\u{0D23}\u{0D4D}", "\u{0D1A}\u{0D4B}\u{0D31}\u{0D4D}",
      "\u{0D38}\u{0D26}\u{0D4D}\u{0D2F}", "\u{0D2C}\u{0D3F}\u{0D30}\u{0D3F}\u{0D2F}\u{0D3E}\u{0D23}\u{0D3F}",
    ], ["\u{1F35B}", "\u{1F37D}\u{FE0F}"])
    add(["cake", "\u{0D15}\u{0D47}\u{0D15}\u{0D4D}\u{0D15}\u{0D4D}"], ["\u{1F370}", "\u{1F382}"])
    add(["pizza", "\u{0D2A}\u{0D3F}\u{0D38}\u{0D4D}\u{0D38}"], ["\u{1F355}"])
    add(["hungry", "yummy", "tasty", "\u{0D35}\u{0D3F}\u{0D36}\u{0D15}\u{0D4D}\u{0D15}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D41}", "\u{0D30}\u{0D41}\u{0D1A}\u{0D3F}"], ["\u{1F60B}"])
    add(["water", "\u{0D35}\u{0D46}\u{0D33}\u{0D4D}\u{0D33}\u{0D02}"], ["\u{1F4A7}"])

    // Weather & nature.
    add(["rain", "raining", "rainy", "\u{0D2E}\u{0D34}"], ["\u{1F327}\u{FE0F}", "\u{2614}"])
    add(["sun", "sunny", "hot", "\u{0D35}\u{0D46}\u{0D2F}\u{0D3F}\u{0D7D}", "\u{0D1A}\u{0D42}\u{0D1F}\u{0D4D}"], ["\u{2600}\u{FE0F}", "\u{1F975}"])
    add(["cold", "snow", "winter", "\u{0D24}\u{0D23}\u{0D41}\u{0D2A}\u{0D4D}\u{0D2A}\u{0D4D}"], ["\u{1F976}", "\u{2744}\u{FE0F}"])
    add(["moon", "\u{0D28}\u{0D3F}\u{0D32}\u{0D3E}\u{0D35}\u{0D4D}", "\u{0D1A}\u{0D28}\u{0D4D}\u{0D26}\u{0D4D}\u{0D30}\u{0D7B}"], ["\u{1F319}"])
    add(["star", "stars", "\u{0D28}\u{0D15}\u{0D4D}\u{0D37}\u{0D24}\u{0D4D}\u{0D30}\u{0D02}"], ["\u{2B50}", "\u{2728}"])
    add(["beach", "sea", "ocean", "\u{0D2C}\u{0D40}\u{0D1A}\u{0D4D}\u{0D1A}\u{0D4D}", "\u{0D15}\u{0D1F}\u{0D7D}"], ["\u{1F3D6}\u{FE0F}", "\u{1F30A}"])

    // Everyday places, travel, work & hobbies.
    add(["home", "house", "\u{0D35}\u{0D40}\u{0D1F}\u{0D4D}", "\u{0D35}\u{0D40}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D3F}\u{0D7D}"], ["\u{1F3E0}"])
    add(["office", "work", "meeting", "\u{0D13}\u{0D2B}\u{0D40}\u{0D38}\u{0D4D}", "\u{0D1C}\u{0D4B}\u{0D32}\u{0D3F}", "\u{0D2E}\u{0D40}\u{0D31}\u{0D4D}\u{0D31}\u{0D3F}\u{0D02}\u{0D17}\u{0D4D}"], ["\u{1F4BC}", "\u{1F4BB}"])
    add(["school", "college", "exam", "study", "\u{0D38}\u{0D4D}\u{0D15}\u{0D42}\u{0D7E}", "\u{0D15}\u{0D4B}\u{0D33}\u{0D47}\u{0D1C}\u{0D4D}", "\u{0D2A}\u{0D30}\u{0D40}\u{0D15}\u{0D4D}\u{0D37}"], ["\u{1F3EB}", "\u{1F4DA}"])
    add(["car", "drive", "\u{0D15}\u{0D3E}\u{0D7C}"], ["\u{1F697}"])
    add(["bus", "\u{0D2C}\u{0D38}\u{0D4D}", "\u{0D2C}\u{0D38}\u{0D4D}\u{0D38}\u{0D4D}"], ["\u{1F68C}"])
    add(["train", "\u{0D1F}\u{0D4D}\u{0D30}\u{0D46}\u{0D2F}\u{0D3F}\u{0D7B}"], ["\u{1F686}"])
    add(["flight", "plane", "airport", "\u{0D35}\u{0D3F}\u{0D2E}\u{0D3E}\u{0D28}\u{0D02}"], ["\u{2708}\u{FE0F}"])
    add(["call", "phone", "\u{0D2B}\u{0D4B}\u{0D7A}", "\u{0D35}\u{0D3F}\u{0D33}\u{0D3F}\u{0D15}\u{0D4D}\u{0D15}\u{0D3E}\u{0D02}"], ["\u{1F4DE}", "\u{1F4F1}"])
    add(["money", "cash", "salary", "\u{0D2A}\u{0D23}\u{0D02}", "\u{0D2A}\u{0D48}\u{0D38}"], ["\u{1F4B0}"])
    add(["time", "wait", "late", "\u{0D38}\u{0D2E}\u{0D2F}\u{0D02}"], ["\u{23F0}"])
    add(["music", "song", "songs", "\u{0D2A}\u{0D3E}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D4D}", "\u{0D38}\u{0D02}\u{0D17}\u{0D40}\u{0D24}\u{0D02}"], ["\u{1F3B5}", "\u{1F3B6}"])
    add(["movie", "film", "cinema", "\u{0D38}\u{0D3F}\u{0D28}\u{0D3F}\u{0D2E}"], ["\u{1F3AC}", "\u{1F37F}"])
    add(["cricket", "\u{0D15}\u{0D4D}\u{0D30}\u{0D3F}\u{0D15}\u{0D4D}\u{0D15}\u{0D31}\u{0D4D}\u{0D31}\u{0D4D}"], ["\u{1F3CF}"])
    add(["football", "soccer", "\u{0D2B}\u{0D41}\u{0D1F}\u{0D4D}\u{0D2C}\u{0D4B}\u{0D7E}"], ["\u{26BD}"])
    add(["photo", "pic", "pics", "camera", "\u{0D2B}\u{0D4B}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D4B}"], ["\u{1F4F8}"])
    add(["book", "books", "\u{0D2A}\u{0D41}\u{0D38}\u{0D4D}\u{0D24}\u{0D15}\u{0D02}"], ["\u{1F4DA}"])
    add(["hospital", "doctor", "\u{0D06}\u{0D36}\u{0D41}\u{0D2A}\u{0D24}\u{0D4D}\u{0D30}\u{0D3F}", "\u{0D21}\u{0D4B}\u{0D15}\u{0D4D}\u{0D1F}\u{0D7C}"], ["\u{1F3E5}"])
    return m
  }()

  /// Malayalam inflected stems so case/tense endings still match cleanly.
  private static let mlStems: [(stem: String, emojis: [String])] = [
    ("\u{0D38}\u{0D28}\u{0D4D}\u{0D24}\u{0D4B}\u{0D37}", ["\u{1F60A}", "\u{1F604}"]), // സന്തോഷ-
    ("\u{0D38}\u{0D19}\u{0D4D}\u{0D15}\u{0D1F}", ["\u{1F614}", "\u{1F622}"]), // സങ്കട-
    ("\u{0D35}\u{0D3F}\u{0D37}\u{0D2E}", ["\u{1F614}", "\u{1F622}"]), // വിഷമ-
    ("\u{0D05}\u{0D2D}\u{0D3F}\u{0D28}\u{0D28}\u{0D4D}\u{0D26}\u{0D28}", ["\u{1F389}", "\u{1F44F}"]), // അഭിനന്ദന-
    ("\u{0D06}\u{0D36}\u{0D02}\u{0D38}", ["\u{1F389}", "\u{1F490}"]), // ആശംസ-
    ("\u{0D13}\u{0D23}\u{0D3E}\u{0D36}\u{0D02}\u{0D38}", ["\u{1F33C}", "\u{1F389}"]), // ഓണാശംസ-
    ("\u{0D2A}\u{0D3F}\u{0D31}\u{0D28}\u{0D4D}\u{0D28}\u{0D3E}\u{0D7E}", ["\u{1F382}", "\u{1F389}"]), // പിറന്നാൾ-
    ("\u{0D1C}\u{0D28}\u{0D4D}\u{0D2E}\u{0D26}\u{0D3F}\u{0D28}", ["\u{1F382}", "\u{1F389}"]), // ജന്മദിന-
    ("\u{0D15}\u{0D32}\u{0D4D}\u{0D2F}\u{0D3E}\u{0D23}", ["\u{1F48D}", "\u{1F490}"]), // കല്യാണ-
    ("\u{0D35}\u{0D3F}\u{0D35}\u{0D3E}\u{0D39}", ["\u{1F48D}", "\u{1F490}"]), // വിവാഹ-
    ("\u{0D28}\u{0D28}\u{0D4D}\u{0D26}\u{0D3F}", ["\u{1F64F}", "\u{1F60A}"]), // നന്ദി-
    ("\u{0D15}\u{0D4D}\u{0D37}\u{0D2E}\u{0D3F}\u{0D15}\u{0D4D}\u{0D15}", ["\u{1F64F}", "\u{1F614}"]), // ക്ഷമിക്ക-
    ("\u{0D2A}\u{0D4D}\u{0D30}\u{0D3E}\u{0D7C}\u{0D24}\u{0D4D}\u{0D25}", ["\u{1F64F}"]), // പ്രാർത്ഥ-
    ("\u{0D38}\u{0D4D}\u{0D28}\u{0D47}\u{0D39}", ["\u{2764}\u{FE0F}", "\u{1F60D}"]), // സ്നേഹ-
    ("\u{0D07}\u{0D37}\u{0D4D}\u{0D1F}\u{0D2E}", ["\u{2764}\u{FE0F}", "\u{1F60D}"]), // ഇഷ്ടമ-
    ("\u{0D1A}\u{0D3F}\u{0D30}\u{0D3F}\u{0D15}\u{0D4D}", ["\u{1F602}", "\u{1F923}"]), // ചിരിക്-
    ("\u{0D15}\u{0D30}\u{0D2F}\u{0D41}", ["\u{1F62D}", "\u{1F622}"]), // കരയു-
    ("\u{0D35}\u{0D3F}\u{0D36}\u{0D15}\u{0D4D}\u{0D15}", ["\u{1F60B}"]), // വിശക്ക-
    ("\u{0D09}\u{0D31}\u{0D19}\u{0D4D}\u{0D19}", ["\u{1F634}"]), // ഉറങ്ങ-
    ("\u{0D1A}\u{0D3E}\u{0D2F}\u{0D2F}", ["\u{2615}"]), // ചായയ-
    ("\u{0D2E}\u{0D34}\u{0D2F}", ["\u{1F327}\u{FE0F}", "\u{2614}"]), // മഴയ-
    ("\u{0D35}\u{0D40}\u{0D1F}\u{0D4D}\u{0D1F}\u{0D3F}", ["\u{1F3E0}"]), // വീട്ടി-
    ("\u{0D2D}\u{0D15}\u{0D4D}\u{0D37}\u{0D23}", ["\u{1F35B}"]), // ഭക്ഷണ-
    ("\u{0D2C}\u{0D3F}\u{0D30}\u{0D3F}\u{0D2F}\u{0D3E}\u{0D23}\u{0D3F}", ["\u{1F35B}"]), // ബിരിയാണി-
    ("\u{0D38}\u{0D26}\u{0D4D}\u{0D2F}", ["\u{1F35B}"]), // സദ്യ-
    ("\u{0D38}\u{0D3F}\u{0D28}\u{0D3F}\u{0D2E}\u{0D2F}", ["\u{1F3AC}"]), // സിനിമയ-
    ("\u{0D06}\u{0D36}\u{0D41}\u{0D2A}\u{0D24}\u{0D4D}\u{0D30}\u{0D3F}", ["\u{1F3E5}"]), // ആശുപത്രി-
    ("\u{0D15}\u{0D4D}\u{0D30}\u{0D3F}\u{0D38}\u{0D4D}\u{0D2E}\u{0D38}", ["\u{1F384}"]), // ക്രിസ്മസ-
    ("\u{0D2A}\u{0D46}\u{0D30}\u{0D41}\u{0D28}\u{0D4D}\u{0D28}\u{0D3E}\u{0D33}", ["\u{1F319}", "\u{2728}"]), // പെരുന്നാള-
  ]

  /// True when an empty or sentence-ended chat box has room for quick-reaction emojis (empty text,
  /// sentence boundary `. ? ! \n`, or right after another emoji).
  static func shouldShowIdleQuickBar(_ leftBeforeCursor: String?) -> Bool {
    guard let leftBeforeCursor, !leftBeforeCursor.isEmpty else { return true }
    let units = Array(leftBeforeCursor.utf16)
    var end = units.count
    while end > 0 && MalayalamText.isJavaWhitespace(units[end - 1]) {
      end -= 1
    }
    if end == 0 {
      return true
    }
    let last = units[end - 1]
    if last == 0x002E || last == 0x0021 || last == 0x003F || last == 0x000A { // . ! ? \n
      return true
    }
    return endsWithEmoji(units, end: end)
  }

  private static func endsWithEmoji(_ units: [UInt16], end: Int) -> Bool {
    if end <= 0 {
      return false
    }
    let cp = TextNearCursor.codePointBefore(units, end)
    return cp >= 0x1F000
      || cp == 0xFE0F
      || cp == 0x20E3
      || (cp >= 0x2600 && cp <= 0x27BF)
      || (cp >= 0x2B05 && cp <= 0x2B55)
  }

  /// Builds a quick-reaction emoji bar: owner's recents first, filled from everyday defaults.
  static func quickBar(recents: [String]?, maxResults: Int) -> [SpacePrediction] {
    if maxResults <= 0 {
      return []
    }
    var picked: [String] = []
    var seen = Set<String>()
    if let recents {
      for e in recents {
        if picked.count >= maxResults { break }
        if !e.isEmpty && seen.insert(e).inserted {
          picked.append(e)
        }
      }
    }
    for e in defaultChatBar {
      if picked.count >= maxResults { break }
      if seen.insert(e).inserted {
        picked.append(e)
      }
    }
    return picked.enumerated().map { idx, e in
      SpacePrediction.emoji(e, score: 300 + idx)
    }
  }

  /// Trait-aware quick-reaction bar gated by `FieldProfile.emojiMode` (`FieldClassifier.emojiChat`).
  static func quickBarForField(
    emojiMode: Int,
    leftBeforeCursor: String?,
    recents: [String]?,
    maxResults: Int
  ) -> [SpacePrediction] {
    guard emojiMode == FieldClassifier.emojiChat && shouldShowIdleQuickBar(leftBeforeCursor) else {
      return []
    }
    return quickBar(recents: recents, maxResults: maxResults)
  }

  /// Trait-aware contextual emoji suggestions gated by `FieldProfile.emojiMode`.
  static func forContextForField(
    emojiMode: Int,
    leftBeforeCursor: String?,
    extraWord: String?,
    maxResults: Int,
    userScores: [String: Int]? = nil
  ) -> [String] {
    guard emojiMode != FieldClassifier.emojiNone else { return [] }
    return forContext(
      leftBeforeCursor: leftBeforeCursor,
      extraWord: extraWord,
      maxResults: maxResults,
      userScores: userScores
    )
  }

  /// Returns up to `maxResults` contextual emojis for the trailing word/phrase in
  /// `leftBeforeCursor` and optional `extraWord` (such as an active English/Malayalam reading),
  /// re-ranking matched emojis by the owner's personal usage scores when available (preserving
  /// curated order on ties).
  static func forContext(
    leftBeforeCursor: String?,
    extraWord: String?,
    maxResults: Int,
    userScores: [String: Int]? = nil
  ) -> [String] {
    if maxResults <= 0 {
      return []
    }
    let hasScores = userScores != nil && !userScores!.isEmpty
    let poolCap = hasScores ? max(maxResults * 2, 6) : maxResults
    var out: [String] = []
    var seen = Set<String>()

    let (prevWord, lastWord) = extractLastTwoWords(leftBeforeCursor)
    if let prevWord, let lastWord {
      let pair = normalizeToken(prevWord) + " " + normalizeToken(lastWord)
      addAllCapped(&out, &seen, exactPhrases[pair], maxResults: poolCap)
    }
    if let lastWord, out.count < poolCap {
      lookupWord(lastWord, out: &out, seen: &seen, maxResults: poolCap)
    }
    if let extraWord, !extraWord.isEmpty, out.count < poolCap {
      lookupWord(extraWord, out: &out, seen: &seen, maxResults: poolCap)
    }
    if out.isEmpty {
      return []
    }
    if let userScores, !userScores.isEmpty, out.count > 1 {
      var origIdx: [String: Int] = [:]
      origIdx.reserveCapacity(out.count)
      for (i, e) in out.enumerated() {
        origIdx[e] = i
      }
      out.sort { a, b in
        let va = userScores[a] ?? 0
        let vb = userScores[b] ?? 0
        if va != vb {
          return va > vb
        }
        return (origIdx[a] ?? 0) < (origIdx[b] ?? 0)
      }
    }
    return out.count <= maxResults ? out : Array(out.prefix(maxResults))
  }

  /// Inserts contextual emoji chips into `base` starting at `minInsertIndex` so they stay visible
  /// on the 1-line Suggest bar without displacing slot 0 or inline swap chips.
  static func insertIntoBar(
    base: [SpacePrediction]?, emojis: [String]?, minInsertIndex: Int
  ) -> [SpacePrediction] {
    guard let emojis, !emojis.isEmpty else {
      return base ?? []
    }
    var out = base ?? []
    let insertAt = max(0, min(minInsertIndex, out.count))
    let scoreBase = insertAt > 0 ? (out[insertAt - 1].score + 1) : 260
    var added = 0
    for e in emojis {
      if e.isEmpty || out.contains(where: { $0.text == e }) {
        continue
      }
      out.insert(SpacePrediction.emoji(e, score: scoreBase + added), at: insertAt + added)
      added += 1
    }
    return out
  }

  /// Convenience persistence bridge for saving/loading emoji frequency & recency state as `Data`.
  static func serializeUsageData(_ state: EmojiPickerData.UsageState) -> Data {
    return state.toData()
  }

  static func loadUsageData(_ data: Data?) -> EmojiPickerData.UsageState {
    return EmojiPickerData.UsageState.fromData(data)
  }

  private static func lookupWord(
    _ raw: String, out: inout [String], seen: inout Set<String>, maxResults: Int
  ) {
    let norm = normalizeToken(raw)
    if norm.isEmpty { return }
    addAllCapped(&out, &seen, exactWords[norm], maxResults: maxResults)
    if out.count >= maxResults || norm.utf16.count < 3 {
      return
    }
    if let c0 = norm.utf16.first, c0 >= 0x0D00 && c0 <= 0x0D7F {
      for row in mlStems {
        if out.count >= maxResults { break }
        if norm.hasPrefix(row.stem) {
          addAllCapped(&out, &seen, row.emojis, maxResults: maxResults)
          return
        }
      }
    }
  }

  private static func addAllCapped(
    _ out: inout [String], _ seen: inout Set<String>, _ emojis: [String]?, maxResults: Int
  ) {
    guard let emojis else { return }
    for e in emojis {
      if out.count >= maxResults { break }
      if seen.insert(e).inserted {
        out.append(e)
      }
    }
  }

  private static func normalizeToken(_ s: String?) -> String {
    guard let s, !s.isEmpty else { return "" }
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "" }
    let units = Array(trimmed.utf16)
    var isAscii = true
    for c in units {
      if c >= 0x80 {
        isAscii = false
        break
      }
    }
    if !isAscii {
      return trimmed
    }
    var lower = [UInt16]()
    lower.reserveCapacity(units.count)
    for c in units {
      lower.append((c >= 0x0041 && c <= 0x005A) ? (c + 32) : c)
    }
    return String(utf16CodeUnits: lower, count: lower.count)
  }

  /// Extracts the last two words (`prev`, `last`) from `text`, ignoring trailing space/punct.
  private static func extractLastTwoWords(_ text: String?) -> (String?, String?) {
    guard let text, !text.isEmpty else { return (nil, nil) }
    let units = Array(text.utf16)
    var i = units.count
    // Skip trailing spaces and soft sentence punctuation (not newlines).
    while i > 0 {
      let c = units[i - 1]
      if c == 0x0020 || c == 0x0009 || c == 0x00A0 || c == 0x002C || c == 0x0021
        || c == 0x003F || c == 0x002E
      {
        i -= 1
      } else {
        break
      }
    }
    let end1 = i
    while i > 0 && isTokenChar(units[i - 1]) {
      i -= 1
    }
    guard i < end1 && end1 - i <= 28 else {
      return (nil, nil)
    }
    let slice1 = Array(units[i..<end1])
    let w1 = String(utf16CodeUnits: slice1, count: slice1.count)

    // Skip single-sentence whitespace to check for a preceding word in 2-word phrases.
    while i > 0 {
      let c = units[i - 1]
      if c == 0x0020 || c == 0x0009 || c == 0x00A0 {
        i -= 1
      } else {
        break
      }
    }
    let end0 = i
    while i > 0 && isTokenChar(units[i - 1]) {
      i -= 1
    }
    if i < end0 && end0 - i <= 28 {
      let slice0 = Array(units[i..<end0])
      let w0 = String(utf16CodeUnits: slice0, count: slice0.count)
      return (w0, w1)
    }
    return (nil, w1)
  }

  private static func isTokenChar(_ c: UInt16) -> Bool {
    return (c >= 0x0061 && c <= 0x007A)
      || (c >= 0x0041 && c <= 0x005A)
      || (c >= 0x0030 && c <= 0x0039)
      || (c >= 0x0D00 && c <= 0x0D7F)
      || c == 0x200C
      || c == 0x200D
      || c == 0x0027
  }
}
