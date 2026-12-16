import SwiftUI
import UIKit

/// The editor. iPhone portrait: photo on top, tools and panel below. Landscape and iPad: photo on the left,
/// an inspector on the right with the tool grid and the panel. Every layout has the same controls.
struct EditorView: View {
    @StateObject var model: EditorModel
    var onClose: () -> Void

    @State private var showHistory = false
    @State private var showCopy = false
    @State private var showExport = false
    /// A tool opened from here, with this photo and its current edits.
    @State private var tool: ToolRequest?
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height * 1.05 || (hSize == .regular && geo.size.width >= 700)
            let inspectorWidth = min(KV.Layout.inspector + (geo.size.width > 1100 ? 40 : 0), geo.size.width * 0.42)
            Group {
                if wide {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            // iPad mini in portrait leaves the photo column about 430 pt wide: the compact bar fits it.
                            // iPhone SE in landscape leaves about 387 pt, which needs the tight bar (Export was cut to "Exp...").
                            let column = geo.size.width - inspectorWidth
                            topBar(compact: column < 520, tight: column < 420)
                            canvasArea
                        }
                        Rectangle().fill(KV.Palette.line).frame(width: 1)
                        inspector(width: inspectorWidth)
                    }
                } else {
                    VStack(spacing: 0) {
                        topBar(compact: true, tight: geo.size.width < 400)
                        canvasArea
                            .frame(height: geo.size.height * 0.5)
                        toolStrip
                        Rectangle().fill(KV.Palette.line).frame(height: 1)
                        panelScroll
                    }
                }
            }
        }
        .kvScreen()
        .onAppear { model.start() }
        .onChangeCompat(of: model.tool) { old, new in
            if old == .crop || new == .crop || old == .masks || new == .masks { model.render(interactive: false) }
            if new == .crop { model.compare = .off }
        }
        .onChangeCompat(of: model.showClipping) { _, _ in model.render(interactive: false) }
        // Leaving the app writes the edits at once, so nothing is lost if iOS closes it in the background.
        .onChangeCompat(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() } else { model.flush() }
        }
        .sheet(isPresented: $showHistory) { HistorySheet(model: model) }
        .sheet(isPresented: $showCopy) { CopyEditsSheet(model: model) }
        .sheet(isPresented: $showExport) {
            ExportSheet(projects: [model.project])
        }
        .fullScreenCover(item: $tool) { request in
            ToolHost(request: request) { tool = nil }
                .environmentObject(library)
        }
        .alert("Couldn't finish that", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .overlay(alignment: .center) {
            if let busy = model.busyMessage {
                HStack(spacing: KV.Space.s) {
                    ProgressView().tint(KV.Palette.paper)
                    Text(busy).font(KV.Font.callout).foregroundStyle(KV.Palette.paper)
                }
                .padding(.horizontal, KV.Space.l).padding(.vertical, KV.Space.m)
                .kvPanel(radius: KV.Radius.tile)
                .accessibilityElement(children: .combine)
            }
        }
        .overlay(alignment: .top) {
            if let notice = model.noticeMessage {
                Text(notice)
                    .font(KV.Font.label).foregroundStyle(KV.Palette.onTungsten)
                    .padding(.horizontal, KV.Space.m).padding(.vertical, 10)
                    .background(KV.Palette.tungsten, in: Capsule())
                    .padding(.top, 64)
                    .transition(.opacity)
                    .task(id: notice) {
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                        withAnimation { model.noticeMessage = nil }
                    }
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        // VoiceOver hears confirmations and progress that only appear briefly on screen.
        .onChangeCompat(of: model.noticeMessage) { _, text in
            if let text { UIAccessibility.post(notification: .announcement, argument: text) }
        }
        .onChangeCompat(of: model.busyMessage) { _, text in
            if let text { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }

    // MARK: Bars

    /// `tight`: the narrowest phones (iPhone SE, mini), where the full-size Export button would push the bar off screen.
    private func topBar(compact: Bool, tight: Bool = false) -> some View {
        HStack(spacing: compact ? 6 : KV.Space.s) {
            KVIconButton(symbol: "chevron.left", label: "Back to library") {
                model.flush()
                onClose()
            }
            .accessibilityIdentifier("editor.back")
            Spacer(minLength: 0)
            KVIconButton(symbol: "arrow.uturn.backward", label: "Undo", disabled: !model.project.canUndo) { model.undo() }
                .keyboardShortcut("z", modifiers: .command)
            KVIconButton(symbol: "arrow.uturn.forward", label: "Redo", disabled: !model.project.canRedo) { model.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            KVIconButton(symbol: "clock.arrow.circlepath", label: "History and versions") { showHistory = true }
                .accessibilityIdentifier("editor.history")
            Menu {
                Button { showCopy = true } label: { Label("Copy edits", systemImage: "doc.on.doc") }
                Button { model.pasteEdits() } label: { Label("Paste edits", systemImage: "doc.on.clipboard") }
                    .disabled(EditClipboard.shared.recipe == nil)
                Divider()
                Button(role: .destructive) { model.resetAll() } label: { Label("Reset all edits", systemImage: "arrow.counterclockwise") }
                Divider()
                ForEach([AppTool.enhance, .cutout, .design]) { kind in
                    Button { open(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(KV.Palette.paper)
                    .frame(width: 44, height: 44)
                    .background(KV.Palette.raised.opacity(0.9), in: Circle())
            }
            .accessibilityLabel(Text("More"))
            .accessibilityIdentifier("editor.more")
            Spacer(minLength: 0)
            Button {
                showExport = true
            } label: {
                // One line always: given room first (layout priority), and shrunk rather than wrapped when there is none.
                Text("Export").font(KV.Font.headline).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, tight ? 0 : (compact ? 14 : 20))
            }
            .buttonStyle(KVButtonStyle(kind: .primary, horizontalPadding: tight ? 14 : KV.Space.l, minHeight: tight ? 44 : 50))
            .layoutPriority(1)
            .keyboardShortcut("e", modifiers: .command)
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("editor.export")
        }
        .padding(.horizontal, KV.Space.s)
        .padding(.vertical, 6)
        // Like the system bars: the words stop growing here, and a long press shows them large.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Writes the edits, develops the photo and hands it to the tool.
    private func open(_ kind: AppTool) {
        guard model.busyMessage == nil else { return }
        model.flush()
        model.busyMessage = "Preparing the photo"
        let project = model.project
        let store = model.store
        Task {
            let photo = await LibraryModel.developed(project, store: store)
            model.busyMessage = nil
            if let photo {
                tool = ToolRequest(tool: kind, photos: [photo])
            } else {
                model.errorMessage = "The photo couldn't be prepared. Its original file may be damaged."
            }
        }
    }

    private var canvasArea: some View {
        ZStack(alignment: .topLeading) {
            CanvasView(model: model)
            VStack(alignment: .leading, spacing: KV.Space.s) {
                if model.showHistogram {
                    VStack(alignment: .leading, spacing: 4) {
                        HistogramView(histogram: model.histogram)
                            .frame(width: 132, height: 54)
                        Text(model.project.isRAW ? "RAW, \(megapixels)" : megapixels)
                            .font(KV.Font.caption).foregroundStyle(KV.Palette.paper)
                    }
                    .padding(8)
                    .frame(width: 148, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: KV.Radius.chip).fill(Color.black.opacity(0.62)))
                    .overlay(RoundedRectangle(cornerRadius: KV.Radius.chip).strokeBorder(KV.Palette.line))
                    // It lies on the photo, so it stays small at every text size.
                    .dynamicTypeSize(...DynamicTypeSize.large)
                }
            }
            .padding(KV.Space.s)
            .allowsHitTesting(false)
            VStack {
                Spacer()
                HStack(spacing: KV.Space.s) {
                    KVIconButton(symbol: "chart.bar.xaxis", label: model.showHistogram ? "Hide histogram" : "Show histogram",
                                 active: model.showHistogram) { model.showHistogram.toggle() }
                    KVIconButton(symbol: "exclamationmark.triangle", label: model.showClipping ? "Hide clipping" : "Show clipping",
                                 active: model.showClipping) { model.showClipping.toggle() }
                        .keyboardShortcut("j", modifiers: .command)
                        .accessibilityIdentifier("editor.clipping")
                    Spacer()
                    KVIconButton(symbol: "square.split.2x1", label: model.compare == .split ? "Hide before and after" : "Before and after",
                                 disabled: model.isCropping, active: model.compare == .split) {
                        model.compare = model.compare == .split ? .off : .split
                    }
                    .keyboardShortcut("\\", modifiers: .command)
                    .accessibilityIdentifier("editor.compare")
                    holdToCompare
                }
                .padding(KV.Space.s)
            }
        }
    }

    private var megapixels: String { String(format: "%.1f MP", model.project.megapixels) }

    /// Shows the original while held.
    private var holdToCompare: some View {
        Image(systemName: model.showingOriginal ? "eye.fill" : "eye")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(model.showingOriginal ? KV.Palette.onTungsten : KV.Palette.paper)
            .frame(width: 44, height: 44)
            .background(model.showingOriginal ? KV.Palette.tungsten : KV.Palette.raised.opacity(0.9), in: Circle())
            .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, perform: {}, onPressingChanged: { pressing in
                model.showingOriginal = pressing
            })
            .accessibilityElement()
            .accessibilityLabel(Text("Show original"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.showingOriginal.toggle() }
    }

    private var toolStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(EditorTool.allCases) { tool in
                        toolButton(tool).id(tool)
                    }
                }
                .padding(.horizontal, KV.Space.s)
            }
            .onChangeCompat(of: model.tool) { _, t in withAnimation { proxy.scrollTo(t, anchor: .center) } }
            .onAppear { proxy.scrollTo(model.tool, anchor: .center) }
            .accessibilityIdentifier("editor.tools")
        }
        .padding(.vertical, 4)
    }

    private func toolButton(_ tool: EditorTool) -> some View {
        let selected = model.tool == tool
        return Button {
            model.tool = tool
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tool.symbol).font(.system(size: 18, weight: selected ? .semibold : .regular))
                Text(tool.title).font(.system(.caption).weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? KV.Palette.tungsten : KV.Palette.ash)
            .frame(minWidth: 62, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tool.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tool.\(tool.rawValue)")
    }

    private func inspector(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            if vSize == .compact {
                // iPhone landscape: a single scrolling row leaves the panel most of the height.
                toolStrip
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                    ForEach(EditorTool.allCases) { toolButton($0) }
                }
                .padding(KV.Space.s)
            }
            Rectangle().fill(KV.Palette.line).frame(height: 1)
            panelScroll
        }
        .frame(width: width)
        .background(KV.Palette.slate)
    }

    private var panelScroll: some View {
        GeometryReader { geo in
            ScrollView {
                panel
                    .padding(KV.Space.m)
                    .padding(.bottom, KV.Space.xl)
            }
            .environment(\.kvPanelViewport, geo.size.height)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("editor.panel")
        }
    }

    @ViewBuilder
    private var panel: some View {
        switch model.tool {
        case .looks: LooksPanel(model: model)
        case .light: LightPanel(model: model)
        case .color: ColorPanel(model: model)
        case .curves: CurvesPanel(model: model)
        case .mixer: MixerPanel(model: model)
        case .grading: GradingPanel(model: model)
        case .masks: MasksPanel(model: model)
        case .retouch: RetouchPanel(model: model)
        case .detail: DetailPanel(model: model)
        case .lens: LensPanel(model: model)
        case .effects: EffectsPanel(model: model)
        case .crop: CropPanel(model: model)
        }
    }
}

struct HistorySheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var versionName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        versionName = ""
                        naming = true
                    } label: { Label("Save current edits as a version", systemImage: "plus.circle") }
                        .frame(minHeight: 44)
                    ForEach(model.project.versions) { v in
                        HStack(spacing: KV.Space.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.name).foregroundStyle(KV.Palette.paper)
                                Text(v.date.formatted(date: .abbreviated, time: .shortened)).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                            }
                            Spacer()
                            Button("Restore") {
                                model.restoreVersion(v)
                                dismiss()
                            }
                            // Borderless, so each button in the row takes only its own taps.
                            .buttonStyle(.borderless)
                            .foregroundStyle(KV.Palette.tungsten)
                            .frame(minWidth: 44, minHeight: 44)
                            Menu {
                                Button(role: .destructive) { model.deleteVersion(v) } label: { Label("Delete version", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .foregroundStyle(KV.Palette.paper)
                                    // 48, not 44: iOS 26 draws a half-height sheet slightly smaller on iPhone.
                                    .frame(width: 48, height: 48)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Actions for \(v.name)"))
                        }
                        .swipeActions {
                            Button(role: .destructive) { model.deleteVersion(v) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                } header: {
                    Text("Versions")
                } footer: {
                    Text("Versions keep a full set of edits. Restoring one adds a step to the history, so nothing is lost.")
                }
                Section("History") {
                    ForEach(Array(Array(model.project.history.enumerated()).reversed()), id: \.offset) { i, entry in
                        Button {
                            model.jump(to: i)
                        } label: {
                            HStack {
                                Text(entry.label).foregroundStyle(KV.Palette.paper)
                                Spacer()
                                if i == model.project.historyIndex {
                                    Image(systemName: "checkmark").foregroundStyle(KV.Palette.tungsten)
                                        .accessibilityLabel(Text("Current"))
                                }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(KV.Palette.slate)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Save version", isPresented: $naming) {
                TextField("Version name", text: $versionName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { model.saveVersion(named: versionName) }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}

struct CopyEditsSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var groups: Set<EditGroup> = EditClipboard.shared.groups

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(EditGroup.allCases) { g in
                        Toggle(isOn: Binding(get: { groups.contains(g) }, set: { on in
                            if on { groups.insert(g) } else { groups.remove(g) }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title)
                                if !model.recipe.editedGroups.contains(g) {
                                    Text("Not edited").font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                                }
                            }
                        }
                        .tint(KV.Palette.tungsten)
                    }
                } footer: {
                    Text("Paste them on another photo from its More menu, or on several photos at once from the library.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(KV.Palette.slate)
            .navigationTitle("Copy edits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copy") {
                        model.copyEdits(groups: groups)
                        dismiss()
                    }
                    .disabled(groups.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
