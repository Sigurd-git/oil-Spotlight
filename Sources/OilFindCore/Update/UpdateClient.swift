import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public final class UpdateClient {
    public static let latestURL = URL(string: "https://find.oiloil.org/updates/latest-v2.json")!
    private let manifestURL: URL
    private let version: String
    private let allowLocalhost: Bool
    private let spotlight: Bool
    public init(version: String, manifestURL: URL = UpdateClient.latestURL, allowLocalhost: Bool = false) {
        self.version = version; self.manifestURL = manifestURL; self.allowLocalhost = allowLocalhost
        spotlight = false
    }
    public init(spotlightVersion version: String) {
        self.version = version; manifestURL = SpotlightRelease.releasesAPI; allowLocalhost = false
        spotlight = true
    }
    private func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil; config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 600
        config.httpAdditionalHeaders = ["User-Agent": (spotlight ? "oil-spotlight/" : "OilFind/") + version, "Accept-Language": ""]
        return config
    }
    public func check() async throws -> UpdateManifest {
        if spotlight { return try await checkSpotlight() }
        guard UpdateManifest.validURL(manifestURL, allowLocalhost: allowLocalhost) else { throw UpdateFailure.other }
        let (data, response) = try await read(URLRequest(url: manifestURL))
        guard response.statusCode == 200 else { throw UpdateFailure.network }
        let manifest = try UpdateManifest.parse(data, allowLocalhost: allowLocalhost)
        guard manifest.url.host == manifestURL.host else { throw UpdateFailure.other }
        return manifest
    }
    private func checkSpotlight() async throws -> UpdateManifest {
        var url = URLComponents(url: manifestURL, resolvingAgainstBaseURL: false)!
        // GitHub's public API responses may be cached at the edge between releases.
        let check = UUID().uuidString
        var page = 0
        var newest: (SpotlightRelease.Release, SemanticVersion)?
        var hasNext = true
        while hasNext {
            page += 1
            url.queryItems = [URLQueryItem(name: "per_page", value: "30"), URLQueryItem(name: "page", value: String(page)),
                              URLQueryItem(name: "check", value: check)]
            var request = URLRequest(url: url.url!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (data, response) = try await read(request)
            if response.statusCode == 404, page == 1 { throw UpdateFailure.noRelease }
            guard response.statusCode == 200 else { throw UpdateFailure.network }
            if let candidate = try SpotlightRelease.newest(in: data), newest.map({ $0.1 < candidate.1 }) ?? true {
                newest = candidate
            }
            hasNext = response.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true
        }
        // Check the newest published release before validating its assets.
        // An incomplete release must never fall back to an older "latest" version.
        guard let newest else { throw UpdateFailure.noRelease }
        let release = try SpotlightRelease(release: newest.0)
        let (metadata, response) = try await read(URLRequest(url: release.metadata.browserDownloadURL), githubAsset: true)
        guard response.statusCode == 200 else {
            throw response.statusCode == 404 || response.statusCode == 410 ? UpdateFailure.releaseIncomplete : UpdateFailure.network
        }
        return try release.checkedManifest(metadata)
    }
    private func read(_ request: URLRequest, githubAsset: Bool = false) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: configuration(), delegate: UpdateRedirect(githubAsset: githubAsset), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw UpdateFailure.network }
        guard let response = response as? HTTPURLResponse else { throw UpdateFailure.network }
        return (data, response)
    }
    // The returned directory belongs to the caller and must be removed after use.
    public func download(_ manifest: UpdateManifest, progress: @escaping (Double) -> Void) async throws -> URL {
        guard UpdateManifest.validURL(manifest.url, allowLocalhost: allowLocalhost) else { throw UpdateFailure.other }
        if spotlight, !SpotlightRelease.isArchiveURL(manifest) { throw UpdateFailure.releaseIncomplete }
        let fileName = spotlight && manifest.url.pathExtension == "dmg" ? "update.dmg" : "update.zip"
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = UpdateDownload(size: manifest.size, fileName: fileName, githubAsset: spotlight, progress: progress) { continuation.resume(with: $0) }
            let session = URLSession(configuration: configuration(), delegate: delegate, delegateQueue: nil)
            session.downloadTask(with: manifest.url).resume()
        }
    }
}

private class UpdateRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let githubAsset: Bool
    init(githubAsset: Bool) { self.githubAsset = githubAsset }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard githubAsset, response.url?.host == "github.com", let next = request.url,
              UpdateManifest.validURL(next, allowLocalhost: false), next.port == nil || next.port == 443,
              ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(next.host ?? "") else {
            completionHandler(nil); return
        }
        completionHandler(request)
    }
}

private final class UpdateDownload: UpdateRedirect, URLSessionDownloadDelegate, @unchecked Sendable {
    private let size: Int64
    private let fileName: String
    private let progress: (Double) -> Void
    private var completion: ((Result<URL, Error>) -> Void)?
    private var failure: UpdateFailure?
    init(size: Int64, fileName: String, githubAsset: Bool, progress: @escaping (Double) -> Void, completion: @escaping (Result<URL, Error>) -> Void) {
        self.size = size; self.fileName = fileName; self.progress = progress; self.completion = completion
        super.init(githubAsset: githubAsset)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > size { failure = .integrity; downloadTask.cancel() }
        else { progress(min(1, Double(totalBytesWritten) / Double(size))) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { finish(session, .failure(UpdateFailure.network)); return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("oilfind-download-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let archive = directory.appendingPathComponent(fileName)
            try FileManager.default.moveItem(at: location, to: archive)
            finish(session, .success(archive))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            finish(session, .failure(UpdateFailure.other))
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(session, .failure(failure ?? (error is URLError ? UpdateFailure.network : UpdateFailure.other))) }
    }
    private func finish(_ session: URLSession, _ result: Result<URL, Error>) {
        let callback = completion; completion = nil
        callback?(result); session.finishTasksAndInvalidate()
    }
}
