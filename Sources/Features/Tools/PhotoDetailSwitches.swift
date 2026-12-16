import SwiftUI

/// What travels with a saved file: the same two switches, words and starting values on every save screen.
struct PhotoDetailSwitches: View {
    @Binding var keepDetails: Bool
    @Binding var removePrivate: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.m) {
            row("Keep camera details",
                keepDetails ? "Date, camera and exposure settings stay in the file."
                            : "The saved file carries no photo details at all.",
                isOn: $keepDetails, id: "details.keep")
            // With no details kept there is nothing left to remove, so the switch reads as on and can't be changed.
            row("Remove location and identifying details",
                "GPS position and place names, serial numbers, owner and artist names and comments.",
                isOn: Binding(get: { removePrivate || !keepDetails }, set: { removePrivate = $0 }), id: "details.private")
                .disabled(!keepDetails)
        }
        .tint(KV.Palette.tungsten)
    }

    /// At the largest text sizes the switch goes under its words, so no word has to break to make room for it.
    @ViewBuilder
    private func row(_ title: String, _ detail: String, isOn: Binding<Bool>, id: String) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: KV.Space.s) {
                words(title, detail).accessibilityHidden(true)
                Toggle(isOn: isOn) { Text(title) }
                    .labelsHidden()
                    .accessibilityHint(Text(detail))
                    .accessibilityIdentifier(id)
            }
        } else {
            Toggle(isOn: isOn) { words(title, detail) }
                .frame(minHeight: 44)
                .accessibilityIdentifier(id)
        }
    }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(KV.Font.body).foregroundStyle(KV.Palette.paper)
            Text(detail)
                .font(KV.Font.caption)
                .foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
