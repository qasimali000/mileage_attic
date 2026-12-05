import SwiftUI

@main
struct MileageAtticApp: App {
    @State private var appState = AppState()
    @State private var notes = NotesStore()
    @State private var log = LogStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(notes)
                .environment(log)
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
                MainTabs()
            }
        }
    }
}

/// Daily Log (postcodes on the go) and Bulk Notes (paste or type a month of notes) side by side.
struct MainTabs: View {
    @AppStorage("mainTab") private var tab = "log"

    var body: some View {
        TabView(selection: $tab) {
            DailyLogView(openBulk: { tab = "bulk" })
                .tabItem { Label("Daily Log", systemImage: "mappin.and.ellipse") }
                .tag("log")
            NotesView()
                .tabItem { Label("Bulk Notes", systemImage: "doc.text") }
                .tag("bulk")
        }
    }
}
