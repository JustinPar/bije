import SwiftUI

/// Pill above the composer ("Résumer ce que j'ai raté").
struct PillButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Theme.Spacing.l)
                .frame(minHeight: Theme.Size.minTapTarget)
                .foregroundStyle(Theme.Palette.onBrand)
                .background(Theme.Palette.primary, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct OfflineBanner: View {
    /// The Bijoux tab says only « Hors ligne » (nothing waits to be sent there).
    var text = "Hors ligne — les messages partiront dès le retour du réseau"

    var body: some View {
        Label(text, systemImage: "wifi.slash")
            .font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.s)
            .padding(.horizontal, Theme.Spacing.l)
            #if os(macOS)
            // Its own height only: a material reaches into the safe area, here the window's toolbar,
            // and took the clicks meant for the conversation's header.
            .background(.thinMaterial, ignoresSafeAreaEdges: [])
            #else
            .background(.thinMaterial)
            #endif
            .accessibilityIdentifier("offline-banner")
    }
}

extension View {
    /// The offline banner under the navigation bar of a pushed screen (inline title). Applied
    /// inside the NavigationStack: around it, the bar's buttons draw over a top inset. The list
    /// shows the banner as its first row instead, since a top bar hides its large title.
    @ViewBuilder
    func offlineBanner(_ isOffline: Bool) -> some View {
        if #available(iOS 26, macOS 26, *) {
            // A bar the scroll view knows about: the large title stays in place above it.
            safeAreaBar(edge: .top, spacing: 0) {
                if isOffline { OfflineBanner() }
            }
            .animation(.default, value: isOffline)
        } else {
            safeAreaInset(edge: .top, spacing: 0) {
                if isOffline { OfflineBanner() }
            }
            .animation(.default, value: isOffline)
        }
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(message))
    }
}

#Preview("Chrome") {
    VStack(spacing: 24) {
        OfflineBanner()
        PillButton(title: "Résumer ce que j'ai raté", systemImage: "sparkles") {}
        EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "Pas encore de conversation",
                       message: "Touche le crayon pour écrire à quelqu'un.")
    }
}
