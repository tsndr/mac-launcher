import SwiftUI

struct SettingsView: View {
    @Bindable var settingsStore: SettingsStore
    @Bindable var indexCoordinator: AppIndexCoordinator
    let launchAtLoginManager: any LaunchAtLoginControlling
    let onHotKeyChanged: (HotKeyCombo) -> String?
    let onHotKeyRecordingChanged: (Bool) -> Void
    let onMenuBarVisibilityChanged: (Bool) -> Void
    let onResetUsageHistory: () -> Void

    @State private var launchAtLogin: Bool = false
    @State private var launchAtLoginError: String?
    @State private var hotKeyError: String?
    @State private var showResetConfirmation = false

    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Global Shortcut") {
                    VStack(alignment: .trailing, spacing: 4) {
                        HotKeyRecorderView(
                            combo: settingsStore.hotKey,
                            onSelectCombo: { combo in
                                hotKeyError = onHotKeyChanged(combo)
                            },
                            onRecordingStateChanged: onHotKeyRecordingChanged
                        )
                        if let hotKeyError {
                            Text(hotKeyError)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { newValue in
                            do {
                                try launchAtLoginManager.setEnabled(newValue)
                                launchAtLogin = launchAtLoginManager.isEnabled
                                launchAtLoginError = nil
                            } catch {
                                launchAtLogin = launchAtLoginManager.isEnabled
                                launchAtLoginError = error.localizedDescription
                            }
                        }
                    ))

                    if let launchAtLoginError {
                        Text(launchAtLoginError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Hide Menu Bar Icon", isOn: Binding(
                        get: { settingsStore.isMenuBarIconHidden },
                        set: { newValue in
                            settingsStore.isMenuBarIconHidden = newValue
                            onMenuBarVisibilityChanged(newValue)
                        }
                    ))
                    Text("When hidden, open Mac Launcher a second time from Applications or Finder to restore the menu bar icon.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Applications & Ranking") {
                LabeledContent("Indexed Applications") {
                    HStack(spacing: 10) {
                        Text("\(indexCoordinator.apps.count)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button("Reindex Now") {
                            indexCoordinator.forceReindex()
                        }
                        .disabled(indexCoordinator.isIndexing)
                    }
                }

                LabeledContent("Usage Ranking") {
                    Button("Reset History", role: .destructive) {
                        showResetConfirmation = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 340)
        .onAppear {
            launchAtLogin = launchAtLoginManager.isEnabled
        }
        .alert("Reset Usage History?", isPresented: $showResetConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                onResetUsageHistory()
            }
        } message: {
            Text("This clears all launch frequency and query ranking history.")
        }
    }
}
