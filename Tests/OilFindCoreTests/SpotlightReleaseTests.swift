import Foundation
import XCTest
@testable import OilFindCore

final class SpotlightReleaseTests: XCTestCase {
    private let system = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
    private let checksum = String(repeating: "a", count: 64)

    private func archiveName(_ version: String, fileExtension: String? = nil) -> String {
        "oil-spotlight-\(version).\(fileExtension ?? (version == "1.8.3" ? "zip" : "dmg"))"
    }

    private func manifest(_ version: String, build: Int, minimum: String = "14.0") throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "version": version, "build": build,
            "url": SpotlightRelease.assetURL(version: version, name: archiveName(version)).absoluteString,
            "size": 100, "sha256": checksum, "minimumSystemVersion": minimum,
            "published": "2026-12-07", "notes": ["zh": ["测试"], "en": ["Test"]]
        ])
    }

    private func githubRelease(_ version: String, metadata: Data, draft: Bool = false, prerelease: Bool = false,
                               includeArchive: Bool = true, digest: String? = nil, fileExtension: String? = nil) -> [String: Any] {
        let archive = archiveName(version, fileExtension: fileExtension)
        let url = { (name: String) in SpotlightRelease.assetURL(version: version, name: name).absoluteString }
        var assets: [[String: Any]] = [
            ["name": SpotlightRelease.manifestName, "size": metadata.count, "state": "uploaded",
             "browser_download_url": url(SpotlightRelease.manifestName)]
        ]
        if includeArchive {
            assets.append(["name": archive, "size": 100, "state": "uploaded",
                           "browser_download_url": url(archive), "digest": digest ?? "sha256:" + checksum])
        }
        return ["tag_name": "spotlight-v" + version, "draft": draft, "prerelease": prerelease, "assets": assets]
    }

    func testIncompleteNewReleaseNeverFallsBackToInstalledVersion() throws {
        let old = try manifest("1.8.3", build: 23)
        let new = try manifest("1.8.4", build: 24)
        let releases = try JSONSerialization.data(withJSONObject: [
            githubRelease("1.8.3", metadata: old),
            githubRelease("1.8.4", metadata: new, includeArchive: false),
            githubRelease("1.8.5", metadata: new, draft: true),
            githubRelease("1.8.6", metadata: new, prerelease: true)
        ])
        let latest = try XCTUnwrap(SpotlightRelease.newest(in: releases))
        XCTAssertEqual(latest.1.text, "1.8.4")
        XCTAssertThrowsError(try SpotlightRelease(release: latest.0)) {
            XCTAssertEqual($0 as? UpdateFailure, .releaseIncomplete)
        }
    }

    func testManifestMustAgreeWithTagAndGithubArchiveDigest() throws {
        let metadata = try manifest("1.8.4", build: 24)
        for entry in [githubRelease("1.8.4", metadata: metadata, digest: "sha256:" + String(repeating: "b", count: 64)),
                      githubRelease("1.8.5", metadata: metadata)] {
            let newest = try XCTUnwrap(SpotlightRelease.newest(in: JSONSerialization.data(withJSONObject: [entry])))
            XCTAssertThrowsError(try SpotlightRelease(release: newest.0).checkedManifest(metadata)) {
                XCTAssertEqual($0 as? UpdateFailure, .releaseIncomplete)
            }
        }
        let good = try XCTUnwrap(SpotlightRelease.newest(in: JSONSerialization.data(withJSONObject: [
            githubRelease("1.8.4", metadata: metadata)
        ])))
        XCTAssertEqual(try SpotlightRelease(release: good.0).checkedManifest(metadata).version, "1.8.4")
    }

    func testVersionedPackageFormatKeepsTheOldZipAndRequiresDmgForNewReleases() throws {
        for (version, build, format, wrongFormat) in [("1.8.3", 23, "zip", "dmg"), ("1.8.4", 24, "dmg", "zip")] {
            let metadata = try manifest(version, build: build)
            let expected = githubRelease(version, metadata: metadata, fileExtension: format)
            let rejected = githubRelease(version, metadata: metadata, fileExtension: wrongFormat)
            let good = try XCTUnwrap(SpotlightRelease.newest(in: JSONSerialization.data(withJSONObject: [expected])))
            let bad = try XCTUnwrap(SpotlightRelease.newest(in: JSONSerialization.data(withJSONObject: [rejected])))
            let checked = try SpotlightRelease(release: good.0).checkedManifest(metadata)
            XCTAssertEqual(checked.url.pathExtension, format)
            XCTAssertTrue(SpotlightRelease.isArchiveURL(checked))
            XCTAssertThrowsError(try SpotlightRelease(release: bad.0)) {
                XCTAssertEqual($0 as? UpdateFailure, .releaseIncomplete)
            }
        }
    }

    func testDiskImageCopiesOnlyTheAppAndUnmountsTheVolume() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("spotlight-dmg-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let contents = source.appendingPathComponent("Oil Spotlight.app/Contents", isDirectory: true)
        let workspace = root.appendingPathComponent("workspace", isDirectory: true)
        let image = root.appendingPathComponent("test.dmg")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: false)
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("Applications").path, withDestinationPath: "/Applications")
        let plist = ["CFBundleIdentifier": "com.oiloil.find", "OilFindUpdateChannel": SpotlightRelease.channel,
                     "CFBundleShortVersionString": "1.8.4", "CFBundleVersion": "24"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))

        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        task.arguments = ["create", "-fs", "HFS+", "-format", "UDZO", "-srcfolder", source.path, image.path]
        task.standardOutput = output
        task.standardError = output
        try task.run()
        let diagnostics = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))

        let files = SystemUpdateFiles(spotlight: true)
        let app = try files.extractArchive(image, into: workspace)
        XCTAssertEqual(try files.version(of: app), UpdateVersion("1.8.4", build: 24))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: app.deletingLastPathComponent().path), ["Oil Spotlight.app"])
        XCTAssertFalse(fm.fileExists(atPath: workspace.appendingPathComponent("volume/Oil Spotlight.app").path))
    }

    func testOnlyAnExactVersionAndBuildCanBeCurrent() throws {
        let current = try XCTUnwrap(UpdateVersion("1.8.3", build: 23))
        let exact = try UpdateManifest.parse(manifest("1.8.3", build: 23))
        XCTAssertEqual(try SpotlightRelease.availability(of: exact, current: current, system: system), .current)

        let older = try UpdateManifest.parse(manifest("1.8.2", build: 22))
        XCTAssertThrowsError(try SpotlightRelease.availability(of: older, current: current, system: system)) {
            XCTAssertEqual($0 as? UpdateFailure, .releaseBehind)
        }
        let brokenBuild = try UpdateManifest.parse(manifest("1.8.4", build: 23))
        XCTAssertThrowsError(try SpotlightRelease.availability(of: brokenBuild, current: current, system: system)) {
            XCTAssertEqual($0 as? UpdateFailure, .releaseIncomplete)
        }
        let upgrade = try UpdateManifest.parse(manifest("1.8.4", build: 24))
        XCTAssertEqual(try SpotlightRelease.availability(of: upgrade, current: current, system: system), .available)
        let incompatible = try UpdateManifest.parse(manifest("1.8.4", build: 24, minimum: "15.0"))
        XCTAssertEqual(try SpotlightRelease.availability(of: incompatible, current: current, system: system), .requiresNewerSystem)
    }
}
