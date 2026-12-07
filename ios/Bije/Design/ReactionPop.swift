import SwiftUI

/// The emoji a double tap just put on a bubble (#131): it springs up over the bubble, grows a little,
/// then floats up and fades. Only a fade with « Réduire les animations ». Decoration only: not hit, not read.
struct ReactionPop: View {
    struct Shown: Equatable {
        let id = UUID()
        let emoji: String
    }

    let emoji: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0: about to appear, 1: in, 2: gone.
    @State private var phase = 0

    var body: some View {
        Text(verbatim: emoji)
            .font(.system(size: 44))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .scaleEffect(reduceMotion ? 1 : [0.2, 1, 1.15][phase])
            .offset(y: reduceMotion ? 0 : [6, 0, -18][phase])
            .opacity(phase == 1 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.5)) { phase = 1 }
                withAnimation(.easeIn(duration: 0.3).delay(0.5)) { phase = 2 }
            }
    }
}
