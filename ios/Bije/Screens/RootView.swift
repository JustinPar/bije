import BijeKit
import SwiftUI

/// Onboarding until a session is active, then the tabs (iPhone) or the window's columns (Mac).
struct RootView: View {
    @Environment(SessionController.self) private var session

    var body: some View {
        if session.phase == .active, let live = session.live {
            // The offline banner is placed by ConversationListView under its navigation bar.
            Group {
                #if os(macOS)
                MacRootView()
                #else
                MainTabView()
                #endif
            }
                .environment(live)
                .environment(\.mediaBaseURL, live.serverURL)
                // The terms of use, accepted once per account (#3).
                .modifier(TermsGate(live: live))
        } else {
            OnboardingView()
        }
    }
}

#Preview("Root, onboarding") {
    RootView().environment(PreviewData.controller())
}

#Preview("Root, signed in") {
    RootView().environment(PreviewData.signedInController()).environment(AppNavigator())
}
