import SwiftUI

/// Shared app state: one engine, cross-tab requests.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    let engine = Engine()
    @Published var tab: IgdlTab = .download
    @Published var pendingProfile: String?

    func openProfile(_ username: String) {
        pendingProfile = username
        tab = .profile
    }
}

@main
struct IGDLApp: App {
    @ObservedObject private var store = Store.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(store.dark ? .dark : .light)
        }
    }
}

struct RootView: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            // Pages stay alive so scroll/profile state survives tab
            // switches; Library still reloads on every appear via
            // onChange of tab + the downloads signal.
            ZStack {
                DownloadView()
                    .opacity(state.tab == .download ? 1 : 0)
                    .allowsHitTesting(state.tab == .download)
                ProfileView()
                    .opacity(state.tab == .profile ? 1 : 0)
                    .allowsHitTesting(state.tab == .profile)
                LibraryView(isActive: state.tab == .library)
                    .opacity(state.tab == .library ? 1 : 0)
                    .allowsHitTesting(state.tab == .library)
                SettingsView()
                    .opacity(state.tab == .settings ? 1 : 0)
                    .allowsHitTesting(state.tab == .settings)
            }
            Dock(tab: $state.tab, libraryBadge: downloads.activeCount)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            ToastView()
        }
    }
}
