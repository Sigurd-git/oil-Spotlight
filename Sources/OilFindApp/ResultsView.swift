import AppKit
import QuartzCore
import OilFindCore

struct ResultItem {
    let detail: SupplementaryHit?
    let id: UInt32
    let source: SearchSource
    let name: String, parentPath: String, path: String
    let size: UInt64, modified: Date, flags: UInt8, kind: UInt8
}

private final class ResultRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isEmphasized: Bool { get { true } set {} }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

final class ResultCell: NSTableCellView {
    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle { get { .normal } set {} }
    private let icon = NSImageView()
    private let nameLabel = Theme.label(13.5, .medium, .labelColor)
    private let detailLabel = Theme.label(11.5, .regular, .secondaryLabelColor)
    private let pathLabel = Theme.label(11.5, .regular, .secondaryLabelColor)
    private let dateLabel = Theme.label(11.5, .regular, .secondaryLabelColor)
    private let sizeLabel = Theme.label(11.5, .regular, .tertiaryLabelColor)
    private var configuration = 0
    private var displayingThumbnail = false
    private var renderedRow: LauncherRow?
    private var renderedHighlights: [NSRange]?
    override init(frame: NSRect) {
        super.init(frame: frame)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.lineBreakMode = .byClipping
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.imageAlignment = .alignCenter
        icon.wantsLayer = true
        dateLabel.alignment = .right; sizeLabel.alignment = .right
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        [icon, nameLabel, detailLabel, pathLabel, dateLabel, sizeLabel].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 26, y: 9, width: 32, height: 32)
        let width = max(0, bounds.width - 236)
        nameLabel.frame = NSRect(x: 70, y: 8, width: width, height: 18)
        let detailWidth = detailLabel.isHidden ? 0 : ceil(detailLabel.attributedStringValue.size().width)
        detailLabel.frame = NSRect(x: 70, y: 27, width: detailWidth, height: 15)
        pathLabel.frame = NSRect(x: 70 + detailWidth, y: 27, width: max(0, width - detailWidth), height: 15)
        dateLabel.frame = NSRect(x: bounds.width - 150, y: 9, width: 124, height: 16)
        sizeLabel.frame = NSRect(x: bounds.width - 150, y: 27, width: 124, height: 15)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateThumbnailStyle()
    }
    private func updateThumbnailStyle() {
        icon.layer?.cornerRadius = displayingThumbnail ? 3 : 0
        icon.layer?.masksToBounds = displayingThumbnail
        icon.layer?.borderWidth = displayingThumbnail ? 0.5 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            icon.layer?.borderColor = NSColor.separatorColor.cgColor
            icon.layer?.backgroundColor = (displayingThumbnail ? NSColor.quaternaryLabelColor.withAlphaComponent(0.08) : NSColor.clear).cgColor
        }
    }
    func configure(_ item: ResultItem, query: Query, icons: IconProvider) {
        renderedRow = .file(item)
        let highlights = item.source.isOnline ? Presentation.highlightRanges(name: item.name, query: query) : []
        renderedHighlights = highlights
        dateLabel.isHidden = false; sizeLabel.isHidden = false
        configuration += 1
        sizeLabel.lineBreakMode = .byTruncatingTail
        let token = configuration
        displayingThumbnail = false
        updateThumbnailStyle()
        let name = NSMutableAttributedString(string: item.name, attributes: [.font: nameLabel.font!, .foregroundColor: item.source.isOnline ? NSColor.labelColor : NSColor.tertiaryLabelColor])
        for range in highlights {
            name.addAttributes([.foregroundColor: NSColor.controlAccentColor, .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold)], range: range)
        }
        nameLabel.attributedStringValue = name
        pathLabel.stringValue = Presentation.abbreviate(path: item.parentPath, home: NSHomeDirectory()) + (item.source.isOnline ? "" : " · " + L10n.text("source.offline"))
        detailLabel.isHidden = item.detail == nil
        detailLabel.stringValue = ""
        if let detail = item.detail {
            let decoration = detail.presentation
            let text = NSMutableAttributedString(string: decoration.text + " · ", attributes: [.font: detailLabel.font!, .foregroundColor: NSColor.secondaryLabelColor])
            for range in decoration.highlights where NSMaxRange(range) <= text.length { text.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range) }
            detailLabel.attributedStringValue = text
        }
        dateLabel.stringValue = Presentation.dateText(item.modified, now: Date(), calendar: .current, chinese: L10n.chinese)
        sizeLabel.stringValue = item.kind == 2 ? L10n.text("meta.app") : item.flags & SiftFlag.dir != 0 && item.flags & SiftFlag.package == 0 ? L10n.text("meta.folder") : Presentation.sizeText(item.size)
        toolTip = item.path
        icon.image = icons.icon(name: item.name, path: item.path, flags: item.flags, kind: item.kind, resolveFileIcon: item.source.isOnline) { [weak self] image in
            guard let self, self.configuration == token, !self.displayingThumbnail else { return }
            self.icon.image = image
        }
        if item.detail?.thumbnail == true && item.source.isOnline {
            icons.thumbnail(path: item.path, modified: item.modified) { [weak self] image in
                guard let self, self.configuration == token else { return }
                self.icon.image = image
                self.displayingThumbnail = true
                self.updateThumbnailStyle()
            }
        }
        needsLayout = true
    }
    func configure(_ row: LauncherRow, icons: IconProvider) {
        renderedRow = row
        renderedHighlights = nil
        configuration += 1
        let token = configuration
        displayingThumbnail = false; updateThumbnailStyle()
        detailLabel.isHidden = true; detailLabel.stringValue = ""
        nameLabel.stringValue = row.title
        pathLabel.stringValue = row.subtitle
        dateLabel.isHidden = true; sizeLabel.isHidden = true
        toolTip = row.title + "\n" + row.subtitle
        icon.image = Theme.symbol(row.symbol, size: 28, weight: .regular)
        if case .additional(let item) = row {
            icon.image = item.icon
            dateLabel.isHidden = false
            dateLabel.stringValue = Presentation.dateText(item.modified, now: Date(), calendar: .current, chinese: L10n.chinese)
        }
        if case .app(let app) = row {
            icon.image = icons.icon(name: app.name, path: app.path, flags: SiftFlag.dir | SiftFlag.package, kind: 2) { [weak self] image in
                if self?.configuration == token { self?.icon.image = image }
            }
        }
        if case .clipboard(let entry) = row, let path = entry.filePaths?.first {
            icon.image = icons.icon(name: (path as NSString).lastPathComponent, path: path, flags: 0, kind: 0, loadFileIcon: true) { [weak self] image in
                if self?.configuration == token { self?.icon.image = image }
            }
        }
        if case .clipboard(let entry) = row, let image = entry.image {
            icons.clipboardImage(image) { [weak self] thumbnail in
                guard let self, self.configuration == token else { return }
                self.icon.image = thumbnail; self.displayingThumbnail = true; self.updateThumbnailStyle()
            }
        }
    }

    func displays(_ row: LauncherRow, query: Query?) -> Bool {
        switch (renderedRow, row) {
        case (.file(let old)?, .file(let new)):
            guard let query, let renderedHighlights, old.detail == nil, new.detail == nil,
                  old.source.isOnline == new.source.isOnline, old.path == new.path, old.name == new.name,
                  old.size == new.size, old.modified == new.modified, old.flags == new.flags, old.kind == new.kind else { return false }
            return !new.source.isOnline || renderedHighlights == Presentation.highlightRanges(name: new.name, query: query)
        case (.app(let old)?, .app(let new)): return old.name == new.name && old.path == new.path
        case (.additional(let old)?, .additional(let new)):
            return old.id == new.id && old.title == new.title && old.detail == new.detail && old.location == new.location
                && old.modified == new.modified && old.icon === new.icon
        case (.setting(let old)?, .setting(let new)): return old == new
        case (.clipboard(let old)?, .clipboard(let new)): return old == new
        case (.currency(let oldQuery, let oldLookup)?, .currency(let newQuery, let newLookup)):
            return oldQuery == newQuery && oldLookup == newLookup
        case (.answer(let old)?, .answer(let new)):
            return old.expression == new.expression && old.value == new.value && old.detail == new.detail
        case (.url(let old)?, .url(let new)): return old == new
        case (.web(let old, _)?, .web(let new, _)): return old == new
        case (.action(let old)?, .action(let new)): return old == new
        case (.enableClipboard?, .enableClipboard): return true
        default: return false
        }
    }
}

private final class ResultTable: NSTableView {
    var minimumDocumentHeight: CGFloat = 0
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSSize(width: newSize.width, height: max(newSize.height, minimumDocumentHeight)))
    }
    var contextMenu: ((Int) -> NSMenu?)?
    var onPointerMove: (() -> Void)?
    var onPointerExit: (() -> Void)?
    var onPointerReselection: (() -> Void)?
    var onPointerSelection: (() -> Void)?
    var onShiftClick: ((Int) -> Void)?
    var onCommandClick: ((Int) -> Void)?
    var onRightClickUnselected: ((Int) -> Void)?
    private(set) var selectingWithPointer = false
    private var tracking: NSTrackingArea?
    override var acceptsFirstResponder: Bool { false }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); window?.acceptsMouseMovedEvents = true
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!); super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) { onPointerMove?() }
    override func mouseEntered(with event: NSEvent) { onPointerMove?() }
    override func mouseExited(with event: NSEvent) { onPointerExit?() }
    override func mouseDown(with event: NSEvent) {
        selectingWithPointer = true; defer { selectingWithPointer = false }
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
        if clicked >= 0 {
            onPointerSelection?()
            if modifiers.contains(.shift) { onShiftClick?(clicked); return }
            if modifiers.contains(.command) { onCommandClick?(clicked); return }
            // Reselecting a single selected row does not emit a selection-change notification.
            if selectedRowIndexes.contains(clicked) && selectedRowIndexes.count == 1 { onPointerReselection?() }
        }
        super.mouseDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        selectingWithPointer = true; defer { selectingWithPointer = false }
        onPointerSelection?()
        if selectedRowIndexes.contains(row) { onPointerReselection?() }
        else { onRightClickUnselected?(row) }
        return contextMenu?(row)
    }
}

private final class ResultScrollView: NSScrollView {
    var onScrollWheel: ((NSEvent) -> Void)?
    override func scrollWheel(with event: NSEvent) {
        onScrollWheel?(event); super.scrollWheel(with: event)
    }
}

// Refresh policy is independent of AppKit and uses the displayed result as its baseline.
enum ResultRefreshAction: Equatable { case replaceResult, reloadVisibleRows, reloadPreservingViewport, deferRefresh }

func resultRefreshAction(oldItems: [UInt32], newItems: [UInt32], sameStore: Bool,
                         sameVersion: Bool, scrolling: Bool, dragging: Bool) -> ResultRefreshAction {
    if scrolling || dragging { return .deferRefresh }
    if sameStore && oldItems == newItems { return sameVersion ? .replaceResult : .reloadVisibleRows }
    return .reloadPreservingViewport
}

final class ResultsView: FlippedView, NSTableViewDataSource, NSTableViewDelegate {
    private let scroll = ResultScrollView()
    private let table = ResultTable()
    private let hoverPlate = TintPlate(radius: 10) { _ in NSColor.labelColor.withAlphaComponent(0.04) }
    private let selectionPlate = TintPlate(radius: 10) { view in
        NSColor.controlAccentColor.withAlphaComponent(Theme.dark(view) ? 0.30 : 0.16)
    }
    private var refreshing = false, repeating = false, updatingTableSelection = false
    private var pressGeneration = 0
    private var pendingPress = false
    private var hoverRow: Int?
    private var liveScrolling = false, wheelScrolling = false, momentumScrolling = false, dragging = false
    private var scrollEnd: DispatchWorkItem?
    // Legacy wheels have no end phase; also bridge the gesture-to-momentum gap.
    private static let scrollQuietPeriod = 0.12
    private var pendingRefresh: SearchPresentation?
    private var pendingLocalization = false, pendingClear = false
    private var selection = ResultSelectionState()
    private var extraSelectionPlates: [Int: TintPlate] = [:]
    private var extraPlatePool: [TintPlate] = []
    private var selectedIdentities: [ResultRowIdentity] = []
    private var focusedIdentity: ResultRowIdentity?
    private var anchorIdentity: ResultRowIdentity?
    private var fallbackSelectionRow = 0
    private var scrolling: Bool { liveScrolling || wheelScrolling || momentumScrolling }
    let icons = IconProvider()
    var result: SearchPresentation?
    var currentSource: ((String) -> SearchSource?)?
    var onPointerSelection: (() -> Void)?
    private var pendingSnapshot: SearchSnapshot?
    private var retainedSelection: (identity: String, fileID: UInt32?, store: IndexStore?, sourceID: String?, origin: NSPoint)?
    private(set) var snapshot: SearchSnapshot?
    var onSnapshotApplied: ((SearchSnapshot) -> Void)?
    var rowCount: Int { snapshot?.count ?? result?.count ?? 0 }
    var selectedLauncherRow: LauncherRow? { snapshot?.row(at: selectedRow) }
    var onOpen: (() -> Void)?
    var onSelection: (() -> Void)?
    var onUserNavigation: (() -> Void)?
    var canPerformFileActions: (() -> Bool)?
    var onContextMenu: ((Int) -> NSMenu?)?
    var onDragging: ((Bool) -> Void)?
    var onRefreshApplied: ((SearchPresentation) -> Void)?
    var selectedRow: Int { selection.focusedRow ?? -1 }
    var selectedRows: IndexSet { selection.selectedRows }
    var selectedCount: Int { selection.count }
    var selectedAnchorRow: Int? { selection.anchorRow }
    var selectedID: UInt32? {
        if let snapshot { if case .file(let item)? = snapshot.row(at: selectedRow) { return item.id }; return nil }
        guard let result, selectedRow >= 0 && selectedRow < result.count else { return nil }
        return result.row(selectedRow)?.id
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        wantsLayer = true; table.wantsLayer = true
        table.style = .plain
        table.backgroundColor = .clear; table.headerView = nil; table.rowHeight = 50
        table.intercellSpacing = .zero; table.usesAutomaticRowHeights = false
        table.selectionHighlightStyle = .regular; table.allowsMultipleSelection = true
        table.focusRingType = .none; table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result")); column.resizingMask = .autoresizingMask
        table.addTableColumn(column); table.delegate = self; table.dataSource = self
        table.target = self; table.doubleAction = #selector(doubleClicked)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.contextMenu = { [weak self] row in self?.onContextMenu?(row) }
        table.onPointerSelection = { [weak self] in self?.onPointerSelection?() }
        table.onPointerMove = { [weak self] in self?.recomputeHover() }
        table.onPointerExit = { [weak self] in self?.hideHover() }
        table.onPointerReselection = { [weak self] in
            self?.retainedSelection = nil; self?.onUserNavigation?(); self?.updateSelection(animated: false)
        }
        table.onShiftClick = { [weak self] row in self?.applySelection(row, extendingSelection: true, reveal: false, animated: false) }
        table.onCommandClick = { [weak self] row in self?.toggleSelection(at: row) }
        table.onRightClickUnselected = { [weak self] row in self?.applySelection(row, extendingSelection: false, reveal: false, animated: false) }
        scroll.onScrollWheel = { [weak self] event in self?.wheelScrolled(event) }
        scroll.documentView = table; addSubview(scroll)
        table.addSubview(hoverPlate, positioned: .below, relativeTo: nil); hoverPlate.alphaValue = 0
        table.addSubview(selectionPlate, positioned: .below, relativeTo: nil); selectionPlate.isHidden = true
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(scrollStarted), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        notifications.addObserver(self, selector: #selector(scrollEnded), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        notifications.addObserver(self, selector: #selector(clipBoundsChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout(); scroll.frame = bounds
        let width = scroll.contentSize.width
        if table.tableColumns[0].width != width { table.tableColumns[0].width = width }
        updateSelection(animated: false); recomputeHover()
    }
    func show(_ result: SearchResult, selection: Int = 0, resetScroll: Bool = true) { show(SearchPresentation(result), selection: selection, resetScroll: resetScroll) }
    func refresh(_ result: SearchResult) { refresh(SearchPresentation(result)) }
    func show(_ result: SearchPresentation, selection: Int = 0, resetScroll: Bool = true) {
        if !resetScroll { refresh(result); return }
        cancelPendingRefresh(); hideHover(immediately: true)
        refreshing = true
        table.minimumDocumentHeight = 0
        snapshot = nil; self.result = result; table.reloadData()
        select(selection)
        if resetScroll { scroll.contentView.scroll(to: NSPoint(x: 0, y: -6)); scroll.reflectScrolledClipView(scroll.contentView) }
        updateSelection(animated: false); refreshing = false
        rememberSelection(); recomputeHover(); onSelection?()
    }
    func clear(preservingViewport: Bool = false) {
        cancelPendingRefresh()
        if preservingViewport && (scrolling || dragging) { pendingClear = true; return }
        let origin = scroll.contentView.bounds.origin
        if preservingViewport { table.minimumDocumentHeight = max(table.minimumDocumentHeight, origin.y + scroll.contentView.bounds.height) }
        else { table.minimumDocumentHeight = 0 }
        cancelPress(); result = nil; snapshot = nil; retainedSelection = nil; selection.clear(); selectedIdentities.removeAll(); focusedIdentity = nil; anchorIdentity = nil; fallbackSelectionRow = 0
        table.reloadData(); syncTableSelection(); updateSelection(animated: false); hideHover(immediately: true)
        if preservingViewport { scroll.contentView.scroll(to: origin); scroll.reflectScrolledClipView(scroll.contentView) }
    }
    func cancelPendingRefresh() { pendingRefresh = nil; pendingSnapshot = nil; pendingClear = false }
    func show(_ snapshot: SearchSnapshot, selection: Int = 0, resetScroll: Bool = true) {
        cancelPendingRefresh(); retainedSelection = nil; hideHover(immediately: true); refreshing = true
        if resetScroll {
            // Reset against the current document before reload can shrink it to
            // an empty intermediate result in a new search.
            resetViewport()
            table.minimumDocumentHeight = 0
        }
        else { table.minimumDocumentHeight = max(table.minimumDocumentHeight, scroll.contentView.bounds.origin.y + scroll.contentView.bounds.height) }
        self.snapshot = snapshot; result = snapshot.filePresentation; table.reloadData()
        applySelection(selection, extendingSelection: false, reveal: resetScroll, animated: false)
        if resetScroll { resetViewport() }
        updateSelection(animated: false); refreshing = false; rememberSelection(); recomputeHover(); onSelection?()
    }
    private func resetViewport() {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    func refresh(_ snapshot: SearchSnapshot, preserveSelection: Bool = true, applyingAvailabilityImmediately: Bool = false) {
        if applyingAvailabilityImmediately { rememberSelection(); cancelPendingRefresh() }
        if !applyingAvailabilityImmediately && (scrolling || dragging) { pendingSnapshot = snapshot; return }
        let row = selectedLauncherRow ?? selectedItem.map(LauncherRow.file) ?? selectedAdditional.map(LauncherRow.additional)
        let origin = scroll.contentView.bounds.origin
        let anchor = retainedSelection ?? row.map { (identity: $0.identity, fileID: selectedID, store: selectedItem?.source.store, sourceID: selectedItem?.source.id, origin: origin) }
        let position = preserveSelection ? anchor.flatMap { snapshot.position(of: $0.identity, fileID: $0.fileID, store: $0.store, sourceID: $0.sourceID) } : nil
        let pending = preserveSelection && snapshot.filesPending && position == nil ? anchor : nil
        let selected = position ?? max(0, selectedRow)
        let previousSelection = selection
        let sameLayout = self.snapshot.map { $0.raw == snapshot.raw && $0.scope == snapshot.scope && $0.count == snapshot.count } ?? false
        cancelPendingRefresh(); refreshing = true
        self.snapshot = snapshot; result = snapshot.filePresentation
        var changed = IndexSet()
        if sameLayout {
            changed = reloadChangedVisibleRows()
        } else {
            hideHover(immediately: true)
            table.minimumDocumentHeight = max(table.minimumDocumentHeight, origin.y + scroll.contentView.bounds.height)
            table.reloadData()
        }
        if preserveSelection && previousSelection.count > 1 {
            let surviving = IndexSet(selectedIdentities.compactMap { $0.resolve(in: snapshot) })
            selection.reconcile(survivingRows: surviving, resolvedFocused: focusedIdentity?.resolve(in: snapshot),
                                resolvedAnchor: anchorIdentity?.resolve(in: snapshot),
                                fallbackRow: previousSelection.selectedRows.first ?? selected, count: snapshot.count)
        } else if !preserveSelection || !previousSelection.isEmpty || !sameLayout {
            selection.selectSingle(selected, count: snapshot.count)
        }
        if !sameLayout || selection != previousSelection {
            syncTableSelection(); updateSelection(animated: false)
        }
        refreshing = false; rememberSelection()
        if !sameLayout || !changed.isEmpty { recomputeHover() }
        retainedSelection = pending
        var targetOrigin = position == nil ? origin : anchor?.origin ?? origin
        targetOrigin.y = max(-scroll.contentInsets.top, targetOrigin.y)
        if scroll.contentView.bounds.origin != targetOrigin {
            var rect = scroll.contentView.bounds; rect.origin = targetOrigin
            scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(rect).origin); scroll.reflectScrolledClipView(scroll.contentView)
        }
        if !sameLayout || selection != previousSelection || row?.identity != selectedLauncherRow?.identity
            || !selection.selectedRows.intersection(changed).isEmpty { onSelection?() }
        onSnapshotApplied?(snapshot)
    }
    private func reloadChangedVisibleRows() -> IndexSet {
        // Compare against the cells on screen, since older file snapshots share a live index.
        let visible = table.rows(in: table.visibleRect)
        guard let snapshot, visible.location != NSNotFound else { return [] }
        let range = NSIntersectionRange(visible, NSRange(location: 0, length: snapshot.count))
        var changed = IndexSet()
        for row in range.location..<NSMaxRange(range) {
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell else { changed.insert(row); continue }
            let next = item(at: row).map(LauncherRow.file) ?? snapshot.row(at: row)
            if next.map({ cell.displays($0, query: result?.query) }) != true { changed.insert(row) }
        }
        if !changed.isEmpty { table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0)) }
        return changed
    }
    func localize() {
        guard !scrolling, !dragging else { pendingLocalization = true; return }
        pendingLocalization = false
        let origin = scroll.contentView.bounds.origin
        defer { scroll.contentView.scroll(to: origin); scroll.reflectScrolledClipView(scroll.contentView) }
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound, range.length > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: range.location..<NSMaxRange(range)), columnIndexes: IndexSet(integer: 0))
    }
    func refresh(_ result: SearchPresentation, applyingAvailabilityImmediately: Bool = false) {
        if applyingAvailabilityImmediately {
            rememberSelection()
            cancelPendingRefresh()
        }
        let previous = self.result
        let sameRows = previous?.sameRows(as: result) == true
        let action: ResultRefreshAction
        if !applyingAvailabilityImmediately && (scrolling || dragging) { action = .deferRefresh }
        else if sameRows { action = previous?.sameMetadata(as: result) == true ? .replaceResult : .reloadVisibleRows }
        else { action = .reloadPreservingViewport }
        if action == .deferRefresh { pendingRefresh = result; return }
        pendingRefresh = nil; pendingClear = false
        let origin = scroll.contentView.bounds.origin
        // A shorter result must not clamp a passive refresh to the new bottom.
        table.minimumDocumentHeight = max(table.minimumDocumentHeight, origin.y + scroll.contentView.bounds.height)
        refreshing = true; self.result = result
        switch action {
        case .replaceResult: break
        case .reloadVisibleRows:
            hideHover(immediately: true)
            let visible = table.rows(in: table.visibleRect)
            if visible.location != NSNotFound {
                let range = NSIntersectionRange(visible, NSRange(location: 0, length: result.count))
                if range.length > 0 {
                    table.reloadData(forRowIndexes: IndexSet(integersIn: range.location..<NSMaxRange(range)), columnIndexes: IndexSet(integer: 0))
                }
            }
        case .reloadPreservingViewport:
            hideHover(immediately: true); table.reloadData()
            var surviving = IndexSet()
            for identity in selectedIdentities {
                if let index = identity.resolve(in: result) { surviving.insert(index) }
            }
            selection.reconcile(
                survivingRows: surviving,
                resolvedFocused: focusedIdentity?.resolve(in: result),
                resolvedAnchor: anchorIdentity?.resolve(in: result),
                fallbackRow: fallbackSelectionRow,
                count: result.count
            )
            syncTableSelection()
            var rect = scroll.contentView.bounds; rect.origin = origin
            scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(rect).origin)
            scroll.reflectScrolledClipView(scroll.contentView)
            updateSelection(animated: false)
        case .deferRefresh: break
        }
        refreshing = false
        if action != .replaceResult { rememberSelection(); recomputeHover(); onSelection?() }
        onRefreshApplied?(result)
    }
    private func hideHover(immediately: Bool = false) {
        hoverRow = nil
        Theme.Motion.opacity(hoverPlate, to: 0, using: immediately ? nil : Theme.Motion.basic(Theme.Motion.hover))
    }
    private func recomputeHover() {
        guard !refreshing, !scrolling, !dragging, let window, window.isVisible else { hideHover(immediately: true); return }
        let point = window.mouseLocationOutsideOfEventStream
        guard scroll.contentView.bounds.contains(scroll.contentView.convert(point, from: nil)) else { hideHover(); return }
        let row = table.row(at: table.convert(point, from: nil))
        guard row >= 0, !selection.selectedRows.contains(row) else { hideHover(); return }
        Theme.Motion.frame(hoverPlate, to: table.rect(ofRow: row).insetBy(dx: 10, dy: 1), using: nil)
        if hoverRow == nil { Theme.Motion.opacity(hoverPlate, to: 1, using: Theme.Motion.basic(Theme.Motion.hover)) }
        hoverRow = row
    }
    @objc private func scrollStarted() { liveScrolling = true; hideHover(immediately: true) }
    @objc private func scrollEnded() { liveScrolling = false; finishInteraction() }
    @objc private func clipBoundsChanged() {
        hideHover(immediately: true)
        syncExtraSelectionPlates()
        if !scrolling && !dragging {
            DispatchQueue.main.async { [weak self] in self?.recomputeHover() }
        }
    }
    private func wheelScrolled(_ event: NSEvent) {
        wheelScrolling = true; hideHover(immediately: true)
        if !event.momentumPhase.intersection([.began, .changed, .stationary]).isEmpty { momentumScrolling = true }
        if !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty { momentumScrolling = false }
        scrollEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.wheelScrolling = false; self.finishInteraction()
        }
        scrollEnd = work; DispatchQueue.main.asyncAfter(deadline: .now() + Self.scrollQuietPeriod, execute: work)
    }
    private func finishInteraction() {
        guard !scrolling, !dragging else { return }
        if pendingClear { clear(preservingViewport: true) }
        else if let pendingSnapshot { self.pendingSnapshot = nil; refresh(pendingSnapshot) }
        else if let pendingRefresh { refresh(pendingRefresh) }
        if pendingLocalization { localize() }
        recomputeHover()
    }
    deinit { scrollEnd?.cancel(); NotificationCenter.default.removeObserver(self) }
    func item(at row: Int) -> ResultItem? {
        if let snapshot { if case .file(let item)? = snapshot.row(at: row) { return currentItem(item) }; return nil }
        guard let result, let hit = result.row(row) else { return nil }
        let source: SearchSource
        if let currentSource { guard let current = currentSource(hit.source.id) else { return nil }; source = SearchSource(id: current.id, displayName: current.displayName, isOnline: current.isOnline && current.store === hit.source.store, store: hit.source.store) }
        else { source = hit.source }
        let store = hit.source.store, id = hit.id
        return store.read {
            guard Int(id) < store.count, store.isLive(id) else { return nil }
            let name = store.name(id), parent = store.parentPath(id)
            return ResultItem(detail: result.detail(at: row), id: id, source: source, name: name, parentPath: parent, path: parent == "/" ? "/" + name : parent + "/" + name,
                              size: store.size(id), modified: store.modified(id), flags: store.flags[Int(id)], kind: store.kind[Int(id)])
        }
    }
    private func currentItem(_ item: ResultItem) -> ResultItem? {
        guard let currentSource else { return item }
        guard let current = currentSource(item.source.id) else { return nil }
        let source = SearchSource(id: current.id, displayName: current.displayName,
                                  isOnline: current.isOnline && current.store === item.source.store, store: item.source.store)
        return ResultItem(detail: item.detail, id: item.id, source: source, name: item.name, parentPath: item.parentPath,
                          path: item.path, size: item.size, modified: item.modified, flags: item.flags, kind: item.kind)
    }
    var selectedItem: ResultItem? { item(at: selectedRow) }
    var selectedItems: [ResultItem] { selection.selectedRows.compactMap { item(at: $0) } }
    var selectedAdditional: AdditionalSearchItem? {
        if let snapshot {
            if case .additional(let item)? = snapshot.row(at: selectedRow) { return item }
            return nil
        }
        return result?.additional(at: selectedRow)
    }
    func select(_ row: Int, extendingSelection: Bool = false, repeatKey: Bool = false) {
        if !refreshing { retainedSelection = nil }
        repeating = repeatKey; defer { repeating = false }
        applySelection(row, extendingSelection: extendingSelection, reveal: true, animated: true)
    }
    func toggleSelection(at row: Int) {
        guard rowCount > 0 else { return }
        retainedSelection = nil; onUserNavigation?()
        let previous = selection
        selection.toggle(row, count: rowCount)
        syncTableSelection()
        rememberSelection(); updateSelection(animated: false); recomputeHover()
        if selection != previous { onSelection?() }
    }
    private func syncTableSelection() {
        updatingTableSelection = true
        defer { updatingTableSelection = false }
        if selection.isEmpty { table.deselectAll(nil) }
        else { table.selectRowIndexes(selection.selectedRows, byExtendingSelection: false) }
    }
    private func applySelection(_ row: Int, extendingSelection: Bool, reveal: Bool, animated: Bool) {
        guard rowCount > 0 else {
            selection.clear(); syncTableSelection(); updateSelection(animated: false); return
        }
        if !refreshing, table.selectingWithPointer { retainedSelection = nil; onUserNavigation?() }
        let previous = selection
        if extendingSelection { selection.extendRange(to: row, count: rowCount) }
        else { selection.selectSingle(row, count: rowCount) }
        syncTableSelection()
        if reveal, let focused = selection.focusedRow { table.scrollRowToVisible(focused) }
        if !refreshing {
            rememberSelection(); updateSelection(animated: animated); recomputeHover()
            if selection != previous { onSelection?() }
        }
    }
    func move(_ delta: Int, extendingSelection: Bool = false, repeatKey: Bool = false) {
        guard rowCount > 0 else { return }
        let base = selection.focusedRow ?? (delta > 0 ? -1 : 0)
        let target = base + delta
        if !repeatKey && (target < 0 || target >= rowCount) { nudge(delta) }
        select(target, extendingSelection: extendingSelection, repeatKey: repeatKey)
    }
    func page(_ delta: Int, extendingSelection: Bool = false, repeatKey: Bool = false) {
        let base = selection.focusedRow ?? (delta > 0 ? -1 : 0)
        select(base + delta * max(1, Int(scroll.contentSize.height / Theme.rowHeight)),
               extendingSelection: extendingSelection, repeatKey: repeatKey)
    }
    private func makeSelectionPlate() -> TintPlate {
        TintPlate(radius: 10) { view in
            NSColor.controlAccentColor.withAlphaComponent(Theme.dark(view) ? 0.30 : 0.16)
        }
    }
    private func hideExtraSelectionPlates() {
        for plate in extraSelectionPlates.values {
            plate.isHidden = true
            extraPlatePool.append(plate)
        }
        extraSelectionPlates.removeAll(keepingCapacity: true)
    }
    private func syncExtraSelectionPlates() {
        guard selection.count > 1, rowCount > 0 else {
            if !extraSelectionPlates.isEmpty { hideExtraSelectionPlates() }
            return
        }
        let visible = table.rows(in: table.visibleRect)
        var needed = IndexSet()
        if visible.location != NSNotFound && visible.length > 0 {
            let upper = min(rowCount, NSMaxRange(visible))
            for row in visible.location..<upper where row != selection.focusedRow && selection.selectedRows.contains(row) {
                needed.insert(row)
            }
        }
        for (row, plate) in extraSelectionPlates where !needed.contains(row) {
            plate.isHidden = true
            extraPlatePool.append(plate)
            extraSelectionPlates.removeValue(forKey: row)
        }
        for row in needed {
            let plate: TintPlate
            if let existing = extraSelectionPlates[row] {
                plate = existing
            } else {
                plate = extraPlatePool.popLast() ?? makeSelectionPlate()
                if plate.superview !== table {
                    table.addSubview(plate, positioned: .above, relativeTo: selectionPlate)
                }
                extraSelectionPlates[row] = plate
            }
            plate.isHidden = false
            Theme.Motion.frame(plate, to: table.rect(ofRow: row).insetBy(dx: 10, dy: 1), using: nil)
        }
    }
    private func updateSelection(animated: Bool) {
        guard let focused = selection.focusedRow, focused >= 0, focused < rowCount else {
            selectionPlate.isHidden = true; hideExtraSelectionPlates(); return
        }
        let rect = table.rect(ofRow: focused).insetBy(dx: 10, dy: 1)
        let first = selectionPlate.isHidden
        selectionPlate.isHidden = false
        let animation: CABasicAnimation? = animated && !first && !Theme.Motion.reduced
            ? (repeating ? Theme.Motion.basic(Theme.Motion.selectionRepeat, .linear) : Theme.Motion.selection) : nil
        Theme.Motion.frame(selectionPlate, to: rect, using: animation)
        syncExtraSelectionPlates()
    }
    private func nudge(_ direction: Int) {
        guard !Theme.Motion.reduced, let layer = table.layer else { return }
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.y")
        let current = layer.presentation()?.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
        animation.values = [current, direction < 0 ? -Theme.Motion.nudgeOffset : Theme.Motion.nudgeOffset, 0]
        animation.keyTimes = [0, 0.5, 1]; animation.duration = Theme.Motion.nudge
        animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        layer.add(animation, forKey: "transform.translation.y")
    }
    func pressOpen(_ action: @escaping () -> Void) {
        guard !Theme.Motion.reduced, let layer = selectionPlate.layer else { action(); return }
        pressGeneration += 1; let token = pressGeneration
        pendingPress = true
        let frame = layer.frame; layer.anchorPoint = CGPoint(x: 0.5, y: 0.5); layer.frame = frame
        Theme.Motion.animate(layer, "transform.scale", to: Theme.Motion.pressScale, using: Theme.Motion.basic(Theme.Motion.press))
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Motion.press) { [weak self] in
            guard let self, self.pressGeneration == token, self.pendingPress else { return }
            self.pendingPress = false
            Theme.Motion.animate(layer, "transform.scale", to: 1, using: Theme.Motion.basic(Theme.Motion.press))
            action()
        }
    }
    func cancelPress() {
        guard pendingPress else { return }
        pendingPress = false; pressGeneration += 1
        if let layer = selectionPlate.layer { Theme.Motion.animate(layer, "transform.scale", to: 1, using: Theme.Motion.basic(Theme.Motion.press)) }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rowCount }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: identifier, owner: self) as? ResultRow ?? ResultRow(frame: .zero)
        view.identifier = identifier; return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? ResultCell ?? ResultCell(frame: .zero)
        cell.identifier = identifier
        if let item = item(at: row), let result { cell.configure(item, query: result.query, icons: icons) }
        else if let item = snapshot?.row(at: row) { cell.configure(item, icons: icons) }
        else if let item = result?.additional(at: row) { cell.configure(.additional(item), icons: icons) }
        else { return nil }
        return cell
    }
    private func identity(at row: Int) -> ResultRowIdentity? {
        if let snapshot {
            if let item = item(at: row) { return .file(sourceID: item.source.id, store: item.source.store, id: item.id, path: item.path) }
            return snapshot.row(at: row).map { .launcher($0.identity) }
        }
        if let additional = result?.additional(at: row) { return .additional(additional.id) }
        if let item = item(at: row) { return .file(sourceID: item.source.id, store: item.source.store, id: item.id, path: item.path) }
        return nil
    }
    private func rememberSelection() {
        if rowCount == 0 {
            selectedIdentities.removeAll(); focusedIdentity = nil; anchorIdentity = nil; fallbackSelectionRow = 0
            return
        }
        guard !selection.isEmpty else {
            selectedIdentities.removeAll(); focusedIdentity = nil; anchorIdentity = nil
            return
        }
        selectedIdentities = selection.selectedRows.compactMap { identity(at: $0) }
        focusedIdentity = selection.focusedRow.flatMap { identity(at: $0) }
        anchorIdentity = selection.anchorRow.flatMap { identity(at: $0) }
        fallbackSelectionRow = selection.selectedRows.first ?? selection.focusedRow ?? 0
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !refreshing, !updatingTableSelection else { return }
        let indexes = table.selectedRowIndexes
        retainedSelection = nil
        if table.selectingWithPointer { onUserNavigation?() }
        let count = rowCount
        if indexes.isEmpty {
            selection.clear()
        } else if indexes.count == 1, let row = indexes.first {
            selection.selectSingle(row, count: count)
        } else if let first = indexes.first {
            selection.reconcile(survivingRows: indexes, resolvedFocused: indexes.last, resolvedAnchor: first, fallbackRow: first, count: count)
        }
        rememberSelection(); updateSelection(animated: !table.selectingWithPointer); recomputeHover(); onSelection?()
    }
    @objc private func doubleClicked() {
        let row = table.clickedRow
        guard (0..<rowCount).contains(row) else { return }
        if selectedCount != 1 || selectedRow != row {
            applySelection(row, extendingSelection: false, reveal: false, animated: false)
        }
        onOpen?()
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard canPerformFileActions?() != false else { return nil }
        guard let item = item(at: row), item.source.isOnline else { return nil }
        return NSURL(fileURLWithPath: item.path)
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        dragging = true; hideHover(immediately: true); onDragging?(true)
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false; finishInteraction(); onDragging?(false)
    }
}
