import SwiftUI

@main
struct VaramozhiKeyboardApp: App {
  var body: some Scene {
    WindowGroup {
      ContentView()
    }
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

struct ContentView: View {
  @State private var scratchpad = ""
  @State private var updateState: UpdateState = .checking

  private static let versionFeedUrl = URL(string: "https://cibu.github.io/varamozhi/version.json")!
  private static let guideUrl = URL(string: "https://cibu.github.io/varamozhi/#guide")!

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          headerCard
          updateCard
          setupCard
          privacyBadge
          tryCard
        }
        .padding(16)
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle("Varamozhi Keyboard")
      .task {
        await checkForUpdates()
      }
    }
  }

  private var appVersion: String {
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.6.0"
  }

  private var manualUpdateUrl: URL {
    URL(string: "https://cibu.github.io/varamozhi/update.html?p=ios&v=\(appVersion)")!
  }

  private var headerCard: some View {
    HStack(spacing: 14) {
      ZStack {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(Color(red: 22/255, green: 33/255, blue: 58/255))
          .frame(width: 56, height: 56)
        Text("വ")
          .font(.system(size: 32, weight: .bold))
          .foregroundStyle(Color(red: 244/255, green: 241/255, blue: 234/255))
      }
      VStack(alignment: .leading, spacing: 4) {
        Text("വരമൊഴി കീബോർഡ്")
          .font(.headline)
        Text("Phonetic Malayalam typing · v\(appVersion)")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      Spacer()
    }
    .padding(14)
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private var updateCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch updateState {
      case .checking:
        HStack(spacing: 10) {
          ProgressView()
            .controlSize(.small)
          Text("Checking for updates…")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Spacer()
        }
      case .upToDate(let latest):
        HStack(spacing: 8) {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(Color(red: 42/255, green: 157/255, blue: 143/255))
          Text("Up to date (v\(latest))")
            .font(.subheadline.weight(.semibold))
          Spacer()
          Button {
            Task { await checkForUpdates() }
          } label: {
            Image(systemName: "arrow.clockwise")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Re-check for updates")
        }
      case .updateAvailable(let latest, let downloadUrl, let summary):
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
              .foregroundStyle(Color(red: 217/255, green: 145/255, blue: 38/255))
            Text("Update available: v\(appVersion) → v\(latest)")
              .font(.subheadline.weight(.semibold))
            Spacer()
          }
          if !summary.isEmpty {
            Text(summary)
              .font(.footnote)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          Link(destination: downloadUrl) {
            Label("Download v\(latest) (.ipa)", systemImage: "arrow.down.circle")
              .font(.subheadline.weight(.semibold))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 10)
              .background(Color(red: 224/255, green: 159/255, blue: 62/255))
              .foregroundStyle(Color(red: 22/255, green: 33/255, blue: 58/255))
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
        }
      case .offline:
        HStack(spacing: 8) {
          Image(systemName: "arrow.down.circle")
            .foregroundStyle(.secondary)
          Text("v\(appVersion) installed")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Spacer()
        }
      }

      HStack(spacing: 10) {
        Link(destination: manualUpdateUrl) {
          Label(
            isOfflineState ? "Check updates" : "Release notes",
            systemImage: isOfflineState ? "arrow.down.circle" : "doc.text"
          )
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(Color(uiColor: .tertiarySystemFill))
            .foregroundStyle(.primary)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        Link(destination: Self.guideUrl) {
          Label("Typing guide", systemImage: "book")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(Color(red: 22/255, green: 33/255, blue: 58/255))
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
      }
    }
    .padding(14)
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private var isOfflineState: Bool {
    if case .offline = updateState { return true }
    return false
  }

  private var setupCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Enable on iPhone")
        .font(.headline)
      stepRow(1, "Open Settings → General → Keyboard → Keyboards.")
      stepRow(2, "Tap Add New Keyboard… and choose Varamozhi Keyboard.")
      stepRow(3, "Tap the globe button in any app to switch to Varamozhi Keyboard.")
      stepRow(4, "Touch and hold 1#൧ on the keyboard to change its theme, keycaps, sizes, colors and fonts.")
    }
    .padding(14)
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private func stepRow(_ num: Int, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Text("\(num)")
        .font(.caption.weight(.bold))
        .frame(width: 22, height: 22)
        .background(Color(red: 224/255, green: 159/255, blue: 62/255).opacity(0.25))
        .clipShape(Circle())
      Text(text)
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var privacyBadge: some View {
    HStack(spacing: 10) {
      Image(systemName: "lock.shield.fill")
        .foregroundStyle(Color(red: 22/255, green: 33/255, blue: 58/255))
      Text("Keyboard runs 100% offline with Allow Full Access disabled; no keystrokes ever leave your device. Only this setup app checks version.json for updates.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private var tryCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Try it here")
        .font(.headline)
      TextEditor(text: $scratchpad)
        .frame(minHeight: 120)
        .padding(8)
        .background(Color(uiColor: .systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
    }
    .padding(14)
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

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
