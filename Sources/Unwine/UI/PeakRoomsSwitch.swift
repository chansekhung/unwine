import SwiftUI

/// "Join friends at any time" on PEAK's page: the switch and its note, the question before the first
/// download, and the wait while BepInEx downloads.
struct PeakRoomsSwitch: View {
    @Environment(AppModel.self) private var model
    let game: SteamGame
    @State private var asking = false

    var body: some View {
        let on = model.peakRoomsOn(game)
        let busy = model.peakRoomsTask?.isRunning == true
        let running = model.isRunning(game)
        let blocker = on ? nil : PeakRooms.otherLoader(game.installDir)?.localizedDescription
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Join friends at any time", isOn: Binding(get: { on }, set: { turn($0) }))
                .disabled(busy || running || blocker != nil)
                .help(help(on: on, busy: busy, running: running, blocker: blocker))
            if case .running(let progress, let words)? = model.peakRoomsTask {
                HStack(spacing: 10) {
                    UnwineMark(progress: nil, size: 20)
                    PhaseWords(words: words).font(.system(size: 12)).foregroundStyle(Palette.glow)
                }
                ProgressTrack(progress: progress)
            } else if case .failed(let why)? = model.peakRoomsTask {
                Text(why).font(.system(size: 11)).foregroundStyle(Palette.warn).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Try again") { on ? model.turnOffPeakRooms(game) : start() }.buttonStyle(QuietButtonStyle())
                        .disabled(running)
                        .help(running ? "Close PEAK first" : on ? "Takes the repair out of PEAK's folder" : "Gets BepInEx again if it is missing, then turns this on")
                    ShowLogsButton(game: game, log: "unwine", title: "Show log", help: "Shows Unwine's log. It says what went wrong.")
                }
            }
            if let blocker {
                note(blocker, warn: true)
            } else {
                if running { note("PEAK is open. Close it, then you can change this.", warn: true) }
                note(on ? onNote : offNote, warn: false)
                if !on {
                    Button("About BepInEx") { NSWorkspace.shared.open(PeakRooms.page) }
                        .buttonStyle(.link).font(.system(size: 11)).help(PeakRooms.page.absoluteString)
                }
            }
        }
        .confirmationDialog("Turn on Join friends at any time?", isPresented: $asking) {
            Button("Download and turn on") { start() }
        } message: {
            Text("This needs BepInEx 5, the program that loads mods into Unity games. It is a free program by other people (LGPL-2.1 licence), from github.com/BepInEx/BepInEx. Unwine downloads it one time (\(PeakRooms.sizeText)), checks it, and puts it in PEAK's folder with a small mod of its own. Turn the switch off, and Unwine takes these files out again.")
        }
    }

    private var offNote: String {
        "PEAK keeps its maps in packs and loads only the pack of the day. If you type the room code of a friend who already plays on another map, PEAK can wait 200 seconds and then fail. This is a fault in PEAK, also on Windows. Turn this on: a small mod loads your friend's map first, and the pause menu shows your room code, not COPY CODE. "
            + (PeakRooms.hasLoader(game.installDir) ? "BepInEx, which loads mods, is in PEAK's folder already." : "Unwine asks first. Then it downloads BepInEx, which loads mods (\(PeakRooms.sizeText)).")
    }

    private var onNote: String {
        "A room code works at any time, also when your friend already plays. Your friend needs nothing. The pause menu shows your room code. To hide it, for example when you stream, turn on Hide Room Code in PEAK's own settings. A big PEAK update can stop this mod. PEAK then works as before."
    }

    private func help(on: Bool, busy: Bool, running: Bool, blocker: String?) -> String {
        if busy { return "Unwine is adding the repair. Wait a moment." }
        if let blocker { return blocker }
        if running { return "Close PEAK first" }
        if on { return "Takes the repair out of PEAK's folder. Your other mods stay." }
        return PeakRooms.hasLoader(game.installDir) ? "Adds the repair to PEAK. It works from PEAK's next start."
                                                    : "Asks first. Then Unwine downloads BepInEx (\(PeakRooms.sizeText)) and adds the repair."
    }

    private func turn(_ on: Bool) {
        if !on { model.turnOffPeakRooms(game) }
        else if PeakRooms.hasLoader(game.installDir) { start() }
        else { asking = true }       // the first time: say what it is before anything downloads
    }

    private func start() { Task { await model.turnOnPeakRooms(game) } }

    private func note(_ text: String, warn: Bool) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(warn ? Palette.warn : Palette.muted).padding(.bottom, 4)
    }
}
