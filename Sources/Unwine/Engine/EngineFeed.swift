import Foundation

/// Wine and the graphics archive have independent release schedules. A Wine update
/// can reuse the working runtime even if the original archive has been withdrawn.
enum EngineFeed {
    static let templatePage = URL(string: "https://github.com/Sikarugir-App/Template/releases")!

    /// An older Unwine may have downloaded both files and stopped at its bridge check.
    /// Prefer the known pair without hitting the network, even on a metered connection.
    static func hasCachedUpgrade(from current: EngineRelease, in downloads: URL = Paths.downloads) -> Bool {
        let target = EngineRelease.pinned
        guard current.key != target.key, LooseVersion(current.id) <= LooseVersion(target.id),
              LooseVersion(current.runtimeID) <= LooseVersion(target.runtimeID) else { return false }
        return target.archiveNames.allSatisfy { name in
            FileManager.default.fileExists(atPath: downloads.appendingPathComponent(name).path)
        }
    }

    static func newest(using current: EngineRelease) async throws -> EngineRelease {
        if hasCachedUpgrade(from: current) { return .pinned }
        let url = URL(string: "https://raw.githubusercontent.com/Sikarugir-App/Engines/main/EngineList.txt")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DownloadError.http((response as? HTTPURLResponse)?.statusCode ?? -1, url)
        }
        let name = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard name.wholeMatch(of: #/WS12WineSikarugir\d+\.\d+(?:_\d+)?/#) != nil else {
            throw EngineError.broken("The Wine list has no supported engine.")
        }
        guard LooseVersion(name) > LooseVersion(current.id) else { return current }
        if name == EngineRelease.pinned.id { return EngineRelease.pinned.usingGraphics(of: current) }
        let releases = try await GitHub.releases("Sikarugir-App/Engines", limit: 3)
        guard let asset = releases.filter({ !$0.prerelease }).flatMap(\.assets).first(where: { $0.name == "\(name).tar.xz" }),
              let digest = asset.sha256, asset.size > 0 else {
            throw EngineError.broken("The new Wine download has no checksum yet. Try again later.")
        }
        var next = current
        next.id = name
        next.engineURL = asset.browser_download_url
        next.engineSize = asset.size
        next.engineSHA256 = digest
        return next
    }

    /// The Template project asks other apps not to link to its release assets.
    /// Accept a user-selected archive. The tested version works offline. If it has
    /// already rotated off the releases page, verify newer versions against GitHub.
    static func matchingGraphics(_ file: URL, wine: EngineRelease) async throws -> EngineRelease {
        let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, size > 0 else { throw EngineError.invalidTemplate }
        let pinned = EngineRelease.pinned
        let name = file.lastPathComponent
        if size == pinned.runtimeSize, name == pinned.templateName || !name.hasPrefix("Template-") {
            return wine.usingGraphics(of: pinned)
        }
        guard let match = name.wholeMatch(of: #/(Template-\d+\.\d+\.\d+)\.tar\.xz/#),
              LooseVersion(String(match.1)) > LooseVersion(pinned.runtimeID) else { throw EngineError.invalidTemplate }
        let releases = try await GitHub.releases("Sikarugir-App/Template", limit: 3)
        guard let asset = releases.filter({ !$0.prerelease }).flatMap(\.assets)
            .first(where: { $0.name == name && $0.size == size }), let digest = asset.sha256 else {
            throw EngineError.invalidTemplate
        }
        var next = wine
        next.runtimeID = String(match.1)
        next.runtimeURL = templatePage
        next.runtimeSize = asset.size
        next.runtimeSHA256 = digest
        return next
    }
}
