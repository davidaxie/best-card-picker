import SwiftUI
import CardPickerCore

/// The privacy policy and support pages, kept in one place so they can move
/// with a one-line change.
enum AppLinks {
    static let privacyPolicy = URL(string: "https://davidaxie.github.io/apps/best-card-picker/privacy/")!
    static let support = URL(string: "https://davidaxie.github.io/apps/best-card-picker/support/")!
    /// The support address both apps share, set once it exists. While nil,
    /// About shows no email row; the support page has the address.
    static let supportEmail: String? = nil
    static var supportMail: URL? { supportEmail.flatMap { URL(string: "mailto:\($0)") } }
}

/// The app's name, version and build, from Info.plist.
struct AppInfo {
    var name: String
    /// "Version 1.0 (2)": the version, then the build.
    var version: String

    init(_ info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? ""
        let number = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        version = "Version \(number) (\(build))"
    }
}

/// Settings > About: version, disclaimer, privacy policy and support links,
/// and the store list's license, which BSD-3-Clause asks to ship with the app.
struct AboutView: View {
    private let info = AppInfo()

    var body: some View {
        List {
            Section {
                VStack(spacing: 4) {
                    Text(info.name).font(.title2.bold())
                    Text(info.version).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("appVersion")
            }
            Section("Disclaimer") {
                Text("Card Picker is not affiliated with or endorsed by any card issuer or card network. Card and network names are trademarks of their owners.")
                Text("Earn rates come from public issuer information and can change. Check with your issuer before relying on them; your card agreement wins.")
            }
            Section {
                Link(destination: AppLinks.privacyPolicy) { Label("Privacy policy", systemImage: "hand.raised") }
                    .accessibilityIdentifier("privacyPolicyLink")
                Link(destination: AppLinks.support) { Label("Support", systemImage: "questionmark.circle") }
                    .accessibilityIdentifier("supportLink")
                if let mail = AppLinks.supportMail {
                    Link(destination: mail) { Label("Email support", systemImage: "envelope") }
                        .accessibilityIdentifier("supportEmailLink")
                }
            } footer: {
                Text("No account, no tracking. Your cards stay on this iPhone unless you export them. Only Apple Maps goes online, and Offline mode turns it off.")
            }
            Section("Acknowledgments") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The store list is built from the name-suggestion-index, used under this license:")
                    LicenseText(markdown: BrandIndex.licenseText)
                }
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A license file's Markdown as plain paragraphs, with a heading in bold
/// instead of its "#" marks. The words are shown exactly as written.
private struct LicenseText: View {
    let markdown: String

    var body: some View {
        ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
            if paragraph.hasPrefix("#") {
                Text(paragraph.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text(paragraph).font(.footnote)
            }
        }
    }

    private var paragraphs: [String] {
        markdown.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
