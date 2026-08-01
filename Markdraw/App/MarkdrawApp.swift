import SwiftUI

@main
struct MarkdrawApp: App {
    var body: some Scene {
        WindowGroup {
            MarkdrawRootView()
        }
    }
}

struct MarkdrawRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = NoteSession()

    var body: some View {
        NotePageView(session: session)
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase != .active else {
                    return
                }
                Task {
                    await session.saveNow(message: "Note saved before backgrounding")
                }
            }
    }
}
