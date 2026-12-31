import Foundation
import Testing
@testable import Unwine

/// PEAK's room code repair, on a small stand-in for PEAK's folder and for BepInEx's archive. It writes a
/// log, so it runs only with a home folder made for it (CFFIXED_USER_HOME), never in your own Unwine.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil))
struct PeakRoomsTests {
    let fm = FileManager.default
    let root: URL, game: URL, mod: URL, log: LogFile

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("unwine-peak-\(UUID().uuidString)", isDirectory: true)
        game = root.appendingPathComponent("PEAK", isDirectory: true)
        mod = root.appendingPathComponent("PeakRoomFix.dll")
        log = LogFile("peak-rooms-test.log")
        try fm.createDirectory(at: game, withIntermediateDirectories: true)
        try "game".write(to: game.appendingPathComponent("PEAK.exe"), atomically: true, encoding: .utf8)
        try "mod 1".write(to: mod, atomically: true, encoding: .utf8)
    }

    private func put(_ text: String, _ path: String) throws {
        let url = game.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? { try? String(contentsOf: game.appendingPathComponent(path), encoding: .utf8) }

    private func tree() -> [String] {
        (fm.enumerator(atPath: game.path)?.compactMap { $0 as? String } ?? []).sorted()
    }

    /// Adds the loader from an archive with these files, as the download would.
    private func addLoader(_ names: [String] = ["winhttp.dll", "doorstop_config.ini", "BepInEx/core/BepInEx.dll", "BepInEx/core/0Harmony.dll"]) async throws {
        let stage = root.appendingPathComponent(UUID().uuidString, isDirectory: true), files = stage.appendingPathComponent("in", isDirectory: true)
        for name in names {
            let url = files.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "loader \(name)".write(to: url, atomically: true, encoding: .utf8)
        }
        let archive = stage.appendingPathComponent("loader.zip")
        try await Shell.run(URL(fileURLWithPath: "/usr/bin/zip"), ["-q", archive.path] + names, cwd: files)
        try await PeakRooms.addLoader(from: archive, stage: stage, to: game, log: log)
    }

    @Test func goesInAndComesOutWithoutATrace() async throws {
        defer { try? fm.removeItem(at: root) }
        let before = tree()
        try await addLoader()
        #expect(PeakRooms.hasLoader(game) && !PeakRooms.isInstalled(game))
        try await PeakRooms.install(in: game, plugin: mod, log: log) { _ in }
        #expect(PeakRooms.isInstalled(game) && read("BepInEx/plugins/PeakRoomFix.dll") == "mod 1")
        // What BepInEx writes when PEAK runs.
        for file in ["BepInEx/LogOutput.log", "BepInEx/cache/chainloader_typeloader.dat", "BepInEx/config/BepInEx.cfg"] { try put("x", file) }
        try fm.createDirectory(at: game.appendingPathComponent("BepInEx/patchers"), withIntermediateDirectories: true)
        #expect(try PeakRooms.remove(from: game, log: log))
        #expect(tree() == before)
    }

    @Test func otherModsKeepTheirLoader() async throws {
        defer { try? fm.removeItem(at: root) }
        try await addLoader()
        try await PeakRooms.install(in: game, plugin: mod, log: log) { _ in }
        try put("summit", "BepInEx/plugins/Summit/Summit.dll")
        #expect(try !PeakRooms.remove(from: game, log: log))
        #expect(PeakRooms.hasLoader(game) && !PeakRooms.isInstalled(game) && read("BepInEx/plugins/Summit/Summit.dll") == "summit")
        // A loader the player added is never taken out, also when no mod is left.
        try fm.removeItem(at: game.appendingPathComponent("BepInEx/plugins/Summit"))
        try fm.removeItem(at: game.appendingPathComponent("BepInEx/unwine-files.json"))
        try await PeakRooms.install(in: game, plugin: mod, log: log) { _ in }
        #expect(try !PeakRooms.remove(from: game, log: log))
        #expect(PeakRooms.hasLoader(game))
    }

    @Test func neverWritesOverOrRemovesTheOwnersFiles() async throws {
        defer { try? fm.removeItem(at: root) }
        try put("mine", "doorstop_config.ini")
        try await addLoader()
        #expect(read("doorstop_config.ini") == "mine" && read("winhttp.dll") == "loader winhttp.dll")
        try put("changed later", "BepInEx/core/0Harmony.dll")
        try PeakRooms.remove(from: game, log: log)
        #expect(read("doorstop_config.ini") == "mine" && read("BepInEx/core/0Harmony.dll") == "changed later")
        #expect(!PeakRooms.hasLoader(game))
    }

    @Test func stopsWhenAnotherLoaderIsInTheWay() async throws {
        defer { try? fm.removeItem(at: root) }
        try put("other", "winhttp.dll")
        #expect(PeakRooms.otherLoader(game) == .otherMod)
        await #expect(throws: PeakRoomsError.otherMod) { try await PeakRooms.install(in: game, plugin: mod, log: log) { _ in } }
        try put("six", "BepInEx/core/BepInEx.Core.dll")
        #expect(PeakRooms.otherLoader(game) == .newerLoader)
        #expect(read("winhttp.dll") == "other")
        await #expect(throws: PeakRoomsError.layout) { try await addLoader(["winhttp.dll", "readme.txt"]) }
        await #expect(throws: PeakRoomsError.modMissing) { try await PeakRooms.install(in: game, plugin: nil, log: log) { _ in } }
    }

    @Test func aNewerModTakesTheOldOnesPlace() async throws {
        defer { try? fm.removeItem(at: root) }
        #expect(!PeakRooms.refresh(in: game, plugin: mod))      // turned off: nothing goes in
        try await addLoader()
        try await PeakRooms.install(in: game, plugin: mod, log: log) { _ in }
        #expect(!PeakRooms.refresh(in: game, plugin: mod))
        try "mod 2".write(to: mod, atomically: true, encoding: .utf8)
        #expect(PeakRooms.refresh(in: game, plugin: mod) && read("BepInEx/plugins/PeakRoomFix.dll") == "mod 2")
    }
}
