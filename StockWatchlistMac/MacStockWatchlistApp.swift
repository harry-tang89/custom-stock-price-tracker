import SwiftUI

@main
struct TheBusinessesMacApp: App {
    var body: some Scene {
        WindowGroup {
            MacWatchlistView(apiKey: AppConfig.fmpAPIKey)
                .frame(minWidth: 760, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }
}
