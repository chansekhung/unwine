import Foundation

/// Unwine's game helper (Sources/GameHelper/GameHelper.c): a small library that loads into a game's
/// Wine processes. It brings the game to the front when its window opens, keeps the Mac's pointer away
/// from the game's own one, and lets sound and the microphone follow the Mac when earphones are plugged
/// in. scripts/build.sh builds it into the app. Unwine copies it to its Tools folder, because games
/// start from Mac Steam too, also when Unwine.app has moved.
///
/// Online mode does not use it: nothing of Unwine's goes into Windows Steam or a game with Valve
/// Anti-Cheat (VAC), as with Faster x87 math.
enum GameHelper {
    static let fileName = "UnwineGameHelper.dylib"
    /// A game's Extra settings can turn the helper off with UNWINE_GAME_HELPER=0.
    static let variable = "UNWINE_GAME_HELPER"

    static var bundled: URL? {
        guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent(fileName),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    static var installed: URL { X87Sidecar.tools.appendingPathComponent(fileName) }

    /// Puts this app's helper in the Tools folder when it differs from the one there. The new file takes
    /// the old one's place in one step, so a running game keeps the file it has open.
    static func install(log: LogFile) {
        guard let bundled, let data = try? Data(contentsOf: bundled) else { return }
        if (try? Data(contentsOf: installed)) == data { return }
        do {
            try Paths.ensure(X87Sidecar.tools)
            try data.write(to: installed, options: .atomic)     // written anew, so it carries no quarantine mark
            log.line("Game helper ready")
        } catch {
            log.line("Could not write the game helper: \(error.localizedDescription)")
        }
    }

    /// For a game Unwine starts itself.
    static func add(to env: inout [String: String]) {
        guard env[variable] != "0", FileManager.default.fileExists(atPath: installed.path) else { return }
        env["DYLD_INSERT_LIBRARIES"] = ([installed.path] + [env["DYLD_INSERT_LIBRARIES"]].compactMap { $0 }).joined(separator: ":")
    }

    /// For Steam Play: the lines in the runner's loader wrapper, after the ones for Steam's overlay.
    static func wrapperLines() -> String {
        """
        # Unwine's game helper: the game comes to the front, one pointer, and sound follows the Mac.
        helper=\(Runner.shellQuote(installed.path))
        if [ "${\(variable):-1}" != 0 ] && [ -f "$helper" ]; then
          export DYLD_INSERT_LIBRARIES="$helper${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}"
        fi
        """
    }
}
