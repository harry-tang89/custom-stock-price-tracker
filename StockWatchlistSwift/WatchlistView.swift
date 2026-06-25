import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Adjust this to tune the spacing between the iPhone toolbar buttons.
private let iosToolbarButtonSpacing: CGFloat = 16

private enum PriceRefreshInterval: String, CaseIterable, Identifiable {
    case tenYears
    case yearly
    case quarterly
    case monthly
    case weekly
    case daily
    case oneMinute
    case oneSecond

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tenYears: "Every 10 Years"
        case .yearly: "Yearly"
        case .quarterly: "Quarterly"
        case .monthly: "Monthly"
        case .weekly: "Weekly"
        case .daily: "Daily"
        case .oneMinute: "Minutely"
        case .oneSecond: "Every Second"
        }
    }

    var duration: Duration {
        switch self {
        case .tenYears: .seconds(315_360_000)
        case .yearly: .seconds(31_536_000)
        case .quarterly: .seconds(7_776_000)
        case .monthly: .seconds(2_592_000)
        case .weekly: .seconds(604_800)
        case .daily: .seconds(86_400)
        case .oneMinute: .seconds(60)
        case .oneSecond: .seconds(1)
        }
    }
}

struct WatchlistView: View {
    let apiKey: String

    @State private var vm: WatchlistViewModel
    @State private var columnConfigs: [ColumnConfig] = loadColumnConfigs()
    @State private var approxEPS10YBySymbol: [String: Double] = ApproxEPS10Y.loadBySymbol(storageKey: ApproxEPS10Y.iosStorageKey)
    @State private var showAdd = false
    @State private var showColumns = false
    @State private var showPositions = false
    @State private var showEditWatchlist = false
    @State private var showCreateWatchlist = false
    @State private var showCreateURLShortcut = false
    @State private var newWatchlistName = ""
    @State private var renameName = ""
    @State private var renamingWatchlist: UserWatchlist?
    @State private var renamingURLShortcut: UserURLShortcut?
    @State private var editingURLShortcut: UserURLShortcut?
    @State private var editingApproxEPS10Y: ApproxEPS10YEdit?
    @State private var approxEPS10YText = ""
    @State private var sortState: SortState?
    @AppStorage("iosPriceRefreshInterval") private var priceRefreshIntervalRawValue = PriceRefreshInterval.oneMinute.rawValue
    @AppStorage("iosHideMrMarketPrice") private var hideMrMarketPrice = false
    @AppStorage("iosMigratedHiddenPriceColumn") private var migratedHiddenPriceColumn = false
    @Environment(\.openURL) private var openURL

    private var visibleColumns: [(def: ColDef, config: ColumnConfig)] {
        columnConfigs
            .filter { $0.isVisible }
            .compactMap { config in
                allColDefs.first { $0.id == config.id }.map { (def: $0, config: config) }
            }
    }

    private var activeSortState: SortState? {
        guard let sortState else { return nil }
        if hideMrMarketPrice && sortState.columnId == "price" { return nil }
        if sortState.columnId == instrumentColumnId { return sortState }
        return visibleColumns.contains { $0.def.id == sortState.columnId } ? sortState : nil
    }

    private var displayStocks: [StockData] {
        sortedStocks(
            vm.stocks,
            by: activeSortState,
            approxEPS10YBySymbol: approxEPS10YBySymbol
        )
    }

    private var stockNamesBySymbol: [String: String] {
        Dictionary(uniqueKeysWithValues: vm.stocks.map { ($0.symbol, $0.name) })
    }

    init(apiKey: String) {
        self.apiKey = apiKey
        _vm = State(initialValue: WatchlistViewModel(apiKey: apiKey))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemBackground).ignoresSafeArea()

                VStack(spacing: 0) {
                    WatchlistSwitcher(
                        watchlists: vm.watchlists,
                        urlShortcuts: vm.urlShortcuts,
                        navigationItems: vm.navigationItems,
                        activeID: vm.activeWatchlistID,
                        onCreateWatchlist: {
                            newWatchlistName = ""
                            showCreateWatchlist = true
                        },
                        onCreateURL: { showCreateURLShortcut = true },
                        onSelect: { id in Task { await vm.selectWatchlist(id) } },
                        onRename: { watchlist in
                            renameName = watchlist.name
                            renamingWatchlist = watchlist
                        },
                        onReorder: { source, target in vm.reorderNavigationItems(moving: source, to: target) },
                        onDelete: { id in Task { await vm.deleteWatchlist(id) } },
                        onOpenURL: openURLShortcut,
                        onRenameURL: { shortcut in
                            renameName = shortcut.name
                            renamingURLShortcut = shortcut
                        },
                        onEditURL: { shortcut in editingURLShortcut = shortcut },
                        onDeleteURL: vm.deleteURLShortcut
                    )

                    if vm.isLoading {
                        LoadingView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        WatchlistTableView(
                            stocks: displayStocks,
                            visibleColumns: visibleColumns,
                            sortState: activeSortState,
                            hideMrMarketPrice: hideMrMarketPrice,
                            approxEPS10YBySymbol: approxEPS10YBySymbol,
                            onSortColumn: toggleSort,
                            onEditApproxEPS10Y: editApproxEPS10Y,
                            onRemoveTicker: vm.removeTicker
                        )
                        .frame(maxHeight: .infinity, alignment: .top)

                        DataSourceFooter(apiKey: apiKey)
                    }
                }
                .refreshable { await vm.refresh() }
            }
            .navigationTitle("Watchlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .onAppear(perform: migrateHiddenPriceColumnIfNeeded)
            .task { await vm.refresh() }
            .task(id: priceRefreshIntervalRawValue) {
                await runPriceRefreshLoop()
            }
            .sheet(isPresented: $showAdd) { addTickerSheet }
            .sheet(isPresented: $showCreateURLShortcut) {
                URLShortcutSheet(
                    title: "New URL",
                    actionTitle: "Create"
                ) { name, urlString in
                    try vm.createURLShortcut(named: name, url: urlString)
                }
            }
            .sheet(item: $editingURLShortcut) { shortcut in
                EditURLSheet(
                    title: "Edit URL",
                    actionTitle: "Save",
                    initialURL: shortcut.urlString
                ) { urlString in
                    try vm.updateURLShortcutURL(shortcut.id, url: urlString)
                }
            }
            .sheet(isPresented: $showColumns) { ManageColumnsSheet(configs: $columnConfigs) }
            .sheet(isPresented: $showPositions) { editPositionsSheet }
            .sheet(isPresented: $showEditWatchlist) { editWatchlistSheet }
            .alert("Name Your Watchlist", isPresented: $showCreateWatchlist) {
                TextField("Watchlist Name", text: newWatchlistNameBinding)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()

                Button("Cancel", role: .cancel) {
                    newWatchlistName = ""
                }

                Button("Save") {
                    createNewWatchlistFromAlert()
                }
                .disabled(newWatchlistTrimmedName.isEmpty)
            } message: {
                Text("\(newWatchlistName.count) / 40")
            }
            .alert("Rename Watchlist", isPresented: renameWatchlistAlertBinding) {
                TextField("Watchlist Name", text: renameNameBinding)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()

                Button("Cancel", role: .cancel) {
                    clearRenameState()
                }

                Button("Rename") {
                    renameWatchlistFromAlert()
                }
                .disabled(renameTrimmedName.isEmpty)
            } message: {
                Text("\(renameName.count) / 40")
            }
            .alert("Rename URL", isPresented: renameURLAlertBinding) {
                TextField("URL Name", text: renameNameBinding)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()

                Button("Cancel", role: .cancel) {
                    clearRenameState()
                }

                Button("Rename") {
                    renameURLFromAlert()
                }
                .disabled(renameTrimmedName.isEmpty)
            } message: {
                Text("\(renameName.count) / 40")
            }
            .alert("Norm. EPS 10Y", isPresented: approxEPS10YAlertBinding) {
                TextField("-", text: approxEPS10YTextBinding)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()

                Button("Cancel", role: .cancel) {
                    clearApproxEPS10YEditState()
                }

                Button("Save") {
                    saveApproxEPS10YFromAlert()
                }
                .disabled(!approxEPS10YInputIsValid)
            } message: {
                Text(approxEPS10YAlertMessage)
            }
            .alert("Error", isPresented: errorAlertBinding) {
                Button("OK") { vm.errorMessage = nil }
            } message: {
                Text(vm.errorMessage ?? "")
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: iosToolbarButtonSpacing) {
                Button { showAdd = true } label: {
                    Image(systemName: "plus")
                }

                Button { Task { await vm.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }

                Button { showColumns = true } label: {
                    Image(systemName: "tablecells")
                }

                Button { showPositions = true } label: {
                    Image(systemName: "number")
                }

                Button { showEditWatchlist = true } label: {
                    Image(systemName: "pencil")
                }

                Menu {
                    Button {
                        hideMrMarketPrice = true
                        ensurePriceColumnVisible()
                        if sortState?.columnId == "price" {
                            sortState = nil
                        }
                    } label: {
                        if hideMrMarketPrice {
                            Label("Hide Mr. Market Offer", systemImage: "checkmark")
                            
                        } else {
                            Text("Hide Mr. Market Offer")
                        }
                    }

                    ForEach(PriceRefreshInterval.allCases) { interval in
                        Button {
                            hideMrMarketPrice = false
                            priceRefreshIntervalRawValue = interval.rawValue
                        } label: {
                            if !hideMrMarketPrice && interval == selectedPriceRefreshInterval {
                                Label(interval.title, systemImage: "checkmark")
                            } else {
                                Text(interval.title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "timer")
                }
            }
            .foregroundStyle(Color(.label))
        }
    }

    private var addTickerSheet: some View {
        AddTickerSheet { symbol in
            try await vm.addTicker(symbol)
        }
    }

    private var newWatchlistTrimmedName: String {
        newWatchlistName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var newWatchlistNameBinding: Binding<String> {
        Binding(
            get: { newWatchlistName },
            set: { newWatchlistName = String($0.prefix(40)) }
        )
    }

    private var renameTrimmedName: String {
        renameName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var renameNameBinding: Binding<String> {
        Binding(
            get: { renameName },
            set: { renameName = String($0.prefix(40)) }
        )
    }

    private var editWatchlistSheet: some View {
        EditWatchlistSheet(
            tickers: vm.tickers,
            stockNamesBySymbol: stockNamesBySymbol
        ) { updatedTickers in
            vm.updateTickers(updatedTickers)
        }
    }

    private var editPositionsSheet: some View {
        EditPositionsSheet(
            tickers: vm.tickers,
            positionsBySymbol: vm.positionsBySymbol,
            stockNamesBySymbol: stockNamesBySymbol
        ) { updatedPositions in
            vm.updatePositions(updatedPositions)
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )
    }

    private var renameWatchlistAlertBinding: Binding<Bool> {
        Binding(
            get: { renamingWatchlist != nil },
            set: { if !$0 { clearRenameState() } }
        )
    }

    private var renameURLAlertBinding: Binding<Bool> {
        Binding(
            get: { renamingURLShortcut != nil },
            set: { if !$0 { clearRenameState() } }
        )
    }

    private var approxEPS10YAlertBinding: Binding<Bool> {
        Binding(
            get: { editingApproxEPS10Y != nil },
            set: { if !$0 { clearApproxEPS10YEditState() } }
        )
    }

    private var approxEPS10YTextBinding: Binding<String> {
        Binding(
            get: { approxEPS10YText },
            set: { approxEPS10YText = $0 }
        )
    }

    private var approxEPS10YTrimmedText: String {
        approxEPS10YText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var approxEPS10YParsedValue: Double? {
        ApproxEPS10Y.parse(approxEPS10YTrimmedText)
    }

    private var approxEPS10YInputIsValid: Bool {
        approxEPS10YTrimmedText.isEmpty || approxEPS10YParsedValue != nil
    }

    private var approxEPS10YCurrentValue: Double? {
        guard let editingApproxEPS10Y else { return nil }
        return approxEPS10YBySymbol[editingApproxEPS10Y.symbol]
    }

    private var approxEPS10YAlertMessage: String {
        guard let editingApproxEPS10Y else {
            return "Enter a number, or leave it empty to clear."
        }

        let companyName = stockNamesBySymbol[editingApproxEPS10Y.symbol]
        let title = [editingApproxEPS10Y.symbol, companyName == editingApproxEPS10Y.symbol ? nil : companyName]
            .compactMap { $0 }
            .joined(separator: " ")

        if !approxEPS10YInputIsValid {
            return "\(title)\nEnter a number, or leave it empty to clear."
        }

        return title
    }

    private var selectedPriceRefreshInterval: PriceRefreshInterval {
        PriceRefreshInterval(rawValue: priceRefreshIntervalRawValue) ?? .oneMinute
    }

    private func runPriceRefreshLoop() async {
        let interval = selectedPriceRefreshInterval

        while !Task.isCancelled {
            do {
                try await Task.sleep(for: interval.duration)
            } catch {
                return
            }

            guard !Task.isCancelled else { return }
            await vm.refreshPrices()
        }
    }

    private func toggleSort(_ columnId: String) {
        if hideMrMarketPrice && columnId == "price" {
            sortState = nil
            return
        }

        if let sortState, sortState.columnId == columnId {
            self.sortState = sortState.direction == .ascending
                ? SortState(columnId: columnId, direction: .descending)
                : nil
        } else {
            sortState = SortState(columnId: columnId, direction: .ascending)
        }
    }

    private func openURLShortcut(_ shortcut: UserURLShortcut) {
        guard let url = URL(string: shortcut.urlString) else { return }
        openURL(url)
    }

    private func editApproxEPS10Y(_ symbol: String) {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        approxEPS10YText = ApproxEPS10Y.displayText(for: approxEPS10YBySymbol[normalized])
        editingApproxEPS10Y = ApproxEPS10YEdit(symbol: normalized)
    }

    private func updateApproxEPS10Y(for symbol: String, value: Double?) {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let value {
            approxEPS10YBySymbol[normalized] = value
        } else {
            approxEPS10YBySymbol.removeValue(forKey: normalized)
        }
        ApproxEPS10Y.saveBySymbol(approxEPS10YBySymbol, storageKey: ApproxEPS10Y.iosStorageKey)
    }

    private func saveApproxEPS10YFromAlert() {
        guard let edit = editingApproxEPS10Y, approxEPS10YInputIsValid else { return }
        updateApproxEPS10Y(for: edit.symbol, value: approxEPS10YParsedValue)
        clearApproxEPS10YEditState()
    }

    private func clearApproxEPS10YEditState() {
        editingApproxEPS10Y = nil
        approxEPS10YText = ""
    }

    private func createNewWatchlistFromAlert() {
        guard !newWatchlistTrimmedName.isEmpty else { return }
        vm.createWatchlist(named: newWatchlistTrimmedName)
        newWatchlistName = ""
    }

    private func renameWatchlistFromAlert() {
        guard let watchlist = renamingWatchlist, !renameTrimmedName.isEmpty else { return }
        vm.renameWatchlist(watchlist.id, to: renameTrimmedName)
        clearRenameState()
    }

    private func renameURLFromAlert() {
        guard let shortcut = renamingURLShortcut, !renameTrimmedName.isEmpty else { return }
        vm.renameURLShortcut(shortcut.id, to: renameTrimmedName)
        clearRenameState()
    }

    private func clearRenameState() {
        renamingWatchlist = nil
        renamingURLShortcut = nil
        renameName = ""
    }

    private func migrateHiddenPriceColumnIfNeeded() {
        guard !migratedHiddenPriceColumn else { return }
        defer { migratedHiddenPriceColumn = true }

        guard columnConfigs.first(where: { $0.id == "price" })?.isVisible == false else { return }
        hideMrMarketPrice = true
        ensurePriceColumnVisible()
    }

    private func ensurePriceColumnVisible() {
        guard let index = columnConfigs.firstIndex(where: { $0.id == "price" }),
              columnConfigs[index].isVisible == false
        else { return }

        columnConfigs[index].isVisible = true
        saveColumnConfigs(columnConfigs)
    }
}

private struct LoadingView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView().scaleEffect(1.2)
            Text("Loading…")
                .foregroundStyle(.secondary)
                .font(.subheadline)
        }
    }
}

private struct ApproxEPS10YEdit: Identifiable {
    let symbol: String
    var id: String { symbol }
}

private struct WatchlistSwitcher: View {
    let watchlists: [UserWatchlist]
    let urlShortcuts: [UserURLShortcut]
    let navigationItems: [WatchlistNavigationItem]
    let activeID: UUID
    let onCreateWatchlist: () -> Void
    let onCreateURL: () -> Void
    let onSelect: (UUID) -> Void
    let onRename: (UserWatchlist) -> Void
    let onReorder: (WatchlistNavigationItem, WatchlistNavigationItem) -> Void
    let onDelete: (UUID) -> Void
    let onOpenURL: (UserURLShortcut) -> Void
    let onRenameURL: (UserURLShortcut) -> Void
    let onEditURL: (UserURLShortcut) -> Void
    let onDeleteURL: (UUID) -> Void

    @State private var draggingItem: WatchlistNavigationItem?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Menu {
                        Button {
                            onCreateWatchlist()
                        } label: {
                            Label("New Watchlist", systemImage: "list.bullet")
                        }

                        Button {
                            onCreateURL()
                        } label: {
                            Label("New URL", systemImage: "link")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 34, height: 36)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(.label))

                    ForEach(navigationItems) { item in
                        navigationItemView(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 10)
            }
            .onAppear {
                scrollActiveItem(with: proxy, animated: false)
            }
        }
        .frame(height: 42)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
            Divider().overlay(Color(.separator).opacity(0.45))
        }
    }

    private var activeNavigationItemID: String? {
        navigationItems
            .first { $0.kind == .watchlist && $0.itemID == activeID }?
            .id
    }

    private func scrollActiveItem(with proxy: ScrollViewProxy, animated: Bool = true) {
        guard let activeNavigationItemID else { return }

        DispatchQueue.main.async {
            if animated {
                withAnimation(.snappy(duration: 0.18)) {
                    proxy.scrollTo(activeNavigationItemID, anchor: .center)
                }
            } else {
                proxy.scrollTo(activeNavigationItemID, anchor: .center)
            }
        }
    }

    @ViewBuilder
    private func navigationItemView(_ item: WatchlistNavigationItem) -> some View {
        switch item.kind {
        case .watchlist:
            if let watchlist = watchlists.first(where: { $0.id == item.itemID }) {
                watchlistButton(watchlist, item: item)
            }
        case .url:
            if let shortcut = urlShortcuts.first(where: { $0.id == item.itemID }) {
                urlShortcutButton(shortcut, item: item)
            }
        }
    }

    private func watchlistButton(_ watchlist: UserWatchlist, item: WatchlistNavigationItem) -> some View {
        let isActive = watchlist.id == activeID

        return Button {
            onSelect(watchlist.id)
        } label: {
            Text(watchlist.name)
                .font(.system(size: 16, weight: isActive ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(isActive ? Color(.label) : Color(.secondaryLabel))
                .padding(.horizontal, 10)
                .frame(height: 36)
                .overlay(alignment: .bottom) {
                    Capsule()
                        .fill(isActive ? Color.accentColor : Color.clear)
                        .frame(height: 3)
                        .padding(.horizontal, 2)
                }
        }
        .buttonStyle(.plain)
        .onDrag {
            draggingItem = item
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(
            of: [UTType.plainText],
            delegate: WatchlistNavigationItemDropDelegate(
                target: item,
                draggingItem: $draggingItem,
                onReorder: onReorder
            )
        )
        .contextMenu {
            Button("Rename") { onRename(watchlist) }

            Button(role: .destructive) {
                onDelete(watchlist.id)
            } label: {
                Label("Delete Watchlist", systemImage: "trash")
            }
            .disabled(watchlists.count <= 1)
        }
    }

    private func urlShortcutButton(_ shortcut: UserURLShortcut, item: WatchlistNavigationItem) -> some View {
        Button {
            onOpenURL(shortcut)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.system(size: 12, weight: .semibold))

                Text(shortcut.name)
                    .lineLimit(1)
            }
            .font(.system(size: 16, weight: .regular))
            .foregroundStyle(Color(.secondaryLabel))
            .padding(.horizontal, 10)
            .frame(height: 36)
        }
        .buttonStyle(.plain)
        .onDrag {
            draggingItem = item
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(
            of: [UTType.plainText],
            delegate: WatchlistNavigationItemDropDelegate(
                target: item,
                draggingItem: $draggingItem,
                onReorder: onReorder
            )
        )
        .contextMenu {
            Button {
                onOpenURL(shortcut)
            } label: {
                Label("Open in Browser", systemImage: "safari")
            }

            Button("Rename") { onRenameURL(shortcut) }

            Button {
                onEditURL(shortcut)
            } label: {
                Label("Edit URL", systemImage: "pencil")
            }

            Button(role: .destructive) {
                onDeleteURL(shortcut.id)
            } label: {
                Label("Delete URL", systemImage: "trash")
            }
        }
    }
}

private struct WatchlistNavigationItemDropDelegate: DropDelegate {
    let target: WatchlistNavigationItem
    @Binding var draggingItem: WatchlistNavigationItem?
    let onReorder: (WatchlistNavigationItem, WatchlistNavigationItem) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingItem != nil
    }

    func dropEntered(info: DropInfo) {
        guard let source = draggingItem, source != target else { return }
        withAnimation(.snappy(duration: 0.16)) {
            onReorder(source, target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingItem = nil
        return true
    }
}

private struct URLShortcutSheet: View {
    let title: String
    let actionTitle: String
    let onSave: (String, String) throws -> Void

    @State private var name: String
    @State private var urlString: String
    @State private var validationMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        actionTitle: String,
        initialName: String = "",
        initialURL: String = "",
        onSave: @escaping (String, String) throws -> Void
    ) {
        self.title = title
        self.actionTitle = actionTitle
        self.onSave = onSave
        _name = State(initialValue: initialName)
        _urlString = State(initialValue: initialURL)
    }

    private var trimmedURL: String {
        urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                TextField("Name (optional)", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onChange(of: name) { _, _ in validationMessage = nil }
                    .padding(.horizontal)

                TextField("https://example.com", text: $urlString)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: urlString) { _, _ in validationMessage = nil }
                    .onSubmit(submit)
                    .padding(.horizontal)

                if let validationMessage {
                    Text(validationMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }

                Button(actionTitle) { submit() }
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(trimmedURL.isEmpty ? Color.blue.opacity(0.4) : Color.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .disabled(trimmedURL.isEmpty)
                    .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 18)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.secondary)
                }
            }
        }
        .presentationDetents([.height(validationMessage == nil ? 300 : 340)])
    }

    private func submit() {
        guard !trimmedURL.isEmpty else { return }

        do {
            try onSave(name, trimmedURL)
            dismiss()
        } catch {
            validationMessage = error.localizedDescription
        }
    }
}

private struct EditURLSheet: View {
    let title: String
    let actionTitle: String
    let onSave: (String) throws -> Void

    @State private var urlString: String
    @State private var validationMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        actionTitle: String,
        initialURL: String,
        onSave: @escaping (String) throws -> Void
    ) {
        self.title = title
        self.actionTitle = actionTitle
        self.onSave = onSave
        _urlString = State(initialValue: initialURL)
    }

    private var trimmedURL: String {
        urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                TextField("https://example.com", text: $urlString)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: urlString) { _, _ in validationMessage = nil }
                    .onSubmit(submit)
                    .padding(.horizontal)

                if let validationMessage {
                    Text(validationMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }

                Button(actionTitle) { submit() }
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(trimmedURL.isEmpty ? Color.blue.opacity(0.4) : Color.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .disabled(trimmedURL.isEmpty)
                    .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 18)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.secondary)
                }
            }
        }
        .presentationDetents([.height(validationMessage == nil ? 240 : 280)])
    }

    private func submit() {
        guard !trimmedURL.isEmpty else { return }

        do {
            try onSave(trimmedURL)
            dismiss()
        } catch {
            validationMessage = error.localizedDescription
        }
    }
}

private struct EditWatchlistSheet: View {
    @State private var draftTickers: [String]
    let stockNamesBySymbol: [String: String]
    let onSave: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss

    init(
        tickers: [String],
        stockNamesBySymbol: [String: String],
        onSave: @escaping ([String]) -> Void
    ) {
        _draftTickers = State(initialValue: tickers)
        self.stockNamesBySymbol = stockNamesBySymbol
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(draftTickers, id: \.self) { symbol in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(symbol)
                                .font(.headline)
                                .foregroundStyle(Color(.label))

                            if let name = stockNamesBySymbol[symbol], name != symbol {
                                Text(name)
                                    .font(.subheadline)
                                    .foregroundStyle(Color(.secondaryLabel))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .onDelete { offsets in
                        draftTickers.remove(atOffsets: offsets)
                    }
                    .onMove { from, to in
                        draftTickers.move(fromOffsets: from, toOffset: to)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Watchlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        onSave(draftTickers)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct EditPositionsSheet: View {
    @State private var draftPositions: [String: String]
    let tickers: [String]
    let stockNamesBySymbol: [String: String]
    let onSave: ([String: Double]) -> Void

    @Environment(\.dismiss) private var dismiss

    init(
        tickers: [String],
        positionsBySymbol: [String: Double],
        stockNamesBySymbol: [String: String],
        onSave: @escaping ([String: Double]) -> Void
    ) {
        self.tickers = tickers
        self.stockNamesBySymbol = stockNamesBySymbol
        self.onSave = onSave

        let draft = Dictionary(uniqueKeysWithValues: tickers.map {
            ($0, Self.positionText(positionsBySymbol[$0]))
        })
        _draftPositions = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(tickers, id: \.self) { symbol in
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(symbol)
                                    .font(.headline)
                                    .foregroundStyle(Color(.label))

                                if let name = stockNamesBySymbol[symbol], name != symbol {
                                    Text(name)
                                        .font(.subheadline)
                                        .foregroundStyle(Color(.secondaryLabel))
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 12)

                            TextField("–", text: positionBinding(for: symbol))
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                                .font(.system(.body, design: .monospaced))
                                .frame(width: 110)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Edit Positions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        onSave(parsedPositions())
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!allInputsAreValid)
                }
            }
        }
    }

    private var allInputsAreValid: Bool {
        tickers.allSatisfy { symbol in
            let text = draftPositions[symbol, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || Self.parsePosition(text) != nil
        }
    }

    private func positionBinding(for symbol: String) -> Binding<String> {
        Binding(
            get: { draftPositions[symbol, default: ""] },
            set: { draftPositions[symbol] = $0 }
        )
    }

    private func parsedPositions() -> [String: Double] {
        tickers.reduce(into: [String: Double]()) { result, symbol in
            let text = draftPositions[symbol, default: ""]
            if let value = Self.parsePosition(text) {
                result[symbol] = value
            }
        }
    }

    private static func parsePosition(_ raw: String) -> Double? {
        let text = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !text.isEmpty else { return nil }
        return Double(text)
    }

    private static func positionText(_ value: Double?) -> String {
        guard let value else { return "" }
        if value.rounded() == value {
            return String(format: "%.0f", value)
        }
        return String(format: "%.4f", value)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}

private struct DataSourceFooter: View {
    let apiKey: String

    @State private var marketSummary: IOSMarketSummary?

    var body: some View {
        VStack(spacing: 5) {
            Text("Data: FMP. Macro: FMP Treasury, FRED indices. Last uses regular quote or newer extended-hours trade. USD via profile/FX. Sales/EPS Est NQ use FMP earnings estimates. P/E Est NFY = Last / next fiscal-year EPS estimate.")
                .font(.system(size: 10))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .lineLimit(3)

            Text("Making money from the market is a zero-sum game; sharing in business growth is a positive-sum game.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .lineLimit(3)

            Text(marketSummaryText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 0)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
        .task {
            await runMarketSummaryLoop()
        }
    }

    private var marketSummaryText: String {
        guard let marketSummary else {
            return "12M U.S. Treasury: --; S&P 500: --; Nasdaq-100: --"
        }

        return "12M U.S. Treasury: \(formatPercent(marketSummary.treasuryOneYearRate)); S&P 500: \(formatReturnPercent(marketSummary.sp500Return)); Nasdaq-100: \(formatReturnPercent(marketSummary.nasdaq100Return))"
    }

    private func runMarketSummaryLoop() async {
        await refreshMarketSummary()

        while !Task.isCancelled {
            let nextMidnight = nextLocalMidnight()

            do {
                let secondsUntilMidnight = max(1, Int64(ceil(nextMidnight.timeIntervalSinceNow)))
                try await Task.sleep(for: .seconds(secondsUntilMidnight))
            } catch {
                break
            }

            await refreshMarketSummary()
        }
    }

    @MainActor
    private func refreshMarketSummary() async {
        do {
            marketSummary = try await IOSMarketSummaryService(apiKey: apiKey).fetchSummary()
        } catch {
            // Keep the previous successful value. If none exists, the footer shows placeholders.
        }
    }

    private func formatPercent(_ value: Double) -> String {
        String(format: "%.2f%%", value)
    }

    private func formatReturnPercent(_ value: Double) -> String {
        String(format: "%.2f%%", value)
    }

    private func nextLocalMidnight() -> Date {
        let calendar = Calendar.current
        return calendar.nextDate(
            after: Date(),
            matching: DateComponents(hour: 0, minute: 0, second: 0),
            matchingPolicy: .nextTime
        ) ?? calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date())
    }
}

private struct IOSMarketSummary: Sendable, Equatable {
    let treasuryOneYearRate: Double
    let sp500Return: Double
    let nasdaq100Return: Double
}

private struct IOSMarketSummaryService: Sendable {
    let apiKey: String

    func fetchSummary() async throws -> IOSMarketSummary {
        async let treasury = fetchTreasuryOneYearRate()
        async let sp500 = fetchIndexTwelveMonthReturn(seriesID: "SP500")
        async let nasdaq100 = fetchIndexTwelveMonthReturn(seriesID: "NASDAQ100")

        return try await IOSMarketSummary(
            treasuryOneYearRate: treasury,
            sp500Return: sp500,
            nasdaq100Return: nasdaq100
        )
    }

    private func fetchTreasuryOneYearRate() async throws -> Double {
        var components = URLComponents(string: "https://financialmodelingprep.com/stable/treasury-rates")!
        components.queryItems = [URLQueryItem(name: "apikey", value: apiKey)]

        let (data, _) = try await URLSession.shared.data(from: components.url!)
        let rates = try JSONDecoder().decode([IOSTreasuryRate].self, from: data)

        guard let yearOne = rates.first?.year1 else {
            throw NSError(
                domain: "IOSMarketSummaryService",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing 1Y Treasury rate"]
            )
        }

        return yearOne
    }

    private func fetchIndexTwelveMonthReturn(seriesID: String) async throws -> Double {
        var components = URLComponents(string: "https://fred.stlouisfed.org/graph/fredgraph.csv")!
        components.queryItems = [
            URLQueryItem(name: "id", value: seriesID),
            URLQueryItem(name: "cosd", value: startDateStringForIndexSeries())
        ]

        let (data, _) = try await URLSession.shared.data(from: components.url!)
        guard let csv = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "IOSMarketSummaryService",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Invalid FRED response"]
            )
        }

        let observations = parseFredCSV(csv)
        guard let latest = observations.last,
              let targetDate = Calendar(identifier: .gregorian).date(byAdding: .year, value: -1, to: latest.date),
              let base = observations.last(where: { $0.date <= targetDate }),
              base.close > 0
        else {
            throw NSError(
                domain: "IOSMarketSummaryService",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Missing FRED observations"]
            )
        }

        return (latest.close / base.close - 1) * 100
    }

    private func startDateStringForIndexSeries() -> String {
        let calendar = Calendar(identifier: .gregorian)
        let startDate = calendar.date(byAdding: .day, value: -430, to: Date()) ?? Date()
        return Self.dateFormatter().string(from: startDate)
    }

    private func parseFredCSV(_ csv: String) -> [IOSFredObservation] {
        let formatter = Self.dateFormatter()

        return csv.split(whereSeparator: \.isNewline)
            .dropFirst()
            .compactMap { line -> IOSFredObservation? in
                let columns = line.split(separator: ",", omittingEmptySubsequences: false)
                guard columns.count >= 2 else { return nil }

                let dateString = String(columns[0])
                let valueString = String(columns[1])
                guard valueString != ".",
                      let date = formatter.date(from: dateString),
                      let close = Double(valueString)
                else { return nil }

                return IOSFredObservation(date: date, close: close)
            }
            .sorted { $0.date < $1.date }
    }

    private static func dateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
}

private struct IOSTreasuryRate: Decodable {
    let year1: Double?
}

private struct IOSFredObservation {
    let date: Date
    let close: Double
}

// MARK: - Watchlist Table

private let instrumentColumnId = "instrument"

private enum SortDirection: Equatable {
    case ascending
    case descending

    var systemImage: String {
        self == .ascending ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill"
    }
}

private struct SortState: Equatable {
    let columnId: String
    let direction: SortDirection
}

private enum StockSortValue {
    case text(String)
    case number(Double)
}

private struct SortIndicator: View {
    let direction: SortDirection?

    var body: some View {
        if let direction {
            Image(systemName: direction.systemImage)
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(Color(.secondaryLabel))
        }
    }
}

private func sortedStocks(
    _ stocks: [StockData],
    by sortState: SortState?,
    approxEPS10YBySymbol: [String: Double] = [:]
) -> [StockData] {
    guard let sortState else { return stocks }

    return stocks.enumerated().sorted { lhs, rhs in
        let lhsValue = sortValue(
            for: lhs.element,
            columnId: sortState.columnId,
            approxEPS10YBySymbol: approxEPS10YBySymbol
        )
        let rhsValue = sortValue(
            for: rhs.element,
            columnId: sortState.columnId,
            approxEPS10YBySymbol: approxEPS10YBySymbol
        )

        switch (lhsValue, rhsValue) {
        case (nil, nil):
            return lhs.offset < rhs.offset
        case (nil, _):
            return false
        case (_, nil):
            return true
        case let (.some(lhsValue), .some(rhsValue)):
            let comparison = compareSortValues(lhsValue, rhsValue)
            if comparison == .orderedSame {
                return lhs.offset < rhs.offset
            }
            return sortState.direction == .ascending
                ? comparison == .orderedAscending
                : comparison == .orderedDescending
        }
    }
    .map(\.element)
}

private func sortValue(
    for stock: StockData,
    columnId: String,
    approxEPS10YBySymbol: [String: Double] = [:]
) -> StockSortValue? {
    if columnId == instrumentColumnId {
        return .text(stock.symbol)
    }

    guard !stock.hasError else { return nil }

    switch columnId {
    case "position":
        return stock.position.map(StockSortValue.number)
    case "netDebt":
        return stock.netDebt.map(StockSortValue.number)
    case "fcfLTM":
        return stock.fcfLTM.map(StockSortValue.number)
    case "netDebtToFCFLTM":
        return stock.netDebtToFCFLTM.map(StockSortValue.number)
    case "fcfFQ":
        return stock.fcfFQ.map(StockSortValue.number)
    case "fcfShrFQ":
        return stock.fcfPerShareFQ.map(StockSortValue.number)
    case "epsFQ":
        return stock.epsFQ.map(StockSortValue.number)
    case "peEstNextYear":
        return stock.peEstimatedNextFiscalYear.map(StockSortValue.number)
    case "epsLFY":
        return stock.epsLastFiscalYear.map(StockSortValue.number)
    case "peLFY":
        return stock.peLastFiscalYear.map(StockSortValue.number)
    case "nextEarningsDate":
        return stock.nextEarningsDate.map { .number($0.timeIntervalSince1970) }
    case "nextRevenueEst":
        return stock.nextRevenueEstimate.map(StockSortValue.number)
    case "nextEPSEst":
        return stock.nextEPSEstimate.map(StockSortValue.number)
    case ApproxEPS10Y.columnID:
        return approxEPS10YBySymbol[stock.symbol].map(StockSortValue.number)
    case "accruedSalesEst":
        return stock.accruedRevenueEstimate.map(StockSortValue.number)
    case "accruedSalesShr":
        return stock.accruedRevenueEstimatePerShare.map(StockSortValue.number)
    case "salesFQ0":
        return stock.salesFQ0.map(StockSortValue.number)
    case "salesFQ1":
        return stock.salesFQ1.map(StockSortValue.number)
    case "salesFQ2":
        return stock.salesFQ2.map(StockSortValue.number)
    case "salesFQ3":
        return stock.salesFQ3.map(StockSortValue.number)
    case "price":
        return .number(stock.price)
    case "fcfShrLTM":
        return stock.fcfPerShareLTM.map(StockSortValue.number)
    case "pfcf":
        return stock.pfcfLTM.map(StockSortValue.number)
    case "epsLTM":
        return stock.epsLTM.map(StockSortValue.number)
    case "peLTM":
        return stock.peLTM.map(StockSortValue.number)
    case "mktCap":
        return stock.marketCap.map(StockSortValue.number)
    default:
        return nil
    }
}

private func compareSortValues(_ lhs: StockSortValue, _ rhs: StockSortValue) -> ComparisonResult {
    switch (lhs, rhs) {
    case let (.number(lhs), .number(rhs)):
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    case let (.text(lhs), .text(rhs)):
        return lhs.localizedStandardCompare(rhs)
    case let (.number(lhs), .text(rhs)):
        return "\(lhs)".localizedStandardCompare(rhs)
    case let (.text(lhs), .number(rhs)):
        return lhs.localizedStandardCompare("\(rhs)")
    }
}

private struct WatchlistTableMetrics {
    let tickerColumnWidth: CGFloat = 71
    let rowHeight: CGFloat = 30
    let tickerLeadingPadding: CGFloat = 13
    let dataTrailingPadding: CGFloat = 16
    let headerFontSize: CGFloat = 12
    let tickerFontSize: CGFloat = 17
    let dataFontSize: CGFloat = 15

    var tickerTotalWidth: CGFloat {
        tickerColumnWidth + tickerLeadingPadding
    }

    var headerHeight: CGFloat {
        rowHeight * 0.65
    }
}

private struct WatchlistTableView: View {
    let stocks: [StockData]
    let visibleColumns: [(def: ColDef, config: ColumnConfig)]
    let sortState: SortState?
    let hideMrMarketPrice: Bool
    let approxEPS10YBySymbol: [String: Double]
    let onSortColumn: (String) -> Void
    let onEditApproxEPS10Y: (String) -> Void
    let onRemoveTicker: (String) -> Void

    private let metrics = WatchlistTableMetrics()
    @State private var horizontalOffset: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let dataViewportWidth = max(0, proxy.size.width - metrics.tickerTotalWidth)
            let dataContentWidth = totalDataContentWidth(for: visibleColumns, metrics: metrics)

            VStack(spacing: 0) {
                WatchlistHeaderRowView(
                    visibleColumns: visibleColumns,
                    metrics: metrics,
                    sortState: sortState,
                    horizontalOffset: $horizontalOffset,
                    dataViewportWidth: dataViewportWidth,
                    dataContentWidth: dataContentWidth,
                    onSortColumn: onSortColumn
                )

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(stocks) { stock in
                            WatchlistStockRowView(
                                stock: stock,
                            visibleColumns: visibleColumns,
                            metrics: metrics,
                            hideMrMarketPrice: hideMrMarketPrice,
                            approxEPS10YBySymbol: approxEPS10YBySymbol,
                            horizontalOffset: $horizontalOffset,
                            dataViewportWidth: dataViewportWidth,
                            dataContentWidth: dataContentWidth,
                            onEditApproxEPS10Y: onEditApproxEPS10Y,
                            onRemoveTicker: onRemoveTicker
                        )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct WatchlistHeaderRowView: View {
    let visibleColumns: [(def: ColDef, config: ColumnConfig)]
    let metrics: WatchlistTableMetrics
    let sortState: SortState?
    @Binding var horizontalOffset: CGFloat
    let dataViewportWidth: CGFloat
    let dataContentWidth: CGFloat
    let onSortColumn: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { onSortColumn(instrumentColumnId) } label: {
                HStack(spacing: 3) {
                    Text("Instrument")
                        .lineLimit(1)
                    SortIndicator(direction: sortDirection(for: instrumentColumnId))
                }
                .font(.system(size: metrics.headerFontSize, weight: .regular))
                .foregroundStyle(headerColor(for: instrumentColumnId))
                .frame(
                    width: metrics.tickerColumnWidth,
                    height: metrics.headerHeight,
                    alignment: .bottomLeading
                )
                .padding(.leading, metrics.tickerLeadingPadding)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: metrics.tickerTotalWidth, height: metrics.headerHeight, alignment: .leading)

            WatchlistDataViewport(
                horizontalOffset: $horizontalOffset,
                viewportWidth: dataViewportWidth,
                contentWidth: dataContentWidth,
                horizontalPanMode: .swiftUIDrag
            ) {
                WatchlistHeaderDataContent(
                    visibleColumns: visibleColumns,
                    metrics: metrics,
                    sortState: sortState,
                    onSortColumn: onSortColumn
                )
            }
        }
        .frame(height: metrics.headerHeight)
        .overlay(alignment: .bottom) { TableSeparator() }
    }

    private func sortDirection(for columnId: String) -> SortDirection? {
        sortState?.columnId == columnId ? sortState?.direction : nil
    }

    private func headerColor(for columnId: String) -> Color {
        sortState?.columnId == columnId ? Color(.label) : Color(.tertiaryLabel)
    }
}

private struct WatchlistStockRowView: View {
    let stock: StockData
    let visibleColumns: [(def: ColDef, config: ColumnConfig)]
    let metrics: WatchlistTableMetrics
    let hideMrMarketPrice: Bool
    let approxEPS10YBySymbol: [String: Double]
    @Binding var horizontalOffset: CGFloat
    let dataViewportWidth: CGFloat
    let dataContentWidth: CGFloat
    let onEditApproxEPS10Y: (String) -> Void
    let onRemoveTicker: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(stock.symbol)
                .font(.system(size: metrics.tickerFontSize, weight: .bold))
                .foregroundStyle(Color(.label))
                .frame(width: metrics.tickerColumnWidth, height: metrics.rowHeight, alignment: .leading)
                .padding(.leading, metrics.tickerLeadingPadding)
                .frame(width: metrics.tickerTotalWidth, height: metrics.rowHeight, alignment: .leading)

            WatchlistDataViewport(
                horizontalOffset: $horizontalOffset,
                viewportWidth: dataViewportWidth,
                contentWidth: dataContentWidth,
                onTapContentX: handleDataTap
            ) {
                WatchlistStockDataContent(
                    stock: stock,
                    visibleColumns: visibleColumns,
                    metrics: metrics,
                    hideMrMarketPrice: hideMrMarketPrice,
                    approxEPS10YBySymbol: approxEPS10YBySymbol,
                    onEditApproxEPS10Y: onEditApproxEPS10Y
                )
            }
            .opacity(stock.hasError ? 0.35 : 1)
        }
        .frame(height: metrics.rowHeight)
        .overlay(alignment: .bottom) { TableSeparator() }
        .contentShape(Rectangle())
        .watchlistContextMenu(
            stock: stock,
            visibleColumns: visibleColumns,
            metrics: metrics,
            hideMrMarketPrice: hideMrMarketPrice,
            approxEPS10YBySymbol: approxEPS10YBySymbol,
            horizontalOffset: horizontalOffset,
            previewWidth: min(UIScreen.main.bounds.width - 32, metrics.tickerTotalWidth + dataViewportWidth),
            onRemoveTicker: onRemoveTicker
        )
    }

    private func handleDataTap(_ contentX: CGFloat) {
        guard columnID(at: contentX) == ApproxEPS10Y.columnID else { return }
        onEditApproxEPS10Y(stock.symbol)
    }

    private func columnID(at contentX: CGFloat) -> String? {
        var cursor: CGFloat = 0

        for column in visibleColumns {
            let end = cursor + column.def.width
            if contentX >= cursor && contentX <= end {
                return column.def.id
            }
            cursor = end
        }

        return nil
    }
}

private enum WatchlistHorizontalPanMode {
    case uiKitBridge
    case swiftUIDrag
    case disabled
}

private struct WatchlistDataViewport<Content: View>: View {
    @Binding var horizontalOffset: CGFloat
    let viewportWidth: CGFloat
    let contentWidth: CGFloat
    var horizontalPanMode: WatchlistHorizontalPanMode = .uiKitBridge
    var onTapContentX: ((CGFloat) -> Void)?
    @ViewBuilder let content: () -> Content

    @State private var dragStartOffset: CGFloat?

    private var maxOffset: CGFloat {
        max(0, contentWidth - viewportWidth)
    }

    var body: some View {
        content()
            .frame(width: contentWidth, alignment: .leading)
            .offset(x: -min(horizontalOffset, maxOffset))
            .frame(width: viewportWidth, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .overlay {
                if horizontalPanMode == .uiKitBridge {
                    HorizontalPanGestureBridge(
                        horizontalOffset: $horizontalOffset,
                        maxOffset: maxOffset,
                        onTapContentX: onTapContentX
                    )
                }
            }
            .simultaneousGesture(horizontalPanMode == .swiftUIDrag ? swiftUIDragGesture : nil)
            .onAppear(perform: clampHorizontalOffset)
            .onChange(of: maxOffset) { _, _ in clampHorizontalOffset() }
    }

    private var swiftUIDragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard maxOffset > 0, abs(value.translation.width) > abs(value.translation.height) else {
                    return
                }

                if dragStartOffset == nil {
                    dragStartOffset = horizontalOffset
                }

                let proposedOffset = (dragStartOffset ?? horizontalOffset) - value.translation.width
                horizontalOffset = clamp(proposedOffset, lower: 0, upper: maxOffset)
            }
            .onEnded { _ in
                dragStartOffset = nil
                clampHorizontalOffset()
            }
    }

    private func clampHorizontalOffset() {
        horizontalOffset = clamp(horizontalOffset, lower: 0, upper: maxOffset)
    }
}

private struct HorizontalPanGestureBridge: UIViewRepresentable {
    @Binding var horizontalOffset: CGFloat
    let maxOffset: CGFloat
    let onTapContentX: ((CGFloat) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            horizontalOffset: $horizontalOffset,
            maxOffset: maxOffset,
            onTapContentX: onTapContentX
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let panGesture = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        panGesture.delegate = context.coordinator
        panGesture.maximumNumberOfTouches = 1
        panGesture.cancelsTouchesInView = false
        panGesture.delaysTouchesBegan = false
        panGesture.delaysTouchesEnded = false
        view.addGestureRecognizer(panGesture)

        let tapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tapGesture.delegate = context.coordinator
        tapGesture.cancelsTouchesInView = false
        view.addGestureRecognizer(tapGesture)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.horizontalOffset = $horizontalOffset
        context.coordinator.maxOffset = maxOffset
        context.coordinator.onTapContentX = onTapContentX
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var horizontalOffset: Binding<CGFloat>
        var maxOffset: CGFloat
        var onTapContentX: ((CGFloat) -> Void)?

        private var dragStartOffset: CGFloat = 0

        init(
            horizontalOffset: Binding<CGFloat>,
            maxOffset: CGFloat,
            onTapContentX: ((CGFloat) -> Void)?
        ) {
            self.horizontalOffset = horizontalOffset
            self.maxOffset = maxOffset
            self.onTapContentX = onTapContentX
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                dragStartOffset = horizontalOffset.wrappedValue
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                let proposedOffset = dragStartOffset - translation.x
                horizontalOffset.wrappedValue = clamp(proposedOffset, lower: 0, upper: maxOffset)
            case .ended, .cancelled, .failed:
                horizontalOffset.wrappedValue = clamp(horizontalOffset.wrappedValue, lower: 0, upper: maxOffset)
            default:
                break
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  let onTapContentX,
                  let view = gesture.view
            else { return }

            let location = gesture.location(in: view)
            onTapContentX(location.x + horizontalOffset.wrappedValue)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UITapGestureRecognizer {
                return onTapContentX != nil
            }

            guard maxOffset > 0, let panGesture = gestureRecognizer as? UIPanGestureRecognizer else {
                return false
            }

            let velocity = panGesture.velocity(in: panGesture.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

private struct WatchlistHeaderDataContent: View {
    let visibleColumns: [(def: ColDef, config: ColumnConfig)]
    let metrics: WatchlistTableMetrics
    let sortState: SortState?
    let onSortColumn: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(visibleColumns, id: \.def.id) { column in
                Button { onSortColumn(column.def.id) } label: {
                    HStack(spacing: 3) {
                        Text(column.def.label)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                        SortIndicator(direction: sortDirection(for: column.def.id))
                    }
                    .font(.system(size: metrics.headerFontSize, weight: .regular))
                    .foregroundStyle(headerColor(for: column.def.id))
                    .frame(
                        width: column.def.width,
                        height: metrics.headerHeight,
                        alignment: .bottomTrailing
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.trailing, metrics.dataTrailingPadding)
    }

    private func sortDirection(for columnId: String) -> SortDirection? {
        sortState?.columnId == columnId ? sortState?.direction : nil
    }

    private func headerColor(for columnId: String) -> Color {
        sortState?.columnId == columnId ? Color(.label) : Color(.tertiaryLabel)
    }
}

private struct WatchlistStockDataContent: View {
    let stock: StockData
    let visibleColumns: [(def: ColDef, config: ColumnConfig)]
    let metrics: WatchlistTableMetrics
    let hideMrMarketPrice: Bool
    let approxEPS10YBySymbol: [String: Double]
    let onEditApproxEPS10Y: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(visibleColumns, id: \.def.id) { column in
                dataCell(for: stock, column: column.def)
            }
        }
        .padding(.trailing, metrics.dataTrailingPadding)
    }

    @ViewBuilder
    private func dataCell(for stock: StockData, column: ColDef) -> some View {
        let value = watchlistCellValue(
            stock,
            column.id,
            hideMrMarketPrice: hideMrMarketPrice,
            approxEPS10YBySymbol: approxEPS10YBySymbol
        )
        let text = Text(value.text)
            .font(.system(size: metrics.dataFontSize).monospacedDigit())
            .foregroundStyle(value.negative ? Color.red : Color(.label))

        if column.id == ApproxEPS10Y.columnID {
            Button {
                onEditApproxEPS10Y(stock.symbol)
            } label: {
                text
                    .frame(width: column.width, height: metrics.rowHeight, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: column.width, height: metrics.rowHeight, alignment: .trailing)
            .contentShape(Rectangle())
        } else {
            text
                .frame(width: column.width, height: metrics.rowHeight, alignment: .trailing)
        }
    }
}

private func totalDataContentWidth(
    for visibleColumns: [(def: ColDef, config: ColumnConfig)],
    metrics: WatchlistTableMetrics
) -> CGFloat {
    visibleColumns.reduce(metrics.dataTrailingPadding) { partialResult, column in
        partialResult + column.def.width
    }
}

private func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
    min(max(value, lower), upper)
}

private struct WatchlistSelectedRowPreview: View {
    let stock: StockData
    let visibleColumns: [(def: ColDef, config: ColumnConfig)]
    let metrics: WatchlistTableMetrics
    let hideMrMarketPrice: Bool
    let approxEPS10YBySymbol: [String: Double]
    let horizontalOffset: CGFloat
    let width: CGFloat

    private var dataViewportWidth: CGFloat {
        max(0, width - metrics.tickerTotalWidth)
    }

    private var dataContentWidth: CGFloat {
        totalDataContentWidth(for: visibleColumns, metrics: metrics)
    }

    private var clampedHorizontalOffset: CGFloat {
        clamp(horizontalOffset, lower: 0, upper: max(0, dataContentWidth - dataViewportWidth))
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(stock.symbol)
                .font(.system(size: metrics.tickerFontSize, weight: .bold))
                .foregroundStyle(Color(.label))
                .frame(width: metrics.tickerColumnWidth, height: metrics.rowHeight, alignment: .leading)
                .padding(.leading, metrics.tickerLeadingPadding)
                .frame(width: metrics.tickerTotalWidth, height: metrics.rowHeight, alignment: .leading)

            WatchlistStockDataContent(
                stock: stock,
                visibleColumns: visibleColumns,
                metrics: metrics,
                hideMrMarketPrice: hideMrMarketPrice,
                approxEPS10YBySymbol: approxEPS10YBySymbol,
                onEditApproxEPS10Y: { _ in }
            )
            .frame(width: dataContentWidth, alignment: .leading)
            .offset(x: -clampedHorizontalOffset)
            .frame(width: dataViewportWidth, alignment: .leading)
            .clipped()
        }
        .frame(width: width, height: metrics.rowHeight + 20, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.7), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 8, y: 4)
    }
}

private extension View {
    func watchlistContextMenu(
        stock: StockData,
        visibleColumns: [(def: ColDef, config: ColumnConfig)],
        metrics: WatchlistTableMetrics,
        hideMrMarketPrice: Bool,
        approxEPS10YBySymbol: [String: Double],
        horizontalOffset: CGFloat,
        previewWidth: CGFloat,
        onRemoveTicker: @escaping (String) -> Void
    ) -> some View {
        contextMenu {
            Button(role: .destructive) {
                onRemoveTicker(stock.symbol)
            } label: {
                Label("Remove", systemImage: "trash")
            }
        } preview: {
            WatchlistSelectedRowPreview(
                stock: stock,
                visibleColumns: visibleColumns,
                metrics: metrics,
                hideMrMarketPrice: hideMrMarketPrice,
                approxEPS10YBySymbol: approxEPS10YBySymbol,
                horizontalOffset: horizontalOffset,
                width: previewWidth
            )
        }
    }
}

private func watchlistCellValue(
    _ stock: StockData,
    _ columnId: String,
    hideMrMarketPrice: Bool,
    approxEPS10YBySymbol: [String: Double] = [:]
) -> (text: String, negative: Bool) {
    switch columnId {
    case "position":
        return (Format.position(stock.position), (stock.position ?? 0) < 0)
    case "netDebt":
        return (Format.largeNumber(stock.netDebt), (stock.netDebt ?? 0) > 0)
    case "fcfLTM":
        return (Format.largeNumber(stock.fcfLTM), (stock.fcfLTM ?? 0) < 0)
    case "netDebtToFCFLTM":
        return (Format.signedMultiple(stock.netDebtToFCFLTM), (stock.netDebtToFCFLTM ?? 0) > 0)
    case "fcfFQ":
        return (Format.largeNumber(stock.fcfFQ), (stock.fcfFQ ?? 0) < 0)
    case "fcfShrFQ":
        return (Format.perShare(stock.fcfPerShareFQ), (stock.fcfPerShareFQ ?? 0) < 0)
    case "epsFQ":
        return (Format.perShare(stock.epsFQ), (stock.epsFQ ?? 0) < 0)
    case "peEstNextYear":
        return (Format.multiple(stock.peEstimatedNextFiscalYear), false)
    case "epsLFY":
        return (Format.perShare(stock.epsLastFiscalYear), (stock.epsLastFiscalYear ?? 0) < 0)
    case "peLFY":
        return (Format.multiple(stock.peLastFiscalYear), false)
    case "nextEarningsDate":
        return (Format.shortDate(stock.nextEarningsDate), false)
    case "nextRevenueEst":
        return (Format.largeNumber(stock.nextRevenueEstimate), false)
    case "nextEPSEst":
        return (Format.perShare(stock.nextEPSEstimate), (stock.nextEPSEstimate ?? 0) < 0)
    case ApproxEPS10Y.columnID:
        let value = approxEPS10YBySymbol[stock.symbol]
        return (ApproxEPS10Y.tableText(for: value), (value ?? 0) < 0)
    case "accruedSalesEst":
        return (Format.largeNumber(stock.accruedRevenueEstimate), false)
    case "accruedSalesShr":
        return (Format.perShare(stock.accruedRevenueEstimatePerShare), false)
    case "salesFQ0":
        return (Format.largeNumber(stock.salesFQ0), false)
    case "salesFQ1":
        return (Format.largeNumber(stock.salesFQ1), false)
    case "salesFQ2":
        return (Format.largeNumber(stock.salesFQ2), false)
    case "salesFQ3":
        return (Format.largeNumber(stock.salesFQ3), false)
    case "price":
        if hideMrMarketPrice {
            return ("-", false)
        }
        return (Format.price(stock.price), false)
    case "fcfShrLTM":
        return (Format.perShare(stock.fcfPerShareLTM), (stock.fcfPerShareLTM ?? 0) < 0)
    case "pfcf":
        return (Format.multiple(stock.pfcfLTM), false)
    case "epsLTM":
        return (Format.perShare(stock.epsLTM), (stock.epsLTM ?? 0) < 0)
    case "peLTM":
        return (Format.multiple(stock.peLTM), false)
    case "mktCap":
        return (Format.largeNumber(stock.marketCap), false)
    default:
        return ("–", false)
    }
}

private struct TableSeparator: View {
    var body: some View {
        Divider().overlay(Color(.separator).opacity(0.5))
    }
}

#Preview {
    WatchlistView(apiKey: "preview")
}
