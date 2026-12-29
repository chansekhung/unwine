import Foundation
import Testing
@testable import Unwine

@Test func releaseChecksums() {
    let archive = EngineRelease.pinned
    let digest = String(repeating: "a", count: 64)
    for value in ["sha256:", "sha256:abc", "sha256:" + digest + "0", "md5:" + digest, "sha256:" + String(repeating: "x", count: 64)] {
        #expect(GitHubRelease.Asset(name: "archive", browser_download_url: archive.engineURL, size: 1, digest: value).sha256 == nil)
    }
    #expect(GitHubRelease.Asset(name: "archive", browser_download_url: archive.engineURL, size: 1, digest: "sha256:" + digest).sha256 == digest)
    #expect(archive.engineSHA256?.count == 64)
    #expect(archive.runtimeSHA256?.count == 64)
    #expect(SteamPlayKitRelease.pinned.sha256?.count == 64)
    #expect(X87Sidecar.sha256.count == 64)
}

@Test func independentUpdates() throws {
    var previous = EngineRelease.pinned
    previous.runtimeID = "Template-1.0.27"
    previous.runtimeSize = 96_161_660
    previous.id = "WS12WineSikarugir11.0_1"
    let next = EngineRelease.pinned.usingGraphics(of: previous)
    #expect(next.key == "WS12WineSikarugir11.0_2+Template-1.0.27")
    #expect(next.runtimeSize == previous.runtimeSize)
    #expect(next.engineSHA256 == EngineRelease.pinned.engineSHA256)
    #expect(try JSONDecoder.unwine.decode(EngineRelease.self, from: JSONEncoder.unwine.encode(next)) == next)
    let older = Data(#"{"engineFolder":"old","format":10}"#.utf8)
    #expect(try JSONDecoder().decode(Runner.Record.self, from: older).bridgeVersion == nil)
    #expect(NtdllRecipes.all.filter { $0.arch == "i386-windows" }.count >= 2)
    #expect(NtdllRecipes.all.filter { $0.arch == "x86_64-windows" }.count >= 2)
}

@Test func appleToolkitOrder() {
    let beta = D3DMetalStore.versionHint("Game_Porting_Toolkit_4.0_beta_4.dmg")
    #expect(beta == "4.0b4")
    #expect(D3DMetalInstall.sortKey("4.0b3").lexicographicallyPrecedes(D3DMetalInstall.sortKey(beta)))
    #expect(D3DMetalInstall.sortKey(beta).lexicographicallyPrecedes(D3DMetalInstall.sortKey("4.0")))
}

/// Run with scripts/test-setup.sh. No Steam.app or real user folders are touched.
@Test(.enabled(if: ProcessInfo.processInfo.environment["UNWINE_TEST_ARCHIVES"] != nil))
func offlineSetup() async throws {
    let env = ProcessInfo.processInfo.environment
    let archives = URL(fileURLWithPath: try #require(env["UNWINE_TEST_ARCHIVES"]))
    let home = URL(fileURLWithPath: try #require(env["CFFIXED_USER_HOME"])).resolvingSymlinksInPath()
    let fm = FileManager.default
    try #require(home.lastPathComponent.hasPrefix("unwine-setup."))
    let support = try #require(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
    try #require(support.resolvingSymlinksInPath().path == home.appendingPathComponent("Library/Application Support").path)
    try #require(!fm.fileExists(atPath: Paths.support.path))
    try #require(!fm.fileExists(atPath: SteamPlayPaths.support.path))
    try Paths.ensure(Paths.downloads)
    let log = LogFile("test.log")
    let pinned = EngineRelease.pinned
    for name in [pinned.engineURL.lastPathComponent, "NotProton-\(SteamPlayKitRelease.pinned.version).zip"] + ValvePackages.packages.map(\.name) {
        try fm.copyItem(at: archives.appendingPathComponent(name), to: Paths.downloads.appendingPathComponent(name))
    }
    let template = archives.appendingPathComponent(pinned.templateName)
    let release = try await EngineFeed.matchingGraphics(template, wine: pinned)
    #expect(release == pinned)
    let bad = home.appendingPathComponent("broken.tar.xz")
    try fm.copyItem(at: template, to: bad)
    let handle = try FileHandle(forWritingTo: bad)
    try handle.write(contentsOf: Data([0]))
    try handle.close()
    do {
        _ = try await EngineStore.install(pinned, template: bad, log: log) { _ in }
        Issue.record("An altered Template passed validation")
    } catch EngineError.invalidTemplate {}
    #expect(EngineStore.installed().isEmpty)
    // Simulate a 1.0.8 install which kept the new files because it could not
    // yet build its Steam tool. The release choice must work without GitHub.
    let cached = Paths.downloads.appendingPathComponent(pinned.templateName)
    try fm.copyItem(at: template, to: cached)
    var prior = pinned
    prior.id = "WS12WineSikarugir11.0_1"
    prior.runtimeID = "Template-1.0.27"
    let upgrade = try await EngineFeed.newest(using: prior)
    #expect(upgrade == pinned)
    #expect(!EngineFeed.hasCachedUpgrade(from: pinned))

    // Optional legacy fixture for a Wine-only update without its retired Template.
    let previous = archives.appendingPathComponent("previous-engine", isDirectory: true)
    if fm.fileExists(atPath: previous.path) {
        let old = try JSONDecoder.unwine.decode(InstalledEngine.self, from: Data(contentsOf: previous.appendingPathComponent("engine.json")))
        try fm.copyItem(at: previous, to: old.root)
        let wineOnly = pinned.usingGraphics(of: old.release)
        let updated = try await EngineStore.install(wineOnly, reusing: old, keepArchives: true, log: log) { _ in }
        RendererPatches.prepare(engine: updated, log: log)
        #expect(PatchStatus.lost(from: old, to: updated).isEmpty)
        #expect(fm.isExecutableFile(atPath: old.wine.path))
        print("Upgraded Wine and kept \(updated.release.runtimeID) without downloading its archive.")
    }
    let apple = archives.appendingPathComponent("apple-lib")
    if fm.fileExists(atPath: apple.path) {
        let copy = home.appendingPathComponent("apple-lib")
        try fm.copyItem(at: apple, to: copy)
        try await D3DMetalStore.verifyAppleLibraries(in: copy, log: log)
        let fake = copy.appendingPathComponent("external/CrossArchitecture.framework")
        try fm.copyItem(at: copy.appendingPathComponent("external/D3DMetal.framework"), to: fake)
        do {
            try await D3DMetalStore.verifyAppleLibraries(in: copy, log: log)
            Issue.record("The wrong Apple framework passed validation")
        } catch D3DMetalError.badSignature {}
        print("Verified the older Apple toolkit and rejected a substituted framework.")
    }
    let engine = try await EngineStore.install(pinned, template: template, log: log) { _ in }
    #expect(fm.fileExists(atPath: template.path))
    #expect(!fm.fileExists(atPath: engine.rendererRoot.appendingPathComponent("d3dmetal").path))
    #expect(!fm.fileExists(atPath: engine.frameworks.appendingPathComponent("SikarugirSdk.framework").path))
    #expect(engine.markerEnv["SikarugirAppWine11"] == "1")
    #expect(NtdllPatcher.supports(wineLib: engine.wineDir.appendingPathComponent("lib/wine")))
    RendererPatches.prepare(engine: engine, log: log)
    let kit = SteamPlayKitRelease.pinned
    try await SteamPlayKit.download(kit, log: log) { _ in }
    try #require(SteamPlayKit.isDownloaded(kit))
    try SteamPlayKit.stage(kit, log: log)
    try await Runner.build(engine: engine, d3dmetal: nil, log: log)
    #expect(Runner.matches(engine))
    #expect(Runner.record()?.bridgeVersion == kit.version)
    #expect(fm.isExecutableFile(atPath: SteamPlayPaths.support.appendingPathComponent("ownlaunch").path))
    #expect(fm.fileExists(atPath: SteamPlayPaths.bridge.appendingPathComponent("npload.so").path))
    let fixes = PatchStatus.fixes(engine: engine, explain: true)
    for fix in fixes {
        if fix.kind == .vulkanMemory, #unavailable(macOS 26) { continue }
        #expect(fix.on, "\(fix.kind): \(fix.why)")
    }
    let sha = try Downloader.sha256(of: Runner.root.appendingPathComponent("lib/wine/i386-windows/ntdll.dll"))
    #expect(RendererPatches.exeDecidesDEPRunners.contains { $0.patchedSHA256 == sha })
    let downloads = Set(DownloadsCleanup.leftovers(.init()).map { $0.url.lastPathComponent })
    #expect(downloads.contains("NotProton-\(kit.version).zip"))
    let newer = home.appendingPathComponent("newer")
    try Paths.ensure(newer)
    try "99.0".write(to: newer.appendingPathComponent("dylib.version"), atomically: true, encoding: .utf8)
    let changed = try SteamPlayKit.stageFiles(kit, kit: SteamPlayKit.kitFolder(kit), support: newer)
    #expect(!changed)
    #expect(!fm.fileExists(atPath: newer.appendingPathComponent("bridge").path))
    let dirty = SteamPlayKit.kitFolder(kit).appendingPathComponent("ownlaunch")
    try fm.removeItem(at: dirty)
    #expect(!SteamPlayKit.isDownloaded(kit))
    #expect(throws: SteamPlayError.self) { try SteamPlayKit.stage(kit, log: log) }
    #expect(fm.isExecutableFile(atPath: SteamPlayPaths.support.appendingPathComponent("ownlaunch").path))
    print("Installed \(engine.label), NotProton \(kit.version). \(fixes.filter(\.on).count) fixes active.")
}
