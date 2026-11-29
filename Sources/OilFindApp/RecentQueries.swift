import Foundation

final class RecentQueries {
    private let defaults: UserDefaults
    private let key = "recentSearches"
    init(defaults: UserDefaults) { self.defaults = defaults }
    private let enabledKey = "recentSearchesEnabled"
    var isEnabled: Bool { defaults.bool(forKey: enabledKey) }
    var entries: [String] {
        guard isEnabled else { return [] }
        return Array((defaults.stringArray(forKey: key) ?? []).prefix(10))
    }
    func setEnabled(_ enabled: Bool) {
        if !enabled || !isEnabled { clear() }
        defaults.set(enabled, forKey: enabledKey)
    }
    func add(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !query.isEmpty else { return }
        defaults.set(Array(([query] + entries.filter { $0 != query }).prefix(10)), forKey: key)
    }
    func clear() { defaults.removeObject(forKey: key) }
}
