import Foundation
import CoreGraphics

// ─────────────────────────────────────────────────────────────────────────────
// ColumnConfig.swift
//
// PURPOSE: Defines which data columns exist and lets the user control their
//   visibility and order via the Manage Columns sheet.
//
// HOW IT WORKS:
//   • allColDefs — master list of all available columns with their labels and widths
//   • ColumnConfig — a small Codable struct: (id, isVisible)
//   • loadColumnConfigs() / saveColumnConfigs() — read/write from UserDefaults
//
// When the user reorders or hides columns in ManageColumnsSheet, we save a
// [ColumnConfig] array to UserDefaults. On next launch we load that array,
// so the user's preferences are remembered.
//
// ADDING A NEW COLUMN:
//   1. Add a new ColDef entry to allColDefs below
//   2. Add the matching case to cellValue() in WatchlistView.swift
//   3. Make sure FMPService.buildStockData() populates the corresponding StockData field
// ─────────────────────────────────────────────────────────────────────────────

// MARK: - Column definitions

/// Describes one data column: its unique id, the label shown in the header,
/// and its fixed width in points.
/// Width is fixed (not flexible) so that all rows line up perfectly in the scrollable area.
struct ColDef {
    let id:    String   // Unique key — must match the switch cases in cellValue()
    let label: String   // Text shown in the column header row
    let width: CGFloat  // Column width in points — adjust here to make a column wider/narrower
}

enum ApproxEPS10Y {
    static let columnID = "approxEPS10Y"
    static let iosStorageKey = "ios_approx_eps_10y_by_symbol"
    static let macStorageKey = "mac_approx_eps_10y_by_symbol"

    static func loadBySymbol(storageKey: String) -> [String: Double] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([String: Double].self, from: data)
        else {
            return [:]
        }

        return saved.reduce(into: [String: Double]()) { result, entry in
            let symbol = entry.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty, entry.value.isFinite else { return }
            result[symbol] = entry.value
        }
    }

    static func saveBySymbol(_ estimates: [String: Double], storageKey: String) {
        let sanitized = estimates.reduce(into: [String: Double]()) { result, entry in
            let symbol = entry.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty, entry.value.isFinite else { return }
            result[symbol] = entry.value
        }

        if let data = try? JSONEncoder().encode(sanitized) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    static func parse(_ raw: String) -> Double? {
        let text = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !text.isEmpty, let value = Double(text), value.isFinite else { return nil }
        return value
    }

    static func displayText(for value: Double?) -> String {
        guard let value else { return "" }
        if value.rounded() == value {
            return String(format: "%.0f", value)
        }
        return String(format: "%.4f", value)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    static func tableText(for value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}

enum MyIntrinsicValue {
    static let columnID = "myIntrinsicValue"
    static let macStorageKey = "mac_my_intrinsic_value_by_symbol"

    static func loadBySymbol(storageKey: String) -> [String: Double] {
        ApproxEPS10Y.loadBySymbol(storageKey: storageKey)
    }

    static func saveBySymbol(_ values: [String: Double], storageKey: String) {
        ApproxEPS10Y.saveBySymbol(values, storageKey: storageKey)
    }

    static func parse(_ raw: String) -> Double? {
        ApproxEPS10Y.parse(raw)
    }

    static func displayText(for value: Double?) -> String {
        ApproxEPS10Y.displayText(for: value)
    }

    static func tableText(for value: Double?) -> String {
        ApproxEPS10Y.tableText(for: value)
    }
}

/// Master list of all columns the app can display.
/// The order here is the DEFAULT order on a fresh install.
/// To permanently add or reorder columns: edit this array, then delete the app
/// on device (or clear UserDefaults) so loadColumnConfigs() picks up the new defaults.
let allColDefs: [ColDef] = [
    ColDef(id: "position",  label: "Position",    width: 61),  // User-entered position size
    ColDef(id: "netDebt",   label: "Net Debt",    width: 70),  // (short+long debt) – (cash+STI)
    ColDef(id: "fcfLTM",    label: "TTM FCF",     width: 82),  // Free Cash Flow, trailing 12 months
    ColDef(id: "netDebtToFCFLTM", label: "Net Debt/TTM FCF", width: 126), // Net Debt / trailing 12-month FCF
    ColDef(id: "fcfFQ",     label: "FCF (FQ)",    width: 82),  // Free Cash Flow, most recent quarter
    ColDef(id: "fcfShrFQ",  label: "FCF/Shr FQ",  width: 78),  // FCF per share, most recent quarter
    ColDef(id: "epsFQ",          label: "EPS (FQ)",           width: 68),  // Adjusted EPS, most recent quarter
    ColDef(id: "peEstNextYear",  label: "P/E Est NFY",       width: 82),  // Last / next fiscal-year analyst EPS estimate
    ColDef(id: "epsLFY",         label: "EPS LFY",            width: 68),  // Adjusted EPS, last completed fiscal year
    ColDef(id: "peLFY",          label: "P/E LFY",            width: 62),  // Last / last fiscal-year adjusted EPS
    ColDef(id: "nextEarningsDate", label: "Next ER",          width: 76),  // Next expected earnings report date
    ColDef(id: "nextRevenueEst", label: "Sales Est NQ",       width: 82), // Next-quarter analyst revenue estimate
    ColDef(id: "nextEPSEst",     label: "EPS Est NQ",         width: 78),  // Next-quarter analyst EPS estimate
    ColDef(id: ApproxEPS10Y.columnID, label: "Norm. EPS 10Y", width: 104), // User-normalized approximate EPS in 10 years
    ColDef(id: "accruedSalesEst", label: "Accrued Sales Est", width: 107), // Time-weighted next-quarter sales estimate
    ColDef(id: "accruedSalesShr", label: "Accrued Sales/Shr", width: 112), // Accrued sales estimate per diluted share
    ColDef(id: "salesFQ0",       label: "Sales (-0FQActual)", width: 108),
    ColDef(id: "salesFQ1",       label: "Sales (-1FQActual)", width: 108),
    ColDef(id: "salesFQ2",       label: "Sales (-2FQActual)", width: 108),
    ColDef(id: "salesFQ3",       label: "Sales (-3FQActual)", width: 108),
    ColDef(id: "price",          label: "Last",               width: 68),  // Last quoted price
    ColDef(id: "fcfShrLTM",      label: "FCF/Shr LTM",        width: 82),  // FCF per share, trailing 12 months
    ColDef(id: "pfcf",      label: "P/FCF",       width: 62),  // Last / FCF LTM
    ColDef(id: "epsLTM",    label: "EPS (LTM)",   width: 72),  // EPS trailing 12 months (4Q sum)
    ColDef(id: "peLTM",     label: "P/E (LTM)",   width: 62),  // Last / EPS LTM
    ColDef(id: "mktCap",    label: "Mkt Cap",     width: 82),  // Market capitalisation
]

// MARK: - Config model

/// Persisted preference for one column: whether it's visible and (by array position) its order.
/// Stored as a JSON array in UserDefaults under "col_configs_v1".
struct ColumnConfig: Identifiable, Codable, Equatable {
    let id: String          // Must match a ColDef.id in allColDefs
    var isVisible: Bool     // false = hidden from the table
}

// MARK: - Persistence

private let colConfigsKey = "col_configs_v1"

/// Loads the saved column order and visibility from UserDefaults.
/// If no saved config exists (first launch), returns all columns visible in default order.
/// Also appends new columns and drops columns that no longer exist, so stale
/// saved ids from old builds do not appear in Manage Columns.
func loadColumnConfigs() -> [ColumnConfig] {
    guard let data   = UserDefaults.standard.data(forKey: colConfigsKey),
          let saved  = try? JSONDecoder().decode([ColumnConfig].self, from: data)
    else {
        // No saved config — return all columns visible
        return allColDefs.map { ColumnConfig(id: $0.id, isVisible: true) }
    }

    let validIds = Set(allColDefs.map(\.id))

    // Keep saved order for columns that still exist; drop stale ids such as
    // removed experimental columns.
    var result = saved.filter { validIds.contains($0.id) }

    // Insert columns that exist in allColDefs but are missing from the saved
    // config near their default neighbors, while preserving the user's order
    // for columns they already configured.
    for def in allColDefs where !result.contains(where: { $0.id == def.id }) {
        let allIndex = allColDefs.firstIndex { $0.id == def.id } ?? allColDefs.endIndex
        let previousIds = allColDefs[..<allIndex].map(\.id).reversed()

        if let previousId = previousIds.first(where: { id in result.contains { $0.id == id } }),
           let previousIndex = result.firstIndex(where: { $0.id == previousId }) {
            result.insert(ColumnConfig(id: def.id, isVisible: true), at: result.index(after: previousIndex))
        } else {
            result.append(ColumnConfig(id: def.id, isVisible: true))
        }
    }

    if result != saved {
        saveColumnConfigs(result)
    }

    return result
}

/// Moves visible columns before hidden columns while preserving the current
/// relative order inside each group.
func visibleFirstColumnConfigs(_ configs: [ColumnConfig]) -> [ColumnConfig] {
    let visible = configs.filter { $0.isVisible }
    let hidden = configs.filter { !$0.isVisible }
    return visible + hidden
}

/// Saves the current column order and visibility to UserDefaults.
/// Called when the user taps "Done" in ManageColumnsSheet.
func saveColumnConfigs(_ configs: [ColumnConfig]) {
    if let data = try? JSONEncoder().encode(configs) {
        UserDefaults.standard.set(data, forKey: colConfigsKey)
    }
}
