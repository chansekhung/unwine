import Foundation

/// Where Mac Steam's Steam Play pieces live. The Steam add-on (from NotProton, GPL-3.0) reads
/// these exact paths, so they keep NotProton's names.
enum SteamPlayPaths {
    static let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    static let support = applicationSupport.appendingPathComponent("notproton", isDirectory: true)
    static var bridge: URL { support.appendingPathComponent("bridge", isDirectory: true) }
    static var runners: URL { support.appendingPathComponent("runners", isDirectory: true) }
    static var signatures: URL { support.appendingPathComponent("signatures/macos.arm64", isDirectory: true) }
    static var fonts: URL { support.appendingPathComponent("fonts", isDirectory: true) }
    static var toolList: URL { support.appendingPathComponent("tools") }
    static var addOnLog: URL { support.appendingPathComponent("notproton.log") }
    static var launchers: URL { support.appendingPathComponent("launchers", isDirectory: true) }

    static let steamApp = URL(fileURLWithPath: "/Applications/Steam.app")
    static var steamAddOn: URL { steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib") }
    static let steamData = applicationSupport.appendingPathComponent("Steam", isDirectory: true)
    static var compatTools: URL { steamData.appendingPathComponent("compatibilitytools.d", isDirectory: true) }
    static var configVDF: URL { steamData.appendingPathComponent("config/config.vdf") }
    static var steamLogs: URL { steamData.appendingPathComponent("logs", isDirectory: true) }

    /// Unwine's own cache of the add-on kit, kept so Steam Play can be switched back on offline.
    static var kit: URL { Paths.support.appendingPathComponent("SteamPlay", isDirectory: true) }
}

/// A pinned NotProton release. Unwine uses only its open payload (Steam add-on, bridge, helpers),
/// never its app and never CrossOver.
struct SteamPlayKitRelease: Codable, Equatable, Sendable {
    var version: String
    var url: URL
    var size: Int64
    var sha256: String?

    static let pinned = SteamPlayKitRelease(
        version: "1.3.3",
        url: URL(string: "https://github.com/NotProtonNot/NotProton/releases/download/v1.3.3/NotProton.zip")!,
        size: 73_897_564,
        sha256: "833d0a4213a31f371323cf7329ea8ff55f41b3d440c565ff9067867b704a7bef"
    )

    static let repo = "NotProtonNot/NotProton"
}

/// Valve's own Windows Steam client files that the bridge copies into each game's bottle.
/// Pinned to the same package versions NotProton verified.
enum ValvePackages {
    static let bases = ["https://client-update.akamai.steamstatic.com",
                        "https://steamcdn-a.akamaihd.net/client",
                        "https://media.steampowered.com/client"]

    struct Package { let key: String; let name: String; let sha256: String }
    static let packages = [
        Package(key: "linux", name: "bins_misc_ubuntu12.zip.3f92810725ee673827371a0470cd4f8c7ea8cfae",
                sha256: "026b984726c728bbf81ae3ba16623bcd96e2bf837a859c235acf0ee279d940fd"),
        Package(key: "win64", name: "bins_win64.zip.36f5d9202e79ab2aa3e3c5902e84bbd799d31fc0",
                sha256: "93f5b6bea0267fd85dc8cc823fdab5c5fb55d7f3a1deab0598acefef0e133bce"),
    ]

    struct File { let dest: String; let package: String; let path: String; let sha256: String }
    static let files = [
        File(dest: "legacycompat/Steam.dll", package: "linux", path: "legacycompat/Steam.dll",
             sha256: "b2000e57123e99bbbe26aaec40cfaf09a4df93959c5148f0db571ed2e3401102"),
        File(dest: "legacycompat/SteamService.exe", package: "linux", path: "legacycompat/SteamService.exe",
             sha256: "a12c6c9ed617bf7c804227cb494666487c9d185daf61940af498980f6937387e"),
        File(dest: "legacycompat/iscriptevaluator.exe", package: "linux", path: "legacycompat/iscriptevaluator.exe",
             sha256: "bafaae73e3763522917d34681b77120c29bef7dd3801c34e8cc8d5e92a78eeeb"),
        File(dest: "legacycompat/steamclient.dll", package: "linux", path: "legacycompat/steamclient.dll",
             sha256: "e9e961c914a418b6a3c597822bdc920bdea62c842ff42de23dc306331da563f8"),
        File(dest: "legacycompat/steamclient64.dll", package: "linux", path: "steamclient64.dll",
             sha256: "caba4826aa3501039d095aee1843a6bfb270fb43a3ab4455b2d6733223579fee"),
        File(dest: "legacycompat/GameOverlayRenderer64.dll", package: "linux", path: "GameOverlayRenderer64.dll",
             sha256: "59057f983ae6f02b7eb2495bf65e0430129dd81dff8d9628c764bd1a07e23fee"),
        File(dest: "steamclient.dll", package: "linux", path: "legacycompat/steamclient.dll",
             sha256: "e9e961c914a418b6a3c597822bdc920bdea62c842ff42de23dc306331da563f8"),
        File(dest: "steamclient64.dll", package: "linux", path: "steamclient64.dll",
             sha256: "caba4826aa3501039d095aee1843a6bfb270fb43a3ab4455b2d6733223579fee"),
        File(dest: "tier0_s64.dll", package: "win64", path: "tier0_s64.dll",
             sha256: "30f7bb8d9b86006852493c26124ba253bd9e7ffd40a8b3c7254f86a9032c3be3"),
        File(dest: "vstdlib_s64.dll", package: "win64", path: "vstdlib_s64.dll",
             sha256: "99efb4c2ad47f90c803b5ee0bd6424916b28facb9fa2568845b1b1f58a36062a"),
    ]

    static var totalBytes: Int64 { 37_703_386 + 63_700_191 }
}

enum SteamPlayError: LocalizedError {
    case badKit(String)

    var errorDescription: String? {
        switch self {
        case .badKit(let why): return "The Steam Play kit is incomplete: \(why)"
        }
    }
}

/// Downloads and stages everything Steam Play needs except the engine itself.
enum SteamPlayKit {
    /// Files of the payload the Steam side uses, relative to NotProton's payload folder.
    static let payloadFiles = ["notproton.dylib", "overlay-shim.dylib", "iconmaker", "appinfo", "ownlaunch"]
    static let bridgeMap: [(from: String, to: [String])] = [
        ("bridge/steam.exe", ["steam.exe"]),
        ("bridge/npload.so", ["npload.so"]),
        ("bridge/x86_64-windows-lsteamclient.dll", ["lsteamclient.dll", "x86_64-windows/lsteamclient.dll"]),
        ("bridge/x86_64-unix-lsteamclient.so", ["lsteamclient.so", "x86_64-unix/lsteamclient.so"]),
        ("bridge/aarch64-unix-lsteamclient.so", ["aarch64-unix/lsteamclient.so"]),
        ("bridge/i386-windows-lsteamclient.dll", ["i386-windows/lsteamclient.dll"]),
    ]

    /// Only a kit made from a checksum-verified release gets this record. Its inventory also
    /// detects an interrupted extraction or a later missing file before anything is staged.
    private struct CacheRecord: Codable {
        let format: Int
        let release: SteamPlayKitRelease
        let files: [String: Int64]
    }
    private static let cacheRecordName = ".cache.json"

    static func kitFolder(_ release: SteamPlayKitRelease) -> URL {
        SteamPlayPaths.kit.appendingPathComponent("kit-\(release.version)", isDirectory: true)
    }

    static func isDownloaded(_ release: SteamPlayKitRelease) -> Bool {
        cachedRelease(version: release.version) == release
    }

    /// A complete cached release, including the digest used to verify its original zip. Older
    /// caches without a record are rebuilt; they may lack helpers added in later NotProton releases.
    static func cachedRelease(version: String) -> SteamPlayKitRelease? {
        cachedRelease(version: version, in: SteamPlayPaths.kit)
    }

    static func cachedRelease(version: String, in cache: URL) -> SteamPlayKitRelease? {
        let folder = cache.appendingPathComponent("kit-\(version)", isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(cacheRecordName)),
              let record = try? JSONDecoder().decode(CacheRecord.self, from: data),
              record.format == 1, record.release.version == version,
              (try? validateKit(folder, record: record)) != nil else { return nil }
        return record.release
    }

    private static func validateRelease(_ release: SteamPlayKitRelease) throws {
        let safeVersion = !release.version.isEmpty && release.version.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95
        }
        guard safeVersion, release.version != ".", release.version != "..", release.size > 0,
              let digest = release.sha256, digest.utf8.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw SteamPlayError.badKit("release \(release.version) has no valid SHA-256 digest or size")
        }
        if release.version == SteamPlayKitRelease.pinned.version {
            guard release.size == SteamPlayKitRelease.pinned.size,
                  digest.caseInsensitiveCompare(SteamPlayKitRelease.pinned.sha256!) == .orderedSame else {
                throw SteamPlayError.badKit("NotProton \(release.version) does not match the pinned release")
            }
        }
    }

    private static func inventory(at folder: URL) throws -> [String: Int64] {
        let fm = FileManager.default
        var files: [String: Int64] = [:]
        func visit(_ directory: URL, prefix: String) throws {
            for entry in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                let name = entry.lastPathComponent
                if prefix.isEmpty && name == cacheRecordName { continue }
                let relative = prefix + name
                let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isSymbolicLink != true else { throw SteamPlayError.badKit("unexpected link at \(relative)") }
                if values.isDirectory == true {
                    try visit(entry, prefix: relative + "/")
                } else if values.isRegularFile == true, let size = values.fileSize, size > 0 {
                    files[relative] = Int64(size)
                } else {
                    throw SteamPlayError.badKit("missing or empty file at \(relative)")
                }
            }
        }
        try visit(folder, prefix: "")
        return files
    }

    private static func validateRequiredFiles(_ files: [String: Int64], in folder: URL,
                                              release: SteamPlayKitRelease) throws {
        let required = payloadFiles + bridgeMap.map { $0.from } + ValvePackages.files.map { "valve/\($0.dest)" }
            + ["fonts/arial.ttf"]
        for path in required where files[path] == nil { throw SteamPlayError.badKit("missing \(path)") }
        let signatures = files.keys.filter { $0.hasPrefix("signatures/macos.arm64/") && $0.hasSuffix(".json") }
        guard !signatures.isEmpty else { throw SteamPlayError.badKit("missing Mac Steam signatures") }
        if release.version == SteamPlayKitRelease.pinned.version {
            for name in ["1788400362.json", "1789086785.json", "1790904859.json"]
            where files["signatures/macos.arm64/\(name)"] == nil {
                throw SteamPlayError.badKit("missing Mac Steam signature \(name)")
            }
        }
        for name in ["iconmaker", "appinfo", "ownlaunch"]
        where !FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent(name).path) {
            throw SteamPlayError.badKit("helper \(name) is not executable")
        }
    }

    private static func validateKit(_ folder: URL, record: CacheRecord) throws {
        try validateRelease(record.release)
        let files = try inventory(at: folder)
        guard files == record.files else { throw SteamPlayError.badKit("cached files do not match the verified release") }
        try validateRequiredFiles(files, in: folder, release: record.release)
    }

    /// Step 1: fetch the kit (NotProton payload + Valve's Windows Steam files) into Unwine's cache.
    static func download(_ release: SteamPlayKitRelease, log: LogFile,
                         progress: @escaping @Sendable (Double?) -> Void) async throws {
        try validateRelease(release)
        if isDownloaded(release) { progress(1); return }
        try Paths.ensure(Paths.downloads)
        let total = Double(release.size + ValvePackages.totalBytes)
        let zip = Paths.downloads.appendingPathComponent("NotProton-\(release.version).zip")
        let zipSize = (try? FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? NSNumber)?.int64Value
        if zipSize != release.size || (try? Downloader.sha256(of: zip))?.caseInsensitiveCompare(release.sha256!) != .orderedSame {
            _ = try await Downloader.fetch(release.url, to: zip, expectedBytes: release.size, sha256: release.sha256) { p in
                progress(p.map { $0 * Double(release.size) / total })
            }
        }
        var done = Double(release.size)
        var valveZips: [String: URL] = [:]
        for pkg in ValvePackages.packages {
            let file = Paths.downloads.appendingPathComponent(pkg.name)
            if (try? Downloader.sha256(of: file)) != pkg.sha256 {
                var lastError: Error?
                for base in ValvePackages.bases {
                    do {
                        let start = done
                        _ = try await Downloader.fetch(URL(string: "\(base)/\(pkg.name)")!, to: file, sha256: pkg.sha256) { p in
                            progress(p.map { (start + $0 * Double(ValvePackages.totalBytes) / 2) / total })
                        }
                        lastError = nil
                        break
                    } catch { lastError = error; log.line("Valve mirror \(base) failed: \(error.localizedDescription)") }
                }
                if let lastError { throw lastError }
            }
            done += Double(ValvePackages.totalBytes) / 2
            valveZips[pkg.key] = file
        }
        progress(nil)

        let stage = SteamPlayPaths.kit.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        try Paths.ensure(stage)
        defer { try? FileManager.default.removeItem(at: stage) }
        try await Shell.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zip.path, stage.appendingPathComponent("np").path], log: log)
        let payload = stage.appendingPathComponent("np/NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload")
        guard FileManager.default.fileExists(atPath: payload.appendingPathComponent("notproton.dylib").path) else {
            throw SteamPlayError.badKit("no payload in NotProton \(release.version)")
        }

        let out = stage.appendingPathComponent("kit", isDirectory: true)
        try Paths.ensure(out)
        for name in payloadFiles + ["signatures", "fonts", "bridge"] {
            try FileManager.default.copyItem(at: payload.appendingPathComponent(name), to: out.appendingPathComponent(name))
        }
        let valve = out.appendingPathComponent("valve", isDirectory: true)
        try Paths.ensure(valve.appendingPathComponent("legacycompat"))
        for (key, zipFile) in valveZips {
            let dir = stage.appendingPathComponent("valve-\(key)")
            try Paths.ensure(dir)
            // Valve's zips also carry names with backslashes; we only read the plain ones below.
            try await Shell.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-q", "-o", zipFile.path, "-d", dir.path], log: log, check: false)
        }
        for f in ValvePackages.files {
            let src = stage.appendingPathComponent("valve-\(f.package)/\(f.path)")
            let dst = valve.appendingPathComponent(f.dest)
            guard (try? Downloader.sha256(of: src)) == f.sha256 else { throw SteamPlayError.badKit("Valve file \(f.dest) did not match") }
            try FileManager.default.copyItem(at: src, to: dst)
        }
        let files = try inventory(at: out)
        try validateRequiredFiles(files, in: out, release: release)
        let record = CacheRecord(format: 1, release: release, files: files)
        try JSONEncoder().encode(record).write(to: out.appendingPathComponent(cacheRecordName), options: .atomic)
        _ = try? await Shell.run(URL(fileURLWithPath: "/usr/bin/xattr"), ["-dr", "com.apple.quarantine", out.path], check: false)
        let final = kitFolder(release)
        try Paths.ensure(SteamPlayPaths.kit)
        let previous = SteamPlayPaths.kit.appendingPathComponent(".previous-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: final.path) { try fm.moveItem(at: final, to: previous) }
        do {
            try fm.moveItem(at: out, to: final)
        } catch {
            if fm.fileExists(atPath: previous.path) { try? fm.moveItem(at: previous, to: final) }
            throw error
        }
        try? fm.removeItem(at: previous)
        log.line("Steam Play kit \(release.version) ready")
    }

    /// The kit version whose files are in the shared folder now (written by Unwine or NotProton).
    static func stagedVersion() -> String? {
        stagedVersion(in: SteamPlayPaths.support)
    }

    private static func stagedVersion(in support: URL) -> String? {
        (try? String(contentsOf: support.appendingPathComponent("dylib.version"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Step 2: copy the kit into the folders the Steam add-on reads. Safe to repeat.
    /// Never replaces newer files (for example from a newer NotProton the user installed).
    static func stage(_ release: SteamPlayKitRelease, log: LogFile) throws {
        let changed = try stageFiles(release, kit: kitFolder(release), support: SteamPlayPaths.support)
        log.line(changed ? "Steam Play files staged from kit \(release.version)"
                         : "Steam Play shared files are newer than kit \(release.version); leaving them")
    }

    /// Kept separate from the user's folders so a staging transaction can be exercised in a
    /// temporary copy. Each destination is backed up until every replacement has succeeded.
    static func stageFiles(_ release: SteamPlayKitRelease, kit: URL, support: URL) throws -> Bool {
        let fm = FileManager.default
        try validateRelease(release)
        if let current = stagedVersion(in: support), LooseVersion(current) > LooseVersion(release.version) {
            return false
        }
        guard let data = try? Data(contentsOf: kit.appendingPathComponent(cacheRecordName)),
              let record = try? JSONDecoder().decode(CacheRecord.self, from: data),
              record.format == 1, record.release == release else {
            throw SteamPlayError.badKit("no verified cache for NotProton \(release.version)")
        }
        try validateKit(kit, record: record)

        var items: [(source: URL, destination: URL)] = []
        for name in ["overlay-shim.dylib", "iconmaker", "appinfo", "ownlaunch"] {
            items.append((kit.appendingPathComponent(name), support.appendingPathComponent(name)))
        }
        for path in record.files.keys.sorted() where path.hasPrefix("signatures/macos.arm64/") {
            items.append((kit.appendingPathComponent(path), support.appendingPathComponent(path)))
        }
        items.append((kit.appendingPathComponent("fonts", isDirectory: true),
                      support.appendingPathComponent("fonts", isDirectory: true)))
        for entry in bridgeMap {
            for to in entry.to {
                items.append((kit.appendingPathComponent(entry.from),
                              support.appendingPathComponent("bridge/\(to)")))
            }
        }
        for file in ValvePackages.files {
            items.append((kit.appendingPathComponent("valve/\(file.dest)"),
                          support.appendingPathComponent("bridge/\(file.dest)")))
        }

        try Paths.ensure(support)
        let transaction = support.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        let staged = transaction.appendingPathComponent("new", isDirectory: true)
        let backups = transaction.appendingPathComponent("old", isDirectory: true)
        try Paths.ensure(transaction)
        var keepBackups = false
        defer { if !keepBackups { try? fm.removeItem(at: transaction) } }
        try Paths.ensure(staged)
        try Paths.ensure(backups)

        for (index, item) in items.enumerated() {
            try fm.copyItem(at: item.source, to: staged.appendingPathComponent(String(index)))
        }
        let marker = staged.appendingPathComponent(String(items.count))
        try (release.version + "\n").write(to: marker, atomically: true, encoding: .utf8)
        items.append((marker, support.appendingPathComponent("dylib.version")))

        func exists(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.path) || (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        }
        var changed: [(destination: URL, backup: URL, hadOld: Bool)] = []
        do {
            for (index, item) in items.enumerated() {
                try Paths.ensure(item.destination.deletingLastPathComponent())
                let backup = backups.appendingPathComponent(String(index))
                let hadOld = exists(item.destination)
                if hadOld { try fm.moveItem(at: item.destination, to: backup) }
                changed.append((item.destination, backup, hadOld))
                try fm.moveItem(at: staged.appendingPathComponent(String(index)), to: item.destination)
            }
        } catch {
            var rollbackFailed = false
            for item in changed.reversed() {
                if exists(item.destination) {
                    do { try fm.removeItem(at: item.destination) } catch { rollbackFailed = true }
                }
                if item.hadOld {
                    do { try fm.moveItem(at: item.backup, to: item.destination) } catch { rollbackFailed = true }
                }
            }
            if rollbackFailed {
                keepBackups = true
                throw SteamPlayError.badKit("staging failed; previous files were kept at \(transaction.path)")
            }
            throw error
        }
        return true
    }

    /// Deletes only older cached kits; a later version may have been installed by the user.
    static func prune(keep: SteamPlayKitRelease) {
        for item in (try? FileManager.default.contentsOfDirectory(at: SteamPlayPaths.kit, includingPropertiesForKeys: nil)) ?? []
        where item.lastPathComponent.hasPrefix("kit-") &&
              LooseVersion(String(item.lastPathComponent.dropFirst(4))) < LooseVersion(keep.version) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// The newest NotProton release on GitHub, for the updater.
    static func latestRelease() async throws -> SteamPlayKitRelease? {
        let releases = try await GitHub.releases(SteamPlayKitRelease.repo, limit: 5)
        guard let r = releases.first(where: { !$0.prerelease }),
              let zip = r.assets.first(where: { $0.name == "NotProton.zip" }) else { return nil }
        return SteamPlayKitRelease(version: r.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v")),
                                   url: zip.browser_download_url, size: zip.size, sha256: zip.sha256)
    }
}
