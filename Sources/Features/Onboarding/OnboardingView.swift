import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: KV.Space.xl) {
                    KelvaraMark(lineWidth: 4).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: KV.Space.m) {
                        Text("A darkroom for your RAW photos.")
                            .kvDisplay(40)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Develop RAW, ProRAW, HEIC and JPEG with curves, color grading, masks and retouching. Everything runs on your device and your originals are never changed.")
                            .font(KV.Font.body).foregroundStyle(KV.Palette.ash)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: KV.Space.s) {
                        Text("Kelvara is free. Each export starts with one short ad when one is available. Editing never needs an ad.")
                            .font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Start editing") {
                        withAnimation(.easeOut(duration: 0.3)) { appState.hasOnboarded = true }
                    }
                    .buttonStyle(.kvPrimaryWide)
                    .accessibilityIdentifier("onboarding.start")
                }
                .padding(KV.Space.l)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .center)
            }
        }
        .kvScreen()
    }
}
