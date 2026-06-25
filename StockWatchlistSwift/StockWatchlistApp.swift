import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// StockWatchlistApp.swift
//
// PURPOSE: The app entry point. SwiftUI calls the `body` property to build
//   the root window on launch.
//
// The API key is hardcoded here for simplicity (no login screen needed).
// If you need to change the key, update kAPIKey below and rebuild.
// ─────────────────────────────────────────────────────────────────────────────

@main
struct StockWatchlistApp: App {
    
    var body: some Scene {
        WindowGroup {
            // WatchlistView is the root screen.
            WatchlistView(apiKey: AppConfig.fmpAPIKey)
        }
    }
}
