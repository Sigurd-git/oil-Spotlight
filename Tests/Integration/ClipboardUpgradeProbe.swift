// Standalone integration probe; never built through the application's SwiftPM target.
import Foundation
import Security
import CryptoKit

private struct ProbeFailure: Error { let check: String }
private func require(_ condition: @autoclosure () throws -> Bool, _ check: String) throws {
    if try !condition() { throw ProbeFailure(check: check) }
}
private func checked(_ status: OSStatus, _ operation: String) throws {
    if status != errSecSuccess { throw ProbeFailure(check: "\(operation):OSStatus=\(status)") }
}
private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
private func openKeychain(_ path: String) throws -> SecKeychain {
    var keychain: SecKeychain?
    try checked(SecKeychainOpen(path, &keychain), "open-isolated-keychain")
    guard let keychain else { throw ProbeFailure(check: "missing-keychain-reference") }
    return keychain
}

#if KEYCHAIN_ADMIN
// The signing SPI is resolved at runtime so an unavailable symbol is a safe failure.
// Signing in this process makes SecKeychainSetUserInteractionAllowed(false) apply
// to private-key use too. The codesign CLI has no equivalent no-UI switch.
private func signingSymbol(_ name: String) throws -> UnsafeMutableRawPointer {
    guard let library = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
          let symbol = dlsym(library, name) else { throw ProbeFailure(check: "unavailable-signing-SPI") }
    return symbol
}
private func signingKey(_ name: String) throws -> String {
    let pointer = try signingSymbol(name).assumingMemoryBound(to: CFString.self)
    return pointer.pointee as String
}
private func sign(_ executable: String, keychain: SecKeychain, identifier: String) throws {
    let query: [String: Any] = [kSecClass as String: kSecClassIdentity,
        kSecMatchSearchList as String: [keychain], kSecReturnRef as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne]
    var identity: CFTypeRef?
    try checked(SecItemCopyMatching(query as CFDictionary, &identity), "isolated-signing-identity")
    guard let identity else { throw ProbeFailure(check: "missing-signing-identity") }
    let parameters: [String: Any] = [
        try signingKey("kSecCodeSignerIdentity"): identity,
        try signingKey("kSecCodeSignerIdentifier"): identifier,
        try signingKey("kSecCodeSignerRequireTimestamp"): false]
    typealias Create = @convention(c) (CFDictionary, UInt32, UnsafeMutablePointer<CFTypeRef?>) -> OSStatus
    typealias Add = @convention(c) (CFTypeRef, SecStaticCode, UInt32) -> OSStatus
    let create = unsafeBitCast(try signingSymbol("SecCodeSignerCreate"), to: Create.self)
    let add = unsafeBitCast(try signingSymbol("SecCodeSignerAddSignature"), to: Add.self)
    var signer: CFTypeRef?, code: SecStaticCode?
    try checked(create(parameters as CFDictionary, 0, &signer), "create-signer")
    try checked(SecStaticCodeCreateWithPath(URL(fileURLWithPath: executable) as CFURL, [], &code), "open-code")
    guard let signer, let code else { throw ProbeFailure(check: "missing-signer-or-code") }
    try checked(add(signer, code, 0), "noninteractive-sign")
}
private func admin(_ arguments: [String]) throws {
    try require(arguments.count >= 3, "admin-arguments")
    let command = arguments[1], path = arguments[2]
    if command == "create" {
        try require(arguments.count == 4, "create-arguments")
        let password = try Data(contentsOf: URL(fileURLWithPath: arguments[3]))
        var keychain: SecKeychain?
        try password.withUnsafeBytes { bytes in
            try checked(SecKeychainCreate(path, UInt32(bytes.count), bytes.baseAddress, false, nil, &keychain),
                        "create-private-keychain")
        }
    } else if command == "import-sign" {
        try require(arguments.count == 8, "import-sign-arguments")
        let keychain = try openKeychain(path)
        let data = try Data(contentsOf: URL(fileURLWithPath: arguments[3]))
        var format = SecExternalFormat.formatPKCS12
        var itemType = SecExternalItemType.itemTypeAggregate
        var parameters = SecItemImportExportKeyParameters()
        parameters.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
        let passphrase = try String(contentsOfFile: arguments[7], encoding: .utf8)
            .trimmingCharacters(in: .newlines) as CFString
        parameters.passphrase = Unmanaged.passUnretained(passphrase)
        // Use the importer-owned default initial ACL. Never read or edit any ACL.
        try checked(SecItemImport(data as CFData, "p12" as CFString, &format, &itemType, [],
                                  &parameters, keychain, nil), "import-isolated-identity")
        try sign(arguments[4], keychain: keychain, identifier: arguments[6])
        try sign(arguments[5], keychain: keychain, identifier: arguments[6])
    } else if command == "delete" {
        try checked(SecKeychainDelete(try openKeychain(path)), "delete-owned-keychain")
    } else { throw ProbeFailure(check: "unknown-admin-command") }
    print("PASS admin-\(command)")
}
#else
import AppKit
import ImageIO

private func unwrapImageContext() throws -> CGContext {
    guard let context = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw ProbeFailure(check: "synthetic-image-context") }
    return context
}

// Presentation-only shims; storage, AES, Keychain, load, copy and flush are production code.
enum L10n {
    static func text(_ key: String, _ values: CVarArg...) -> String { key }
}
enum Presentation {
    static func countText(_ count: Int) -> String { String(count) }
    static func abbreviate(path: String, home: String) -> String { path }
    static func sizeText(_ bytes: UInt64) -> String { String(bytes) }
}
private final class SyntheticPasteboard: ClipboardPasteboardReading {
    private(set) var changeCount = 0
    let canReadWithoutPrompt = true
    var content: ClipboardContent?
    func readText() -> String? { if case .text(let text)? = content { return text }; return nil }
    func writeText(_ text: String) -> Bool { writeContent(.text(text)) }
    func readContent() -> ClipboardContent? { content }
    func writeContent(_ value: ClipboardContent) -> Bool { content = value; changeCount += 1; return true }
}
private struct LegacyEntry: Codable {
    let id: UUID
    let text: String
    let copiedAt: Date
    let sourceBundleID: String
    let sourceName: String
}
private struct LegacyArchive: Codable { let version: Int; let entries: [LegacyEntry] }
private struct Manifest: Codable { let entries: [ClipboardEntry] }
private let legacyID = UUID(uuidString: "E15A5AD0-7777-4444-AAAA-000000000001")!
private let textID = UUID(uuidString: "E15A5AD0-7777-4444-AAAA-000000000002")!
private let fileID = UUID(uuidString: "E15A5AD0-7777-4444-AAAA-000000000003")!
private let imageID = UUID(uuidString: "E15A5AD0-7777-4444-AAAA-000000000004")!
private let legacyText = "synthetic-legacy-body-clipboard-upgrade-\u{1F680}"
private let newText = "synthetic-new-body-clipboard-upgrade-\u{4E2D}\u{6587}"
private let sourceID = "test.oilfind.clipboard-upgrade"
private func waitFor(timeout: TimeInterval = 10, _ condition: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    try require(condition(), "async-deadline")
}
private func history(_ root: URL, storage: ClipboardHistoryPersisting,
                     pasteboard: SyntheticPasteboard) throws -> ClipboardHistory {
    // A unique suite never writes preferences into the user's standard defaults.
    guard let defaults = UserDefaults(suiteName: "test.oilfind.clipboard-upgrade.\(UUID().uuidString)")
    else { throw ProbeFailure(check: "isolated-defaults") }
    let result = ClipboardHistory(defaults: defaults, storage: storage, pasteboard: pasteboard,
                                  source: { (sourceID, "Synthetic") }, saveDelay: 3600,
                                  recoveryStorage: { storage })
    result.start()
    return result
}
private func inspect(_ url: URL, entries: [ClipboardEntry]) throws {
    let bytes = try Data(contentsOf: url)
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    try require((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600, "archive-mode-0600")
    for entry in entries {
        if !entry.text.isEmpty {
            try require(bytes.range(of: Data(entry.text.utf8)) == nil, "ciphertext-no-UTF8-body")
            try require(bytes.range(of: entry.text.data(using: .utf16LittleEndian)!) == nil, "ciphertext-no-UTF16-body")
        }
        if let image = entry.image { try require(bytes.range(of: image.data) == nil, "ciphertext-no-image-body") }
        for path in entry.filePaths ?? [] {
            try require(bytes.range(of: Data(path.utf8)) == nil, "ciphertext-no-file-path")
        }
    }
    print("PASS disk-ciphertext mode=0600 count=\(entries.count) sha256=\(digest(bytes))")
}

private func probeReleasePartition(_ command: String, root: URL, keychain: SecKeychain) throws {
    try require(Bundle.main.object(forInfoDictionaryKey: "OilFindUsesKeyService") == nil, "release-direct-keychain-path")
    let keys = ClipboardKeychain(keychain: keychain)
    let clips = ClipboardEncryptedStorage(io: ClipboardArchiveFile(url: root.appendingPathComponent("clipboard.encrypted")), keys: keys)
    let captures = CaptureArchive(directory: root.appendingPathComponent("captures"), keys: keys, existingMasterArchive: { false })
    let materials = CaptureArchive(directory: root.appendingPathComponent("capture-materials"), keys: keys,
                                   purpose: "materials", existingMasterArchive: { true })
    let screenshot = { (id: UUID) throws -> CaptureDocument in
        var document = CaptureDocument(original: try CaptureRaster(image: unwrapImageContext().makeImage()!))
        document.id = id
        document.annotations = [CaptureAnnotation(tool: .redact, rect: CGRect(x: 1, y: 2, width: 10, height: 8))]
        return document
    }
    let annotation = CaptureAnnotation(tool: .text, rect: CGRect(x: 1, y: 1, width: 20, height: 12), text: "Synthetic material")

    func readArchives(expectNew: Bool = false) throws {
        let entries = try captures.load()
        try require(entries.map(\.id) == (expectNew ? [imageID, legacyID] : [legacyID]), "release-screenshot-IDs")
        for entry in entries { try require(try captures.document(entry).annotations.first?.tool == .redact, "release-editable-screenshot") }
        let savedMaterials = try materials.load()
        try require(savedMaterials.count == 1, "release-material-count")
        try require(try materials.material(savedMaterials[0]).annotations.first?.text == annotation.text, "release-material-content")
        try require(try clips.load().first?.id == textID, "release-clipboard-content")
    }

    switch command {
    case "partition-seed":
        try clips.save([ClipboardEntry(id: textID, text: "Synthetic clipboard fixture")])
        try captures.save(screenshot(legacyID), retention: .init(), now: Date())
        try materials.save(CaptureMaterial(title: "Synthetic material", annotations: [annotation], resources: [:]), now: Date())
        try readArchives()
    case "partition-read-old", "partition-read-new":
        try readArchives(expectNew: command == "partition-read-new")
    case "partition-denied", "partition-authorize", "partition-cancel":
        #if UPGRADE_V1
        throw ProbeFailure(check: "release-recovery-requires-new-storage")
        #else
        let history = CaptureHistory(archive: captures, materialArchive: materials,
                                     authorizationKeys: ClipboardKeychain(allowsInteraction: true, keychain: keychain))
        history.load()
        try waitFor { history.pending == 0 }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ClipboardKeyService.service, kSecAttrAccount as String: ClipboardKeyService.account,
            kSecMatchSearchList as String: [keychain], kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        let archiveCategory = history.failure?.rawValue ?? "none"
        try require(history.failure == .keychainUnavailable && history.needsPersistenceAccess,
                    "release-silent-partition-denial category=\(archiveCategory) OSStatus=\(status)")
        let partitionDenied: OSStatus = -2147416032 // CSSMERR_CSP_OPERATION_AUTH_DENIED
        try require([errSecInteractionNotAllowed, errSecAuthFailed, partitionDenied].contains(status), "release-system-denial OSStatus=\(status)")
        print("PASS release-silent-partition-denial OSStatus=\(status)")
        if command != "partition-denied" {
            history.requestPersistenceAccess()
            try waitFor(timeout: 120) { !history.requestingPersistenceAccess }
        }
        if command == "partition-authorize" {
            try require(history.failure == nil && !history.needsPersistenceAccess, "release-durable-authorization")
            try readArchives()
        } else {
            var saved: Bool?
            history.save(try screenshot(imageID)) { saved = $0 }
            history.save(CaptureMaterial(title: "Rejected material", annotations: [annotation], resources: [:]))
            try waitFor { history.pending == 0 }
            try require(saved == false && history.failure == .keychainUnavailable, "release-denial-protects-capture-and-material")
            do {
                _ = try clips.load()
                throw ProbeFailure(check: "release-denial-protects-clipboard")
            } catch ClipboardFailure.keychainUnavailable {}
            do {
                try clips.save([])
                throw ProbeFailure(check: "release-denial-blocks-clipboard-write")
            } catch ClipboardFailure.preservedArchive {}
        }
        #endif
    case "partition-write-new":
        try readArchives()
        let history = CaptureHistory(archive: captures, materialArchive: materials)
        var saved: Bool?
        history.save(try screenshot(imageID)) { saved = $0 }
        try waitFor { saved != nil }
        try require(saved == true, "release-new-screenshot-saved")
    default:
        throw ProbeFailure(check: "unknown-release-partition-command")
    }
    print("PASS \(command)")
}

private func probe(_ arguments: [String]) throws {
    try require(arguments.count == 4, "probe-arguments")
    let command = arguments[1], root = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let keychain = try openKeychain(arguments[3])
    if command.hasPrefix("partition-") { return try probeReleasePartition(command, root: root, keychain: keychain) }
    let archiveURL = root.appendingPathComponent("history.encrypted")
    let io = ClipboardArchiveFile(url: archiveURL)
    let keys = ClipboardKeychain(service: sourceID, keychain: keychain)
    let storage = ClipboardEncryptedStorage(io: io, keys: keys)
    let manifestURL = root.appendingPathComponent("manifest.plist")
    let board = SyntheticPasteboard()
    if command == "createlegacy" {
        #if UPGRADE_V1
        let entry = LegacyEntry(id: legacyID, text: legacyText, copiedAt: Date().addingTimeInterval(-1),
                                sourceBundleID: sourceID, sourceName: "Synthetic")
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        let plaintext = try encoder.encode(LegacyArchive(version: 1, entries: [entry]))
        let plist = try PropertyListSerialization.propertyList(from: plaintext, options: [], format: nil) as! [String: Any]
        let values = plist["entries"] as! [[String: Any]]
        try require(values[0]["filePaths"] == nil, "legacy-omits-filePaths")
        let key = try keys.key(createIfMissing: true)
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: Data("OilFindClipboard.v1".utf8))
        try io.writeAtomically(sealed.combined!)
        try require(try storage.load().first?.id == legacyID, "legacy-real-storage-readback")
        try inspect(archiveURL, entries: [ClipboardEntry(id: legacyID, text: legacyText)])
        var document = CaptureDocument(original: try CaptureRaster(image: unwrapImageContext().makeImage()!))
        document.id = legacyID; document.title = "Synthetic editable screenshot"
        document.annotations = [CaptureAnnotation(tool: .text, rect: CGRect(x: 1, y: 1, width: 20, height: 12), fontSize: 8, text: "Original layer")]
        let captures = CaptureArchive(directory: root.appendingPathComponent("captures"), keys: keys, existingMasterArchive: { true })
        try captures.save(document, retention: .init(), now: Date())
        print("PASS createlegacy version=1 count=1")
        #else
        throw ProbeFailure(check: "createlegacy-requires-v1-binary")
        #endif
    } else if command == "upgrade" {
        #if UPGRADE_V1
        throw ProbeFailure(check: "upgrade-requires-v2-binary")
        #else
        let original = try Data(contentsOf: archiveURL)
        let captures = CaptureArchive(directory: root.appendingPathComponent("captures"), keys: keys, existingMasterArchive: { true })
        try captures.load()
        var document = try captures.document(captures.entries[0])
        try require(document.id == legacyID && document.annotations.count == 1, "capture-editable-old-build-restore")
        document.annotations.append(CaptureAnnotation(tool: .redact, rect: CGRect(x: 2, y: 3, width: 10, height: 8)))
        try captures.save(document, retention: .init(), now: Date())
        let result = try history(root, storage: storage, pasteboard: board)
        try waitFor { !result.entries.isEmpty || result.error != nil }
        try require(result.error == nil && result.entries.count == 1, "v2-legacy-load")
        try require(result.entries[0].id == legacyID && result.entries[0].text == legacyText
                    && result.entries[0].filePaths == nil, "v2-legacy-ID-content")
        let fileURL = root.appendingPathComponent("synthetic-reference.txt")
        try Data("synthetic-file-body-never-captured".utf8).write(to: fileURL)
        let text = ClipboardEntry(id: textID, text: newText, sourceBundleID: sourceID, sourceName: "Synthetic")
        let files = ClipboardEntry(id: fileID, content: .files([fileURL.path, root.path]),
                                   sourceBundleID: sourceID, sourceName: "Synthetic")
        var textOutcome: ClipboardCopyOutcome?
        result.copy(text, isCurrent: { true }) { textOutcome = $0 }
        try require(textOutcome == .copied, "text-copy-synchronous")
        var filesOutcome: ClipboardCopyOutcome?
        result.copy(files, isCurrent: { true }) { filesOutcome = $0 }
        try waitFor { filesOutcome != nil }
        try require(filesOutcome == .copied && board.content == files.content, "files-copy-asynchronous")
        let context = try unwrapImageContext()
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let bytes = NSMutableData()
        guard let frame = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
        else { throw ProbeFailure(check: "synthetic-image-encode") }
        CGImageDestinationAddImage(destination, frame, nil)
        try require(CGImageDestinationFinalize(destination), "synthetic-image-finalize")
        guard let image = ClipboardImage(data: bytes as Data) else { throw ProbeFailure(check: "synthetic-image-decode") }
        let picture = ClipboardEntry(id: imageID, content: .image(image), sourceBundleID: sourceID, sourceName: "Synthetic")
        var imageOutcome: ClipboardCopyOutcome?
        result.copy(picture) { imageOutcome = $0 }
        try waitFor { imageOutcome != nil }
        try require(imageOutcome == .copied && board.content == picture.content, "image-copy-asynchronous")
        try require(result.entries.count == 4 && result.error == nil, "v2-memory-entries")
        // The one-hour debounce means only stop() may persist these edits.
        try require(try Data(contentsOf: archiveURL) == original, "archive-unchanged-before-stop")
        let expected = result.entries
        try PropertyListEncoder().encode(Manifest(entries: expected)).write(to: manifestURL, options: .atomic)
        result.stop()
        try require(result.error == nil, "stop-flush-success")
        try require(try Data(contentsOf: archiveURL) != original, "stop-flush-wrote-disk")
        try inspect(archiveURL, entries: expected)
        print("PASS upgrade stop-flush count=4 includes=image")
        #endif
    } else if command == "restore" {
        let expected = try PropertyListDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL)).entries
        let captures = CaptureArchive(directory: root.appendingPathComponent("captures"), keys: keys, existingMasterArchive: { true })
        try captures.load()
        let document = try captures.document(captures.entries[0])
        try require(document.annotations.count == 2 && document.annotations[1].tool == .redact, "capture-editable-restart-restore")
        let result = try history(root, storage: storage, pasteboard: board)
        try waitFor { !result.entries.isEmpty || result.error != nil }
        try require(result.error == nil && result.entries == expected, "cross-process-all-IDs-content-metadata")
        try require(Set(result.entries.map(\.id)) == Set([legacyID, textID, fileID, imageID]), "restore-four-IDs")
        result.stop()
        try inspect(archiveURL, entries: expected)
        print("PASS restore independent-process count=4 includes=image")
    } else if command == "missing" || command == "corrupt" || command == "denied" {
        let original = try Data(contentsOf: archiveURL)
        let failureKeys = command == "missing"
            ? ClipboardKeychain(service: sourceID + ".absent", keychain: keychain) : keys
        if command == "missing" || command == "denied" {
            do {
                _ = try failureKeys.key(createIfMissing: false)
                throw ProbeFailure(check: "expected-real-keychain-denial")
            } catch let failure as ClipboardFailure {
                try require(failure == (command == "missing" ? .keyUnavailable : .keychainUnavailable),
                            "expected-keychain-failure-kind")
            }
        }
        let protected = ClipboardEncryptedStorage(io: io, keys: failureKeys)
        let result = try history(root, storage: protected, pasteboard: board)
        try waitFor { result.error != nil }
        let expectedFailure: ClipboardFailure = command == "missing" ? .keyUnavailable
            : command == "corrupt" ? .corruptArchive : .keychainUnavailable
        try require(result.error == expectedFailure.localizedDescription, "history-failure-kind")
        result.clear()
        var outcome: ClipboardCopyOutcome?
        result.copy(ClipboardEntry(text: newText)) { outcome = $0 }
        try require(outcome == .copied, "failure-memory-only-edit")
        result.stop()
        try require(try Data(contentsOf: archiveURL) == original, "failure-keeps-original-file")
        do {
            try protected.save([])
            throw ProbeFailure(check: "protected-save-must-fail")
        } catch let failure as ClipboardFailure {
            try require(failure == .preservedArchive, "protected-save-rejection")
        }
        print("PASS \(command) original-preserved sha256=\(digest(original))")
    } else { throw ProbeFailure(check: "unknown-probe-command") }
}
#endif

@main private enum Main {
    static func main() {
        do {
            // Only the explicit recovery phase may temporarily enable interaction.
            try checked(SecKeychainSetUserInteractionAllowed(false), "disable-security-UI")
            #if KEYCHAIN_ADMIN
            try admin(CommandLine.arguments)
            #else
            try probe(CommandLine.arguments)
            #endif
        } catch {
            let check = (error as? ProbeFailure)?.check ?? "operation-failed"
            fputs("FAIL \(check)\n", stderr)
            exit(1)
        }
    }
}
