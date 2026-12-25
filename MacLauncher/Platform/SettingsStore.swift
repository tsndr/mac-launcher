import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    private enum Keys {
        static let hotKeyCombo = "MacLauncher.hotKeyCombo"
        static let isMenuBarIconHidden = "MacLauncher.isMenuBarIconHidden"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var hotKey: HotKeyCombo {
        didSet {
            if let data = try? JSONEncoder().encode(hotKey) {
                defaults.set(data, forKey: Keys.hotKeyCombo)
            }
        }
    }

    var isMenuBarIconHidden: Bool {
        didSet {
            defaults.set(isMenuBarIconHidden, forKey: Keys.isMenuBarIconHidden)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.hotKeyCombo),
           let decoded = try? JSONDecoder().decode(HotKeyCombo.self, from: data),
           decoded.isValid
        {
            self.hotKey = decoded
        } else {
            self.hotKey = .defaultCombo
        }
        self.isMenuBarIconHidden = defaults.bool(forKey: Keys.isMenuBarIconHidden)
    }
}
