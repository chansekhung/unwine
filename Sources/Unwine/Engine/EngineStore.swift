import Foundation

/// One downloadable engine: a Sikarugir Wine build plus the matching runtime "Template"
/// (GStreamer, MoltenVK, SDL, and the DXMT / DXVK / D9VK graphics layers).
struct EngineRelease: Codable, Equatable, Sendable {
    var id: String              // e.g. "WS12WineSikarugir11.0_1"
    var engineURL: URL
    var engineSHA256: String?
    var engineSize: Int64
    var runtimeID: String       // e.g. "Template-1.0.24"
    // Older Unwine builds require this field when reading an engine record after rollback.
    var runtimeURL: URL = EngineFeed.templatePage
    var runtimeSHA256: String?
    var runtimeSize: Int64

    var key: String { "\(id)+\(runtimeID)" }
    var templateName: String { "\(runtimeID).tar.xz" }
    /// The two archives' names in Downloads.
    var archiveNames: [String] { [engineURL.lastPathComponent, templateName] }

    func usingGraphics(of other: Self) -> Self {
        var copy = self
        copy.runtimeID = other.runtimeID
        copy.runtimeURL = EngineFeed.templatePage
        copy.runtimeSize = other.runtimeSize
        copy.runtimeSHA256 = other.runtimeSHA256
        return copy
    }

    static let pinned = EngineRelease(
        id: "WS12WineSikarugir11.0_2",
        engineURL: URL(string: "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineSikarugir11.0_2.tar.xz")!,
        engineSHA256: "647492514ed09f5e925f4a1c735ea2349586a3302ccf22ccda6ee86ff9f7d486",
        engineSize: 167_321_064,
        runtimeID: "Template-1.0.31",
        runtimeSHA256: "39f8d3ee1bfbb6f106cddef7a6106159b49d4ac5427e7f138f1284e7091a81f5",
        runtimeSize: 103_184_164
    )
}

/// What Unwine learned about an installed engine by looking inside it.
struct InstalledEngine: Codable, Equatable, Sendable {
    var release: EngineRelease
    var folder: String                  // folder name under Paths.engines
    var wineVersion: String             // "wine sikarugir 11.0 (revision 1)"
    var markerEnv: [String: String]     // e.g. ["SikarugirAppWine11": "1"]; Wine exits silently without it
    var rendererVars: [String]          // WINEDLLPATH_DXMT, ... the engine understands
    var supportsMsync: Bool
    var installedAt: Date

    var root: URL { Paths.engines.appendingPathComponent(folder, isDirectory: true) }
    var wineDir: URL { root.appendingPathComponent("wine", isDirectory: true) }
    var wine: URL { wineDir.appendingPathComponent("bin/wine") }
    var wineserver: URL { wineDir.appendingPathComponent("bin/wineserver") }
    var runtime: URL { root.appendingPathComponent("runtime", isDirectory: true) }
    var frameworks: URL { runtime.appendingPathComponent("Frameworks", isDirectory: true) }
    var rendererRoot: URL { runtime.appendingPathComponent("SharedSupport/renderer", isDirectory: true) }
    func renderer(_ name: String) -> URL { rendererRoot.appendingPathComponent("\(name)/wine", isDirectory: true) }

    func supports(_ variable: String) -> Bool { rendererVars.contains(variable) }

    /// The engine's name for people: its Wine version and its runtime, because two engines can
    /// share a Wine version.
    var label: String { "\(wineVersion), \(release.runtimeID.replacingOccurrences(of: "-", with: " "))" }
}

enum EngineError: LocalizedError {
    case broken(String)
    case rosettaMissing
    case invalidTemplate

    var errorDescription: String? {
        switch self {
        case .invalidTemplate: return "Choose the original Template-1.0.31.tar.xz or a newer release from Sikarugir. Leave it compressed."
        case .broken(let why): return "The engine is incomplete: \(why)"
        case .rosettaMissing: return "Rosetta is not installed. Unwine needs it to run Windows games."
        }
    }
}

/// Downloads, unpacks, checks and records engines.
enum EngineStore {
    static let recordName = "engine.json"

    /// Apple's D3DMetal must come from the user's own Apple download, so we never unpack
    /// the copy that ships inside the Template, nor its closed launcher apps.
    static let runtimeExcludes = ["*/renderer/d3dmetal", "*/renderer/d3dmetal/*", "*/renderer/apple_gptk",
                                  "*/Contents/MacOS/*", "*/Configure.app", "*/Configure.app/*",
                                  "*/drive_c", "*/drive_c/*", "*/SikarugirSdk.framework", "*/SikarugirSdk.framework/*",
                                  "*/Contents/Resources/Scripts", "*/Contents/Resources/Scripts/*"]

    static func installed() -> [InstalledEngine] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: Paths.engines, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(recordName)) else { return nil }
            return try? JSONDecoder.unwine.decode(InstalledEngine.self, from: data)
        }
        .filter { FileManager.default.isExecutableFile(atPath: $0.wine.path) }
        .sorted { $0.installedAt > $1.installedAt }
    }

    enum Step: Equatable {
        case downloading(Double?)   // 0...1 over both files
        case unpacking
        case checking
    }

    /// Install side by side. Keep cached downloads on request until the bridge check passes.
    static func install(_ release: EngineRelease, template: URL? = nil, reusing current: InstalledEngine? = nil,
                        keepArchives: Bool = false, log: LogFile,
                        progress: @escaping @Sendable (Step) -> Void) async throws -> InstalledEngine {
        try Paths.ensure(Paths.downloads)
        try Paths.ensure(Paths.engines)
        // Minutes of download and unpacking: idle sleep would cut them off.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Installing Unwine's engine")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let engineFile = Paths.downloads.appendingPathComponent(release.engineURL.lastPathComponent)
        guard release.id.wholeMatch(of: #/WS12WineSikarugir\d+\.\d+(?:_\d+)?/#) != nil,
              release.runtimeID.wholeMatch(of: #/Template-\d+\.\d+\.\d+/#) != nil,
              let engineSHA = release.engineSHA256, let runtimeSHA = release.runtimeSHA256 else {
            throw EngineError.broken("Missing version or checksum.")
        }
        if let existing = installed().first(where: { $0.release.key == release.key }) { return existing }
        let reuseWine = current?.release.id == release.id && current?.release.engineSHA256 == engineSHA
        let reuseGraphics = current?.release.runtimeID == release.runtimeID && current?.release.runtimeSHA256 == runtimeSHA
        let folder = release.key.replacingOccurrences(of: "/", with: "-")
        let final = Paths.engines.appendingPathComponent(folder, isDirectory: true)
        let stage = Paths.engines.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try Paths.ensure(stage.appendingPathComponent("e"))
        try Paths.ensure(stage.appendingPathComponent("t"))
        defer { try? FileManager.default.removeItem(at: stage) }

        let assembled = try Paths.ensure(stage.appendingPathComponent("assembled", isDirectory: true))
        let runtime = assembled.appendingPathComponent("runtime")
        let wine = assembled.appendingPathComponent("wine")
        // Check our private copy before extraction. Never move or delete the user's download.
        if let current, reuseGraphics {
            try FileManager.default.copyItem(at: current.runtime, to: runtime)
        } else {
            let source = template ?? Paths.downloads.appendingPathComponent(release.templateName)
            let archive = stage.appendingPathComponent(release.templateName)
            progress(.checking)
            try await Task.detached(priority: .utility) {
                let attrs = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, attrs.fileSize == Int(release.runtimeSize)
                else { throw EngineError.invalidTemplate }
                try FileManager.default.copyItem(at: source, to: archive)
                guard try Downloader.sha256(of: archive) == runtimeSHA else { throw EngineError.invalidTemplate }
            }.value
            progress(.unpacking)
            let unpack = stage.appendingPathComponent("t")
            try await untar(archive, into: unpack, excludes: runtimeExcludes, log: log)
            let app = try singleChild(of: unpack)
            guard app.lastPathComponent == release.runtimeID + ".app" else { throw EngineError.invalidTemplate }
            try FileManager.default.moveItem(at: app.appendingPathComponent("Contents"), to: runtime)
        }
        if let current, reuseWine {
            try FileManager.default.copyItem(at: current.wineDir, to: wine)
        } else {
            progress(.downloading(0))
            try await fetchIfNeeded(release.engineURL, to: engineFile, size: release.engineSize, sha: engineSHA, log: log) {
                progress(.downloading($0))
            }
            progress(.unpacking)
            let unpack = stage.appendingPathComponent("e")
            try await untar(engineFile, into: unpack, excludes: [], log: log)
            try FileManager.default.moveItem(at: singleChild(of: unpack), to: wine)
        }
        _ = try? await Shell.run(URL(fileURLWithPath: "/usr/bin/xattr"), ["-dr", "com.apple.quarantine", assembled.path], check: false)

        progress(.checking)
        var engine = try probe(root: assembled, release: release, folder: folder)
        // A failed smoke test must not replace a working engine or leave a half-install.
        if FileManager.default.fileExists(atPath: final.path) {
            try FileManager.default.moveItem(at: final, to: stage.appendingPathComponent("incomplete"))
        }
        try FileManager.default.moveItem(at: assembled, to: final)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: final) } }
        engine.installedAt = Date()

        // Smoke test: the loader must start and report its version.
        let env = WineEnvironment.base(engine: engine, prefix: Paths.support.appendingPathComponent("probe-prefix"))
        let result = try await Shell.run(engine.wine, ["--version"], env: env, log: log, check: false)
        guard result.status == 0, result.output.lowercased().contains("wine") else {
            if result.output.contains("Bad CPU type") { throw EngineError.rosettaMissing }
            throw EngineError.broken("wine --version failed (\(result.status)).")
        }
        let data = try JSONEncoder.unwine.encode(engine)
        try data.write(to: final.appendingPathComponent(recordName))
        complete = true
        log.line("Engine ready: \(engine.wineVersion) [\(engine.rendererVars.joined(separator: ","))]")
        if !keepArchives { removeArchives(of: release) }
        return engine
    }

    /// Deletes a release's two archives from Downloads.
    static func removeArchives(of release: EngineRelease) {
        for name in release.archiveNames { try? FileManager.default.removeItem(at: Paths.downloads.appendingPathComponent(name)) }
    }

    /// Reads the engine's own files to learn the switches it needs. Nothing is hardcoded
    /// that a future engine revision could rename without us noticing.
    static func probe(root: URL, release: EngineRelease, folder: String) throws -> InstalledEngine {
        let fm = FileManager.default
        let wineDir = root.appendingPathComponent("wine")
        for required in ["bin/wine", "bin/wineserver", "lib/wine/x86_64-unix/ntdll.so", "lib/wine/x86_64-windows/kernel32.dll"] {
            guard fm.fileExists(atPath: wineDir.appendingPathComponent(required).path) else { throw EngineError.broken("missing \(required)") }
        }
        for required in ["SharedSupport/renderer/dxmt/wine/x86_64-windows/d3d11.dll",
                         "SharedSupport/renderer/dxvk3/wine/x86_64-windows/d3d9.dll",
                         "SharedSupport/renderer/d9vk/wine/i386-windows/d3d9.dll",
                         "Frameworks/libvulkan_kosmickrisp.dylib", "Resources/vulkan/icd.d/MoltenVK_icd.json"] {
            guard fm.fileExists(atPath: root.appendingPathComponent("runtime/" + required).path) else {
                throw EngineError.broken("missing \(required)")
            }
        }
        let ntdll = try Data(contentsOf: wineDir.appendingPathComponent("lib/wine/x86_64-unix/ntdll.so"))
        let strings = asciiStrings(in: ntdll, minLength: 8)

        var marker: [String: String] = [:]
        for s in strings where s.hasPrefix("SikarugirAppWine") && s.count <= 24 && s.dropFirst(16).allSatisfy(\.isNumber) {
            marker[s] = "1"
        }
        let rendererVars = Set(strings.filter { $0.hasPrefix("WINEDLLPATH_") && $0.allSatisfy { $0.isUppercase || $0 == "_" || $0.isNumber } })
        let version = (try? String(contentsOf: wineDir.appendingPathComponent("version"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? release.id

        return InstalledEngine(release: release, folder: folder, wineVersion: version, markerEnv: marker,
                               rendererVars: rendererVars.sorted(), supportsMsync: strings.contains("WINEMSYNC"),
                               installedAt: Date())
    }

    // MARK: Helpers

    private static func fetchIfNeeded(_ url: URL, to file: URL, size: Int64, sha: String?, log: LogFile,
                                      progress: @escaping @Sendable (Double?) -> Void) async throws {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path), (attrs[.size] as? Int64) == size {
            if let sha, (try? await Task.detached { try Downloader.sha256(of: file) }.value) == sha {
                log.line("Using cached \(file.lastPathComponent)")
                progress(1)
                return
            }
        }
        log.line("Downloading \(url.absoluteString)")
        _ = try await Downloader.fetch(url, to: file, expectedBytes: size, sha256: sha, progress: progress)
    }

    /// Unpacks in one xz pass. tar names each entry as it writes it (-v), and the names are checked
    /// after: an archive that tries to write outside the target folder is refused. tar itself never
    /// writes outside `dir`: it stops with an error at "..", and it strips a leading "/" (it says so).
    /// `dir` is a staging folder that goes away on any failure, so nothing from a refused archive is used.
    private static func untar(_ archive: URL, into dir: URL, excludes: [String], log: LogFile) async throws {
        var args = ["-xvf", archive.path, "-C", dir.path, "--no-xattrs", "--no-mac-metadata"]
        for pattern in excludes { args += ["--exclude", pattern] }
        // The list of names is long, so it stays out of the log.
        let result = try await Shell.run(URL(fileURLWithPath: "/usr/bin/tar"), args, keep: 64_000_000)
        for line in result.output.split(separator: "\n") {
            if line.hasPrefix("tar: Removing leading") { throw EngineError.broken("unsafe path in archive: \(line)") }
            let name = line.hasPrefix("x ") ? line.dropFirst(2) : line[...]
            if name.hasPrefix("/") || name.split(separator: "/").contains("..") {
                throw EngineError.broken("unsafe path in archive: \(name)")
            }
        }
        log.line("Unpacked \(archive.lastPathComponent)")
    }

    private static func singleChild(of dir: URL) throws -> URL {
        let items = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { !$0.lastPathComponent.hasPrefix(".") }
        guard items.count == 1 else { throw EngineError.broken("unexpected archive layout in \(dir.lastPathComponent)") }
        return items[0]
    }

    /// Printable ASCII runs, like `strings`.
    static func asciiStrings(in data: Data, minLength: Int) -> Set<String> {
        var out = Set<String>()
        var current = [UInt8]()
        current.reserveCapacity(64)
        for byte in data {
            if byte >= 0x20 && byte < 0x7F {
                current.append(byte)
            } else {
                if current.count >= minLength, let s = String(bytes: current, encoding: .ascii) { out.insert(s) }
                current.removeAll(keepingCapacity: true)
            }
        }
        return out
    }

    /// Deletes engines whose folder is not in `keep` (pass the current and the previous one).
    static func prune(keep: [String]) {
        for engine in installed() where !keep.contains(engine.folder) {
            try? FileManager.default.removeItem(at: engine.root)
        }
    }

    /// Removes half-finished staging folders left by a quit or crash during an install.
    static func cleanStaging() {
        let fm = FileManager.default
        for dir in [Paths.engines, Paths.layers, SteamPlayPaths.kit, SteamPlayPaths.runners] {
            for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            where [".staging-", ".stage-", ".import-", ".swap-"].contains(where: item.lastPathComponent.hasPrefix) {
                try? fm.removeItem(at: item)
            }
        }
    }
}

extension JSONEncoder {
    static let unwine: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

extension JSONDecoder {
    static let unwine: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
