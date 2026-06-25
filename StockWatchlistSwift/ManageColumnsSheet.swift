import SwiftUI
import Dispatch

// ─────────────────────────────────────────────────────────────────────────────
// ManageColumnsSheet.swift
//
// PURPOSE: A modal sheet (like IBKR's "Manage Columns") that lets the user:
//   • Toggle individual columns on or off (tap the circle/checkmark on the left)
//   • Reorder columns by dragging the ≡ handle on the right
//   • Tap "Done" to save changes
//
// HOW IT WORKS:
//   The sheet receives a @Binding to the [ColumnConfig] array stored in WatchlistView.
//   SwiftUI's List with .environment(\.editMode, .constant(.active)) and .onMove
//   provides the drag-to-reorder handles automatically.
//   Tapping the checkmark toggles config.isVisible on the binding directly.
//   "Done" calls saveColumnConfigs() to persist to UserDefaults, then dismisses.
// ─────────────────────────────────────────────────────────────────────────────

struct ManageColumnsSheet: View {

    /// Two-way binding to the column config array in WatchlistView.
    /// Changes here are immediately reflected in the parent view's table.
    @Binding var configs: [ColumnConfig]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach($configs) { $config in
                    HStack(spacing: 14) {

                        // ── Checkmark toggle ─────────────────────────────
                        // Tapping the icon toggles isVisible on this config.
                        // Uses a Button with .plain style so the whole row
                        // doesn't appear as a tappable button (only the icon does).
                        Button {
                            config.isVisible.toggle()
                        } label: {
                            Image(systemName: config.isVisible
                                  ? "checkmark.circle.fill"  // blue filled = visible
                                  : "circle")                // empty = hidden
                                .font(.system(size: 22))
                                .foregroundStyle(config.isVisible ? .blue : Color(white: 0.45))
                        }
                        .buttonStyle(.plain)

                        // Column label, e.g. "FCF (FQ)", "Net Debt"
                        Text(allColDefs.first { $0.id == config.id }?.label ?? config.id)
                            .font(.body)
                            .foregroundStyle(Color(.label))

                        Spacer()
                        // The ≡ drag handle is added automatically by SwiftUI
                        // when editMode is active and onMove is defined (see below)
                    }
                    .padding(.vertical, 2)
                }
                // Enables drag-to-reorder.
                // `from` is the set of source indices, `to` is the destination index.
                .onMove { from, to in
                    configs.move(fromOffsets: from, toOffset: to)
                }
            }
            .listStyle(.insetGrouped)
            // editMode = .active makes the drag handles visible.
            // We use .constant(.active) so it's always in edit mode —
            // the user never needs to tap "Edit" to start reordering.
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Manage Columns")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        let groupedConfigs = visibleFirstColumnConfigs(configs)
                        saveColumnConfigs(groupedConfigs)
                        dismiss()

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            configs = groupedConfigs
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
