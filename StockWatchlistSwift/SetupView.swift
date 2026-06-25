import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// SetupView.swift
//
// PURPOSE: Shown on first launch (when no API key is stored).
//   The user pastes their FMP API key and taps "Get Started".
//   onSave() is called with the trimmed key, which the parent stores in @AppStorage.
//
// NOTE: This screen is currently NOT shown because the API key is hardcoded
//   in StockWatchlistApp.swift. It would reappear if you cleared @AppStorage
//   or changed the app to use a dynamic key again.
// ─────────────────────────────────────────────────────────────────────────────

struct SetupView: View {
    /// Called with the trimmed API key when the user taps "Get Started"
    let onSave: (String) -> Void

    @State private var key = ""

    private var trimmed: String { key.trimmingCharacters(in: .whitespaces) }
    private var isValid: Bool   { trimmed.count > 8 }   // Basic sanity check — FMP keys are 32 chars

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 24) {
                // App icon placeholder
                Image(systemName: "chart.line.uptrend.xyaxis.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.blue)

                VStack(spacing: 8) {
                    Text("Free Cash Flows")
                        .font(.largeTitle.bold())
                    Text("Track FCF, EPS and valuation metrics\nfor your favourite stocks.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                // API key input
                VStack(alignment: .leading, spacing: 8) {
                    Text("Financial Modeling Prep API Key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.5)
                    TextField("Paste your API key here", text: $key)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Text("Free account at financialmodelingprep.com\n250 requests / day")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal)

                // Disabled and semi-transparent until the user types a plausible key
                Button(action: { onSave(trimmed) }) {
                    Text("Get Started")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(isValid ? Color.blue : Color.blue.opacity(0.4))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(!isValid)
                .padding(.horizontal)
            }
            .padding(.horizontal, 8)
        }
    }
}
