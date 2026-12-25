import SwiftUI

struct SettingsView: View {
    @Bindable var settingsStore: SettingsStore
    @Bindable var indexCoordinator: AppIndexCoordinator
    let launchAtLoginManager: any LaunchAtLoginControlling
    let onOpenLauncher: () -> Void
    let onHotKeyChanged: (HotKeyCombo) -> String?
    let onHotKeyRecordingChanged: (Bool) -> Void
    let onMenuBarVisibilityChanged: (Bool) -> Void
    let onResetUsageHistory: () -> Void
    let onQuit: () -> Void

    @State private var launchAtLogin: Bool = false
    @State private var launchAtLoginError: String?
    @State private var hotKeyError: String?
    @State private var isConfirmingReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropdownActionRow(
                title: "Open Mac Launcher",
                systemImage: "magnifyingglass",
                trailingText: settingsStore.hotKey.displayString,
                action: onOpenLauncher
            )
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 6)

            Divider()
                .padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("Shortcut")
                            .font(.system(size: 13))
                            .fixedSize()
                        Spacer(minLength: 8)
                        HotKeyRecorderView(
                            combo: settingsStore.hotKey,
                            onSelectCombo: { combo in
                                hotKeyError = onHotKeyChanged(combo)
                            },
                            onRecordingStateChanged: onHotKeyRecordingChanged
                        )
                    }
                    if let hotKeyError {
                        Text(hotKeyError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("Launch at Login")
                            .font(.system(size: 13))
                        Spacer()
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
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    if let launchAtLoginError {
                        Text(launchAtLoginError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("Hide Menu Bar Icon")
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("Hide Menu Bar Icon", isOn: Binding(
                            get: { settingsStore.isMenuBarIconHidden },
                            set: { newValue in
                                settingsStore.isMenuBarIconHidden = newValue
                                onMenuBarVisibilityChanged(newValue)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    Text("Reopen Mac Launcher from Applications or Finder to restore.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()
                .padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Indexed Apps")
                        .font(.system(size: 13))
                    Spacer()
                    Text("\(indexCoordinator.apps.count)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button("Reindex") {
                        indexCoordinator.forceReindex()
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(indexCoordinator.isIndexing)
                }

                HStack(spacing: 8) {
                    Text("Usage Ranking")
                        .font(.system(size: 13))
                        .fixedSize()
                    Spacer()
                    if isConfirmingReset {
                        Button("Cancel") {
                            isConfirmingReset = false
                        }
                        .controlSize(.small)
                        .fixedSize()
                        Button("Reset", role: .destructive) {
                            onResetUsageHistory()
                            isConfirmingReset = false
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .fixedSize()
                    } else {
                        Button("Reset History", role: .destructive) {
                            isConfirmingReset = true
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()
                .padding(.horizontal, 12)

            DropdownActionRow(
                title: "Quit Mac Launcher",
                systemImage: nil,
                trailingText: "⌘Q",
                action: onQuit
            )
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
        .frame(width: 320)
        .onAppear {
            launchAtLogin = launchAtLoginManager.isEnabled
        }
    }
}

private struct DropdownActionRow: View {
    let title: String
    let systemImage: String?
    let trailingText: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                }
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.09) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
