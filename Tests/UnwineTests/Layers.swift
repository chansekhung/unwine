import Foundation
import Testing
@testable import Unwine

private func highball(_ renderer: String, _ notes: String = "Works.", status: String = "verified-local") throws -> HighballGame {
    let json: [String: Any] = ["id": "x", "title": "X", "status": status, "renderer": renderer, "notes": notes, "reports": 1]
    return try JSONDecoder().decode(HighballGame.self, from: JSONSerialization.data(withJSONObject: json))
}

private func game(_ api: GraphicsAPI, engine: [GraphicsAPI]? = nil, is64: Bool = true) -> GameAnalysis {
    GameAnalysis(api: api, is64Bit: is64, mainExe: nil, antiCheat: [], engine: engine == nil ? nil : "Unity", analyzedAt: Date(), engineAPIs: engine)
}

private func advise(_ a: GameAnalysis, _ h: HighballGame?, gptk: Bool = true) -> Advice {
    Advisor.advise(appID: 1, name: "X", analysis: a, highball: h, hasD3DMetal: gptk, d3dmetalIsV4: gptk, screenPixels: CGSize(width: 3024, height: 1964))
}

@Test func whatTheGameDrawsWithDecides() throws {
    // PEAK: Unity, DirectX 12 first, and Highball lists its default, DXVK, which has no DirectX 12.
    let peak = advise(game(.dx12, engine: [.dx12, .dx11, .vulkan]), try highball("dxvk", "Works on DXVK, the default mode."))
    #expect(peak.renderer == .d3dmetal)
    #expect(peak.rendererReason.contains("starts on DirectX 12"))
    #expect(peak.rendererReason.contains("DXVK has no DirectX 12"))
    #expect(peak.tips.contains { $0.text.hasPrefix("Highball notes (its run used DXVK)") })
    #expect(!peak.needsGPTK)
    // Without Apple's toolkit the page offers it.
    #expect(advise(game(.dx12), try highball("dxvk"), gptk: false).needsGPTK)
    // R.E.P.O.: DirectX 11 first, DirectX 12 second.
    let repo = advise(game(.dx11, engine: [.dx11, .dx12]), try highball("dxmt", status: "community"))
    #expect(repo.renderer == .dxmt)
    #expect(repo.rendererReason.hasPrefix("This Unity game starts on DirectX 11."))
    // DXMT for a game that may have DirectX 11 too stays; for one that starts on 12 it does not.
    #expect(advise(game(.dx12), try highball("dxmt")).renderer == .dxmt)
    #expect(advise(game(.dx12, engine: [.dx12]), try highball("dxmt")).renderer == .d3dmetal)
}

@Test func highballDecidesWhereItKnowsMore() throws {
    #expect(advise(game(.dx11), try highball("dxvk", "Reported playable on DXVK over an 84-minute session.")).renderer == .dxmt)
    #expect(advise(game(.dx11), try highball("dxvk", "Use DXVK. DXMT and D3DMetal both crash after the logo.")).renderer == .dxvk)
    #expect(advise(game(.dx11), try highball("d3dmetal")).renderer == .d3dmetal)
    #expect(advise(game(.dx9, is64: false), try highball("wined3d")).renderer == .wined3d)
    #expect(advise(game(.dx9, is64: false), try highball("dxvk")).renderer == .dxvk)
    #expect(advise(game(.unknown), try highball("dxvk")).renderer == .dxvk)
    #expect(HighballNotes.favors("dxvk", over: "dxmt", in: "They found DXVK much better than DXMT."))
    #expect(HighballNotes.favors("dxvk", over: "dxmt", in: "Playable over 47 minutes, on DXVK only."))
    #expect(!HighballNotes.favors("dxvk", over: "dxmt", in: "Playable on DXVK. DXMT is the other renderer worth trying."))
}

/// A globalgamemanagers file with only what Unity's format needs, in the version Unity 6 writes.
private func unityFile(_ apis: [Int32]) -> Data {
    var d = Data()
    func big(_ v: UInt64, _ n: Int) { for i in (0..<n).reversed() { d.append(UInt8(truncatingIfNeeded: v >> (8 * UInt64(i)))) } }
    func int(_ v: Int32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func long(_ v: Int64) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    big(0, 8); big(22, 4); big(0, 4); d.append(contentsOf: [0, 0, 0, 0])
    big(0, 4); big(0, 8); big(256, 8); big(0, 8)
    d.append(contentsOf: Array("6000.3.15f1".utf8) + [0]); int(19); d.append(0); int(2)
    for id: Int32 in [114, 141] { int(id); d.append(contentsOf: [UInt8](repeating: 0, count: 3 + (id == 114 ? 32 : 16))) }
    int(1)
    while d.count % 4 != 0 { d.append(0) }
    long(7); long(16); int(Int32(20 + 4 + 4 * apis.count)); int(1)
    d.append(contentsOf: [UInt8](repeating: 0, count: 256 + 16 - d.count))
    d.append(contentsOf: [UInt8](repeating: 1, count: 20)); int(Int32(apis.count)); apis.forEach(int)
    return d
}

@Test func unityGraphicsList() {
    #expect(UnityGraphics.apis(in: unityFile([18, 2, 21])) == [.dx12, .dx11, .vulkan])
    #expect(UnityGraphics.apis(in: unityFile([2, 18])) == [.dx11, .dx12])
    #expect(UnityGraphics.apis(in: unityFile([1, 2])) == [.dx9, .dx11])
    #expect(UnityGraphics.apis(in: unityFile([99])) == nil)
    // Cut or broken files give nil, and never crash.
    let whole = unityFile([18, 2, 21])
    for n in 0..<whole.count { #expect(UnityGraphics.apis(in: whole.prefix(n)) == nil) }
    for i in 0..<whole.count { var bad = whole; bad[i] = 0xFF; _ = UnityGraphics.apis(in: bad) }
}

/// The wrapper must start the game's own copy of Wine inside wine.app, also through the link beside it.
@Test func gameRunsFromItsApp() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("unwine-loader-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let runner = root.appendingPathComponent("runner root", isDirectory: true)
    let shared = runner.appendingPathComponent("lib/wine/x86_64-unix", isDirectory: true)
    let own = root.appendingPathComponent("launchers/1/runner/lib/wine/x86_64-unix", isDirectory: true)
    let app = own.appendingPathComponent("wine.app/Contents/MacOS", isDirectory: true)
    for dir in [shared, app, runner.appendingPathComponent("decant")] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    try "".write(to: runner.appendingPathComponent("decant/engine.env"), atomically: true, encoding: .utf8)
    try "<key>LSSupportsGameMode</key>".write(to: app.deletingLastPathComponent().appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
    func script(_ text: String, _ url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    let wrapper = Runner.loaderWrapper(runner: runner)
    for dir in [shared, app] { try script(wrapper, dir.appendingPathComponent("wine")) }
    for dir in [shared, own] { try script("#!/bin/sh\necho \"$0\"\n", dir.appendingPathComponent("wine.decant-real")) }
    // As NotProton lays it out: links from the app to the files beside it, and `wine` beside it into the app.
    try fm.createSymbolicLink(atPath: app.appendingPathComponent("wine.decant-real").path, withDestinationPath: "../../../wine.decant-real")
    try fm.createSymbolicLink(atPath: own.appendingPathComponent("wine").path, withDestinationPath: "wine.app/Contents/MacOS/wine")
    func run(_ url: URL) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = url; p.standardOutput = out; p.environment = ["PATH": "/usr/bin:/bin"]
        try p.run(); p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let real = app.appendingPathComponent("wine.decant-real")
    #expect(try run(app.appendingPathComponent("wine")) == real.path)
    #expect(try run(own.appendingPathComponent("wine")) == real.path)
    #expect(try fm.attributesOfItem(atPath: real.path)[.type] as? FileAttributeType == .typeRegular)
    #expect(try run(shared.appendingPathComponent("wine")) == shared.appendingPathComponent("wine.decant-real").path)
}
