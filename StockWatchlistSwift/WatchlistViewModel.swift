import Foundation
import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// WatchlistViewModel.swift
//
// PURPOSE: The "brain" between the network layer and the UI.
//   • Owns the list of ticker symbols the user has added
//   • Triggers data fetches and stores the results
//   • Persists the ticker list to UserDefaults so it survives app restarts
//   • Exposes simple actions (refresh, addTicker, removeTicker) for the view
//
// SWIFT CONCURRENCY:
//   The class is marked @MainActor, meaning all its properties and methods run
//   on the main thread. This keeps UI updates safe — SwiftUI requires that
//   @Published / @Observable changes happen on the main thread.
//
//   Inside refresh(), we use withTaskGroup to launch up to 5 stocks in parallel.
//   A full refresh makes 10 core API calls per stock via "async let". Non-USD
//   listing or statement currencies add one FX quote per currency per refresh.
//   Automatic refreshes use only price endpoints so they do not repeatedly pull
//   low-frequency financial statements and analyst estimates.
//
// PERSISTENCE:
//   Tickers are stored as a [String] in UserDefaults under "watchlist_tickers".
//   Column configuration is stored separately by ColumnConfig.swift.
// ─────────────────────────────────────────────────────────────────────────────

// Default tickers shown on a fresh install.
// Change these if you want different stocks pre-loaded.
private let defaultTickers = ["NVDA", "TSM", "AAPL"]

struct UserWatchlist: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var tickers: [String]

    init(id: UUID = UUID(), name: String, tickers: [String]) {
        self.id = id
        self.name = name
        self.tickers = tickers
    }
}

struct UserURLShortcut: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var urlString: String

    init(id: UUID = UUID(), name: String, urlString: String) {
        self.id = id
        self.name = name
        self.urlString = urlString
    }
}

enum WatchlistNavigationKind: String, Codable, Hashable, Sendable {
    case watchlist
    case url
}

struct WatchlistNavigationItem: Identifiable, Codable, Hashable, Sendable {
    let kind: WatchlistNavigationKind
    let itemID: UUID

    var id: String {
        "\(kind.rawValue)-\(itemID.uuidString)"
    }

    init(kind: WatchlistNavigationKind, itemID: UUID) {
        self.kind = kind
        self.itemID = itemID
    }
}

// UserDefaults key for the old single saved ticker list. Kept for migration.
private let tickersKey = "watchlist_tickers"
private let watchlistsKey = "watchlists_v1"
private let urlShortcutsKey = "watchlist_url_shortcuts_v1"
private let navigationItemsKey = "watchlist_navigation_items_v1"
private let activeWatchlistIDKey = "active_watchlist_id_v1"
private let positionsKey = "watchlist_positions"
private let defaultWatchlistName = "Watchlist"

private enum WatchlistValidationError: LocalizedError {
    case emptySymbol
    case tickerNotFound(String)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .emptySymbol:
            return "Enter a ticker symbol."
        case .tickerNotFound(let symbol):
            return "Ticker not found: \(symbol)"
        case .invalidURL:
            return "Enter a valid URL."
        }
    }
}

private actor FXRateCache {
    private var rates: [String: Double] = ["USD": 1]
    private var tasks: [String: Task<Double, Error>] = [:]

    func rate(currency: String, service: FMPService) async throws -> Double {
        let normalized = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return 1 }

        if let rate = rates[normalized] { return rate }
        if let task = tasks[normalized] { return try await task.value }

        let task = Task { try await service.fetchUSDConversionRate(currency: normalized) }
        tasks[normalized] = task

        do {
            let rate = try await task.value
            rates[normalized] = rate
            tasks[normalized] = nil
            return rate
        } catch {
            tasks[normalized] = nil
            throw error
        }
    }
}

// @Observable replaces the older ObservableObject / @Published pattern.
// SwiftUI automatically re-renders any view that reads a property of this class
// whenever that property changes.
@MainActor
@Observable
final class WatchlistViewModel {

    // ── Published state (views read these) ───────────────────────────────
    var stocks: [StockData] = []        // The data rows shown in the table
    var isLoading    = false            // True only on the very first load (shows spinner)
    var errorMessage: String?           // Non-nil triggers the error alert in the view
    var lastUpdated  = ""               // Formatted time of last successful fetch (not displayed currently)

    private(set) var watchlists: [UserWatchlist] = []
    private(set) var urlShortcuts: [UserURLShortcut] = []
    private(set) var navigationItems: [WatchlistNavigationItem] = []
    private(set) var activeWatchlistID = UUID()
    private(set) var tickers: [String] = []  // Ordered list of ticker symbols
    private(set) var positionsBySymbol: [String: Double] = [:]
    private var stockCacheBySymbol: [String: StockData] = [:]
    private let service: FMPService

    var activeWatchlistName: String {
        watchlists.first { $0.id == activeWatchlistID }?.name ?? defaultWatchlistName
    }

    // MARK: - Init

    init(apiKey: String) {
        service = FMPService(apiKey: apiKey)

        let savedWatchlists = Self.loadSavedWatchlists()
        watchlists = savedWatchlists.watchlists
        activeWatchlistID = savedWatchlists.activeID
        tickers = watchlists.first { $0.id == activeWatchlistID }?.tickers
            ?? watchlists.first?.tickers
            ?? defaultTickers
        urlShortcuts = Self.loadURLShortcuts()
        navigationItems = Self.reconciledNavigationItems(
            Self.loadNavigationItems(),
            watchlists: watchlists,
            urlShortcuts: urlShortcuts
        )
        positionsBySymbol = Self.loadPositions()
        saveNavigationItems()
    }

    // MARK: - Refresh

    /// Fetches fresh data for every ticker in the list.
    /// Stocks are processed in batches of 5 to avoid flooding the API.
    /// Within each batch, all 10 core API calls per stock run in parallel.
    func refresh() async {
        // Only show the full-screen spinner on first load (stocks array is empty)
        isLoading = stocks.isEmpty
        errorMessage = nil
        let current = tickers   // Capture snapshot so mutations mid-fetch don't cause issues

        let results = await fetchFullStockData(for: current)
        cacheFetchedStocks(results)

        guard current == tickers else {
            isLoading = false
            return
        }

        stocks = cachedStocks(for: current)
        updateLastUpdated()
        isLoading = false
    }

    /// Lightweight automatic refresh for high-frequency price updates.
    /// Keeps financial statement and estimate denominators from the latest full refresh.
    func refreshPrices() async {
        guard !stocks.isEmpty else {
            await refresh()
            return
        }

        let current = tickers
        let svc = service
        let existingBySymbol = Dictionary(uniqueKeysWithValues: stocks.map { ($0.symbol, $0) })

        var results: [StockData] = []

        for batchStart in stride(from: 0, to: current.count, by: 5) {
            let batch = Array(current[batchStart ..< min(batchStart + 5, current.count)])

            let batchResults = await withTaskGroup(of: StockData?.self) { group in
                for symbol in batch {
                    guard let existing = existingBySymbol[symbol] else { continue }

                    group.addTask {
                        async let q = try? svc.fetchQuote(symbol: symbol)
                        async let ahTrade = try? svc.fetchAftermarketTrade(symbol: symbol)
                        let (quote, aftermarketTrade) = await (q, ahTrade)

                        guard quote != nil || aftermarketTrade != nil else {
                            return existing
                        }

                        return svc.updatePriceFields(
                            in: existing,
                            quote: quote,
                            aftermarketTrade: aftermarketTrade
                        )
                    }
                }

                var data: [StockData] = []
                for await stock in group {
                    if let stock { data.append(stock) }
                }
                return data
            }

            results.append(contentsOf: batchResults)
        }

        let order = Dictionary(uniqueKeysWithValues: current.enumerated().map { ($1, $0) })
        cacheFetchedStocks(results)

        guard current == tickers else { return }

        stocks = results
            .sorted { (order[$0.symbol] ?? 0) < (order[$1.symbol] ?? 0) }
            .map(applyingSavedPosition)

        updateLastUpdated()
    }

    // MARK: - Watchlist management

    func createWatchlist(named rawName: String) {
        syncActiveWatchlistTickers()

        let baseName = Self.normalizedWatchlistName(rawName)
        let name = Self.uniqueWatchlistName(baseName, in: watchlists)
        let watchlist = UserWatchlist(name: name, tickers: [])

        watchlists.append(watchlist)
        navigationItems.append(WatchlistNavigationItem(kind: .watchlist, itemID: watchlist.id))
        activeWatchlistID = watchlist.id
        tickers = []
        stocks = []
        errorMessage = nil
        save()
    }

    func createURLShortcut(named rawName: String, url rawURL: String) throws {
        let urlString = try Self.normalizedURLString(rawURL)
        let baseName = Self.normalizedURLShortcutName(rawName, urlString: urlString)
        let name = Self.uniqueURLShortcutName(baseName, in: urlShortcuts)
        let shortcut = UserURLShortcut(name: name, urlString: urlString)

        urlShortcuts.append(shortcut)
        navigationItems.append(WatchlistNavigationItem(kind: .url, itemID: shortcut.id))
        saveURLShortcuts()
    }

    func renameURLShortcut(_ id: UUID, to rawName: String) {
        guard let index = urlShortcuts.firstIndex(where: { $0.id == id }) else { return }

        let baseName = Self.normalizedWatchlistName(rawName)
        let otherShortcuts = urlShortcuts.filter { $0.id != id }
        urlShortcuts[index].name = Self.uniqueURLShortcutName(baseName, in: otherShortcuts)
        saveURLShortcuts()
    }

    func updateURLShortcutURL(_ id: UUID, url rawURL: String) throws {
        guard let index = urlShortcuts.firstIndex(where: { $0.id == id }) else { return }

        urlShortcuts[index].urlString = try Self.normalizedURLString(rawURL)
        saveURLShortcuts()
    }

    func deleteURLShortcut(_ id: UUID) {
        urlShortcuts.removeAll { $0.id == id }
        navigationItems.removeAll { $0.kind == .url && $0.itemID == id }
        saveURLShortcuts()
    }

    func selectWatchlist(_ id: UUID) async {
        guard id != activeWatchlistID,
              let watchlist = watchlists.first(where: { $0.id == id })
        else { return }

        syncActiveWatchlistTickers()
        activeWatchlistID = id
        tickers = watchlist.tickers
        errorMessage = nil
        save()
        displayCachedStocksForCurrentWatchlist()
        await loadMissingStocksForCurrentWatchlist()
    }

    func renameWatchlist(_ id: UUID, to rawName: String) {
        guard let index = watchlists.firstIndex(where: { $0.id == id }) else { return }

        let baseName = Self.normalizedWatchlistName(rawName)
        let otherWatchlists = watchlists.filter { $0.id != id }
        watchlists[index].name = Self.uniqueWatchlistName(baseName, in: otherWatchlists)
        save()
    }

    func reorderWatchlists(moving sourceID: UUID, to targetID: UUID) {
        guard sourceID != targetID,
              let sourceIndex = watchlists.firstIndex(where: { $0.id == sourceID }),
              let targetIndex = watchlists.firstIndex(where: { $0.id == targetID })
        else { return }

        syncActiveWatchlistTickers()
        let watchlist = watchlists.remove(at: sourceIndex)
        let insertionIndex = sourceIndex < targetIndex
            ? min(targetIndex, watchlists.count)
            : targetIndex
        watchlists.insert(watchlist, at: insertionIndex)
        save()
    }

    func reorderNavigationItems(moving source: WatchlistNavigationItem, to target: WatchlistNavigationItem) {
        guard source != target,
              let sourceIndex = navigationItems.firstIndex(of: source),
              let targetIndex = navigationItems.firstIndex(of: target)
        else { return }

        let item = navigationItems.remove(at: sourceIndex)
        let insertionIndex = sourceIndex < targetIndex
            ? min(targetIndex, navigationItems.count)
            : targetIndex
        navigationItems.insert(item, at: insertionIndex)
        saveNavigationItems()
    }

    func deleteWatchlist(_ id: UUID) async {
        guard watchlists.count > 1,
              let index = watchlists.firstIndex(where: { $0.id == id })
        else { return }

        let deletingActiveWatchlist = activeWatchlistID == id
        watchlists.remove(at: index)
        navigationItems.removeAll { $0.kind == .watchlist && $0.itemID == id }

        if deletingActiveWatchlist {
            let nextIndex = min(index, watchlists.index(before: watchlists.endIndex))
            let nextWatchlist = watchlists[nextIndex]
            activeWatchlistID = nextWatchlist.id
            tickers = nextWatchlist.tickers
            errorMessage = nil
        }

        positionsBySymbol = positionsBySymbol.filter { allWatchlistSymbols.contains($0.key) }
        stockCacheBySymbol = stockCacheBySymbol.filter { allWatchlistSymbols.contains($0.key) }
        save()
        savePositions()

        if deletingActiveWatchlist {
            displayCachedStocksForCurrentWatchlist()
            await loadMissingStocksForCurrentWatchlist()
        }
    }

    /// Adds a ticker to the end of the list and immediately fetches its data.
    /// The symbol is validated with a lightweight quote/profile lookup before
    /// it is persisted, so invalid tickers do not create error rows.
    /// Does nothing if the ticker is already present.
    func addTicker(_ symbol: String) async throws {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { throw WatchlistValidationError.emptySymbol }
        guard !tickers.contains(normalized) else { return }

        async let quote = service.fetchQuote(symbol: normalized)
        async let profile = service.fetchProfile(symbol: normalized)
        let (quoteData, profileData) = try await (quote, profile)

        guard Self.isValidTicker(quote: quoteData, profile: profileData) else {
            throw WatchlistValidationError.tickerNotFound(normalized)
        }

        tickers.append(normalized)
        save()
        displayCachedStocksForCurrentWatchlist()
        await loadMissingStocksForCurrentWatchlist()
    }

    /// Removes a ticker from the list and its row from the table immediately (no network call).
    func removeTicker(_ symbol: String) {
        tickers.removeAll { $0 == symbol }
        stocks.removeAll  { $0.symbol == symbol }
        save()

        if !allWatchlistSymbols.contains(symbol) {
            positionsBySymbol.removeValue(forKey: symbol)
            stockCacheBySymbol.removeValue(forKey: symbol)
        }
        savePositions()
    }

    /// Replaces the saved watchlist order after editing.
    /// Existing fetched rows are kept and re-sorted; deleted tickers disappear immediately.
    func updateTickers(_ symbols: [String]) {
        var seen = Set<String>()
        tickers = symbols
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }

        save()
        displayCachedStocksForCurrentWatchlist()

        positionsBySymbol = positionsBySymbol.filter { allWatchlistSymbols.contains($0.key) }
        stockCacheBySymbol = stockCacheBySymbol.filter { allWatchlistSymbols.contains($0.key) }
        savePositions()
        Task { await loadMissingStocksForCurrentWatchlist() }
    }

    /// Replaces the locally stored manual positions.
    /// Empty fields are omitted and show "–" in the table.
    func updatePositions(_ positions: [String: Double]) {
        let active = Set(tickers)
        var updatedPositions = positionsBySymbol

        for symbol in active {
            updatedPositions.removeValue(forKey: symbol)
        }

        for entry in positions {
            let symbol = entry.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard active.contains(symbol), entry.value != 0 else { continue }
            updatedPositions[symbol] = entry.value
        }

        positionsBySymbol = updatedPositions.filter { allWatchlistSymbols.contains($0.key) }

        stocks = stocks.map(applyingSavedPosition)
        savePositions()
    }

    // MARK: - Private

    private func fetchFullStockData(for symbols: [String]) async -> [StockData] {
        let svc = service       // Capture value type so it can cross actor boundaries
        let fxRates = FXRateCache()
        var results: [StockData] = []

        // Process tickers in batches of 5
        for batchStart in stride(from: 0, to: symbols.count, by: 5) {
            let batch = Array(symbols[batchStart ..< min(batchStart + 5, symbols.count)])

            // withTaskGroup runs all stocks in this batch concurrently
            let batchResults = await withTaskGroup(of: StockData.self) { group in
                for symbol in batch {
                    group.addTask {
                        do {
                            // Core API calls launched simultaneously for this stock.
                            // The extended-hours trade request is optional: if FMP has
                            // no data or access changes, the row still uses regular quote.
                            async let q = svc.fetchQuote(symbol: symbol)
                            async let ahTrade = try? svc.fetchAftermarketTrade(symbol: symbol)
                            async let profile = svc.fetchProfile(symbol: symbol)
                            async let km = svc.fetchKeyMetrics(symbol: symbol)
                            async let is_ = svc.fetchIncomeStatements(symbol: symbol, limit: 4)
                            async let annualIncome = svc.fetchAnnualIncomeStatements(symbol: symbol, limit: 1)
                            async let cf = svc.fetchCashFlowStatements(symbol: symbol, limit: 4)
                            async let bs = svc.fetchBalanceSheet(symbol: symbol)
                            async let earnings = svc.fetchEarnings(symbol: symbol, limit: 20)
                            async let annualEstimates = svc.fetchAnnualAnalystEstimates(symbol: symbol, limit: 10)

                            // Await all results together
                            let (
                                quote,
                                aftermarketTrade,
                                profileData,
                                metrics,
                                income,
                                annualIncomeList,
                                cashFlow,
                                balance,
                                earningsList,
                                annualEstimateList
                            ) = try await (q, ahTrade, profile, km, is_, annualIncome, cf, bs, earnings, annualEstimates)
                            let earningsSummary = svc.summarizeEarnings(
                                earningsList,
                                lastFiscalYearEnd: annualIncomeList.first?.date
                            )
                            let annualEstimateSummary = svc.summarizeAnnualAnalystEstimates(annualEstimateList)

                            let quoteToUSD = try await fxRates.rate(
                                currency: profileData?.currency ?? "USD",
                                service: svc
                            )

                            let statementCurrency = income.first?.reportedCurrency
                                ?? annualIncomeList.first?.reportedCurrency
                                ?? cashFlow.first?.reportedCurrency
                                ?? balance?.reportedCurrency
                                ?? profileData?.currency
                            let statementToUSD = try await fxRates.rate(
                                currency: statementCurrency ?? "USD",
                                service: svc
                            )

                            return svc.buildStockData(
                                symbol: symbol, quote: quote, aftermarketTrade: aftermarketTrade, metrics: metrics,
                                profile: profileData,
                                incomeStatements: income,
                                annualIncomeStatements: annualIncomeList,
                                cashFlowStatements: cashFlow,
                                balanceSheet: balance,
                                earnings: earningsSummary,
                                annualEstimates: annualEstimateSummary,
                                quoteToUSD: quoteToUSD,
                                statementToUSD: statementToUSD)

                        } catch {
                            // If any call fails, return a placeholder row with hasError = true.
                            // The row will be shown dimmed at 35% opacity in the table.
                            return StockData(symbol: symbol, name: symbol, price: 0, hasError: true)
                        }
                    }
                }

                // Collect results from the task group (order is not guaranteed by TaskGroup)
                var data: [StockData] = []
                for await stock in group { data.append(stock) }
                return data
            }
            results.append(contentsOf: batchResults)
        }

        // Re-sort results to match the requested ticker order
        // (TaskGroup returns results in completion order, not insertion order)
        let order = Dictionary(uniqueKeysWithValues: symbols.enumerated().map { ($1, $0) })
        return results.sorted { (order[$0.symbol] ?? 0) < (order[$1.symbol] ?? 0) }
    }

    private func loadMissingStocksForCurrentWatchlist() async {
        let current = tickers
        let missing = current.filter { stockCacheBySymbol[$0] == nil }
        guard !missing.isEmpty else { return }

        isLoading = stocks.isEmpty
        let fetched = await fetchFullStockData(for: missing)
        cacheFetchedStocks(fetched)

        guard current == tickers else {
            isLoading = false
            return
        }

        stocks = cachedStocks(for: current)
        updateLastUpdated()
        isLoading = false
    }

    private func displayCachedStocksForCurrentWatchlist() {
        stocks = cachedStocks(for: tickers)
    }

    private func cachedStocks(for symbols: [String]) -> [StockData] {
        symbols
            .compactMap { stockCacheBySymbol[$0] }
            .map(applyingSavedPosition)
    }

    private func cacheFetchedStocks(_ fetched: [StockData]) {
        for stock in fetched {
            var cached = stock
            cached.position = nil
            stockCacheBySymbol[cached.symbol] = cached
        }
    }

    private func updateLastUpdated() {
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        lastUpdated = fmt.string(from: Date())
    }

    /// Persists the current ticker list to UserDefaults.
    private func save() {
        syncActiveWatchlistTickers()
        if let data = try? JSONEncoder().encode(watchlists) {
            UserDefaults.standard.set(data, forKey: watchlistsKey)
        }
        UserDefaults.standard.set(activeWatchlistID.uuidString, forKey: activeWatchlistIDKey)
        UserDefaults.standard.set(tickers, forKey: tickersKey)
        saveNavigationItems()
    }

    private func syncActiveWatchlistTickers() {
        guard let index = watchlists.firstIndex(where: { $0.id == activeWatchlistID }) else { return }
        watchlists[index].tickers = tickers
    }

    private var allWatchlistSymbols: Set<String> {
        Set(watchlists.flatMap(\.tickers))
    }

    private func applyingSavedPosition(_ stock: StockData) -> StockData {
        var updated = stock
        updated.position = positionsBySymbol[stock.symbol]
        return updated
    }

    private func savePositions() {
        if let data = try? JSONEncoder().encode(positionsBySymbol) {
            UserDefaults.standard.set(data, forKey: positionsKey)
        }
    }

    private func saveURLShortcuts() {
        if let data = try? JSONEncoder().encode(urlShortcuts) {
            UserDefaults.standard.set(data, forKey: urlShortcutsKey)
        }
        saveNavigationItems()
    }

    private func saveNavigationItems() {
        navigationItems = Self.reconciledNavigationItems(
            navigationItems,
            watchlists: watchlists,
            urlShortcuts: urlShortcuts
        )
        if let data = try? JSONEncoder().encode(navigationItems) {
            UserDefaults.standard.set(data, forKey: navigationItemsKey)
        }
    }

    private static func loadPositions() -> [String: Double] {
        guard let data = UserDefaults.standard.data(forKey: positionsKey),
              let saved = try? JSONDecoder().decode([String: Double].self, from: data)
        else {
            return [:]
        }
        return saved
    }

    private static func loadURLShortcuts() -> [UserURLShortcut] {
        guard let data = UserDefaults.standard.data(forKey: urlShortcutsKey),
              let saved = try? JSONDecoder().decode([UserURLShortcut].self, from: data)
        else {
            return []
        }

        return saved.compactMap { shortcut in
            guard let urlString = try? normalizedURLString(shortcut.urlString) else { return nil }
            return UserURLShortcut(
                id: shortcut.id,
                name: normalizedWatchlistName(shortcut.name),
                urlString: urlString
            )
        }
    }

    private static func loadNavigationItems() -> [WatchlistNavigationItem] {
        guard let data = UserDefaults.standard.data(forKey: navigationItemsKey),
              let saved = try? JSONDecoder().decode([WatchlistNavigationItem].self, from: data)
        else {
            return []
        }

        return saved
    }

    private static func reconciledNavigationItems(
        _ saved: [WatchlistNavigationItem],
        watchlists: [UserWatchlist],
        urlShortcuts: [UserURLShortcut]
    ) -> [WatchlistNavigationItem] {
        let watchlistIDs = Set(watchlists.map(\.id))
        let urlShortcutIDs = Set(urlShortcuts.map(\.id))
        var seen = Set<WatchlistNavigationItem>()

        var reconciled = saved.filter { item in
            let exists: Bool
            switch item.kind {
            case .watchlist:
                exists = watchlistIDs.contains(item.itemID)
            case .url:
                exists = urlShortcutIDs.contains(item.itemID)
            }
            return exists && seen.insert(item).inserted
        }

        for watchlist in watchlists {
            let item = WatchlistNavigationItem(kind: .watchlist, itemID: watchlist.id)
            if !seen.contains(item) {
                reconciled.append(item)
                seen.insert(item)
            }
        }

        for shortcut in urlShortcuts {
            let item = WatchlistNavigationItem(kind: .url, itemID: shortcut.id)
            if !seen.contains(item) {
                reconciled.append(item)
                seen.insert(item)
            }
        }

        return reconciled
    }

    private static func loadSavedWatchlists() -> (watchlists: [UserWatchlist], activeID: UUID) {
        if let data = UserDefaults.standard.data(forKey: watchlistsKey),
           let saved = try? JSONDecoder().decode([UserWatchlist].self, from: data),
           !saved.isEmpty {
            let watchlists = saved.map { watchlist in
                UserWatchlist(
                    id: watchlist.id,
                    name: normalizedWatchlistName(watchlist.name),
                    tickers: normalizedTickers(watchlist.tickers)
                )
            }
            let savedActiveID = (UserDefaults.standard.string(forKey: activeWatchlistIDKey))
                .flatMap(UUID.init(uuidString:))
            let activeID = savedActiveID.flatMap { id in
                watchlists.contains { $0.id == id } ? id : nil
            } ?? watchlists[0].id
            return (watchlists, activeID)
        }

        let savedTickers = UserDefaults.standard.array(forKey: tickersKey) as? [String]
        let initialTickers = (savedTickers?.isEmpty == false) ? savedTickers! : defaultTickers
        let watchlist = UserWatchlist(
            name: defaultWatchlistName,
            tickers: normalizedTickers(initialTickers)
        )
        return ([watchlist], watchlist.id)
    }

    private static func normalizedTickers(_ symbols: [String]) -> [String] {
        var seen = Set<String>()
        return symbols
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func normalizedWatchlistName(_ rawName: String) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? defaultWatchlistName : name
    }

    private static func normalizedURLShortcutName(_ rawName: String, urlString: String) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }

        return URL(string: urlString)?.host ?? "URL"
    }

    private static func uniqueWatchlistName(_ baseName: String, in watchlists: [UserWatchlist]) -> String {
        let existing = Set(watchlists.map { $0.name.lowercased() })
        guard existing.contains(baseName.lowercased()) else { return baseName }

        var suffix = 2
        while existing.contains("\(baseName) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(baseName) \(suffix)"
    }

    private static func uniqueURLShortcutName(_ baseName: String, in shortcuts: [UserURLShortcut]) -> String {
        let existing = Set(shortcuts.map { $0.name.lowercased() })
        guard existing.contains(baseName.lowercased()) else { return baseName }

        var suffix = 2
        while existing.contains("\(baseName) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(baseName) \(suffix)"
    }

    private static func normalizedURLString(_ rawURL: String) throws -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WatchlistValidationError.invalidURL }

        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host?.isEmpty == false,
              let url = components.url
        else {
            throw WatchlistValidationError.invalidURL
        }

        return url.absoluteString
    }

    private static func isValidTicker(quote: FMPQuote?, profile: FMPProfile?) -> Bool {
        let hasQuote = quote.map { quote in
            quote.price > 0 && quote.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        } ?? false

        let hasProfile = profile.map { profile in
            let price = profile.price ?? 0
            let name = profile.companyName?.trimmingCharacters(in: .whitespacesAndNewlines)
            return price > 0 && name?.isEmpty == false
        } ?? false

        return hasQuote || hasProfile
    }
}
