import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// AddTickerSheet.swift
//
// PURPOSE: A small bottom sheet for adding a new ticker to the watchlist.
//   Opened by tapping the "+" button in the toolbar.
//   The user types a ticker symbol (e.g. "MSFT") and taps "Add to Watchlist".
//   onAdd() is called in WatchlistView, which validates the symbol before
//   appending the row.
//
// The sheet uses .presentationDetents([.height(240)]) to appear as a
// compact panel from the bottom rather than a full-screen modal.
// ─────────────────────────────────────────────────────────────────────────────

struct AddTickerSheet: View {

    /// Called with the uppercased, trimmed ticker when the user confirms.
    let onAdd: (String) async throws -> Void

    @State private var ticker = ""
    @State private var isSubmitting = false
    @State private var validationMessage: String?
    @FocusState private var isTickerFocused: Bool
    @Environment(\.dismiss) private var dismiss

    // Trim whitespace and uppercase so "  aapl " becomes "AAPL"
    private var trimmed: String { ticker.trimmingCharacters(in: .whitespaces).uppercased() }
    private var isValid: Bool   { !trimmed.isEmpty && !isSubmitting }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // Text field — auto-capitalises to UPPERCASE for convenience
                TextField("e.g. AAPL, MSFT, TSLA", text: $ticker)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($isTickerFocused)
                    .disabled(isSubmitting)
                    .onChange(of: ticker) { _, _ in validationMessage = nil }
                    .onSubmit { submit() }   // Submit when the user taps the keyboard Return key
                    .padding(.horizontal)

                if let validationMessage {
                    Text(validationMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }

                // Disabled until the user types something
                Button(action: submit) {
                    HStack(spacing: 10) {
                        if isSubmitting {
                            ProgressView()
                                .tint(.white)
                        }

                        Text(isSubmitting ? "Checking…" : "Add to Watchlist")
                            .font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(isValid ? Color.blue : Color.blue.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(!isValid)
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 20)
            .navigationTitle("Add Ticker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.secondary)
                }
            }
        }
        // Compact bottom panel — includes one text field, validation text, and button.
        .presentationDetents([.height(240)])
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isTickerFocused = true
            }
        }
    }

    /// Validates remotely, calls onAdd, and dismisses only after success.
    private func submit() {
        guard isValid else { return }
        let symbol = trimmed
        isSubmitting = true
        validationMessage = nil

        Task {
            do {
                try await onAdd(symbol)
                await MainActor.run {
                    isSubmitting = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    validationMessage = error.localizedDescription
                    isSubmitting = false
                }
            }
        }
    }
}
