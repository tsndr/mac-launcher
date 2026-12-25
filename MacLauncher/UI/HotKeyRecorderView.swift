import AppKit
import Carbon.HIToolbox
import SwiftUI

struct HotKeyRecorderView: View {
    let combo: HotKeyCombo
    let onSelectCombo: (HotKeyCombo) -> Void
    let onRecordingStateChanged: (Bool) -> Void

    @State private var isRecording = false
    @State private var validationMessage: String?
    @State private var eventMonitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                } label: {
                    Text(isRecording ? "Type shortcut..." : combo.displayString)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .frame(minWidth: 112)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : nil)

                if combo != .defaultCombo {
                    Button("Reset") {
                        stopRecording()
                        validationMessage = nil
                        onSelectCombo(.defaultCombo)
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        validationMessage = nil
        isRecording = true
        onRecordingStateChanged(true)

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stopRecording()
                return nil
            }

            if let captured = HotKeyCombo(event: event) {
                stopRecording()
                validationMessage = nil
                onSelectCombo(captured)
            } else {
                validationMessage = HotKeyRegistrationError.invalidCombo.localizedDescription
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if isRecording {
            isRecording = false
            onRecordingStateChanged(false)
        }
    }
}
