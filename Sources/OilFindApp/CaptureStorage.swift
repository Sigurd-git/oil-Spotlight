import Foundation
import CryptoKit
import Combine
import OSLog

struct CaptureRetention: Equatable {
    var days = 7, count = 100, bytes = 256 * 1024 * 1024
    init(days: Int = 7, count: Int = 100, bytes: Int = 256 * 1024 * 1024) {
        self.days = min(365, max(1, days)); self.count = min(1000, max(1, count)); self.bytes = max(1, bytes)
    }
}

struct CaptureArchiveEntry: Identifiable, Codable, Equatable {
    let id: UUID, blob: UUID
    let title: String, updatedAt: Date, width: Int, height: Int, bytes: Int
}

// All methods are confined to the history queue. The encrypted manifest commits
// new immutable blobs before removing any previous version.
final class CaptureArchive {
    static let historyFolder = "captures", materialFolder = "capture-materials"
    static var defaultDirectory: URL { ClipboardArchiveFile.defaultURL.deletingLastPathComponent().appendingPathComponent(historyFolder, isDirectory: true) }
    static var materialDirectory: URL { defaultDirectory.deletingLastPathComponent().appendingPathComponent(materialFolder, isDirectory: true) }
    let directory: URL
    private let keys: ClipboardKeyProviding, purpose: String
    private let existingMasterArchive: () -> Bool
    var beforeIndexCommit: (() throws -> Void)?
    private enum Payload { case document, material, thumbnail }
    private var failedPayload: (CaptureArchiveEntry, Payload)?
    private(set) var failure: CaptureFailure?
    private(set) var entries: [CaptureArchiveEntry] = []
    private var loaded = false
    init(directory: URL = CaptureArchive.defaultDirectory, keys: ClipboardKeyProviding = ClipboardKeychain(), purpose: String = "history",
         existingMasterArchive: @escaping () -> Bool = { FileManager.default.fileExists(atPath: ClipboardArchiveFile.defaultURL.path) }) {
        self.directory = directory; self.keys = keys; self.purpose = purpose; self.existingMasterArchive = existingMasterArchive
    }
    private var index: URL { directory.appendingPathComponent("index.encrypted") }
    private func key(requireExisting: Bool = false) throws -> SymmetricKey {
        let mayCreate: Bool
        do {
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            mayCreate = !requireExisting && !files.contains { $0.pathExtension == "encrypted" } && !existingMasterArchive()
        } catch {
            failure = .readFailed
            throw CaptureFailure.readFailed
        }
        let master: SymmetricKey
        do { master = try keys.key(createIfMissing: mayCreate) }
        catch {
            let cause = CaptureFailure.fromKeyError(error)
            failure = cause
            throw cause
        }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: Data("OilFindCapture.v1".utf8), info: Data(purpose.utf8), outputByteCount: 32)
    }
    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }
    private func encode<T: Encodable>(_ value: T) throws -> Data { let encoder = PropertyListEncoder(); encoder.outputFormat = .binary; return try encoder.encode(value) }
    private func seal(_ plain: Data, key: SymmetricKey) throws -> Data {
        guard let data = try AES.GCM.seal(plain, using: key, authenticating: Data(("OilFindCapture.v1:" + purpose).utf8)).combined else { throw CaptureFailure.storage }
        return data
    }
    private func open(_ url: URL, limit: Int, key: SymmetricKey) throws -> Data {
        let data: Data
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= limit else { throw CaptureFailure.corruptArchive }
            data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= limit else { throw CaptureFailure.corruptArchive }
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            throw CaptureFailure.corruptArchive
        }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(("OilFindCapture.v1:" + purpose).utf8))
        } catch { throw CaptureFailure.corruptArchive }
    }
    private func write(_ data: Data, to url: URL) throws {
        let temporary = directory.appendingPathComponent(UUID().uuidString + ".temporary")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary) }
        else { try FileManager.default.moveItem(at: temporary, to: url) }
    }
    @discardableResult func load() throws -> [CaptureArchiveEntry] {
        if let failure { throw failure }
        do {
            try prepare()
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            if files.contains(where: { $0.lastPathComponent == index.lastPathComponent }) {
                let data = try open(index, limit: 16 * 1024 * 1024, key: key())
                let decoded = try PropertyListDecoder().decode([CaptureArchiveEntry].self, from: data)
                guard decoded.count <= 1000, Set(decoded.map(\.id)).count == decoded.count,
                      decoded.allSatisfy({ $0.title.utf8.count <= 4096 && $0.bytes > 0 && $0.bytes <= 96 * 1024 * 1024 && CaptureRaster.accepts(width: $0.width, height: $0.height) }) else { throw CaptureFailure.corruptArchive }
                entries = decoded
            } else {
                guard files.allSatisfy({ $0.pathExtension != "encrypted" }) else { throw CaptureFailure.corruptArchive }
                entries = []
            }
            loaded = true; return entries
        } catch {
            let cause = readFailure(error)
            failure = cause
            throw cause
        }
    }
    func document(_ entry: CaptureArchiveEntry) throws -> CaptureDocument {
        try read(entry, payload: .document) {
            let value = try PropertyListDecoder().decode(CaptureDocument.self, from: open(blob(entry.blob), limit: 96 * 1024 * 1024, key: key()))
            guard value.valid, value.id == entry.id else { throw CaptureFailure.corruptArchive }
            return value
        }
    }
    func material(_ entry: CaptureArchiveEntry) throws -> CaptureMaterial {
        try read(entry, payload: .material) {
            let value = try PropertyListDecoder().decode(CaptureMaterial.self, from: open(blob(entry.blob), limit: 96 * 1024 * 1024, key: key()))
            guard value.valid, value.id == entry.id else { throw CaptureFailure.corruptArchive }
            return value
        }
    }
    func thumbnail(_ entry: CaptureArchiveEntry) throws -> CaptureRaster {
        try read(entry, payload: .thumbnail) {
            let data = try open(blob(entry.blob, thumbnail: true), limit: 2 * 1024 * 1024, key: key())
            do { return try CaptureRaster(data: data) } catch { throw CaptureFailure.corruptArchive }
        }
    }
    private func read<T>(_ entry: CaptureArchiveEntry, payload: Payload, operation: () throws -> T) throws -> T {
        if let failure { throw failure }
        guard entries.contains(where: { $0.blob == entry.blob }) else { throw CaptureFailure.invalidImage }
        do { return try operation() } catch {
            let cause = readFailure(error)
            failure = cause
            failedPayload = (entry, payload)
            throw cause
        }
    }
    private func readFailure(_ error: Error) -> CaptureFailure {
        if error is DecodingError || (error as? CaptureFailure) == .invalidImage { return .corruptArchive }
        return (error as? CaptureFailure) ?? .readFailed
    }
    private func blob(_ id: UUID, thumbnail: Bool = false) -> URL { directory.appendingPathComponent(id.uuidString + (thumbnail ? ".thumbnail" : "") + ".encrypted") }
    func save(_ document: CaptureDocument, retention: CaptureRetention, now: Date) throws {
        guard document.valid else { throw CaptureFailure.invalidImage }
        let thumb = try CaptureRenderer.encode(CaptureRenderer.image(document, maximumDimension: 240), type: .png)
        try save(id: document.id, title: document.title, date: now, width: Int(document.crop.width), height: Int(document.crop.height), data: encode(document), thumbnail: thumb, retention: retention, now: now)
    }
    func save(_ material: CaptureMaterial, now: Date) throws {
        guard material.valid else { throw CaptureFailure.invalidImage }
        // A material stores annotation objects and selected resources, never a base image.
        try save(id: material.id, title: material.title, date: now, width: 1, height: 1, data: encode(material), thumbnail: Data(), retention: .init(days: 365, count: 1000), now: now)
    }
    private func save(id: UUID, title: String, date: Date, width: Int, height: Int, data: Data, thumbnail: Data, retention: CaptureRetention, now: Date) throws {
        if let failure { throw failure }
        if !loaded { try load() }
        let key = try key(), blobID = UUID(), sealed = try seal(data, key: key), sealedThumbnail = try seal(thumbnail, key: key)
        let size = sealed.count + sealedThumbnail.count
        let entry = CaptureArchiveEntry(id: id, blob: blobID, title: title, updatedAt: date, width: width, height: height, bytes: size)
        guard size <= 96 * 1024 * 1024, size + (try encode([entry])).count + 28 <= retention.bytes else { throw CaptureFailure.capacity }
        do {
            try write(sealed, to: blob(blobID)); try write(sealedThumbnail, to: blob(blobID, thumbnail: true))
            var next = entries.filter { $0.id != id }
            next.insert(entry, at: 0)
            try commit(pruned(next, retention: retention, now: now), key: key)
        } catch {
            // Never touch old versions when the index transaction fails.
            if !entries.contains(where: { $0.blob == blobID }) { try? FileManager.default.removeItem(at: blob(blobID)); try? FileManager.default.removeItem(at: blob(blobID, thumbnail: true)) }
            throw (error as? CaptureFailure) ?? CaptureFailure.writeFailed
        }
    }
    private func pruned(_ source: [CaptureArchiveEntry], retention: CaptureRetention, now: Date) throws -> [CaptureArchiveEntry] {
        var bytes = 0
        // The manifest records save order, which remains correct across clock
        // corrections. Always retain the newly inserted document first.
        var next = Array(source.filter { entry in
            guard (purpose == "materials" || entry.updatedAt > now.addingTimeInterval(-Double(retention.days) * 86400)), bytes + entry.bytes <= retention.bytes else { return false }
            bytes += entry.bytes; return true
        }.prefix(retention.count))
        var retainedBytes = next.reduce(0) { $0 + $1.bytes }
        while !next.isEmpty {
            if retainedBytes + (try encode(next)).count + 28 <= retention.bytes { break }
            retainedBytes -= next.removeLast().bytes
        }
        return next
    }
    func prune(retention: CaptureRetention, now: Date) throws {
        if let failure { throw failure }
        if !loaded { try load() }
        let next = try pruned(entries, retention: retention, now: now)
        if next != entries { try commit(next, key: key()) }
    }
    func remove(_ id: UUID?) throws {
        if let failure { throw failure }
        if !loaded { try load() }
        try commit(id.map { id in entries.filter { $0.id != id } } ?? [], key: key())
    }
    private func commit(_ next: [CaptureArchiveEntry], key: SymmetricKey) throws {
        do {
            try beforeIndexCommit?()
            try write(seal(encode(next), key: key), to: index)
        } catch { throw CaptureFailure.writeFailed }
        let previous = entries; entries = next
        for old in previous where !next.contains(where: { $0.blob == old.blob }) {
            try? FileManager.default.removeItem(at: blob(old.blob)); try? FileManager.default.removeItem(at: blob(old.blob, thumbnail: true))
        }
    }
    func retryLoad() throws {
        let needsExistingKey = failure == .keyUnavailable || failure == .keychainUnavailable
        failure = nil; loaded = false
        try load()
        // A failed first save can leave an empty archive. Verify the same key
        // silently even when this reload had no encrypted index to authenticate.
        if needsExistingKey && entries.isEmpty { _ = try key(requireExisting: true) }
        if let (entry, payload) = failedPayload, entries.contains(where: { $0.blob == entry.blob }) {
            switch payload {
            case .document: _ = try document(entry)
            case .material: _ = try material(entry)
            case .thumbnail: _ = try thumbnail(entry)
            }
        }
        failedPayload = nil
    }
}

final class CaptureHistory: ObservableObject {
    @Published private(set) var entries: [CaptureArchiveEntry] = []
    @Published private(set) var materials: [CaptureArchiveEntry] = []
    @Published private(set) var failure: CaptureFailure?
    @Published private(set) var needsPersistenceAccess = false
    @Published private(set) var requestingPersistenceAccess = false
    @Published private(set) var pending = 0
    var error: String? { failure?.localizedDescription }
    private let queue = DispatchQueue(label: "com.oiloil.find.capture-storage", qos: .utility)
    private static let log = Logger(subsystem: "com.oiloil.find", category: "CaptureStorage")
    private let archive: CaptureArchive, materialArchive: CaptureArchive
    private let authorizationKeys: ClipboardKeyProviding
    private var loaded = false
    private var snapshotThumbnail: CaptureRaster?
    var enabled = true
    var retention = CaptureRetention()
    init(archive: CaptureArchive = CaptureArchive(),
         materialArchive: CaptureArchive = CaptureArchive(directory: CaptureArchive.materialDirectory, purpose: "materials"),
         authorizationKeys: ClipboardKeyProviding = ClipboardKeychain(allowsInteraction: true)) {
        self.archive = archive; self.materialArchive = materialArchive
        self.authorizationKeys = authorizationKeys
    }
    func load() {
        guard !loaded else { return }; loaded = true
        let retention = self.retention
        perform { [self] in
            try loadArchives { _ = try $0.load() }
            try archive.prune(retention: retention, now: Date())
        }
    }
    private func loadArchives(_ load: (CaptureArchive) throws -> Void) throws {
        var firstFailure: Error?
        for archive in [archive, materialArchive] {
            do { try load(archive) } catch { if firstFailure == nil { firstFailure = error } }
        }
        if let firstFailure { throw firstFailure }
    }
    private func updateFailure(_ cause: Error?, archiveFailure: CaptureFailure?, materialFailure: CaptureFailure?) {
        let operationFailure = cause.map { ($0 as? CaptureFailure) ?? .storage }
        let primary = archiveFailure ?? materialFailure ?? operationFailure
        needsPersistenceAccess = [archiveFailure, materialFailure, operationFailure].contains(CaptureFailure.keychainUnavailable)
        if let primary, primary != failure { Self.log.error("capture archive failed category=\(primary.rawValue, privacy: .public)") }
        failure = primary
    }
    private func perform(_ work: @escaping () throws -> Void, completion: ((Bool) -> Void)? = nil) {
        pending += 1
        queue.async { [self] in
            let failure: Error?; do { try work(); failure = nil } catch { failure = error }
            let entries = archive.entries, materials = materialArchive.entries
            let archiveFailure = archive.failure, materialFailure = materialArchive.failure
            DispatchQueue.main.async { [self] in
                pending -= 1; self.entries = entries; self.materials = materials
                updateFailure(failure, archiveFailure: archiveFailure, materialFailure: materialFailure)
                completion?(failure == nil)
            }
        }
    }
    func save(_ document: CaptureDocument, completion: @escaping (Bool) -> Void) {
        guard enabled else { completion(true); return }
        let retention = self.retention
        perform({ [archive] in try archive.save(document, retention: retention, now: Date()) }, completion: completion)
    }
    func save(_ material: CaptureMaterial) { perform { [materialArchive] in try materialArchive.save(material, now: Date()) } }
    func configure(enabled: Bool, retention: CaptureRetention) {
        self.enabled = enabled; self.retention = retention
        if loaded { perform { [archive] in try archive.prune(retention: retention, now: Date()) } }
    }
    func remove(_ id: UUID?) { perform { [archive] in try archive.remove(id) } }
    func retry() {
        guard pending == 0 else { return }
        perform { [self] in try loadArchives { try $0.retryLoad() } }
    }
    func requestPersistenceAccess() {
        guard needsPersistenceAccess, pending == 0 else { return }
        requestingPersistenceAccess = true
        perform({ [self] in
            // Only this explicit settings action may show system UI. The key
            // is never replaced or cached by the interactive provider.
            do { _ = try authorizationKeys.key(createIfMissing: false) }
            catch {
                let failure = CaptureFailure.fromKeyError(error)
                if failure != .keyUnavailable { throw failure }
                // The key may have been removed since the original failure.
                try loadArchives { try $0.retryLoad() }
                throw failure
            }
            // Restore persistence only when the regular silent path can open
            // both existing indexes. An "Allow Once" prompt may be insufficient.
            try loadArchives { try $0.retryLoad() }
        }, completion: { [self] _ in requestingPersistenceAccess = false })
    }
    func read(_ entry: CaptureArchiveEntry, completion: @escaping (Result<CaptureDocument, Error>) -> Void) {
        read({ [archive] in try archive.document(entry) }, completion: completion)
    }
    func readMaterial(_ entry: CaptureArchiveEntry, completion: @escaping (Result<CaptureMaterial, Error>) -> Void) {
        read({ [materialArchive] in try materialArchive.material(entry) }, completion: completion)
    }
    func thumbnail(_ entry: CaptureArchiveEntry, completion: @escaping (CaptureRaster?) -> Void) {
        if let snapshotThumbnail { completion(snapshotThumbnail); return }
        read({ [archive] in try archive.thumbnail(entry) }) { result in completion(try? result.get()) }
    }
    private func read<T>(_ work: @escaping () throws -> T, completion: @escaping (Result<T, Error>) -> Void) {
        queue.async { [self] in
            let result = Result(catching: work)
            let archiveFailure = archive.failure, materialFailure = materialArchive.failure
            DispatchQueue.main.async { [self] in
                if case .failure(let error) = result { updateFailure(error, archiveFailure: archiveFailure, materialFailure: materialFailure) }
                completion(result)
            }
        }
    }
    #if DEBUG
    func prepareSnapshot(_ entries: [CaptureArchiveEntry], thumbnail: CaptureRaster) {
        loaded = true; self.entries = entries; snapshotThumbnail = thumbnail
    }
    #endif
    func flush() { queue.sync {} }
}
