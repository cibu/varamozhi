import Foundation

/// The owner's learned words on this phone: one small file, read when the keyboard starts and
/// written a few seconds after a change. Nothing leaves the phone: the keyboard asks for no full
/// access and has no network access, and the file sits in the keyboard extension's own
/// container, which no other app can read. The project has no App Group, so not even the
/// container app sees it.
///
/// One store serves every keyboard view controller of the process, so that two of them never
/// write over each other's words. Use it from the main thread; only the writing of the file
/// happens elsewhere.
final class PersonalStore {
  static let shared = PersonalStore()

  private static let fileName = "learned_words.tsv"
  private static let saveDelay: TimeInterval = 4
  private static let secondsPerDay: TimeInterval = 86_400

  /// The words themselves, for the decoder to take a snapshot of.
  let words: GlidePersonal
  private let fileURL: URL?
  private let writer = DispatchQueue(label: "in.cibu.varamozhi.keyboard.learned-words")
  private var saveTimer: Timer?
  private var unsaved = false

  private init() {
    let url = PersonalStore.locateFile()
    fileURL = url
    words = GlidePersonal.parse(PersonalStore.read(url))
  }

  var size: Int {
    words.size
  }

  var totalCount: Int {
    words.totalCount
  }

  /// Changes whenever learned data changes.
  var version: Int {
    words.version
  }

  /// Counts one more use of `text` following `prevWord`, written with the keys `typed`.
  @discardableResult
  func learn(_ text: String, prevWord: String = "", typed: String, weight: Int) -> Bool {
    let day = Int(Date().timeIntervalSince1970 / PersonalStore.secondsPerDay)
    if !words.learn(text, prevWord: prevWord, typed: typed, weight: weight, day: day) {
      return false
    }
    scheduleSave()
    return true
  }

  /// Counts an attached subword/morpheme continuation and its cluster frequencies.
  @discardableResult
  func learnChunk(_ leftContext: String, chunk: String, weight: Int) -> Bool {
    let day = Int(Date().timeIntervalSince1970 / PersonalStore.secondsPerDay)
    if !words.learnChunk(leftContext, chunk: chunk, weight: weight, day: day) {
      return false
    }
    scheduleSave()
    return true
  }

  private func scheduleSave() {
    unsaved = true
    saveTimer?.invalidate()
    saveTimer = Timer.scheduledTimer(withTimeInterval: PersonalStore.saveDelay, repeats: false) {
      [weak self] _ in
      self?.saveNow()
    }
  }

  /// Forgets every word, on the phone's storage too.
  func forgetAll() {
    words.clear()
    unsaved = true
    saveNow()
  }

  /// Writes any change now; the keyboard calls this when it goes away.
  func saveNow() {
    saveTimer?.invalidate()
    saveTimer = nil
    guard unsaved, let url = fileURL else { return }
    unsaved = false
    let data = Data(words.serialize().utf8)
    let empty = words.isEmpty
    writer.async {
      PersonalStore.write(data, to: url, empty: empty)
    }
  }

  /// The file in the extension's own Application Support directory, which is made if need be.
  /// An extension without full access can write only inside its own container.
  private static func locateFile() -> URL? {
    let fm = FileManager.default
    guard
      let dir = try? fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    else {
      return nil
    }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
    return dir.appendingPathComponent(fileName)
  }

  private static func read(_ url: URL?) -> String {
    guard let url, let data = try? Data(contentsOf: url) else { return "" }
    return String(decoding: data, as: UTF8.self)
  }

  /// Writes beside the file and then moves into place, so a crash never leaves half a file.
  private static func write(_ data: Data, to url: URL, empty: Bool) {
    if empty {
      // Nothing is kept when there is nothing to keep.
      try? FileManager.default.removeItem(at: url)
      return
    }
    try? data.write(to: url, options: .atomic)
  }
}
