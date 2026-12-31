import SwiftUI

/// Off, and the frame caps that divide the screen's refresh rate (Wine's primary screen), so each
/// frame shows for the same time. A saved cap that is not one of them (picked on another screen, or
/// by a preset) stays in the list, so the picker never shows a blank.
struct FrameCapPicker: View {
    @Binding var cap: FrameCap

    var body: some View {
        Picker("Frame rate cap", selection: $cap) {
            Text("Off").tag(FrameCap.off)
            Text("\(BatteryOverlay(strict: false, screenHz: Profiles.screenHz).cap) fps on battery only").tag(FrameCap.onBattery)
            ForEach(choices, id: \.self) { Text("\($0) fps").tag(FrameCap.fps($0)) }
        }
    }

    private var choices: [Int] {
        var list = Profiles.capChoices()
        if case .fps(let own) = cap, !list.contains(own) { list.append(own) }
        return list.sorted()
    }
}
