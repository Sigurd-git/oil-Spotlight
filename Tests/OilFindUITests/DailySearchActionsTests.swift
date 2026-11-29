import AppKit
import XCTest
import OilFindCore
@testable import OilFindApp

final class DailySearchActionsTests: XCTestCase {
    func testRecentQueriesAreLocalBoundedAndClearable() throws {
        _ = NSApplication.shared
        let suite = "OilFindRecent-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recent = RecentQueries(defaults: defaults)
        XCTAssertFalse(recent.isEnabled)
        recent.add("disabled search")
        XCTAssertNil(defaults.object(forKey: "recentSearches"))
        defaults.set(["old upstream history"], forKey: "recentSearches")
        XCTAssertTrue(recent.entries.isEmpty)
        let settings = SettingsModel(preferences: defaults, clipboard: ClipboardHistory(snapshot: true))
        settings.setRecentQueriesEnabled(true)
        XCTAssertTrue(recent.isEnabled)
        XCTAssertTrue(recent.entries.isEmpty)
        recent.add("  first  ")
        for number in 0..<11 { recent.add("query \(number)") }
        XCTAssertEqual(recent.entries.count, 10)
        XCTAssertFalse(recent.entries.contains("first"))
        recent.add("query 5")
        XCTAssertEqual(recent.entries.first, "query 5")
        XCTAssertEqual(recent.entries.filter { $0 == "query 5" }.count, 1)
        recent.add("   ")
        XCTAssertEqual(recent.entries.count, 10)
        recent.clear()
        XCTAssertTrue(recent.entries.isEmpty)

        let controller = SearchViewController(snapshot: false, preferences: defaults, clipboard: ClipboardHistory(snapshot: true))
        _ = controller.view
        controller.searchField.text = "  report  "
        controller.searchField.clearText()
        XCTAssertEqual(recent.entries, ["report"])
        XCTAssertTrue(controller.searchField.hasRecentQueries)
        let snapshotController = SearchViewController(snapshot: true, preferences: defaults)
        _ = snapshotController.view
        XCTAssertFalse(snapshotController.searchField.hasRecentQueries)
        XCTAssertTrue(snapshotController.recentMenu().items.isEmpty)
        snapshotController.searchField.text = "snapshot fixture"
        snapshotController.searchField.clearText()
        XCTAssertEqual(recent.entries, ["report"])
        XCTAssertEqual(controller.searchField.text, "")
        let menu = controller.recentMenu()
        let reuse = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(reuse.title, "report")
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(reuse.action), to: reuse.target, from: reuse))
        XCTAssertEqual(controller.searchField.text, "report")
        let clear = try XCTUnwrap(menu.items.last)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(clear.action), to: clear.target, from: clear))
        XCTAssertTrue(recent.entries.isEmpty)
        XCTAssertFalse(controller.searchField.hasRecentQueries)
        controller.panelWillHide()
        XCTAssertTrue(recent.entries.isEmpty, "Closing the panel must not restore a just-cleared query")
        recent.add("another query")
        settings.setRecentQueriesEnabled(false)
        XCTAssertFalse(recent.isEnabled)
        XCTAssertNil(defaults.object(forKey: "recentSearches"))
    }

    func testClipboardAndMarkedQueriesAreExcludedFromHistory() throws {
        _ = NSApplication.shared
        let suite = "OilFindRecentPrivacy-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recent = RecentQueries(defaults: defaults)
        recent.setEnabled(true)
        recent.add("ordinary search")
        let controller = SearchViewController(snapshot: false, preferences: defaults, clipboard: ClipboardHistory(snapshot: true))
        _ = controller.view

        controller.searchField.text = "private clipboard search"
        controller.selectScope(.clipboard)
        XCTAssertFalse(controller.searchField.hasRecentQueries)
        XCTAssertTrue(controller.recentMenu().items.isEmpty)
        controller.panelWillHide()
        controller.selectScope(.all)
        controller.searchField.clearText()
        XCTAssertEqual(recent.entries, ["ordinary search"])

        controller.searchField.text = "marked search"
        let editor = controller.searchField.editor
        editor.setMarkedText("拼", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        controller.panelWillHide()
        XCTAssertEqual(recent.entries, ["ordinary search"])
        editor.unmarkText()
    }

    func testFolderContextActionScopesTheNextSearch() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OilFindFolderAction-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("my folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: folder.appendingPathComponent("report.txt"))
        let config = IndexConfig(rootPath: root.path, indexSystemDirs: true)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        let controller = SearchViewController(snapshot: true)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Theme.panelSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentViewController = controller
        defer { window.close() }
        try controller.prepareSnapshot(state: "results", query: "my folder", options: .init(), store: store, selection: 0)
        let menu = try XCTUnwrap(controller.results.onContextMenu?(0))
        let action = try XCTUnwrap(menu.items.first { $0.title == L10n.text("ctx.searchInFolder") })
        XCTAssertTrue(action.isEnabled)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(action.action), to: action.target, from: action))
        XCTAssertEqual(controller.searchField.text, "path:\"\(folder.path)/\"")
        XCTAssertEqual(controller.scopes.scope, .files)
    }
}
