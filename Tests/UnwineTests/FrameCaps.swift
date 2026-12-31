import Foundation
import Testing
@testable import Unwine

/// "Frame rate cap: Off" means no cap, also on battery. Only the choice that says so caps on battery.
@Test func offIsNeverCapped() {
    var s = GameSettings()
    #expect(s.frameCap == .off)
    #expect(!s.saveBatteryUnplugged)                // the profile gets the battery cap only with this on
    s.frameCap = .onBattery
    #expect(s.saveBatteryUnplugged && s.fpsCap == nil)
    #expect(BatteryOverlay(strict: false, screenHz: 120).applied(to: s).fpsCap == 60)
    s.frameCap = .fps(40)
    #expect(s.fpsCap == 40 && !s.saveBatteryUnplugged)
    s.frameCap = .off
    #expect(s.fpsCap == nil && !s.saveBatteryUnplugged)
}

/// Settings from 1.0.9 and older: the switch that was on by itself goes off once. A later choice stays.
@Test func oldSettingsLoseTheHiddenCapOnce() throws {
    let old = #"""
        {"setupComplete": true, "defaults": {"saveBatteryUnplugged": true},
         "games": {"1": {"saveBatteryUnplugged": true}, "2": {"saveBatteryUnplugged": true, "fpsCap": 40, "metalHUD": true}},
         "sessions": {"1": {"fps": 60, "batteryStrict": false, "settings": {"saveBatteryUnplugged": true}},
                      "2": {"fps": 90, "settings": {"saveBatteryUnplugged": true}}}}
        """#
    var state = try JSONDecoder.unwine.decode(StoredState.self, from: Data(old.utf8))
    #expect(state.defaults.frameCap == .off)
    #expect(state.games[1]?.frameCap == .off)
    #expect(state.games[2]?.frameCap == .fps(40))
    #expect(state.games[2]?.metalHUD == true)
    #expect(state.sessions[1]?.settings.saveBatteryUnplugged == true)       // this one did run with the battery cap
    #expect(state.sessions[2]?.settings.saveBatteryUnplugged == false)

    state.games[1]?.frameCap = .onBattery
    let again = try JSONDecoder.unwine.decode(StoredState.self, from: JSONEncoder.unwine.encode(state))
    #expect(again.games[1]?.frameCap == .onBattery)
}
