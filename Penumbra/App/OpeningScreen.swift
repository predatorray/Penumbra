import SwiftUI

/// How far the opening screen has got. The app keeps this, not the window, so a second window on iPad
/// goes straight to the library.
enum OpeningStage {
    case playing, leaving, done
}

/// Shown while the app starts: light crosses the mark, the name appears, and the library takes over.
/// A tap skips it. The system's launch screen has the same background, so the two read as one.
struct OpeningScreen: View {
    @Binding var stage: OpeningStage
    @State private var isLit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let showsLight = isLit || reduceMotion
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 30) {
                PenumbraMark(light: showsLight ? 1 : 0).frame(width: 112, height: 112)
                Text("Penumbra").font(.title2.weight(.medium)).tracking(1.5).foregroundStyle(Theme.text)
                    .opacity(showsLight ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: leave)
        .opacity(stage == .playing ? 1 : 0)
        .allowsHitTesting(stage == .playing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Penumbra")
        .accessibilityIdentifier("Opening")
        .accessibilityHidden(stage != .playing)
        .task {
            withAnimation(.easeInOut(duration: 0.8)) { isLit = true }
            try? await Task.sleep(for: .seconds(1.2))
            leave()
        }
    }

    private func leave() {
        guard stage == .playing else { return }
        withAnimation(.easeOut(duration: 0.35)) { stage = .leaving } completion: { stage = .done }
    }
}
