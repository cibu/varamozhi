import Foundation

/// Unbounded (infinite) undo/redo history for keyboard look settings, storing each snapshot as a
/// compact `VM1-...` config code so thousands of edits take only a few kilobytes and survive
/// across Look screen and inline keyboard settings sessions. Mirrors Android `v1.65.13`
/// `SettingsHistory.java`.
final class SettingsHistory {
  static let statesKey = "look_history_states"
  static let cursorKey = "look_history_cursor"

  private var states: [String] = []
  private var cursor: Int = -1

  init() {}

  /// Creates a fresh in-memory history anchored at `initial`.
  static func create(initial: LookConfigCodec.Fields) -> SettingsHistory {
    let h = SettingsHistory()
    _ = h.syncCurrent(LookConfigCodec.encode(initial))
    return h
  }

  /// Creates a fresh in-memory history anchored at an already-encoded `VM1-...` code.
  static func create(initialCode: String) -> SettingsHistory {
    let h = SettingsHistory()
    _ = h.syncCurrent(initialCode)
    return h
  }

  /// Loads persisted history from `defaults` and anchors it at `current`.
  static func load(
    from defaults: UserDefaults = .standard,
    current: LookConfigCodec.Fields
  ) -> SettingsHistory {
    load(from: defaults, currentCode: LookConfigCodec.encode(current))
  }

  /// Loads persisted history from `defaults` and anchors it at `currentCode`.
  static func load(
    from defaults: UserDefaults = .standard,
    currentCode: String
  ) -> SettingsHistory {
    let h = SettingsHistory()
    if let raw = defaults.string(forKey: statesKey), !raw.isEmpty {
      for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
        h.states.append(String(line))
      }
    }
    if !h.states.isEmpty {
      let savedCursor = defaults.object(forKey: cursorKey) as? Int ?? (h.states.count - 1)
      h.cursor = max(0, min(h.states.count - 1, savedCursor))
    }
    if h.syncCurrent(currentCode) {
      h.save(to: defaults)
    }
    return h
  }

  @discardableResult
  private func syncCurrent(_ code: String) -> Bool {
    if cursor >= 0 && cursor < states.count && states[cursor] == code {
      return false
    }
    truncateRedoTail()
    states.append(code)
    cursor = states.count - 1
    return true
  }

  /// Records `next` as a new undo step if it differs from the current snapshot.
  @discardableResult
  func record(_ next: LookConfigCodec.Fields) -> Bool {
    syncCurrent(LookConfigCodec.encode(next))
  }

  /// Records `next` and persists the updated stack to `defaults` when anything changed.
  @discardableResult
  func record(_ next: LookConfigCodec.Fields, savingTo defaults: UserDefaults) -> Bool {
    guard record(next) else { return false }
    save(to: defaults)
    return true
  }

  /// Records a raw `VM1-...` snapshot code if it differs from the current snapshot.
  @discardableResult
  func recordCode(_ code: String, savingTo defaults: UserDefaults? = nil) -> Bool {
    guard syncCurrent(code) else { return false }
    if let defaults {
      save(to: defaults)
    }
    return true
  }

  var canUndo: Bool {
    cursor > 0
  }

  var canRedo: Bool {
    cursor >= 0 && cursor < states.count - 1
  }

  var count: Int {
    states.count
  }

  var size: Int {
    states.count
  }

  var currentCursor: Int {
    cursor
  }

  var currentCode: String? {
    (cursor >= 0 && cursor < states.count) ? states[cursor] : nil
  }

  /// Moves one step backward and copies the restored settings into `target`, preserving
  /// device-local preferences (offline voice, tips, long-press/haptic/sound, background image).
  @discardableResult
  func undo(_ target: inout LookConfigCodec.Fields) -> Bool {
    while cursor > 0 {
      cursor -= 1
      if let decoded = LookConfigCodec.decode(states[cursor]) {
        Self.copyPreservingDeviceLocal(into: &target, from: decoded)
        return true
      }
    }
    return false
  }

  @discardableResult
  func undo(_ target: inout LookConfigCodec.Fields, savingTo defaults: UserDefaults) -> Bool {
    guard undo(&target) else { return false }
    save(to: defaults)
    return true
  }

  /// Moves one step backward and returns the restored `VM1-...` code if valid.
  func undoCode(savingTo defaults: UserDefaults? = nil) -> String? {
    while cursor > 0 {
      cursor -= 1
      let code = states[cursor]
      if LookConfigCodec.decode(code) != nil {
        if let defaults { save(to: defaults) }
        return code
      }
    }
    return nil
  }

  /// Moves one step forward and copies the restored settings into `target`, preserving
  /// device-local preferences.
  @discardableResult
  func redo(_ target: inout LookConfigCodec.Fields) -> Bool {
    while cursor >= 0 && cursor < states.count - 1 {
      cursor += 1
      if let decoded = LookConfigCodec.decode(states[cursor]) {
        Self.copyPreservingDeviceLocal(into: &target, from: decoded)
        return true
      }
    }
    return false
  }

  @discardableResult
  func redo(_ target: inout LookConfigCodec.Fields, savingTo defaults: UserDefaults) -> Bool {
    guard redo(&target) else { return false }
    save(to: defaults)
    return true
  }

  /// Moves one step forward and returns the restored `VM1-...` code if valid.
  func redoCode(savingTo defaults: UserDefaults? = nil) -> String? {
    while cursor >= 0 && cursor < states.count - 1 {
      cursor += 1
      let code = states[cursor]
      if LookConfigCodec.decode(code) != nil {
        if let defaults { save(to: defaults) }
        return code
      }
    }
    return nil
  }

  func save(to defaults: UserDefaults = .standard) {
    defaults.set(states.joined(separator: "\n"), forKey: Self.statesKey)
    defaults.set(cursor, forKey: Self.cursorKey)
  }

  private func truncateRedoTail() {
    if states.count > cursor + 1 {
      states.removeSubrange((cursor + 1)..<states.count)
    }
  }

  private static func copyPreservingDeviceLocal(
    into target: inout LookConfigCodec.Fields,
    from decoded: LookConfigCodec.Fields
  ) {
    let keepVoiceOffline = target.voiceOfflineOnly
    let keepShowTips = target.showTips
    let keepLongPress = target.longPressSpeed
    let keepHaptic = target.hapticEnabled
    let keepSound = target.keySoundEnabled
    let keepBgImg = target.hasBgImage
    let keepBgVer = target.bgImageVersion
    let keepBgOp = target.bgImageOpacity
    let keepBgScale = target.bgImageScale
    let keepBgAvg = target.bgImageAvgColor
    target = decoded
    target.voiceOfflineOnly = keepVoiceOffline
    target.showTips = keepShowTips
    target.longPressSpeed = keepLongPress
    target.hapticEnabled = keepHaptic
    target.keySoundEnabled = keepSound
    target.hasBgImage = keepBgImg
    target.bgImageVersion = keepBgVer
    target.bgImageOpacity = keepBgOp
    target.bgImageScale = keepBgScale
    target.bgImageAvgColor = keepBgAvg
    target.sanitize()
  }
}
