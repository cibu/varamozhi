import SwiftUI

@main
struct VaramozhiKeyboardApp: App {
  var body: some Scene {
    WindowGroup {
      ContentView()
    }
  }
}

struct ContentView: View {
  @State private var scratchpad = ""

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          headerCard
          setupCard
          privacyBadge
          tryCard
        }
        .padding(16)
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle("Varamozhi Keyboard")
    }
  }

  private var appVersion: String {
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.2.0"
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

  private var setupCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Enable on iPhone")
        .font(.headline)
      stepRow(1, "Open Settings → General → Keyboard → Keyboards.")
      stepRow(2, "Tap Add New Keyboard… and choose Varamozhi Keyboard.")
      stepRow(3, "Tap the globe button in any app to switch to Varamozhi Keyboard.")
      HStack(spacing: 10) {
        Link(destination: URL(string: "https://cibu.github.io/varamozhi/update.html?p=ios&v=\(appVersion)")!) {
          Label("Check updates", systemImage: "arrow.down.circle")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(uiColor: .tertiarySystemFill))
            .foregroundStyle(.primary)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        Link(destination: URL(string: "https://cibu.github.io/varamozhi/#guide")!) {
          Label("Typing guide", systemImage: "book")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(red: 22/255, green: 33/255, blue: 58/255))
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
      }
      .padding(.top, 4)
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
      Text("100% offline. Allow Full Access is not requested and nothing leaves your device.")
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
}
