import AppKit
import OilFindCore

enum UpdateState: Equatable {
    case idle, checking, available, downloading(Double), installing, latest, requiresNewerSystem, failed(UpdateFailure)
    var busy: Bool {
        switch self { case .checking, .downloading, .installing: return true; default: return false }
    }
    var installing: Bool {
        switch self { case .downloading, .installing: return true; default: return false }
    }
}

final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()
    static var current: UpdateVersion {
        UpdateVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                      build: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0)
            ?? UpdateVersion("0.0.0", build: 0)!
    }
    @Published private(set) var state: UpdateState = .idle
    @Published private(set) var manifest: UpdateManifest?
    @Published var automatic: Bool { didSet { if supportsAppUpdates && !snapshot { preferences.automatic = automatic; schedule() } } }
    var onChange: (() -> Void)?
    var canRelaunch: (() -> Bool)?
    private let preferences: UpdatePreferences
    let runningVersion: UpdateVersion
    let supportsAppUpdates: Bool
    private let snapshot: Bool
    private var timer: Timer?
    private var windowController: UpdateWindowController?
    private var started = false
    private var readyToRelaunch = false
    var preventsTermination: Bool { state.installing && !readyToRelaunch }
    var canCheck: Bool {
        #if DEBUG
        return false
        #else
        return supportsAppUpdates && !state.busy
        #endif
    }
    init(snapshot: Bool = false, preferences: UpdatePreferences = UpdatePreferences(), current: UpdateVersion = UpdateManager.current,
         supportsAppUpdates: Bool = Bundle.main.object(forInfoDictionaryKey: "OilFindUpdateChannel") as? String == SpotlightRelease.channel) {
        self.snapshot = snapshot; self.preferences = preferences
        self.supportsAppUpdates = supportsAppUpdates
        runningVersion = current
        automatic = supportsAppUpdates && (snapshot || preferences.automatic)
    }
    func start() {
        #if !DEBUG
        guard supportsAppUpdates else { return }
        started = true; schedule(delay: 30)
        #endif
    }
    func stop() { timer?.invalidate(); timer = nil; started = false }
    private func schedule(delay: TimeInterval = 86_400) {
        timer?.invalidate(); timer = nil
        guard supportsAppUpdates, started, automatic else { return }
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.check(manual: false); self?.schedule()
        }
    }
    func check(manual: Bool = true) {
        #if !DEBUG
        guard supportsAppUpdates, !snapshot, !state.busy else { return }
        manifest = nil; setState(.checking)
        Task { @MainActor in
            do {
                let latest = try await UpdateClient(spotlightVersion: runningVersion.version.text).check()
                let system = ProcessInfo.processInfo.operatingSystemVersion
                switch try SpotlightRelease.availability(of: latest, current: runningVersion, system: system) {
                case .available where preferences.shouldOffer(latest, current: runningVersion, system: system, manual: manual):
                    manifest = latest; setState(.available)
                    if manual { present() }
                case .current where manual:
                    setState(.latest); present()
                case .requiresNewerSystem where manual:
                    manifest = latest; setState(.requiresNewerSystem); present()
                default:
                    setState(.idle)
                }
            } catch {
                if manual { setState(.failed((error as? UpdateFailure) ?? .other)); present() }
                else { setState(.idle) }
            }
        }
        #endif
    }
    func present() {
        if windowController == nil { windowController = UpdateWindowController(model: self) }
        NSApp.activate(ignoringOtherApps: true)
        windowController?.present()
    }
    func dismiss() { windowController?.close() }
    func skip() {
        guard let manifest, !state.busy else { return }
        if !snapshot { preferences.skip(manifest) }
        self.manifest = nil; setState(.idle); dismiss()
    }
    func install() {
        #if !DEBUG
        guard supportsAppUpdates, let manifest, state == .available, !snapshot else { return }
        guard canRelaunch?() != false else { setState(.failed(.captureBusy)); return }
        readyToRelaunch = false
        setState(.downloading(0))
        let current = runningVersion, application = Bundle.main.bundleURL
        Task { @MainActor in
            var archive: URL?
            defer { if let archive { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) } }
            do {
                let client = UpdateClient(spotlightVersion: current.version.text)
                let downloaded = try await client.download(manifest) { [weak self] fraction in
                    DispatchQueue.main.async {
                        if case .downloading = self?.state { self?.setState(.downloading(fraction)) }
                    }
                }
                archive = downloaded
                guard canRelaunch?() != false else { throw UpdateFailure.captureBusy }
                setState(.installing)
                let installer = UpdateInstaller(application: application, current: current,
                    files: SystemUpdateFiles(spotlight: true), signature: SystemUpdateSignature(allowsUpstreamMigration: false))
                let installation = try await Task.detached(priority: .utility) {
                    try installer.install(archive: downloaded, manifest: manifest)
                }.value
                // NSApplication.terminate can exit without unwinding the async task.
                try? FileManager.default.removeItem(at: downloaded.deletingLastPathComponent())
                archive = nil
                do {
                    guard canRelaunch?() != false else { throw UpdateFailure.captureBusy }
                    try UpdateRelauncher().startWaiting(for: ProcessInfo.processInfo.processIdentifier, installation: installation)
                }
                catch {
                    try installer.rollback(installation)
                    throw error
                }
                readyToRelaunch = true
                NSApp.terminate(nil)
            } catch { setState(.failed((error as? UpdateFailure) ?? .other)) }
        }
        #endif
    }
    func openReleases() { NSWorkspace.shared.open(SpotlightRelease.releasesURL) }
    func reportLaunchFailure(_ failure: UpdateFailure) { setState(.failed(failure)); present() }
    private func setState(_ value: UpdateState) { state = value; onChange?() }
    var menuTitle: String {
        switch state {
        case .downloading(let fraction): return L10n.text("update.downloading", Self.percent(fraction))
        case .installing: return L10n.text("update.installing")
        default: return manifest.map { L10n.text("update.menuAvailable", $0.version) } ?? L10n.text("update.check")
        }
    }
    static func percent(_ fraction: Double) -> String { "\(Int(fraction * 100))%" }
    #if DEBUG
    func prepareSnapshot(_ state: UpdateState, manifest: UpdateManifest?) { self.manifest = manifest; setState(state) }
    #endif
    deinit { timer?.invalidate() }
}
