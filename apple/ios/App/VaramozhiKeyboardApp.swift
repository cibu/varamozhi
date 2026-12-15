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
      detail: "e n t e gives എൻ്റെ. Clear strokes commit automatically; tap Backspace to see "
        + "all choices. Everyday spellings work too: veedu, kandu, taxi."),
    GestureRow(
      title: "Long words, piece by piece",
      detail: "thiru vana ntha pu ram gives തിരുവനന്തപുരം. A stroke after a word joins it: കേരളം "
        + "then il gives കേരളത്തിൽ. The key beside × switches between joining and a new word."),
    GestureRow(
      title: "Flick a key up",
      detail: "for its Shift form: t gives ട്, n gives ൺ, a gives ആ."),
    GestureRow(
      title: "Touch and hold",
      detail: "a letter for more Malayalam letters, 1#൧ for the keyboard's settings (appearance, "
        + "style, size, color, font, and glide), the globe or En key to switch between Malayalam "
        + "and English. To change keyboard, tap the globe."),
    GestureRow(
      title: "Slide along the space bar",
      detail: "to move the cursor."),
    GestureRow(
      title: "It learns how you type",
      detail: "remembering words, word pairs, subwords, and clusters on this phone so glide "
        + "suggestions adapt to you. Switch learning off, or forget everything, under Glide."),
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        masthead
        updateCard
          .padding(.top, 16)
        Group {
          heading("How it works")
          WalkthroughCard(colors: c, dark: colorScheme == .dark)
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
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.9.0"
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

/// Looping walkthrough card showing how the keyboard writes `എൻ്റെ കേരളത്തിൽ സുഖം ആണ്` using
/// glide auto-accept, glide space and sandhi picks, short press, long press, and upward flick.
/// Driven directly by `TimelineView` so it animates reliably on every iPhone.
private struct WalkthroughCard: View {
  let colors: PageColors
  let dark: Bool

  @State private var startDate = Date()

  private enum Kind {
    case glideAuto, glidePick, tap, longPress, flickUp
  }

  private struct Step {
    let kind: Kind
    let badge: String
    let keys: String
    let offers: [String]
    let pickIndex: Int
    let textAfter: String
    let sandhiIcon: Bool
  }

  private enum SubPhase {
    case idle, act, lift, offer, pick, rest, end, fade
  }

  private static let steps: [Step] = [
    Step(kind: .glideAuto, badge: "Glide · auto-accept", keys: "ente", offers: [], pickIndex: 0, textAfter: "എൻ്റെ", sandhiIcon: false),
    Step(kind: .glidePick, badge: "Glide · space", keys: "keralam", offers: ["കേരളം", "കേരള", "കേരളാ"], pickIndex: 0, textAfter: "എൻ്റെ കേരളം", sandhiIcon: false),
    Step(kind: .glidePick, badge: "Glide · sandhi", keys: "il", offers: ["\u{2026}ത്തിൽ", "\u{2026}ിൽ", "\u{2026}യിൽ"], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ", sandhiIcon: true),
    Step(kind: .tap, badge: "Short press", keys: "s", offers: [], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ സ്", sandhiIcon: false),
    Step(kind: .tap, badge: "Short press", keys: "u", offers: [], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ സു", sandhiIcon: false),
    Step(kind: .longPress, badge: "Long press", keys: "k", offers: ["ക", "ക്ക", "ഖ", "ക്ഷ", "ക്ര", "ക്ല"], pickIndex: 2, textAfter: "എൻ്റെ കേരളത്തിൽ സുഖ", sandhiIcon: false),
    Step(kind: .tap, badge: "Short press", keys: "m", offers: [], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ സുഖം", sandhiIcon: false),
    Step(kind: .flickUp, badge: "Flick up", keys: "a", offers: ["A"], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ സുഖം ആ", sandhiIcon: false),
    Step(kind: .flickUp, badge: "Flick up", keys: "n", offers: ["N"], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ സുഖം ആൺ", sandhiIcon: false),
    Step(kind: .tap, badge: "Short press ്", keys: "q", offers: [], pickIndex: 0, textAfter: "എൻ്റെ കേരളത്തിൽ സുഖം ആണ്", sandhiIcon: false),
  ]

  private static let startSec = 0.65
  private static let glideKeySec = 0.27
  private static let liftSec = 0.22
  private static let offerSec = 0.56
  private static let tapPickSec = 0.28
  private static let autoCommitSec = 0.46
  private static let tapPressSec = 0.24
  private static let holdSec = 0.42
  private static let flickSec = 0.42
  private static let restSec = 0.32
  private static let endSec = 2.50
  private static let fadeSec = 0.38

  private static let qwertyRows: [[String]] = [
    ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
    ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
    ["z", "x", "c", "v", "b", "n", "m"],
  ]

  private static func spans(for step: Step) -> [Double] {
    switch step.kind {
    case .glideAuto:
      return [Double(max(1, step.keys.count - 1)) * glideKeySec, autoCommitSec, 0, 0, restSec]
    case .glidePick:
      return [Double(max(1, step.keys.count - 1)) * glideKeySec, liftSec, offerSec, tapPickSec, restSec]
    case .longPress:
      return [holdSec, 0, offerSec, tapPickSec, restSec]
    case .flickUp:
      return [flickSec, 0, 0, 0, restSec]
    case .tap:
      return [tapPressSec, 0, 0, 0, restSec]
    }
  }

  private static let totalSec: Double = {
    var total = startSec + endSec + fadeSec
    for step in steps {
      for s in spans(for: step) { total += s }
    }
    return total
  }()

  private struct FrameState {
    let phase: SubPhase
    let stepIdx: Int
    let progress: Double
    let text: String
  }

  private static func locate(_ elapsed: Double) -> FrameState {
    let mod = elapsed.truncatingRemainder(dividingBy: totalSec)
    var t = mod < 0 ? mod + totalSec : mod
    if t < startSec {
      return FrameState(phase: .idle, stepIdx: 0, progress: t / startSec, text: "")
    }
    t -= startSec
    let phases: [SubPhase] = [.act, .lift, .offer, .pick, .rest]
    for (i, step) in steps.enumerated() {
      let before = i == 0 ? "" : steps[i - 1].textAfter
      let sp = spans(for: step)
      for p in 0..<sp.count where sp[p] > 0 {
        if t < sp[p] {
          let ph = phases[p]
          let prog = t / sp[p]
          let committed =
            ph == .rest
            || (step.kind == .glideAuto && ph == .lift && prog >= 0.35)
            || ((step.kind == .glidePick || step.kind == .longPress) && ph == .pick && prog >= 0.5)
            || ((step.kind == .tap || step.kind == .flickUp) && ph == .act && prog >= 0.72)
          return FrameState(phase: ph, stepIdx: i, progress: prog, text: committed ? step.textAfter : before)
        }
        t -= sp[p]
      }
    }
    let lastText = steps[steps.count - 1].textAfter
    if t < endSec {
      return FrameState(phase: .end, stepIdx: steps.count - 1, progress: t / endSec, text: lastText)
    }
    return FrameState(phase: .fade, stepIdx: steps.count - 1, progress: min(1, (t - endSec) / fadeSec), text: lastText)
  }

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
      let elapsed = timeline.date.timeIntervalSince(startDate)
      let frame = Self.locate(elapsed)
      let step = Self.steps[frame.stepIdx]
      let lineOpacity = frame.phase == .fade ? max(0, 1 - frame.progress) : 1
      let badgeText =
        (frame.phase == .idle || frame.phase == .end || frame.phase == .fade)
        ? "Glide · Tap · Long press · Flick"
        : step.badge
      let caretOn = Int(elapsed / 0.53) % 2 == 0 || frame.phase == .pick

      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 6) {
          Text(badgeText)
            .font(.caption.weight(.semibold))
            .foregroundStyle(colors.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(colors.soft)
            .clipShape(Capsule())
            .opacity(lineOpacity)
          HStack(spacing: 2) {
            Text(frame.text.isEmpty ? " " : frame.text)
              .font(.custom(AppFonts.sulekha, size: 21))
              .foregroundStyle(colors.ink)
              .lineLimit(1)
              .minimumScaleFactor(0.65)
            Rectangle()
              .fill(colors.accent)
              .frame(width: 2, height: 22)
              .opacity(caretOn ? lineOpacity : 0)
            Spacer(minLength: 0)
          }
          .opacity(lineOpacity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.card)

        Rectangle().fill(colors.line).frame(height: 1)

        Canvas { ctx, size in
          drawKeyboard(in: &ctx, size: size, frame: frame, step: step)
        }
        .frame(height: 164)
        .background(trayColor)
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(colors.line, lineWidth: 1)
      )
    }
    .onTapGesture {
      startDate = Date()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animated keyboard walkthrough writing എൻ്റെ കേരളത്തിൽ സുഖം ആണ്")
  }

  private var trayColor: Color {
    dark ? Color(red: 0.10, green: 0.13, blue: 0.19) : Color(red: 0.94, green: 0.91, blue: 0.86)
  }

  private var keyColor: Color {
    dark ? Color(red: 0.17, green: 0.22, blue: 0.31) : Color.white
  }

  private var specialKeyColor: Color {
    dark ? Color(red: 0.14, green: 0.18, blue: 0.26) : Color(red: 0.89, green: 0.85, blue: 0.79)
  }

  private var accentBg: Color {
    colors.accent
  }

  private func keyCenter(_ ch: Character, in size: CGSize) -> CGPoint {
    let padX: CGFloat = 6
    let padY: CGFloat = 6
    let gapX: CGFloat = 4
    let gapY: CGFloat = 6
    let rowH = (size.height - 2 * padY - 3 * gapY) / 4
    let unitW = (size.width - 2 * padX - 9 * gapX) / 10
    let target = String(ch).lowercased()
    let rowOffsets: [CGFloat] = [0, 0.5, 1.5]
    for (r, row) in Self.qwertyRows.enumerated() {
      if let col = row.firstIndex(of: target) {
        let x = padX + (rowOffsets[r] + CGFloat(col)) * (unitW + gapX) + unitW / 2
        let y = padY + CGFloat(r) * (rowH + gapY) + rowH / 2
        return CGPoint(x: x, y: y)
      }
    }
    return CGPoint(x: size.width / 2, y: size.height / 2)
  }

  private func drawKeyboard(
    in ctx: inout GraphicsContext, size: CGSize, frame: FrameState, step: Step
  ) {
    let padX: CGFloat = 6
    let padY: CGFloat = 6
    let gapX: CGFloat = 4
    let gapY: CGFloat = 6
    let rowH = (size.height - 2 * padY - 3 * gapY) / 4
    let unitW = (size.width - 2 * padX - 9 * gapX) / 10
    let rowOffsets: [CGFloat] = [0, 0.5, 1.5]

    let pressedKey: String? = {
      if (step.kind == .tap || step.kind == .longPress || step.kind == .flickUp) && frame.phase == .act {
        return step.keys
      }
      return nil
    }()

    // Draw QWERTY rows
    for (r, row) in Self.qwertyRows.enumerated() {
      for (c, label) in row.enumerated() {
        let x = padX + (rowOffsets[r] + CGFloat(c)) * (unitW + gapX)
        let y = padY + CGFloat(r) * (rowH + gapY)
        let rect = CGRect(x: x, y: y, width: unitW, height: rowH)
        let capD = min(unitW, rowH)
        let cap = CGRect(x: rect.midX - capD / 2, y: rect.midY - capD / 2, width: capD, height: capD)
        let isHit = pressedKey == label
        let bg = isHit ? accentBg : keyColor
        ctx.fill(Path(ellipseIn: cap), with: .color(bg))
        let ink = isHit ? colors.onAccent : colors.ink
        let glyph = label == "q" ? "q" : label
        ctx.draw(
          Text(glyph).font(.custom(AppFonts.mono, size: 13)).foregroundColor(ink),
          at: CGPoint(x: cap.midX, y: cap.midY))
      }
    }

    // Bottom row: 1#൧, space (വരമൊഴി), enter
    let y3 = padY + 3 * (rowH + gapY)
    let leftW = unitW * 1.8
    let rightW = unitW * 1.8
    let spaceW = size.width - 2 * padX - leftW - rightW - 2 * gapX
    let symRect = CGRect(x: padX, y: y3, width: leftW, height: rowH)
    let spaceRect = CGRect(x: symRect.maxX + gapX, y: y3, width: spaceW, height: rowH)
    let enterRect = CGRect(x: spaceRect.maxX + gapX, y: y3, width: rightW, height: rowH)
    ctx.fill(Path(roundedRect: symRect, cornerRadius: rowH / 2), with: .color(specialKeyColor))
    ctx.fill(Path(roundedRect: spaceRect, cornerRadius: rowH / 2), with: .color(keyColor))
    ctx.fill(Path(roundedRect: enterRect, cornerRadius: rowH / 2), with: .color(accentBg))
    ctx.draw(
      Text("1#൧").font(.custom(AppFonts.sulekha, size: 11)).foregroundColor(colors.ink),
      at: CGPoint(x: symRect.midX, y: symRect.midY))
    ctx.draw(
      Text("വരമൊഴി").font(.custom(AppFonts.sulekha, size: 12)).foregroundColor(colors.muted),
      at: CGPoint(x: spaceRect.midX, y: spaceRect.midY))
    ctx.draw(
      Text("↵").font(.system(size: 13, weight: .bold)).foregroundColor(colors.onAccent),
      at: CGPoint(x: enterRect.midX, y: enterRect.midY))

    // Gesture overlays
    if (step.kind == .glideAuto || step.kind == .glidePick) && (frame.phase == .act || frame.phase == .lift) {
      drawGlideOverlay(in: &ctx, size: size, frame: frame, step: step, spaceRect: spaceRect)
    } else if (step.kind == .glidePick || step.kind == .longPress) && (frame.phase == .offer || frame.phase == .pick) {
      drawOffersOverlay(in: &ctx, size: size, frame: frame, step: step)
    } else if step.kind == .tap && frame.phase == .act, let ch = step.keys.first {
      let pt = keyCenter(ch, in: size)
      drawFinger(in: &ctx, at: pt, scale: 1.0 - 0.15 * frame.progress)
    } else if step.kind == .longPress && frame.phase == .act, let ch = step.keys.first {
      let pt = keyCenter(ch, in: size)
      let r: CGFloat = 14 + CGFloat(frame.progress) * 10
      ctx.stroke(
        Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
        with: .color(accentBg.opacity(0.85 - 0.35 * frame.progress)),
        lineWidth: 2.5)
      drawFinger(in: &ctx, at: pt, scale: 1.0)
    } else if step.kind == .flickUp && frame.phase == .act, let ch = step.keys.first {
      let start = keyCenter(ch, in: size)
      let lift = CGFloat(min(1, frame.progress / 0.72)) * 28
      let cur = CGPoint(x: start.x, y: start.y - lift)
      var arrow = Path()
      arrow.move(to: start)
      arrow.addLine(to: cur)
      ctx.stroke(arrow, with: .color(accentBg), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
      drawFinger(in: &ctx, at: cur, scale: 0.92)
      if let capLetter = step.offers.first {
        let badgeW: CGFloat = 34
        let badgeH: CGFloat = 24
        let bx = max(8, min(size.width - badgeW - 8, start.x - badgeW / 2))
        let by = max(4, cur.y - badgeH - 12)
        let box = CGRect(x: bx, y: by, width: badgeW, height: badgeH)
        ctx.fill(Path(roundedRect: box, cornerRadius: 8), with: .color(accentBg))
        ctx.draw(
          Text(capLetter).font(.custom(AppFonts.mono, size: 14).weight(.bold)).foregroundColor(colors.onAccent),
          at: CGPoint(x: box.midX, y: box.midY))
      }
    }
  }

  private func drawGlideOverlay(
    in ctx: inout GraphicsContext, size: CGSize, frame: FrameState, step: Step, spaceRect: CGRect
  ) {
    let chars = Array(step.keys)
    let pts = chars.map { keyCenter($0, in: size) }
    guard pts.count >= 2 else { return }
    let segCount = pts.count - 1
    let rawT = frame.phase == .act ? frame.progress : 1.0
    let scaled = rawT * Double(segCount)
    let whole = min(segCount - 1, Int(scaled))
    let frac = min(1.0, scaled - Double(whole))
    let curX = pts[whole].x + (pts[whole + 1].x - pts[whole].x) * CGFloat(frac)
    let curY = pts[whole].y + (pts[whole + 1].y - pts[whole].y) * CGFloat(frac)
    let cur = CGPoint(x: curX, y: curY)

    let trailAlpha = frame.phase == .lift ? max(0, 1 - frame.progress) : 0.9
    var trail = Path()
    trail.move(to: pts[0])
    if whole >= 1 {
      for i in 1...whole {
        trail.addLine(to: pts[i])
      }
    }
    trail.addLine(to: cur)
    ctx.stroke(
      trail,
      with: .color(accentBg.opacity(trailAlpha)),
      style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))

    if frame.phase == .act {
      drawFinger(in: &ctx, at: cur, scale: 1.0)
    }

    // Floating Latin letters preview pill over space row
    let shownCount = min(chars.count, whole + 2)
    let letters = String(chars.prefix(shownCount))
    let pillW = min(size.width - 24, max(42, CGFloat(letters.count) * 11 + 22))
    let pillH: CGFloat = 26
    let pill = CGRect(
      x: (size.width - pillW) / 2,
      y: spaceRect.midY - pillH / 2,
      width: pillW,
      height: pillH)
    let pillAlpha = frame.phase == .lift ? max(0, 1 - frame.progress) : 1.0
    ctx.fill(Path(roundedRect: pill, cornerRadius: pillH / 2), with: .color(accentBg.opacity(pillAlpha)))
    ctx.draw(
      Text(letters)
        .font(.custom(AppFonts.mono, size: 14).weight(.bold))
        .foregroundColor(colors.onAccent.opacity(pillAlpha)),
      at: CGPoint(x: pill.midX, y: pill.midY))
  }

  private func drawOffersOverlay(
    in ctx: inout GraphicsContext, size: CGSize, frame: FrameState, step: Step
  ) {
    let overlayRect = CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 8)
    ctx.fill(Path(roundedRect: overlayRect, cornerRadius: 10), with: .color(trayColor.opacity(0.96)))

    let offers = step.offers
    guard !offers.isEmpty else { return }
    let pad: CGFloat = 10
    let gap: CGFloat = 6
    let tileH: CGFloat = 44
    let tileW = (size.width - 2 * pad - CGFloat(offers.count - 1) * gap) / CGFloat(offers.count)
    let topY = (size.height - tileH) / 2 - 10
    var pickCenter = CGPoint(x: size.width / 2, y: topY + tileH / 2)

    for (i, item) in offers.enumerated() {
      let tile = CGRect(x: pad + CGFloat(i) * (tileW + gap), y: topY, width: tileW, height: tileH)
      let chosen = (i == step.pickIndex && frame.phase == .pick)
      let shade = Double(i) / Double(max(1, offers.count))
      let tileBg = chosen
        ? accentBg
        : (dark
          ? Color(red: 0.22 - 0.05 * shade, green: 0.28 - 0.05 * shade, blue: 0.39 - 0.05 * shade)
          : Color(red: 0.99 - 0.06 * shade, green: 0.96 - 0.06 * shade, blue: 0.91 - 0.06 * shade))
      ctx.fill(Path(roundedRect: tile, cornerRadius: 10), with: .color(tileBg))
      let ink = chosen ? colors.onAccent : colors.ink
      ctx.draw(
        Text(item).font(.custom(AppFonts.sulekha, size: offers.count > 4 ? 17 : 15)).foregroundColor(ink),
        at: CGPoint(x: tile.midX, y: tile.midY))
      if i == step.pickIndex {
        pickCenter = CGPoint(x: tile.midX, y: tile.midY)
      }
    }

    let hint = step.kind == .longPress
      ? "Tap any letter or × to cancel"
      : (step.sandhiIcon ? "Sandhi join · tap mode key for space" : "New word · tap mode key for sandhi")
    ctx.draw(
      Text(hint).font(.caption2).foregroundColor(colors.muted),
      at: CGPoint(x: size.width / 2, y: size.height - 20))

    if frame.phase == .pick {
      drawFinger(in: &ctx, at: pickCenter, scale: 1.0 - 0.14 * frame.progress)
    }
  }

  private func drawFinger(in ctx: inout GraphicsContext, at pt: CGPoint, scale: CGFloat) {
    let r: CGFloat = 11 * scale
    let outer = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
    ctx.fill(Path(ellipseIn: outer), with: .color(accentBg.opacity(0.32)))
    let innerR = r * 0.56
    let inner = CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2)
    ctx.fill(Path(ellipseIn: inner), with: .color(accentBg))
  }
}
