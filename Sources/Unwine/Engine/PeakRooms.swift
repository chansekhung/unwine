import Foundation

/// "Join friends at any time", a repair for PEAK (Steam app 3527290). PEAK keeps its maps in packs and
/// loads only the pack of the day. A Steam invite loads the friend's pack first, a typed room code does
/// not: the join then waits 200 seconds and fails. PEAK does this on Windows too. The repair is a small
/// mod of Unwine's own (Mods/PeakRoomFix), and it needs BepInEx 5, the mod loader for Unity games.
///
/// It changes the game's folder, so it is a switch on PEAK's page, off at the start. Unwine downloads
/// BepInEx only when the folder has none, never writes over a file that is there, and keeps a list of
/// what it put in. Turning it off takes those files out again, unless another mod uses BepInEx.
enum PeakRooms {
    static let appID = 3527290
    static let plugin = "PeakRoomFix.dll"
    /// BepInEx starts from this DLL, so Wine must load the game folder's copy before its own.
    static let loaderDLL = "winhttp"

    static let version = "5.4.23.5"
    static let url = URL(string: "https://github.com/BepInEx/BepInEx/releases/download/v\(version)/BepInEx_win_x64_\(version).zip")!
    static let size: Int64 = 639_118
    static let sha256 = "82f9878551030f54657792c0740d9d51a09500eeae1fba21106b0c441e6732c4"
    static let page = URL(string: "https://github.com/BepInEx/BepInEx")!
    static var sizeText: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

    static var bundledPlugin: URL? { Bundle.main.url(forResource: "PeakRoomFix", withExtension: "dll") }

    // MARK: What is in the game's folder

    static func plugins(_ folder: URL) -> URL { folder.appendingPathComponent("BepInEx/plugins", isDirectory: true) }
    static func pluginFile(_ folder: URL) -> URL { plugins(folder).appendingPathComponent(plugin) }
    private static func startFile(_ folder: URL) -> URL { folder.appendingPathComponent(loaderDLL + ".dll") }
    private static func recordFile(_ folder: URL) -> URL { folder.appendingPathComponent("BepInEx/unwine-files.json") }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// BepInEx 5 is complete enough to start.
    static func hasLoader(_ folder: URL) -> Bool {
        exists(folder.appendingPathComponent("BepInEx/core/BepInEx.dll")) && exists(startFile(folder))
    }

    static func isInstalled(_ folder: URL) -> Bool { hasLoader(folder) && exists(pluginFile(folder)) }

    /// Another loader is in the way: BepInEx 6, which cannot load this mod, or a mod that is not BepInEx
    /// and starts from the same DLL.
    static func otherLoader(_ folder: URL) -> PeakRoomsError? {
        if exists(folder.appendingPathComponent("BepInEx/core/BepInEx.Core.dll")) { return .newerLoader }
        if exists(startFile(folder)) && !exists(folder.appendingPathComponent("BepInEx/core/BepInEx.dll")) { return .otherMod }
        return nil
    }

    // MARK: Turning it on

    enum Phase: Sendable {
        case downloading(Double?)       // nil: the download is in, and its SHA-256 is being checked
        case adding
    }

    /// Puts the mod in the game's folder, with BepInEx when the folder has none.
    static func install(in folder: URL, plugin source: URL?, log: LogFile, phase: @escaping @Sendable (Phase) -> Void) async throws {
        guard let source, let mod = try? Data(contentsOf: source) else { throw PeakRoomsError.modMissing }
        if let blocked = otherLoader(folder) { throw blocked }
        if !hasLoader(folder) {
            let stage = Paths.support.appendingPathComponent(".bepinex-stage-\(UUID().uuidString)", isDirectory: true)
            try Paths.ensure(stage)
            defer { try? FileManager.default.removeItem(at: stage) }
            log.line("Downloading \(url.absoluteString)")
            phase(.downloading(0))
            let archive = try await Downloader.fetch(url, to: stage.appendingPathComponent(url.lastPathComponent),
                                                     expectedBytes: size, sha256: sha256) { phase(.downloading($0)) }
            phase(.adding)
            try await addLoader(from: archive, stage: stage, to: folder, log: log)
        }
        phase(.adding)
        try Paths.ensure(plugins(folder))
        try mod.write(to: pluginFile(folder), options: .atomic)
        log.line("PEAK: the room code repair is in \(plugins(folder).path)")
    }

    /// Unpacks BepInEx and copies the files the folder does not have yet.
    static func addLoader(from archive: URL, stage: URL, to folder: URL, log: LogFile) async throws {
        let fm = FileManager.default
        // The checksum pins the archive. Its paths are still checked: nothing may land outside the folder.
        let names = try await Shell.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-Z1", archive.path]).output
            .split(whereSeparator: \.isNewline).map(String.init)
        guard names.contains("BepInEx/core/BepInEx.dll"), names.contains(loaderDLL + ".dll"),
              !names.contains(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) else { throw PeakRoomsError.layout }
        let unpacked = try Paths.ensure(stage.appendingPathComponent("unpacked", isDirectory: true))
        try await Shell.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-q", "-o", archive.path, "-d", unpacked.path], log: log)
        // The start file goes in last, so a copy that stops halfway never starts half a loader.
        let files = names.filter { !$0.hasSuffix("/") && !exists(folder.appendingPathComponent($0)) }
            .sorted { a, b in (a == loaderDLL + ".dll" ? 1 : 0, a) < (b == loaderDLL + ".dll" ? 1 : 0, b) }
        var record = files.reduce(into: [String: String]()) { $0[$1] = try? Downloader.sha256(of: unpacked.appendingPathComponent($1)) }
        record.merge(installed(folder)) { new, _ in new }
        try Paths.ensure(folder.appendingPathComponent("BepInEx", isDirectory: true))
        // The list comes first: whatever happens next, Unwine can take its files out again.
        try JSONEncoder().encode(record).write(to: recordFile(folder), options: .atomic)
        for name in files {
            let to = folder.appendingPathComponent(name)
            try Paths.ensure(to.deletingLastPathComponent())
            try fm.copyItem(at: unpacked.appendingPathComponent(name), to: to)
        }
        log.line("BepInEx \(version): \(files.count) files added to \(folder.path)")
    }

    /// The files Unwine put in this folder, each with its SHA-256.
    private static func installed(_ folder: URL) -> [String: String] {
        (try? Data(contentsOf: recordFile(folder))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    /// A newer Unwine can bring a newer mod: it takes the old one's place. True when it did.
    @discardableResult
    static func refresh(in folder: URL, plugin source: URL?) -> Bool {
        let file = pluginFile(folder)
        guard exists(file), let source, let new = try? Data(contentsOf: source), (try? Data(contentsOf: file)) != new else { return false }
        return (try? new.write(to: file, options: .atomic)) != nil
    }

    // MARK: Turning it off

    /// Takes the mod out. BepInEx goes too when Unwine put it in and no other mod needs it. A file that
    /// changed since then stays. True when BepInEx is gone.
    @discardableResult
    static func remove(from folder: URL, log: LogFile) throws -> Bool {
        let fm = FileManager.default
        if exists(pluginFile(folder)) { try fm.removeItem(at: pluginFile(folder)) }
        let record = installed(folder)
        guard !record.isEmpty else {
            log.line("PEAK: the room code repair is out. BepInEx stays: Unwine did not add it")
            return !hasLoader(folder)
        }
        guard !otherMods(folder) else {
            log.line("PEAK: the room code repair is out. BepInEx stays for your other mods")
            return false
        }
        let loader = folder.appendingPathComponent("BepInEx", isDirectory: true)
        // The start file goes first, so PEAK never starts half a loader.
        for name in record.keys.sorted(by: { ($0.contains("/") ? 1 : 0, $0) < ($1.contains("/") ? 1 : 0, $1) }) {
            let file = folder.appendingPathComponent(name)
            if exists(file), (try? Downloader.sha256(of: file)) == record[name] { try fm.removeItem(at: file) }
        }
        // What BepInEx itself writes at each start.
        for name in ["LogOutput.log", "cache", "config/BepInEx.cfg", "unwine-files.json"] {
            try? fm.removeItem(at: loader.appendingPathComponent(name))
        }
        for name in ["core", "config", "patchers", "plugins", ""] {
            let dir = name.isEmpty ? loader : loader.appendingPathComponent(name)
            if (try? fm.contentsOfDirectory(atPath: dir.path))?.allSatisfy({ $0 == ".DS_Store" }) == true { try? fm.removeItem(at: dir) }
        }
        log.line("PEAK: the room code repair and BepInEx are out of \(folder.path)")
        return !hasLoader(folder)
    }

    /// A DLL in BepInEx's own mod folders that is not Unwine's.
    private static func otherMods(_ folder: URL) -> Bool {
        ["plugins", "patchers"].contains { name in
            let dir = folder.appendingPathComponent("BepInEx/\(name)", isDirectory: true)
            let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            return files.contains { $0.pathExtension.lowercased() == "dll" && $0.lastPathComponent != plugin }
        }
    }

    /// What went wrong, in plain words, with the next step.
    static func explain(_ error: Error) -> String {
        if let e = error as? DownloadError {
            switch e {
            case .offline: return "This Mac is not online. Connect to the internet, then try again."
            case .http(let code, _): return "GitHub did not send BepInEx (error \(code)). Try again later. If it fails again, an Unwine update can fix it."
            case .checksum: return "The download did not match BepInEx \(version), so Unwine did not use it. Try again."
            }
        }
        if let e = error as? PeakRoomsError { return e.localizedDescription }
        return "Unwine could not change PEAK's folder: \(error.localizedDescription) Try again."
    }
}

enum PeakRoomsError: LocalizedError {
    case modMissing, layout, newerLoader, otherMod

    var errorDescription: String? {
        switch self {
        case .modMissing: return "This copy of Unwine has no PEAK repair in it. Download Unwine again."
        case .layout: return "The download did not hold BepInEx, so Unwine did not use it. An Unwine update can fix this."
        case .newerLoader: return "PEAK's folder has BepInEx 6. This repair needs BepInEx 5. Take BepInEx 6 out first, then turn this on."
        case .otherMod: return "Another mod in PEAK's folder uses winhttp.dll, and BepInEx needs that name. Take that mod out first, then turn this on."
        }
    }
}

// MARK: - The switch in the app model

extension AppModel {
    /// The repair is in PEAK's folder, and Wine loads it at the next start.
    func peakRoomsOn(_ game: SteamGame) -> Bool {
        _ = peakRoomsChange      // the folder is no part of the model: this makes the page look again
        return PeakRooms.isInstalled(game.installDir) && launchOptions(for: game.id).dllOverrides.contains(PeakRooms.loaderDLL)
    }

    /// The page asks before the first download.
    func turnOnPeakRooms(_ game: SteamGame) async {
        guard peakRoomsTask?.isRunning != true, !isRunning(game) else { return }
        let steps = [["Downloading BepInEx (\(PeakRooms.sizeText))…"], ["Checking the download…"], ["Adding the repair to PEAK…"]]
        peakRoomsTask = .running(nil, steps[2])
        do {
            try await PeakRooms.install(in: game.installDir, plugin: PeakRooms.bundledPlugin, log: log) { phase in
                Task { @MainActor in
                    guard case .running? = self.peakRoomsTask else { return }      // it can arrive late
                    self.peakRoomsTask = switch phase {
                    case .downloading(let p?): .running(p, steps[0])
                    case .downloading(nil): .running(nil, steps[1])
                    case .adding: .running(nil, steps[2])
                    }
                }
            }
            setLaunchOptions(game.id) { if !$0.dllOverrides.contains(PeakRooms.loaderDLL) { $0.dllOverrides.append(PeakRooms.loaderDLL) } }
            peakRoomsTask = nil
        } catch {
            log.line("PEAK's room code repair failed: \(error)")
            peakRoomsTask = .failed(PeakRooms.explain(error))
        }
        peakRoomsChange += 1
    }

    func turnOffPeakRooms(_ game: SteamGame) {
        guard peakRoomsTask?.isRunning != true, !isRunning(game) else { return }
        do {
            let gone = try PeakRooms.remove(from: game.installDir, log: log)
            if gone { setLaunchOptions(game.id) { $0.dllOverrides.removeAll { $0 == PeakRooms.loaderDLL } } }
            peakRoomsTask = nil
        } catch {
            peakRoomsTask = .failed(PeakRooms.explain(error))
        }
        peakRoomsChange += 1
    }

    /// Once per start of Unwine, when the library is read: an update of the mod goes in by itself.
    func refreshPeakRooms() {
        guard !peakRoomsRefreshed, let game = games.first(where: { $0.id == PeakRooms.appID && $0.localExe == nil }), !isRunning(game) else { return }
        peakRoomsRefreshed = true
        if PeakRooms.refresh(in: game.installDir, plugin: PeakRooms.bundledPlugin) { log.line("PEAK: the room code repair is updated") }
    }
}
