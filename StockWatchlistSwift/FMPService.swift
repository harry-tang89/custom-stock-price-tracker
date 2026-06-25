import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// FMPService.swift
//
// PURPOSE: All network communication with the Financial Modeling Prep API.
//   • Fetches raw JSON from ten core API calls per stock ticker
//   • Fetches one FX quote per non-USD currency per refresh
//   • Decodes JSON into the FMP* structs defined in StockData.swift
//   • Combines everything into a single StockData value
//
// API BASE URL: https://financialmodelingprep.com/stable
//   (The old /api/v3/ base URL is a "legacy" endpoint — new accounts must
//    use /stable/ instead. If you ever see "Legacy Endpoint" errors, that's why.)
//
// ERROR HANDLING:
//   FMP returns HTTP 200 even for errors, with a JSON body like:
//     { "Error Message": "Invalid API KEY..." }
//   The private `get()` function checks for this pattern and throws a
//   descriptive NSError instead of crashing on the unexpected JSON shape.
//
// RATE LIMITS:
//   Free tier  : 250 requests/day
//   Starter    : 300 requests/minute  ← your current paid plan
//   Each stock needs 10 core requests per refresh. Non-USD listing/statement
//   currencies add one FX quote per currency per refresh, cached by WatchlistViewModel.
// ─────────────────────────────────────────────────────────────────────────────

struct FMPService: Sendable {
    let apiKey: String
    private let base = "https://financialmodelingprep.com/stable"

    // MARK: - Public fetch functions
    // Each function corresponds to one FMP endpoint.
    // They are called in parallel (using `async let`) in WatchlistViewModel.

    /// GET /stable/quote?symbol=SYMBOL
    /// Returns last quoted price and company name.
    func fetchQuote(symbol: String) async throws -> FMPQuote? {
        try await get([FMPQuote].self, path: "quote", params: ["symbol": symbol]).first
    }

    /// GET /stable/aftermarket-trade?symbol=SYMBOL
    /// Returns the latest extended-hours trade when FMP has one available.
    func fetchAftermarketTrade(symbol: String) async throws -> FMPAftermarketTrade? {
        try await get([FMPAftermarketTrade].self, path: "aftermarket-trade", params: ["symbol": symbol]).first
    }

    /// GET /stable/profile?symbol=SYMBOL
    /// Returns profile metadata, especially listing currency.
    func fetchProfile(symbol: String) async throws -> FMPProfile? {
        try await get([FMPProfile].self, path: "profile", params: ["symbol": symbol]).first
    }

    /// GET /stable/key-metrics-ttm?symbol=SYMBOL
    /// Returns pre-computed trailing-twelve-month ratios.
    /// We use these as fallbacks when statement-derived values are unavailable.
    func fetchKeyMetrics(symbol: String) async throws -> FMPKeyMetrics? {
        try await get([FMPKeyMetrics].self, path: "key-metrics-ttm", params: ["symbol": symbol]).first
    }

    /// GET /stable/income-statement?symbol=SYMBOL&period=quarterly&limit=4
    /// Returns the last 4 quarterly income statements (index 0 = most recent).
    /// Used for: LTM EPS (sum of 4), FCQ EPS, and diluted share count.
    func fetchIncomeStatements(symbol: String, limit: Int = 4) async throws -> [FMPIncomeStatement] {
        try await get([FMPIncomeStatement].self, path: "income-statement",
                      params: ["symbol": symbol, "period": "quarterly", "limit": "\(limit)"])
    }

    /// GET /stable/income-statement?symbol=SYMBOL&period=annual&limit=1
    /// Returns the latest completed fiscal-year income statement.
    func fetchAnnualIncomeStatements(symbol: String, limit: Int = 1) async throws -> [FMPIncomeStatement] {
        try await get([FMPIncomeStatement].self, path: "income-statement",
                      params: ["symbol": symbol, "period": "annual", "limit": "\(limit)"])
    }

    /// GET /stable/cash-flow-statement?symbol=SYMBOL&period=quarterly&limit=4
    /// Returns the last 4 quarterly free cash flow statements.
    /// FCF = operating cash flow – capital expenditures (already computed by FMP).
    func fetchCashFlowStatements(symbol: String, limit: Int = 4) async throws -> [FMPCashFlowStatement] {
        try await get([FMPCashFlowStatement].self, path: "cash-flow-statement",
                      params: ["symbol": symbol, "period": "quarterly", "limit": "\(limit)"])
    }

    /// GET /stable/balance-sheet-statement?symbol=SYMBOL&period=quarterly&limit=1
    /// Returns the latest balance sheet snapshot for Net Debt calculation.
    func fetchBalanceSheet(symbol: String) async throws -> FMPBalanceSheet? {
        try await get([FMPBalanceSheet].self, path: "balance-sheet-statement",
                      params: ["symbol": symbol, "period": "quarterly", "limit": "1"]).first
    }

    /// GET /stable/earnings?symbol=SYMBOL&limit=20
    /// Returns actual EPS, estimated EPS, estimated revenue, and report dates.
    func fetchEarnings(symbol: String, limit: Int = 20) async throws -> [FMPEarnings] {
        try await get([FMPEarnings].self, path: "earnings",
                      params: ["symbol": symbol, "limit": "\(limit)"])
    }

    /// GET /stable/analyst-estimates?symbol=SYMBOL&period=annual&limit=10
    /// Returns annual analyst consensus estimates. The current subscription
    /// allows limit <= 10 for this endpoint.
    func fetchAnnualAnalystEstimates(symbol: String, limit: Int = 10) async throws -> [FMPAnalystEstimate] {
        try await get([FMPAnalystEstimate].self, path: "analyst-estimates",
                      params: [
                        "symbol": symbol,
                        "period": "annual",
                        "page": "0",
                        "limit": "\(limit)"
                      ])
    }

    /// Derives all app fields that come from the earnings endpoint so one API
    /// response can power adjusted EPS, next EPS/sales estimates, and report dates.
    func summarizeEarnings(_ list: [FMPEarnings], lastFiscalYearEnd: String? = nil) -> FMPEarningsSummary {
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date())

        let actualReports = list
            .compactMap { earning -> (date: Date, eps: Double)? in
                guard let date = earning.date,
                      let parsedDate = dateFormatter.date(from: date),
                      let eps = earning.epsActual
                else { return nil }
                return (parsedDate, eps)
            }
            .sorted { $0.date < $1.date }

        let futureReports = list
            .compactMap { earning -> (date: Date, eps: Double?, revenue: Double?)? in
                guard earning.epsActual == nil,
                      let date = earning.date,
                      let parsedDate = dateFormatter.date(from: date),
                      parsedDate >= today
                else { return nil }
                return (parsedDate, earning.epsEstimated, earning.revenueEstimated)
            }
            .sorted { $0.date < $1.date }

        let previousReportDate = actualReports
            .map { $0.date }
            .filter { $0 < today }
            .max()

        let nextReportDate = futureReports.first?.date
        let nextEPSEstimate = futureReports.first?.eps
        let nextRevenueEstimate = futureReports.first?.revenue
        let adjustedEPSLastFiscalYear = Self.adjustedEPSLastFiscalYear(
            from: actualReports,
            fiscalYearEnd: lastFiscalYearEnd.flatMap { dateFormatter.date(from: $0) },
            calendar: calendar
        )

        return FMPEarningsSummary(
            adjustedEPSFQ: list.first(where: { $0.epsActual != nil })?.epsActual,
            adjustedEPSLastFiscalYear: adjustedEPSLastFiscalYear,
            previousReportDate: previousReportDate,
            nextReportDate: nextReportDate,
            nextEPSEstimate: nextEPSEstimate,
            nextRevenueEstimate: nextRevenueEstimate
        )
    }

    private static func adjustedEPSLastFiscalYear(
        from actualReports: [(date: Date, eps: Double)],
        fiscalYearEnd: Date?,
        calendar: Calendar
    ) -> Double? {
        guard let fiscalYearEnd,
              let windowEnd = calendar.date(byAdding: .day, value: 120, to: fiscalYearEnd)
        else { return nil }

        guard let q4Index = actualReports.firstIndex(where: { report in
            report.date >= fiscalYearEnd && report.date <= windowEnd
        }), q4Index >= 3
        else { return nil }

        let fiscalYearReports = actualReports[(q4Index - 3)...q4Index]
        guard fiscalYearReports.count == 4 else { return nil }

        return fiscalYearReports.reduce(0) { $0 + $1.eps }
    }

    /// Picks the nearest future fiscal-year EPS estimate.
    func summarizeAnnualAnalystEstimates(_ list: [FMPAnalystEstimate]) -> FMPAnalystEstimateSummary {
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date())

        let nextEstimate = list
            .compactMap { estimate -> (date: Date, eps: Double, impliedShareCount: Double?)? in
                guard let date = estimate.date,
                      let parsedDate = dateFormatter.date(from: date),
                      parsedDate >= today,
                      let eps = estimate.epsAvg,
                      eps > 0
                else { return nil }
                let impliedShareCount = estimate.netIncomeAvg.map { abs($0 / eps) }.flatMap { $0 > 0 ? $0 : nil }
                return (parsedDate, eps, impliedShareCount)
            }
            .sorted { $0.date < $1.date }
            .first

        return FMPAnalystEstimateSummary(
            estimatedEPSNextFiscalYear: nextEstimate?.eps,
            impliedShareCountNextFiscalYear: nextEstimate?.impliedShareCount
        )
    }

    /// GET /stable/quote?symbol=TWDUSD
    /// Returns the conversion rate from a statement currency into USD.
    func fetchUSDConversionRate(currency: String) async throws -> Double {
        let normalized = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized != "USD" else { return 1 }

        if let quote = try? await fetchQuote(symbol: "\(normalized)USD"), quote.price > 0 {
            return quote.price
        }

        if let quote = try? await fetchQuote(symbol: "USD\(normalized)"), quote.price > 0 {
            return 1 / quote.price
        }

        throw NSError(
            domain: "FMP",
            code: 0,
            userInfo: [NSLocalizedDescriptionKey: "Missing USD conversion rate for \(normalized)"]
        )
    }

    // MARK: - Build

    /// Combines all fetched data into a single StockData value for the UI.
    /// Called after all async fetches complete for one ticker.
    func buildStockData(
        symbol: String,
        quote: FMPQuote?,
        aftermarketTrade: FMPAftermarketTrade?,
        metrics: FMPKeyMetrics?,
        profile: FMPProfile?,
        incomeStatements: [FMPIncomeStatement],
        annualIncomeStatements: [FMPIncomeStatement],
        cashFlowStatements: [FMPCashFlowStatement],
        balanceSheet: FMPBalanceSheet?,
        earnings: FMPEarningsSummary,
        annualEstimates: FMPAnalystEstimateSummary,
        quoteToUSD: Double = 1,
        statementToUSD: Double = 1
    ) -> StockData {
        let rawPrice = preferredRawPrice(
            quote: quote,
            aftermarketTrade: aftermarketTrade,
            profile: profile
        )
        let price = rawPrice * quoteToUSD
        let yield = metrics?.freeCashFlowYieldTTM   // FCF / MarketCap ratio
        func quoteUSD(_ value: Double?) -> Double? {
            value.map { $0 * quoteToUSD }
        }
        func statementUSD(_ value: Double?) -> Double? {
            value.map { $0 * statementToUSD }
        }

        // Prefer quote market cap because it follows the traded listing. Some
        // key-metrics values for ADRs are reported in the statement currency.
        let marketCap = quoteUSD(quote?.marketCap)
            ?? quoteUSD(profile?.marketCap)
            ?? statementUSD(metrics?.marketCap)
        let tradedShareCount = (marketCap != nil && price > 0) ? marketCap! / price : nil
        let isADR = profile?.isAdr == true

        // ── LTM FCF metrics ───────────────────────────────────────────────
        // Prefer statement-derived FCF/share over freeCashFlowYieldTTM × price.
        // IBKR's "FCF Per Share (TTM)" is closer to TTM FCF divided by TTM
        // diluted shares; using current market cap can drift as price/share
        // counts update.
        let fcfLTMReported: Double? = {
            let values = cashFlowStatements.prefix(4).compactMap(\.freeCashFlow)
            if values.count == 4 { return values.reduce(0, +) }
            return metrics?.freeCashFlowToEquityTTM
        }()
        let fcfLTM = statementUSD(fcfLTMReported)

        let reportedSharesLTM: Double? = {
            let values = incomeStatements
                .prefix(4)
                .compactMap(\.weightedAverageShsOutDil)
                .filter { $0 > 0 }
            if values.count == 4 { return values.reduce(0, +) / Double(values.count) }

            return nil
        }()
        let sharesLTM = adjustedStatementShareCountForTradedShare(
            reportedSharesLTM,
            tradedShareCount: tradedShareCount,
            isADR: isADR
        ) ?? tradedShareCount

        let fcfPerShareLTM = (fcfLTM != nil && sharesLTM != nil && sharesLTM! > 0)
            ? fcfLTM! / sharesLTM!
            : yield.map { $0 * price }

        let pfcfLTM = (fcfPerShareLTM != nil && fcfPerShareLTM! > 0)
            ? price / fcfPerShareLTM!
            : yield.flatMap { $0 > 0 ? 1.0 / $0 : nil }

        // ── LTM EPS ───────────────────────────────────────────────────────
        // Sum the diluted EPS of the last 4 quarterly reports.
        let epsLTMReported = incomeStatements.isEmpty ? nil :
            incomeStatements.prefix(4).compactMap(\.epsDiluted).reduce(0, +)
        let epsLTM = statementUSD(epsLTMReported)

        // P/E LTM: only meaningful when EPS > 0 (negative EPS makes P/E meaningless)
        let peLTM: Double? = (epsLTM != nil && epsLTM! > 0) ? price / epsLTM! : nil

        // ── LFY EPS ───────────────────────────────────────────────────────
        // Prefer adjusted EPS from the earnings endpoint because that is closer
        // to IBKR/Koyfin valuation EPS. Fall back to annual GAAP diluted EPS if
        // FMP does not provide enough actual quarterly earnings records.
        let annualIncome = annualIncomeStatements.first
        let epsLastFiscalYearGAAPReported = adjustedStatementEPSForTradedShare(
            annualIncome?.epsDiluted,
            reportedShareCount: annualIncome?.weightedAverageShsOutDil,
            tradedShareCount: tradedShareCount,
            isADR: isADR
        )
        let epsLastFiscalYear = quoteUSD(earnings.adjustedEPSLastFiscalYear)
            ?? statementUSD(epsLastFiscalYearGAAPReported)
        let peLastFiscalYear = epsLastFiscalYear.flatMap { $0 > 0 ? price / $0 : nil }

        // Estimated next-fiscal-year P/E: last quoted price divided by the
        // nearest future annual analyst EPS estimate. FMP's annual analyst
        // estimates can alternate between statement-currency ordinary-share
        // basis and quote-currency traded-share basis for ADRs, so normalize
        // the share basis first, then choose the sensible USD candidate.
        let estimatedEPSNextFiscalYearUSD = annualAnalystEPSUSDForTradedShare(
            annualEstimates.estimatedEPSNextFiscalYear,
            impliedShareCount: annualEstimates.impliedShareCountNextFiscalYear,
            marketCap: marketCap,
            price: price,
            isADR: isADR,
            quoteToUSD: quoteToUSD,
            statementToUSD: statementToUSD
        )
        let peEstimatedNextFiscalYear = estimatedEPSNextFiscalYearUSD.flatMap { $0 > 0 ? price / $0 : nil }

        // ── FQ (most recent fiscal quarter) ──────────────────────────────
        let lastIncome = incomeStatements.first
        let sharesDil = adjustedStatementShareCountForTradedShare(
            lastIncome?.weightedAverageShsOutDil,
            tradedShareCount: tradedShareCount,
            isADR: isADR
        ) ?? 0

        let fcfFQ = statementUSD(cashFlowStatements.first?.freeCashFlow)

        // FCF/Share FQ: divide the quarter's FCF by the diluted share count
        let fcfPerShareFQ: Double? = (fcfFQ != nil && sharesDil > 0) ? fcfFQ! / sharesDil : nil

        let nextEPSEstimate = quoteUSD(earnings.nextEPSEstimate)
        let nextRevenueEstimate = quoteUSD(earnings.nextRevenueEstimate)
        let accruedRevenueEstimate: Double? = {
            guard let revenue = nextRevenueEstimate,
                  let previous = earnings.previousReportDate,
                  let next = earnings.nextReportDate,
                  next > previous
            else { return nil }

            let calendar = Calendar(identifier: .gregorian)
            let today = calendar.startOfDay(for: Date())
            let total = next.timeIntervalSince(previous)
            guard total > 0 else { return nil }

            let elapsed = min(max(today.timeIntervalSince(previous), 0), total)
            return revenue * elapsed / total
        }()

        let sharesForAccruedRevenue = sharesDil > 0 ? sharesDil : (sharesLTM ?? 0)
        let accruedRevenueEstimatePerShare = (accruedRevenueEstimate != nil && sharesForAccruedRevenue > 0)
            ? accruedRevenueEstimate! / sharesForAccruedRevenue
            : nil

        // ── Net Debt ──────────────────────────────────────────────────────
        // Formula: (short-term debt + long-term debt) – (cash + short-term investments)
        // This EXCLUDES capital lease obligations, matching IBKR's "Net Debt – LFI" definition.
        // A negative value (e.g. -$72B for NVDA) means the company has MORE liquid assets than debt.
        let netDebt: Double? = {
            guard let liquid = balanceSheet?.cashAndShortTermInvestments else { return nil }
            let debt = (balanceSheet?.shortTermDebt ?? 0) + (balanceSheet?.longTermDebt ?? 0)
            return statementToUSD * (debt - liquid)
        }()
        let netDebtToFCFLTM = (netDebt != nil && fcfLTM != nil && fcfLTM! > 0)
            ? netDebt! / fcfLTM!
            : nil

        return StockData(
            symbol:         symbol,
            name:           quote?.name     ?? symbol,
            price:          price,
            fcfLTM:         fcfLTM,
            fcfPerShareLTM: fcfPerShareLTM,
            pfcfLTM:        pfcfLTM,
            epsLTM:         epsLTM,
            peLTM:          peLTM,
            epsLastFiscalYear: epsLastFiscalYear,
            peLastFiscalYear: peLastFiscalYear,
            marketCap:      marketCap,
            fcfFQ:          fcfFQ,
            fcfPerShareFQ:  fcfPerShareFQ,
            // Prefer adjusted EPS (matches IBKR). Fall back to GAAP diluted if unavailable.
            epsFQ:          quoteUSD(earnings.adjustedEPSFQ) ?? statementUSD(lastIncome?.epsDiluted),
            estimatedEPSNextFiscalYear: estimatedEPSNextFiscalYearUSD,
            peEstimatedNextFiscalYear: peEstimatedNextFiscalYear,
            nextEarningsDate: earnings.nextReportDate,
            nextEPSEstimate: nextEPSEstimate,
            nextRevenueEstimate: nextRevenueEstimate,
            accruedRevenueEstimate: accruedRevenueEstimate,
            accruedRevenueEstimatePerShare: accruedRevenueEstimatePerShare,
            salesFQ0:       incomeStatements.indices.contains(0) ? statementUSD(incomeStatements[0].revenue) : nil,
            salesFQ1:       incomeStatements.indices.contains(1) ? statementUSD(incomeStatements[1].revenue) : nil,
            salesFQ2:       incomeStatements.indices.contains(2) ? statementUSD(incomeStatements[2].revenue) : nil,
            salesFQ3:       incomeStatements.indices.contains(3) ? statementUSD(incomeStatements[3].revenue) : nil,
            netDebt:        netDebt,
            netDebtToFCFLTM: netDebtToFCFLTM,
            quoteToUSD:     quoteToUSD
        )
    }

    /// Updates only price-derived fields after a lightweight quote refresh.
    /// Financial statement and estimate denominators are kept from the last full refresh.
    func updatePriceFields(
        in stock: StockData,
        quote: FMPQuote?,
        aftermarketTrade: FMPAftermarketTrade?
    ) -> StockData {
        let fallbackRawPrice = stock.quoteToUSD > 0 ? stock.price / stock.quoteToUSD : stock.price
        let rawPrice = preferredRawPrice(
            quote: quote,
            aftermarketTrade: aftermarketTrade,
            fallbackRawPrice: fallbackRawPrice
        )
        let price = rawPrice * stock.quoteToUSD

        var updated = stock
        let previousPrice = stock.price
        updated.price = price
        updated.hasError = false

        if let epsLTM = stock.epsLTM, epsLTM > 0 {
            updated.peLTM = price / epsLTM
        } else {
            updated.peLTM = nil
        }

        if let epsLastFiscalYear = stock.epsLastFiscalYear, epsLastFiscalYear > 0 {
            updated.peLastFiscalYear = price / epsLastFiscalYear
        } else {
            updated.peLastFiscalYear = nil
        }

        if let fcfPerShareLTM = stock.fcfPerShareLTM, fcfPerShareLTM > 0 {
            updated.pfcfLTM = price / fcfPerShareLTM
        } else {
            updated.pfcfLTM = nil
        }

        if let estimatedEPSNextFiscalYear = stock.estimatedEPSNextFiscalYear,
           estimatedEPSNextFiscalYear > 0 {
            updated.peEstimatedNextFiscalYear = price / estimatedEPSNextFiscalYear
        } else {
            updated.peEstimatedNextFiscalYear = nil
        }

        if let quoteMarketCap = quote?.marketCap {
            updated.marketCap = quoteMarketCap * stock.quoteToUSD
        } else if let marketCap = stock.marketCap, previousPrice > 0 {
            updated.marketCap = marketCap * price / previousPrice
        }

        return updated
    }

    private func adjustedAnnualAnalystEPSForTradedShare(
        _ eps: Double?,
        impliedShareCount: Double?,
        marketCap: Double?,
        price: Double,
        isADR: Bool
    ) -> Double? {
        guard let rawEPS = eps, rawEPS > 0 else { return eps }
        guard isADR,
              let impliedShareCount,
              let marketCap,
              price > 0
        else { return eps }

        let tradedShareCount = marketCap / price
        guard tradedShareCount > 0 else { return eps }

        let ratio = impliedShareCount / tradedShareCount
        guard ratio > 1.5, ratio < 20 else { return eps }

        let roundedRatio = ratio.rounded()
        let adjustment = abs(ratio - roundedRatio) <= 0.35 ? roundedRatio : ratio
        return rawEPS * adjustment
    }

    private func annualAnalystEPSUSDForTradedShare(
        _ eps: Double?,
        impliedShareCount: Double?,
        marketCap: Double?,
        price: Double,
        isADR: Bool,
        quoteToUSD: Double,
        statementToUSD: Double
    ) -> Double? {
        guard let tradedShareEPS = adjustedAnnualAnalystEPSForTradedShare(
            eps,
            impliedShareCount: impliedShareCount,
            marketCap: marketCap,
            price: price,
            isADR: isADR
        ), tradedShareEPS > 0 else {
            return nil
        }

        let statementCurrencyCandidate = tradedShareEPS * statementToUSD
        let quoteCurrencyCandidate = tradedShareEPS * quoteToUSD

        return preferredAnnualEPSUSDCandidate(
            price: price,
            statementCurrencyCandidate: statementCurrencyCandidate,
            quoteCurrencyCandidate: quoteCurrencyCandidate
        )
    }

    private func preferredAnnualEPSUSDCandidate(
        price: Double,
        statementCurrencyCandidate: Double,
        quoteCurrencyCandidate: Double
    ) -> Double {
        let statementPE = statementCurrencyCandidate > 0 ? price / statementCurrencyCandidate : Double.infinity
        let quotePE = quoteCurrencyCandidate > 0 ? price / quoteCurrencyCandidate : Double.infinity

        func reasonableForwardPE(_ value: Double) -> Bool {
            value.isFinite && value >= 1 && value <= 300
        }

        let statementLooksReasonable = reasonableForwardPE(statementPE)
        let quoteLooksReasonable = reasonableForwardPE(quotePE)

        if !statementLooksReasonable, quoteLooksReasonable {
            return quoteCurrencyCandidate
        }

        if !quoteLooksReasonable, statementLooksReasonable {
            return statementCurrencyCandidate
        }

        return statementCurrencyCandidate
    }

    private func adjustedStatementShareCountForTradedShare(
        _ shares: Double?,
        tradedShareCount: Double?,
        isADR: Bool
    ) -> Double? {
        guard let shares, shares > 0 else { return nil }
        guard isADR,
              let tradedShareCount,
              tradedShareCount > 0
        else { return shares }

        let ratio = shares / tradedShareCount
        guard ratio > 1.5, ratio < 20 else { return shares }

        let roundedRatio = ratio.rounded()
        let adjustment = abs(ratio - roundedRatio) <= 0.35 ? roundedRatio : ratio
        return shares / adjustment
    }

    private func adjustedStatementEPSForTradedShare(
        _ eps: Double?,
        reportedShareCount: Double?,
        tradedShareCount: Double?,
        isADR: Bool
    ) -> Double? {
        guard let eps else { return nil }
        guard isADR,
              let reportedShareCount,
              let tradedShareCount,
              reportedShareCount > 0,
              tradedShareCount > 0
        else { return eps }

        let ratio = reportedShareCount / tradedShareCount
        guard ratio > 1.5, ratio < 20 else { return eps }

        let roundedRatio = ratio.rounded()
        let adjustment = abs(ratio - roundedRatio) <= 0.35 ? roundedRatio : ratio
        return eps * adjustment
    }

    private func preferredRawPrice(
        quote: FMPQuote?,
        aftermarketTrade: FMPAftermarketTrade?,
        profile: FMPProfile?
    ) -> Double {
        let quotePrice = quote?.price ?? profile?.price ?? 0
        return preferredRawPrice(
            quote: quote,
            aftermarketTrade: aftermarketTrade,
            fallbackRawPrice: quotePrice
        )
    }

    private func preferredRawPrice(
        quote: FMPQuote?,
        aftermarketTrade: FMPAftermarketTrade?,
        fallbackRawPrice: Double
    ) -> Double {
        let quotePrice = quote?.price ?? fallbackRawPrice

        guard let aftermarketTrade,
              aftermarketTrade.price > 0
        else { return quotePrice }

        let quoteTimestamp = normalizedUnixSeconds(quote?.timestamp)
        let aftermarketTimestamp = normalizedUnixSeconds(aftermarketTrade.timestamp)

        if let quoteTimestamp, let aftermarketTimestamp {
            return aftermarketTimestamp >= quoteTimestamp ? aftermarketTrade.price : quotePrice
        }

        if quote == nil, aftermarketTimestamp != nil {
            return aftermarketTrade.price
        }

        return quotePrice
    }

    private func normalizedUnixSeconds(_ timestamp: Double?) -> Double? {
        guard let timestamp else { return nil }
        return timestamp > 1_000_000_000_000 ? timestamp / 1_000 : timestamp
    }

    // MARK: - Private networking

    /// FMP wraps error messages in a JSON body even when HTTP status is 200.
    /// Example: { "Error Message": "Invalid API KEY..." }
    private struct FMPErrorBody: Decodable {
        let message: String?
        enum CodingKeys: String, CodingKey { case message = "Error Message" }
    }

    /// Generic HTTP GET helper used by every public fetch function.
    /// - Builds the URL from base + path + params + apikey
    /// - Checks for FMP error messages in the JSON body
    /// - Throws an NSError with the HTTP status code and body text if not 200
    private func get<T: Decodable>(_ type: T.Type, path: String, params: [String: String]) async throws -> T {
        var comps = URLComponents(string: "\(base)/\(path)")!
        comps.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        comps.queryItems?.append(URLQueryItem(name: "apikey", value: apiKey))
        guard let url = comps.url else { throw URLError(.badURL) }

        let (data, response) = try await URLSession.shared.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        // FMP may return HTTP 200 with a JSON error body — check for it first
        if let err = try? JSONDecoder().decode(FMPErrorBody.self, from: data), let msg = err.message {
            throw NSError(domain: "FMP", code: status, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        guard status == 200 else {
            let body = String(data: data, encoding: .utf8)?.prefix(300) ?? ""
            throw NSError(domain: "FMP", code: status,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(status): \(body)"])
        }

        return try JSONDecoder().decode(type, from: data)
    }
}
