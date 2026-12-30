import Foundation
import Observation

/// Keys that work from any app and can be switched off.
@MainActor @Observable
final class GlobalShortcut {
    /// Another app already uses one of the keys.
    private(set) var isTaken = false

    var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: setting)
            update()
        }
    }

    /// Called with the key code.
    @ObservationIgnored var onPress: (Int) -> Void = { _ in }
    @ObservationIgnored private let setting: String
    @ObservationIgnored private let keyCodes: [Int]
    @ObservationIgnored private let hotKeys: HotKeys

    init(setting: String, keyCodes: [Int], hotKeys: HotKeys) {
        self.setting = setting
        self.keyCodes = keyCodes
        self.hotKeys = hotKeys
        isOn = UserDefaults.standard.object(forKey: setting) as? Bool ?? true
    }

    func update() {
        isTaken = false
        for keyCode in keyCodes {
            if !isOn {
                hotKeys.remove(keyCode)
            } else if !hotKeys.set(keyCode, action: { [weak self] in self?.onPress(keyCode) }) {
                isTaken = true
            }
        }
    }
}
