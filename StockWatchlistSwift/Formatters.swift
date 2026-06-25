import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// Formatters.swift
//
// PURPOSE: Pure formatting helpers — converts raw Double values into display strings.
//   All functions are static on the Format enum (used like Format.price(211.14))
//   Returns "–" (an em dash) when the input is nil, matching Koyfin/IBKR convention.
// ─────────────────────────────────────────────────────────────────────────────

enum Format {

    /// USD last price with exactly 2 decimal places. e.g.  211.14  →  "211.14"
    /// Used for the Last column.
    static func price(_ v: Double) -> String {
        String(format: "%.2f", v)
    }

    /// Share position. Whole-share positions use no decimal places; fractional
    /// positions keep two decimals.
    static func position(_ v: Double?) -> String {
        guard let v else { return "–" }
        if v.rounded() == v {
            return String(format: "%.0f", v)
        }
        return String(format: "%.2f", v)
    }

    /// Compact number with unit suffix. e.g.  48_587_000_000  →  "$48.6B"
    /// Handles negative values correctly: -72_100_000_000 → "-$72.1B"
    /// Thresholds:
    ///   ≥ 1 trillion  →  T  (e.g. $1.9T for TSM net cash)
    ///   ≥ 1 billion   →  B  (e.g. $48.6B)
    ///   ≥ 1 million   →  M  (e.g. $500M)
    ///   < 1 million   →  raw integer with $ (rarely needed for these metrics)
    static func largeNumber(_ v: Double?) -> String {
        guard let v else { return "–" }
        let abs  = Swift.abs(v)
        let sign = v < 0 ? "-" : ""
        switch abs {
        case 1e12...: return "\(sign)$\(String(format: "%.1f", abs / 1e12))T"
        case 1e9...:  return "\(sign)$\(String(format: "%.1f", abs / 1e9))B"
        case 1e6...:  return "\(sign)$\(String(format: "%.0f", abs / 1e6))M"
        default:      return "\(sign)$\(String(format: "%.0f", abs))"
        }
    }

    /// Dollar amount per share with 2 decimal places. e.g.  1.99  →  "$1.99"
    /// Used for FCF/Share and EPS columns.
    static func perShare(_ v: Double?) -> String {
        guard let v else { return "–" }
        return String(format: "$%.2f", v)
    }

    /// Valuation multiple with 1 decimal place and "x" suffix. e.g.  42.9  →  "42.9x"
    /// Returns "–" for nil OR for zero/negative values
    /// (a negative P/FCF or P/E has no useful interpretation).
    static func multiple(_ v: Double?) -> String {
        guard let v, v > 0 else { return "–" }
        return String(format: "%.1fx", v)
    }

    /// Ratio displayed as a signed multiple. Used when negative values carry
    /// meaning, such as net cash divided by TTM FCF.
    static func signedMultiple(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "–" }
        return String(format: "%.1fx", v)
    }

    /// Compact report date. e.g.  2026-07-16  →  "07/16/26"
    static func shortDate(_ v: Date?) -> String {
        guard let v else { return "–" }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM/dd/yy"
        return formatter.string(from: v)
    }

    /// Daily change percentage with sign. e.g.  -1.45  →  "-1.45%"   0.32  →  "+0.32%"
    /// Used in the ticker column change label (currently unused in UI, kept for future use).
    static func change(_ v: Double) -> String {
        let sign = v >= 0 ? "+" : ""
        return String(format: "\(sign)%.2f%%", v)
    }
}
