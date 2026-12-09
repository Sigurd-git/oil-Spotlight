import Foundation

public struct SpotlightRelease {
    public static let channel = "spotlight-fork"
    public static let repository = "Sigurd-git/oil-Spotlight"
    public static let releasesURL = URL(string: "https://github.com/" + repository + "/releases")!
    static let releasesAPI = URL(string: "https://api.github.com/repos/" + repository + "/releases")!
    static let manifestName = "oil-spotlight-update.json"
    private static let firstDiskImage = SemanticVersion("1.8.4")!

    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL
        let size: Int64
        let state: String
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name, size, state, digest
            case browserDownloadURL = "browser_download_url"
        }
    }

    struct Release: Decodable {
        let tag: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case draft, prerelease, assets
            case tag = "tag_name"
        }

        var version: SemanticVersion? {
            let prefix = "spotlight-v"
            guard !draft, !prerelease, tag.hasPrefix(prefix) else { return nil }
            let text = String(tag.dropFirst(prefix.count))
            guard text.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }) else { return nil }
            return SemanticVersion(text)
        }
    }

    let version: String
    let metadata: Asset
    let archive: Asset

    static func newest(in data: Data) throws -> (Release, SemanticVersion)? {
        guard data.count <= 8_388_608, let releases = try? JSONDecoder().decode([Release].self, from: data) else {
            throw UpdateFailure.releaseIncomplete
        }
        return releases.compactMap { release in release.version.map { (release, $0) } }.max { $0.1 < $1.1 }
    }

    init(release: Release) throws {
        guard let version = release.version,
              let metadata = Self.asset(named: Self.manifestName, in: release, version: version.text),
              metadata.size <= 1_048_576,
              let archive = Self.asset(named: Self.archiveName(version), in: release, version: version.text) else {
            throw UpdateFailure.releaseIncomplete
        }
        self.version = version.text
        self.metadata = metadata
        self.archive = archive
    }

    private static func asset(named name: String, in release: Release, version: String) -> Asset? {
        let matches = release.assets.filter { $0.name == name }
        guard matches.count == 1, let asset = matches.first, asset.size > 0, asset.state == "uploaded",
              asset.browserDownloadURL == assetURL(version: version, name: name) else { return nil }
        return asset
    }

    private static func archiveName(_ version: SemanticVersion) -> String {
        "oil-spotlight-\(version.text).\(version < firstDiskImage ? "zip" : "dmg")"
    }

    static func assetURL(version: String, name: String) -> URL {
        releasesURL.appendingPathComponent("download").appendingPathComponent("spotlight-v" + version).appendingPathComponent(name)
    }

    static func isArchiveURL(_ manifest: UpdateManifest) -> Bool {
        guard let version = SemanticVersion(manifest.version) else { return false }
        return manifest.url == assetURL(version: version.text, name: archiveName(version))
    }

    func checkedManifest(_ data: Data) throws -> UpdateManifest {
        guard Int64(data.count) == metadata.size, let manifest = try? UpdateManifest.parse(data),
              manifest.version == version, manifest.build > 0, manifest.url == archive.browserDownloadURL,
              manifest.size == archive.size, archive.digest == "sha256:" + manifest.sha256 else {
            throw UpdateFailure.releaseIncomplete
        }
        return manifest
    }

    public enum Availability: Equatable {
        case current, available, requiresNewerSystem
    }

    public static func availability(of manifest: UpdateManifest, current: UpdateVersion,
                                    system: OperatingSystemVersion) throws -> Availability {
        if manifest.release == current {
            guard manifest.supports(system) else { throw UpdateFailure.releaseIncomplete }
            return .current
        }
        // A behind-the-client release can be a stale response or an unpublished build.
        guard manifest.release > current else { throw UpdateFailure.releaseBehind }
        guard manifest.build > current.build else { throw UpdateFailure.releaseIncomplete }
        return manifest.supports(system) ? .available : .requiresNewerSystem
    }
}
