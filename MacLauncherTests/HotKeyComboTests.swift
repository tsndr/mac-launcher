import Carbon.HIToolbox
import Foundation
import XCTest
@testable import MacLauncher

final class HotKeyComboTests: XCTestCase {
    func testDefaultComboFormattingAndValidity() {
        let combo = HotKeyCombo.defaultCombo
        XCTAssertTrue(combo.isValid)
        XCTAssertEqual(combo.displayString, "⌥Space")
    }

    func testValidationRejectsBareKeysAndShiftOnlyKeys() {
        let bareSpace = HotKeyCombo(keyCode: UInt32(kVK_Space), carbonModifiers: 0)
        XCTAssertFalse(bareSpace.isValid)

        let shiftOnly = HotKeyCombo(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(shiftKey))
        XCTAssertFalse(shiftOnly.isValid)

        let modifierOnly = HotKeyCombo(keyCode: UInt32(kVK_Command), carbonModifiers: UInt32(cmdKey))
        XCTAssertFalse(modifierOnly.isValid)
    }

    func testValidationAcceptsPrimaryModifiersAndFunctionKeys() {
        let allMods = HotKeyCombo(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey)
        )
        XCTAssertTrue(allMods.isValid)
        XCTAssertEqual(allMods.displayString, "⌃⌥⇧⌘K")

        let functionKey = HotKeyCombo(keyCode: UInt32(kVK_F12), carbonModifiers: 0)
        XCTAssertTrue(functionKey.isValid)
        XCTAssertEqual(functionKey.displayString, "F12")
    }

    @MainActor
    func testSettingsStorePersistsHotKeyAndMenuBarVisibility() {
        let suiteName = "MacLauncherTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.hotKey, .defaultCombo)
        XCTAssertFalse(store.isMenuBarIconHidden)

        let customCombo = HotKeyCombo(keyCode: UInt32(kVK_ANSI_L), carbonModifiers: UInt32(cmdKey | optionKey))
        store.hotKey = customCombo
        store.isMenuBarIconHidden = true

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.hotKey, customCombo)
        XCTAssertTrue(reloaded.isMenuBarIconHidden)
    }
}
