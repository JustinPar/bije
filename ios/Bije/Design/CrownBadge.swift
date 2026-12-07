import SwiftUI

extension View {
    /// The group's king: a small 👑 on top of the avatar. Nothing otherwise.
    func crowned(_ isKing: Bool) -> some View {
        overlay(alignment: .top) {
            if isKing {
                Text("👑")
                    .font(.system(size: 16))
                    .offset(y: -12)
                    .accessibilityLabel("Roi de la conversation")
                    .accessibilityIdentifier("crown")
            }
        }
    }
}
