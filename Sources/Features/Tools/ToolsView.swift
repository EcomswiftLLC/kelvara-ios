import SwiftUI

/// The index of every tool: a tab on iPhone, a sidebar page on iPad.
struct ToolsView: View {
    var open: (AppTool) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KV.Space.l) {
                KVHeader(title: "Tools", subtitle: "Choose a tool, then a photo. Everything runs on your device.")
                ForEach(AppTool.Group.allCases) { group in
                    VStack(alignment: .leading, spacing: KV.Space.s) {
                        KVSectionTitle(text: group.title)
                        // Two columns where there is room (iPad), one on iPhone.
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: KV.Space.s, alignment: .top)],
                                  spacing: KV.Space.s) {
                            ForEach(group.tools) { row($0) }
                        }
                    }
                }
            }
            .padding(.horizontal, KV.Space.m)
            .padding(.top, KV.Space.s)
            .padding(.bottom, KV.Space.xxl)
            .readableWidth(820)
        }
        .kvScreen()
        .accessibilityIdentifier("tools.list")
    }

    private func row(_ tool: AppTool) -> some View {
        // At the largest text sizes the icon sits above the words, so they get the full width of the card.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: KV.Space.s))
            : AnyLayout(HStackLayout(alignment: .top, spacing: KV.Space.m))
        return Button { open(tool) } label: {
            layout {
                Image(systemName: tool.symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(KV.Palette.tungsten)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                    Text(tool.blurb).font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(KV.Space.m)
            // Titles line up across a row, whatever the length of the text under them.
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity, alignment: .topLeading)
            .kvPanel(radius: KV.Radius.tile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("tools.\(tool.rawValue)")
    }
}

/// Puts the chosen tool on screen, above both library layouts.
struct ToolHost: View {
    let request: ToolRequest
    var onClose: () -> Void

    var body: some View {
        Group {
            switch request.tool {
            case .enhance: EnhanceHome(initial: request.photos, onClose: onClose)
            case .cutout: DesignHome(tool: .cutout, initial: request.photos, onClose: onClose)
            case .design: DesignHome(tool: .text, initial: request.photos, onClose: onClose)
            case .collage: framed { CollageView() }
            case .idPhoto: framed { PassportView() }
            case .watermark: framed { WatermarkView() }
            case .resize: framed { ResizeView() }
            case .compress: framed { CompressView() }
            case .convert: framed { ConvertView() }
            case .details: framed { MetadataView() }
            }
        }
        .preferredColorScheme(.dark)
        .tint(KV.Palette.tungsten)
    }

    private func framed<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", action: onClose).accessibilityIdentifier("tool.close")
                    }
                }
        }
    }
}
