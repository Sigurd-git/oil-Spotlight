import Foundation
import OilFindCore

enum SearchScope: String, CaseIterable {
    case all, apps, files, settings, clipboard
    var title: String { L10n.text("scope." + rawValue) }
}

struct AllResultsOrder: Equatable {
    private static let key = "allResultsOrder"
    private static let defaultScopes: [SearchScope] = [.apps, .files, .settings, .clipboard]
    static let defaultOrder = AllResultsOrder(defaultScopes)
    let scopes: [SearchScope]

    init(_ scopes: [SearchScope]) {
        var remaining = Self.defaultScopes
        let validScopes = scopes.filter { scope in
            guard let index = remaining.firstIndex(of: scope) else { return false }
            remaining.remove(at: index)
            return true
        }
        self.scopes = validScopes + remaining
    }

    static func read(from defaults: UserDefaults) -> AllResultsOrder {
        AllResultsOrder((defaults.stringArray(forKey: key) ?? []).compactMap(SearchScope.init(rawValue:)))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(scopes.map(\.rawValue), forKey: Self.key)
    }
}

enum LauncherRow {
    case file(ResultItem), app(LauncherApp), setting(SystemSetting), clipboard(ClipboardEntry)
    case answer(ToolAnswer), currency(CurrencyQuery, CurrencyLookup), url(URL), web(String, URL), enableClipboard
    case action(CaptureAction)
    case additional(AdditionalSearchItem)

    var identity: String {
        switch self {
        case .file(let item): return "file:" + item.path
        case .app(let app): return "file:" + app.path
        case .setting(let setting): return "setting:" + setting.id
        case .clipboard(let entry): return "clip:" + entry.id.uuidString
        case .answer(let answer): return "answer:" + answer.expression
        case .currency(let query, _): return "currency:" + query.expression
        case .url(let url): return "url:" + url.absoluteString
        case .web(let query, _): return "web:" + query
        case .enableClipboard: return "enableClipboard"
        case .action(let action): return "capture:" + action.rawValue
        case .additional(let item): return "additional:" + item.id
        }
    }
    var title: String {
        switch self {
        case .file(let item): return item.name
        case .app(let app): return app.name
        case .setting(let setting): return setting.name
        case .clipboard(let entry): return entry.displayTitle
        case .answer(let answer): return answer.value
        case .currency(_, let lookup):
            switch lookup {
            case .ready(let quote): return quote.value
            case .loading: return L10n.text("currency.loading")
            case .unavailable: return L10n.text("currency.unavailable")
            }
        case .url(let url): return url.absoluteString
        case .web(let query, _): return L10n.text("launcher.web", query)
        case .enableClipboard: return L10n.text("clipboard.enable")
        case .action(let action): return action.title
        case .additional(let item): return item.title
        }
    }
    var subtitle: String {
        switch self {
        case .file(let item): return Presentation.abbreviate(path: item.parentPath, home: NSHomeDirectory())
        case .app(let app): return Presentation.abbreviate(path: app.path, home: NSHomeDirectory())
        case .setting(let setting): return setting.subtitle
        case .clipboard(let entry):
            return [entry.locationSummary, entry.sourceName, Presentation.dateText(entry.copiedAt, now: Date(), calendar: .current, chinese: L10n.chinese)].compactMap { $0 }.joined(separator: " · ")
        case .answer(let answer): return answer.detail
        case .currency(let query, let lookup):
            let detail: String
            switch lookup {
            case .ready(let quote):
                detail = (query.source == query.target ? L10n.text("currency.same") : L10n.text("currency.reference", quote.date)) +
                    (quote.isStale ? " · " + L10n.text("currency.stale") : quote.isCached ? " · " + L10n.text("currency.cached") : "")
            case .loading: detail = L10n.text("currency.loadingHint")
            case .unavailable: detail = L10n.text("currency.unavailableHint")
            }
            return query.expression + " · " + detail
        case .url: return L10n.text("launcher.openURL")
        case .web: return L10n.text("launcher.webHint")
        case .enableClipboard: return L10n.text("clipboard.enableHint")
        case .action: return L10n.text("capture.action.hint")
        case .additional(let item): return item.detail + " · " + item.location
        }
    }
    var symbol: String {
        switch self {
        case .file: return "doc"
        case .app: return "app"
        case .setting(let setting): return setting.symbol
        case .clipboard(let entry): return entry.image != nil ? "photo" : entry.filePaths == nil ? "doc.on.clipboard" : "doc.on.doc"
        case .answer: return "equal.square"
        case .currency: return "banknote"
        case .url: return "link"
        case .web: return "globe"
        case .enableClipboard: return "clipboard"
        case .action(let action): return action.symbol
        case .additional: return "bubble.left.and.bubble.right"
        }
    }
}

// The ordered source groups wrap the engine's compact file results.
final class SearchSnapshot {
    let raw: String, scope: SearchScope, filePresentation: SearchPresentation?
    var fileResult: SearchResult? { filePresentation?.single }
    let leading: [LauncherRow], trailing: [LauncherRow], removedOffsets: [Int]
    let filesPending: Bool
    var count: Int { leading.count + (filePresentation?.count ?? 0) - removedOffsets.count + trailing.count }
    convenience init(raw: String, scope: SearchScope, fileResult: SearchResult? = nil, leading: [LauncherRow] = [],
         trailing: [LauncherRow] = [], removedOffsets: [Int] = [], filesPending: Bool = false) {
        self.init(raw: raw, scope: scope, filePresentation: fileResult.map(SearchPresentation.init), leading: leading,
                  trailing: trailing, removedOffsets: removedOffsets, filesPending: filesPending)
    }
    init(raw: String, scope: SearchScope, filePresentation: SearchPresentation?, leading: [LauncherRow] = [],
         trailing: [LauncherRow] = [], removedOffsets: [Int] = [], filesPending: Bool = false) {
        self.raw = raw; self.scope = scope; self.filePresentation = filePresentation; self.leading = leading; self.trailing = trailing
        self.removedOffsets = removedOffsets.sorted(); self.filesPending = filesPending
    }
    func replacingFilePresentation(_ file: SearchPresentation?) -> SearchSnapshot {
        let rows = [leading, trailing].lazy.flatMap { $0 }
        let appPaths = Set(rows.compactMap { row -> String? in
            if case .app(let app) = row { return app.path }
            return nil
        })
        return SearchSnapshot(raw: raw, scope: scope, filePresentation: file, leading: leading, trailing: trailing,
                              removedOffsets: SearchCoordinator.duplicateOffsets(file, appPaths: appPaths), filesPending: filesPending)
    }
    static func fileItem(_ result: SearchResult, offset: Int) -> ResultItem? {
        fileItem(SearchPresentation(result), offset: offset)
    }
    static func fileItem(_ result: SearchPresentation, offset: Int) -> ResultItem? {
        guard let hit = result.row(offset) else { return nil }
        let store = hit.source.store, id = hit.id
        return store.read {
            guard Int(id) < store.count, store.isLive(id) else { return nil }
            let name = store.name(id), parent = store.parentPath(id)
            return ResultItem(detail: result.detail(at: offset), id: id, source: hit.source, name: name, parentPath: parent, path: parent == "/" ? "/" + name : parent + "/" + name,
                              size: store.size(id), modified: store.modified(id), flags: store.flags[Int(id)], kind: store.kind[Int(id)])
        }
    }
    func row(at position: Int) -> LauncherRow? {
        guard position >= 0, position < count else { return nil }
        if position < leading.count {
            if case .file(let item) = leading[position] { return Self.currentFileItem(item).map(LauncherRow.file) }
            return leading[position]
        }
        let offset = position - leading.count, fileCount = (filePresentation?.count ?? 0) - removedOffsets.count
        if offset < fileCount, let filePresentation {
            var original = offset
            for removed in removedOffsets where removed <= original { original += 1 }
            if let item = filePresentation.additional(at: original) { return .additional(item) }
            return Self.fileItem(filePresentation, offset: original).map(LauncherRow.file)
        }
        return trailing[offset - fileCount]
    }
    static func currentFileItem(_ item: ResultItem) -> ResultItem? {
        let store = item.source.store, id = item.id
        return store.read {
            guard Int(id) < store.count, store.isLive(id) else { return nil }
            let name = store.name(id), parent = store.parentPath(id)
            return ResultItem(detail: item.detail, id: id, source: item.source, name: name, parentPath: parent,
                              path: parent == "/" ? "/" + name : parent + "/" + name,
                              size: store.size(id), modified: store.modified(id), flags: store.flags[Int(id)], kind: store.kind[Int(id)])
        }
    }
    func position(of identity: String, fileID: UInt32? = nil, store: IndexStore? = nil, sourceID: String? = nil) -> Int? {
        if let index = leading.firstIndex(where: { $0.identity == identity }) { return index }
        if identity.hasPrefix("additional:"), let offset = filePresentation?.index(additionalID: String(identity.dropFirst(11))),
           !removedOffsets.contains(offset) {
            return leading.count + offset - removedOffsets.filter { $0 < offset }.count
        }
        if let filePresentation, identity.hasPrefix("file:") {
            let path = String(identity.dropFirst(5))
            let candidates = sourceID.map { id in filePresentation.sources.filter { $0.id == id } } ?? filePresentation.sources
            for source in candidates {
                let resolvedID: UInt32?
                if store === source.store, let fileID { resolvedID = fileID }
                else { resolvedID = source.store.read { source.store.hashReady ? source.store.resolve(path: path) : nil } }
                guard let resolvedID else { continue }
                if let offset = filePresentation.index(sourceID: source.id, store: store ?? source.store,
                                                       id: resolvedID, path: path), !removedOffsets.contains(offset) {
                    return leading.count + offset - removedOffsets.filter { $0 < offset }.count
                }
            }
        }
        if let index = trailing.firstIndex(where: { $0.identity == identity }) {
            return leading.count + (filePresentation?.count ?? 0) - removedOffsets.count + index
        }
        return nil
    }
}

enum SearchRoute {
    static func effectiveScope(_ raw: String, requested: SearchScope, composing: Bool = false) -> SearchScope {
        guard requested == .all, !composing else { return requested }
        if LauncherTools.url(raw) != nil || LauncherTools.evaluate(raw) != nil || LauncherTools.explicitWebQuery(raw) != nil { return .all }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("/") || text.hasPrefix("~/") || text.hasPrefix("./") || text.hasPrefix("file://") { return .files }
        let tokens = text.split(whereSeparator: { $0.isWhitespace || $0 == "|" })
        let prefixes = ["kind:", "ext:", "noext:", "file:", "folder:", "size:", "dm:", "regex:", "path:", "case:"]
        if tokens.contains(where: { token in
            let word = token.hasPrefix("!") ? String(token.dropFirst()) : String(token)
            return prefixes.contains(where: { word.lowercased().hasPrefix($0) }) || word.contains("*") || word.contains("?") || word.contains("/")
        }) { return .files }
        return .all
    }
}

private final class SupplementarySearchBox { var hits: [SupplementaryHit] = [] }
private final class AdditionalSearchBox { var items: [AdditionalSearchItem] = []; var failed = false; var elapsedMs: Double = 0 }

final class SearchCoordinator {
    private let fileQueue: DispatchQueue, sourceQueue: DispatchQueue
    private let supplementQueue = DispatchQueue(label: "com.oiloil.find.supplement", qos: .userInteractive)
    private let additionalQueue = DispatchQueue(label: "com.oiloil.find.additional", qos: .userInitiated)
    private let lock = NSLock(), cache = SearchCache()
    private var generation = 0, fileRequest = 0, sourceRequest = 0
    private var raw = "", scope = SearchScope.all, options = SearchOptions()
    private var allResultsOrder = AllResultsOrder.defaultOrder
    private var sources: [SearchSource] = [], supplementaryProvider: SupplementarySearchProvider?
    private var additionalProvider: AdditionalSearchProvider?, additionalOnly = false
    private(set) var additionalSearchFailed = false
    private(set) var additionalPending = false { didSet { if additionalPending != oldValue { onProgressChange?() } } }
    var onProgressChange: (() -> Void)?
    private var sourceCaches: [String: SearchCache] = [:], cacheStores: [String: ObjectIdentifier] = [:]
    private var editingRange: NSRange?, composing = false
    private var fileResult: SearchPresentation?, previousFile: SearchPresentation?, extras: [LauncherRow] = [], tail: [LauncherRow] = []
    private var filesPending = false, delivered = false
    var onUpdate: ((SearchSnapshot, Bool) -> Void)?
    init(fileQueue: DispatchQueue = DispatchQueue(label: "com.oiloil.find.search", qos: .userInteractive),
         sourceQueue: DispatchQueue = DispatchQueue(label: "com.oiloil.find.sources", qos: .userInitiated)) {
        self.fileQueue = fileQueue; self.sourceQueue = sourceQueue
    }
    private func isCurrent(_ token: Int, request: Int, file: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == token && (file ? fileRequest : sourceRequest) == request
    }
    func cancelFiles() { lock.lock(); fileRequest += 1; lock.unlock() }
    func pruneAdditional(using provider: AdditionalSearchProvider) {
        cancelFiles()
        if let filtered = fileResult?.removingUnavailableAdditionalItems(using: provider, options: options) { fileResult = filtered }
        if let filtered = previousFile?.removingUnavailableAdditionalItems(using: provider, options: options) { previousFile = filtered }
    }
    func refreshAdditional(_ provider: AdditionalSearchProvider?, sources: [SearchSource]) {
        additionalProvider = provider
        refreshFiles(sources: sources)
    }
    func search(raw: String, scope: SearchScope, options: SearchOptions, store: IndexStore?, editingRange: NSRange?, composing: Bool,
                apps: [LauncherApp], clipboard: [ClipboardEntry], clipboardEnabled: Bool,
                calculator: Bool, web: Bool, engine: WebSearchEngine, sources: [SearchSource]? = nil, supplementaryProvider: SupplementarySearchProvider? = nil,
                currency: LauncherRow? = nil, additionalProvider: AdditionalSearchProvider? = nil, additionalOnly: Bool = false,
                allResultsOrder: AllResultsOrder = .defaultOrder, displayedFile: SearchPresentation? = nil) {
        lock.lock(); generation += 1; lock.unlock()
        self.raw = raw; self.scope = scope; self.options = options; self.sources = sources ?? Self.primarySource(store); self.supplementaryProvider = supplementaryProvider; self.editingRange = editingRange; self.composing = composing
        self.additionalProvider = additionalProvider; self.additionalOnly = additionalOnly; additionalSearchFailed = false
        self.allResultsOrder = allResultsOrder
        previousFile = fileResult ?? previousFile; fileResult = displayedFile; additionalPending = false; extras = []; tail = []; delivered = false
        filesPending = (scope == .files || scope == .all) && !self.sources.isEmpty
        refreshFiles(sources: self.sources)
        refreshSources(apps: apps, clipboard: clipboard, clipboardEnabled: clipboardEnabled, calculator: calculator, web: web, engine: engine, currency: currency)
    }
    private static func primarySource(_ store: IndexStore?) -> [SearchSource] {
        store.map { [SearchSource(id: "startup", displayName: "", isOnline: true, store: $0)] } ?? []
    }
    func refreshFiles(store: IndexStore?) { refreshFiles(sources: Self.primarySource(store)) }
    func refreshFiles(sources: [SearchSource]) {
        guard scope == .all || scope == .files else { return }
        let sources = additionalOnly ? [] : sources
        self.sources = sources
        lock.lock(); fileRequest += 1; let request = fileRequest, token = generation; lock.unlock()
        let store = sources.first?.store
        let raw = self.raw, options = self.options, range = editingRange, composing = self.composing
        let additionalOnly = self.additionalOnly
        let previous = fileResult ?? previousFile
        let query = Query.parse(raw, store: store, editingRange: range, isComposing: composing, pathExists: { path in
            if sources.contains(where: { source in source.store.read { source.store.containsPath(path) } }) { return true }
            return FileManager.default.fileExists(atPath: path)
        })
        let cancelled = { [weak self] in self?.isCurrent(token, request: request, file: true) != true }
        let initialVersions = Dictionary(uniqueKeysWithValues: sources.map { source in (source.id, source.store.read { source.store.version }) })
        let supplementary = !sources.isEmpty && supplementaryProvider?.isEnabled == true
            ? supplementaryProvider?.prepareSearch(query, options: options, sources: sources, isCancelled: cancelled) : nil
        let additional = !composing && (additionalOnly || options.kind == nil) && additionalProvider?.isEnabled == true
            ? additionalProvider?.prepareSearch(query, isCancelled: cancelled) : nil
        guard !sources.isEmpty || additional != nil else {
            fileResult = nil; previousFile = nil; filesPending = false; additionalPending = false
            if scope == .files || delivered { publish() }
            return
        }
        let hasSupplementaryWork = supplementary != nil || additional != nil
        // A source refresh for the active query can keep the merged rows while it reads.
        // A new query or a changed file index still gets its fast file-only result.
        let keepPublishedRows = hasSupplementaryWork && (scope == .all || (fileResult?.hasSupplements == true && supplementary != nil)
            || (fileResult?.hasAdditional == true && additional != nil))
            && fileResult?.sources.count == sources.count && fileResult?.isCurrent(sources) == true
        additionalPending = additional != nil && fileResult == nil
        let group = DispatchGroup(), box = SupplementarySearchBox()
        let additionalBox = AdditionalSearchBox()
        if let supplementary {
            group.enter()
            supplementQueue.async { box.hits = supplementary(); group.leave() }
        }
        if let additional {
            group.enter()
            additionalQueue.async {
                let began = CFAbsoluteTimeGetCurrent()
                do { additionalBox.items = try additional() } catch { additionalBox.failed = true }
                additionalBox.elapsedMs = (CFAbsoluteTimeGetCurrent() - began) * 1000
                group.leave()
            }
        }
        filesPending = !keepPublishedRows
        fileQueue.async { [weak self] in
            guard let self, !cancelled() else { return }
            let found: SearchPresentation
            if sources.isEmpty { found = SearchPresentation(query: query, options: options, additionalOnly: additionalOnly) }
            else if sources.count == 1 && sources[0].id == "startup", let store {
                if previous?.single?.store !== store { self.cache.removeAll() }
                guard let result = self.cache.lookup(query: query, options: options, store: store)
                    ?? Searcher.search(query, options: options, in: store, previous: previous?.single, isCancelled: cancelled), !cancelled() else { return }
                self.cache.insert(result); found = SearchPresentation(result)
            } else {
                self.sourceCaches = self.sourceCaches.filter { key, _ in sources.contains { $0.id == key } }
                self.cacheStores = self.cacheStores.filter { key, _ in sources.contains { $0.id == key } }
                for source in sources {
                    let identity = ObjectIdentifier(source.store)
                    if self.cacheStores[source.id] != identity {
                        self.sourceCaches[source.id] = SearchCache(); self.cacheStores[source.id] = identity
                    }
                }
                guard let result = MultiSearcher.search(query, options: options, in: sources, previous: previous?.multiple,
                                                       caches: self.sourceCaches, isCancelled: cancelled), !cancelled() else { return }
                found = SearchPresentation(result)
            }
            if !keepPublishedRows {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !cancelled(), found.isCurrent(self.sources) else { return }
                    let visible = additional != nil && previous?.query.raw == query.raw
                        ? found.including(previous?.additionalResults ?? [], options: options) : found
                    self.fileResult = visible; self.previousFile = visible
                    self.filesPending = hasSupplementaryWork; self.publish()
                }
            }
            if hasSupplementaryWork {
                group.notify(queue: self.fileQueue) { [weak self] in
                    guard let self, !cancelled() else { return }
                    if let supplementary, !found.matchesVersions(initialVersions) {
                        box.hits = supplementary()
                        guard !cancelled() else { return }
                    }
                    let files = box.hits.isEmpty ? found : found.supplement(box.hits, options: options)
                    let items = additionalBox.failed && previous?.query.raw == query.raw ? previous?.additionalResults ?? [] : additionalBox.items
                    let combined = files.including(items, options: options, elapsedMs: additionalBox.elapsedMs)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !cancelled() else { return }
                        self.additionalPending = false
                        guard combined.isCurrent(self.sources) else { return }
                        self.additionalSearchFailed = additionalBox.failed
                        self.fileResult = combined; self.previousFile = combined; self.filesPending = false; self.publish()
                    }
                }
            }
        }
    }
    func refreshSources(apps: [LauncherApp], clipboard: [ClipboardEntry], clipboardEnabled: Bool, calculator: Bool, web: Bool, engine: WebSearchEngine,
                        currency: LauncherRow? = nil) {
        lock.lock(); sourceRequest += 1; let request = sourceRequest, token = generation; lock.unlock()
        let raw = self.raw, scope = self.scope, composing = self.composing
        sourceQueue.async { [weak self] in
            guard let self, self.isCurrent(token, request: request, file: false) else { return }
            let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            var extra: [LauncherRow] = [], tail: [LauncherRow] = []
            if clipboardEnabled && (scope == .clipboard || scope == .all && !query.isEmpty && !composing) {
                let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
                extra = clipboard.filter { $0.matches(words: words) }.map(LauncherRow.clipboard)
            }
            if scope == .clipboard {
                if !clipboardEnabled { extra = [.enableClipboard] }
            } else if scope != .files {
                if scope == .all || scope == .apps {
                    let found = apps.compactMap { app -> (LauncherApp, Int)? in
                        guard let rank = query.isEmpty ? 0 : LauncherMatch.rank(query, in: [app.name] + app.aliases) else { return nil }
                        return (app, rank)
                    }.sorted {
                        if $0.1 != $1.1 { return $0.1 < $1.1 }
                        if $0.0.lastLaunched != $1.0.lastLaunched { return ($0.0.lastLaunched ?? .distantPast) > ($1.0.lastLaunched ?? .distantPast) }
                        return $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending
                    }
                    extra += (scope == .all && query.isEmpty ? Array(found.prefix(8)) : found).map { .app($0.0) }
                }
                if scope == .settings || scope == .all && !query.isEmpty { extra += SystemSettingsCatalog.search(query).map(LauncherRow.setting) }
                if scope == .all && !composing {
                    extra += CaptureAction.search(query).map(LauncherRow.action)
                    if calculator, let answer = LauncherTools.evaluate(query) { extra.insert(.answer(answer), at: 0) }
                    if let currency, case .currency(let request, _) = currency, request.expression == query { extra.insert(currency, at: 0) }
                    if let url = LauncherTools.url(query) { extra.insert(.url(url), at: 0) }
                    if web && !query.isEmpty {
                        let search = LauncherTools.explicitWebQuery(query) ?? query
                        if LauncherTools.explicitWebQuery(query) != nil { extra = [.web(search, engine.url(for: search))] }
                        else { tail = [.web(search, engine.url(for: search))] }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCurrent(token, request: request, file: false) else { return }
                self.extras = extra; self.tail = tail; self.publish()
            }
        }
    }
    private func publish() {
        let snapshot = Self.compose(raw: raw, scope: scope, filePresentation: fileResult, extras: extras, trailing: tail,
                                    filesPending: filesPending, allResultsOrder: allResultsOrder)
        onUpdate?(snapshot, delivered); delivered = true
    }
    static func compose(raw: String, scope: SearchScope, fileResult: SearchResult?, extras: [LauncherRow], trailing: [LauncherRow] = [],
                        filesPending: Bool = false, allResultsOrder: AllResultsOrder = .defaultOrder) -> SearchSnapshot {
        compose(raw: raw, scope: scope, filePresentation: fileResult.map(SearchPresentation.init), extras: extras, trailing: trailing,
                filesPending: filesPending, allResultsOrder: allResultsOrder)
    }
    static func compose(raw: String, scope: SearchScope, filePresentation: SearchPresentation?, extras: [LauncherRow], trailing: [LauncherRow] = [],
                        filesPending: Bool = false, allResultsOrder: AllResultsOrder = .defaultOrder) -> SearchSnapshot {
        guard scope == .all else { return SearchSnapshot(raw: raw, scope: scope, filePresentation: scope == .files ? filePresentation : nil, leading: extras, filesPending: filesPending) }
        var groups: [SearchScope: [LauncherRow]] = [:]
        var leading: [LauncherRow] = [], exactSettings: [LauncherRow] = [], afterFiles: [LauncherRow] = []
        var appPaths = Set<String>()
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = LauncherMatch.normalize(query)
        for row in extras {
            switch row {
            case .answer, .currency, .url, .web: leading.append(row)
            case .app(let app):
                if appPaths.insert(app.path).inserted { groups[.apps, default: []].append(row) }
            case .setting(let setting):
                if allResultsOrder == .defaultOrder && setting.matchesName(normalizedQuery) { exactSettings.append(row) }
                else { groups[.settings, default: []].append(row) }
            case .action(let action):
                if LauncherMatch.rank(raw, in: action.aliases) == 0 { leading.append(row) }
                else { groups[.settings, default: []].append(row) }
            case .clipboard: groups[.clipboard, default: []].append(row)
            default: break
            }
        }
        if query.isEmpty {
            leading = groups[.apps] ?? []
        } else {
            var passedFiles = false
            for source in allResultsOrder.scopes {
                if source == .files { leading += exactSettings; passedFiles = true; continue }
                guard let rows = groups[source] else { continue }
                if passedFiles { afterFiles += rows }
                else { leading += rows }
            }
        }
        return SearchSnapshot(raw: raw, scope: scope, filePresentation: filePresentation, leading: leading, trailing: afterFiles + trailing,
                              removedOffsets: duplicateOffsets(filePresentation, appPaths: appPaths), filesPending: filesPending)
    }
    fileprivate static func duplicateOffsets(_ filePresentation: SearchPresentation?, appPaths: Set<String>) -> [Int] {
        guard let filePresentation, !appPaths.isEmpty, filePresentation.count > 0 else { return [] }
        var idsBySource: [String: Set<UInt32>] = [:]
        for source in filePresentation.sources {
            let ids = source.store.read {
                source.store.hashReady ? Set(appPaths.compactMap { source.store.resolve(path: $0) }) : []
            }
            if !ids.isEmpty { idsBySource[source.id] = ids }
        }
        guard !idsBySource.isEmpty else { return [] }
        if let single = filePresentation.single, !filePresentation.hasSupplements, !filePresentation.hasAdditional {
            return compactPositions(of: idsBySource["startup"] ?? [], in: single.items)
        }
        if let multiple = filePresentation.multiple, !filePresentation.hasSupplements, !filePresentation.hasAdditional {
            let idsByIndex = multiple.sources.map { idsBySource[$0.id] ?? [] }
            return multiple.items.indices.filter { index in
                let hit = multiple.items[index]
                return idsByIndex[hit.sourceIndex].contains(hit.entryID)
            }
        }
        return (0..<filePresentation.count).filter { index in
            guard let hit = filePresentation.row(index) else { return false }
            return idsBySource[hit.source.id]?.contains(hit.id) == true
        }
    }
    private static func compactPositions(of targetIDs: Set<UInt32>, in items: [UInt32]) -> [Int] {
        guard !targetIDs.isEmpty else { return [] }
        if targetIDs.count > 8 { return items.indices.filter { targetIDs.contains(items[$0]) } }
        let ids = Array(targetIDs)
        if items.count < 256 { return ids.compactMap { items.firstIndex(of: $0) }.sorted() }
        // Compare all promoted IDs in one vectorized pass over the compact array.
        // Only matching blocks inspect individual lanes; no per-file allocations.
        let targets = ids.map { SIMD16<UInt32>(repeating: $0) }
        var positions = [Int?](repeating: nil, count: ids.count), remaining = ids.count
        items.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset + 16 <= buffer.count && remaining > 0 {
                let block = UnsafeRawPointer(base.advanced(by: offset)).loadUnaligned(as: SIMD16<UInt32>.self)
                var matches = block .== targets[0]
                for index in 1..<targets.count { matches .|= block .== targets[index] }
                if any(matches) {
                    for lane in 0..<16 where matches[lane] {
                        if let target = ids.firstIndex(of: block[lane]), positions[target] == nil {
                            positions[target] = offset + lane; remaining -= 1
                        }
                    }
                }
                offset += 16
            }
            while offset < buffer.count && remaining > 0 {
                if let target = ids.firstIndex(of: base[offset]), positions[target] == nil {
                    positions[target] = offset; remaining -= 1
                }
                offset += 1
            }
        }
        return positions.compactMap { $0 }.sorted()
    }
}
