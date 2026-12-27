import BijeKit
import SwiftUI

@main
struct BijeApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #else
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    /// Started by the app delegate at launch, before the first body. `services` is nil while the store
    /// does not open (#287).
    private var launch: AppLaunch { .shared }
    private var services: AppServices? { launch.services }

    var body: some Scene {
        #if os(iOS)
        WindowGroup {
            root
        }
        // `initial`: a scene already active on its first evaluation must still open the socket.
        // The controller forwards each change to the live session (background closes the
        // socket, active reopens it and syncs); `.inactive` changes nothing.
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                // A store that did not open during a background launch (#287) is tried again on screen.
                if launch.services == nil { launch.start() } else { services?.setActive(true) }
            case .background: services?.setActive(false)
            default: break
            }
        }
        #else
        // One window; closing it keeps the app running (MacAppDelegate), the Dock icon reopens it.
        Window("Bije", id: "main") {
            root
                .frame(minWidth: 760, minHeight: 480)
                // Forms in grouped sections, like the iPhone (the Mac's default puts labels in a column).
                .formStyle(.grouped)
                // The foreground (socket, reads) is followed by MacAppDelegate, not the scene phase:
                // it outlives this window and sees minimizing, covering and the locked screen.
        }
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Profil et réglages…") { services?.navigator.settingsRequest += 1 }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Conversations") {
                Button("Rechercher") { services?.navigator.searchRequest += 1 }
                    .keyboardShortcut("f", modifiers: .command)
                Divider()
                Button("Conversation suivante") { services?.navigator.stepRequest = 1 }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Conversation précédente") { services?.navigator.stepRequest = -1 }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                Divider()
                // In the order the list shows them (#60).
                ForEach(1...9, id: \.self) { position in
                    Button("Conversation \(position)") { services?.navigator.positionRequest = position }
                        .keyboardShortcut(KeyEquivalent(Character(String(position))), modifiers: .command)
                }
            }
        }
        #endif
    }

    private var root: some View {
        LaunchRoot(launch: launch)
    }
}

/// The app once its store opened, or the error with « Réessayer » (#287). A view of its own so the switch
/// follows `AppLaunch`.
private struct LaunchRoot: View {
    let launch: AppLaunch

    var body: some View {
        if let services = launch.services {
            RootView()
                .environment(services.accounts)
                .environment(services.navigator)
                .tint(Theme.Palette.accent)
                // A Bijou's link opens its page: from another app (a universal link, as a URL or as a browsing
                // activity; both at once open the same page) or touched in a message. Only once the store opened:
                // a link arriving on the error screen is ignored.
                .onOpenURL { url in LinkRouting.open(url) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { LinkRouting.open(url) }
                }
                .environment(\.openURL, OpenURLAction { url in LinkRouting.open(url) ? .handled : .systemAction })
        } else if let failure = launch.failure {
            StoreErrorView(failure: failure) { launch.start() }
                .tint(Theme.Palette.accent)
        }
    }
}
