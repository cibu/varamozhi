import CoreText
import SwiftUI
import UIKit

@main
struct VaramozhiKeyboardApp: App {
  init() {
    AppFonts.register()
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
    }
  }
}

/// The fonts the page is set in: Sulekha for Malayalam, whose letter forms tell `kra`, `k`ra`,
/// `k-ra` and `k_ra` apart, Inconsolata for keys to press, and the built-in Georgia for the name
/// and the headings. The first two ship with the app for the keyboard's sake; the page registers
/// them when the app starts.
private enum AppFonts {
  static let sulekha = "Sulekha"
  static let mono = "Inconsolata-Regular"
  static let serif = "Georgia"
  static let serifBold = "Georgia-Bold"

  private static let bundledFiles = ["Sulekha-Regular", "Inconsolata-Regular"]

  static func register() {
    for name in bundledFiles {
      if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }
}

/// Colors of the page: warm paper and navy ink by day, the reverse at night. The same as on the
/// Android app's page.
private struct PageColors {
  let page: Color
  let card: Color
  let line: Color
  let ink: Color
  let muted: Color
  let accent: Color
  let onAccent: Color
  let ok: Color
  let soft: Color

  init(dark: Bool) {
    page = PageColors.rgb(dark ? 0x141923 : 0xFAF7F2)
    card = PageColors.rgb(dark ? 0x1D2535 : 0xFFFFFF)
    line = PageColors.rgb(dark ? 0x2D384D : 0xE4DDD0)
    ink = PageColors.rgb(dark ? 0xF4F1EA : 0x16213A)
    muted = PageColors.rgb(dark ? 0x98A4B8 : 0x5B6577)
    accent = PageColors.rgb(0xE09F3E)
    onAccent = PageColors.rgb(0x16213A)
    ok = PageColors.rgb(dark ? 0x5EC4B6 : 0x2A9D8F)
    soft = PageColors.rgb(dark ? 0x263348 : 0xF3ECE0)
  }

  private static func rgb(_ hex: UInt32) -> Color {
    let red = Double((hex >> 16) & 0xFF) / 255
    let green = Double((hex >> 8) & 0xFF) / 255
    let blue = Double(hex & 0xFF) / 255
    return Color(red: red, green: green, blue: blue)
  }
}

private enum UpdateState {
  case checking
  case upToDate(latest: String)
  case updateAvailable(latest: String, downloadUrl: URL, summary: String)
  case offline
}

private struct VersionFeed: Decodable {
  struct PlatformInfo: Decodable {
    let version: String
    let url: String
    let summary: String?
  }
  struct Platforms: Decodable {
    let ios: PlatformInfo?
  }
  let platforms: Platforms
}

/// What to type and what it gives.
private struct SheetRow {
  let keys: String
  let output: String
}

/// One gesture of the keyboard, in a few words.
private struct GestureRow {
  let title: String
  let detail: String
}

/// A small line drawing for one gesture, drawn in the middle of its frame.
private struct GestureGlyph: Shape {
  /// 0 glide, 1 pieces, 2 flick, 3 hold, 4 slide, 5 learn.
  let kind: Int

  func path(in rect: CGRect) -> Path {
    var p = Path()
    let cx = rect.midX
    let cy = rect.midY
    let u = min(rect.width, rect.height) * 0.25
    switch kind {
    case 0:
      // A path through three turns; the dot at its end is drawn apart.
      p.move(to: CGPoint(x: cx - u * 1.1, y: cy + u * 0.5))
      p.addLine(to: CGPoint(x: cx - u * 0.3, y: cy - u * 0.7))
      p.addLine(to: CGPoint(x: cx + u * 0.3, y: cy + u * 0.6))
      p.addLine(to: CGPoint(x: cx + u * 1.0, y: cy - u * 0.5))
    case 1:
      // Three short strokes in a row.
      for i in -1...1 {
        let x = cx + CGFloat(i) * u * 0.9
        p.move(to: CGPoint(x: x - u * 0.28, y: cy + u * 0.25))
        p.addLine(to: CGPoint(x: x + u * 0.28, y: cy - u * 0.25))
      }
    case 2:
      // An arrow straight up.
      p.move(to: CGPoint(x: cx, y: cy + u * 0.9))
      p.addLine(to: CGPoint(x: cx, y: cy - u * 0.8))
      p.move(to: CGPoint(x: cx - u * 0.6, y: cy - u * 0.2))
      p.addLine(to: CGPoint(x: cx, y: cy - u * 0.85))
      p.addLine(to: CGPoint(x: cx + u * 0.6, y: cy - u * 0.2))
    case 3:
      // A ring; the dot in its middle is drawn apart.
      p.addEllipse(
        in: CGRect(x: cx - u * 0.95, y: cy - u * 0.95, width: u * 1.9, height: u * 1.9))
    case 4:
      // A line with an arrowhead at each end.
      p.move(to: CGPoint(x: cx - u, y: cy))
      p.addLine(to: CGPoint(x: cx + u, y: cy))
      p.move(to: CGPoint(x: cx - u * 0.5, y: cy - u * 0.5))
      p.addLine(to: CGPoint(x: cx - u, y: cy))
      p.addLine(to: CGPoint(x: cx - u * 0.5, y: cy + u * 0.5))
      p.move(to: CGPoint(x: cx + u * 0.5, y: cy - u * 0.5))
      p.addLine(to: CGPoint(x: cx + u, y: cy))
      p.addLine(to: CGPoint(x: cx + u * 0.5, y: cy + u * 0.5))
    default:
      // A bookmark: what is kept.
      p.move(to: CGPoint(x: cx - u * 0.6, y: cy - u * 0.9))
      p.addLine(to: CGPoint(x: cx + u * 0.6, y: cy - u * 0.9))
      p.addLine(to: CGPoint(x: cx + u * 0.6, y: cy + u * 0.9))
      p.addLine(to: CGPoint(x: cx, y: cy + u * 0.35))
      p.addLine(to: CGPoint(x: cx - u * 0.6, y: cy + u * 0.9))
      p.closeSubpath()
    }
    return p
  }
}

/// The app's one page: what the keyboard is, whether it is up to date, how to turn it on, a
/// place to try it, what to type for what, and what the keys do.
struct ContentView: View {
  @Environment(\.colorScheme) private var colorScheme
  @State private var scratchpad = ""
  @State private var updateState: UpdateState = .checking

  private static let versionFeedUrl = URL(string: "https://cibu.github.io/varamozhi/version.json")!
  private static let guideUrl = URL(string: "https://cibu.github.io/varamozhi/#guide")!

  private static let steps: [String] = [
    "Open Settings, then General, Keyboard, Keyboards.",
    "Tap Add New Keyboard… and choose Varamozhi Keyboard.",
    "In any app, tap the globe to switch to Varamozhi Keyboard.",
    "Touch and hold 1#൧ on the keyboard for its settings: style, size, color, font and glide.",
  ]

  // The four forms of ക with ര are why the page is set in Sulekha. Their joiners are written as
  // escapes so that they cannot be lost: ക്ര, ക + ZWNJ + ് + ര, ക + ് + ZWNJ + ര, ക + ZWJ + ് + ര.
  private static let sheetRows: [SheetRow] = [
    SheetRow(keys: "malayaaLam", output: "മലയാളം"),
    SheetRow(keys: "kari · karri", output: "കരി · കറി"),
    SheetRow(keys: "avan · avan`", output: "അവൻ · അവന്"),
    SheetRow(
      keys: "kra · k`ra",
      output: "\u{0D15}\u{0D4D}\u{0D30} · \u{0D15}\u{200C}\u{0D4D}\u{0D30}"),
    SheetRow(
      keys: "k-ra · k_ra",
      output: "\u{0D15}\u{0D4D}\u{200C}\u{0D30} · \u{0D15}\u{200D}\u{0D4D}\u{0D30}"),
    SheetRow(keys: "1# · na#", output: "൧ · ഩ"),
    SheetRow(keys: "\\English", output: "English"),
    SheetRow(keys: ":heart · :heart?", output: "❤️ · 🧡"),
  ]

  private static let gestureRows: [GestureRow] = [
    GestureRow(
      title: "Glide across the letters",
      detail: "e n t e gives എൻ്റെ. Everyday spellings work too: veedu, kandu, taxi."),
    GestureRow(
      title: "Long words, piece by piece",
      detail: "thiru vana ntha pu ram gives തിരുവനന്തപുരം. A stroke after a word joins it: കേരളം "
        + "then il gives കേരളത്തിൽ. The key beside × switches to a new word."),
    GestureRow(
      title: "Flick a key up",
      detail: "for its Shift form: t gives ട്, n gives ൺ, a gives ആ."),
    GestureRow(
      title: "Touch and hold",
      detail: "a letter for more Malayalam letters, 1#൧ for the keyboard's settings, the globe "
        + "or En key to switch between Malayalam and English. To change keyboard, tap the globe."),
    GestureRow(
      title: "Slide along the space bar",
      detail: "to move the cursor."),
    GestureRow(
      title: "It learns your words",
      detail: "and leans towards them when you glide. They stay on this phone. Switch learning "
        + "off, or forget the words, in the keyboard's settings under Glide."),
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        masthead
        updateCard
          .padding(.top, 16)
        Group {
          heading("Set up")
          stepsCard
          heading("Try it")
          tryField
        }
        Group {
          heading("What to type")
          sheetCard
          heading("On the keys")
          gestureList
        }
        footer
      }
      .padding(.horizontal, 20)
      .padding(.top, 24)
      .padding(.bottom, 28)
      .frame(maxWidth: 560)
      .frame(maxWidth: .infinity)
    }
    .background(c.page.ignoresSafeArea())
    .task {
      await checkForUpdates()
    }
  }

  private var c: PageColors {
    PageColors(dark: colorScheme == .dark)
  }

  private var appVersion: String {
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.7.0"
  }

  private var manualUpdateUrl: URL {
    URL(string: "https://cibu.github.io/varamozhi/update.html?p=ios&v=\(appVersion)")!
  }

  // MARK: - Masthead

  private var masthead: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("വരമൊഴി")
        .font(.custom(AppFonts.sulekha, size: 46, relativeTo: .largeTitle))
        .foregroundStyle(c.ink)
      HStack(alignment: .firstTextBaseline, spacing: 9) {
        Text("Varamozhi Keyboard")
          .font(.custom(AppFonts.serif, size: 17, relativeTo: .headline))
          .foregroundStyle(c.ink)
        Text("v\(appVersion)")
          .font(.custom(AppFonts.mono, size: 13, relativeTo: .footnote))
          .foregroundStyle(c.muted)
      }
    }
    .accessibilityElement(children: .combine)
  }

  // MARK: - Updates

  // The card has the same three lines whatever the check finds, so nothing below it moves when
  // the answer comes in: what does not apply is made invisible, not taken away.
  private var updateCard: some View {
    card {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 10) {
          ZStack {
            ProgressView()
              .controlSize(.small)
              .opacity(isChecking ? 1 : 0)
            Circle()
              .fill(statusColor)
              .frame(width: 10, height: 10)
              .opacity(isChecking ? 0 : 1)
          }
          .frame(width: 20, height: 20)
          Text(statusTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(c.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          Spacer(minLength: 8)
          Button {
            Task { await checkForUpdates() }
          } label: {
            Image(systemName: "arrow.clockwise")
              .font(.subheadline)
              .foregroundStyle(c.muted)
              .frame(width: 32, height: 24)
          }
          .buttonStyle(.plain)
          .opacity(isChecking ? 0 : 1)
          .disabled(isChecking)
          .accessibilityLabel("Check for updates again")
        }
        Text(statusDetail)
          .font(.footnote)
          .foregroundStyle(c.muted)
          .lineLimit(1)
          .padding(.leading, 30)
        HStack(spacing: 12) {
          Link(destination: manualUpdateUrl) {
            linkLabel(isOffline ? "Check for updates" : "Release notes")
          }
          Spacer(minLength: 8)
          Link(destination: downloadUrl ?? manualUpdateUrl) {
            Text(downloadTitle)
              .font(.footnote.weight(.semibold))
              .foregroundStyle(c.onAccent)
              .lineLimit(1)
              .padding(.horizontal, 12)
              .padding(.vertical, 6)
              .background(c.accent)
              .clipShape(Capsule())
          }
          .opacity(downloadUrl == nil ? 0 : 1)
          .allowsHitTesting(downloadUrl != nil)
          .accessibilityHidden(downloadUrl == nil)
        }
        .padding(.leading, 30)
        .padding(.top, 3)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
    }
  }

  private var isChecking: Bool {
    if case .checking = updateState { return true }
    return false
  }

  private var isOffline: Bool {
    if case .offline = updateState { return true }
    return false
  }

  private var downloadUrl: URL? {
    if case .updateAvailable(_, let url, _) = updateState { return url }
    return nil
  }

  private var downloadTitle: String {
    if case .updateAvailable(let latest, _, _) = updateState { return "Download v\(latest)" }
    return "Download"
  }

  private var statusTitle: String {
    switch updateState {
    case .checking:
      return "Checking for updates…"
    case .upToDate:
      return "Up to date"
    case .updateAvailable(let latest, _, _):
      return "v\(latest) is available"
    case .offline:
      return "v\(appVersion) installed"
    }
  }

  private var statusDetail: String {
    switch updateState {
    case .checking:
      return "v\(appVersion) installed"
    case .upToDate(let latest):
      return "v\(latest) is the latest version."
    case .updateAvailable(_, _, let summary):
      return summary.isEmpty ? "You have v\(appVersion)." : summary
    case .offline:
      return "Could not look for a newer version."
    }
  }

  private var statusColor: Color {
    switch updateState {
    case .updateAvailable:
      return c.accent
    case .offline:
      return c.muted
    default:
      return c.ok
    }
  }

  // MARK: - Set up

  private var stepsCard: some View {
    card {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, text in
          if index > 0 {
            hairline
          }
          stepRow(number: index + 1, text: text)
        }
      }
    }
  }

  private func stepRow(number: Int, text: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Text("\(number)")
        .font(.footnote.weight(.bold))
        .foregroundStyle(c.ink)
        .frame(width: 26, height: 26)
        .background(c.soft)
        .clipShape(Circle())
      VStack(alignment: .leading, spacing: 6) {
        mixedText(text, latin: .subheadline, malayalamSize: 16.5, relativeTo: .subheadline)
          .foregroundStyle(c.ink)
          .fixedSize(horizontal: false, vertical: true)
        if number == 1, let url = URL(string: UIApplication.openSettingsURLString) {
          Link(destination: url) {
            linkLabel("Open Settings")
          }
        }
      }
      .padding(.top, 3)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
  }

  // MARK: - Try it

  private var tryField: some View {
    ZStack(alignment: .topLeading) {
      TextEditor(text: $scratchpad)
        .font(.custom(AppFonts.sulekha, size: 20, relativeTo: .body))
        .foregroundColor(c.ink)
        .tint(c.accent)
        .scrollContentBackground(.hidden)
        .frame(minHeight: 96)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
      // The hint stays in place and only turns invisible, so the field never changes size.
      Text("Type malayaaLam…")
        .font(.custom(AppFonts.sulekha, size: 20, relativeTo: .body))
        .foregroundStyle(c.muted)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .opacity(scratchpad.isEmpty ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    .background(c.card)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(c.line, lineWidth: 1)
    )
  }

  // MARK: - What to type

  private var sheetCard: some View {
    card {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(Self.sheetRows.enumerated()), id: \.offset) { index, row in
          if index > 0 {
            hairline
          }
          sheetRow(row)
        }
      }
    }
  }

  private func sheetRow(_ row: SheetRow) -> some View {
    HStack(alignment: .center, spacing: 10) {
      Text(row.keys)
        .font(.custom(AppFonts.mono, size: 14, relativeTo: .subheadline))
        .foregroundStyle(c.muted)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
      Spacer(minLength: 0)
      Text(row.output)
        .font(outputFont(row.output))
        .foregroundStyle(c.ink)
        .lineLimit(1)
        .layoutPriority(1)
    }
    .frame(minHeight: 46)
    .padding(.horizontal, 16)
    .accessibilityElement(children: .combine)
  }

  /// Malayalam is set in Sulekha; anything else (English, emoji) in the system font.
  private func outputFont(_ text: String) -> Font {
    for ch in text {
      if Self.isMalayalam(ch) {
        return Font.custom(AppFonts.sulekha, size: 21, relativeTo: .title3)
      }
    }
    return Font.title3
  }

  // MARK: - On the keys

  private var gestureList: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(Array(Self.gestureRows.enumerated()), id: \.offset) { index, row in
        gestureRow(kind: index, row: row)
      }
    }
    .padding(.top, 4)
  }

  private func gestureRow(kind: Int, row: GestureRow) -> some View {
    HStack(alignment: .top, spacing: 14) {
      gestureIcon(kind)
      VStack(alignment: .leading, spacing: 3) {
        Text(row.title)
          .font(.callout.weight(.semibold))
          .foregroundStyle(c.ink)
          .fixedSize(horizontal: false, vertical: true)
        mixedText(
          row.detail, latin: .subheadline, malayalamSize: 16.5, relativeTo: .subheadline
        )
        .foregroundStyle(c.muted)
        .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }

  private func gestureIcon(_ kind: Int) -> some View {
    ZStack {
      Circle()
        .fill(c.soft)
      GestureGlyph(kind: kind)
        .stroke(c.ink, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
      if kind == 0 {
        Circle()
          .fill(c.accent)
          .frame(width: 5.2, height: 5.2)
          .offset(x: 8.5, y: -4.25)
      } else if kind == 3 {
        Circle()
          .fill(c.accent)
          .frame(width: 6.8, height: 6.8)
      }
    }
    .frame(width: 34, height: 34)
    .accessibilityHidden(true)
  }

  // MARK: - Footer

  private var footer: some View {
    VStack(spacing: 14) {
      Text(
        "The keyboard works fully offline and asks for no full access. Nothing you type leaves "
          + "this phone, and the words it learns stay in the keyboard's own storage. Only this "
          + "page goes online, to check for updates."
      )
      .font(.footnote)
      .foregroundStyle(c.muted)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      Link(destination: Self.guideUrl) {
        HStack(spacing: 6) {
          Text("Typing guide")
            .font(.subheadline.weight(.medium))
          Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
        }
        .foregroundStyle(c.ink)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(c.card)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(c.line, lineWidth: 1))
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 24)
  }

  // MARK: - Pieces

  private func heading(_ title: String) -> some View {
    Text(title)
      .font(.custom(AppFonts.serifBold, size: 14, relativeTo: .footnote))
      .foregroundStyle(c.muted)
      .accessibilityAddTraits(.isHeader)
      .padding(.top, 22)
      .padding(.bottom, 8)
  }

  private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(c.card)
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(c.line, lineWidth: 1)
      )
  }

  private var hairline: some View {
    Rectangle()
      .fill(c.line)
      .frame(height: 1)
      .padding(.horizontal, 14)
  }

  private func linkLabel(_ title: String) -> some View {
    HStack(spacing: 4) {
      Text(title)
        .font(.footnote.weight(.medium))
      Image(systemName: "chevron.right")
        .font(.caption2.weight(.semibold))
    }
    .foregroundStyle(c.ink)
    .lineLimit(1)
  }

  /// Running text whose Malayalam is set in Sulekha, a little larger so that it sits level with
  /// the Latin beside it. Example: in `1#൧ for the keyboard's settings` only ൧ is in Sulekha.
  private func mixedText(
    _ text: String, latin: Font, malayalamSize: CGFloat, relativeTo style: Font.TextStyle
  ) -> Text {
    let malayalamFont = Font.custom(AppFonts.sulekha, size: malayalamSize, relativeTo: style)
    var out = Text(verbatim: "")
    for run in Self.scriptRuns(text) {
      out = out + Text(verbatim: run.text).font(run.malayalam ? malayalamFont : latin)
    }
    return out
  }

  /// Splits text into runs of Malayalam and of everything else. A space goes with the run
  /// before it.
  private static func scriptRuns(_ text: String) -> [(text: String, malayalam: Bool)] {
    var runs: [(text: String, malayalam: Bool)] = []
    var current = ""
    var currentIsMalayalam = false
    for ch in text {
      let malayalam = isMalayalam(ch)
      if current.isEmpty {
        currentIsMalayalam = malayalam
      } else if ch != " " && malayalam != currentIsMalayalam {
        runs.append((text: current, malayalam: currentIsMalayalam))
        current = ""
        currentIsMalayalam = malayalam
      }
      current.append(ch)
    }
    if !current.isEmpty {
      runs.append((text: current, malayalam: currentIsMalayalam))
    }
    return runs
  }

  private static func isMalayalam(_ ch: Character) -> Bool {
    for scalar in ch.unicodeScalars {
      let v = scalar.value
      if (v >= 0x0D00 && v <= 0x0D7F) || v == 0x200C || v == 0x200D {
        return true
      }
    }
    return false
  }

  // MARK: - Update check

  @MainActor
  private func checkForUpdates() async {
    updateState = .checking
    var req = URLRequest(
      url: Self.versionFeedUrl,
      cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: 6
    )
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    do {
      let (data, response) = try await URLSession.shared.data(for: req)
      guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
        updateState = .offline
        return
      }
      let feed = try JSONDecoder().decode(VersionFeed.self, from: data)
      guard let ios = feed.platforms.ios else {
        updateState = .offline
        return
      }
      if Self.compareSemver(appVersion, ios.version) < 0,
         let url = URL(string: ios.url) {
        updateState = .updateAvailable(
          latest: ios.version, downloadUrl: url, summary: ios.summary ?? ""
        )
      } else {
        updateState = .upToDate(latest: ios.version)
      }
    } catch {
      updateState = .offline
    }
  }

  private static func compareSemver(_ a: String, _ b: String) -> Int {
    let pa = parseSemver(a)
    let pb = parseSemver(b)
    for i in 0..<3 where pa[i] != pb[i] {
      return pa[i] < pb[i] ? -1 : 1
    }
    return 0
  }

  private static func parseSemver(_ raw: String) -> [Int] {
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "v", with: "", options: [.anchored, .caseInsensitive])
    let parts = clean.split(separator: ".").prefix(3).map { Int($0) ?? 0 }
    return [
      parts.count > 0 ? parts[0] : 0,
      parts.count > 1 ? parts[1] : 0,
      parts.count > 2 ? parts[2] : 0,
    ]
  }
}
