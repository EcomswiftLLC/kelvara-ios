import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject private var ads = AdsManager.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var storage = ""

    var body: some View {
        List {
            Section {
                NavigationLink { LooksManagerView() } label: { KVRow(title: "Presets and LUTs", symbol: "camera.filters", showsChevron: false) }
                KVRow(title: "Storage used by Kelvara", symbol: "internaldrive", value: storage, showsChevron: false)
                    .accessibilityElement(children: .combine)
            } footer: {
                Text("Photos you import are copied into Kelvara so the original is never changed. Deleting a photo here never touches your Photos library.")
            }
            Section("Privacy") {
                // The same row in every region: a button where Google requires the choices to be reachable, a plain
                // line saying so everywhere else.
                switch ads.privacyOptions {
                case .required:
                    Button { ads.presentPrivacyOptions() } label: { KVRow(title: "Ad privacy choices", symbol: "hand.raised") }
                        .accessibilityHint("Opens Google's ad privacy choices")
                case .notRequired:
                    KVRow(title: "Ad privacy choices", symbol: "hand.raised", detail: "Not required in your region", muted: true, showsChevron: false)
                        .accessibilityElement(children: .combine)
                case .unknown:
                    KVRow(title: "Ad privacy choices", symbol: "hand.raised", detail: "Not loaded yet", muted: true, showsChevron: false)
                        .accessibilityElement(children: .combine)
                }
                Button { openURL(AppInfo.privacyURL) } label: { KVRow(title: "Privacy policy", symbol: "lock.shield", external: true) }
                Button { openURL(AppInfo.termsURL) } label: { KVRow(title: "Terms of use", symbol: "doc.text", external: true) }
            }
            Section("Support") {
                Button { openURL(AppInfo.supportURL) } label: { KVRow(title: "Help and support", symbol: "questionmark.circle", external: true) }
                ReportAdButton { KVRow(title: AdReport.title, symbol: "exclamationmark.bubble", external: true) }
            }
            Section("About") {
                NavigationLink { CreditsView() } label: { KVRow(title: "Sample photo credits", symbol: "photo.artframe", showsChevron: false) }
                NavigationLink { LicensesView() } label: { KVRow(title: "Open-source licenses", symbol: "doc.plaintext", showsChevron: false) }
            }
            Section {
                KVRow(title: "Version", symbol: "info.circle", value: "\(AppInfo.version) (\(AppInfo.build))", showsChevron: false)
                    .accessibilityElement(children: .combine)
            } footer: {
                Text("Kelvara is made by Ecom Swift LLC. It is free. A banner ad from Google AdMob may appear at the end of the photo library, and it is the only ad.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(KV.Palette.graphite)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let bytes = await Task.detached { ProjectStore.shared.totalSize() }.value
            storage = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
        .accessibilityIdentifier("settings.list")
    }
}

struct CreditsView: View {
    var body: some View {
        List {
            Section {
                ForEach(SamplePhotos.all, id: \.file) { row($0.title, $0.credit) }
            } header: {
                Text("Editor samples")
            }
            Section {
                row("Portrait, about 1859", "Horatio Ross, The Metropolitan Museum of Art Open Access (public domain, CC0)")
                row("Grainy cat", "Samuel Sweet, Pexels. A copy with noise added by Ecom Swift LLC")
                row("Small portrait", "Julia Margaret Cameron, The Metropolitan Museum of Art Open Access (public domain, CC0). A low-resolution copy made by Ecom Swift LLC")
            } header: {
                Text("Enhance samples")
            } footer: {
                Text("Pexels photos are used under the Pexels License (pexels.com/license). Museum photographs are public domain (CC0). Presets, textures and the app's artwork are original work by Ecom Swift LLC.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(KV.Palette.graphite)
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ credit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(KV.Palette.paper)
            Text(credit).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Every model and SDK licence and attribution, from the bundled Licenses.json.
struct LicensesView: View {
    struct Entry: Decodable, Identifiable {
        var name: String
        var use: String
        var license: String
        var copyright: String
        var source: String
        var text: String
        var id: String { name }
    }

    private struct File: Decodable { var entries: [Entry] }

    static func load(bundle: Bundle = .main) -> [Entry] {
        guard let url = bundle.url(forResource: "Licenses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.entries
    }

    private let entries = LicensesView.load()

    var body: some View {
        List(entries) { entry in
            NavigationLink {
                ScrollView {
                    VStack(alignment: .leading, spacing: KV.Space.s) {
                        Text(entry.copyright).font(KV.Font.callout).foregroundStyle(KV.Palette.paper)
                        if let url = URL(string: entry.source) {
                            Link(entry.source, destination: url).font(KV.Font.caption)
                        }
                        Text(entry.text).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(KV.Space.m)
                    .readableWidth(KV.Layout.readable)
                }
                .kvScreen()
                .navigationTitle(entry.name)
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).foregroundStyle(KV.Palette.paper)
                    Text("\(entry.use). \(entry.license).").font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                }
                .frame(minHeight: 44, alignment: .leading)
            }
        }
        .scrollContentBackground(.hidden)
        .background(KV.Palette.graphite)
        .navigationTitle("Open-source licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LooksManagerView: View {
    @ObservedObject private var luts = LUTLibrary.shared
    @ObservedObject private var presets = UserPresets.shared
    @State private var importing = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                if presets.presets.isEmpty {
                    Text("Save a preset from the Looks tool in the editor.").foregroundStyle(KV.Palette.ash)
                }
                ForEach(presets.presets) { p in
                    Text(p.name).foregroundStyle(KV.Palette.paper).frame(minHeight: 44, alignment: .leading)
                }
                .onDelete { idx in idx.map { presets.presets[$0].id }.forEach(presets.remove) }
            } header: { Text("My presets") }
            Section {
                Button { importing = true } label: { Label("Import .cube LUTs", systemImage: "square.and.arrow.down") }
                    .frame(minHeight: 44)
                ForEach(luts.entries) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.name).foregroundStyle(KV.Palette.paper)
                        Text("\(e.dimension)-point 3D LUT").font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                .onDelete { idx in idx.map { luts.entries[$0].id }.forEach(luts.remove) }
            } header: { Text("LUTs") } footer: {
                if let errorText { Text(errorText).foregroundStyle(KV.Palette.danger) }
            }
            Section {
                ForEach(BuiltInPresets.families, id: \.self) { fam in
                    let names = BuiltInPresets.all.filter { $0.family == fam }.map(\.name).joined(separator: ", ")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fam).foregroundStyle(KV.Palette.paper)
                        Text(names).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            } header: { Text("Built-in looks") } footer: {
                Text("\(BuiltInPresets.all.count) original looks made for Kelvara.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(KV.Palette.graphite)
        .navigationTitle("Presets and LUTs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText, .text], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            errorText = nil
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { try luts.importLUT(from: url) } catch {
                    errorText = "\(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
        }
    }
}
