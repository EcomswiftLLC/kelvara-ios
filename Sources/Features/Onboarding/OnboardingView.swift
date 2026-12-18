import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: KV.Space.xl) {
                    KelvaraMark(lineWidth: 4).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: KV.Space.m) {
                        Text("A darkroom and toolbox for your photos.")
                            .kvDisplay(40)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Develop RAW, ProRAW, HEIC and JPEG with curves, masks and retouching. Enhance old or blurry photos, remove backgrounds, make collages, and resize or convert files. Photos are processed on your device and your originals are never changed.")
                            .font(KV.Font.body).foregroundStyle(KV.Palette.ash)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: KV.Space.s) {
                        Text("Kelvara is free. A small banner ad may appear at the end of your photo library, and it is the only ad.")
                            .font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("onboarding.adNote")
                    }
                }
                .padding(KV.Space.l)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .center)
            }
        }
        // Pinned, so the button is on screen in landscape and on small iPhones without scrolling.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Start editing") {
                withAnimation(.easeOut(duration: 0.3)) { appState.hasOnboarded = true }
            }
            .buttonStyle(.kvPrimaryWide)
            .accessibilityIdentifier("onboarding.start")
            .padding(.horizontal, KV.Space.l)
            .padding(.vertical, KV.Space.s)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial)
        }
        .kvScreen()
    }
}
