import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// StockData.swift
//
// PURPOSE: Defines every data type used across the app.
//   • StockData     — the model your views display (one per stock in the list)
//   • FMPQuote      — JSON shape returned by the /stable/quote endpoint
//   • FMPProfile    — JSON shape returned by /stable/profile
//   • FMPKeyMetrics — JSON shape returned by /stable/key-metrics-ttm
//   • FMPIncomeStatement — JSON shape returned by /stable/income-statement
//   • FMPCashFlowStatement — JSON shape returned by /stable/cash-flow-statement
//   • FMPBalanceSheet — JSON shape returned by /stable/balance-sheet-statement
//   • FMPEarnings   — JSON shape returned by /stable/earnings
//   • FMPAnalystEstimate — JSON shape returned by /stable/analyst-estimates
//
// HOW DATA FLOWS:
//   FMP API  →  FMPService (decodes JSON into FMP* types)
//            →  FMPService.buildStockData() combines them into StockData
//            →  WatchlistViewModel stores [StockData]
//            →  WatchlistView reads and displays the array
// ─────────────────────────────────────────────────────────────────────────────

// MARK: - App model

/// One row in the watchlist table.
/// All optional fields show "–" in the UI when nil (data not yet loaded or unavailable).
struct StockData: Identifiable, Hashable, Sendable {
    var id: String { symbol }       // Identifiable conformance — SwiftUI uses this to track rows

    var symbol: String              // Ticker, e.g. "NVDA"
    var name: String                // Full company name, e.g. "NVIDIA Corporation"
    var price: Double               // Last quoted price in USD
    var position: Double?           // User-entered position size, in shares

    // ── LTM = Last Twelve Months (trailing) ───────────────────────────────
    var fcfLTM:         Double?     // Free Cash Flow, trailing 12 months, USD
    var fcfPerShareLTM: Double?     // Free Cash Flow per share, TTM, USD
    var pfcfLTM:        Double?     // Last / FCF, TTM  (lower = cheaper)
    var epsLTM:         Double?     // Earnings Per Share, TTM (sum of last 4 quarters), USD
    var peLTM:          Double?     // Last / EPS, TTM
    var epsLastFiscalYear: Double?  // Adjusted EPS for the last completed fiscal year, USD
    var peLastFiscalYear: Double?   // Last / last fiscal-year EPS
    var marketCap:      Double?     // Market capitalisation in USD

    // ── FQ = Most recent Fiscal Quarter ──────────────────────────────────
    var fcfFQ:          Double?     // Free Cash Flow for the latest quarter, USD
    var fcfPerShareFQ:  Double?     // FCF per diluted share for the latest quarter, USD
    var epsFQ:          Double?     // Adjusted EPS for the latest quarter in USD (from FMP earnings endpoint,
                                    // matches IBKR / Koyfin "Adj. EPS" — NOT the GAAP diluted figure)
    var estimatedEPSNextFiscalYear: Double? // Analyst EPS estimate used as the denominator for P/E Est NFY
    var peEstimatedNextFiscalYear: Double? // USD Last / USD analyst EPS estimate for the next fiscal year
    var nextEarningsDate: Date?     // Next expected earnings report date
    var nextEPSEstimate: Double?    // Analyst EPS estimate for the next earnings report, USD
    var nextRevenueEstimate: Double? // Analyst revenue estimate for the next earnings report, USD
    var accruedRevenueEstimate: Double? // Time-weighted next-quarter revenue estimate, USD
    var accruedRevenueEstimatePerShare: Double? // Accrued revenue estimate per diluted share, USD
    var salesFQ0:       Double?     // Current quarter revenue, USD
    var salesFQ1:       Double?     // Prior quarter revenue, USD
    var salesFQ2:       Double?     // Prior-2 quarter revenue, USD
    var salesFQ3:       Double?     // Prior-3 quarter revenue, USD

    // ── Balance sheet ─────────────────────────────────────────────────────
    var netDebt: Double?            // shortTermDebt + longTermDebt – (cash + short-term investments)
                                    // Negative = company holds more liquid assets than debt (healthy)
                                    // Formula matches IBKR's "Net Debt – LFI" definition
    var netDebtToFCFLTM: Double? = nil // Net Debt / trailing 12-month free cash flow

    var hasError: Bool = false      // True when the API call for this ticker failed;
                                    // the row is shown at 35% opacity as a visual hint
    var quoteToUSD: Double = 1      // Listing-currency to USD rate used to convert refreshed prices
}

// MARK: - FMP JSON response types
// These structs mirror exactly what the FMP API returns.
// Swift's JSONDecoder maps JSON keys to property names automatically.
// Only fields we actually use are declared; extra JSON keys are silently ignored.

/// Returned by GET /stable/quote?symbol=SYMBOL
struct FMPQuote: Decodable, Sendable {
    let symbol:           String
    let name:             String?   // Company name — nil for some ETFs/indices
    let price:            Double
    let marketCap:        Double?   // Quote/profile market cap, usually in the listing currency
    let timestamp:        Double?   // Unix seconds for the last regular-session quote update
}

/// Returned by GET /stable/aftermarket-trade?symbol=SYMBOL
/// Used to extend the Last price during pre-market and after-hours sessions.
struct FMPAftermarketTrade: Decodable, Sendable {
    let symbol:    String
    let price:     Double
    let timestamp: Double?   // FMP returns this endpoint's timestamp in milliseconds
}

/// Returned by GET /stable/profile?symbol=SYMBOL
/// Used for listing currency so quote-derived values can be converted to USD.
struct FMPProfile: Decodable, Sendable {
    let symbol:      String
    let companyName: String?
    let currency:    String?
    let price:       Double?
    let marketCap:   Double?
    let isAdr:       Bool?
}

/// Returned by GET /stable/key-metrics-ttm?symbol=SYMBOL
/// Contains pre-computed ratios for the trailing twelve months.
struct FMPKeyMetrics: Decodable, Sendable {
    let freeCashFlowToEquityTTM: Double?  // Absolute FCF TTM in USD (e.g. 119_000_000_000 for NVDA)
    let freeCashFlowYieldTTM:    Double?  // FCF / MarketCap  (a ratio like 0.023)
                                          // Used only as fallback when statement-derived FCF/share is unavailable.
    let marketCap: Double?                // May be reported in the statement currency for non-US stocks
}

/// Returned by GET /stable/income-statement?symbol=SYMBOL&period=quarterly&limit=4
/// We fetch the last 4 quarters to compute LTM EPS (sum) and get the latest quarter's data.
struct FMPIncomeStatement: Decodable, Sendable {
    let date:                      String?  // Fiscal period end date, "yyyy-MM-dd"
    let reportedCurrency:          String?  // Currency used by FMP for this statement, e.g. USD or TWD
    let epsDiluted:                Double?  // GAAP diluted EPS for this quarter
    let revenue:                   Double?  // Quarterly revenue (not currently displayed, available to add)
    let weightedAverageShsOutDil:  Double?  // Diluted shares outstanding — used to compute FCF/share FQ
}

/// Returned by GET /stable/cash-flow-statement?symbol=SYMBOL&period=quarterly&limit=4
struct FMPCashFlowStatement: Decodable, Sendable {
    let reportedCurrency: String?
    let freeCashFlow: Double?   // Operating cash flow – capex for this quarter
}

/// Returned by GET /stable/balance-sheet-statement?symbol=SYMBOL&period=quarterly&limit=1
struct FMPBalanceSheet: Decodable, Sendable {
    let reportedCurrency:           String?
    let shortTermDebt:              Double?  // Current portion of borrowings (excludes leases)
    let longTermDebt:               Double?  // Long-term borrowings (excludes capital leases)
    let cashAndShortTermInvestments: Double? // Cash + short-term marketable securities (e.g. T-bills)
                                             // Net Debt = (shortTermDebt + longTermDebt) – this value
}

/// Returned by GET /stable/earnings?symbol=SYMBOL&limit=20
/// Contains both actual reported EPS and analyst consensus estimates per quarter.
struct FMPEarnings: Decodable, Sendable {
    let date:         String?   // Earnings report date, "yyyy-MM-dd"
    let epsActual:    Double?   // Adjusted/reported EPS — this matches what IBKR and Koyfin show
                                // as "Adj. EPS (FQ)". It is NOT the same as GAAP diluted EPS.
    let epsEstimated: Double?   // Analyst consensus estimate before the quarter was reported
    let revenueEstimated: Double? // Analyst consensus sales estimate for this earnings report
}

/// Values derived from the FMP earnings endpoint.
struct FMPEarningsSummary: Sendable, Hashable {
    let adjustedEPSFQ: Double?
    let adjustedEPSLastFiscalYear: Double?
    let previousReportDate: Date?
    let nextReportDate: Date?
    let nextEPSEstimate: Double?
    let nextRevenueEstimate: Double?
}

/// Returned by GET /stable/analyst-estimates?symbol=SYMBOL&period=annual
/// Contains analyst consensus estimates by fiscal year.
struct FMPAnalystEstimate: Decodable, Sendable {
    let date: String?          // Fiscal year end date, "yyyy-MM-dd"
    let epsAvg: Double?        // Average analyst EPS estimate for that fiscal year
    let netIncomeAvg: Double?  // Used to infer share basis for ADR estimates
}

/// Values derived from the annual analyst estimates endpoint.
struct FMPAnalystEstimateSummary: Sendable, Hashable {
    let estimatedEPSNextFiscalYear: Double?
    let impliedShareCountNextFiscalYear: Double?
}
