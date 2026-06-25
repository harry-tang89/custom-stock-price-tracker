import SwiftUI
import UniformTypeIdentifiers
import Dispatch

private let macColumnConfigsKey = "mac_col_configs_v1"
private let macAllColDefs: [ColDef] = {
    var definitions = allColDefs
    let myIntrinsicValue = ColDef(id: MyIntrinsicValue.columnID, label: "Norm. Intrinsic Value", width: 126)

    if let approxIndex = definitions.firstIndex(where: { $0.id == ApproxEPS10Y.columnID }) {
        definitions.insert(myIntrinsicValue, at: definitions.index(after: approxIndex))
    } else {
        definitions.append(myIntrinsicValue)
    }

    return definitions
}()

private func loadMacColumnConfigs() -> [ColumnConfig] {
    let saved = UserDefaults.standard.data(forKey: macColumnConfigsKey)
        .flatMap { try? JSONDecoder().decode([ColumnConfig].self, from: $0) }
        ?? loadColumnConfigs()

    let validIds = Set(macAllColDefs.map(\.id))
    var result = saved.filter { validIds.contains($0.id) }

    for def in macAllColDefs where !result.contains(where: { $0.id == def.id }) {
        let allIndex = macAllColDefs.firstIndex { $0.id == def.id } ?? macAllColDefs.endIndex
        let previousIds = macAllColDefs[..<allIndex].map(\.id).reversed()

        if let previousId = previousIds.first(where: { id in result.contains { $0.id == id } }),
           let previousIndex = result.firstIndex(where: { $0.id == previousId }) {
            result.insert(ColumnConfig(id: def.id, isVisible: true), at: result.index(after: previousIndex))
        } else {
            result.append(ColumnConfig(id: def.id, isVisible: true))
        }
    }

    if result != saved {
        saveMacColumnConfigs(result)
    }

    return result
}

private func saveMacColumnConfigs(_ configs: [ColumnConfig]) {
    if let data = try? JSONEncoder().encode(configs) {
        UserDefaults.standard.set(data, forKey: macColumnConfigsKey)
    }
}

private func loadMacApproxEPS10YBySymbol() -> [String: Double] {
    ApproxEPS10Y.loadBySymbol(storageKey: ApproxEPS10Y.macStorageKey)
}

private func saveMacApproxEPS10YBySymbol(_ estimates: [String: Double]) {
    ApproxEPS10Y.saveBySymbol(estimates, storageKey: ApproxEPS10Y.macStorageKey)
}

private func loadMacMyIntrinsicValueBySymbol() -> [String: Double] {
    MyIntrinsicValue.loadBySymbol(storageKey: MyIntrinsicValue.macStorageKey)
}

private func saveMacMyIntrinsicValueBySymbol(_ values: [String: Double]) {
    MyIntrinsicValue.saveBySymbol(values, storageKey: MyIntrinsicValue.macStorageKey)
}

private struct MacApproxEPS10YEdit: Identifiable {
    let symbol: String
    var id: String { symbol }
}

private struct MacMyIntrinsicValueEdit: Identifiable {
    let symbol: String
    var id: String { symbol }
}

private enum MacPriceRefreshInterval: String, CaseIterable, Identifiable {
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

struct MacWatchlistView: View {
    let apiKey: String

    @State private var vm: WatchlistViewModel
    @State private var columnConfigs: [ColumnConfig] = loadMacColumnConfigs()
    @State private var approxEPS10YBySymbol: [String: Double] = loadMacApproxEPS10YBySymbol()
    @State private var myIntrinsicValueBySymbol: [String: Double] = loadMacMyIntrinsicValueBySymbol()
    @State private var showAdd = false
    @State private var showColumns = false
    @State private var showPositions = false
    @State private var showEditWatchlist = false
    @State private var showCreateWatchlist = false
    @State private var showCreateURLShortcut = false
    @State private var renamingWatchlist: UserWatchlist?
    @State private var renamingURLShortcut: UserURLShortcut?
    @State private var editingURLShortcut: UserURLShortcut?
    @State private var editingApproxEPS10Y: MacApproxEPS10YEdit?
    @State private var editingMyIntrinsicValue: MacMyIntrinsicValueEdit?
    @State private var sortState: MacSortState?
    @AppStorage("macPriceRefreshInterval") private var priceRefreshIntervalRawValue = MacPriceRefreshInterval.oneMinute.rawValue
    @AppStorage("macHideMrMarketPrice") private var hideMrMarketPrice = false
    @AppStorage("macMigratedHiddenPriceColumn") private var migratedHiddenPriceColumn = false
    @Environment(\.openURL) private var openURL

    private var visibleColumns: [ColDef] {
        columnConfigs
            .filter(\.isVisible)
            .compactMap { config in macAllColDefs.first { $0.id == config.id } }
    }

    private var activeSortState: MacSortState? {
        guard let sortState else { return nil }
        if hideMrMarketPrice && sortState.columnId == "price" { return nil }
        if sortState.columnId == macInstrumentColumnId { return sortState }
        return visibleColumns.contains { $0.id == sortState.columnId } ? sortState : nil
    }

    private var displayStocks: [StockData] {
        macSortedStocks(
            vm.stocks,
            by: activeSortState,
            approxEPS10YBySymbol: approxEPS10YBySymbol,
            myIntrinsicValueBySymbol: myIntrinsicValueBySymbol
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
        VStack(spacing: 0) {
            MacWatchlistSwitcher(
                watchlists: vm.watchlists,
                urlShortcuts: vm.urlShortcuts,
                navigationItems: vm.navigationItems,
                activeID: vm.activeWatchlistID,
                onCreateWatchlist: { showCreateWatchlist = true },
                onCreateURL: { showCreateURLShortcut = true },
                onSelect: { id in Task { await vm.selectWatchlist(id) } },
                onRename: { watchlist in renamingWatchlist = watchlist },
                onReorder: { source, target in vm.reorderNavigationItems(moving: source, to: target) },
                onDelete: { id in Task { await vm.deleteWatchlist(id) } },
                onOpenURL: openURLShortcut,
                onRenameURL: { shortcut in renamingURLShortcut = shortcut },
                onEditURL: { shortcut in editingURLShortcut = shortcut },
                onDeleteURL: vm.deleteURLShortcut
            )

            Divider()

            MacWatchlistTable(
                stocks: displayStocks,
                visibleColumns: visibleColumns,
                sortState: activeSortState,
                hideMrMarketPrice: hideMrMarketPrice,
                approxEPS10YBySymbol: approxEPS10YBySymbol,
                myIntrinsicValueBySymbol: myIntrinsicValueBySymbol,
                onSortColumn: toggleSort,
                onEditApproxEPS10Y: editApproxEPS10Y,
                onEditMyIntrinsicValue: editMyIntrinsicValue,
                onRemoveTicker: vm.removeTicker
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            MacDataSourceFooter(apiKey: apiKey)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            if vm.isLoading {
                ProgressView("Loading...")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .navigationTitle("Watchlists")
        .toolbar { toolbarContent }
        .onAppear(perform: migrateHiddenPriceColumnIfNeeded)
        .task { await vm.refresh() }
        .task(id: priceRefreshIntervalRawValue) {
            await runPriceRefreshLoop()
        }
        .sheet(isPresented: $showAdd) { addTickerSheet }
        .sheet(isPresented: $showCreateWatchlist) {
            MacWatchlistNameSheet(
                title: "New Watchlist",
                actionTitle: "Create",
                initialName: ""
            ) { name in
                vm.createWatchlist(named: name)
            }
        }
        .sheet(isPresented: $showCreateURLShortcut) {
            MacURLShortcutSheet(
                title: "New URL",
                actionTitle: "Create"
            ) { name, urlString in
                try vm.createURLShortcut(named: name, url: urlString)
            }
        }
        .sheet(item: $renamingWatchlist) { watchlist in
            MacWatchlistNameSheet(
                title: "Rename Watchlist",
                actionTitle: "Rename",
                initialName: watchlist.name
            ) { name in
                vm.renameWatchlist(watchlist.id, to: name)
            }
        }
        .sheet(item: $renamingURLShortcut) { shortcut in
            MacWatchlistNameSheet(
                title: "Rename URL",
                actionTitle: "Rename",
                initialName: shortcut.name
            ) { name in
                vm.renameURLShortcut(shortcut.id, to: name)
            }
        }
        .sheet(item: $editingURLShortcut) { shortcut in
            MacEditURLSheet(
                title: "Edit URL",
                actionTitle: "Save",
                initialURL: shortcut.urlString
            ) { urlString in
                try vm.updateURLShortcutURL(shortcut.id, url: urlString)
            }
        }
        .sheet(isPresented: $showColumns) {
            MacManageColumnsSheet(
                configs: $columnConfigs,
                availableColumns: macAllColDefs,
                onSave: saveMacColumnConfigs
            )
        }
        .sheet(isPresented: $showPositions) { editPositionsSheet }
        .sheet(isPresented: $showEditWatchlist) { editWatchlistSheet }
        .sheet(item: $editingApproxEPS10Y) { edit in
            MacApproxEPS10YSheet(
                symbol: edit.symbol,
                companyName: stockNamesBySymbol[edit.symbol],
                currentValue: approxEPS10YBySymbol[edit.symbol]
            ) { value in
                updateApproxEPS10Y(for: edit.symbol, value: value)
            }
        }
        .sheet(item: $editingMyIntrinsicValue) { edit in
            MacMyIntrinsicValueSheet(
                symbol: edit.symbol,
                companyName: stockNamesBySymbol[edit.symbol],
                currentValue: myIntrinsicValueBySymbol[edit.symbol]
            ) { value in
                updateMyIntrinsicValue(for: edit.symbol, value: value)
            }
        }
        .alert("Error", isPresented: errorAlertBinding) {
            Button("OK") { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Button { showAdd = true } label: {
                Label("Add", systemImage: "plus")
            }

            Button { Task { await vm.refresh() } } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }

            Button { showColumns = true } label: {
                Label("Columns", systemImage: "tablecells")
            }

            Button { showPositions = true } label: {
                Label("Positions", systemImage: "number")
            }

            Button { showEditWatchlist = true } label: {
                Label("Edit Watchlist", systemImage: "pencil")
            }

            Menu {
                Button {
                    hideMrMarketPrice.toggle()
                    ensurePriceColumnVisible()
                    if hideMrMarketPrice && sortState?.columnId == "price" {
                        sortState = nil
                    }
                } label: {
                    Label(hideMrMarketPrice ? "Show Mr. Market Offer" : "Hide Mr. Market Offer", systemImage: hideMrMarketPrice ? "eye" : "eye.slash")
                }

                Divider()

                ForEach(MacPriceRefreshInterval.allCases) { interval in
                    Button {
                        priceRefreshIntervalRawValue = interval.rawValue
                    } label: {
                        if interval == selectedPriceRefreshInterval {
                            Label(interval.title, systemImage: "checkmark")
                        } else {
                            Text(interval.title)
                        }
                    }
                }
            } label: {
                Label("Price Refresh", systemImage: "timer")
            }
            .help("Price refresh: \(selectedPriceRefreshInterval.title)")
        }
    }

    private var addTickerSheet: some View {
        MacAddTickerSheet { symbol in
            try await vm.addTicker(symbol)
        }
    }

    private var editWatchlistSheet: some View {
        MacEditWatchlistSheet(
            tickers: vm.tickers,
            stockNamesBySymbol: stockNamesBySymbol
        ) { updatedTickers in
            vm.updateTickers(updatedTickers)
        }
    }

    private var editPositionsSheet: some View {
        MacEditPositionsSheet(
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

    private var selectedPriceRefreshInterval: MacPriceRefreshInterval {
        MacPriceRefreshInterval(rawValue: priceRefreshIntervalRawValue) ?? .oneMinute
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
                ? MacSortState(columnId: columnId, direction: .descending)
                : nil
        } else {
            sortState = MacSortState(columnId: columnId, direction: .ascending)
        }
    }

    private func openURLShortcut(_ shortcut: UserURLShortcut) {
        guard let url = URL(string: shortcut.urlString) else { return }
        openURL(url)
    }

    private func editApproxEPS10Y(_ symbol: String) {
        editingApproxEPS10Y = MacApproxEPS10YEdit(symbol: symbol)
    }

    private func editMyIntrinsicValue(_ symbol: String) {
        editingMyIntrinsicValue = MacMyIntrinsicValueEdit(symbol: symbol)
    }

    private func updateApproxEPS10Y(for symbol: String, value: Double?) {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let value {
            approxEPS10YBySymbol[normalized] = value
        } else {
            approxEPS10YBySymbol.removeValue(forKey: normalized)
        }
        saveMacApproxEPS10YBySymbol(approxEPS10YBySymbol)
    }

    private func updateMyIntrinsicValue(for symbol: String, value: Double?) {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let value {
            myIntrinsicValueBySymbol[normalized] = value
        } else {
            myIntrinsicValueBySymbol.removeValue(forKey: normalized)
        }
        saveMacMyIntrinsicValueBySymbol(myIntrinsicValueBySymbol)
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
        saveMacColumnConfigs(columnConfigs)
    }
}

private struct MacAddTickerSheet: View {
    let onAdd: (String) async throws -> Void

    @State private var ticker = ""
    @State private var isSubmitting = false
    @State private var validationMessage: String?
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String {
        ticker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Ticker")
                .font(.headline)

            TextField("e.g. AAPL, MSFT, TSLA", text: $ticker)
                .textFieldStyle(.roundedBorder)
                .disabled(isSubmitting)
                .onChange(of: ticker) { _, _ in validationMessage = nil }
                .onSubmit(submit)

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .disabled(isSubmitting)
                Button {
                    submit()
                } label: {
                    if isSubmitting {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Checking...")
                        }
                    } else {
                        Text("Add")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmed.isEmpty || isSubmitting)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submit() {
        guard !trimmed.isEmpty, !isSubmitting else { return }

        let symbol = trimmed
        validationMessage = nil
        isSubmitting = true

        Task {
            do {
                try await onAdd(symbol)
                await MainActor.run {
                    isSubmitting = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSubmitting = false
                    validationMessage = error.localizedDescription
                }
            }
        }
    }
}

private struct MacWatchlistSwitcher: View {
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
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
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
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .menuStyle(.button)
                    .help("New")

                    ForEach(navigationItems) { item in
                        navigationItemView(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
            .onAppear {
                scrollActiveItem(with: proxy, animated: false)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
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
                .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(isActive ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .foregroundStyle(isActive ? Color.primary : Color.secondary)
        .onDrag {
            draggingItem = item
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(
            of: [.plainText],
            delegate: MacNavigationItemDropDelegate(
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
                    .font(.system(size: 11, weight: .semibold))
                Text(shortcut.name)
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .regular))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.clear)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.secondary)
        .help(shortcut.urlString)
        .onDrag {
            draggingItem = item
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(
            of: [.plainText],
            delegate: MacNavigationItemDropDelegate(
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

private struct MacNavigationItemDropDelegate: DropDelegate {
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

private struct MacWatchlistNameSheet: View {
    let title: String
    let actionTitle: String
    let onSave: (String) -> Void

    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        actionTitle: String,
        initialName: String,
        onSave: @escaping (String) -> Void
    ) {
        self.title = title
        self.actionTitle = actionTitle
        self.onSave = onSave
        _name = State(initialValue: initialName)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            TextField("Watchlist name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(actionTitle) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submit() {
        guard !trimmedName.isEmpty else { return }
        onSave(trimmedName)
        dismiss()
    }
}

private struct MacURLShortcutSheet: View {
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
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            TextField("Name (optional)", text: $name)
                .textFieldStyle(.roundedBorder)
                .onChange(of: name) { _, _ in validationMessage = nil }

            TextField("https://example.com", text: $urlString)
                .textFieldStyle(.roundedBorder)
                .onChange(of: urlString) { _, _ in validationMessage = nil }
                .onSubmit(submit)

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(actionTitle) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedURL.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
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

private struct MacEditURLSheet: View {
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
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            TextField("https://example.com", text: $urlString)
                .textFieldStyle(.roundedBorder)
                .onChange(of: urlString) { _, _ in validationMessage = nil }
                .onSubmit(submit)

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(actionTitle) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedURL.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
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

private struct MacApproxEPS10YSheet: View {
    let symbol: String
    let companyName: String?
    let currentValue: Double?
    let onSave: (Double?) -> Void

    @State private var valueText: String
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        symbol: String,
        companyName: String?,
        currentValue: Double?,
        onSave: @escaping (Double?) -> Void
    ) {
        self.symbol = symbol
        self.companyName = companyName
        self.currentValue = currentValue
        self.onSave = onSave
        _valueText = State(initialValue: Self.displayText(for: currentValue))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Norm. EPS 10Y")
                    .font(.headline)

                HStack(spacing: 6) {
                    Text(symbol)
                        .font(.subheadline.weight(.semibold))

                    if let companyName, companyName != symbol {
                        Text(companyName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            TextField("-", text: $valueText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .focused($isFocused)
                .onSubmit(submit)

            if !trimmedValueText.isEmpty && parsedValue == nil {
                Text("Enter a number, or leave it empty to clear the value.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Clear") {
                    valueText = ""
                    submit()
                }
                .disabled(currentValue == nil && trimmedValueText.isEmpty)

                Spacer()

                Button("Cancel") { dismiss() }
                Button("Save") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!inputIsValid)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private var trimmedValueText: String {
        valueText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedValue: Double? {
        Self.parseEPS(trimmedValueText)
    }

    private var inputIsValid: Bool {
        trimmedValueText.isEmpty || parsedValue != nil
    }

    private func submit() {
        guard inputIsValid else { return }
        onSave(parsedValue)
        dismiss()
    }

    private static func parseEPS(_ raw: String) -> Double? {
        let text = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !text.isEmpty, let value = Double(text), value.isFinite else { return nil }
        return value
    }

    private static func displayText(for value: Double?) -> String {
        guard let value else { return "" }
        if value.rounded() == value {
            return String(format: "%.0f", value)
        }
        return String(format: "%.4f", value)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}

private struct MacMyIntrinsicValueSheet: View {
    let symbol: String
    let companyName: String?
    let currentValue: Double?
    let onSave: (Double?) -> Void

    @State private var valueText: String
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        symbol: String,
        companyName: String?,
        currentValue: Double?,
        onSave: @escaping (Double?) -> Void
    ) {
        self.symbol = symbol
        self.companyName = companyName
        self.currentValue = currentValue
        self.onSave = onSave
        _valueText = State(initialValue: MyIntrinsicValue.displayText(for: currentValue))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Norm. Intrinsic Value")
                    .font(.headline)

                HStack(spacing: 6) {
                    Text(symbol)
                        .font(.subheadline.weight(.semibold))

                    if let companyName, companyName != symbol {
                        Text(companyName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            TextField("-", text: $valueText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .focused($isFocused)
                .onSubmit(submit)

            if !trimmedValueText.isEmpty && parsedValue == nil {
                Text("Enter a number, or leave it empty to clear the value.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Clear") {
                    valueText = ""
                    submit()
                }
                .disabled(currentValue == nil && trimmedValueText.isEmpty)

                Spacer()

                Button("Cancel") { dismiss() }
                Button("Save") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!inputIsValid)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private var trimmedValueText: String {
        valueText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedValue: Double? {
        MyIntrinsicValue.parse(trimmedValueText)
    }

    private var inputIsValid: Bool {
        trimmedValueText.isEmpty || parsedValue != nil
    }

    private func submit() {
        guard inputIsValid else { return }
        onSave(parsedValue)
        dismiss()
    }
}

private struct MacManageColumnsSheet: View {
    @Binding var configs: [ColumnConfig]
    let availableColumns: [ColDef]
    let onSave: ([ColumnConfig]) -> Void

    @State private var draggingColumnID: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Manage Columns")
                .font(.headline)

            List {
                ForEach($configs) { $config in
                    HStack(spacing: 12) {
                        Button {
                            config.isVisible.toggle()
                        } label: {
                            Image(systemName: config.isVisible ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18))
                                .foregroundStyle(config.isVisible ? .blue : .secondary)
                        }
                        .buttonStyle(.plain)

                        Text(label(for: config.id))

                        Spacer()

                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .contentShape(Rectangle())
                            .onDrag {
                                draggingColumnID = config.id
                                return NSItemProvider(object: config.id as NSString)
                            }
                    }
                    .padding(.vertical, 3)
                    .opacity(draggingColumnID == config.id ? 0.45 : 1)
                    .onDrop(
                        of: [.text],
                        delegate: MacColumnDropDelegate(
                            destinationID: config.id,
                            configs: $configs,
                            draggingColumnID: $draggingColumnID
                        )
                    )
                }
            }
            .frame(minHeight: 360)

            HStack {
                Spacer()
                Button("Done") {
                    let groupedConfigs = visibleFirstColumnConfigs(configs)
                    onSave(groupedConfigs)
                    dismiss()

                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        configs = groupedConfigs
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420, height: 520)
    }

    private func label(for id: String) -> String {
        availableColumns.first { $0.id == id }?.label ?? id
    }
}

private struct MacColumnDropDelegate: DropDelegate {
    let destinationID: String
    @Binding var configs: [ColumnConfig]
    @Binding var draggingColumnID: String?

    func dropEntered(info: DropInfo) {
        guard
            let draggingColumnID,
            draggingColumnID != destinationID,
            let sourceIndex = configs.firstIndex(where: { $0.id == draggingColumnID }),
            let destinationIndex = configs.firstIndex(where: { $0.id == destinationID })
        else { return }

        withAnimation(.easeInOut(duration: 0.15)) {
            configs.move(
                fromOffsets: IndexSet(integer: sourceIndex),
                toOffset: destinationIndex > sourceIndex ? destinationIndex + 1 : destinationIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingColumnID = nil
        return true
    }
}

private struct MacEditWatchlistSheet: View {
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Watchlist")
                .font(.headline)

            List {
                ForEach(draftTickers.indices, id: \.self) { index in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(draftTickers[index])
                                .font(.headline)

                            if let name = stockNamesBySymbol[draftTickers[index]], name != draftTickers[index] {
                                Text(name)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Button {
                            move(index, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == draftTickers.startIndex)

                        Button {
                            move(index, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == draftTickers.index(before: draftTickers.endIndex))

                        Button(role: .destructive) {
                            draftTickers.remove(at: index)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 3)
                }
            }
            .frame(minHeight: 360)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Done") {
                    onSave(draftTickers)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: 520)
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard draftTickers.indices.contains(index), draftTickers.indices.contains(target) else { return }
        draftTickers.swapAt(index, target)
    }
}

private struct MacEditPositionsSheet: View {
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
        _draftPositions = State(initialValue: Dictionary(uniqueKeysWithValues: tickers.map {
            ($0, Self.positionText(positionsBySymbol[$0]))
        }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Positions")
                .font(.headline)

            List {
                ForEach(tickers, id: \.self) { symbol in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(symbol)
                                .font(.headline)

                            if let name = stockNamesBySymbol[symbol], name != symbol {
                                Text(name)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        TextField("-", text: positionBinding(for: symbol))
                            .multilineTextAlignment(.trailing)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 120)
                    }
                    .padding(.vertical, 3)
                }
            }
            .frame(minHeight: 360)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Done") {
                    onSave(parsedPositions())
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!allInputsAreValid)
            }
        }
        .padding(20)
        .frame(width: 480, height: 520)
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
            if let value = Self.parsePosition(draftPositions[symbol, default: ""]) {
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

private let macInstrumentColumnId = "instrument"

private enum MacSortDirection: Equatable {
    case ascending
    case descending

    var systemImage: String {
        self == .ascending ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill"
    }
}

private struct MacSortState: Equatable {
    let columnId: String
    let direction: MacSortDirection
}

private enum MacSortValue {
    case text(String)
    case number(Double)
}

private struct MacSortIndicator: View {
    let direction: MacSortDirection?

    var body: some View {
        if let direction {
            Image(systemName: direction.systemImage)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

private func macSortedStocks(
    _ stocks: [StockData],
    by sortState: MacSortState?,
    approxEPS10YBySymbol: [String: Double] = [:],
    myIntrinsicValueBySymbol: [String: Double] = [:]
) -> [StockData] {
    guard let sortState else { return stocks }

    return stocks.enumerated().sorted { lhs, rhs in
        let lhsValue = macSortValue(
            for: lhs.element,
            columnId: sortState.columnId,
            approxEPS10YBySymbol: approxEPS10YBySymbol,
            myIntrinsicValueBySymbol: myIntrinsicValueBySymbol
        )
        let rhsValue = macSortValue(
            for: rhs.element,
            columnId: sortState.columnId,
            approxEPS10YBySymbol: approxEPS10YBySymbol,
            myIntrinsicValueBySymbol: myIntrinsicValueBySymbol
        )

        switch (lhsValue, rhsValue) {
        case (nil, nil):
            return lhs.offset < rhs.offset
        case (nil, _):
            return false
        case (_, nil):
            return true
        case let (.some(lhsValue), .some(rhsValue)):
            let comparison = macCompareSortValues(lhsValue, rhsValue)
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

private func macSortValue(
    for stock: StockData,
    columnId: String,
    approxEPS10YBySymbol: [String: Double] = [:],
    myIntrinsicValueBySymbol: [String: Double] = [:]
) -> MacSortValue? {
    if columnId == macInstrumentColumnId {
        return .text(stock.symbol)
    }

    guard !stock.hasError else { return nil }

    switch columnId {
    case "position":
        return stock.position.map(MacSortValue.number)
    case "netDebt":
        return stock.netDebt.map(MacSortValue.number)
    case "fcfLTM":
        return stock.fcfLTM.map(MacSortValue.number)
    case "netDebtToFCFLTM":
        return stock.netDebtToFCFLTM.map(MacSortValue.number)
    case "fcfFQ":
        return stock.fcfFQ.map(MacSortValue.number)
    case "fcfShrFQ":
        return stock.fcfPerShareFQ.map(MacSortValue.number)
    case "epsFQ":
        return stock.epsFQ.map(MacSortValue.number)
    case "peEstNextYear":
        return stock.peEstimatedNextFiscalYear.map(MacSortValue.number)
    case "epsLFY":
        return stock.epsLastFiscalYear.map(MacSortValue.number)
    case "peLFY":
        return stock.peLastFiscalYear.map(MacSortValue.number)
    case "nextEarningsDate":
        return stock.nextEarningsDate.map { .number($0.timeIntervalSince1970) }
    case "nextRevenueEst":
        return stock.nextRevenueEstimate.map(MacSortValue.number)
    case "nextEPSEst":
        return stock.nextEPSEstimate.map(MacSortValue.number)
    case ApproxEPS10Y.columnID:
        return approxEPS10YBySymbol[stock.symbol].map(MacSortValue.number)
    case MyIntrinsicValue.columnID:
        return myIntrinsicValueBySymbol[stock.symbol].map(MacSortValue.number)
    case "accruedSalesEst":
        return stock.accruedRevenueEstimate.map(MacSortValue.number)
    case "accruedSalesShr":
        return stock.accruedRevenueEstimatePerShare.map(MacSortValue.number)
    case "salesFQ0":
        return stock.salesFQ0.map(MacSortValue.number)
    case "salesFQ1":
        return stock.salesFQ1.map(MacSortValue.number)
    case "salesFQ2":
        return stock.salesFQ2.map(MacSortValue.number)
    case "salesFQ3":
        return stock.salesFQ3.map(MacSortValue.number)
    case "price":
        return .number(stock.price)
    case "fcfShrLTM":
        return stock.fcfPerShareLTM.map(MacSortValue.number)
    case "pfcf":
        return stock.pfcfLTM.map(MacSortValue.number)
    case "epsLTM":
        return stock.epsLTM.map(MacSortValue.number)
    case "peLTM":
        return stock.peLTM.map(MacSortValue.number)
    case "mktCap":
        return stock.marketCap.map(MacSortValue.number)
    default:
        return nil
    }
}

private func macCompareSortValues(_ lhs: MacSortValue, _ rhs: MacSortValue) -> ComparisonResult {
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

private struct MacWatchlistTable: View {
    let stocks: [StockData]
    let visibleColumns: [ColDef]
    let sortState: MacSortState?
    let hideMrMarketPrice: Bool
    let approxEPS10YBySymbol: [String: Double]
    let myIntrinsicValueBySymbol: [String: Double]
    let onSortColumn: (String) -> Void
    let onEditApproxEPS10Y: (String) -> Void
    let onEditMyIntrinsicValue: (String) -> Void
    let onRemoveTicker: (String) -> Void

    private let instrumentWidth: CGFloat = 120
    private let instrumentLeadingPadding: CGFloat = 18
    private let rowHeight: CGFloat = 34
    private let dataTrailingPadding: CGFloat = 18

    private var fixedColumnWidth: CGFloat {
        instrumentWidth + instrumentLeadingPadding
    }

    private var dataWidth: CGFloat {
        visibleColumns.reduce(0) { $0 + $1.width } + dataTrailingPadding
    }

    var body: some View {
        GeometryReader { geometry in
            let visibleDataWidth = max(dataWidth, geometry.size.width - fixedColumnWidth)

            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    fixedInstrumentColumn
                        .frame(width: fixedColumnWidth, alignment: .topLeading)
                        .background(Color(nsColor: .textBackgroundColor))
                        .overlay(alignment: .trailing) { Divider() }
                        .zIndex(1)

                    ScrollView(.horizontal) {
                        dataColumns
                            .frame(width: visibleDataWidth, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minWidth: geometry.size.width, alignment: .topLeading)
                .padding(.top, 8)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var fixedInstrumentColumn: some View {
        VStack(spacing: 0) {
            headerButton("Instrument", columnId: macInstrumentColumnId, width: instrumentWidth, alignsTrailing: false)
                .padding(.leading, instrumentLeadingPadding)
                .frame(width: fixedColumnWidth, height: rowHeight, alignment: .leading)

            Divider()

            ForEach(stocks) { stock in
                Text(stock.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: instrumentWidth, height: rowHeight, alignment: .leading)
                    .padding(.leading, instrumentLeadingPadding)
                    .frame(width: fixedColumnWidth, height: rowHeight, alignment: .leading)
                    .opacity(stock.hasError ? 0.35 : 1)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button(role: .destructive) { onRemoveTicker(stock.symbol) } label: {
                            Label("Remove from Watchlist", systemImage: "trash")
                        }
                    }

                Divider()
            }
        }
    }

    private var dataColumns: some View {
        VStack(spacing: 0) {
            dataHeaderRow
            Divider()

            ForEach(stocks) { stock in
                dataRow(for: stock)
                    .opacity(stock.hasError ? 0.35 : 1)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button(role: .destructive) { onRemoveTicker(stock.symbol) } label: {
                            Label("Remove from Watchlist", systemImage: "trash")
                        }
                    }
                Divider()
            }
        }
    }

    private var dataHeaderRow: some View {
        HStack(spacing: 0) {
            ForEach(visibleColumns, id: \.id) { column in
                headerButton(column.label, columnId: column.id, width: column.width, alignsTrailing: true)
            }
        }
        .padding(.trailing, dataTrailingPadding)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }

    private func headerButton(
        _ title: String,
        columnId: String,
        width: CGFloat,
        alignsTrailing: Bool
    ) -> some View {
        Button { onSortColumn(columnId) } label: {
            HStack(spacing: 4) {
                if alignsTrailing { Spacer(minLength: 0) }
                Text(title)
                    .lineLimit(1)
                MacSortIndicator(direction: sortDirection(for: columnId))
                if !alignsTrailing { Spacer(minLength: 0) }
            }
            .frame(width: width, height: rowHeight, alignment: alignsTrailing ? .trailing : .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(headerColor(for: columnId))
    }

    private func dataRow(for stock: StockData) -> some View {
        HStack(spacing: 0) {
            ForEach(visibleColumns, id: \.id) { column in
                dataCell(for: stock, column: column)
            }
        }
        .padding(.trailing, dataTrailingPadding)
    }

    @ViewBuilder
    private func dataCell(for stock: StockData, column: ColDef) -> some View {
        let value = cellValue(stock, column.id)
        let text = Text(value.text)
            .font(.system(size: 14, design: .monospaced))
            .foregroundStyle(value.negative ? Color.red : Color.primary)

        if column.id == ApproxEPS10Y.columnID {
            Button {
                onEditApproxEPS10Y(stock.symbol)
            } label: {
                text
                    .frame(width: column.width, height: rowHeight, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: column.width, height: rowHeight, alignment: .trailing)
            .contentShape(Rectangle())
            .help("Edit Norm. EPS 10Y")
        } else if column.id == MyIntrinsicValue.columnID {
            Button {
                onEditMyIntrinsicValue(stock.symbol)
            } label: {
                text
                    .frame(width: column.width, height: rowHeight, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: column.width, height: rowHeight, alignment: .trailing)
            .contentShape(Rectangle())
            .help("Edit Norm. Intrinsic Value")
        } else {
            text
                .frame(width: column.width, height: rowHeight, alignment: .trailing)
        }
    }

    private func sortDirection(for columnId: String) -> MacSortDirection? {
        sortState?.columnId == columnId ? sortState?.direction : nil
    }

    private func headerColor(for columnId: String) -> Color {
        sortState?.columnId == columnId ? .primary : .secondary
    }

    private func cellValue(_ stock: StockData, _ columnId: String) -> (text: String, negative: Bool) {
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
            return (formatApproxEPS10Y(value), (value ?? 0) < 0)
        case MyIntrinsicValue.columnID:
            let value = myIntrinsicValueBySymbol[stock.symbol]
            return (MyIntrinsicValue.tableText(for: value), (value ?? 0) < 0)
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
            return ("-", false)
        }
    }

    private func formatApproxEPS10Y(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return String(format: "%.2f", value)
    }
}

private struct MacDataSourceFooter: View {
    let apiKey: String

    @State private var marketSummary: MacMarketSummary?

    var body: some View {
        VStack(spacing: 6) {
            Text("Data: FMP. Macro: FMP Treasury, FRED indices. Last uses regular quote or newer extended-hours trade. USD via profile/FX. Sales/EPS Est NQ use FMP earnings estimates. P/E Est NFY = Last / next fiscal-year EPS estimate.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Text("Making money from the market is a zero-sum game; sharing in business growth is a positive-sum game.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            Text(marketSummaryText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            await runMarketSummaryLoop()
        }
    }

    private var marketSummaryText: String {
        guard let marketSummary else {
            return "U.S. Treasury 12M: --; S&P 500 12M: --; Nasdaq-100 12M: --"
        }

        return "U.S. Treasury 12M: \(formatPercent(marketSummary.treasuryOneYearRate)); S&P 500 12M: \(formatReturnPercent(marketSummary.sp500Return)); Nasdaq-100 12M: \(formatReturnPercent(marketSummary.nasdaq100Return))"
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
            marketSummary = try await MacMarketSummaryService(apiKey: apiKey).fetchSummary()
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

private struct MacMarketSummary: Sendable, Equatable {
    let treasuryOneYearRate: Double
    let sp500Return: Double
    let nasdaq100Return: Double
}

private struct MacMarketSummaryService: Sendable {
    let apiKey: String

    func fetchSummary() async throws -> MacMarketSummary {
        async let treasury = fetchTreasuryOneYearRate()
        async let sp500 = fetchIndexTwelveMonthReturn(seriesID: "SP500")
        async let nasdaq100 = fetchIndexTwelveMonthReturn(seriesID: "NASDAQ100")

        return try await MacMarketSummary(
            treasuryOneYearRate: treasury,
            sp500Return: sp500,
            nasdaq100Return: nasdaq100
        )
    }

    private func fetchTreasuryOneYearRate() async throws -> Double {
        var components = URLComponents(string: "https://financialmodelingprep.com/stable/treasury-rates")!
        components.queryItems = [URLQueryItem(name: "apikey", value: apiKey)]

        let (data, _) = try await URLSession.shared.data(from: components.url!)
        let rates = try JSONDecoder().decode([MacTreasuryRate].self, from: data)

        guard let yearOne = rates.first?.year1 else {
            throw NSError(
                domain: "MacMarketSummaryService",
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
                domain: "MacMarketSummaryService",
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
                domain: "MacMarketSummaryService",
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

    private func parseFredCSV(_ csv: String) -> [MacFredObservation] {
        let formatter = Self.dateFormatter()

        return csv.split(whereSeparator: \.isNewline)
            .dropFirst()
            .compactMap { line -> MacFredObservation? in
                let columns = line.split(separator: ",", omittingEmptySubsequences: false)
                guard columns.count >= 2 else { return nil }

                let dateString = String(columns[0])
                let valueString = String(columns[1])
                guard valueString != ".",
                      let date = formatter.date(from: dateString),
                      let close = Double(valueString)
                else { return nil }

                return MacFredObservation(date: date, close: close)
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

private struct MacTreasuryRate: Decodable {
    let year1: Double?
}

private struct MacFredObservation {
    let date: Date
    let close: Double
}
