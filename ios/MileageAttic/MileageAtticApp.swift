import SwiftUI

@main
struct MileageAtticApp: App {
    @State private var appState = AppState()
    @State private var notes = NotesStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(notes)
                .preferredColorScheme(.light)   // the cream/ink brand is light-only, like the web app
                .tint(.ink)
                .task { await appState.bootstrap() }
        }
    }
}

struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ZStack {
            Color.cream.ignoresSafeArea()
            switch appState.phase {
            case .loading:
                ProgressView()
            case .signedOut:
                SignInView()
            case .signedIn:
                NotesView()
            }
        }
    }
}
