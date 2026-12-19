import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Home: the library of photos being developed. iPad and wide windows get a sidebar; iPhone a single column.
struct LibraryView: View {
    @StateObject private var library = LibraryModel()
    /// Owned here so the banner survives a layout swap (rotation, iPad window resize) without a new ad request.
    @StateObject private var bannerSlot = BannerAdSlot()
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sidebarPage: SidebarPage? = .photos(.all)
    @State private var pickerItems: [PhotosPickerItem] = []

    enum SidebarPage: Hashable {
        case photos(LibraryFilter)
        case tools
        case looks
        case settings
    }

    /// The sidebar layout is for iPad. An iPhone Plus or Pro Max reports a regular width in landscape, and swapping the
    /// whole layout as it rotates closed any open dialog (the delete confirmation) and moved every control.
    private var useSidebar: Bool { hSize == .regular && UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        Group {
            if useSidebar {
                NavigationSplitView {
                    List(selection: $sidebarPage) {
                        Section("Library") {
                            ForEach(LibraryFilter.allCases) { f in
                                Label(f.title, systemImage: f.symbol).tag(SidebarPage.photos(f))
                                    .frame(minHeight: 36)
                            }
                        }
                        Section("Tools") {
                            Label("All tools", systemImage: "square.grid.2x2").tag(SidebarPage.tools)
                                .frame(minHeight: 36)
                                .accessibilityIdentifier("sidebar.tools")
                        }
                        Section("Kelvara") {
                            Label("Presets and LUTs", systemImage: "camera.filters").tag(SidebarPage.looks)
                            Label("Settings", systemImage: "gearshape").tag(SidebarPage.settings)
                        }
                    }
                    .navigationTitle("Kelvara")
                    .scrollContentBackground(.hidden)
                    .background(KV.Palette.slate)
                    .navigationSplitViewColumnWidth(min: typeSize.isAccessibilitySize ? 340 : 220,
                                                    ideal: typeSize.isAccessibilitySize ? 400 : KV.Layout.sidebar,
                                                    max: typeSize.isAccessibilitySize ? 460 : 320)
                } detail: {
                    NavigationStack {
                        switch sidebarPage ?? .photos(.all) {
                        case .photos(let f):
                            LibraryGrid(library: library, bannerSlot: bannerSlot, wideLayout: true)
                                .onAppear { library.filter = f }
                                .onChangeCompat(of: sidebarPage) { _, page in
                                    if case .photos(let nf) = page { library.filter = nf }
                                }
                        case .tools:
                            ToolsView { library.tool = ToolRequest(tool: $0) }
                                .navigationBarTitleDisplayMode(.inline)
                        case .looks:
                            LooksManagerView()
                        case .settings:
                            SettingsView()
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                TabView {
                    NavigationStack {
                        LibraryGrid(library: library, bannerSlot: bannerSlot, wideLayout: false)
                            .toolbar { settingsButton }
                    }
                    .tabItem { Label("Library", systemImage: "photo.on.rectangle") }
                    NavigationStack {
                        ToolsView { library.tool = ToolRequest(tool: $0) }
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { settingsButton }
                    }
                    .tabItem { Label("Tools", systemImage: "square.grid.2x2") }
                }
            }
        }
        .environmentObject(library)
        .tint(KV.Palette.tungsten)
        .overlay {
            if library.preparingTool {
                HStack(spacing: KV.Space.s) {
                    ProgressView().tint(KV.Palette.paper)
                    Text("Preparing the photo").font(KV.Font.callout).foregroundStyle(KV.Palette.paper)
                }
                .padding(.horizontal, KV.Space.l).padding(.vertical, KV.Space.m)
                .kvPanel(radius: KV.Radius.tile)
                .accessibilityElement(children: .combine)
            }
        }
        // Everything below is attached above both layouts, so rotating or resizing the window never closes it.
        .sheet(isPresented: $library.showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { library.showSettings = false }
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
        .photosPicker(isPresented: $library.showPicker, selection: $pickerItems, maxSelectionCount: 50, matching: .images,
                      preferredItemEncoding: .current)
        .onChangeCompat(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            library.importPicked(items)
            pickerItems = []
        }
        .fileImporter(isPresented: $library.showFiles, allowedContentTypes: [.image, .rawImage], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls) }
        }
        .alert((library.confirmDelete?.count ?? 0) == 1 ? "Delete this photo?" : "Delete \((library.confirmDelete?.count ?? 0)) photos?",
               isPresented: Binding(get: { library.confirmDelete != nil }, set: { if !$0 { library.confirmDelete = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button((library.confirmDelete?.count ?? 0) == 1 ? "Delete photo" : "Delete photos", role: .destructive) {
                if let ids = library.confirmDelete { library.delete(ids) }
                library.selecting = false
            }
        } message: {
            let n = library.confirmDelete?.count ?? 0
            Text(n == 1 ? "This removes the photo and its edits from Kelvara. Photos in your library are not affected."
                 : "This removes \(n) photos and their edits from Kelvara. Photos in your library are not affected.")
        }
        .alert("Import problem", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(library.errorMessage ?? "") }
        // Presented here, above both layouts, so rotating or resizing the window never closes the editor or an export.
        .fullScreenCover(item: $library.editor) { model in
            EditorView(model: model) { library.editor = nil }
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
        .background {
            // On its own view, so it does not compete with the editor's cover.
            Color.clear.fullScreenCover(item: $library.tool) { request in
                ToolHost(request: request) { library.tool = nil }
                    .environmentObject(library)
            }
        }
        .sheet(item: $library.exportBatch) { batch in
            ExportSheet(projects: batch.projects)
        }
    }

    private var settingsButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { library.showSettings = true } label: {
                Image(systemName: "gearshape").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Text("Settings"))
            .accessibilityIdentifier("library.settings")
        }
    }
}

struct LibraryGrid: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var bannerSlot: BannerAdSlot
    let wideLayout: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KV.Space.l) {
                header
                if library.projects.isEmpty && library.importProgress == nil {
                    emptyState
                } else {
                    if !wideLayout { filterChips }
                    grid
                    if library.visible.isEmpty {
                        Text("No photos match this filter.").font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                    } else {
                        // Banner only at the end of real content (never on the editor, empty states or export).
                        KVInlineBanner(slot: bannerSlot)
                    }
                }
            }
            .padding(.horizontal, KV.Space.m)
            .padding(.bottom, KV.Space.xxl)
        }
        .kvScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { if library.selecting { selectionBar } }
        // While photos are being picked the selection bar takes the tab bar's place, which a landscape phone needs.
        .toolbar(library.selecting ? .hidden : .automatic, for: .tabBar)
        .overlay(alignment: .top) {
            if let notice = library.noticeMessage {
                Text(notice).font(KV.Font.label).foregroundStyle(KV.Palette.onTungsten)
                    .padding(.horizontal, KV.Space.m).padding(.vertical, 10)
                    .background(KV.Palette.tungsten, in: Capsule())
                    .padding(.top, 8)
                    .task(id: notice) {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        library.noticeMessage = nil
                    }
            }
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center, spacing: KV.Space.m) {
            KelvaraMark(lineWidth: 3).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Kelvara").kvDisplay(30).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
            }
            Spacer()
        }
        .padding(.top, KV.Space.s)
    }

    private var subtitle: String {
        if let p = library.importProgress { return "Importing \(p.done) of \(p.total)" }
        let n = library.projects.count
        return n == 0 ? "Photo editor and tools" : (n == 1 ? "1 photo" : "\(n) photos")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            Text("Develop your photos with full control.")
                .kvDisplay(34)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            // The three ways to start come first, under the headline, so they are on screen without scrolling on the
            // smallest iPhone; the list of what the app does follows.
            VStack(spacing: KV.Space.s) {
                Button { library.showPicker = true } label: { Label("Choose photos", systemImage: "photo.on.rectangle") }
                    .buttonStyle(.kvPrimaryWide)
                    .accessibilityIdentifier("library.choose")
                Button { library.showFiles = true } label: { Label("Import from Files", systemImage: "folder") }
                    .buttonStyle(.kvSecondaryWide)
                    .accessibilityIdentifier("library.files")
                Button { library.addSamples() } label: { Label("Try with sample photos", systemImage: "sparkles.rectangle.stack") }
                    .buttonStyle(.kvSecondaryWide)
                    .accessibilityIdentifier("library.samples")
            }
            .frame(maxWidth: 480)
            VStack(alignment: .leading, spacing: KV.Space.m) {
                feature("camera.aperture", "RAW and ProRAW", "Developed from the raw data, with white balance and exposure in the RAW decoder.")
                feature("circle.lefthalf.filled", "Masks, curves and grading", "Local edits, per-channel curves and three-way color grading.")
                feature("wand.and.stars", "Enhance and repair", ModelKind.supportedBySystem
                    ? "Upscale, unblur, colorize and restore with on‑device models."
                    : "Unblur, sharpen faces and repair old photos on your device.")
                feature("square.grid.2x2", "Tools for finished photos", "Cut-outs, collages, ID photos, resize, convert and more.")
            }
        }
        .padding(.top, KV.Space.l)
        .readableWidth()
    }

    private func feature(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: KV.Space.m) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(KV.Palette.tungsten).frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                Text(text).font(KV.Font.callout).foregroundStyle(KV.Palette.ash).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: KV.Space.s) {
                ForEach(LibraryFilter.allCases) { f in
                    KVChip(title: f.title, selected: library.filter == f) { library.filter = f }
                }
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: wideLayout ? 200 : 150), spacing: KV.Space.s)], spacing: KV.Space.s) {
            ForEach(library.visible) { project in
                cell(project)
            }
        }
    }

    private func cell(_ project: Project) -> some View {
        let selected = library.selection.contains(project.id)
        return Button {
            if library.selecting {
                if selected { library.selection.remove(project.id) } else { library.selection.insert(project.id) }
            } else {
                open(project)
            }
        } label: {
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(KV.Palette.raised)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let img = library.thumbnail(for: project.id) {
                            // The filled image is larger than the square; it must not take touches meant for its neighbours.
                            Image(uiImage: img).resizable().scaledToFill().allowsHitTesting(false)
                        }
                    }
                    .clipped()
                    .contentShape(Rectangle())
                    .id("\(project.id)-\(library.thumbRevision)")
                HStack(spacing: 4) {
                    if project.isRAW { badge("RAW") }
                    if !project.recipe.isUnedited { badge("Edited") }
                }
                .padding(6)
                if library.selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(selected ? KV.Palette.tungsten : KV.Palette.paper)
                        .shadow(radius: 2)
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: KV.Radius.chip))
            .contentShape(RoundedRectangle(cornerRadius: KV.Radius.chip))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityName(project)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library.cell")
        .contextMenu { cellActions(project) }
        // The same actions in plain sight, for anyone who does not know about touch and hold.
        .overlay(alignment: .topTrailing) {
            if !library.selecting {
                Menu {
                    cellActions(project)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(KV.Palette.paper)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.6), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Actions for \(project.displayName)"))
                .accessibilityIdentifier("library.actions")
            }
        }
    }

    @ViewBuilder
    private func cellActions(_ project: Project) -> some View {
        Button { open(project) } label: { Label("Edit", systemImage: "slider.horizontal.3") }
        Button { library.exportBatch = ExportBatch(projects: [project]) } label: { Label("Export", systemImage: "square.and.arrow.up") }
        ForEach([AppTool.enhance, .cutout, .design]) { tool in
            Button { library.open(tool, with: project) } label: { Label(tool.title, systemImage: tool.symbol) }
        }
        Button { library.copyEdits(from: project) } label: { Label("Copy edits", systemImage: "doc.on.doc") }
        Button { library.pasteEdits(to: [project.id]) } label: { Label("Paste edits", systemImage: "doc.on.clipboard") }
            .disabled(EditClipboard.shared.recipe == nil)
        Button { library.duplicate(project) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Divider()
        Button(role: .destructive) { library.confirmDelete = [project.id] } label: { Label("Delete", systemImage: "trash") }
    }

    private func accessibilityName(_ p: Project) -> String {
        var parts = [p.displayName]
        if p.isRAW { parts.append("RAW") }
        parts.append(p.recipe.isUnedited ? "not edited" : "edited")
        return parts.joined(separator: ", ")
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.system(.caption2).weight(.semibold))
            .foregroundStyle(KV.Palette.paper)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.black.opacity(0.6), in: Capsule())
    }

    private func open(_ project: Project) {
        do {
            let model = try EditorModel(project: project)
            model.onChange = { [weak library] p in library?.updated(p) }
            model.onThumbnail = { [weak library] in library?.thumbnailsChanged() }
            library.editor = model
        } catch {
            library.errorMessage = "This photo can't be opened. Its original file may be damaged."
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !library.projects.isEmpty {
                Button(library.selecting ? "Done" : "Select") {
                    library.selecting.toggle()
                    if !library.selecting { library.selection = [] }
                }
                .accessibilityIdentifier("library.select")
            }
            Menu {
                Button { library.showPicker = true } label: { Label("From Photos", systemImage: "photo.on.rectangle") }
                Button { library.showFiles = true } label: { Label("From Files", systemImage: "folder") }
                Button { library.addSamples() } label: { Label("Sample photos", systemImage: "sparkles.rectangle.stack") }
            } label: {
                Image(systemName: "plus").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Text("Import photos"))
            .accessibilityIdentifier("library.import")
        }
    }

    private var selectionBar: some View {
        // Icons and words where they fit; words only on the narrowest phones, so no label ever wraps ("Ex-port").
        ViewThatFits(in: .horizontal) {
            selectionButtons(icons: true)
            selectionButtons(icons: false)
        }
        .padding(KV.Space.m)
        .frame(maxWidth: .infinity)
        .background(KV.Palette.slate)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func selectionButtons(icons: Bool) -> some View {
        let ids = library.selection
        return HStack(spacing: KV.Space.s) {
            Button { library.pasteEdits(to: ids) } label: {
                selectionLabel("Paste edits", systemImage: "doc.on.clipboard", icon: icons)
            }
            .buttonStyle(KVButtonStyle(kind: .secondary, horizontalPadding: icons ? KV.Space.l : KV.Space.m))
            .disabled(ids.isEmpty || EditClipboard.shared.recipe == nil)
            Button {
                library.exportBatch = ExportBatch(projects: library.projects.filter { ids.contains($0.id) })
            } label: {
                selectionLabel("Export", systemImage: "square.and.arrow.up", icon: icons)
            }
            .buttonStyle(KVButtonStyle(kind: .primary, horizontalPadding: icons ? KV.Space.l : KV.Space.m))
            .disabled(ids.isEmpty)
            Button(role: .destructive) { library.confirmDelete = ids } label: { Image(systemName: "trash").frame(minWidth: 28) }
                .buttonStyle(KVButtonStyle(kind: .secondary, horizontalPadding: icons ? KV.Space.l : KV.Space.m))
                .disabled(ids.isEmpty)
                .accessibilityLabel(Text("Delete selected"))
        }
    }

    @ViewBuilder
    private func selectionLabel(_ title: String, systemImage: String, icon: Bool) -> some View {
        Group {
            if icon { Label(title, systemImage: systemImage) } else { Text(title) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

struct ExportBatch: Identifiable {
    let id = UUID()
    let projects: [Project]
}

extension EditorModel: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
