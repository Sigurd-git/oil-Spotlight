import AppKit
import Quartz
import Combine
import Darwin
import OilFindCore

final class SearchViewController: NSViewController, NSWindowDelegate, NSMenuDelegate {
    let searchField = SearchField(frame: .zero)
    let filters = FilterBar(frame: .zero)
    let scopes = ScopeBar(frame: .zero)
    let results = ResultsView(frame: .zero)
    let footer = FooterBar(frame: .zero)
    let quickLook = QuickLook()
    private let topLine = SeparatorView(), bottomLine = SeparatorView()
    private let empty = StateView(.empty), indexing = StateView(.indexing)
    let syntax = SyntaxReference(frame: .zero)
    private(set) var syntaxVisible = false
    private var diagnostics: [QueryDiagnostic] = []
    private var snapshotNoAccess = false
    private let snapshot: Bool
    private let preferences: UserDefaults
    private let recentQueries: RecentQueries
    private var clipboardQuery: String?
    private var clearedRecentQuery: String?
    private let clock: () -> Date
    private var hiddenAt: Date?
    let applications: ApplicationCatalog
    let clipboard: ClipboardHistory
    let pasteController: ClipboardPasteController
    let currencyRates: CurrencyRateProvider
    var openApplication: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    private let coordinator = SearchCoordinator()
    private var subscriptions: Set<AnyCancellable> = []
    private var userNavigated = false, preserveFirstSelection = false
    private var requestedScope = SearchScope.all
    private var clipboardPreview: NSPanel?
    private let clipboardImageIcons = IconProvider()
    private var clipboardActionGeneration = 0
    private var pendingClipboardID: UUID?
    private var timer: Timer?
    private var stateView: NSView?
    private var languageObserver: NSObjectProtocol?
    private var menuTracking = false, dragging = false
    private var trashing: Set<URL> = []
    var pasteboard: NSPasteboard = .general
    var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var recycleItems: ([URL], @escaping ([URL: URL], Error?) -> Void) -> Void = { urls, completion in
        NSWorkspace.shared.recycle(urls, completionHandler: completion)
    }
    private(set) var browsingResults = false
    var previewWithSpace: Bool { preferences.object(forKey: "previewWithSpace") as? Bool ?? true }
    private func setBrowsing(_ browsing: Bool) {
        if browsing,
           let editor = searchField.input.currentEditor(),
           editor.selectedRange.length > 0 {
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
        }
        browsingResults = browsing
        updateActionHints()
    }
    var manager: IndexManager?
    var supplementaryProvider: SupplementarySearchProvider?
    var additionalSearchProvider: AdditionalSearchProvider? {
        didSet {
            oldValue?.onChange = nil; oldValue?.onStatusChange = nil; oldValue?.visibilityChanged(false)
            additionalSearchProvider?.onChange = { [weak self] in self?.additionalChanged() }
            additionalSearchProvider?.onStatusChange = { [weak self] in self?.additionalStatusChanged() }
            if isViewLoaded { additionalChanged() }
        }
    }
    private var additionalSearchFailed: Bool { coordinator.additionalSearchFailed }
    private func refreshAdditionalFilter() {
        guard isViewLoaded else { return }
        filters.additionalTitle = additionalSearchProvider?.isEnabled == true ? additionalSearchProvider?.title : nil
        searchField.placeholder = scopes.scope == .files && filters.additionalSelected ? additionalSearchProvider?.placeholder : nil
    }
    private func additionalStatusChanged() {
        guard isViewLoaded else { return }
        if additionalSearchFailed && view.window?.isVisible == true &&
            (scopes.scope == .all || scopes.scope == .files && (filters.additionalSelected || filters.options.kind == nil)) {
            coordinator.refreshAdditional(additionalSearchProvider, sources: searchSources)
        } else if scopes.scope == .files, filters.additionalSelected, let result = results.result {
            updateFooter(result)
        }
    }
    private func additionalChanged() {
        let wasAdditionalOnly = scopes.scope == .files && filters.additionalSelected
        refreshAdditionalFilter()
        guard scopes.scope == .all || scopes.scope == .files && (wasAdditionalOnly || filters.options.kind == nil) else { return }
        if let provider = additionalSearchProvider {
            coordinator.pruneAdditional(using: provider)
            if let filtered = results.result?.removingUnavailableAdditionalItems(using: provider, options: filters.options) {
                results.cancelPress()
                replaceFilePresentation(filtered, applyingAvailabilityImmediately: true)
            }
        }
        guard view.window?.isVisible == true else { return }
        if wasAdditionalOnly && !filters.additionalSelected { startSearch(preserveSelection: true) }
        else { coordinator.refreshAdditional(additionalSearchProvider, sources: searchSources) }
    }
    var additionalSources: (() -> [SearchSource])?
    private var searchSources: [SearchSource] {
        let primary = manager?.store.map { SearchSource(id: "startup", displayName: "", isOnline: true, store: $0) }
        return primary.map { [$0] + (additionalSources?() ?? []) } ?? (additionalSources?() ?? [])
    }
    func sourcesChanged() {
        refreshAdditionalFilter()
        refreshProgress()
        supplementaryProvider?.sourcesDidChange(searchSources)
        coordinator.cancelFiles(); results.cancelPendingRefresh(); results.cancelPress()
        if supplementaryProvider?.isEnabled != true, let result = results.result, result.hasSupplements {
            let base = result.withoutSupplements()
            replaceFilePresentation(base)
        }
        // Invalidate displayed actions immediately, including while the panel is hidden.
        if results.selectedItem?.source.isOnline != true { quickLook.close() }
        if let presented = results.result, let multi = presented.multiple {
            let current = Set(searchSources.map(\.id))
            if multi.sources.contains(where: { !current.contains($0.id) }) && current.isEmpty {
                replaceFilePresentation(nil)
            }
        }
        results.localize()
        startSearch(preserveSelection: true)
    }
    private func replaceFilePresentation(_ file: SearchPresentation?, applyingAvailabilityImmediately: Bool = false) {
        if let old = results.snapshot {
            let found = old.replacingFilePresentation(file)
            results.refresh(found, preserveSelection: true, applyingAvailabilityImmediately: applyingAvailabilityImmediately)
        } else if let file {
            let row = results.selectedItem.flatMap { file.index(sourceID: $0.source.id, store: $0.source.store, id: $0.id, path: $0.path) } ?? 0
            present(file, selection: row, resetScroll: false)
        } else {
            results.clear(preservingViewport: true); setState(.empty)
            footer.text = L10n.text("footer.results", Presentation.countText(0), Presentation.elapsedText(0))
        }
    }
    var hidePanel: (() -> Void)?
    var onSettings: (() -> Void)?
    var onCaptureAction: ((CaptureAction) -> Void)?
    var onEditClipboardImage: ((ClipboardImage, CaptureAction) -> Void)?
    init(snapshot: Bool, preferences: UserDefaults = .standard, clipboard: ClipboardHistory? = nil,
         currencyRates: CurrencyRateProvider? = nil, clock: @escaping () -> Date = Date.init,
         pasteController: ClipboardPasteController? = nil) {
        self.snapshot = snapshot
        self.preferences = preferences
        self.recentQueries = RecentQueries(defaults: preferences)
        self.clock = clock
        applications = ApplicationCatalog(snapshot: snapshot)
        self.clipboard = clipboard ?? ClipboardHistory(snapshot: snapshot)
        self.pasteController = pasteController ?? ClipboardPasteController(snapshot: snapshot)
        self.currencyRates = currencyRates ?? CurrencyRateProvider(snapshot: snapshot)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadView() { view = PanelSurface(snapshot: snapshot) }
    override func viewDidLoad() {
        super.viewDidLoad()
        currencyRates.onChange = { [weak self] in self?.refreshSources() }
        [searchField, topLine, scopes, filters, results, empty, indexing, bottomLine, footer, syntax].forEach(view.addSubview)
        filters.isHidden = true
        scopes.onChange = { [weak self] scope in self?.selectScope(scope) }
        coordinator.onProgressChange = { [weak self] in self?.refreshProgress() }
        coordinator.onUpdate = { [weak self] found, refresh in
            guard let self else { return }
            if self.additionalSearchFailed { self.footer.warning = true; self.footer.text = L10n.text("search.failed") }
            self.diagnostics = found.filePresentation?.query.diagnostics ?? []
            if self.preserveFirstSelection || refresh && self.userNavigated, let selected = self.results.selectedItem,
               self.results.result?.query.raw == found.raw,
               found.filesPending && found.position(of: "file:" + selected.path, fileID: selected.id,
                                                    store: selected.source.store, sourceID: selected.source.id) == nil { return }
            if self.preserveFirstSelection && self.results.snapshot == nil, let selected = self.results.selectedItem {
                let position = found.position(of: "file:" + selected.path, fileID: selected.id,
                                              store: selected.source.store, sourceID: selected.source.id) ?? 0
                self.results.show(found, selection: position, resetScroll: false); self.snapshotDidChange(found)
            } else if refresh || self.preserveFirstSelection {
                self.results.refresh(found, preserveSelection: self.userNavigated || self.preserveFirstSelection)
            } else {
                self.results.show(found); self.snapshotDidChange(found)
            }
        }
        results.onSnapshotApplied = { [weak self] found in self?.snapshotDidChange(found) }
        applications.$revision.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshSources() }.store(in: &subscriptions)
        clipboard.$entries.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.refreshClipboardResults()
        }.store(in: &subscriptions)
        clipboard.$enabled.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.refreshClipboardResults()
        }.store(in: &subscriptions)
        clipboard.$error.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshClipboardStatus() }.store(in: &subscriptions)
        clipboard.$needsAccess.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshClipboardStatus() }.store(in: &subscriptions)
        syntax.isHidden = true
        syntax.onExample = { [weak self] example in
            guard let self else { return }; self.setBrowsing(false); self.searchField.text = example; self.toggleSyntax(false); self.searchField.focus(); self.startSearch()
        }
        searchField.onSelectionChange = { [weak self] in self?.refreshDiagnostics() }
        searchField.onChange = { [weak self] in
            self?.clearedRecentQuery = nil
            self?.setBrowsing(false); self?.startSearch()
        }
        searchField.onClear = { [weak self] in self?.recordCurrentQuery() }
        searchField.onRecent = { [weak self] in self?.showRecentQueries() }
        refreshRecentQueries()
        searchField.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        filters.onChange = { [weak self] in self?.requestedScope = .files; self?.scopes.scope = .files; self?.refreshAdditionalFilter(); self?.view.needsLayout = true; self?.searchField.focus(); self?.startSearch() }
        filters.onSortChange = { [weak self] in
            guard let self, !self.snapshot else { return }
            UserDefaults.standard.set(FilterBar.sortName(self.filters.options.sort), forKey: "sortKey")
            UserDefaults.standard.set(self.filters.options.ascending, forKey: "sortAscending")
        }
        filters.onMenuTracking = { [weak self] tracking in
            self?.menuTracking = tracking
            if !tracking { self?.hideIfInactive() }
        }
        if !snapshot { results.currentSource = { [weak self] id in self?.searchSources.first { $0.id == id } } }
        results.onPointerSelection = { [weak self] in self?.setBrowsing(true) }
        results.onOpen = { [weak self] in self?.openSelected() }
        results.canPerformFileActions = { [weak self] in self?.resultIsCurrent == true && self?.stateView == nil }
        results.onUserNavigation = { [weak self] in self?.userNavigated = true }
        results.onSelection = { [weak self] in
            guard let self else { return }
            if let pending = self.pendingClipboardID,
               self.results.selectedCount != 1 || self.results.selectedLauncherRow?.identity != "clip:" + pending.uuidString {
                self.invalidateClipboardCopy()
            }
            self.quickLook.refresh()
            self.updateActionHints()
            if (self.results.snapshot == nil || self.scopes.scope == .files), let result = self.results.result,
               self.diagnostics.isEmpty, !self.additionalSearchFailed { self.updateFooter(result) }
        }
        results.onContextMenu = { [weak self] _ in self?.contextMenu() }
        results.onRefreshApplied = { [weak self] result in self?.resultDidChange(result) }
        results.onDragging = { [weak self] active in
            self?.dragging = active
            if !active { self?.hideIfInactive() }
        }
        quickLook.selectedURL = { [weak self] in
            guard let self, self.results.selectedItem?.source.isOnline == true else { return nil }
            return self.selectedURL
        }
        quickLook.selectedURLs = { [weak self] in
            guard let self, self.stateView == nil, self.resultIsCurrent else { return [] }
            return self.results.selectedItems.filter { self.isItemOnline($0) }.map { URL(fileURLWithPath: $0.path) }
        }
        quickLook.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        footer.onSettings = { [weak self] in self?.onSettings?() }
        languageObserver = NotificationCenter.default.addObserver(forName: L10n.changed, object: nil, queue: .main) { [weak self] _ in self?.localize() }
        setState(.empty)
        if !snapshot {
            filters.options = SettingsPreferences.searchOptions()
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.refreshProgress() }
        }
        localize()
        refreshAdditionalFilter()
    }
    deinit {
        timer?.invalidate()
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
    }
    private func localize() {
        footer.spacePreview = browsingResults && previewWithSpace && canPreviewSelection
        scopes.localize(); filters.localize(); footer.localize(); empty.localize(); indexing.localize(); syntax.localize(); results.localize()
        searchField.localize()
        refreshAdditionalFilter()
        if let found = results.snapshot { snapshotDidChange(found) }
        else if let result = results.result { updateFooter(result) }
        else if stateView === indexing { footer.text = L10n.text("footer.indexing", Presentation.countText(indexing.count)) }
        refreshProgress()
        view.needsLayout = true
    }
    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width, h = view.bounds.height, px = Theme.pixel(view)
        searchField.frame = NSRect(x: 0, y: 0, width: w, height: 64)
        topLine.frame = NSRect(x: 0, y: 64, width: w, height: px)
        scopes.frame = NSRect(x: 0, y: 64 + px, width: w, height: 40)
        filters.isHidden = scopes.scope != .files
        filters.frame = NSRect(x: 0, y: 104 + px, width: w, height: 40)
        let top: CGFloat = (filters.isHidden ? 104 : 144) + px
        let region = NSRect(x: 0, y: top, width: w, height: max(0, h - top - 34 - px))
        [results, empty, indexing, syntax].forEach { $0.frame = region }
        bottomLine.frame = NSRect(x: 0, y: h - 34 - px, width: w, height: px)
        footer.frame = NSRect(x: 0, y: h - 34, width: w, height: 34)
    }
    func setState(_ state: StateView.State?) {
        _ = view
        let previous: NSView = stateView ?? (results as NSView)
        stateView = state == .empty ? empty : state == .indexing ? indexing : nil
        let target: NSView = stateView ?? (results as NSView)
        footer.actionable = !syntaxVisible && stateView == nil && results.rowCount > 0
        guard previous !== target else { return }
        let animate = !snapshot && view.window?.isVisible == true && previous !== target
        for item in [results, empty, indexing] as [NSView] {
            let visible = item === target
            if visible { item.isHidden = false }
            Theme.Motion.opacity(item, to: visible ? 1 : 0, using: animate ? Theme.Motion.basic(Theme.Motion.crossfade) : nil)
            if !visible {
                if animate {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Motion.crossfade) { [weak self, weak item] in
                        guard let self, let item else { return }
                        let current: NSView = self.stateView ?? (self.results as NSView)
                        if item !== current { item.isHidden = true }
                    }
                } else { item.isHidden = true }
            }
        }
    }
    func panelWillShow() {
        let expired = hiddenAt.map { SearchQueryRetention.read(from: preferences).expired(hiddenAt: $0, now: clock()) } ?? false
        let resetScope = requestedScope != .all
        requestedScope = .all
        filters.keyboardFocused = false
        if expired {
            searchField.editor.unmarkText()
            searchField.text = ""
        }
        hiddenAt = nil
        refreshRecentQueries()
        setBrowsing(false)
        additionalSearchProvider?.visibilityChanged(true)
        supplementaryProvider?.userActivity(visible: true, typing: false)
        if expired || resetScope { startSearch(); return }
        if !snapshot { startSearch(preserveSelection: true); return }
        let currentQuery = Query.parse(searchField.text, store: manager?.store)
        let sources = searchSources
        if additionalSearchProvider?.isEnabled != true, let result = results.result, result.isCurrent(sources),
           (result.single != nil || result.multiple != nil || sources.isEmpty),
           result.query.raw == currentQuery.raw, !currentQuery.isTimeDependent,
           Date().timeIntervalSince(result.createdAt) <= 600 { return }
        startSearch(preserveSelection: true)
    }
    func indexChanged() {
        refreshProgress()
        supplementaryProvider?.sourcesDidChange(searchSources)
        if view.window?.isVisible == true {
            if results.snapshot == nil && results.result != nil { startSearch(preserveSelection: true) }
            else { coordinator.refreshFiles(sources: searchSources) }
        }
    }
    func managerStateChanged(_ state: IndexManager.State) {
        refreshProgress()
        if state == .ready { coordinator.refreshFiles(sources: searchSources) }
    }
    private func refreshProgress() {
        if (results.snapshot == nil || scopes.scope == .files), let result = results.result, result.query.isEmpty { updateFooter(result) }
        searchField.indexing = coordinator.additionalPending || manager?.state == .scanning || manager?.isRescanning == true
        guard let manager else { return }
        supplementaryProvider?.backgroundIndexingChanged(manager.state == .loading || manager.state == .scanning || manager.isRescanning)
        additionalSearchProvider?.backgroundIndexingChanged(manager.state == .loading || manager.state == .scanning || manager.isRescanning)
        if manager.store == nil && scopes.scope == .files && !filters.additionalSelected && (results.result?.count ?? 0) == 0 {
            let count = manager.scannedCount
            indexing.updateCount(count); footer.text = L10n.text("footer.indexing", Presentation.countText(count))
        }
    }
    func startSearch(preserveSelection: Bool = false) {
        invalidateClipboardCopy()
        _ = view
        userNavigated = false; results.cancelPendingRefresh()
        footer.actionable = false
        supplementaryProvider?.userActivity(visible: view.window?.isVisible == true, typing: !preserveSelection)
        let composing = searchField.editor.hasMarkedText()
        let effective = SearchRoute.effectiveScope(searchField.text, requested: requestedScope, composing: composing)
        if effective != .files { filters.keyboardFocused = false }
        if effective != scopes.scope {
            scopes.scope = effective; view.needsLayout = true
            refreshAdditionalFilter()
            refreshRecentQueries()
        }
        if effective == .clipboard, !composing { clipboardQuery = searchField.text }
        var options = filters.options
        if scopes.scope == .all { options.kind = nil }
        if !snapshot { options.pinyin = UserDefaults.standard.bool(forKey: "pinyinEnabled") }
        let additionalOnly = scopes.scope == .files && filters.additionalSelected
        // Compare the displayed query, even while an earlier request is still pending.
        let sameSearch = (results.snapshot?.scope ?? .files) == scopes.scope
            && results.result?.matchesSearch(raw: searchField.text, options: options, additionalOnly: additionalOnly) == true
        preserveFirstSelection = preserveSelection || sameSearch
        let defaults = UserDefaults.standard
        coordinator.search(raw: searchField.text, scope: scopes.scope, options: options, store: manager?.store,
                           editingRange: searchField.input.currentEditor() == nil ? nil : searchField.editor.selectedRange(), composing: composing,
                           apps: applications.apps, clipboard: clipboard.entries, clipboardEnabled: clipboard.enabled,
                           calculator: snapshot || defaults.bool(forKey: "calculatorEnabled"), web: snapshot || defaults.bool(forKey: "webSearchEnabled"),
                           engine: WebSearchEngine(rawValue: defaults.string(forKey: "webSearchEngine") ?? "duckDuckGo") ?? .duckDuckGo,
                           sources: searchSources, supplementaryProvider: supplementaryProvider, currency: currencyRow,
                           additionalProvider: additionalSearchProvider, additionalOnly: additionalOnly,
                           allResultsOrder: AllResultsOrder.read(from: preferences),
                           displayedFile: (sameSearch || results.snapshot == nil && preserveSelection &&
                               results.result?.matchesSearch(raw: searchField.text, options: options, additionalOnly: additionalOnly) == true)
                               ? results.result : nil)
    }
    func startSources() {
        guard !snapshot else { return }
        applications.start(excludedPaths: UserDefaults.standard.stringArray(forKey: "userExcludedPaths") ?? [])
        clipboard.start()
    }
    func stopSources() { applications.stop(); clipboard.stop(); currencyRates.stop() }
    func selectScope(_ scope: SearchScope) {
        if scope == .clipboard { _ = clipboard.search("") }
        filters.keyboardFocused = false
        requestedScope = scope
        scopes.scope = scope; quickLook.close(); clipboardPreview?.close(); view.needsLayout = true
        refreshAdditionalFilter()
        refreshRecentQueries()
        searchField.focus(); startSearch()
    }
    private func refreshSources() {
        guard isViewLoaded, !snapshot else { return }
        let defaults = UserDefaults.standard
        coordinator.refreshSources(apps: applications.apps, clipboard: clipboard.entries, clipboardEnabled: clipboard.enabled,
                                   calculator: snapshot || defaults.bool(forKey: "calculatorEnabled"), web: snapshot || defaults.bool(forKey: "webSearchEnabled"),
                                   engine: WebSearchEngine(rawValue: defaults.string(forKey: "webSearchEngine") ?? "duckDuckGo") ?? .duckDuckGo,
                                   currency: currencyRow)
    }
    private func refreshClipboardResults() {
        if scopes.scope == .clipboard || scopes.scope == .all && view.window?.isVisible == true
            && !searchField.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { refreshSources() }
    }
    private var currentCurrencyQuery: CurrencyQuery? {
        guard scopes.scope == .all, !searchField.editor.hasMarkedText(),
              snapshot || (preferences.object(forKey: "currencyEnabled") as? Bool ?? true) else { return nil }
        return CurrencyQuery.parse(searchField.text)
    }
    private var currencyRow: LauncherRow? {
        guard let query = currentCurrencyQuery else { return nil }
        return .currency(query, currencyRates.lookup(query))
    }
    private func snapshotDidChange(_ found: SearchSnapshot) {
        if let file = found.filePresentation { configureEmpty(file) }
        else { empty.configure(diagnostic: nil, hasNoAccess: false) }
        setState(found.count == 0 ? (found.filesPending ? .indexing : .empty) : nil)
        footer.warning = !diagnostics.isEmpty
        if found.scope == .files, let file = found.filePresentation { updateFooter(file) }
        else if found.scope == .clipboard {
            footer.text = clipboard.error ?? (clipboard.needsAccess ? L10n.text("clipboard.accessHint") : L10n.text("clipboard.count", String(found.count)))
        } else { footer.text = L10n.text("launcher.count", String(found.count)) }
        if additionalSearchFailed { footer.warning = true; footer.text = L10n.text("search.failed") }
        updateActionHints(); refreshProgress()
    }
    private func refreshClipboardStatus() {
        guard scopes.scope == .clipboard, let found = results.snapshot else { return }
        snapshotDidChange(found)
    }
    private var canPreviewSelection: Bool {
        if results.snapshot == nil { return results.selectedItem != nil }
        switch results.selectedLauncherRow {
        case .file?, .clipboard?: return true
        default: return false
        }
    }
    private func updateActionHints() {
        footer.spacePreview = browsingResults && previewWithSpace && canPreviewSelection
        footer.setRow(results.selectedLauncherRow ?? results.selectedAdditional.map(LauncherRow.additional))
    }
    func present(_ result: SearchResult, selection: Int = 0, resetScroll: Bool = true) { present(SearchPresentation(result), selection: selection, resetScroll: resetScroll) }
    func present(_ result: SearchPresentation, selection: Int = 0, resetScroll: Bool = true) {
        results.show(result, selection: selection, resetScroll: resetScroll)
        resultDidChange(result)
    }
    private func editingQuery(store: IndexStore?) -> Query {
        Query.parse(searchField.text, store: store, editingRange: searchField.input.currentEditor() == nil ? nil : searchField.editor.selectedRange(), isComposing: searchField.editor.hasMarkedText(), pathExists: { [self] path in
            if searchSources.contains(where: { source in source.store.read { source.store.containsPath(path) } }) { return true }
            var info = stat(); return path.withCString { stat($0, &info) == 0 }
        })
    }
    private func refreshDiagnostics() {
        guard results.snapshot == nil || scopes.scope == .files else { return }
        let query = editingQuery(store: manager?.store ?? results.result?.store)
        guard let result = results.result, result.query.raw == query.raw else { return }
        diagnostics = query.diagnostics
        configureEmpty(result); updateFooter(result)
    }
    private func configureEmpty(_ result: SearchPresentation) {
        empty.configure(diagnostic: diagnostics.first, hasNoAccess: snapshotNoAccess || result.sources.contains { source in source.store.read { source.store.coverage[.noAccess].count > 0 } })
    }
    func toggleSyntax(_ show: Bool? = nil) {
        let visible = show ?? !syntaxVisible
        syntaxVisible = visible
        footer.actionable = !visible && stateView == nil && results.rowCount > 0
        syntax.isHidden = false
        Theme.Motion.opacity(syntax, to: visible ? 1 : 0, using: snapshot ? nil : Theme.Motion.chip)
        if let layer = syntax.layer { Theme.Motion.animate(layer, "transform.translation.y", to: visible ? 0 : 8, using: snapshot ? nil : Theme.Motion.chip) }
        if !visible {
            if snapshot { syntax.isHidden = true }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Motion.chip.settlingDuration) { [weak self] in if self?.syntaxVisible == false { self?.syntax.isHidden = true } } }
        }
    }
    private func resultDidChange(_ result: SearchPresentation) {
        configureEmpty(result)
        setState(result.total == 0 ? .empty : nil)
        updateFooter(result)
        refreshProgress()
    }
    private func updateFooter(_ result: SearchPresentation) {
        footer.warning = !diagnostics.isEmpty
        if let diagnostic = diagnostics.first { footer.text = L10n.diagnostic(diagnostic); return }
        if additionalSearchFailed { footer.warning = true; footer.text = L10n.text("search.failed"); return }
        let summary: String
        if filters.additionalSelected {
            summary = additionalSearchProvider?.status ?? L10n.text("footer.results", Presentation.countText(result.total), Presentation.elapsedText(result.elapsedMs))
        } else if result.query.isEmpty {
            let count = Presentation.countText(result.sources.reduce(0) { count, source in count + source.store.read { source.store.liveCount } })
            summary = L10n.text("footer.recent", count)
        } else {
            summary = L10n.text(result.sortedCount < result.total ? "footer.partial" : "footer.results", Presentation.countText(result.total), Presentation.elapsedText(result.elapsedMs))
        }
        if stateView == nil && results.selectedCount > 1 {
            footer.text = L10n.text("footer.selected", Presentation.countText(results.selectedCount), summary)
        } else {
            footer.text = summary
        }
    }
    func prepareSnapshot(state: String, query: String, options: SearchOptions, store: IndexStore?, selection: Int, additionalSources: [SearchSource] = [], additionalOnly: Bool = false) throws {
        _ = view
        requestedScope = .files; scopes.scope = .files; view.needsLayout = true
        searchField.text = state == "recent" ? "" : query; filters.options = options
        if state == "indexing" {
            setState(.indexing); indexing.updateCount(1_234_567); searchField.indexing = true
            footer.text = L10n.text("footer.indexing", Presentation.countText(1_234_567)); return
        }
        if additionalOnly || additionalSearchProvider?.isEnabled == true {
            if additionalOnly { filters.select(FilterBar.names.count, notify: false); refreshAdditionalFilter() }
            let query = Query.parse(searchField.text, store: store)
            let sources = additionalOnly ? [] : store.map { [SearchSource(id: "startup", displayName: "", isOnline: true, store: $0)] + additionalSources } ?? additionalSources
            let files: SearchPresentation
            if sources.isEmpty { files = SearchPresentation(query: query, options: options, additionalOnly: additionalOnly) }
            else if let result = MultiSearcher.search(query, options: options, in: sources) {
                let hits = supplementaryProvider?.prepareSearch(query, options: options, sources: sources, isCancelled: { false })() ?? []
                files = hits.isEmpty ? SearchPresentation(result) : SearchPresentation(result).supplement(hits, options: options)
            } else { throw SnapshotError.failed("Cannot search snapshot index") }
            let began = CFAbsoluteTimeGetCurrent()
            let items = additionalOnly || options.kind == nil ? try additionalSearchProvider?.prepareSearch(query, isCancelled: { false })() ?? [] : []
            diagnostics = query.diagnostics
            present(files.including(items, options: options, elapsedMs: (CFAbsoluteTimeGetCurrent() - began) * 1000), selection: selection)
            return
        }
        guard let store else { throw SnapshotError.failed("Cannot search snapshot index") }
        let sources = [SearchSource(id: "startup", displayName: "", isOnline: true, store: store)] + additionalSources
        let query = Query.parse(searchField.text, store: store)
        let found: SearchPresentation
        if let supplementaryProvider {
            let hits = supplementaryProvider.prepareSearch(query, options: options, sources: sources, isCancelled: { false })()
            guard let result = MultiSearcher.search(query, options: options, in: sources) else { throw SnapshotError.failed("Cannot search snapshot index") }
            found = SearchPresentation(result).supplement(hits, options: options)
        } else if !additionalSources.isEmpty {
            guard let result = MultiSearcher.search(query, options: options, in: sources) else { throw SnapshotError.failed("Cannot search snapshot index") }
            found = SearchPresentation(result)
        } else {
            guard let result = Searcher.search(query, options: options, in: store) else { throw SnapshotError.failed("Cannot search snapshot index") }
            found = SearchPresentation(result)
        }
        diagnostics = query.diagnostics
        snapshotNoAccess = state == "no-access"
        present(found, selection: selection)
        if state == "syntax" { toggleSyntax(true) }
        if state == "toast", let item = results.selectedItem { footer.showToast(.copiedPath, value: item.path, snapshot: true) }
        if state == "empty" {
            setState(.empty)
            footer.text = L10n.text("footer.results", Presentation.countText(0), Presentation.elapsedText(found.elapsedMs))
        }
    }
    func prepareLauncherSnapshot(_ found: SearchSnapshot, clipboardEntries: [ClipboardEntry] = [], selection: Int = 0) throws {
        guard snapshot else { throw SnapshotError.failed("Launcher fixtures require snapshot mode") }
        _ = view
        clipboard.prepareSnapshot(clipboardEntries)
        requestedScope = found.scope; scopes.scope = found.scope; searchField.text = found.raw; view.needsLayout = true
        results.show(found, selection: selection)
        diagnostics = found.filePresentation?.query.diagnostics ?? []
        snapshotDidChange(found)
    }
    private var selectedURL: URL? {
        guard stateView == nil, resultIsCurrent else { return nil }
        return results.selectedItem.map { URL(fileURLWithPath: $0.path) }
    }
    private var resultIsCurrent: Bool {
        guard let found = results.snapshot else { return true }
        return found.raw == searchField.text && found.scope == scopes.scope
    }
    private func isItemOnline(_ item: ResultItem) -> Bool {
        let current = searchSources.first { $0.id == item.source.id }
        guard item.source.isOnline && (snapshot || current?.isOnline == true) else { return false }
        return snapshot || current?.store === item.source.store
    }
    private func onlineSelectedItems() -> [ResultItem] {
        let items = results.selectedItems
        guard !items.isEmpty else { return [] }
        let online = items.filter(isItemOnline)
        if online.isEmpty, let offline = items.first(where: { !isItemOnline($0) }) {
            let current = searchSources.first { $0.id == offline.source.id }
            if !offline.source.isOnline || (!snapshot && current?.isOnline != true) {
                footer.warning = true; footer.actionable = false
                footer.text = L10n.text("source.unavailable", offline.source.displayName)
            }
        }
        return online
    }
    func handleKey(_ event: NSEvent) -> Bool {
        if (view.window as? SearchPanel)?.hiding == true { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let modifiers = flags.intersection([.command, .control, .option, .shift])
        let command = flags.contains(.command), shift = flags.contains(.shift)
        if searchField.editor.hasMarkedText() { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if (event.keyCode == 51 || key == "k") && modifiers == .command {
            searchField.clearText(); return true
        }
        // A nonactivating panel has no Edit menu to dispatch text shortcuts.
        if modifiers == .command, let editor = searchField.input.currentEditor() {
            switch key {
            case "a": editor.selectAll(nil); setBrowsing(false); return true
            case "c" where editor.selectedRange.length > 0: invalidateClipboardCopy(); editor.copy(nil); return true
            case "x": editor.cut(nil); return true
            case "v": editor.paste(nil); return true
            default: break
            }
        }
        if command && event.keyCode == 44 { toggleSyntax(); return true }
        if syntaxVisible && event.keyCode == 53 { toggleSyntax(false); return true }
        if syntaxVisible { return false }
        if modifiers == .option && event.keyCode == 125 && scopes.scope == .files {
            filters.keyboardFocused = true
            return true
        }
        if modifiers == .option && event.keyCode == 126 && filters.keyboardFocused {
            filters.keyboardFocused = false
            return true
        }
        if [126, 125, 116, 121, 115, 119].contains(event.keyCode) { setBrowsing(true) }
        if event.keyCode == 49 && modifiers.isEmpty && browsingResults && previewWithSpace && canPreviewSelection {
            previewSelected(); return true
        }
        switch event.keyCode {
        case 115: userNavigated = true; results.select(0, extendingSelection: shift, repeatKey: event.isARepeat); return true
        case 119: userNavigated = true; results.select(results.rowCount - 1, extendingSelection: shift, repeatKey: event.isARepeat); return true
        case 126:
            userNavigated = true
            if command { results.select(0, extendingSelection: shift, repeatKey: event.isARepeat) }
            else { results.move(-1, extendingSelection: shift, repeatKey: event.isARepeat) }
            return true
        case 125:
            userNavigated = true
            if command { results.select(results.rowCount - 1, extendingSelection: shift, repeatKey: event.isARepeat) }
            else { results.move(1, extendingSelection: shift, repeatKey: event.isARepeat) }
            return true
        case 116: userNavigated = true; results.page(-1, extendingSelection: shift, repeatKey: event.isARepeat); return true
        case 121: userNavigated = true; results.page(1, extendingSelection: shift, repeatKey: event.isARepeat); return true
        case 36, 76: if command { revealSelected() } else { openSelected() }; return true
        case 48 where modifiers.isEmpty || modifiers == .shift:
            let step = shift ? -1 : 1
            if filters.keyboardFocused {
                filters.cycle(step)
            } else {
                // A file query can route All to Files without changing the chosen scope.
                let scopes = SearchScope.allCases
                let index = scopes.firstIndex(of: requestedScope) ?? 0
                selectScope(scopes[(index + step + scopes.count) % scopes.count])
            }
            return true
        case 53:
            if quickLook.isVisible { quickLook.close() }
            else if clipboardPreview?.isVisible == true { clipboardPreview?.close() }
            else if filters.keyboardFocused { filters.keyboardFocused = false }
            else { hidePanel?() }
            return true
        default: break
        }
        guard command else { return false }
        switch key {
        case "y": previewSelected(); return true
        case "c":
            if modifiers == [.command, .option] { copyPaths(); return true }
            if modifiers == [.command, .shift] { copyNames(); return true }
            if modifiers == .command {
                if searchField.input.currentEditor()?.selectedRange.length ?? 0 > 0 { return false }
                copyFiles(); return true
            }
            return false
        case "w": hidePanel?(); return true
        case ",": onSettings?(); return true
        case "0"..."9":
            let number = Int(key) ?? 0
            if modifiers == [.command, .option] && number > 0 { requestedScope = .files; scopes.scope = .files; view.needsLayout = true; filters.select(number - 1) }
            else if modifiers == .command && number < SearchScope.allCases.count { selectScope(SearchScope.allCases[number]) }
            return true
        default: return false
        }
    }
    private func openSelected() {
        guard stateView == nil, resultIsCurrent else { return }
        if results.selectedCount == 1, let item = results.selectedAdditional { performAdditional(item, kind: .open); return }
        if results.selectedCount == 1, let row = results.selectedLauncherRow {
            switch row {
            case .app(let app):
                guard applications.apps.contains(where: { $0.path == app.path }),
                      FileManager.default.fileExists(atPath: app.path), openApplication(URL(fileURLWithPath: app.path)) else { NSSound.beep(); return }
                applications.recordLaunch(app); hidePanel?(); return
            case .setting(let setting):
                if SystemSettingsCatalog.open(setting) { hidePanel?() } else { NSSound.beep() }; return
            case .clipboard(let entry):
                pasteClipboardEntry(entry); return
            case .answer(let answer): copyText(answer.value); return
            case .currency(let query, let lookup):
                guard currentCurrencyQuery == query else { return }
                switch lookup {
                case .ready(let quote): copyText(quote.value)
                case .unavailable: currencyRates.retry(query); refreshSources()
                case .loading: break
                }
                return
            case .url(let url), .web(_, let url):
                if NSWorkspace.shared.open(url) { hidePanel?() } else { NSSound.beep() }; return
            case .enableClipboard: clipboard.setEnabled(true); startSearch(); return
            case .action(let action): onCaptureAction?(action); return
            case .file, .additional: break
            }
        }
        guard stateView == nil, (view.window as? SearchPanel)?.hiding != true else { return }
        let online = onlineSelectedItems()
        guard !online.isEmpty else { return }
        let urls = online.map { URL(fileURLWithPath: $0.path) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { NSSound.beep(); return }
        results.pressOpen { [weak self] in
            guard let self, self.resultIsCurrent, self.stateView == nil else { return }
            let stillOnline = self.onlineSelectedItems().map { URL(fileURLWithPath: $0.path) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard urls == stillOnline else { return }
            var opened = false
            for url in stillOnline where self.openURL(url) { opened = true }
            if opened { self.hidePanel?() } else { NSSound.beep() }
        }
    }
    private func revealSelected() {
        guard stateView == nil, resultIsCurrent else { return }
        if results.selectedCount == 1, case .clipboard(let entry)? = results.selectedLauncherRow, entry.filePaths != nil {
            NSWorkspace.shared.activateFileViewerSelecting(entry.fileURLs); hidePanel?(); return
        }
        let online = onlineSelectedItems()
        guard !online.isEmpty else { return }
        let urls = online.map { URL(fileURLWithPath: $0.path) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
        hidePanel?()
    }
    private func copyFiles() {
        guard stateView == nil, resultIsCurrent else { return }
        invalidateClipboardCopy()
        if results.selectedCount == 1 {
            if let item = results.selectedAdditional { performAdditional(item, kind: .copy); return }
            if let row = results.selectedLauncherRow, copyLauncherRow(row) { return }
        }
        let online = onlineSelectedItems()
        guard !online.isEmpty else { return }
        let urls = online.map { URL(fileURLWithPath: $0.path) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { NSSound.beep(); return }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(urls as [NSURL]) else { NSSound.beep(); return }
        recordCurrentQuery()
        if urls.count == 1, let first = online.first(where: { $0.path == urls[0].path }) {
            footer.showToast(.copiedFile, value: first.name)
        } else {
            footer.showToast(.copiedFiles, value: Presentation.countText(urls.count))
        }
    }
    private func copyLauncherRow(_ row: LauncherRow) -> Bool {
        switch row {
        case .clipboard(let entry):
            copyClipboardEntry(entry) { [weak self] in self?.footer.showMessage(L10n.text("clipboard.copied")) }; return true
        case .answer(let answer): copyText(answer.value); return true
        case .currency(let query, let lookup):
            guard currentCurrencyQuery == query else { return true }
            if case .ready(let quote) = lookup { copyText(quote.value) }; return true
        case .setting(let setting): copyText(setting.name); return true
        case .app(let app): copyText(app.path); return true
        case .url(let url), .web(_, let url): copyText(url.absoluteString); return true
        case .enableClipboard, .action: return true
        case .file, .additional: return false
        }
    }
    private func copyPaths() {
        if results.selectedCount <= 1, let item = results.selectedAdditional { performAdditional(item, kind: .copyName); return }
        guard stateView == nil, resultIsCurrent else { return }
        let items = results.selectedItems
        guard !items.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
        recordCurrentQuery()
        if items.count == 1 {
            footer.showToast(.copiedPath, value: items[0].path)
        } else {
            footer.showToast(.copiedPaths, value: Presentation.countText(items.count))
        }
    }
    private func copyNames() {
        if results.selectedCount <= 1, let item = results.selectedAdditional { performAdditional(item, kind: .copyName); return }
        guard stateView == nil, resultIsCurrent else { return }
        let items = results.selectedItems
        guard !items.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(items.map(\.name).joined(separator: "\n"), forType: .string)
        recordCurrentQuery()
        if items.count == 1 {
            footer.showToast(.copiedName, value: items[0].name)
        } else {
            footer.showToast(.copiedNames, value: Presentation.countText(items.count))
        }
    }
    private static func canonicalParentPath(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }
    private func trashSelected() {
        guard stateView == nil, resultIsCurrent else { return }
        if results.selectedCount == 1, case .clipboard(let entry)? = results.selectedLauncherRow { clipboard.remove(entry.id); return }
        let online = onlineSelectedItems()
        guard !online.isEmpty else { return }
        var targets: [(item: ResultItem, url: URL)] = []
        for item in online {
            let url = URL(fileURLWithPath: item.path)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if trashing.insert(url).inserted { targets.append((item, url)) }
        }
        guard !targets.isEmpty else { NSSound.beep(); return }
        let urls = targets.map(\.url)
        recycleItems(urls) { [weak self] recycledURLs, error in
            let finish = { [weak self] in
                guard let self else { return }
                for url in urls { self.trashing.remove(url) }
                let succeeded: [(item: ResultItem, url: URL)]
                if error == nil {
                    succeeded = targets
                } else {
                    let recycledPaths = Set(recycledURLs.keys.map(Self.canonicalParentPath))
                    succeeded = targets.filter { target in
                        recycledURLs[target.url] != nil
                            || recycledPaths.contains(Self.canonicalParentPath(target.url))
                    }
                }
                let failedCount = targets.count - succeeded.count
                if !succeeded.isEmpty {
                    if let current = self.results.result,
                       let pruned = current.removingFiles(matching: succeeded.map { ($0.item.source.id, $0.item.source.store, $0.item.id) }) {
                        if let snapshot = self.results.snapshot {
                            self.results.refresh(snapshot.replacingFilePresentation(pruned), applyingAvailabilityImmediately: true)
                        } else {
                            self.results.refresh(pruned, applyingAvailabilityImmediately: true)
                        }
                    }
                    self.quickLook.refresh()
                    if self.selectedURL == nil { self.quickLook.close() }
                }
                if failedCount == 0 {
                    if succeeded.count == 1 {
                        self.footer.showToast(.trashed, value: succeeded[0].item.name)
                    } else {
                        self.footer.showToast(.trashedItems, value: Presentation.countText(succeeded.count))
                    }
                } else {
                    NSSound.beep()
                    self.footer.warning = true
                    if succeeded.isEmpty {
                        self.footer.text = targets.count == 1
                            ? L10n.text("trash.failedSingle", targets[0].item.name)
                            : L10n.text("trash.failed", Presentation.countText(failedCount))
                    } else {
                        self.footer.text = L10n.text("trash.partialFailed", Presentation.countText(succeeded.count), Presentation.countText(failedCount))
                    }
                }
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
    }
    private func performAdditional(_ item: AdditionalSearchItem, kind: AdditionalSearchAction.Kind) {
        guard resultIsCurrent, stateView == nil, additionalSearchProvider?.isEnabled == true,
              additionalSearchProvider?.availableItems(from: [item]).contains(where: { $0.id == item.id }) == true,
              let action = item.actions.first(where: { $0.kind == kind }) else { return }
        let perform = { [weak self] in
            guard let self, self.results.selectedAdditional?.id == item.id, self.additionalSearchProvider?.isEnabled == true,
                  self.additionalSearchProvider?.availableItems(from: [item]).contains(where: { $0.id == item.id }) == true else { return }
            self.runAdditional(action)
        }
        if kind == .open { results.pressOpen(perform) } else { perform() }
    }
    private func runAdditional(_ action: AdditionalSearchAction) {
        guard additionalSearchProvider?.isEnabled == true, resultIsCurrent else { return }
        action.perform { [weak self] success in
            guard let self else { return }
            if success { if action.kind == .open { self.hidePanel?() } }
            else { self.footer.warning = true; self.footer.text = L10n.text("search.actionFailed") }
        }
    }
    private struct AdditionalMenuSelection {
        let itemID: String
        let kind: AdditionalSearchAction.Kind
    }
    @objc private func additionalContextAction(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? AdditionalMenuSelection,
              let selected = results.selectedAdditional, selected.id == choice.itemID else { return }
        performAdditional(selected, kind: choice.kind)
    }
    private func contextMenu() -> NSMenu {
        let menu = NSMenu(); menu.delegate = self; menu.autoenablesItems = false
        guard resultIsCurrent else { return menu }
        if results.selectedCount <= 1, let selected = results.selectedAdditional {
            guard resultIsCurrent, additionalSearchProvider?.availableItems(from: [selected]).contains(where: { $0.id == selected.id }) == true else { return menu }
            for action in selected.actions {
                let item = NSMenuItem(title: action.title, action: #selector(additionalContextAction(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = AdditionalMenuSelection(itemID: selected.id, kind: action.kind); menu.addItem(item)
            }
            return menu
        }
        if results.selectedCount == 1, let row = results.selectedLauncherRow, results.selectedItem == nil {
            var actions: [(String, Int)] = [("hint.open", 0), ("launcher.copy", 4)]
            if case .clipboard(let entry) = row {
                actions = [("clipboard.paste", 0), ("launcher.copy", 4), ("hint.preview", 2)]
                if entry.filePaths != nil { actions += [("hint.reveal", 1), ("clipboard.copyPaths", 8)] }
                if entry.image != nil { actions += [("capture.action.edit", 9), ("capture.action.ocr", 10), ("capture.action.pin", 11)] }
                actions.append(("clipboard.delete", 7))
            }
            if case .enableClipboard = row { actions = [("clipboard.enable", 0)] }
            if case .action(let action) = row { actions = [("capture.action." + action.rawValue, 0)] }
            if case .currency(let query, let lookup) = row {
                guard resultIsCurrent, currentCurrencyQuery == query else { return menu }
                switch lookup {
                case .ready: actions = [("launcher.copy", 4)]
                case .unavailable: actions = [("currency.retry", 0)]
                case .loading: actions = []
                }
            }
            for (key, tag) in actions {
                let item = NSMenuItem(title: L10n.text(key), action: #selector(contextAction(_:)), keyEquivalent: "")
                item.target = self; item.tag = tag; menu.addItem(item)
            }
            return menu
        }
        let items = results.selectedItems
        let count = items.count
        let anyOnline = items.contains(where: { $0.source.isOnline })
        let countText = Presentation.countText(count)
        let definitions: [(tag: Int, title: String, key: String, modifiers: NSEvent.ModifierFlags, enabled: Bool)] = [
            (0, count > 1 ? L10n.text("ctx.openItems", countText) : L10n.text("ctx.open"), "", [], anyOnline),
            (1, L10n.text("ctx.reveal"), "", [], anyOnline),
            (2, L10n.text("ctx.preview"), "", [], anyOnline),
            (-1, "-", "", [], false),
            (3, count > 1 ? L10n.text("ctx.copyFiles", countText) : L10n.text("ctx.copyFile"), "c", .command, anyOnline),
            (4, count > 1 ? L10n.text("ctx.copyPaths", countText) : L10n.text("ctx.copyPath"), "c", [.command, .option], count > 0),
            (5, count > 1 ? L10n.text("ctx.copyNames", countText) : L10n.text("ctx.copyName"), "c", [.command, .shift], count > 0),
            (-1, "-", "", [], false),
            (7, count > 1 ? L10n.text("ctx.trashItems", countText) : L10n.text("ctx.trash"), "", [], anyOnline)
        ]
        for def in definitions {
            if def.tag < 0 { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: def.title, action: #selector(contextAction(_:)), keyEquivalent: def.key)
            item.keyEquivalentModifierMask = def.modifiers
            item.target = self; item.tag = def.tag; item.isEnabled = def.enabled
            menu.addItem(item)
        }
        if count == 1, results.selectedCount == 1, let folder = items.first, folder.kind == 1 {
            let item = NSMenuItem(title: L10n.text("ctx.searchInFolder"), action: #selector(searchInFolderAction(_:)), keyEquivalent: "")
            item.target = self; item.isEnabled = folder.source.isOnline && !folder.path.contains("\"")
            menu.insertItem(item, at: 2)
        }
        return menu
    }
    @objc private func searchInFolderAction(_ sender: NSMenuItem) { searchInSelectedFolder() }
    private func searchInSelectedFolder() {
        guard stateView == nil, resultIsCurrent, results.selectedCount == 1, !searchField.editor.hasMarkedText(),
              let item = results.selectedItem, item.kind == 1, !item.path.contains("\""), !onlineSelectedItems().isEmpty else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory), isDirectory.boolValue else { NSSound.beep(); return }
        recordCurrentQuery()
        requestedScope = .files
        let folderPath = item.path.hasSuffix("/") ? item.path : item.path + "/"
        searchField.text = "path:\"\(folderPath)\""
        setBrowsing(false); searchField.focus(selectAll: true); startSearch()
    }
    private func refreshRecentQueries() {
        searchField.hasRecentQueries = !snapshot && scopes.scope != .clipboard && !recentQueries.entries.isEmpty
    }
    private func recordCurrentQuery() {
        guard !snapshot, recentQueries.isEnabled, scopes.scope != .clipboard, !searchField.editor.hasMarkedText() else { return }
        if case .clipboard? = results.selectedLauncherRow { return }
        let query = searchField.text
        guard query != clipboardQuery, query != clearedRecentQuery else { return }
        recentQueries.add(query)
        refreshRecentQueries()
    }
    private func showRecentQueries() {
        guard searchField.hasRecentQueries, !searchField.editor.hasMarkedText() else { return }
        recentMenu().popUp(positioning: nil, at: NSPoint(x: searchField.bounds.width - 72, y: searchField.bounds.maxY), in: searchField)
    }
    func recentMenu() -> NSMenu {
        let menu = NSMenu(); menu.delegate = self
        guard !snapshot, scopes.scope != .clipboard else { return menu }
        let entries = recentQueries.entries
        guard !entries.isEmpty else { return menu }
        for query in entries {
            let item = NSMenuItem(title: query, action: #selector(reuseRecentQuery(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = query; menu.addItem(item)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: L10n.text("search.clearRecentQueries"), action: #selector(clearRecentQueries(_:)), keyEquivalent: "")
        clear.target = self; menu.addItem(clear)
        return menu
    }
    @objc private func reuseRecentQuery(_ item: NSMenuItem) {
        guard !snapshot, scopes.scope != .clipboard, !searchField.editor.hasMarkedText(),
              let query = item.representedObject as? String, recentQueries.entries.contains(query) else { return }
        recentQueries.add(query)
        requestedScope = .all
        searchField.text = query; setBrowsing(false); searchField.focus(selectAll: true); startSearch()
    }
    @objc private func clearRecentQueries(_ item: NSMenuItem) {
        guard !snapshot else { return }
        recentQueries.clear()
        clearedRecentQuery = searchField.text
        refreshRecentQueries()
    }
    @objc private func contextAction(_ item: NSMenuItem) {
        switch item.tag {
        case 0: openSelected(); case 1: revealSelected(); case 2: previewSelected()
        case 3: copyFiles()
        case 4:
            if results.selectedCount == 1, results.selectedLauncherRow != nil, results.selectedItem == nil {
                copyFiles()
            } else { copyPaths() }
        case 5: copyNames()
        case 7: trashSelected()
        case 8:
            guard resultIsCurrent, case .clipboard(let entry)? = results.selectedLauncherRow else { return }
            copyText(entry.text)
        case 9, 10, 11:
            guard resultIsCurrent, case .clipboard(let entry)? = results.selectedLauncherRow, let image = entry.image else { return }
            onEditClipboardImage?(image, item.tag == 10 ? .ocr : item.tag == 11 ? .pin : .edit)
        default: break
        }
    }
    private func invalidateClipboardCopy() {
        clipboardActionGeneration += 1
        pendingClipboardID = nil
        clipboard.cancelCopy()
    }
    private func pasteClipboardEntry(_ entry: ClipboardEntry) {
        copyClipboardEntry(entry) { [weak self] in
            guard let self, let token = self.clipboard.latestCopyToken else { return }
            self.pasteController.pasteCurrentClipboard(isClipboardCurrent: { [weak self] in
                self?.clipboard.isClipboardCurrent(token) == true
            }, hidePanel: { [weak self] completion in
                guard let panel = self?.view.window as? SearchPanel else { self?.hidePanel?(); completion(); return }
                panel.hide(source: .interaction, completion: completion)
            }, completion: { [weak self] outcome in
                guard let self else { return }
                let message: String
                switch outcome {
                case .sent, .cancelled: return
                case .copiedOnly: message = "clipboard.copiedOnly"
                case .permissionRequired: message = "clipboard.pastePermission"
                case .clipboardChanged: message = "clipboard.changed"
                }
                (self.view.window as? SearchPanel)?.show(source: .interaction)
                self.footer.showMessage(L10n.text(message))
            })
        }
    }
    private func copyClipboardEntry(_ entry: ClipboardEntry, completion: @escaping () -> Void) {
        invalidateClipboardCopy()
        let generation = clipboardActionGeneration
        let query = searchField.text, scope = scopes.scope
        pendingClipboardID = entry.id
        if entry.filePaths != nil { footer.showMessage(L10n.text("clipboard.checkingFiles")) }
        else if entry.image != nil { footer.showMessage(L10n.text("clipboard.preparingImage")) }
        clipboard.copy(entry, isCurrent: { [weak self] in
            guard let self, self.clipboardActionGeneration == generation, self.stateView == nil,
                  self.searchField.text == query, self.scopes.scope == scope, self.resultIsCurrent,
                  case .clipboard(let selected)? = self.results.selectedLauncherRow,
                  selected.id == entry.id, selected.content == entry.content else { return false }
            if let window = self.view.window {
                return window.isVisible && window.isKeyWindow && (window as? SearchPanel)?.hiding != true
            }
            return true
        }, completion: { [weak self] outcome in
            guard let self, self.clipboardActionGeneration == generation else { return }
            self.pendingClipboardID = nil
            switch outcome {
            case .copied: completion()
            case .failed: self.footer.showMessage(self.clipboard.error ?? L10n.text("clipboard.failure.copyFailed")); NSSound.beep()
            case .cancelled: self.refreshClipboardStatus()
            }
        })
    }
    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        footer.showMessage(L10n.text("clipboard.copied"))
    }
    private func previewSelected() {
        guard stateView == nil, resultIsCurrent else { return }
        guard results.selectedCount == 1, case .clipboard(let entry)? = results.selectedLauncherRow else {
            if !onlineSelectedItems().isEmpty { recordCurrentQuery(); quickLook.toggle() }
            return
        }
        if clipboardPreview?.isVisible == true { clipboardPreview?.close(); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 380), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = entry.filePaths == nil && entry.image == nil ? L10n.text("scope.clipboard") : entry.displayTitle
        panel.isReleasedWhenClosed = false; panel.level = .floating
        if let image = entry.image {
            let preview = NSImageView(frame: panel.contentView!.bounds.insetBy(dx: 16, dy: 16))
            preview.autoresizingMask = [.width, .height]; preview.imageScaling = .scaleProportionallyUpOrDown
            preview.setAccessibilityLabel(entry.displayTitle)
            panel.contentView!.addSubview(preview)
            clipboardImageIcons.clipboardImage(image, maximumSize: 1600) { [weak preview] rendered in preview?.image = rendered }
            panel.center(); panel.orderFrontRegardless(); clipboardPreview = panel; return
        }
        let scroll = NSScrollView(frame: panel.contentView!.bounds); scroll.autoresizingMask = [.width, .height]; scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds); text.isEditable = false; text.string = entry.text; text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.textContainerInset = NSSize(width: 16, height: 16); text.autoresizingMask = [.width]; scroll.documentView = text
        panel.contentView = scroll; panel.center(); panel.orderFrontRegardless(); clipboardPreview = panel
    }
    func panelWillHide() { recordCurrentQuery() }
    func panelDidHide() {
        hiddenAt = clock()
        additionalSearchProvider?.visibilityChanged(false)
        supplementaryProvider?.userActivity(visible: false, typing: false)
        invalidateClipboardCopy(); quickLook.close(); clipboardPreview?.close()
    }
    func menuWillOpen(_ menu: NSMenu) { menuTracking = true }
    func menuDidClose(_ menu: NSMenu) { menuTracking = false; hideIfInactive() }
    private func hideIfInactive() {
        if view.window?.isKeyWindow == false && !quickLook.isVisible && clipboardPreview?.isVisible != true && !menuTracking && !dragging { hidePanel?() }
    }
    func windowDidResignKey(_ notification: Notification) {
        // Quick Look visibility settles after the key-window transition.
        DispatchQueue.main.async { [weak self] in self?.hideIfInactive() }
    }
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        (client as? NSTextField) === searchField.input ? searchField.editor : nil
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { !(quickLook.selectedURLs?().isEmpty ?? (selectedURL == nil)) }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { quickLook.begin(panel) }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { quickLook.end(panel) }
}
