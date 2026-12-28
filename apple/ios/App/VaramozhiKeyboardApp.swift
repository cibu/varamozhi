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

/// Fonts registered directly inside the container app target via CoreText so Sulekha renders
/// Malayalam conjuncts (`kra`, `k`ra`, `k-ra`, `k_ra`) cleanly without depending on
/// `KeyboardExtension/` files.
private enum AppFonts {
  static let sulekha = "Sulekha"
  static let mono = "Inconsolata-Regular"
  static let monoBold = "Inconsolata-Bold"
  static let sans = "NotoSans-Regular"
  static let sansBold = "NotoSans-Bold"
  static let serif = "Georgia"
  static let serifBold = "Georgia-Bold"

  private static let bundledFiles = [
    "Sulekha-Regular",
    "Inconsolata-Regular",
    "Inconsolata-Bold",
    "NotoSans-Regular",
    "NotoSans-Bold",
  ]

  static func register() {
    for name in bundledFiles {
      let url =
        Bundle.main.url(forResource: name, withExtension: "ttf")
        ?? Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
      if let url {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }
}

/// Warm paper and navy ink by day, deep navy and cream at night, matching Android `SetupActivity`.
private struct PageColors {
  let page: Color
  let card: Color
  let line: Color
  let ink: Color
  let muted: Color
  let accent: Color
  let onAccent: Color
  let primary: Color
  let onPrimary: Color
  let ok: Color
  let soft: Color

  init(dark: Bool) {
    page = Self.rgb(dark ? 0x141923 : 0xFAF7F2)
    card = Self.rgb(dark ? 0x1D2535 : 0xFFFFFF)
    line = Self.rgb(dark ? 0x2D384D : 0xE4DDD0)
    ink = Self.rgb(dark ? 0xF4F1EA : 0x16213A)
    muted = Self.rgb(dark ? 0x98A4B8 : 0x5B6577)
    accent = Self.rgb(0xE09F3E)
    onAccent = Self.rgb(0x16213A)
    primary = Self.rgb(dark ? 0xE09F3E : 0x16213A)
    onPrimary = Self.rgb(dark ? 0x16213A : 0xFAF7F2)
    ok = Self.rgb(dark ? 0x5EC4B6 : 0x2A9D8F)
    soft = Self.rgb(dark ? 0x263348 : 0xF3ECE0)
  }

  private static func rgb(_ hex: UInt32) -> Color {
    let red = Double((hex >> 16) & 0xFF) / 255.0
    let green = Double((hex >> 8) & 0xFF) / 255.0
    let blue = Double(hex & 0xFF) / 255.0
    return Color(red: red, green: green, blue: blue)
  }
}

private enum UpdateState {
  case checking
  case upToDate(latest: String, latestBuild: Int?)
  case updateAvailable(latest: String, latestBuild: Int?, downloadUrl: URL, summary: String)
  case offline
}

private struct VersionFeed: Decodable {
  struct PlatformInfo: Decodable {
    let version: String
    let build: Int?
    let url: String
    let summary: String?
  }
  struct Platforms: Decodable {
    let ios: PlatformInfo?
  }
  let platforms: Platforms
}

private struct SheetRow: Identifiable {
  let id: Int
  let keys: String
  let output: String
}

private struct SetupStepItem: Identifiable {
  let id: Int
  let title: String
  let detail: String
  let showSettingsLink: Bool
}

private struct PracticePreset: Identifiable {
  let id: String
  let label: String
  let text: String
}

/// Try-it-first onboarding page matching Android `SetupActivity.java`:
/// 1. Brand header (`വ` Sulekha badge, `Varamozhi Keyboard`, `v2.0.0`, 100% offline note) + update card.
/// 2. Interactive "Try Varamozhi Keyboard" sandbox text field near the top.
/// 3. Interactive 17 Things to Try animated SwiftUI walkthrough reel.
/// 4. Clear 4-step iPhone/iPad setup guide (zero Full Access needed, built-in iOS dictation note).
/// 5. Mozhi quick-reference cheat sheet rendered in Sulekha.
struct ContentView: View {
  @Environment(\.colorScheme) private var colorScheme
  @State private var scratchpad = ""
  @State private var updateState: UpdateState = .checking
  @FocusState private var tryFieldFocused: Bool

  private static let versionFeedUrl = URL(string: "https://cibu.github.io/varamozhi/version.json")!
  private static let guideUrl = URL(string: "https://cibu.github.io/varamozhi/#guide")!

  private static let practicePresets: [PracticePreset] = [
    PracticePreset(id: "join", label: "Join: കേരളം", text: "കേരളം"),
    PracticePreset(id: "flip", label: "Flip: njan varam", text: "njan varam"),
    PracticePreset(id: "edit", label: "Edit: സനിൽ", text: "സനിൽ"),
  ]

  private static let setupSteps: [SetupStepItem] = [
    SetupStepItem(
      id: 1,
      title: "Open Keyboard Settings",
      detail: "Go to Settings, then General, Keyboard, Keyboards on your iPhone or iPad.",
      showSettingsLink: true
    ),
    SetupStepItem(
      id: 2,
      title: "Add Malayalam (Mozhi)",
      detail: "Tap Add New Keyboard… and select Varamozhi Keyboard.",
      showSettingsLink: false
    ),
    SetupStepItem(
      id: 3,
      title: "No Full Access needed",
      detail: "Leave Allow Full Access off. Typing, glide, bilingual suggestions, learning, and offline handwriting all run 100% on this device.",
      showSettingsLink: false
    ),
    SetupStepItem(
      id: 4,
      title: "Switch with the globe key",
      detail: "Tap the globe in any app to pick Malayalam (Mozhi). Use iOS's built-in dictation button for voice, and hold 1#൧ anytime to open Customize.",
      showSettingsLink: false
    ),
  ]

  // The four forms of ക with ര are why the page is set in Sulekha. Joiners are explicit escapes:
  // ക്ര, ക + ZWNJ + ് + ര, ക + ് + ZWNJ + ര, ക + ZWJ + ് + ര.
  private static let sheetRows: [SheetRow] = [
    SheetRow(id: 0, keys: "malayalam", output: "മലയാളം"),
    SheetRow(id: 1, keys: "njan · veedu", output: "ഞാൻ · വീട്"),
    SheetRow(id: 2, keys: "school · phone", output: "സ്കൂൾ · ഫോൺ"),
    SheetRow(id: 3, keys: "hello · thanks", output: "hello · thanks"),
    SheetRow(id: 4, keys: "kari · karri", output: "കരി · കറി"),
    SheetRow(id: 5, keys: "avan · avan`", output: "അവൻ · അവന്"),
    SheetRow(
      id: 6,
      keys: "kra · k`ra",
      output: "\u{0D15}\u{0D4D}\u{0D30} · \u{0D15}\u{200C}\u{0D4D}\u{0D30}"
    ),
    SheetRow(
      id: 7,
      keys: "k-ra · k_ra",
      output: "\u{0D15}\u{0D4D}\u{200C}\u{0D30} · \u{0D15}\u{200D}\u{0D4D}\u{0D30}"
    ),
    SheetRow(id: 8, keys: "1# · na#", output: "൧ · ഩ"),
    SheetRow(id: 9, keys: "\\English", output: "English"),
    SheetRow(id: 10, keys: ":flame · :heart", output: "\u{1F525} · \u{2764}\u{FE0F}"),
    SheetRow(id: 11, keys: "malayaaLam", output: "മലയാളം (Mozhi)"),
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        brandHeader
        updateCard
          .padding(.top, 14)

        heading("Try Varamozhi Keyboard")
        trySandboxCard

        heading("17 Things to Try")
        WalkthroughReelCard(
          colors: c,
          dark: colorScheme == .dark,
          onPractice: { sample in
            if !sample.isEmpty {
              scratchpad = sample
            }
            tryFieldFocused = true
          }
        )

        heading("Set up on iPhone & iPad")
        stepsCard

        heading("What to type")
        sheetCard

        footer
      }
      .padding(.horizontal, 18)
      .padding(.top, 20)
      .padding(.bottom, 32)
      .frame(maxWidth: 580)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively)
    .background(c.page.ignoresSafeArea())
    .task {
      await checkForUpdates()
    }
  }

  private var c: PageColors {
    PageColors(dark: colorScheme == .dark)
  }

  private var appVersion: String {
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
  }

  private var appBuild: Int {
    Int((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "16") ?? 16
  }

  private var manualUpdateUrl: URL {
    URL(string: "https://cibu.github.io/varamozhi/update.html?p=ios&v=\(appVersion)")!
  }

  // MARK: - Brand Header

  private var brandHeader: some View {
    HStack(alignment: .center, spacing: 14) {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(c.primary)
          .frame(width: 56, height: 56)
        Text("വ")
          .font(.custom(AppFonts.sulekha, size: 34))
          .foregroundStyle(c.onPrimary)
      }
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("Varamozhi Keyboard")
            .font(.custom(AppFonts.serifBold, size: 20, relativeTo: .title3))
            .foregroundStyle(c.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          Text("v\(appVersion)")
            .font(.custom(AppFonts.monoBold, size: 12.5, relativeTo: .footnote))
            .foregroundStyle(c.muted)
        }
        HStack(spacing: 6) {
          Circle()
            .fill(c.ok)
            .frame(width: 7, height: 7)
          Text("100% offline · No Full Access needed · build \(appBuild)")
            .font(.caption)
            .foregroundStyle(c.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.78)
        }
      }
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Varamozhi Keyboard version \(appVersion), build \(appBuild), 100 percent offline, no Full Access needed")
  }

  // MARK: - Automatic Update Card

  // Fixed three-row height so nothing below shifts when the check settles.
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
              .frame(width: 9, height: 9)
              .opacity(isChecking ? 0 : 1)
          }
          .frame(width: 18, height: 18)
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
              .frame(width: 30, height: 24)
          }
          .buttonStyle(.plain)
          .opacity(isChecking ? 0 : 1)
          .allowsHitTesting(!isChecking)
          .accessibilityLabel("Check for updates again")
        }
        Text(statusDetail)
          .font(.footnote)
          .foregroundStyle(c.muted)
          .lineLimit(1)
          .padding(.leading, 28)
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
              .padding(.vertical, 5)
              .background(c.accent)
              .clipShape(Capsule())
          }
          .opacity(downloadUrl == nil ? 0 : 1)
          .allowsHitTesting(downloadUrl != nil)
          .accessibilityHidden(downloadUrl == nil)
        }
        .padding(.leading, 28)
        .padding(.top, 2)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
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
    if case .updateAvailable(_, _, let url, _) = updateState { return url }
    return nil
  }

  private var downloadTitle: String {
    if case .updateAvailable(let latest, _, _, _) = updateState { return "Download v\(latest)" }
    return "Download"
  }

  private var statusTitle: String {
    switch updateState {
    case .checking:
      return "Checking for updates…"
    case .upToDate:
      return "Up to date"
    case .updateAvailable(let latest, let latestBuild, _, _):
      if let b = latestBuild, latest == appVersion {
        return "v\(latest) (build \(b)) is available"
      }
      return "v\(latest) is available"
    case .offline:
      return "v\(appVersion) installed"
    }
  }

  private var statusDetail: String {
    switch updateState {
    case .checking:
      return "v\(appVersion) (build \(appBuild)) installed"
    case .upToDate(let latest, _):
      return "v\(latest) (build \(appBuild)) is the latest iOS release."
    case .updateAvailable(_, _, _, let summary):
      return summary.isEmpty ? "You have v\(appVersion) (build \(appBuild))." : summary
    case .offline:
      return "Offline: keyboard works fully without internet."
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

  // MARK: - Try Sandbox (Try-It-First)

  private var trySandboxCard: some View {
    card {
      VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .topLeading) {
          TextEditor(text: $scratchpad)
            .focused($tryFieldFocused)
            .font(.custom(AppFonts.sulekha, size: 20, relativeTo: .body))
            .foregroundColor(c.ink)
            .tint(c.accent)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 88, maxHeight: 140)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
          // Placeholder stays in place and toggles opacity so the box never shifts.
          Text("Tap here, switch to Malayalam (Mozhi), and type, glide, or handwrite…")
            .font(.subheadline)
            .foregroundStyle(c.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .opacity(scratchpad.isEmpty ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        hairline

        HStack(spacing: 8) {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              ForEach(Self.practicePresets) { preset in
                Button {
                  scratchpad = preset.text
                  tryFieldFocused = true
                } label: {
                  MixedScriptText(
                    preset.label,
                    latinFont: .caption.weight(.medium),
                    mlSize: 13.5,
                    color: c.ink
                  )
                  .padding(.horizontal, 10)
                  .padding(.vertical, 5)
                  .background(c.soft)
                  .clipShape(Capsule())
                }
                .buttonStyle(.plain)
              }
            }
          }
          // Hidden (not dimmed) when empty while reserving its horizontal slot.
          Button {
            scratchpad = ""
          } label: {
            Text("Clear")
              .font(.caption.weight(.semibold))
              .foregroundStyle(c.muted)
              .padding(.horizontal, 9)
              .padding(.vertical, 5)
              .background(c.soft)
              .clipShape(Capsule())
          }
          .buttonStyle(.plain)
          .opacity(scratchpad.isEmpty ? 0 : 1)
          .allowsHitTesting(!scratchpad.isEmpty)
          .accessibilityHidden(scratchpad.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
      }
    }
  }

  // MARK: - 4-Step iPhone / iPad Setup Guide

  private var stepsCard: some View {
    card {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(Self.setupSteps.enumerated()), id: \.element.id) { index, step in
          if index > 0 {
            hairline
          }
          HStack(alignment: .top, spacing: 12) {
            Text("\(step.id)")
              .font(.footnote.weight(.bold))
              .foregroundStyle(step.id == 3 ? c.onAccent : c.ink)
              .frame(width: 26, height: 26)
              .background(step.id == 3 ? c.ok.opacity(0.24) : c.soft)
              .clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
              Text(step.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(c.ink)
              MixedScriptText(step.detail, latinFont: .footnote, mlSize: 15, color: c.muted)
                .fixedSize(horizontal: false, vertical: true)
              if step.showSettingsLink, let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) {
                  linkLabel("Open Settings")
                }
                .padding(.top, 2)
              }
            }
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
        }
      }
    }
  }

  // MARK: - Mozhi Cheat Sheet (Sulekha)

  private var sheetCard: some View {
    card {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(Self.sheetRows.enumerated()), id: \.element.id) { index, row in
          if index > 0 {
            hairline
          }
          HStack(alignment: .center, spacing: 10) {
            Text(row.keys)
              .font(.custom(AppFonts.mono, size: 14, relativeTo: .subheadline))
              .foregroundStyle(c.muted)
              .lineLimit(1)
              .minimumScaleFactor(0.72)
            Spacer(minLength: 0)
            MixedScriptText(row.output, latinFont: .subheadline, mlSize: 21, color: c.ink)
              .lineLimit(1)
              .minimumScaleFactor(0.78)
              .layoutPriority(1)
          }
          .frame(minHeight: 44)
          .padding(.horizontal, 15)
          .accessibilityElement(children: .combine)
        }
      }
    }
  }

  // MARK: - Footer

  private var footer: some View {
    VStack(spacing: 14) {
      Text(
        "The keyboard runs 100% offline with zero Full Access. Nothing you type leaves this device, "
          + "and learned words stay inside the keyboard's own private storage. Use iOS's built-in "
          + "dictation button for voice. Only this app page connects online to check for updates."
      )
      .font(.footnote)
      .foregroundStyle(c.muted)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      Link(destination: Self.guideUrl) {
        HStack(spacing: 6) {
          Text("Full typing guide")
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
    .padding(.top, 22)
  }

  // MARK: - Reusable Layout Pieces

  private func heading(_ title: String) -> some View {
    Text(title)
      .font(.custom(AppFonts.serifBold, size: 14, relativeTo: .footnote))
      .foregroundStyle(c.muted)
      .accessibilityAddTraits(.isHeader)
      .padding(.top, 20)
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

  // MARK: - Update Check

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
      let cmp = Self.compareSemver(appVersion, ios.version)
      let newerBuild = cmp == 0 && (ios.build ?? 0) > appBuild
      if (cmp < 0 || newerBuild), let url = URL(string: ios.url) {
        updateState = .updateAvailable(
          latest: ios.version,
          latestBuild: ios.build,
          downloadUrl: url,
          summary: ios.summary ?? ""
        )
      } else {
        updateState = .upToDate(latest: ios.version, latestBuild: ios.build)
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
    let clean = raw
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "v", with: "", options: [.anchored, .caseInsensitive])
    let parts = clean.split(separator: ".").prefix(3).map { Int($0) ?? 0 }
    return [
      parts.count > 0 ? parts[0] : 0,
      parts.count > 1 ? parts[1] : 0,
      parts.count > 2 ? parts[2] : 0,
    ]
  }
}

/// Renders running prose with Malayalam spans in Sulekha and Latin/symbol spans in the caller font.
private struct MixedScriptText: View {
  let text: String
  let latinFont: Font
  let mlSize: CGFloat
  let color: Color

  init(_ text: String, latinFont: Font, mlSize: CGFloat, color: Color) {
    self.text = text
    self.latinFont = latinFont
    self.mlSize = mlSize
    self.color = color
  }

  var body: some View {
    builtText.foregroundStyle(color)
  }

  private var builtText: Text {
    let mlFont = Font.custom(AppFonts.sulekha, size: mlSize)
    var out = Text(verbatim: "")
    for run in Self.scriptRuns(text) {
      out = out + Text(verbatim: run.text).font(run.malayalam ? mlFont : latinFont)
    }
    return out
  }

  private static func scriptRuns(_ text: String) -> [(text: String, malayalam: Bool)] {
    var runs: [(text: String, malayalam: Bool)] = []
    var current = ""
    var currentIsMl = false
    for ch in text {
      let ml = isMalayalam(ch)
      if current.isEmpty {
        currentIsMl = ml
      } else if ch != " " && ml != currentIsMl {
        runs.append((text: current, malayalam: currentIsMl))
        current = ""
        currentIsMl = ml
      }
      current.append(ch)
    }
    if !current.isEmpty {
      runs.append((text: current, malayalam: currentIsMl))
    }
    return runs
  }

  private static func isMalayalam(_ ch: Character) -> Bool {
    for sc in ch.unicodeScalars {
      let v = sc.value
      if (v >= 0x0D00 && v <= 0x0D7F) || v == 0x200C || v == 0x200D {
        return true
      }
    }
    return false
  }
}

// MARK: - 17 Things to Try Animated SwiftUI Walkthrough Reel

private enum DemoActionKind {
  case bilingualMix
  case glideKeralam
  case suggestPull
  case prefixFold
  case aksharaEqualizer
  case handwritePad
  case flickShift
  case longPressPicker
  case backspaceWordSwipe
  case spaceCursorSlide
  case doubleSpacePeriod
  case emojiPicker
  case scriptFlip
  case priorityModes
  case undoRestore
  case numberRow
  case customizeTabs
}

private struct WalkthroughLesson: Identifiable {
  let id: Int
  let pill: String
  let title: String
  let caption: String
  let startText: String
  let midText: String
  let endText: String
  let practiceSample: String
  let kind: DemoActionKind
  let durationSec: Double
}

private enum WalkthroughCatalog {
  /// All 17 applicable iOS lessons (omitting Android-only Voice and Clipboard).
  static let lessons: [WalkthroughLesson] = [
    WalkthroughLesson(
      id: 0,
      pill: "Bilingual",
      title: "Malayalam & English, no switch",
      caption: "Type naale deadline aanu naturally without switching keyboards",
      startText: "",
      midText: "നാളെ deadline ",
      endText: "നാളെ deadline ആണ്",
      practiceSample: "",
      kind: .bilingualMix,
      durationSec: 5.4
    ),
    WalkthroughLesson(
      id: 1,
      pill: "Glide",
      title: "Glide words & join endings",
      caption: "Slide over k e r a l a m for കേരളം, then i l to join കേരളത്തിൽ",
      startText: "",
      midText: "കേരളം",
      endText: "കേരളത്തിൽ",
      practiceSample: "കേരളം",
      kind: .glideKeralam,
      durationSec: 5.8
    ),
    WalkthroughLesson(
      id: 2,
      pill: "Suggest bar",
      title: "Suggest bar & ▾ full list",
      caption: "Pull down the Suggest bar (or tap ▾) for all words and + endings",
      startText: "പടം",
      midText: "പടം",
      endText: "പടത്തിൻ്റെ",
      practiceSample: "പടം",
      kind: .suggestPull,
      durationSec: 5.0
    ),
    WalkthroughLesson(
      id: 3,
      pill: "Prefix fold",
      title: "▸ prefix folding for long lists",
      caption: "Tap ▸ groups like പറയ ▸ to unfold variants without clutter",
      startText: "",
      midText: "പറയ ▸",
      endText: "പറയണേ",
      practiceSample: "",
      kind: .prefixFold,
      durationSec: 5.0
    ),
    WalkthroughLesson(
      id: 4,
      pill: "Equalizer",
      title: "Hold chip for Akshara Equalizer",
      caption: "Long-press a suggestion to swap one letter live: അമ്രുതം → അമൃതം",
      startText: "അമ്രുതം",
      midText: "അമ്രുതം",
      endText: "അമൃതം",
      practiceSample: "",
      kind: .aksharaEqualizer,
      durationSec: 5.4
    ),
    WalkthroughLesson(
      id: 5,
      pill: "Handwrite",
      title: "Offline Malayalam handwriting",
      caption: "Drag up from Space and draw വര on the pad, 100% on-device",
      startText: "",
      midText: "വ",
      endText: "വര",
      practiceSample: "",
      kind: .handwritePad,
      durationSec: 5.4
    ),
    WalkthroughLesson(
      id: 6,
      pill: "Flick up",
      title: "Flick up for Shift forms",
      caption: "Flick up on a for ആ, n for ൺ, then tap q (്) for ആണ്",
      startText: "",
      midText: "ആൺ",
      endText: "ആണ്",
      practiceSample: "",
      kind: .flickShift,
      durationSec: 4.8
    ),
    WalkthroughLesson(
      id: 7,
      pill: "Long press",
      title: "Long-press 4×9 Malayalam picker",
      caption: "Hold k for its 34 related clusters and tap ക്ഷ to build അക്ഷരം",
      startText: "അ",
      midText: "അക്ഷ",
      endText: "അക്ഷരം",
      practiceSample: "",
      kind: .longPressPicker,
      durationSec: 5.0
    ),
    WalkthroughLesson(
      id: 8,
      pill: "Word swipe",
      title: "Backspace swipe deletes words",
      caption: "Swipe left from Backspace to erase a whole word; drag further for more",
      startText: "നല്ല വീട്",
      midText: "നല്ല വീട്",
      endText: "നല്ല ",
      practiceSample: "ഞാൻ നാളെ വരാം ",
      kind: .backspaceWordSwipe,
      durationSec: 4.8
    ),
    WalkthroughLesson(
      id: 9,
      pill: "Cursor slide",
      title: "Slide Space to move cursor",
      caption: "Slide along Space to place the caret after സ and type u for സുനിൽ",
      startText: "സനിൽ",
      midText: "സനിൽ",
      endText: "സുനിൽ",
      practiceSample: "സനിൽ",
      kind: .spaceCursorSlide,
      durationSec: 5.0
    ),
    WalkthroughLesson(
      id: 10,
      pill: "Double space",
      title: "Double-space inserts a period",
      caption: "Double-tap Space after any word to end the sentence cleanly with . ",
      startText: "സുഖം ആണ്",
      midText: "സുഖം ആണ് ",
      endText: "സുഖം ആണ്. ",
      practiceSample: "സുഖം ആണ്",
      kind: .doubleSpacePeriod,
      durationSec: 4.6
    ),
    WalkthroughLesson(
      id: 11,
      pill: "Emoji picker",
      title: "Visual Emoji picker & :name",
      caption: "Hold , for the visual Emoji picker (🙏) or type :flame for 🔥",
      startText: "",
      midText: ":flame",
      endText: "\u{1F64F} \u{1F525}",
      practiceSample: "",
      kind: .emojiPicker,
      durationSec: 5.0
    ),
    WalkthroughLesson(
      id: 12,
      pill: "Script flip",
      title: "Select text to flip scripts",
      caption: "Select njan varam and tap ഞാൻ വരാം in the Suggest bar (or ⇄ cpm)",
      startText: "njan varam",
      midText: "njan varam",
      endText: "ഞാൻ വരാം",
      practiceSample: "njan varam",
      kind: .scriptFlip,
      durationSec: 5.2
    ),
    WalkthroughLesson(
      id: 13,
      pill: "Priority",
      title: "Auto, Mozhi & Natural modes",
      caption: "Auto adapts to Manglish, Mozhi stays strict, Natural prefers everyday forms",
      startText: "veedu",
      midText: "Auto → വീട്",
      endText: "Auto · Mozhi · Natural",
      practiceSample: "",
      kind: .priorityModes,
      durationSec: 5.4
    ),
    WalkthroughLesson(
      id: 14,
      pill: "Undo ↶",
      title: "One-tap ↶ Undo on the bar",
      caption: "After an erase or auto-replace, tap ↶ Undo at the right of the bar",
      startText: "നല്ല വീട്",
      midText: "നല്ല ",
      endText: "നല്ല വീട്",
      practiceSample: "ഞാൻ നാളെ വരാം ",
      kind: .undoRestore,
      durationSec: 5.2
    ),
    WalkthroughLesson(
      id: 15,
      pill: "Number row",
      title: "Optional dedicated number row",
      caption: "Switch on the top 1 2 3 4 5 6 7 8 9 0 row under Customize, Layout",
      startText: "",
      midText: "20",
      endText: "2026",
      practiceSample: "",
      kind: .numberRow,
      durationSec: 4.8
    ),
    WalkthroughLesson(
      id: 16,
      pill: "Customize",
      title: "Hold 1#൧ to customize & share",
      caption: "12 themes, 10 Malayalam + 4 Latin fonts, colors, sizes & VM1 look codes",
      startText: "വരമൊഴി",
      midText: "വരമൊഴി",
      endText: "വരമൊഴി",
      practiceSample: "",
      kind: .customizeTabs,
      durationSec: 5.8
    ),
  ]

  static let hwStrokeVa: [CGFloat] = [
    0.17, 0.78, 0.16, 0.64, 0.16, 0.50, 0.17, 0.37, 0.20, 0.28, 0.23, 0.23,
    0.27, 0.21, 0.31, 0.23, 0.34, 0.29, 0.36, 0.39, 0.36, 0.52, 0.36, 0.66,
    0.35, 0.78, 0.42, 0.78, 0.49, 0.78, 0.50, 0.60, 0.50, 0.42, 0.50, 0.23,
  ]
  static let hwStrokeRa: [CGFloat] = [
    0.64, 0.76, 0.61, 0.66, 0.60, 0.54, 0.60, 0.42, 0.63, 0.31, 0.67, 0.24,
    0.72, 0.21, 0.77, 0.24, 0.80, 0.32, 0.82, 0.44, 0.82, 0.58, 0.81, 0.78,
  ]
}

private struct WalkthroughReelCard: View {
  let colors: PageColors
  let dark: Bool
  let onPractice: (String) -> Void

  @State private var lessonIndex: Int = 0
  @State private var isPaused: Bool = false
  @State private var startDate: Date = Date()
  @State private var pausedElapsed: Double = 0

  private let pillColumns = [
    GridItem(.flexible(), spacing: 6),
    GridItem(.flexible(), spacing: 6),
    GridItem(.flexible(), spacing: 6),
  ]

  private var lesson: WalkthroughLesson {
    WalkthroughCatalog.lessons[lessonIndex]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // 1. Wrapped 3-column grid of all 17 lesson pills (zero hidden scroll).
      LazyVGrid(columns: pillColumns, spacing: 5) {
        ForEach(WalkthroughCatalog.lessons) { item in
          let active = item.id == lessonIndex
          Button {
            selectLesson(item.id)
          } label: {
            Text(item.pill)
              .font(.caption2.weight(.semibold))
              .foregroundStyle(active ? colors.onAccent : colors.muted)
              .lineLimit(1)
              .minimumScaleFactor(0.75)
              .frame(maxWidth: .infinity)
              .frame(height: 26)
              .background(active ? colors.accent : colors.card)
              .clipShape(Capsule())
              .overlay(
                Capsule()
                  .strokeBorder(active ? Color.clear : colors.line, lineWidth: 1)
              )
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Lesson \(item.id + 1): \(item.title)")
        }
      }
      .padding(10)
      .background(colors.soft.opacity(0.55))

      Rectangle().fill(colors.line).frame(height: 1)

      // 2. Lesson header, Prev / Pause-Play / Next buttons, live caption & animated canvas.
      TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isPaused)) { timeline in
        let elapsed = isPaused ? pausedElapsed : timeline.date.timeIntervalSince(startDate)
        let dur = lesson.durationSec
        let mod = elapsed.truncatingRemainder(dividingBy: dur)
        let phase = max(0, min(1, (mod < 0 ? mod + dur : mod) / dur))
        let display = liveOutput(for: lesson, phase: phase)
        let caretOn = Int(elapsed / 0.5) % 2 == 0 || phase < 0.72

        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 8) {
            MixedScriptText(
              "\(lessonIndex + 1)/\(WalkthroughCatalog.lessons.count) · \(lesson.title)",
              latinFont: .footnote.weight(.bold),
              mlSize: 14,
              color: colors.ink
            )
            .lineLimit(1)
            .minimumScaleFactor(0.76)

            Spacer(minLength: 4)

            navCircle(systemName: "chevron.left", label: "Previous lesson") {
              selectLesson(lessonIndex - 1)
            }
            navCircle(
              systemName: isPaused ? "play.fill" : "pause.fill",
              label: isPaused ? "Play walkthrough" : "Pause walkthrough"
            ) {
              togglePause(now: timeline.date)
            }
            navCircle(systemName: "chevron.right", label: "Next lesson") {
              selectLesson(lessonIndex + 1)
            }
          }
          .padding(.horizontal, 12)
          .padding(.top, 10)

          MixedScriptText(lesson.caption, latinFont: .caption, mlSize: 13.5, color: colors.muted)
            .lineLimit(2)
            .frame(minHeight: 30, alignment: .topLeading)
            .padding(.horizontal, 12)
            .padding(.top, 4)

          Rectangle().fill(colors.line).frame(height: 1)
            .padding(.horizontal, 12)
            .padding(.top, 6)

          // Live simulated output strip (fixed height so zero vertical shift).
          HStack(spacing: 4) {
            MixedScriptText(
              display.text.isEmpty ? " " : display.text,
              latinFont: .custom(AppFonts.sans, size: 17),
              mlSize: 20,
              color: colors.ink
            )
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Rectangle()
              .fill(colors.accent)
              .frame(width: 2, height: 20)
              .opacity(caretOn ? 1 : 0)
            Spacer(minLength: 4)
            Button {
              onPractice(lesson.practiceSample)
            } label: {
              Text("Try above")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(colors.ink)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(colors.soft)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
          }
          .frame(height: 38)
          .padding(.horizontal, 12)

          Rectangle().fill(colors.line).frame(height: 1)

          WalkthroughStageCanvas(
            lesson: lesson,
            phase: phase,
            colors: colors,
            dark: dark
          )
          .frame(height: 176)
          .gesture(
            DragGesture(minimumDistance: 28)
              .onEnded { value in
                if abs(value.translation.width) > abs(value.translation.height) * 1.2 {
                  selectLesson(value.translation.width < 0 ? lessonIndex + 1 : lessonIndex - 1)
                }
              }
          )
        }
      }
    }
    .background(colors.card)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(colors.line, lineWidth: 1)
    )
  }

  private func navCircle(
    systemName: String, label: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.caption2.weight(.bold))
        .foregroundStyle(colors.ink)
        .frame(width: 26, height: 26)
        .background(colors.soft)
        .clipShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  private func selectLesson(_ index: Int) {
    let total = WalkthroughCatalog.lessons.count
    lessonIndex = ((index % total) + total) % total
    isPaused = false
    pausedElapsed = 0
    startDate = Date()
  }

  private func togglePause(now: Date) {
    if isPaused {
      startDate = now.addingTimeInterval(-pausedElapsed)
      isPaused = false
    } else {
      pausedElapsed = max(0, now.timeIntervalSince(startDate))
      isPaused = true
    }
  }

  private func liveOutput(for lesson: WalkthroughLesson, phase: Double) -> (text: String, badge: String) {
    switch lesson.kind {
    case .bilingualMix:
      if phase < 0.14 { return ("naa", "Typing") }
      if phase < 0.30 { return ("നാളെ ", "Malayalam") }
      if phase < 0.56 { return ("നാളെ deadline ", "English") }
      if phase < 0.72 { return ("നാളെ deadline aa", "Malayalam") }
      return ("നാളെ deadline ആണ്", "No switch")
    case .glideKeralam:
      if phase < 0.42 { return ("keralam", "Glide") }
      if phase < 0.62 { return ("കേരളം", "Auto-accept") }
      if phase < 0.76 { return ("കേരളം + il", "Join ending") }
      return ("കേരളത്തിൽ", "Joined")
    case .suggestPull:
      return (phase < 0.66 ? lesson.startText : lesson.endText, phase < 0.66 ? "Pull ▾" : "+ത്തിൻ്റെ")
    case .prefixFold:
      if phase < 0.42 { return ("parayane", "Glide") }
      if phase < 0.68 { return ("പറയ ▸", "Unfold group") }
      return ("പറയണേ", "Picked")
    case .aksharaEqualizer:
      return (phase < 0.64 ? "അമ്രുതം" : "അമൃതം", phase < 0.64 ? "Hold chip" : "Fixed മ്രു → മൃ")
    case .handwritePad:
      if phase < 0.44 { return ("", "Draw വ") }
      if phase < 0.74 { return ("വ", "Draw ര") }
      return ("വര", "Offline CNN")
    case .flickShift:
      if phase < 0.34 { return ("ആ", "Flick a") }
      if phase < 0.66 { return ("ആൺ", "Flick n") }
      return ("ആണ്", "Tap q")
    case .longPressPicker:
      if phase < 0.56 { return ("അ", "Hold k") }
      if phase < 0.78 { return ("അക്ഷ", "Picked ക്ഷ") }
      return ("അക്ഷരം", "Done")
    case .backspaceWordSwipe:
      return (phase < 0.58 ? "നല്ല വീട്" : "നല്ല ", phase < 0.58 ? "Swipe ←" : "Erased word")
    case .spaceCursorSlide:
      return (phase < 0.66 ? "സ|നിൽ" : "സുനിൽ", phase < 0.66 ? "Slide Space" : "Inserted ു")
    case .doubleSpacePeriod:
      if phase < 0.42 { return ("സുഖം ആണ്", "Space ×1") }
      if phase < 0.62 { return ("സുഖം ആണ് ", "Space ×2") }
      return ("സുഖം ആണ്. ", "Period")
    case .emojiPicker:
      if phase < 0.52 { return ("\u{1F64F}", "Hold ,") }
      return ("\u{1F64F} \u{1F525}", ":flame")
    case .scriptFlip:
      return (phase < 0.62 ? "njan varam" : "ഞാൻ വരാം", phase < 0.62 ? "Select text" : "Flipped")
    case .priorityModes:
      if phase < 0.34 { return ("veedu → വീട്", "Auto") }
      if phase < 0.67 { return ("veedu → വെഎദു", "Mozhi") }
      return ("veedu → വീട്", "Natural")
    case .undoRestore:
      if phase < 0.32 { return ("നല്ല വീട്", "Swipe ←") }
      if phase < 0.68 { return ("നല്ല ", "Tap ↶ Undo") }
      return ("നല്ല വീട്", "Restored")
    case .numberRow:
      if phase < 0.34 { return ("2", "Row on") }
      if phase < 0.54 { return ("20", "Top row") }
      if phase < 0.74 { return ("202", "Top row") }
      return ("2026", "Number row")
    case .customizeTabs:
      return ("വരമൊഴി", "Hold 1#൧")
    }
  }
}

/// Core SwiftUI `Canvas` rendering the mini keyboard and live animated gesture for each of the 17
/// walkthrough lessons.
private struct WalkthroughStageCanvas: View {
  let lesson: WalkthroughLesson
  let phase: Double
  let colors: PageColors
  let dark: Bool

  private static let qwertyRows: [[String]] = [
    ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
    ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
    ["z", "x", "c", "v", "b", "n", "m"],
  ]
  private static let digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

  var body: some View {
    Canvas { ctx, size in
      drawScene(in: &ctx, size: size)
    }
    .background(trayColor)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animated demo for \(lesson.title)")
  }

  private var trayColor: Color {
    dark ? Color(red: 0.10, green: 0.13, blue: 0.19) : Color(red: 0.93, green: 0.90, blue: 0.85)
  }

  private var keyColor: Color {
    dark ? Color(red: 0.17, green: 0.22, blue: 0.31) : Color.white
  }

  private var specialKeyColor: Color {
    dark ? Color(red: 0.14, green: 0.18, blue: 0.26) : Color(red: 0.87, green: 0.83, blue: 0.77)
  }

  private var barColor: Color {
    dark ? Color(red: 0.13, green: 0.17, blue: 0.25) : Color(red: 0.96, green: 0.94, blue: 0.90)
  }

  private struct MiniLayout {
    let barRect: CGRect
    let keysTop: CGFloat
    let rowH: CGFloat
    let unitW: CGFloat
    let gapX: CGFloat
    let gapY: CGFloat
    let padX: CGFloat
    let showNumbers: Bool
    let symRect: CGRect
    let commaRect: CGRect
    let spaceRect: CGRect
    let bkspRect: CGRect
    let enterRect: CGRect

    func center(of key: String) -> CGPoint {
      let target = key.lowercased()
      if showNumbers, let idx = WalkthroughStageCanvas.digits.firstIndex(of: target) {
        let x = padX + CGFloat(idx) * (unitW + gapX) + unitW * 0.5
        let y = keysTop + rowH * 0.5
        return CGPoint(x: x, y: y)
      }
      let rowOffsetY: CGFloat = showNumbers ? (rowH + gapY) : 0
      let rowOffsets: [CGFloat] = [0, 0.5, 1.5]
      for (r, row) in WalkthroughStageCanvas.qwertyRows.enumerated() {
        if let col = row.firstIndex(of: target) {
          let x = padX + (rowOffsets[r] + CGFloat(col)) * (unitW + gapX) + unitW * 0.5
          let y = keysTop + rowOffsetY + CGFloat(r) * (rowH + gapY) + rowH * 0.5
          return CGPoint(x: x, y: y)
        }
      }
      return CGPoint(x: spaceRect.midX, y: spaceRect.midY)
    }
  }

  private func computeLayout(in size: CGSize, showNumbers: Bool) -> MiniLayout {
    let barH: CGFloat = 28
    let barRect = CGRect(x: 0, y: 0, width: size.width, height: barH)
    let padX: CGFloat = 6
    let topPad: CGFloat = 5
    let botPad: CGFloat = 6
    let gapX: CGFloat = 4
    let gapY: CGFloat = 5
    let rowsCount: CGFloat = showNumbers ? 5 : 4
    let keysTop = barH + topPad
    let availH = max(40, size.height - keysTop - botPad)
    let rowH = (availH - (rowsCount - 1) * gapY) / rowsCount
    let unitW = (size.width - 2 * padX - 9 * gapX) / 10

    let row2Y = keysTop + (showNumbers ? 3 : 2) * (rowH + gapY)
    let bkspW = unitW * 1.4
    let bkspRect = CGRect(x: size.width - padX - bkspW, y: row2Y, width: bkspW, height: rowH)

    let botY = keysTop + (rowsCount - 1) * (rowH + gapY)
    let symW = unitW * 1.65
    let commaW = unitW * 1.05
    let enterW = unitW * 1.65
    let spaceW = max(30, size.width - 2 * padX - symW - commaW - enterW - 3 * gapX)
    let symRect = CGRect(x: padX, y: botY, width: symW, height: rowH)
    let commaRect = CGRect(x: symRect.maxX + gapX, y: botY, width: commaW, height: rowH)
    let spaceRect = CGRect(x: commaRect.maxX + gapX, y: botY, width: spaceW, height: rowH)
    let enterRect = CGRect(x: spaceRect.maxX + gapX, y: botY, width: enterW, height: rowH)

    return MiniLayout(
      barRect: barRect, keysTop: keysTop, rowH: rowH, unitW: unitW, gapX: gapX, gapY: gapY,
      padX: padX, showNumbers: showNumbers, symRect: symRect, commaRect: commaRect,
      spaceRect: spaceRect, bkspRect: bkspRect, enterRect: enterRect
    )
  }

  private func drawScene(in ctx: inout GraphicsContext, size: CGSize) {
    let showNumRow = lesson.kind == .numberRow && phase >= 0.14
    let lo = computeLayout(in: size, showNumbers: showNumRow)

    // Suggest bar strip
    ctx.fill(Path(lo.barRect), with: .color(barColor))
    ctx.fill(
      Path(CGRect(x: 0, y: lo.barRect.maxY - 1, width: size.width, height: 1)),
      with: .color(colors.line))

    // Draw base keys
    drawBaseKeyboard(in: &ctx, lo: lo, highlightedKey: activeHighlightKey())

    // Draw lesson-specific bar + overlay
    switch lesson.kind {
    case .bilingualMix:
      drawBarChips(in: &ctx, bar: lo.barRect, chips: ["നാളെ", "deadline", "ആണ്"], activeIndex: phase < 0.30 ? 0 : (phase < 0.62 ? 1 : 2))
      drawKeyTapSequence(in: &ctx, lo: lo, sequence: ["n", "a", "l", "e", " ", "d", "e", "a", "d", " ", "a", "n", "u"])
    case .glideKeralam:
      drawBarChips(in: &ctx, bar: lo.barRect, chips: phase < 0.60 ? ["കേരളം", "കേരള"] : ["+ത്തിൽ", "കേരളത്തിൽ"], activeIndex: 0)
      drawGlideLesson(in: &ctx, lo: lo)
    case .suggestPull:
      drawSuggestPullLesson(in: &ctx, size: size, lo: lo)
    case .prefixFold:
      drawPrefixFoldLesson(in: &ctx, size: size, lo: lo)
    case .aksharaEqualizer:
      drawEqualizerLesson(in: &ctx, size: size, lo: lo)
    case .handwritePad:
      drawHandwriteLesson(in: &ctx, size: size, lo: lo)
    case .flickShift:
      drawFlickLesson(in: &ctx, lo: lo)
    case .longPressPicker:
      drawLongPressLesson(in: &ctx, size: size, lo: lo)
    case .backspaceWordSwipe:
      drawBarChips(in: &ctx, bar: lo.barRect, chips: ["നല്ല", "വീട്"], activeIndex: -1)
      drawHorizontalSwipe(in: &ctx, from: CGPoint(x: lo.bkspRect.midX, y: lo.bkspRect.midY), dx: -76, startP: 0.16, endP: 0.62)
    case .spaceCursorSlide:
      drawBarChips(in: &ctx, bar: lo.barRect, chips: ["സനിൽ", "→ സുനിൽ"], activeIndex: phase >= 0.66 ? 1 : 0)
      drawHorizontalSwipe(
        in: &ctx, from: CGPoint(x: lo.spaceRect.midX + 26, y: lo.spaceRect.midY),
        dx: -52, startP: 0.12, endP: 0.60)
      if phase >= 0.64 {
        drawPointer(in: &ctx, at: lo.center(of: "u"), ripple: (phase - 0.64) / 0.25)
      }
    case .doubleSpacePeriod:
      drawBarChips(in: &ctx, bar: lo.barRect, chips: ["സുഖം", "ആണ്."], activeIndex: phase >= 0.62 ? 1 : 0)
      let pt = CGPoint(x: lo.spaceRect.midX, y: lo.spaceRect.midY)
      if phase < 0.48 {
        drawPointer(in: &ctx, at: pt, ripple: phase / 0.48)
      } else if phase < 0.85 {
        drawPointer(in: &ctx, at: pt, ripple: (phase - 0.48) / 0.37)
      }
    case .emojiPicker:
      drawEmojiPickerLesson(in: &ctx, size: size, lo: lo)
    case .scriptFlip:
      drawScriptFlipLesson(in: &ctx, size: size, lo: lo)
    case .priorityModes:
      drawPriorityLesson(in: &ctx, size: size, lo: lo)
    case .undoRestore:
      drawUndoLesson(in: &ctx, lo: lo)
    case .numberRow:
      drawBarChips(in: &ctx, bar: lo.barRect, chips: ["Number row: On", "1 2 3 … 0"], activeIndex: 0)
      if showNumRow {
        drawKeyTapSequence(in: &ctx, lo: lo, sequence: ["2", "0", "2", "6"])
      }
    case .customizeTabs:
      drawCustomizeLesson(in: &ctx, size: size, lo: lo)
    }
  }

  private func activeHighlightKey() -> String? {
    switch lesson.kind {
    case .flickShift:
      return phase < 0.34 ? "a" : (phase < 0.66 ? "n" : "q")
    case .longPressPicker:
      return phase < 0.40 ? "k" : nil
    case .emojiPicker:
      return phase < 0.30 ? "," : nil
    case .customizeTabs:
      return phase < 0.26 ? "1#൧" : nil
    default:
      return nil
    }
  }

  private func drawBaseKeyboard(
    in ctx: inout GraphicsContext, lo: MiniLayout, highlightedKey: String?
  ) {
    let rad: CGFloat = 6
    if lo.showNumbers {
      for (c, d) in Self.digits.enumerated() {
        let x = lo.padX + CGFloat(c) * (lo.unitW + lo.gapX)
        let r = CGRect(x: x, y: lo.keysTop, width: lo.unitW, height: lo.rowH)
        let hi = highlightedKey == d
        ctx.fill(Path(roundedRect: r, cornerRadius: rad), with: .color(hi ? colors.accent : keyColor))
        ctx.draw(
          Text(d).font(.custom(AppFonts.monoBold, size: 11)).foregroundColor(hi ? colors.onAccent : colors.ink),
          at: CGPoint(x: r.midX, y: r.midY))
      }
    }

    let rowOffsetY: CGFloat = lo.showNumbers ? (lo.rowH + lo.gapY) : 0
    let rowOffsets: [CGFloat] = [0, 0.5, 1.5]
    for (r, row) in Self.qwertyRows.enumerated() {
      for (c, ch) in row.enumerated() {
        let x = lo.padX + (rowOffsets[r] + CGFloat(c)) * (lo.unitW + lo.gapX)
        let y = lo.keysTop + rowOffsetY + CGFloat(r) * (lo.rowH + lo.gapY)
        let rect = CGRect(x: x, y: y, width: lo.unitW, height: lo.rowH)
        let hi = highlightedKey == ch
        ctx.fill(Path(roundedRect: rect, cornerRadius: rad), with: .color(hi ? colors.accent : keyColor))
        ctx.draw(
          Text(ch).font(.custom(AppFonts.mono, size: 12)).foregroundColor(hi ? colors.onAccent : colors.ink),
          at: CGPoint(x: rect.midX, y: rect.midY))
      }
    }

    // Backspace key
    ctx.fill(Path(roundedRect: lo.bkspRect, cornerRadius: rad), with: .color(specialKeyColor))
    ctx.draw(
      Text("⌫").font(.system(size: 12, weight: .medium)).foregroundColor(colors.ink),
      at: CGPoint(x: lo.bkspRect.midX, y: lo.bkspRect.midY))

    // Bottom row: 1#൧, comma, space, enter
    let symHi = highlightedKey == "1#൧"
    let commaHi = highlightedKey == ","
    ctx.fill(Path(roundedRect: lo.symRect, cornerRadius: rad), with: .color(symHi ? colors.accent : specialKeyColor))
    ctx.fill(Path(roundedRect: lo.commaRect, cornerRadius: rad), with: .color(commaHi ? colors.accent : specialKeyColor))
    ctx.fill(Path(roundedRect: lo.spaceRect, cornerRadius: rad), with: .color(keyColor))
    ctx.fill(Path(roundedRect: lo.enterRect, cornerRadius: rad), with: .color(colors.accent))

    ctx.draw(
      Text("1#൧").font(.custom(AppFonts.sulekha, size: 10.5)).foregroundColor(symHi ? colors.onAccent : colors.ink),
      at: CGPoint(x: lo.symRect.midX, y: lo.symRect.midY))
    ctx.draw(
      Text(",").font(.custom(AppFonts.monoBold, size: 13)).foregroundColor(commaHi ? colors.onAccent : colors.ink),
      at: CGPoint(x: lo.commaRect.midX, y: lo.commaRect.midY))
    ctx.draw(
      Text("വരമൊഴി").font(.custom(AppFonts.sulekha, size: 11)).foregroundColor(colors.muted),
      at: CGPoint(x: lo.spaceRect.midX, y: lo.spaceRect.midY))
    ctx.draw(
      Text("↵").font(.system(size: 12, weight: .bold)).foregroundColor(colors.onAccent),
      at: CGPoint(x: lo.enterRect.midX, y: lo.enterRect.midY))
  }

  private func drawBarChips(
    in ctx: inout GraphicsContext, bar: CGRect, chips: [String], activeIndex: Int
  ) {
    var x = bar.minX + 8
    let h: CGFloat = 20
    let y = bar.midY - h * 0.5
    for (i, label) in chips.enumerated() {
      let w = max(46, CGFloat(label.count) * 8.5 + 16)
      if x + w > bar.maxX - 28 { break }
      let rect = CGRect(x: x, y: y, width: w, height: h)
      let sel = i == activeIndex
      ctx.fill(Path(roundedRect: rect, cornerRadius: h * 0.5), with: .color(sel ? colors.accent : keyColor))
      ctx.draw(
        Text(label).font(.custom(AppFonts.sulekha, size: 11)).foregroundColor(sel ? colors.onAccent : colors.ink),
        at: CGPoint(x: rect.midX, y: rect.midY))
      x += w + 6
    }
    // Trailing ▾ expand button
    let chev = CGRect(x: bar.maxX - 24, y: bar.midY - 9, width: 18, height: 18)
    ctx.fill(Path(ellipseIn: chev), with: .color(specialKeyColor))
    ctx.draw(
      Text("▾").font(.system(size: 10, weight: .bold)).foregroundColor(colors.muted),
      at: CGPoint(x: chev.midX, y: chev.midY))
  }

  private func drawKeyTapSequence(
    in ctx: inout GraphicsContext, lo: MiniLayout, sequence: [String]
  ) {
    guard !sequence.isEmpty else { return }
    let scaled = min(0.999, phase / 0.88) * Double(sequence.count)
    let idx = min(sequence.count - 1, max(0, Int(scaled)))
    let sub = scaled - Double(idx)
    let key = sequence[idx]
    let pt = key == " " ? CGPoint(x: lo.spaceRect.midX, y: lo.spaceRect.midY) : lo.center(of: key)
    drawPointer(in: &ctx, at: pt, ripple: sub)
  }

  private func drawGlideLesson(in ctx: inout GraphicsContext, lo: MiniLayout) {
    if phase < 0.58 {
      let keys = ["k", "e", "r", "a", "l", "a", "m"]
      let pts = keys.map { lo.center(of: $0) }
      let t = min(1, phase / 0.48)
      drawCometPath(in: &ctx, points: pts, progress: t)
    } else {
      let pts = [lo.center(of: "i"), lo.center(of: "l")]
      let t = min(1, (phase - 0.58) / 0.28)
      drawCometPath(in: &ctx, points: pts, progress: t)
    }
  }

  private func drawCometPath(in ctx: inout GraphicsContext, points: [CGPoint], progress: Double) {
    guard points.count >= 2 else { return }
    var dense: [CGPoint] = [points[0]]
    let bowCtrl: CGFloat = 14
    for s in 0..<(points.count - 1) {
      let a = points[s]
      let b = points[s + 1]
      let revNext = s + 2 < points.count && hypot(points[s + 2].x - a.x, points[s + 2].y - a.y) < 4
      let revPrev = s - 1 >= 0 && hypot(b.x - points[s - 1].x, b.y - points[s - 1].y) < 4
      let dx = b.x - a.x
      let dy = b.y - a.y
      let len = hypot(dx, dy)
      if (revNext || revPrev) && len > 10 {
        let cx = (a.x + b.x) * 0.5 + (dy / len) * bowCtrl
        let cy = (a.y + b.y) * 0.5 + (-dx / len) * bowCtrl
        for k in 1...8 {
          let u = CGFloat(k) / 8.0
          let inv = 1 - u
          dense.append(
            CGPoint(
              x: inv * inv * a.x + 2 * inv * u * cx + u * u * b.x,
              y: inv * inv * a.y + 2 * inv * u * cy + u * u * b.y
            ))
        }
      } else {
        dense.append(b)
      }
    }
    let segs = dense.count - 1
    let scaled = max(0, min(1, progress)) * Double(segs)
    let whole = min(segs - 1, Int(scaled))
    let frac = CGFloat(min(1, scaled - Double(whole)))
    let cur = CGPoint(
      x: dense[whole].x + (dense[whole + 1].x - dense[whole].x) * frac,
      y: dense[whole].y + (dense[whole + 1].y - dense[whole].y) * frac
    )
    var path = Path()
    path.move(to: dense[0])
    if whole >= 1 {
      for i in 1...whole {
        path.addLine(to: dense[i])
      }
    }
    path.addLine(to: cur)
    ctx.stroke(
      path, with: .color(colors.accent.opacity(0.88)),
      style: StrokeStyle(lineWidth: 4.0, lineCap: .round, lineJoin: .round))
    drawPointer(in: &ctx, at: cur, ripple: 0)
  }

  private func drawSuggestPullLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["പടം", "പടത്തിൽ", "+ത്തിൻ്റെ"], activeIndex: 0)
    let openP = CGFloat(max(0, min(1, (phase - 0.16) / 0.28)))
    if openP > 0.05 {
      let drawerH = 74 * openP
      let box = CGRect(x: 14, y: lo.barRect.maxY + 6, width: size.width - 28, height: drawerH)
      ctx.fill(Path(roundedRect: box, cornerRadius: 9), with: .color(colors.card.opacity(0.97)))
      ctx.stroke(Path(roundedRect: box, cornerRadius: 9), with: .color(colors.accent.opacity(0.7)), lineWidth: 1)
      if openP > 0.55 {
        let cells = ["പടം", "പടത്തിൽ", "+ത്തിൻ്റെ", "+ത്തോട്"]
        let cw = (box.width - 18) * 0.5
        let ch: CGFloat = 28
        for i in 0..<4 {
          let r = CGRect(
            x: box.minX + 6 + CGFloat(i % 2) * (cw + 6),
            y: box.minY + 6 + CGFloat(i / 2) * (ch + 6),
            width: cw, height: ch)
          let sel = i == 2 && phase >= 0.64
          ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(sel ? colors.accent : colors.soft))
          ctx.draw(
            Text(cells[i]).font(.custom(AppFonts.sulekha, size: 12)).foregroundColor(sel ? colors.onAccent : colors.ink),
            at: CGPoint(x: r.midX, y: r.midY))
          if i == 2 && phase >= 0.52 {
            drawPointer(in: &ctx, at: CGPoint(x: r.maxX - 10, y: r.maxY - 6), ripple: (phase - 0.52) / 0.30)
          }
        }
      }
    }
    if phase < 0.44 {
      let y = lo.barRect.midY + 54 * CGFloat(max(0, min(1, phase / 0.40)))
      drawPointer(in: &ctx, at: CGPoint(x: size.width * 0.5, y: y), ripple: 0)
    }
  }

  private func drawPrefixFoldLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["പറയാനേ", "പറയ ▸", "പറയാ ▸"], activeIndex: phase >= 0.40 ? 1 : 0)
    let panel = CGRect(x: 10, y: lo.keysTop + 6, width: size.width - 20, height: 102)
    ctx.fill(Path(roundedRect: panel, cornerRadius: 10), with: .color(trayColor.opacity(0.96)))
    let items = phase < 0.54 ? ["പറയാനേ", "പറയണേ", "പറയ ▸", "പറയാ ▸"] : ["പറയണേ", "പറയുന്ന", "പറയട്ടെ", "പറയണം"]
    let cw = (panel.width - 20) * 0.5
    let ch: CGFloat = 38
    for (i, item) in items.enumerated() {
      let r = CGRect(
        x: panel.minX + 6 + CGFloat(i % 2) * (cw + 8),
        y: panel.minY + 10 + CGFloat(i / 2) * (ch + 8),
        width: cw, height: ch)
      let hi = (phase < 0.54 && i == 2 && phase >= 0.34) || (phase >= 0.54 && i == 0 && phase >= 0.72)
      ctx.fill(Path(roundedRect: r, cornerRadius: 8), with: .color(hi ? colors.accent : colors.card))
      ctx.draw(
        Text(item).font(.custom(AppFonts.sulekha, size: 13.5)).foregroundColor(hi ? colors.onAccent : colors.ink),
        at: CGPoint(x: r.midX, y: r.midY))
      if hi {
        drawPointer(in: &ctx, at: CGPoint(x: r.maxX - 12, y: r.midY), ripple: phase < 0.54 ? (phase - 0.34) / 0.20 : (phase - 0.72) / 0.20)
      }
    }
  }

  private func drawEqualizerLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: [phase < 0.64 ? "അമ്രുതം" : "അമൃതം", "അമൃത്"], activeIndex: 0)
    let card = CGRect(x: 24, y: lo.keysTop + 8, width: size.width - 48, height: 108)
    ctx.fill(Path(roundedRect: card, cornerRadius: 10), with: .color(colors.card.opacity(0.97)))
    ctx.stroke(Path(roundedRect: card, cornerRadius: 10), with: .color(colors.accent.opacity(0.65)), lineWidth: 1)

    let cols = [["അ", "ആ"], ["മ്രു", "മൃ", "മു"], ["തം", "ത"]]
    let cw = (card.width - 24) / 3
    let rh: CGFloat = 28
    let picked = phase >= 0.60
    for cIdx in 0..<3 {
      for (rIdx, glyph) in cols[cIdx].enumerated() {
        let cell = CGRect(
          x: card.minX + 6 + CGFloat(cIdx) * (cw + 6),
          y: card.minY + 8 + CGFloat(rIdx) * (rh + 4),
          width: cw, height: rh)
        let active = (cIdx == 0 && rIdx == 0) || (cIdx == 2 && rIdx == 0) || (cIdx == 1 && rIdx == (picked ? 1 : 0))
        ctx.fill(Path(roundedRect: cell, cornerRadius: 6), with: .color(active ? colors.accent : colors.soft))
        ctx.draw(
          Text(glyph).font(.custom(AppFonts.sulekha, size: 13.5)).foregroundColor(active ? colors.onAccent : colors.ink),
          at: CGPoint(x: cell.midX, y: cell.midY))
        if cIdx == 1 && rIdx == 1 && phase >= 0.46 && phase < 0.86 {
          drawPointer(in: &ctx, at: CGPoint(x: cell.maxX - 8, y: cell.maxY - 4), ripple: (phase - 0.46) / 0.30)
        }
      }
    }
  }

  private func drawHandwriteLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: phase < 0.44 ? ["Offline pad"] : ["വര", "വരം", "വരാം"], activeIndex: 0)
    if phase < 0.20 {
      let sp = CGPoint(x: lo.spaceRect.midX, y: lo.spaceRect.midY)
      let end = CGPoint(x: sp.x, y: sp.y - 44 * CGFloat(phase / 0.20))
      var p = Path()
      p.move(to: sp)
      p.addLine(to: end)
      ctx.stroke(p, with: .color(colors.accent), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
      drawPointer(in: &ctx, at: end, ripple: 0)
      return
    }
    let pad = CGRect(x: 10, y: lo.keysTop + 4, width: size.width - 20, height: size.height - lo.keysTop - 12)
    ctx.fill(Path(roundedRect: pad, cornerRadius: 10), with: .color(colors.card.opacity(0.92)))
    ctx.stroke(Path(roundedRect: pad, cornerRadius: 10), with: .color(colors.accent.opacity(0.55)), lineWidth: 1)

    let drawBox = CGRect(
      x: pad.midX - 84, y: pad.midY - 42, width: 168, height: 84)
    let vaFrac = max(0, min(1, (phase - 0.22) / 0.30))
    let raFrac = max(0, min(1, (phase - 0.54) / 0.28))
    let vaTip = drawNormalizedStroke(in: &ctx, pairs: WalkthroughCatalog.hwStrokeVa, box: drawBox, frac: vaFrac, opacity: raFrac > 0 ? 0.5 : 0.95)
    let raTip = drawNormalizedStroke(in: &ctx, pairs: WalkthroughCatalog.hwStrokeRa, box: drawBox, frac: raFrac, opacity: 0.95)
    if let tip = raFrac > 0 && raFrac < 1 ? raTip : (vaFrac > 0 && vaFrac < 1 ? vaTip : nil) {
      drawPointer(in: &ctx, at: tip, ripple: 0)
    }
  }

  private func drawNormalizedStroke(
    in ctx: inout GraphicsContext, pairs: [CGFloat], box: CGRect, frac: Double, opacity: Double
  ) -> CGPoint? {
    let count = pairs.count / 2
    guard count >= 2, frac > 0.01 else { return nil }
    let scaled = min(1, frac) * Double(count - 1)
    let seg = min(count - 2, Int(scaled))
    let f = CGFloat(scaled - Double(seg))
    let fx = box.minX + (pairs[seg * 2] + (pairs[(seg + 1) * 2] - pairs[seg * 2]) * f) * box.width
    let fy = box.minY + (pairs[seg * 2 + 1] + (pairs[(seg + 1) * 2 + 1] - pairs[seg * 2 + 1]) * f) * box.height
    var p = Path()
    p.move(to: CGPoint(x: box.minX + pairs[0] * box.width, y: box.minY + pairs[1] * box.height))
    if seg >= 1 {
      for i in 1...seg {
        p.addLine(to: CGPoint(x: box.minX + pairs[i * 2] * box.width, y: box.minY + pairs[i * 2 + 1] * box.height))
      }
    }
    p.addLine(to: CGPoint(x: fx, y: fy))
    ctx.stroke(
      p, with: .color(colors.ink.opacity(opacity)),
      style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
    return CGPoint(x: fx, y: fy)
  }

  private func drawFlickLesson(in ctx: inout GraphicsContext, lo: MiniLayout) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["↑ a → ആ", "↑ n → ൺ", "q → ്"], activeIndex: phase < 0.34 ? 0 : (phase < 0.66 ? 1 : 2))
    if phase < 0.66 {
      let key = phase < 0.34 ? "a" : "n"
      let localP = phase < 0.34 ? (phase / 0.34) : ((phase - 0.34) / 0.32)
      let start = lo.center(of: key)
      let lift = CGFloat(min(1, localP / 0.7)) * 26
      let cur = CGPoint(x: start.x, y: start.y - lift)
      var arrow = Path()
      arrow.move(to: start)
      arrow.addLine(to: cur)
      ctx.stroke(arrow, with: .color(colors.accent), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
      drawPointer(in: &ctx, at: cur, ripple: 0)
    } else {
      drawPointer(in: &ctx, at: lo.center(of: "q"), ripple: (phase - 0.66) / 0.34)
    }
  }

  private func drawLongPressLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["Hold k", "4×9 Picker"], activeIndex: 0)
    let kPt = lo.center(of: "k")
    if phase < 0.34 {
      let r: CGFloat = 10 + CGFloat(phase / 0.34) * 10
      ctx.stroke(
        Path(ellipseIn: CGRect(x: kPt.x - r, y: kPt.y - r, width: r * 2, height: r * 2)),
        with: .color(colors.accent), lineWidth: 2.2)
      drawPointer(in: &ctx, at: kPt, ripple: 0)
      return
    }
    let alts = ["ക", "ക്ക", "ഖ", "ക്ഷ", "ക്ത", "ക്ര"]
    let cw: CGFloat = 38
    let popW = min(size.width - 16, cw * CGFloat(alts.count) + 8)
    let popH: CGFloat = 34
    let popRect = CGRect(x: (size.width - popW) * 0.5, y: max(lo.keysTop + 4, kPt.y - popH - 14), width: popW, height: popH)
    ctx.fill(Path(roundedRect: popRect, cornerRadius: 9), with: .color(colors.card.opacity(0.98)))
    ctx.stroke(Path(roundedRect: popRect, cornerRadius: 9), with: .color(colors.accent), lineWidth: 1.2)
    let cellW = (popW - 8) / CGFloat(alts.count)
    for (i, item) in alts.enumerated() {
      let cell = CGRect(x: popRect.minX + 4 + CGFloat(i) * cellW, y: popRect.minY + 3, width: cellW, height: popH - 6)
      let sel = i == 3 && phase >= 0.54
      if sel {
        ctx.fill(Path(roundedRect: cell, cornerRadius: 6), with: .color(colors.accent))
      }
      ctx.draw(
        Text(item).font(.custom(AppFonts.sulekha, size: 14)).foregroundColor(sel ? colors.onAccent : colors.ink),
        at: CGPoint(x: cell.midX, y: cell.midY))
      if sel {
        drawPointer(in: &ctx, at: CGPoint(x: cell.midX, y: cell.maxY - 2), ripple: (phase - 0.54) / 0.30)
      }
    }
  }

  private func drawHorizontalSwipe(
    in ctx: inout GraphicsContext, from: CGPoint, dx: CGFloat, startP: Double, endP: Double
  ) {
    guard phase >= startP else { return }
    let t = CGFloat(max(0, min(1, (phase - startP) / max(0.05, endP - startP))))
    let cur = CGPoint(x: from.x + dx * t, y: from.y)
    var p = Path()
    p.move(to: from)
    p.addLine(to: cur)
    ctx.stroke(p, with: .color(colors.accent), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
    drawPointer(in: &ctx, at: cur, ripple: 0)
  }

  private func drawEmojiPickerLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["\u{1F64F}", "\u{1F525}", ":flame"], activeIndex: phase >= 0.52 ? 1 : 0)
    let cPt = CGPoint(x: lo.commaRect.midX, y: lo.commaRect.midY)
    if phase < 0.28 {
      drawPointer(in: &ctx, at: cPt, ripple: phase / 0.28)
      return
    }
    let emojis = ["\u{1F600}", "\u{2764}\u{FE0F}", "\u{1F64F}", "\u{1F525}", "\u{1F389}", "\u{1F44D}"]
    let popW = min(size.width - 20, 224)
    let popH: CGFloat = 36
    let pop = CGRect(x: 12, y: max(lo.keysTop + 8, lo.commaRect.minY - popH - 12), width: popW, height: popH)
    ctx.fill(Path(roundedRect: pop, cornerRadius: 9), with: .color(colors.card.opacity(0.98)))
    ctx.stroke(Path(roundedRect: pop, cornerRadius: 9), with: .color(colors.accent), lineWidth: 1.1)
    let cw = (popW - 8) / CGFloat(emojis.count)
    let activeIdx = phase < 0.56 ? 2 : 3
    for (i, em) in emojis.enumerated() {
      let cell = CGRect(x: pop.minX + 4 + CGFloat(i) * cw, y: pop.minY + 3, width: cw, height: popH - 6)
      if i == activeIdx {
        ctx.fill(Path(roundedRect: cell, cornerRadius: 6), with: .color(colors.accent))
      }
      ctx.draw(Text(em).font(.system(size: 16)), at: CGPoint(x: cell.midX, y: cell.midY))
      if i == activeIdx {
        drawPointer(in: &ctx, at: CGPoint(x: cell.maxX - 5, y: cell.maxY - 3), ripple: 0)
      }
    }
  }

  private func drawScriptFlipLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["ഞാൻ വരാം", "⇄ cpm"], activeIndex: phase >= 0.44 ? 0 : -1)
    let card = CGRect(x: 24, y: lo.keysTop + 12, width: size.width - 48, height: 56)
    ctx.fill(Path(roundedRect: card, cornerRadius: 10), with: .color(colors.card.opacity(0.97)))
    ctx.stroke(Path(roundedRect: card, cornerRadius: 10), with: .color(colors.accent.opacity(0.65)), lineWidth: 1)
    let converted = phase >= 0.62
    if !converted {
      let selW = CGFloat(min(1, max(0.3, phase / 0.42))) * 108
      let sel = CGRect(x: card.midX - 54, y: card.midY - 12, width: selW, height: 24)
      ctx.fill(Path(roundedRect: sel, cornerRadius: 4), with: .color(colors.accent.opacity(0.28)))
    }
    ctx.draw(
      Text(converted ? "ഞാൻ വരാം" : "njan varam")
        .font(.custom(converted ? AppFonts.sulekha : AppFonts.sans, size: converted ? 18 : 15))
        .foregroundColor(colors.ink),
      at: CGPoint(x: card.midX, y: card.midY))
    if phase >= 0.44 && phase < 0.78 {
      let chipPt = CGPoint(x: lo.barRect.minX + 54, y: lo.barRect.midY)
      drawPointer(in: &ctx, at: chipPt, ripple: (phase - 0.44) / 0.34)
    }
  }

  private func drawPriorityLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    let activeIdx = phase < 0.34 ? 0 : (phase < 0.67 ? 1 : 2)
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["Auto", "Mozhi", "Natural"], activeIndex: activeIdx)
    let card = CGRect(x: 16, y: lo.keysTop + 14, width: size.width - 32, height: 84)
    ctx.fill(Path(roundedRect: card, cornerRadius: 10), with: .color(colors.card.opacity(0.97)))
    ctx.stroke(Path(roundedRect: card, cornerRadius: 10), with: .color(colors.accent.opacity(0.65)), lineWidth: 1)
    let labels = [
      ("Auto", "Balances everyday Manglish & Mozhi"),
      ("Mozhi", "Follows strict Mozhi rules as typed"),
      ("Natural", "Prefers common spoken Malayalam words"),
    ]
    ctx.draw(
      Text(labels[activeIdx].0).font(.custom(AppFonts.sansBold, size: 14)).foregroundColor(colors.ink),
      at: CGPoint(x: card.midX, y: card.midY - 14))
    ctx.draw(
      Text(labels[activeIdx].1).font(.caption).foregroundColor(colors.muted),
      at: CGPoint(x: card.midX, y: card.midY + 12))
  }

  private func drawUndoLesson(in ctx: inout GraphicsContext, lo: MiniLayout) {
    let showUndo = phase >= 0.32
    drawBarChips(
      in: &ctx, bar: lo.barRect,
      chips: showUndo ? ["നല്ല", "↶ Undo"] : ["നല്ല", "വീട്"],
      activeIndex: showUndo && phase >= 0.62 ? 1 : -1)
    if phase < 0.34 {
      drawHorizontalSwipe(
        in: &ctx, from: CGPoint(x: lo.bkspRect.midX, y: lo.bkspRect.midY),
        dx: -70, startP: 0.06, endP: 0.32)
    } else if phase < 0.84 {
      let undoPt = CGPoint(x: lo.barRect.minX + 106, y: lo.barRect.midY)
      drawPointer(in: &ctx, at: undoPt, ripple: max(0, (phase - 0.56) / 0.28))
    }
  }

  private func drawCustomizeLesson(
    in ctx: inout GraphicsContext, size: CGSize, lo: MiniLayout
  ) {
    drawBarChips(in: &ctx, bar: lo.barRect, chips: ["Themes", "Fonts", "VM1 code"], activeIndex: 0)
    if phase < 0.24 {
      drawPointer(in: &ctx, at: CGPoint(x: lo.symRect.midX, y: lo.symRect.midY), ripple: phase / 0.24)
      return
    }
    let panel = CGRect(x: 10, y: lo.keysTop + 4, width: size.width - 20, height: size.height - lo.keysTop - 12)
    ctx.fill(Path(roundedRect: panel, cornerRadius: 10), with: .color(colors.card.opacity(0.97)))
    ctx.stroke(Path(roundedRect: panel, cornerRadius: 10), with: .color(colors.accent.opacity(0.65)), lineWidth: 1)

    let tabs = ["Style", "Layout", "Color", "Font", "Typing"]
    let activeTab = min(tabs.count - 1, Int(((phase - 0.24) / 0.76) * Double(tabs.count)))
    let tw = (panel.width - 16 - CGFloat(tabs.count - 1) * 4) / CGFloat(tabs.count)
    for (i, t) in tabs.enumerated() {
      let r = CGRect(x: panel.minX + 8 + CGFloat(i) * (tw + 4), y: panel.minY + 10, width: tw, height: 24)
      let sel = i == activeTab
      ctx.fill(Path(roundedRect: r, cornerRadius: 12), with: .color(sel ? colors.accent : colors.soft))
      ctx.draw(
        Text(t).font(.caption2.weight(.semibold)).foregroundColor(sel ? colors.onAccent : colors.ink),
        at: CGPoint(x: r.midX, y: r.midY))
    }

    let swatches: [Color] = [
      Color(red: 0.96, green: 0.94, blue: 0.89),
      Color(red: 0.86, green: 0.92, blue: 0.85),
      Color(red: 0.86, green: 0.91, blue: 0.96),
      Color(red: 0.55, green: 0.18, blue: 0.11),
      Color(red: 0.14, green: 0.17, blue: 0.24),
    ]
    let dotY = panel.midY + 18
    let startX = panel.midX - CGFloat(swatches.count - 1) * 14
    for (i, sw) in swatches.enumerated() {
      let cx = startX + CGFloat(i) * 28
      let dot = CGRect(x: cx - 9, y: dotY - 9, width: 18, height: 18)
      ctx.fill(Path(ellipseIn: dot), with: .color(sw))
      if i == activeTab % swatches.count {
        ctx.stroke(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(colors.accent), lineWidth: 2)
      }
    }
  }

  private func drawPointer(in ctx: inout GraphicsContext, at pt: CGPoint, ripple: Double) {
    if ripple > 0.02 && ripple < 0.98 {
      let r: CGFloat = 7 + CGFloat(ripple) * 13
      ctx.stroke(
        Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
        with: .color(colors.accent.opacity((1 - ripple) * 0.75)),
        lineWidth: 2)
    }
    let outer = CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)
    ctx.fill(Path(ellipseIn: outer), with: .color(colors.accent.opacity(0.30)))
    let ring = CGRect(x: pt.x - 6.5, y: pt.y - 6.5, width: 13, height: 13)
    ctx.fill(Path(ellipseIn: ring), with: .color(Color.white.opacity(0.94)))
    let inner = CGRect(x: pt.x - 4.4, y: pt.y - 4.4, width: 8.8, height: 8.8)
    ctx.fill(Path(ellipseIn: inner), with: .color(colors.accent))
  }
}
