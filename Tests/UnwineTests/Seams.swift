import Foundation
import Testing
@testable import Unwine

/// The runner's wrapper, run by the real /bin/sh with stand-ins for Wine and Unwine.
@Test func wrapperPreparesANewGameOnceAndLoadsTheHelper() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("unwine-seams-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let profiles = root.appendingPathComponent("Profiles", isDirectory: true)
    try fm.createDirectory(at: profiles, withIntermediateDirectories: true)
    func script(_ text: String, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }
    // Stand-in for Unwine: counts its calls and writes the settings, except for game 7.
    let unwine = try script("#!/bin/sh\necho \"$@\" >> '\(root.path)/calls'\n[ \"$2\" = 7 ] || echo \"LAYER=d3dmetal\" > '\(profiles.path)/'\"$2\".env\n", "un'wine")
    let wrapper = try script("""
        #!/bin/sh
        profiles=\(Runner.shellQuote(profiles.path)) app="$1"
        \(NewGame.wrapperLines(program: unwine.path))
        LAYER=default
        [ ! -r "$profiles/$app.env" ] || . "$profiles/$app.env"
        echo "$LAYER"
        """, "wrapper")
    func run(_ args: [String]) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = wrapper; p.arguments = args; p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    #expect(try run(["42"]) == "d3dmetal")
    #expect(try run(["42"]) == "d3dmetal")
    #expect(try run(["7"]) == "default")        // could not be prepared: the default settings, and no second try
    #expect(try run(["7"]) == "default")
    for other in ["", "0", "seed-1"] { #expect(try run([other]) == "default") }
    let calls = try String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)
    #expect(calls == "--prepare-game 42\n--prepare-game 7\n")
}

@Test func helperJoinsTheLibrariesThatAreThere() {
    let lines = GameHelper.wrapperLines()
    #expect(lines.contains("DYLD_INSERT_LIBRARIES=\"$helper${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}\""))
    let wrapper = Runner.loaderWrapper(runner: URL(fileURLWithPath: "/tmp/runner"))
    // The helper comes after Steam's overlay lines, which set the variable new.
    #expect(wrapper.range(of: "STEAM_DYLD_INSERT_LIBRARIES\"")!.lowerBound < wrapper.range(of: "helper=")!.lowerBound)
    #expect(!Runner.serverWrapper(runner: URL(fileURLWithPath: "/tmp/runner")).contains("helper="))
    var off = [GameHelper.variable: "0"]
    GameHelper.add(to: &off)
    #expect(off["DYLD_INSERT_LIBRARIES"] == nil)
}
