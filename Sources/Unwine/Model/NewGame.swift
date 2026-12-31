import Foundation

/// A game bought and started from Mac Steam while Unwine is closed. Unwine has not read its files yet,
/// so it has no settings of its own, and the default ones give it DXMT: a DirectX 12 game then cannot
/// start. The runner's loader wrapper asks for the settings first (`wrapperLines`), at the game's first
/// start only: `Unwine --prepare-game <appid>` reads the game, writes its settings and ends, without a window.
enum NewGame {
    static let option = "--prepare-game"

    /// The Steam app id to prepare, when Unwine was started for that.
    static var requested: Int? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: option), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// Prepares the game and ends this process. The game waits for it, so it never takes longer than 10 s.
    static func run(_ appID: Int) -> Never {
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { exit(1) }
        Task { @MainActor in
            let model = AppModel()
            exit(await model.prepareNewGame(appID) ? 0 : 1)
        }
        RunLoop.main.run()
        exit(1)
    }

    static func askedFile(_ appID: String) -> String { "\(appID).asked" }

    /// Unwine is open now and reads new games itself, so a game that could not be prepared may ask again.
    static func forgetAsked() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: Runner.profiles.path)) ?? [] where name.hasSuffix(".asked") {
            try? fm.removeItem(at: Runner.profiles.appendingPathComponent(name))
        }
    }

    /// Before the wrapper reads the settings. The `.asked` file makes sure that only the first of the
    /// game's many Wine processes asks. `$app` and `$profiles` come from the lines around it.
    static func wrapperLines(program: String = Runner.programPath) -> String {
        """
        case "$app" in
          ''|0|*[!0-9]*) ;;
          *) if [ ! -e "$profiles/$app.env" ] && [ ! -e "$profiles/\(askedFile("$app"))" ]; then
               : 2>/dev/null > "$profiles/\(askedFile("$app"))"
               unwine=\(Runner.shellQuote(program))
               [ ! -x "$unwine" ] || "$unwine" \(option) "$app" >/dev/null 2>&1 </dev/null
             fi ;;
        esac
        """
    }
}

extension AppModel {
    /// Reads one Steam game and writes its settings file. Saves nothing else: Unwine itself may be open.
    func prepareNewGame(_ appID: Int) async -> Bool {
        load()
        let engines = EngineStore.installed()
        engine = engines.first { $0.folder == stored.activeEngine } ?? engines.first
        d3dmetal = D3DMetalStore.installed().first
        guard let engine, stored.setupComplete else { return false }
        LaunchOptions.publish(stored.launchOptions)
        x87Rechecked = true     // x87sidecar's own check waits until Unwine is open
        games = await Task.detached { SteamLibrary.scan(unwineMapped: [appID]) }.value
        guard let game = games.first(where: { $0.id == appID }) else { return false }
        let dir = game.installDir
        stored.analyses[appID] = await Task.detached { GameAnalyzer.analyze(installDir: dir, mainExe: nil) }.value
        let s = profileSettings(for: appID), layer = renderer(for: appID)
        do {
            try Profiles.write(appID: appID, settings: s, renderer: layer, api: stored.analyses[appID]?.api, engine: engine,
                               d3dmetal: d3dmetal, gameDir: dir, battery: s.saveBatteryUnplugged ? batteryOverlayNow : nil)
        } catch {
            log.line("Could not prepare \(game.name): \(error.localizedDescription)")
            return false
        }
        log.line("\(game.name) starts for the first time, from Steam: read its files and gave it \(layer.title)")
        return true
    }
}
